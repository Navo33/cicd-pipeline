import { defineConfig, devices } from '@playwright/test';

const baseURL = process.env.STAGING_URL;

if (!baseURL) {
  throw new Error('STAGING_URL is not set. Run with STAGING_URL=http://<host>:<port> pnpm test:acceptance');
}

export default defineConfig({
  testDir: 'tests/e2e',
  timeout: 30000,
  retries: process.env.CI ? 1 : 0,
  reporter: [['list'], ['html', { open: 'never' }]],
  use: {
    baseURL,
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
  },
  projects: [
    {
      name: 'chromium',
      use: { ...devices['Desktop Chrome'], channel: process.env.PLAYWRIGHT_CHANNEL },
    },
  ],
});
