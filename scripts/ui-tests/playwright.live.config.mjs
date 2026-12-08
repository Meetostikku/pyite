// Live UI tests (README.md here): the same browser, but against the real UI in the VM, starting and
// stopping a small lab. Not run in CI. `npm run test:live` (PYITE_UI_LIVE=http://localhost:8080 by default).
import { defineConfig } from "@playwright/test";

export default defineConfig({
  testDir: "live",
  timeout: 600_000,
  expect: { timeout: 15_000 },
  workers: 1,
  reporter: [["list"], ["junit", { outputFile: "test-results/junit-ui-live.xml" }]],
  use: {
    baseURL: process.env.PYITE_UI_LIVE || "http://localhost:8080",
    viewport: { width: 1400, height: 900 },
    trace: "retain-on-failure",
    screenshot: "only-on-failure",
  },
});
