# pre-commit hooks: yamllint and a render check stop a broken file

## Introduction

**What this lab is about.** `gitops-primer` told the story of GitOps, and in `gitops-repo-review` a person caught a
mistake in a pull request. Some mistakes are mechanical, though: a file that isn't valid YAML (YAML Ain't Markup
Language), or data changed without the file generated from it. A machine spots those the same way every time. A Git
**hook** is a program Git runs at a fixed moment, such as just before it makes a commit; if the program fails, Git
stops. This lab adds two such checks with a framework called pre-commit.

**Where it came from.** Why a framework at all? pre-commit's authors had this lab's problem. The project's introduction says hooks point out simple issues before code review, which "allows a code reviewer to focus on the architecture of a change while not wasting time with trivial style nitpicks." But "sharing our pre-commit hooks across projects is painful": they "copied and pasted unwieldy bash scripts from project to project and had to manually change the hooks to work for different project structures."

So they built "a multi-language package manager for pre-commit hooks", which installs each hook's tool, in whatever language it is written, without root access ([pre-commit, Introduction](https://pre-commit.com/)). The lab uses only the smaller half of that idea: one shared, reviewed list of checks. The project's page credits it as "created by Anthony Sottile" ([pre-commit, Contributors](https://pre-commit.com/)).

The format being checked has its own history: the YAML 1.0 specification was published in early 2004 by Clark Evans, Oren Ben-Kiki and Ingy döt Net ([YAML 1.2.2 specification, §1.2](https://yaml.org/spec/1.2.2/)).

**Where this lab fits.** This is the third hands-on lab of the GitOps module. It follows `gitops-repo-review` and
comes before `gitops-repo-secrets`, which adds a third hook, one that refuses a password in clear.

## Before you start

- `gitops-repo-review`: two merged pull requests on `main`, and the GitOps agents, the programs on r1 and r2 that apply each router's file from it.
- `gitops-primer`: hooks as the earliest check, before a reviewer sees anything.

You also need to know how a file is staged for a commit, and that a program reports failure with an exit status other than zero.

## Scenario

Part 2 of the last lab caught a typo that no tool could. But two other kinds of mistake are mechanical, and a person shouldn't have to spot them: a host file that isn't valid YAML (the format of `hosts/`), and a change to `hosts/` committed without rendering (running the script that writes each router's file from its data), so the router's file says something else than its data. Today you add checks that run on your own machine before Git even makes the commit, and bring them to `main` for the whole team.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: `/root/routers`, pre-commit 4.7 and yamllint 1.37 installed | `eth1` `192.168.0.10/24` |
| `git` | Gitea on `http://git:3000/`; alex approves when `tools/render.py --check` passes | `eth1` `192.168.0.20/24` |
| `r1`, `r2` | FRRouting (FRR) 10.4, applying their file from `main` | `eth1` `192.168.0.1/24`, `192.168.0.2/24` |

## Concepts for this lab

### A Git hook

A **hook** is a program Git runs at a fixed moment, found by name in `.git/hooks`. The `pre-commit` hook "is run first, before you even type in a commit message"; if it exits non-zero, Git makes no commit (Pro Git §8.3; githooks(5)). Two facts decide how hooks can be used:

- **Hooks are not cloned.** `.git/hooks` is not part of the repository's content; Pro Git says client-side hooks "are not copied when you clone a repository." Each person installs them in their own clone.
- **The person can skip them.** `git commit --no-verify` bypasses `pre-commit` (Pro Git §8.3). A hook is a help for the author, not a rule for the team.

So a hook catches mistakes early and cheaply; the rules that must hold sit on the server (branch protection, review) and in checks that run there.

Git's own list of Frequently Asked Questions (FAQ) draws the same line. Hooks on a developer's machine are "not effective as a policy control because a user can bypass these hooks with --no-verify without being noticed", and "Git assumes that the user is in control of their local repositories and doesn't try to prevent this or tattle on the user."

It gives a second reason to keep strict checks off the laptop: "some advanced users find pre-commit hooks to be an impediment" when they make temporary commits to save work in progress ([gitfaq, Hooks](https://git-scm.com/docs/gitfaq)). The trade-off for the team: a local hook is fast and friendly, and a server check is slow and certain. This lab builds the first; branch protection and alex-bot, the program that plays alex, are the second.

### pre-commit, the framework

Writing a shell script into `.git/hooks/pre-commit` works, but it isn't in the repository, so nobody else gets it, and it can't be reviewed. **pre-commit** is a framework that keeps the list of checks in the repository itself, in `.pre-commit-config.yaml`, and installs one small `.git/hooks/pre-commit` that reads the list (pre-commit docs). Each check is a **hook** in that file:

| Key | Meaning |
|---|---|
| `repo: local` | the hooks are defined right here, not fetched from another repository; nothing is downloaded |
| `id`, `name` | the hook's identifier (for `SKIP=<id>`) and what it prints |
| `entry` | the command to run |
| `language: unsupported` | run `entry` as a command that's already installed; the name since pre-commit 4.4 for what was `system`, which still works |
| `language: unsupported_script` | run a script stored in the repository; since 4.4 the name for `script` |
| `types: [yaml]`, `files: <regex>` | which staged files the hook is about; with none of them staged, it is skipped |
| `pass_filenames: false` | don't append the file names to `entry` |

pre-commit runs the hooks on the files you **staged**. It sets aside unstaged changes while it runs, so the hooks see exactly what the commit will hold (pre-commit docs). `pre-commit run --all-files` runs every hook on every file, which is how you try a new hook on the whole repository.

The usual setup fetches hooks from other repositories on the internet. This lab has no internet, and a router repository needs nothing but tools already on ctl, so both hooks are `repo: local`.

### yamllint

**yamllint** checks YAML files: that they parse, and a set of style rules such as indentation, line length and trailing spaces (yamllint docs). Its configuration file `.yamllint` in the repository says which rules the team keeps. `extends: default` starts from yamllint's default rule set; then you change what doesn't fit, here longer lines and no required `---` at the top of a file.

Why lint a format people already find easy to read? Because being read by people is what YAML was designed for, and that comes with room for mistakes. The first of its design goals, in decreasing priority, is "YAML should be easily readable by humans" ([YAML 1.2.2 specification, §1.1](https://yaml.org/spec/1.2.2/)). Readable for people means indentation carries structure, so a stray space is a change of meaning, not of style.

yamllint's documentation names what it looks for beyond a parse: "weirdnesses like key repetition and cosmetic problems such as lines length, trailing spaces, indentation, etc." ([yamllint documentation](https://yamllint.readthedocs.io/en/stable/)). Those are questions a machine answers the same way every time, which is why they belong in a hook and not in a reviewer's head.

## Part 1 — yamllint before every commit

### The idea

Write the configuration, install the hook in your clone, and commit both on a branch. Then try a good commit and a broken one.

```show
title: "What happens inside git commit"
text: Step through Task 1's install and the broken commit, as pre-commit prints them.
simplifies: "Only the hook's own lines; the commit of the hook configuration is left out."
scene: {type: terminal, host: "root@ctl: /root/routers", prompt: "#", from: "gitops-repo-hooks, pre-commit 4.7.0 on ctl (What happened, Part 1)"}
simulate:
  - caption: "pre-commit install writes a small script to .git/hooks/pre-commit, in this clone only. From now on git commit runs it before asking for a message."
    run: {cmd: pre-commit install, out: "pre-commit installed at .git/hooks/pre-commit", hl: {".git/hooks/pre-commit": info}}
  - caption: "The script reads .pre-commit-config.yaml and runs each hook. On every file of the repository, yamllint passes."
    run: {cmd: pre-commit run --all-files, out: "yamllint (the data and this file)........................................Passed", hl: {Passed: ok}}
  - caption: "A broken host file is staged and committed. yamllint exits 1, so the hook exits 1, and Git stops: no commit exists, and the change is still in the working tree."
    run:
      cmd: 'git commit -am "test: broken YAML"'
      out: |
        yamllint (the data and this file)........................................Failed
        - hook id: yamllint
        - exit code: 1
      hl: {Failed: bad, "exit code: 1": bad}
  - caption: "yamllint names the file, the line and the column, so the fix is usually obvious."
    run:
      cmd: ""
      out: |
        hosts/r1.yaml
          17:3      error    syntax error: expected <block end>, but found '?' (syntax)
      hl: {"17:3": warn, "hosts/r1.yaml": info}
```

**Predict.** You commit `.pre-commit-config.yaml` and push the branch. alex clones the repository tomorrow. Does yamllint run when he commits?

**Task 1.** On a new branch `hooks`, add `.yamllint` and `.pre-commit-config.yaml`, install the hook, and commit:

```bash on:ctl
cd /root/routers
git switch main && git pull --ff-only
git switch -c hooks
cat > .yamllint <<'YAML'
# yamllint's own rules, with longer lines allowed and no "---" required at the top of a file
extends: default
rules:
  line-length:
    max: 120
  document-start: disable
YAML
cat > .pre-commit-config.yaml <<'YAML'
# Checks pre-commit runs before every commit. Every hook is local: it runs a tool already on this machine.
repos:
  - repo: local
    hooks:
      - id: yamllint
        name: yamllint (the data and this file)
        entry: yamllint
        language: unsupported
        types: [yaml]
YAML
pre-commit install
pre-commit run --all-files
git add .yamllint .pre-commit-config.yaml
git commit -m "pre-commit: yamllint on every YAML file"
```

Now break a host file on purpose and try to commit it:

```bash on:ctl
printf '  asn: [65001\n' >> hosts/r1.yaml
git commit -am "test: broken YAML"
git checkout hosts/r1.yaml
```

| Part | What it does |
|---|---|
| `extends: default` | yamllint's default rules (yamllint docs, Configuration) |
| `line-length: max: 120` | the host files have an 87-character comment; the default allows 80 |
| `pre-commit install` | writes `.git/hooks/pre-commit`, in this clone only |
| `git checkout hosts/r1.yaml` | throws the broken change away |

### What happened

```text
pre-commit installed at .git/hooks/pre-commit
yamllint (the data and this file)........................................Passed
```

```text
yamllint (the data and this file)........................................Failed
- hook id: yamllint
- exit code: 1

hosts/r1.yaml
  17:3      error    syntax error: expected <block end>, but found '?' (syntax)
```

`git log` shows no "test" commit: the hook stopped it. yamllint gives the file, line and column, so the fix is usually obvious.

The Predict: no, not until alex runs `pre-commit install` in his clone. The configuration travels with the repository; the hook that runs it doesn't. That's why the README says to run it, and why the same check also belongs on the server side (Further consideration).

```quiz
question: "Someone commits with git commit --no-verify and a broken hosts/r2.yaml. What stops it reaching r2?"
choices:
  - text: "Review and branch protection: the change still needs a pull request and an approval before it lands on main"
    correct: true
    why: "--no-verify skips the hook only. The server-side rules don't know or care what ran on the author's machine."
  - text: "Nothing: --no-verify is a back door"
    why: "It bypasses the author's own check, which is all a client-side hook is. main is still protected on Gitea."
  - text: "The hook runs again at push time"
    why: "pre-commit installs a pre-commit hook only, unless you also install it for pre-push."
```

## Part 2 — A hook for drift between data and rendered file

### The idea

`tools/render.py --check` renders each host into memory and compares it with the committed `frr.conf`; it exits 1 and names the stale files when they differ. As a hook it stops the commit of a data change whose router file wasn't rendered. The agents apply only the rendered file, so a commit with data and file out of step would say one thing in review and do another on the router.

```show
title: "Two hooks, two different questions"
text: "Step through Task 2's commit of data that wasn't rendered, as pre-commit prints it."
simplifies: "Only the hooks' own lines; the commit of the hook configuration and the checkout after it are left out."
scene: {type: terminal, host: "root@ctl: /root/routers", prompt: "#", from: "gitops-repo-hooks, pre-commit 4.7.0 on ctl (What happened, Part 2)"}
simulate:
  - caption: "hosts/r2.yaml gains a prefix, and you commit without running tools/render.py. pre-commit runs each hook in turn: first yamllint, which asks only whether the file is valid YAML. It is."
    run:
      cmd: 'git commit -am "test: data without render"'
      out: "yamllint (the data and this file)........................................Passed"
      hl: {Passed: ok}
  - caption: "Then the render check asks a different question: does r2/frr.conf on disk match what the data renders to? It doesn't, so the hook exits 1 and Git makes no commit."
    run:
      cmd: ""
      out: |
        rendered frr.conf matches hosts/ and the template........................Failed
        - hook id: render-check
        - exit code: 1
      hl: {Failed: bad, "exit code: 1": bad}
  - caption: "render.py --check names the file that is out of date. Render, stage r2/frr.conf too, and both hooks pass."
    run:
      cmd: ""
      out: "out of date (run python3 tools/render.py): r2/frr.conf"
      hl: {"r2/frr.conf": warn}
```
**Predict.** Part 2 of `gitops-repo-review` had a pull request with `10.2.20.0/24` in both files. Would this hook have stopped it?

**Task 2.** Add the render hook, commit it, and see it refuse a data change that wasn't rendered:

```bash on:ctl
cat >> .pre-commit-config.yaml <<'YAML'
      - id: render-check
        name: rendered frr.conf matches hosts/ and the template
        entry: python3 tools/render.py --check
        language: unsupported
        files: ^(hosts/|templates/|tools/render\.py$|r[0-9]+/frr\.conf$)
        pass_filenames: false
YAML
git add .pre-commit-config.yaml
git commit -m "pre-commit: refuse data that wasn't rendered"
sed -i 's|^originate:$|originate:\n  - 10.2.9.0/24|' hosts/r2.yaml
git commit -am "test: data without render"
git checkout hosts/r2.yaml
```

| Part | What it does |
|---|---|
| `files: ^(hosts/\|templates/\|…)` | a regular expression on the path: run when the data, the template, the renderer or a rendered file is staged |
| `pass_filenames: false` | `render.py --check` checks every host itself, so no file names after it |

### What happened

```text
yamllint (the data and this file)........................................Passed
rendered frr.conf matches hosts/ and the template........................Failed
- hook id: render-check
- exit code: 1

out of date (run python3 tools/render.py): r2/frr.conf
```

The Predict: no. That pull request was rendered; data and file agreed, both wrong. Hooks catch what a machine can decide. Whether `10.2.20.0/24` is the right prefix is a question for a person.

```quiz
question: "Why is render-check a hook, when alex-bot already runs tools/render.py --check on every pull request?"
choices:
  - text: "The hook tells you seconds after you type git commit, on your machine; the server-side check tells you only after the push and a round trip"
    correct: true
    why: "Both are useful: the early one saves time, the server-side one is the one nobody can skip."
  - text: "alex-bot's check doesn't count for branch protection"
    why: "Its approval counts like any write collaborator's. The difference is when and where you learn about the problem."
  - text: "Hooks run with more permissions than the server"
    why: "A hook runs as you, on your clone; it has no special rights."
```

## Part 3 — The hooks reach main

### The idea

The configuration is useful only once it's on `main` for everyone. It goes the way every change goes: push, pull request, review, merge.

```show
title: "Live: the hooks' pull request on Gitea"
text: "Start this card, then run Task 3: you see ctl's push and API calls to Gitea, and alex-bot's review happens on git itself."
live:
  link: ctl:eth1
  filter: tcp port 3000
```

**Predict.** After the merge, does r1's agent apply anything?

**Task 3.** Push the branch, open the pull request, and squash-merge it once alex approves:

```bash on:ctl
git push -u origin hooks
T=$(cat ~/.config/gitea/token); A=http://git:3000/api/v1/repos/netops/routers
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$A/pulls" \
  -d '{"title": "pre-commit: yamllint and a render check", "head": "hooks", "base": "main",
       "body": "Run pre-commit install in your clone: the hooks refuse broken YAML and data that was not rendered."}' \
  | jq '{number, state}'
```

Read alex's review with `curl -sS -H "Authorization: token $T" "$A/pulls/<number>/reviews" | jq -c '.[] | {user: .user.login, state}'`, then merge with `{"Do": "squash", "delete_branch_after_merge": true}` as in `gitops-repo-review`, and `git switch main && git pull --ff-only`.

### What happened

`git show --stat HEAD` on `main` shows one commit with `.pre-commit-config.yaml` and `.yamllint`. The Predict: no. Neither `r1/frr.conf` nor `r2/frr.conf` changed, so Gitea's `last_commit_sha` for them is the same and the agents' log stays quiet.

```show
title: "The hooks land on main as one commit"
text: "Step through Task 3, from the push of the hooks branch to main after the squash merge."
simplifies: "The hooks branch's own commits and alex's review are left out; the push and git show are trimmed to the lines that matter."
scene:
  - {type: terminal, host: "root@ctl: /root/routers", prompt: "#", from: "gitops-repo-hooks run on pyite/auto, Git 2.47.3 (Dec 21)"}
  - type: tree
    layout: graph
    rows: [main, r1-customer]
    pins: {main: info}
    from: "gitops-repo-hooks run, git log --graph --oneline -5 (Dec 21)"
    nodes:
      - {id: c01bb3a, row: main, label: README}
      - {id: 3d78e9a, row: r1-customer, parents: [c01bb3a], label: "r1: 10.1.1.0/24"}
      - {id: 0f39575, row: main, parents: [c01bb3a, 3d78e9a], label: "Merge #1"}
      - {id: 6433dde, row: main, parents: [0f39575], label: "r2: 10.2.2.0/24 (#2)"}
      - {id: 28ad764, row: main, parents: [6433dde], label: "pre-commit hooks (#3)", hidden: true}
start: {pins: {main: 6433dde}}
simulate:
  - caption: "You push the branch hooks. Gitea answers with a hint (lines starting remote:): a new branch can become a pull request."
    run:
      cmd: git push -u origin hooks
      out: |
        remote: Create a new pull request for 'hooks':
        remote:   http://git:3000/netops/routers/pulls/new/hooks
      hl: {"Create a new pull request": info}
    mark: {6433dde: {text: main before, tone: info}}
  - caption: "alex approves, and you merge with squash: one new commit on main, 28ad764, with one parent and (#3) in its title."
    run:
      cmd: git switch main && git pull --ff-only && git log --graph --oneline -2
      out: |
        * 28ad764 pre-commit: yamllint and a render check (#3)
        * 6433dde r2: advertise the new office LAN 10.2.2.0/24 (#2)
      hl: {28ad764: ok, "(#3)": info}
    add: [28ad764]
    pins: {main: 28ad764}
    mark: {6433dde: null, 28ad764: {text: one parent (squash), tone: ok}}
  - caption: "The commit holds only the two configuration files. Neither router file changed, so the agents apply nothing."
    run:
      cmd: git show --stat HEAD | tail -3
      out: |
         .pre-commit-config.yaml | 15 +++++++++++++++
         .yamllint               |  6 ++++++
         2 files changed, 21 insertions(+)
      hl: {".pre-commit-config.yaml": info, ".yamllint": info}
    mark: {28ad764: {text: no router file, tone: muted}}
```

```quiz
question: "After the merge, which clones run the hooks on their next commit?"
choices:
  - text: "Only clones where someone has run pre-commit install, like your ctl clone"
    correct: true
    why: "Merging puts the configuration in everyone's next pull; installing the hook is still one command per clone."
  - text: "Every clone, at its next git pull"
    why: "git pull brings the configuration file, not an installed hook; Git never runs code from a repository on its own."
  - text: "None until Gitea is restarted"
    why: "Gitea doesn't run these hooks at all; they run on the author's machine."
```

## Summary

- A Git hook is a program Git runs at a fixed moment. If the pre-commit hook exits non-zero, Git makes no commit.
- Hooks are not cloned, and the author can skip them. A local hook is a fast, friendly help for the author, and the rules that must hold sit on the server.
- The pre-commit framework keeps the list of checks in the repository, where it can be reviewed and shared. Each person still installs it once in their own clone.
- pre-commit checks the files you staged and sets unstaged changes aside, so the hooks see exactly what the commit will hold.
- You made yamllint refuse a host file that doesn't parse, and saw the file, line and column of the mistake before any commit existed.
- You added a render check that refuses a data change whose router file wasn't rendered. It can't tell a wrong prefix from a right one: hooks catch what a machine can decide.
- You brought both hooks to main through a pull request. No router file changed, so the agents applied nothing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hook | a program Git runs at a fixed moment, found by its name in the hooks folder | A Git hook |
| pre-commit (the hook) | the hook Git runs first, before you type a commit message | A Git hook |
| pre-commit (the framework) | a tool that keeps the list of checks in the repository and installs one small hook that reads it | pre-commit, the framework |
| Local hook (repo: local) | a hook defined in the configuration file itself, so nothing is downloaded | pre-commit, the framework |
| Entry | the command a hook runs | pre-commit, the framework |
| yamllint | a program that checks that YAML files parse and follow style rules such as indentation and line length | yamllint |
| Rule set | the yamllint rules a team keeps, starting from the default set and changing what does not fit | yamllint |
| Stale file | a committed router file that no longer matches what its data renders to | Part 2 — A hook for drift between data and rendered file |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check gitops-repo-hooks
```

## Security lens

- A `repo:` other than `local` makes pre-commit clone that repository and run its code on your machine at the next commit. Pin it to a tag or commit (`rev:`) and review it like any other dependency; a team can mirror the hook repositories on its own forge.
- `pre-commit install` refuses to work when `core.hooksPath` is set ("Cowardly refusing to install hooks with `core.hooksPath` set"): with it, Git looks for hooks elsewhere and `.git/hooks` is ignored. If hooks never seem to run, `git config --show-origin core.hooksPath` is the first thing to check.
- Hooks are code that runs on every commit. A pull request that changes `.pre-commit-config.yaml` or a script it calls deserves the same care as one that changes a router.

## Further consideration

1. Gitea can run its own server-side Git hooks (`pre-receive`) per repository if the site administrator allows it. What would you move there from pre-commit, and what does it cost to have every push wait for a check?
2. A teammate's laptop lacks yamllint. With `language: unsupported`, what happens at their next commit, and what would a team do about it?

## Reference

- [Pro Git, §8.3 Git Hooks](https://git-scm.com/book/en/v2/Customizing-Git-Git-Hooks): `.git/hooks`, `pre-commit` first, non-zero aborts, `--no-verify`, hooks not cloned, server-side hooks (Concepts, Part 1, Further consideration)
- [githooks(5)](https://git-scm.com/docs/githooks): `pre-commit`, `core.hooksPath` (Concepts, Security lens)
- [gitfaq, Hooks](https://git-scm.com/docs/gitfaq): local hooks "not effective as a policy control"; "Git assumes that the user is in control of their local repositories"; hooks as an impediment to work-in-progress commits (Concepts)
- [pre-commit, Introduction and Contributors](https://pre-commit.com/): why it was built, "a multi-language package manager for pre-commit hooks", no root access, "created by Anthony Sottile" (Introduction)
- [YAML 1.2.2 specification, §1.1 Goals and §1.2 YAML History](https://yaml.org/spec/1.2.2/): the design goals in decreasing priority; YAML 1.0 published in early 2004 by Clark Evans, Oren Ben-Kiki and Ingy döt Net (Concepts, Introduction)
- [pre-commit documentation](https://pre-commit.com/): `.pre-commit-config.yaml`, `repo: local`, `entry`, `language`, `types`, `files`, `pass_filenames`, `pre-commit install`, `run --all-files`, unstaged changes set aside, `SKIP`, `rev:` (Concepts, Parts 1–2, Security lens)
- [pre-commit changelog, 4.4.0](https://github.com/pre-commit/pre-commit/blob/main/CHANGELOG.md): `unsupported` and `unsupported_script` added as the names for `system` and `script` (Concepts)
- [yamllint documentation](https://yamllint.readthedocs.io/en/stable/): what it checks ("weirdnesses like key repetition and cosmetic problems"), `.yamllint`, `extends: default`, `line-length`, `document-start` (Concepts, Part 1)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): the rules that hold whatever ran on the client (Part 1)
- [Gitea docs, Configuration cheat sheet](https://docs.gitea.com/administration/config-cheat-sheet/): `DISABLE_GIT_HOOKS` (Further consideration)
- [Gitea API, Create a pull request](https://docs.gitea.com/api/operations/repo-create-pull-request/) and [Merge a pull request](https://docs.gitea.com/api/operations/repo-merge-pull-request/) (Part 3)
