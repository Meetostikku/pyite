# Author quickstart: your first lab, start to pull request

This walks one small lab through every step, from an empty folder to a pull request, on macOS or Linux
with PYITE installed ([INSTALL.md](INSTALL.md)). The rules each step points to are in
[LAB_FORMAT.md](LAB_FORMAT.md) (the files) and [WORKBOOK_ICD.md](WORKBOOK_ICD.md) (how a workbook is
written); [CONTRIBUTING.md](../CONTRIBUTING.md) has the rest of the process.

You run `labctl` two ways below: on your computer from the PYITE folder (`labctl/labctl ...`, which needs
Python 3.12 and PyYAML: `pip install -r requirements-dev.txt` in a virtual environment) to write and lint
files, and inside the VM (`limactl shell pyite labctl ...`) to start and check a lab.

## 1. Pick the place

Every lab belongs to a module, and the module's `labs:` list in `labs/<module>/module.yaml` is the course
order. Read the module's list and the labs around the spot you have in mind: a lab teaches one idea and
builds on the ones before it. If you're not sure where it goes, open an issue first and ask.

## 2. Make the folder

```bash
labctl/labctl new basics/my-first-lab --routers 2
```

This makes `labs/basics/my-first-lab/` and adds `my-first-lab` to the end of the module's `labs:` list
(move the line to where the lab belongs). The lab's id is the module's track plus the folder name:
`basics-my-first-lab`. You get:

| File | What to do with it |
|---|---|
| `lab.yaml` | the title, level, duration, summary, objectives and checks. Leave `uid:` as it is: it is written once and never edited |
| `<id>.clab.yml` and `.annotations.json` | the topology, as a containerlab file. Don't edit it by hand: describe nodes and links, then write it with `labctl clab --write` (step 4) |
| `configs/r1.conf`, `configs/r2.conf` | each router's starting configuration (FRR here; `--kind srl` makes SR Linux) |
| `README.md` | the workbook, from a skeleton |

`labctl new <module>/<series>/<slug> --series` starts a series instead: short labs on one shared
topology (ICD §2.1).

## 3. Write the workbook

Follow ICD §4: a Scenario, **Concepts for this lab** (teach what the tasks use, in plain English, each
term spelled out the first time), two to six Parts with one concept and a task each, Verify, Further
consideration, and Reference (the RFCs and documents every fact comes from). Every Part needs at least
one ` ```show ` card (ICD §6), so the learner sees what happens on the wire.

Write the reference answer for each task in `solution/task<N>/<node>.conf`: `labctl solve <id> --task N`
applies it, and the checks for that task must pass after it.

## 4. Write the generated files, then lint

```bash
labctl/labctl clab basics-my-first-lab --write
```

```bash
labctl/labctl validate basics-my-first-lab
```

`clab --write` writes the containerlab file and its VS Code lab guide again from what you wrote;
run it after every change to configs or the workbook. `validate` lints the files, the workbook's
sections and budgets, figures, show cards and quizzes, and terms the glossary
(`labctl/ui/glossary.yaml`) doesn't have yet. Fix what it says until it passes.

## 5. Run it in the VM

Open the lab in the web UI (<http://localhost:8080>), press **Start**, and work through it as a learner
would. Then prove the checks: every check must fail before the solution and pass after it.

```bash
limactl shell pyite -- sudo /pyite/scripts/test-labs.sh basics-my-first-lab
```

It ends with a line like `OK basics-my-first-lab before=fails after=pass`; keep it for the pull request.

## 6. Check everything, then open the pull request

```bash
scripts/dev/precheck.sh
```

It runs what CI's required checks run: unit tests, lint, `labctl validate` on every lab, the curriculum tables
and the sign-off on your commits. Commit with `git commit -s` (the sign-off), add a line
under [Unreleased] in `CHANGELOG.md`, and open the pull request with the `test-labs.sh` line in its
description.

## Where to go next

- [MOVING_CONTENT.md](MOVING_CONTENT.md): moving a lab, series or module, and renaming a lab.
- [VIDEOS.md](VIDEOS.md): a narrated video for a reading lesson.
- `labctl/labctl prompt` prints a prompt that has an LLM draft a lab; its draft goes through the same
  steps and the same review.
