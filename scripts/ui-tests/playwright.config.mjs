// UI tests for the PYITE web UI (README.md here). `npm test` starts a throwaway UI server (serve.py) on
// port 8099 with its own state folder, so the tests never touch your profiles, progress or labs.
import { defineConfig } from "@playwright/test";
import { existsSync } from "node:fs";

const PORT = Number(process.env.PYITE_UI_TEST_PORT || 8099);
const venv = new URL("../../.venv/bin/python", import.meta.url).pathname;
const PY = process.env.PYITE_PY || (existsSync(venv) ? venv : "python3");

export default defineConfig({
  testDir: "tests",
  // CI runs up to 4 jobs at once on one Mac (runner capacity 4): under that load a save or an import that
  // takes 1-2 s alone can take over 8, so CI waits longer (#101). Locally the short waits catch slowness.
  timeout: process.env.CI ? 120_000 : 30_000,   // #1498: the shared Mac runs ~20 agent sessions too
  expect: { timeout: process.env.CI ? 40_000 : 8_000 },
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
    // one state folder per port: parallel runs in one checkout must not wipe each other's (Gitea #79)
    command: `rm -rf .state/${PORT} && "${PY}" serve.py ${PORT} .state/${PORT}`,
    url: `http://127.0.0.1:${PORT}/api/areas`,
    reuseExistingServer: false,
    timeout: 240_000,  // serve.py loads the whole course before it answers; a loaded Mac took over 90 s (Gitea #1579)
    stdout: "pipe",
  },
});
