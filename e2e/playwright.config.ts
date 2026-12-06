import { defineConfig, devices } from '@playwright/test';

// Runs against the e2e stack: make e2e-stack-up && make e2e-web.
export default defineConfig({
  testDir: '.',
  // A login waits for the next TOTP step, which can take 30 s.
  timeout: 180_000,
  workers: 1,
  fullyParallel: false,
  retries: 0,
  use: {
    baseURL: process.env.E2E_BASE_URL ?? 'http://localhost:28088',
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
  },
  projects: [
    {
      name: 'chromium',
      use: { ...devices['Desktop Chrome'], viewport: { width: 1280, height: 900 } },
    },
  ],
});
