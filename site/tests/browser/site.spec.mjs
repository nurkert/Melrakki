// SPDX-License-Identifier: AGPL-3.0-or-later
import { createRequire } from 'node:module';
import { expect, test } from '@playwright/test';
import { address, home, imprint, pages } from './pages.mjs';

const axe = createRequire(import.meta.url).resolve('axe-core/axe.min.js');
const all = Object.entries(pages);

for (const [name, url] of all) {
  test(`${name}: no sideways scrolling, 320 to 1920 px`, async ({ page }) => {
    await page.goto(url);
    for (const width of [320, 360, 390, 480, 600, 699, 700, 768, 899, 900, 1000, 1099, 1100, 1280, 1440, 1920]) {
      await page.setViewportSize({ width, height: 850 });
      const wide = await page.evaluate(() => {
        const limit = document.documentElement.clientWidth;
        scrollTo(500, 0);
        const cut = [...document.querySelectorAll('h1,h2,h3,p,a,button,li,.prose > *')].filter((e) => {
          if (e.closest('.locked, .side, .skip')) return false;
          const box = e.getBoundingClientRect();
          // Text that is wider than its own box would run over its neighbour.
          const spills = e.matches('main h2, .prose > *') && e.scrollWidth > e.clientWidth + 1;
          return box.width && (box.right > limit + 1 || box.left < -1 || spills);
        }).map((e) => e.className || e.tagName);
        return { moved: scrollX, over: document.documentElement.scrollWidth - limit, cut };
      });
      expect(wide, `at ${width} px`).toEqual({ moved: 0, over: 0, cut: [] });
    }
  });

  test(`${name}: quiet, private and without errors`, async ({ page, context }) => {
    const problems = [];
    const foreign = [];
    page.on('pageerror', (error) => problems.push(error.message));
    page.on('console', (message) => message.type() === 'error' && !/404/.test(message.text()) && problems.push(message.text()));
    page.on('request', (request) => new URL(request.url()).origin !== new URL(url).origin && !request.url().startsWith('data:') && foreign.push(request.url()));
    await page.goto(url);
    await page.evaluate(() => scrollTo(0, 1e9));
    await page.locator('#day').click();
    expect(await page.evaluate(() => document.documentElement.dataset.theme)).toBe('dark');
    expect(problems).toEqual([]);
    expect(foreign).toEqual([]);
    expect(await context.cookies()).toEqual([]);
    expect(await page.evaluate(() => [localStorage.length, sessionStorage.length])).toEqual([0, 0]);
  });

  for (const colorScheme of ['light', 'dark']) {
    test(`${name}: accessible, ${colorScheme}`, async ({ browser, browserName }) => {
      test.skip(browserName !== 'chromium', 'the checker reads the same page in every browser');
      const context = await browser.newContext({ colorScheme, reducedMotion: 'reduce', bypassCSP: true });
      const page = await context.newPage();
      await page.goto(url);
      await page.addScriptTag({ path: axe });
      const found = await page.evaluate(async () => (await window.axe.run()).violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target).join(' | ')}`));
      expect(found).toEqual([]);
      await context.close();
    });
  }

  test(`${name}: complete without script`, async ({ browser }) => {
    const context = await browser.newContext({ javaScriptEnabled: false, viewport: { width: 390, height: 844 } });
    const page = await context.newPage();
    await page.goto(url);
    await expect(page.locator('h1')).toBeVisible();
    await expect(page.locator('.nl').first()).toBeVisible();
    await expect(page.locator('#day')).toBeHidden();
    await expect(page.locator('.lang a')).toHaveCount(2);
    await context.close();
  });
}

test('the imprint is typeset, German and marked as German', async ({ page }) => {
  for (const url of Object.values(imprint)) {
    await page.goto(url);
    await expect(page.locator('main h2')).toHaveText(['Angaben gemäß § 5 DDG', 'Verantwortlich für den Inhalt nach § 18 Abs. 2 MStV', 'Streitbeilegung']);
    await expect(page.locator('.lines').first()).toHaveText(/Erika Beispiel/);
    expect(await page.locator('.lines').first().evaluate((e) => e.closest('[lang]').lang)).toBe('de');
    await expect(page.locator('main a')).toHaveAttribute('href', 'mailto:erika@beispiel.example');
    await expect(page.locator('meta[name=robots]')).toHaveAttribute('content', 'noindex');
    expect(await page.content()).not.toContain('color:red');
  }
  await page.goto(imprint.en);
  await expect(page.locator('html')).toHaveAttribute('lang', 'en');
  await expect(page.locator('.lede')).toContainText('in German');
});

test('glass blurs what passes under it', async ({ page }) => {
  for (const url of [home.de, imprint.de]) {
    await page.goto(url);
    for (const glass of await page.locator('.glass').all()) {
      const filter = await glass.evaluate((e) => getComputedStyle(e).backdropFilter ?? getComputedStyle(e).webkitBackdropFilter);
      expect(filter).toContain('blur(14px)');
    }
  }
});

test('at the top of a page no lane runs behind the header', async ({ page }) => {
  for (const url of all.filter(([name]) => !name.startsWith('home')).map(([, u]) => u)) {
    await page.goto(url);
    for (const width of [320, 390, 768, 1100, 1440, 1920]) {
      await page.setViewportSize({ width, height: 850 });
      const behind = await page.evaluate(() => {
        const under = document.querySelector('.tools').getBoundingClientRect().bottom;
        const title = document.querySelector('h1').getBoundingClientRect().bottom;
        return [...document.querySelectorAll('.opening .nl')].filter((e) => e.getBoundingClientRect().top < Math.max(under, title)).length;
      });
      expect(behind, `${url} at ${width} px`).toBe(0);
    }
  }
});

// Linux often has none of the named fonts and puts a much wider one in their place.
test('a wide substitute font fits', async ({ page }) => {
  for (const url of Object.values(home)) {
    await page.goto(url);
    await page.addStyleTag({ content: '* { font-family: Verdana, "DejaVu Sans", sans-serif !important }' });
    for (const width of [320, 360, 390, 600, 700, 768, 900, 1100, 1440, 1920]) {
      await page.setViewportSize({ width, height: 850 });
      const over = await page.evaluate(() => [
        document.documentElement.scrollWidth - document.documentElement.clientWidth,
        ...[...document.querySelectorAll('main h1, main h2, .pill')].map((e) => e.scrollWidth - e.clientWidth - 1),
      ].filter((n) => n > 0));
      expect(over, `${url} at ${width} px`).toEqual([]);
    }
  }
});

test('the name stays on one line where there is room', async ({ page }) => {
  test.skip(process.platform !== 'darwin', 'only a Mac has the font the layout is drawn for');
  await page.goto(home.de);
  for (const width of [700, 768, 900, 1100, 1440, 1920]) {
    await page.setViewportSize({ width, height: 850 });
    const lines = await page.evaluate(() => { const r = document.createRange(); r.selectNodeContents(document.querySelector('main h1')); return new Set([...r.getClientRects()].map((b) => Math.round(b.top))).size; });
    expect(lines, `at ${width} px`).toBe(1);
  }
});

test('symbols in the reply tabs stay round', async ({ page }) => {
  for (const url of Object.values(home)) {
    await page.goto(url);
    for (const width of [320, 340, 359, 360, 390]) {
      await page.setViewportSize({ width, height: 850 });
      const wrong = await page.evaluate(() => [...document.querySelectorAll('.pill')].filter((e) => {
        const box = e.querySelector('i').getBoundingClientRect();
        return Math.abs(box.width - box.height) > 0.5 || e.scrollWidth > e.clientWidth || e.scrollHeight > e.clientHeight;
      }).length);
      expect(wrong, `${url} at ${width} px`).toBe(0);
    }
  }
});

test('Back, Forward and Reload keep the night', async ({ page }) => {
  const theme = () => page.evaluate(() => document.documentElement.dataset.theme);
  await page.goto(home.de);
  await page.locator('#day').click();
  await page.locator('footer a', { hasText: 'Datenschutz' }).click();
  await expect(page).toHaveURL(`${address.plain}datenschutz/`);
  expect(await theme()).toBe('dark');
  await page.goBack();
  await expect(page).toHaveURL(home.de);
  expect(await theme()).toBe('dark');
  await page.goForward();
  await expect(page).toHaveURL(`${address.plain}datenschutz/`);
  expect(await theme()).toBe('dark');
  await page.reload();
  expect(await theme()).toBe('dark');
  await page.goto(home.de);
  await page.locator('#day').click();
  await page.evaluate(() => { location.hash = '#security'; });
  await expect.poll(() => page.evaluate(() => history.state?.theme)).toBe('dark');
  await page.reload();
  expect(await theme()).toBe('dark');
});

test('on paper: dark text, no floating header, no scene', async ({ page }) => {
  await page.goto(imprint.de);
  await page.locator('#day').click();
  await page.emulateMedia({ media: 'print' });
  for (const hidden of ['.skip', '.tools', '.view']) await expect(page.locator(hidden)).toBeHidden();
  await expect(page.locator('.bar')).toHaveCSS('position', 'static');
  await expect(page.locator('.lines').first()).toBeVisible();
  const [r, g, b] = await page.evaluate(() => getComputedStyle(document.querySelector('.lines')).color.match(/[\d.]+/g).map(Number));
  expect(Math.max(r, g, b)).toBeLessThan(80);
});

test('without an address the imprint page says so', async ({ page }) => {
  await page.goto(`${address.plain}en/imprint/`);
  await expect(page.locator('main')).toContainText('IMPRINT_URL');
  await expect(page.locator('main')).not.toContainText('Erika');
});

test('lanes end where they should', async ({ page }) => {
  for (const width of [320, 390, 768, 1100, 1440, 1920]) {
    await page.setViewportSize({ width, height: 850 });
    await page.goto(imprint.de);
    const gap = await page.evaluate(() => {
      const box = (q) => document.querySelector(q).getBoundingClientRect();
      const [stop, house] = [box('.halt'), box('.house')];
      const unit = house.width / 216;
      const door = { x: house.left + 59 * unit, top: house.top + 100 * unit, bottom: house.top + 154 * unit };
      const y = stop.top + stop.height / 2;
      return { x: Math.abs(stop.left + stop.width / 2 - door.x), inside: y > door.top && y < door.bottom };
    });
    expect(gap.x, `at ${width} px`).toBeLessThan(1);
    expect(gap.inside, `at ${width} px`).toBe(true);
  }
});

test('changing the language keeps the place and the night', async ({ page }) => {
  await page.goto(home.de);
  await page.locator('#day').click();
  await page.evaluate(() => document.querySelector('#security').scrollIntoView({ behavior: 'instant' }));
  const top = () => page.evaluate(() => Math.round(document.querySelector('#security').getBoundingClientRect().top));
  const before = await top();
  await page.locator('.lang a[lang=en]').click();
  await expect(page).toHaveURL(home.en);
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
  // The page finds its place once its script runs, a moment after the first lines in the head.
  await expect.poll(async () => Math.abs((await top()) - before)).toBeLessThan(20);
  await page.locator('footer a', { hasText: 'Privacy' }).click();
  await expect(page).toHaveURL(`${address.plain}en/privacy/`);
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
  expect(await page.evaluate(() => scrollY)).toBe(0);
  await page.locator('.home').click();
  await expect(page).toHaveURL(home.en);
});

test('styles of the page win over shared styles', async ({ page }) => {
  await page.goto(home.de);
  await expect(page.locator('.who')).toHaveCSS('height', '54px');
  await expect(page.locator('.cw')).toHaveCSS('height', '56px');
});

test('a section can be linked', async ({ page }) => {
  await page.goto(`${home.en}#download`);
  await expect(page.locator('#download h2')).toBeInViewport();
});

test('everything works with the keyboard', async ({ page, browserName }) => {
  const tab = browserName === 'webkit' ? 'Alt+Tab' : 'Tab'; // Safari's own way to reach links
  await page.goto(home.en);
  await page.keyboard.press(tab);
  await expect(page.locator('.skip')).toBeFocused();
  await expect(page.locator('.skip')).toBeInViewport();
  await page.keyboard.press('Enter');
  await expect(page).toHaveURL(/#chat$/);
  await page.locator('#lease').focus();
  await page.keyboard.press('Enter');
  await expect(page.locator('#lease')).toHaveAttribute('aria-expanded', 'true');
  await page.locator('#draft').fill('Hello');
  await page.keyboard.press('Enter');
  await expect(page.locator('.sent .b')).toHaveText('Hello');
  await page.locator('#join').focus();
  await page.keyboard.press('Enter');
  await expect(page.locator('#split')).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(page.locator('#join')).toBeFocused();
  await page.locator('#open').focus();
  await page.keyboard.press('Enter');
  await expect(page.locator('#lock')).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(page.locator('#open')).toBeFocused();

  await page.goto(imprint.en);
  const reached = [];
  for (let i = 0; i < 25; i++) {
    await page.keyboard.press(tab);
    reached.push(await page.evaluate(() => {
      const e = document.activeElement;
      return e === document.body ? null : { name: e.getAttribute('aria-label') ?? e.textContent, ring: getComputedStyle(e).outlineStyle !== 'none' };
    }));
  }
  const names = reached.filter(Boolean).map((r) => r.name);
  for (const name of ['Skip to content', 'DE, Deutsch', 'EN, English', 'Day or night', 'erika@beispiel.example', 'Privacy', 'GitHub']) expect(names).toContain(name);
  expect(reached.filter(Boolean).every((r) => r.ring)).toBe(true);
});

test('a mail reply goes to the mail lane', async ({ page }) => {
  await page.goto(home.de);
  await page.locator('.pill[data-way="2"]').click();
  await expect(page.locator('#draft')).toHaveAttribute('placeholder', 'Mail zu Mietvertrag');
  await page.locator('#draft').fill('Passt');
  await page.locator('.send').click();
  await expect(page.locator('.sent')).toHaveAttribute('data-lane', '2');
  await expect(page.locator('.sent strong')).toHaveText('Re: Entwurf Mietvertrag');
});

test('reduced motion: the picture is finished at once and stays still', async ({ browser }) => {
  const context = await browser.newContext({ reducedMotion: 'reduce' });
  const page = await context.newPage();
  await page.goto(home.de);
  const offsets = () => page.evaluate(() => [...document.querySelectorAll('#lanes .l')].map((l) => parseFloat(l.style.strokeDashoffset)));
  expect((await offsets()).length).toBe(10);
  expect((await offsets()).every((n) => Math.abs(n) < 1)).toBe(true);
  await page.locator('#join').click();
  expect(await page.evaluate(() => document.getAnimations().length)).toBe(0);
  await context.close();
});
