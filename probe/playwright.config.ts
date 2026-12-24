import { defineConfig, devices } from '@playwright/test';

// Mobile viewport + stock mobile UA: the probe must see what the app sees.
// A desktop UA gets a different Instagram and a different YouTube, and would
// happily pass while the real product was broken.
export default defineConfig({
  testDir: '.',
  timeout: 60_000,
  expect: { timeout: 15_000 },
  retries: 1,
  reporter: [['list'], ['json', { outputFile: 'results.json' }]],
  use: {
    ...devices['iPhone 14'],
    // PROBE_DEVICE=ipad: what the app's web view asks for on an iPad (mobile content mode).
    ...(process.env.PROBE_DEVICE === 'ipad'
      ? {
          viewport: { width: 1024, height: 1300 },
          userAgent:
            'Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148',
        }
      : {}),
    locale: 'en-US',
    screenshot: 'only-on-failure',
  },
});
