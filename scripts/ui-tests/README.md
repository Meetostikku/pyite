# UI tests

Browser tests of the PYITE web UI, with [Playwright](https://playwright.dev/) (Apache-2.0).

## The everyday set: `npm test`

```bash
cd scripts/ui-tests
npm ci            # once
npm test          # about a minute
```

`npm test` starts its own throwaway UI server ([serve.py](serve.py)) on port 8099 and points a headless
Chromium at it. That server serves the real UI and the real course, but:

- everything it writes (learners, progress, run state, labs saved from the builder) goes to `.state/<port>/`
  here, wiped at the start of each run, so your own learners and labs are never touched;
- it needs no VM, no containers and no root: a stand-in `docker` answers "nothing running", so every
  lab shows as stopped.

So it covers what a learner sees and clicks without a running network: the home page and the Labs
drawer, learners (add, switch, rename, delete, progress kept apart), reading lessons, a lab page
(workbook, paste buttons, glossary notes, topology, node labels, legend, hover notes, Layers menu,
layout presets, Panels menu), every stage card in every reading lesson stepped through with no label
covering another (`stage-overlap.spec.mjs`), every figure type drawn in a real lesson
(`figures.spec.mjs`), a module check-in, the lab builder, and one lab from every module
opening without errors. Any error the page throws or logs fails the test.

CI runs it on every push (the `ui` job in `.gitea/workflows/ci.yml`). Results: `npm run report`, or the
`ui-<commit>` artifact in CI (traces and screenshots of failures).

## The live set: `npm run test:live`

Runs against the real UI in the VM (`http://localhost:8080`, or `PYITE_UI_LIVE`) and drives a small lab
(the l2-security series, four hosts) from start to stop: Start, checks fail, Apply solution, checks
pass, a test runs, Next lab ▶ without a redeploy, Reset, Stop. It takes under a minute, refuses to
run while any other lab is up (it never stops someone else's lab), and leaves the VM as it found it.
Not in CI; run it before a release (P13) or after changing how labs start and stop.

## Writing a test

- Specs are in `tests/` (everyday) and `live/` (live). Use the helpers in `tests/fixtures.mjs`:
  `test` and `expect` from there fail on page errors and skip the first-visit name prompt
  (`test.use({askName: true})` keeps it), `openLab(page, id)` waits for the topology.
- Click and type like a learner. Reach into page state (`cy`, `lab`) only to check what is drawn.
- Clean up learners you add (the `api` helpers), so tests don't depend on order.

## Also here

[gui-server.mjs](gui-server.mjs) and [gui.mjs](gui.mjs) are the learner-only browser driver for the
local-model GUI tester (`docs/prompts/LAB_TESTER_GUI.md`), not part of these tests.
