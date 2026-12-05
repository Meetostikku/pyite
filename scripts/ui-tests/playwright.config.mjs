// UI tests for the PYITE web UI (README.md here). `npm test` starts a throwaway UI server (serve.py) on
// port 8099 with its own state folder, so the tests never touch your profiles, progress or labs.
import { defineConfig } from "@playwright/test";
import { existsSync } from "node:fs";

const PORT = Number(process.env.PYITE_UI_TEST_PORT || 8099);
const venv = new URL("../../.venv/bin/python", import.meta.url).pathname;
const PY = process.env.PYITE_PY || (existsSync(venv) ? venv : "python3");

export default defineConfig({
  testDir: "tests",
  timeout: 30_000,
  expect: { timeout: 8_000 },
  fullyParallel: false,          // one server, one state folder: tests that write progress run in order
  workers: 1,
  retries: process.env.CI ? 1 : 0,
  reporter: [["list"], ["junit", { outputFile: "test-results/junit-ui.xml" }], ["html", { open: "never" }]],
  use: {
    baseURL: `http://127.0.0.1:${PORT}`,
    viewport: { width: 1400, height: 900 },
    trace: "retain-on-failure",
    screenshot: "only-on-failure",
  },
  webServer: {
    command: `rm -rf .state && "${PY}" serve.py ${PORT} .state`,
    url: `http://127.0.0.1:${PORT}/api/areas`,
    reuseExistingServer: false,
    timeout: 30_000,
    stdout: "pipe",
  },
});
