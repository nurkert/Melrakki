// SPDX-License-Identifier: AGPL-3.0-or-later
// Drives Element Web in Chrome. Every line on the standard input is one step, such as
// {"do":"sendText","text":"hello"}, and gives one line back: {"value":…} or {"error":…}.
// At the end of the input the browser ends, and a last line lists the addresses it called.
// With ELEMENT_PICTURES, a folder, a step that fails leaves a picture there.
import {spawn} from 'node:child_process';
import {mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {createInterface} from 'node:readline';

const {HOMESERVER, ELEMENT, ELEMENT_FILES, ELEMENT_PICTURES} = process.env;
if (!ELEMENT || !ELEMENT_FILES) throw new Error('run it through tool/with_element.sh');
const profile = mkdtempSync(join(ELEMENT_FILES, 'profile-'));
const netLog = join(profile, 'net-log.json');
const chrome = spawn(
  process.env.CHROME ||
    (process.platform === 'darwin' ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' : 'google-chrome'),
  [
    '--headless=new',
    // Commands come through a pipe, so no port is open and the browser ends with this program.
    '--remote-debugging-pipe',
    `--user-data-dir=${profile}`,
    // Every name and address but this one leads nowhere.
    '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1',
    '--no-proxy-server',
    `--log-net-log=${netLog}`,
    '--disable-background-networking',
    '--disable-breakpad',
    '--disable-component-update',
    '--disable-default-apps',
    '--disable-domain-reliability',
    '--disable-extensions',
    '--disable-sync',
    '--metrics-recording-only',
    '--no-first-run',
    '--no-pings',
    '--password-store=basic',
    '--use-mock-keychain',
    '--lang=en-GB',
    // High enough for a whole chat, because only what is near the window is drawn.
    '--window-size=1400,4000',
    'about:blank',
  ],
  {stdio: ['ignore', 'ignore', 'ignore', 'pipe', 'pipe']},
);
const ended = new Promise((resolve) => {
  chrome.on('exit', resolve);
  chrome.on('error', resolve);
});

const waiting = new Map();
const listeners = [];
let lastId = 0;
let rest = Buffer.alloc(0);
chrome.stdio[4].on('data', (chunk) => {
  rest = Buffer.concat([rest, chunk]);
  for (let end; (end = rest.indexOf(0)) >= 0; rest = rest.subarray(end + 1)) {
    const message = JSON.parse(rest.subarray(0, end));
    if (message.id) {
      const asked = waiting.get(message.id);
      waiting.delete(message.id);
      if (message.error) asked?.reject(new Error(`${asked.method}: ${message.error.message}`));
      else asked?.resolve(message.result);
    } else for (const listener of listeners) listener(message);
  }
});
chrome.stdio[3].on('error', () => {});
/** Why no call is answered any more. */
let gone;
ended.then(() => {
  gone = new Error(`the browser ended: ${chrome.exitCode ?? chrome.signalCode ?? 'it did not start'}`);
  for (const {reject} of waiting.values()) reject(gone);
});
let session;
async function call(method, params = {}) {
  if (gone) throw gone;
  const id = ++lastId;
  let limit;
  try {
    return await new Promise((resolve, reject) => {
      waiting.set(id, {resolve, reject, method});
      // A page that crashed answers nothing, while its browser lives on.
      limit = setTimeout(() => reject(new Error(`${method}: no answer`)), 20000);
      chrome.stdio[3].write(JSON.stringify({id, method, params, sessionId: session}) + '\0');
    });
  } finally {
    clearTimeout(limit);
    waiting.delete(id);
  }
}
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Asks until [probe] returns something. */
async function until(what, probe) {
  let last;
  for (const end = Date.now() + 40000; Date.now() < end; await sleep(50)) {
    try {
      const found = await probe();
      if (found) return found;
      last = undefined;
    } catch (error) {
      if (gone) throw gone;
      last = error; // The page changes under our hands.
    }
  }
  throw new Error(`did not come: ${what}${last ? ` (${last.message})` : ''}`);
}

// --- Finding things as a screen reader does ---

const fits = (wanted, name) => (wanted instanceof RegExp ? wanted.test(name) : wanted === name);
const allNodes = async () => (await call('Accessibility.getFullAXTree')).nodes;
const nodes = async () => (await allNodes()).filter((node) => !node.ignored);
const nameOf = (node) => (node.name?.value ?? '').trim();
const isDisabled = (node) => !!node.properties?.find((p) => p.name === 'disabled')?.value?.value;

/** Everything with this role and name, on the whole page or inside of [within]. */
async function look(role, name, within) {
  const all = await allNodes();
  const byId = new Map(all.map((node) => [node.nodeId, node]));
  const isInside = (node) => {
    for (let at = node; at; at = byId.get(at.parentId)) if (at.nodeId === within.nodeId) return true;
    return false;
  };
  return all.filter(
    (node) => !node.ignored && node.role?.value === role && fits(name, nameOf(node)) && (!within || isInside(node)),
  );
}
const find = (role, name) => until(`${role} ${name}`, async () => (await look(role, name))[0]);

/** Calls [action] in the page with the element of [node] as `this`. */
async function on(node, action, ...values) {
  const {object} = await call('DOM.resolveNode', {backendNodeId: node.backendDOMNodeId});
  const {result, exceptionDetails} = await call('Runtime.callFunctionOn', {
    objectId: object.objectId,
    functionDeclaration: String(action),
    arguments: values.map((value) => ({value})),
    returnByValue: true,
    awaitPromise: true,
  });
  if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
  return result.value;
}

async function evaluate(action, ...values) {
  const {result, exceptionDetails} = await call('Runtime.evaluate', {
    expression: `(${action})(...${JSON.stringify(values)})`,
    returnByValue: true,
    awaitPromise: true,
  });
  if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
  return result.value;
}

/** Presses the middle of a thing once it rests, can be pressed and nothing lies above it. */
async function click(role, name, within) {
  let before;
  await until(`a press on ${role} ${name}`, async () => {
    const node = (await look(role, name, within && (await within())))[0];
    if (!node || isDisabled(node)) return false;
    const spot = await on(node, function () {
      this.scrollIntoView({block: 'nearest', behavior: 'instant'});
      const {left, top, width, height} = this.getBoundingClientRect();
      const x = left + width / 2;
      const y = top + height / 2;
      const above = document.elementFromPoint(x, y);
      // The picture of a choice lies above its field.
      const isFree = !!above && (this.contains(above) || !!above.closest('label')?.contains(this));
      return {x, y, isFree};
    });
    const rests = before && before.x === spot.x && before.y === spot.y;
    before = spot;
    if (!rests || !spot.isFree) return false;
    for (const type of ['mouseMoved', 'mousePressed', 'mouseReleased']) {
      const button = type === 'mouseMoved' ? 'none' : 'left';
      await call('Input.dispatchMouseEvent', {type, x: spot.x, y: spot.y, button, clickCount: 1});
    }
    return true;
  });
}

async function fill(name, text, within) {
  await click('textbox', name, within);
  await call('Input.insertText', {text});
}

async function pressEnter() {
  const key = {key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13};
  await call('Input.dispatchKeyEvent', {type: 'keyDown', text: '\r', ...key});
  await call('Input.dispatchKeyEvent', {type: 'keyUp', ...key});
}

// --- What a person does and sees ---

const composer = /^Send (a|an unencrypted) message…$/;
const threadComposer = /^(Reply to (unencrypted )?thread|Send (a|an unencrypted) message)…$/;
/** The thread is beside the chat, with the same names. */
const thread = () => look('complementary', '').then((found) => found[0] ?? Promise.reject(new Error('no thread')));

const signedIn = () => look('navigation', 'Room list').then((found) => found[0]);

/** Chats of the list. In a list without sections they are options. */
const listed = async (name) => [...(await look('button', name)), ...(await look('option', name))];

/** The messages on the screen, the oldest first, of the chat or of the open thread. */
const read = (isThread) =>
  evaluate((isThread) => {
    let sender;
    return [...document.querySelectorAll('[data-event-id]')]
      .filter((tile) => !!tile.closest('aside') === isThread)
      .map((tile) => {
        // Named only above the first of several.
        sender = tile.querySelector('[title^="@"]')?.title ?? sender;
        const body = tile.querySelector('[data-testid="event-tile-slot-body"]') ?? tile;
        return {
          id: tile.dataset.eventId,
          sender,
          text: body.innerText.trim(),
          quote: tile.querySelector('blockquote')?.innerText.trim() ?? null,
          summary: tile.querySelector('button[aria-label="Open thread"]')?.innerText.trim() ?? null,
          reactions: [...tile.querySelectorAll('[role=toolbar] [role=button], [role=toolbar] button')]
            .map((button) => button.innerText.trim())
            .filter((text) => /\p{Extended_Pictographic}/u.test(text)),
          // Only pictures that were loaded and can be seen.
          pictures: [...body.querySelectorAll('img:not([aria-hidden])')]
            .filter((picture) => picture.complete && picture.naturalWidth > 0 && picture.checkVisibility({checkOpacity: true}))
            .map((picture) => ({
              name: picture.alt,
              width: picture.naturalWidth,
              height: picture.naturalHeight,
              source: picture.src.split(':')[0],
            })),
          choices: [...body.querySelectorAll('input[type=radio]')].map((choice) => choice.getAttribute('aria-label')),
        };
      });
  }, isThread);

async function send(field, text, isThread) {
  const user = await evaluate(() => localStorage.getItem('mx_user_id'));
  const before = new Set((await read(isThread)).map((tile) => tile.id));
  await fill(field, text, isThread ? thread : undefined);
  await pressEnter();
  // Its first ID is only for this computer.
  const mine = ({id, sender, text: shown}) =>
    shown === text && sender === user && id.startsWith('$') && !before.has(id);
  return (await until(`the sent ${text}`, async () => (await read(isThread)).find(mine))).id;
}

/** Points at a message of the open thread until its [button] is there. */
const pointInThread = (id, button) =>
  until('the message', async () => {
    const spot = await evaluate((id) => {
      const {left, top, height} = document.querySelector(`aside [data-event-id="${id}"]`).getBoundingClientRect();
      return {x: left + 100, y: top + height / 2};
    }, id);
    await call('Input.dispatchMouseEvent', {type: 'mouseMoved', ...spot});
    return (await look('button', button, await thread())).length;
  });

/** The same for a message of the chat. */
const point = (id, button) =>
  until('the message', async () => {
    const spot = await evaluate((id) => {
      const tile = document.querySelector(`[data-event-id="${id}"]`);
      tile.scrollIntoView({block: 'center', behavior: 'instant'});
      const {left, top, height} = tile.getBoundingClientRect();
      return {x: left + 100, y: top + height / 2};
    }, id);
    // It can have come below a mouse that rests, and then hears of none.
    await call('Input.dispatchMouseEvent', {type: 'mouseMoved', x: 1, y: 1});
    await call('Input.dispatchMouseEvent', {type: 'mouseMoved', ...spot});
    return (await look('button', button)).length;
  });

/** What is made of every value in the answers of the server, before Element sees them. */
const changes = [];

async function changeAnswers(change) {
  if (changes.push(change) > 1) return;
  listeners.push(async ({method, params}) => {
    if (method !== 'Fetch.requestPaused') return;
    const {requestId, responseStatusCode, responseHeaders} = params;
    const isJson = responseHeaders?.some((h) => /^content-type$/i.test(h.name) && h.value.includes('json'));
    try {
      if (responseStatusCode !== 200 || !isJson) return await call('Fetch.continueRequest', {requestId});
      const {body, base64Encoded} = await call('Fetch.getResponseBody', {requestId});
      const text = Buffer.from(body, base64Encoded ? 'base64' : 'utf8').toString();
      const changed = JSON.stringify(
        JSON.parse(text, (key, value) => changes.reduce((value, change) => change(key, value), value)),
      );
      await call('Fetch.fulfillRequest', {
        requestId,
        responseCode: 200,
        responseHeaders: responseHeaders.filter(({name}) => !/^content-(length|encoding)$/i.test(name)),
        body: Buffer.from(changed).toString('base64'),
      });
    } catch (error) {
      complaints.push(`unchanged: ${params.request.url} ${error.message}`);
      // Never leave it waiting. This fails too when the page was loaded anew.
      await call('Fetch.continueRequest', {requestId}).catch(() => {});
    }
  });
  await call('Fetch.enable', {patterns: [{urlPattern: `${HOMESERVER}/*`, requestStage: 'Response'}]});
}

async function openEncryption() {
  // The address stays after the settings are closed, and only a change opens them.
  await evaluate(() => void (location.hash = '#/home'));
  await until('the start page', async () => !(await look('textbox', composer)).length);
  await evaluate(() => void (location.hash = '#/settings'));
  await click('tab', 'Encryption');
}

async function closeSettings() {
  await click('button', /^Close( dialog)?$/);
  await until('the end of the settings', async () => !(await look('tab', 'Encryption')).length);
  // Otherwise they are open again after the page was loaded anew.
  await evaluate(() => void (location.hash = '#/home'));
}

const steps = {
  /** Returns whether Element first wants to have this device confirmed. */
  async signIn({user, password}) {
    // Element goes to its first page when it has started, whatever was asked before.
    await until('the sign-in', async () => {
      if ((await look('textbox', 'Username')).length) return true;
      await evaluate(() => void (location.hash = '#/login'));
      await sleep(500);
      return false;
    });
    await fill('Username', user);
    await fill('Password', password);
    await click('button', 'Sign in');
    return until('the end of the sign-in', async () => {
      if ((await look('heading', 'Confirm your digital identity')).length) return {mustConfirm: true};
      return (await signedIn()) && {mustConfirm: false};
    });
  },

  async confirmWithKey({key}) {
    await click('button', 'Use recovery key');
    await fill('Recovery key', key);
    await click('button', 'Continue');
    await click('button', 'Done');
    await until('the chats', signedIn);
  },

  compare: () => click('button', 'Use another device'),

  /** The names of the pictures to be compared. */
  pictures: () =>
    until('the pictures', async () => {
      if ((await look('button', 'Start')).length) await click('button', 'Start');
      if (!(await look('button', 'They match')).length) return;
      return evaluate(() => document.querySelector('[role=dialog]').innerText);
    }),

  async answer({isSame}) {
    await click('button', isSame ? 'They match' : "They don't match");
    await click('button', 'Got it');
    if (isSame) await until('the chats', signedIn);
  },

  /** Accepts the invitation if there is one. */
  async openChat({id}) {
    // Away from the chat that is open now, or its field would be taken for the new one.
    await evaluate(() => void (location.hash = '#/home'));
    await until('the start page', async () => !(await look('textbox', composer)).length);
    await evaluate((id) => void (location.hash = `#/room/${id}`), id);
    const invited = /^(Accept|Start chatting)$/;
    const isInvited = await until('the chat', async () => {
      if ((await look('button', invited)).length) return {value: true};
      return (await look('textbox', composer)).length && {value: false};
    });
    if (isInvited.value) await click('button', invited);
    await find('textbox', composer);
  },

  sendText: ({text}) => send(composer, text, false),

  readTimeline: () => read(false),

  /** Opens the thread below a message. */
  async openThread({id}) {
    const tile = `[data-event-id="${id}"]`;
    await until('the message', async () => {
      const spot = await evaluate((tile) => {
        const found = document.querySelector(tile);
        found?.scrollIntoView({block: 'center', behavior: 'instant'});
        const {left, top, height} = found.getBoundingClientRect();
        return {x: left + 100, y: top + height / 2};
      }, tile);
      await call('Input.dispatchMouseEvent', {type: 'mouseMoved', ...spot});
      return (await look('button', 'Reply in thread')).length;
    });
    await click('button', 'Reply in thread');
    await until('the thread', async () => (await look('textbox', threadComposer, await thread())).length);
  },

  sendInThread: ({text}) => send(threadComposer, text, true),

  /** Answers one message of the open thread. */
  async answerInThread({id, text}) {
    await pointInThread(id, 'Reply');
    await click('button', 'Reply', thread);
    return send(threadComposer, text, true);
  },

  /** Changes an own message of the open thread. */
  async editInThread({id, text}) {
    await pointInThread(id, 'Edit');
    await click('button', 'Edit', thread);
    await click('textbox', 'Edit message', thread);
    await evaluate(() => document.execCommand('selectAll'));
    await call('Input.insertText', {text});
    const before = steps.calls({part: '/send/'});
    await click('button', 'Save', thread);
    // It shows the new words before it sends them.
    await until('the sent edit', () => steps.calls({part: '/send/'}) > before);
  },

  async reactInThread({id, symbol}) {
    await pointInThread(id, 'React');
    await click('button', 'React', thread);
    // Among the few for one press, so it must be one of them.
    await click('checkbox', new RegExp(`^${symbol}`, 'u'));
  },

  async deleteInThread({id}) {
    await pointInThread(id, 'Options');
    await click('button', 'Options', thread);
    await click('menuitem', 'Remove');
    await click('button', /^(Remove|Continue)$/);
  },

  readThread: () => read(true),

  async vote({question, choice}) {
    const poll = () => look('group', `Poll ${question}`).then((found) => found[0]);
    const escaped = choice.replace(/[^\p{L}\p{N} ]/gu, '\\$&');
    await click('radio', new RegExp(`^Option \\d+, ${escaped}(,|$)`), poll);
  },

  /** Starts a poll, and returns its ID once the server has it. */
  async startPoll({question, options, isHidden}) {
    const before = new Set((await read(false)).map((tile) => tile.id));
    await click('button', 'More options');
    await click('menuitem', 'Poll');
    const form = () => look('dialog', /Create poll/i).then((found) => found[0]);
    if (isHidden) {
      const node = await until('the kind of poll', async () => (await look('combobox', /^/, await form()))[0]);
      await on(node, function () {
        this.value = [...this.options].find((option) => /Closed/.test(option.text)).value;
        this.dispatchEvent(new Event('change', {bubbles: true}));
      });
      await until('the hint', () => evaluate(() => /only revealed when you end/.test(document.body.innerText)));
    }
    await fill(/Question or topic/, question, form);
    for (const [i, option] of options.entries()) {
      if (i > 1) await click('button', 'Add option', form);
      await fill(`Option ${i + 1}`, option, form);
    }
    await click('button', 'Create Poll', form);
    const isNew = ({id, choices}) => choices.length === options.length && id.startsWith('$') && !before.has(id);
    return (await until('the sent poll', async () => (await read(false)).find(isNew))).id;
  },

  /** Ends the own poll [id]. */
  async endPoll({id}) {
    await point(id, 'Options');
    await click('button', 'Options');
    await click('menuitem', 'End Poll');
    const question = () => look('dialog', 'End Poll').then((found) => found[0]);
    await click('button', 'End Poll', question);
    await until('the end of the question', async () => !(await question()));
  },

  /** Gives the own poll [id] another question. */
  async changePoll({id, question}) {
    await point(id, 'Edit');
    await click('button', 'Edit');
    const form = () => look('dialog', /Edit poll/i).then((found) => found[0]);
    await click('textbox', /Question or topic/, form);
    await evaluate(() => document.activeElement.select());
    await call('Input.insertText', {text: question});
    await click('button', 'Done', form);
    await until('the end of the form', async () => !(await form()));
  },

  /** The number beside each chat in the list, by its name. */
  unread: async () =>
    Object.fromEntries(
      (await listed(/^Open room /)).map((node) => {
        const [, name, count] = /^Open room (.*?)(?: with (\d+) unread messages?.*?)?\.?$/.exec(nameOf(node));
        return [name, Number(count ?? 0)];
      }),
    ),

  /** The chats with unread threads, which the list does not count. */
  async unreadThreads() {
    // Beside the list, not the button of the open chat.
    const beside = async () => (await look('navigation', 'Spaces'))[0];
    await click('button', /^Threads\b/, beside);
    const names = [];
    for (const part of ['My threads', 'Other threads']) {
      await click('tab', part);
      await sleep(300);
      const menu = (await look('menu', /./))[0];
      names.push(...(await look('menuitem', /./, menu)).map(nameOf));
    }
    const key = {key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27};
    await call('Input.dispatchKeyEvent', {type: 'keyDown', ...key});
    await call('Input.dispatchKeyEvent', {type: 'keyUp', ...key});
    await until('the end of the overview', async () => !(await look('menu', /./)).length);
    return names;
  },

  /** Reads a chat from the menu of the list, without opening it. */
  async markAsRead({name}) {
    const [row] = await listed(new RegExp(`^Open room ${name}\\b`));
    const spot = await on(row, function () {
      const {left, top, width, height} = this.getBoundingClientRect();
      return {x: left + width / 2, y: top + height / 2};
    });
    for (const type of ['mousePressed', 'mouseReleased']) {
      await call('Input.dispatchMouseEvent', {type, ...spot, button: 'right', clickCount: 1});
    }
    await click('menuitem', 'Mark as read');
  },

  /** What it tells without being asked: titles, dialogs, hints and the chats, and [part] if it shows it. */
  async notices({part}) {
    const said = [];
    for (const role of ['heading', 'dialog', 'alertdialog', 'alert', 'status']) {
      for (const node of await look(role, /^/)) {
        const text = await on(node, function () {
          return this.checkVisibility() ? this.innerText.trim() : '';
        });
        if (text) said.push(`${role}: ${text}`);
      }
    }
    for (const node of await listed(/^Open room /)) said.push(`chat: ${nameOf(node)}`);
    if (await evaluate((part) => document.body.innerText.includes(part), part)) said.push(`shows ${part}`);
    return said;
  },

  /** Puts away one hint after the other, of which only one is shown at a time, and returns their titles. */
  async putAwayHints() {
    const titles = [];
    const dismiss = /^(Dismiss|Later|Not now|Yes, it was me|OK)$/;
    /** The first alert with a title; others are empty places for one. */
    const top = async () => {
      for (const hint of await look('alert', /^/)) {
        const title = (await look('heading', /./, hint))[0];
        if (title) return {hint, title: nameOf(title)};
      }
    };
    for (let quiet = 0; quiet < 8; await sleep(500)) {
      // A dialog that tells of something new lies above the hints and hides them.
      const news = (await look('dialog', /^/))[0];
      if (news && (await look('button', 'Ok', news)).length) {
        titles.push(`dialog: ${nameOf((await look('heading', /./, news))[0])}`);
        await click('button', 'Ok');
        await until('the end of the dialog', async () => !(await look('dialog', /^/)).length);
        quiet = 0;
        continue;
      }
      const {title} = (await top()) ?? {};
      if (!title) {
        quiet++;
        continue;
      }
      if (titles.length === 10) throw new Error(`hints without an end: ${titles}`);
      quiet = 0;
      titles.push(title);
      await click('button', dismiss, async () => (await top()).hint);
      await until('the next hint', async () => (await top())?.title !== title);
    }
    return titles;
  },

  /** What the settings say about encryption, where it tells of trouble with its stored keys. */
  async encryptionPage() {
    await openEncryption();
    // Its parts come one after the other.
    let text = '';
    await until('the page', async () => {
      const before = text;
      text = await evaluate(() => document.querySelector('[role=dialog]')?.innerText.trim() ?? '');
      await sleep(1000);
      return text && text === before;
    });
    await closeSettings();
    return text;
  },

  /** Makes a new recovery key as a person does, and returns it. */
  async changeRecoveryKey() {
    await openEncryption();
    await click('button', 'Change recovery key');
    const key = await until('the new key', () =>
      evaluate(() => /\bEs[1-9A-HJ-NP-Za-km-z]{2}(\s[1-9A-HJ-NP-Za-km-z]{4}){11}\b/.exec(document.body.innerText)?.[0]),
    );
    await click('button', 'Continue');
    await fill(/^(Enter r|R)ecovery key$/, key);
    await click('button', 'Confirm new recovery key');
    await until('the end of the change', async () => !(await look('button', 'Confirm new recovery key')).length);
    await closeSettings();
    return key;
  },

  /** Replaces the identity of the account as a person does. */
  async resetIdentity({password}) {
    await openEncryption();
    await click('button', 'Reset digital identity');
    await click('button', 'Continue');
    await until('the password or the end', async () => {
      if ((await look('textbox', /password/i)).length) return true;
      return (await look('button', 'Reset digital identity')).length;
    });
    if ((await look('textbox', /password/i)).length) {
      await fill(/password/i, password);
      await pressEnter();
    }
    await find('button', 'Reset digital identity');
    await closeSettings();
  },

  /** How often the page asked for addresses that contain [part]. */
  calls: ({part}) => asked.filter((url) => url.includes(part)).length,

  /** Settings of this device that are switched on. */
  async switchOn({settings, experiments}) {
    await evaluate(
      (settings, experiments) => {
        const own = JSON.parse(localStorage.getItem('mx_local_settings') ?? '{}');
        for (const name of settings) own[name] = true;
        localStorage.setItem('mx_local_settings', JSON.stringify(own));
        for (const name of experiments) localStorage.setItem(`mx_labs_feature_${name}`, 'true');
      },
      settings,
      experiments,
    );
    await steps.reload();
  },

  async reload() {
    await call('Page.reload');
    await until('the end of the old page', async () => !(await signedIn()));
    await until('the chats', signedIn);
  },

  /** Believes the field [name] of an event more than the time the server gave it. */
  takeTimesFrom: ({name}) =>
    changeAnswers((_, value) =>
      typeof value?.content?.[name] === 'number' ? {...value, origin_server_ts: value.content[name]} : value,
    ),

  /** Synapse says that it makes no previews of links. Element asks it only without that. */
  offerPreviews: () =>
    changeAnswers((key, value) => (/^(m|io\.element\.msc4452)\.preview_url$/.test(key) ? {enabled: true} : value)),

  /** Writes down what is on the screen, for somebody who looks for a fault. */
  async look({name}) {
    if (!ELEMENT_PICTURES) return;
    const {data} = await call('Page.captureScreenshot', {format: 'png'});
    writeFileSync(join(ELEMENT_PICTURES, `${name}.png`), Buffer.from(data, 'base64'));
    const named = (await nodes()).filter(nameOf).map((node) => `${node.role.value}: ${nameOf(node)}`);
    writeFileSync(join(ELEMENT_PICTURES, `${name}.txt`), [...named, '', ...complaints].join('\n'));
  },
};

const asked = [];
const complaints = [];
listeners.push(({method, params}) => {
  if (method === 'Network.requestWillBeSent' && params.request.method !== 'OPTIONS') asked.push(params.request.url);
  if (method === 'Runtime.consoleAPICalled' && /^(error|warning)$/.test(params.type)) {
    complaints.push(params.args.map((arg) => arg.value ?? arg.description).join(' '));
  }
  if (method === 'Runtime.exceptionThrown') complaints.push(params.exceptionDetails.exception?.description);
});

async function start() {
  const {targetInfos} = await call('Target.getTargets');
  const page = targetInfos.find((target) => target.type === 'page');
  ({sessionId: session} = await call('Target.attachToTarget', {targetId: page.targetId, flatten: true}));
  for (const part of ['Page', 'Runtime', 'Network', 'DOM', 'Accessibility']) await call(`${part}.enable`);
  await call('Page.navigate', {url: ELEMENT});
}

/**
 * Every address the browser called, as Chrome itself wrote it down: a TCP connection it tried, or
 * UDP that was really sent. Chrome also asks the system for the way to a public IPv6 address, to
 * learn whether there is one. That sends nothing and is listed apart.
 */
function calledAddresses() {
  const {constants, events} = JSON.parse(readFileSync(netLog, 'utf8'));
  const {TCP_CONNECT_ATTEMPT, UDP_CONNECT, UDP_BYTES_SENT} = constants.logEventTypes;
  if ([TCP_CONNECT_ATTEMPT, UDP_CONNECT, UDP_BYTES_SENT].includes(undefined)) throw new Error('unknown kind of log');
  const tcp = new Set();
  const udp = new Map();
  const sending = new Set();
  for (const {type, source, params} of events) {
    if (type === TCP_CONNECT_ATTEMPT && params?.address) tcp.add(params.address);
    if (type === UDP_CONNECT && params?.address) udp.set(source.id, params.address);
    if (type === UDP_BYTES_SENT) sending.add(source.id);
  }
  const called = new Set([...tcp, ...[...sending].map((id) => udp.get(id) ?? 'unknown')]);
  return {called: [...called], lookedUp: [...new Set(udp.values())].filter((address) => !called.has(address))};
}

const say = (answer) => process.stdout.write(JSON.stringify(answer) + '\n');
let status = 0;
try {
  await start();
  say({value: chrome.pid});
  for await (const line of createInterface({input: process.stdin})) {
    const {do: name, ...values} = JSON.parse(line);
    try {
      if (!Object.hasOwn(steps, name)) throw new Error(`no step ${name}`);
      say({value: (await steps[name](values)) ?? null});
    } catch (error) {
      await steps.look({name: `failed-${name}-${Date.now()}`}).catch(() => {});
      say({error: error.message});
    }
  }
  // Nobody can vouch for its own log then.
  if (gone) throw gone;
  session = undefined;
  await Promise.race([call('Browser.close').catch(() => {}), ended]);
  await Promise.race([ended, sleep(10000)]);
  say(calledAddresses());
} catch (error) {
  say({error: String(error.message)});
  status = 1;
} finally {
  if (chrome.exitCode === null) chrome.kill('SIGKILL');
  await ended;
  rmSync(profile, {recursive: true, force: true, maxRetries: 5, retryDelay: 200});
}
process.exit(status);
