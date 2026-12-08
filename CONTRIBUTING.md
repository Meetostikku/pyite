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
- **Platform fixes and features** (`labctl`, the web UI, scripts, images). For anything larger than a
  fix, open an issue with the **Design decision** template first. Big choices get a decision record in
  [docs/adr](docs/adr/README.md).

## Set up

Install PYITE as the [README](README.md#install) describes. Labs run in the Lima VM; the unit tests
and `labctl validate` run anywhere with Python 3.12 and PyYAML:

```bash
python3 -m pip install pyyaml pytest
```

## Writing a lab

Read these first:

- [docs/LAB_FORMAT.md](docs/LAB_FORMAT.md): the files a lab is made of, and the platform's known gotchas.
- [docs/WORKBOOK_ICD.md](docs/WORKBOOK_ICD.md): the rules every workbook follows.
- [docs/SERIES_DESIGN.md](docs/SERIES_DESIGN.md): series, where several short steps share one network.
- [ADR-0013](docs/adr/0013-lab-layout-and-packs.md): folder names, ids and order.

Start with the UI's lab builder or `labctl new <NN-module>/<slug>`. Then:

- **Plain English.** Short sentences, one idea each. Spell out a term the first time it's used, as in
  "Border Gateway Protocol (BGP)"; `labctl validate` warns when a term isn't spelled out or isn't in the
  glossary (`labctl/ui/glossary.yaml`).
- **Small traffic.** A ping or two proves the point; labs share one machine.
- **Every check must fail before the solution and pass after it.** A check that passes from the start
  proves nothing, unless it's a guard ("r1 still reaches r2"): mark those `baseline: true`.
- **Troubleshooting labs never give their fault away:** not in the workbook, check names, hints or
  file names.

## Before you open a pull request

Run what CI runs:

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

CI can't start labs, so for a lab you added or changed, also run its acceptance test inside the VM and
paste the summary line (`OK <lab-id> before=fails after=pass`) into the pull request:

```bash
limactl shell pyite -- sudo /pyite/scripts/test-labs.sh <lab-id>
```

For a UI change, add a screenshot. For a code change, add or update a unit test in `labctl/tests`
(tests replay recorded router output from `labctl/tests/fixtures`, so they never need a running lab).

## Pull requests

- One topic per pull request, with a short description of what changed and why.
- Commit messages say what changed in the first line; the body says why.
- CI runs on the project's own forge, not on GitHub. A maintainer
  brings your pull request into Gitea, where the unit tests, `labctl validate`, the UI tests and the
  sign-off check must pass, then reviews and merges. Run the same checks locally before you open it:
  `python -m pytest labctl/tests -q` and `python labctl/labctl validate`.
- Work written with AI tools is welcome and goes through the same checks and review as anyone's.

## Security problems

Don't open a public issue for a security problem in the platform. Report it privately through the
repository's **Security** tab ("Report a vulnerability"). [docs/SECURITY.md](docs/SECURITY.md)
describes the security model.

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
