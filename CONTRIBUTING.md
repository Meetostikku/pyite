# Contributing to PYITE

Thanks for helping. PYITE is a set of hands-on protocol labs and the platform that runs them; both
take contributions. This page covers what to send, how to check it, and what a pull request needs.

## What helps most

- **Lab bugs.** A check that passes or fails wrongly, a workbook step that doesn't match what the
  routers do, a diagram that's wrong. Open an issue with the **Lab bug** template: the lab id, the step,
  what you typed and what you saw.
- **Workbook fixes.** Typos, unclear steps, a term used before it's explained. Small fixes can go
  straight to a pull request.
- **New labs.** Open an issue first, so the lab fits the course and nobody
  else is writing the same one.
- **Platform fixes and features** (`labctl`, the web UI, the VS Code extension, scripts, images). For anything larger than a
  fix, open an issue first, so we can agree on the design before you build it.

## Set up

Install PYITE as [docs/INSTALL.md](docs/INSTALL.md) describes. Labs run in the Lima VM; the unit tests
and `labctl validate` run anywhere with Python 3.12 and PyYAML:

```bash
python3 -m pip install pyyaml pytest
```

## Writing a lab

Read these first:

- [docs/LAB_FORMAT.md](docs/LAB_FORMAT.md): the files a lab is made of, and the platform's known gotchas.
- [docs/WORKBOOK_ICD.md](docs/WORKBOOK_ICD.md): how a workbook is written (the rules every lab follows).

Start with the UI's lab builder or `labctl new <NN-module>/<slug>`; `labctl prompt` prints a prompt
that has an LLM draft a lab. Then:

- **Plain English.** Short sentences, one idea each. Spell out a term the first time it's used, as in
  "Border Gateway Protocol (BGP)"; `labctl validate` fails a workbook that uses a term before spelling
  it out, and warns about one that isn't in the glossary (`labctl/ui/glossary.yaml`).
- **Small traffic.** A ping or two proves the point; labs share one machine.
- **Every check must fail before the solution and pass after it.** A check that passes from the start
  proves nothing, unless it's a guard ("r1 still reaches r2"): mark those `baseline: true` or name them
  `Baseline: …`. This is each lab's acceptance test: run it with `sudo scripts/test-labs.sh <lab>`
  inside the VM (see below). `labctl validate` lints every lab: its files, its figures and quizzes,
  terms that aren't spelled out or aren't in the glossary, and Parts with no ```show card.
- **Troubleshooting labs never give their fault away:** not in the workbook, check names, hints or
  file names.

## Repository layout

| Path | What |
|---|---|
| `labs/` | the course, in order: `NN-module/NN-lab` (or `NN-series/NN-step`), each with `lab.yaml`, its topology `<id>.clab.yml` (ADR-0016; write it with `labctl clab <lab> --write`), the `README.md` workbook, `configs/` and `solution/`; FRR versions in `NN-module-frr/`; check-ins in `labs/_checkins/`; subject areas in `labs/areas.yaml` |
| `packs/` | your own labs (`packs/my/`) and labs you import from others ([packs/README.md](packs/README.md)) |
| `labctl/` | the controller: the `labctl` CLI, the `pyite/` Python package (core, UI server, collectors), the `ui/` web UI and viewer, and `tests/` |
| `images/`, `images.yaml` | the PYITE images (`frr`, `host`, `docker`, `kube`, `voip`, `linux`, `linux-el`) and the list of node kinds |
| `vscode/` | the PYITE extension for VS Code ([docs/VSCODE.md](docs/VSCODE.md)) |
| `vm/` | the Lima VM definition, `up.sh` (macOS, Linux) and `up.ps1` (Windows) |
| `scripts/` | the installer, lab test runners, review tools, the big-lab generator (`labgen/`) and the UI tests (`ui-tests/`) |
| `security/` | the attack scripts the security labs run inside a lab |
| `docs/` | design docs, decision records, screenshots |

## Project docs

For learners: [INSTALL](docs/INSTALL.md) · [User guide](docs/USER_GUIDE.md) · [CHANGELOG](CHANGELOG.md). For contributors:

| Doc | About |
|---|---|
| [LAB_FORMAT](docs/LAB_FORMAT.md) · [WORKBOOK_ICD](docs/WORKBOOK_ICD.md) | writing labs, workbooks and series |
| [SECURITY](docs/SECURITY.md) | the security model |
| [MACHINE_SIZES](docs/MACHINE_SIZES.md) | VM sizes and which labs fit |
| [H1_REVIEW](docs/H1_REVIEW.md) | reviewing the course with us: install, pick a pack, report findings |
| [THIRD_PARTY](docs/THIRD_PARTY.md) | third-party software, licences, SR Linux terms |

## Before you open a pull request

Run what CI's required checks run, with CI's own Python environments (unit tests on 3.12, lint,
validate, sign-off), in about 2 minutes:

```bash
scripts/dev/precheck.sh
```

`--full` adds the unit tests on 3.15 and the browser UI tests. Or run the pieces yourself:

```bash
python3 -m pytest labctl/tests -q
```

```bash
labctl/labctl validate
```

If you changed the web UI (`labctl/ui/`), also run the browser tests (no VM needed;
[scripts/ui-tests/README.md](scripts/ui-tests/README.md)):

```bash
cd scripts/ui-tests && npm ci && npm test
```

If you changed the VS Code extension (`vscode/`), compile it and package it once
(`cd vscode && npm install && npm run compile && npm run package`). Its integration test,
`vscode/test/run.sh`, opens a separate VS Code window with a throwaway profile and needs a running
PYITE server.

CI can't start labs, so for a lab you added or changed, also run its acceptance test inside the VM and
paste the summary line (`OK <lab-id> before=fails after=pass`) into the pull request:

```bash
limactl shell pyite -- sudo /pyite/scripts/test-labs.sh <lab-id>
```

The id matches exactly (`--prefix` also tests every lab whose id starts with it). If someone else may be
running the same lab in the VM, give your run its own lab names with `PYITE_LAB_PREFIX` (1-12 lowercase
letters and digits): `limactl shell pyite -- sudo env PYITE_LAB_PREFIX=me /pyite/scripts/test-labs.sh <lab-id>`.
The lab then runs as `me--<lab-id>`, and your session's `labctl` sees and stops only its own labs.

For a UI change, add a screenshot. For a code change, add or update a unit test in `labctl/tests`
(tests replay recorded router output from `labctl/tests/fixtures`, so they never need a running lab).

Write what you changed in [CHANGELOG.md](CHANGELOG.md) under [Unreleased].

## Pull requests

- One topic per pull request, with a short description of what changed and why.
- Commit messages say what changed in the first line; the body says why.
- CI runs on the project's own forge, not on GitHub. A maintainer
  brings your pull request into the project's own forge, where the unit tests, `labctl validate`, the UI tests and the
  sign-off check must pass, then reviews and merges. Run the same checks locally before you open it:
  `python -m pytest labctl/tests -q` and `python labctl/labctl validate`.
- Work written with AI tools is welcome and goes through the same checks and review as anyone's.

## Security problems

Don't open a public issue for a security problem in the platform. Report it privately through the
repository's **Security** tab ("Report a vulnerability"); [SECURITY.md](SECURITY.md) has the policy
and [docs/SECURITY.md](docs/SECURITY.md) describes the security model.

## Sign your commits (DCO)

Every commit in a pull request needs a `Signed-off-by:` line, which certifies that you wrote the change
or have the right to submit it, as the [Developer Certificate of Origin](https://developercertificate.org/)
describes. `git commit -s` adds it, using your git name and email. CI checks for it.

## Licences

By sending a contribution you agree it is licensed the same way as the part of the repository it
goes into:

- code (`labctl`, the UI, scripts, images): [Apache License 2.0](LICENSE);
- learning content (labs, workbooks, curriculum, docs): [CC BY-SA 4.0](LICENSE-CONTENT.md).

Don't add third-party code or images without saying where they came from and under what licence;
[docs/THIRD_PARTY.md](docs/THIRD_PARTY.md) lists what PYITE uses today.
