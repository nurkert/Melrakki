// SPDX-License-Identifier: AGPL-3.0-or-later
import { defineConfig, devices } from '@playwright/test';
import { address } from './tests/browser/pages.mjs';

export default defineConfig({
  testDir: 'tests/browser',
  outputDir: 'test-results/browser',
  fullyParallel: true,
  forbidOnly: !!process.env.CI,
  reporter: 'list',
  projects: [
    { name: 'chromium', use: devices['Desktop Chrome'] },
    { name: 'firefox', use: devices['Desktop Firefox'] },
    { name: 'webkit', use: devices['Desktop Safari'] },
  ],
  // The site without an imprint, with an invented one, and with a long one. tests/build.mjs builds them.
  webServer: [['dist', address.plain], ['test-results/with-imprint', address.full], ['test-results/with-long-imprint', address.long]].map(([folder, url]) => ({
    command: `node tests/serve.mjs ${folder} ${new URL(url).port}`, url, reuseExistingServer: false,
  })),
});
