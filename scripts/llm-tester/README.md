# Local-model lab tester

A local LLM works through one lab as a learner would, then reports where the workbook and the real
network disagree. It runs on this Mac with no cloud calls and no quota.

- **Model:** `gpt-oss:20b` (Apache-2.0) via Ollama (MIT), with a 32k context (`Modelfile.tester` →
  `pyite-tester`). Driven by OpenCode (MIT).
- **Prompt:** [docs/prompts/LAB_TESTER.md](../../docs/prompts/LAB_TESTER.md).
- **Permissions** (`opencode.json`): every shell command is refused except `limactl shell pyite …`;
  no file edits or writes, no web. Chained commands (`… && other`) are refused too (tested 2026-11-24).
  The model is pinned to the local Ollama model, and sharing is off, so lab content stays on this Mac.

## Run

The runtime folder is `~/Workspace/pyite-llm` (outside the repo, so the model can't read `solution/`):

```bash
mkdir -p ~/Workspace/pyite-llm && cp scripts/llm-tester/{run-test.sh,opencode.json,Modelfile.tester} docs/prompts/LAB_TESTER.md ~/Workspace/pyite-llm/
cd ~/Workspace/pyite-llm && mv LAB_TESTER.md TESTER.md && ollama create pyite-tester -f Modelfile.tester && opencode reload
./run-test.sh ospf-adjacencies-hellos ospf-adjacencies/01-hellos
```

Watch with `tail -f logs/<lab>.log`, or open the lab in the PYITE UI. The report lands in `reports/<lab>.md`.
`run-test.sh` re-prompts the same session until the report appears (small models stop early).

### Two testers at once

Ollama serves two requests from one loaded model when `OLLAMA_NUM_PARALLEL=2` is set for its service.
With Homebrew that's the `EnvironmentVariables` dict in `~/Library/LaunchAgents/sh.brew.ollama.plist`
(`brew services restart ollama` can rewrite that file, so check it afterwards). gpt-oss:20b with two
32k contexts is ~12 GB; next to the 16 GB VM a 36 GB Mac keeps ~25% free. Two is the limit here, not three.

- **CLI:** `batch.sh` runs `WORKERS` labs at a time. **Default 1** (user, 2026-11-24): lab testing is a
  steady background job. A worker
  takes whole series, because labs of one series share containers. `WORKERS=2` for a fast catch-up run.
- **GUI:** `WORKER=1 ./run-test.sh <lab>` and `WORKER=2 ./run-test.sh <other-lab>`. Each worker gets its own
  gui-server port (8764 + n), browser window, folder `workers/wN` (its `.gui-port` file tells `gui.mjs`
  which server to drive, since the model's commands don't carry environment variables) and session.
- Every run uses its own opencode session id (`--session`); `-c` ("continue the last session") would
  resume the other worker's conversation.

## Trial results (2026-11-24)

| Run | Model | Result |
|---|---|---|
| Clean lab (`ospf-adjacencies-hellos`) | gpt-oss:20b | Ran every step correctly in 90 s, fixed Task 1 itself, checks FAIL → PASS. Report thin (no output comparison). |
| Seeded copy, 2 planted errors (Task 1 on `eth2`; wrong address in sample output) | gpt-oss:20b | **Caught the blocker** and gave the right fix. Missed the second (didn't retry with the fix, so never reached it). Some "matches" claimed without comparing. |
| Same seeded copy | qwen3-coder:30b | **Failed:** never called the shell tool, so never read the workbook. Also left the Mac with ~150 MB free beside the 16 GB VM. Not used. |

**Verdict:** good at running labs end to end and catching commands that don't work; weak at careful
comparison of outputs. Use it as a cheap overnight first pass whose findings a person or a stronger
model confirms, not as the final review.

## Other local-model jobs (2026-11-30)

The local model only **reports**: a script or a reviewer checks every finding, and fixes go through
Gitea issues. A trial on packet-header figures showed why: it copied sizes correctly but invented
field meanings, so it never writes facts into labs.

| Job | What it does | Output (outside the repo) |
|---|---|---|
| `leak-hunt.py` | Reads each troubleshooting lab's workbook with its solution and quotes sentences that give a fault away (the token lint in `review-labs.py` only sees literal values). Two passes, whole workbook and section by section; a quote not found in the README is dropped. Catches explicit hints; missed a subtle one in the trial. | `~/Workspace/pyite-llm/leaks/` |
| `h1-prep.py` | One checklist per module for the hand review (H1): the agents' accuracy logs, corrections, unverified items and open review notes, copied word for word, plus a short "look here first" list from the model (each item must quote a source). | `~/Workspace/pyite-llm/h1/` |
| `local-queue.sh` | Runs the leak hunt, the H1 sheets, then `batch.sh` over a list, one at a time (one model fits beside the VM on a 36 GB Mac). | `logs/local-queue.out` |

gpt-oss notes: don't use Ollama's `"format": "json"` (it missed a planted hint with it), and use
`"think": "low"` for long inputs (at the default effort it reasoned 26k tokens and never answered).
Stop the queue before restarting the VM: the lab tester has a lab running there.
