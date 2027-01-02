# A runner in host mode, and a pipeline that lints every pull request

## Introduction

**Where this module's story starts.** `cicd-primer` tells where continuous integration (CI) came from: a
project whose separately written parts took months to put together, and the rule that followed: merge at least
daily, and let an automated build with tests check each merge. This lab builds the first check of that kind for a router
repository: Gitea starts it on every pull request, and a program called a runner does the work.

**What the first check is.** The first stage is a **linter**, a program that reads a file and reports what
is wrong with it and where, before any other tool trips over it. Stephen C. Johnson of Bell Labs wrote the original lint, a checker for C programs. In a 2017 post to the Unix Heritage Society mailing list he recalled that the name came from cleaning the lint trap of his clothes dryer while writing it. He also described how it began: his compiler front end printed a line for each function call and definition, and a separate small program read the sorted lines to find inconsistencies ([Johnson, Unix Heritage Society mailing list, 5 January 2017](https://www.tuhs.org/pipermail/tuhs/2017-January/009413.html)).

**Where it's used today.** GitHub's documentation lists "code linters (which check style formatting)" first
among the tests a CI workflow can run on each commit
([GitHub Docs](https://docs.github.com/en/actions/get-started/continuous-integration)).

**Where this lab fits.** This is the first hands-on lab of the module on pipelines for network changes
(`auto-cicd`), and the first of five in the series *A pipeline from pull request to production*. You register
a runner and give the repository a workflow that lints and renders every pull request. The next labs add
stages to the same pipeline: `cicd-pipe-validate`, `cicd-pipe-deploy`, `cicd-pipe-rollback` and
`cicd-pipe-policy`.

## Before you start

- `gitops-repo-push` and `gitops-repo-review`: Gitea, access tokens, organizations and their owners, branch protection, pull requests and reviews. This lab uses them without teaching them again.
- `cicd-primer`: why a team puts a pipeline between a change and the network, and what a job, a runner, a label and host mode are. This lab builds the first stage of one.
- Next lab starts each lab of this series from the reference state: it redeploys the topology and applies the earlier labs' solutions, so your own branches, pull requests and files from the earlier labs are replaced by the reference ones. Each lab's commands use the numbers that start gives.

## Scenario

The team's router repository, `netops/routers`, lives on Gitea, and `main` is protected: every change is a pull request that alex reviews. But alex reads every diff by eye, and last week a stray space in a YAML Ain't Markup Language (YAML) file got through and nobody noticed until a render failed. The team now has two copies of the network, **staging** (s1, s2) and **prod** (p1, p2), and a machine called `runner` for automation. Today you make Gitea check every pull request by itself.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: the repository in `/root/routers`, the helper `pr` | `eth1` `192.168.0.10/24` |
| `git` | Gitea 28.5 with Gitea Actions turned on, `http://git:3000/` | `eth1` `192.168.0.20/24` |
| `runner` | the Gitea runner 6.2.1 (`gitea-runner`), not registered yet | `eth1` `192.168.0.30/24` |
| `s1`, `s2` | staging: FRRouting (FRR) 10.4, autonomous systems (AS) 65001 and 65002, loopbacks `10.255.1.1`, `10.255.1.2` | `eth1` `.11`, `.12`; `s1–s2` `10.0.1.0/31` |
| `p1`, `p2` | prod: FRR 10.4, AS65001 and AS65002, loopbacks `10.255.0.1`, `10.255.0.2` | `eth1` `.1`, `.2`; `p1–p2` `10.0.2.0/31` |
| `sw1` | the management switch joining every `eth1` | |

Each pair runs the Border Gateway Protocol (BGP) over its own link. Your Gitea account is `sam` (test password in `/root/gitea-login.txt`); ctl already has a token for it in Git's credential store, as you set up in `gitops-repo-push`.

## Concepts for this lab

### Continuous integration: check every change, every time

**The problem.** A reviewer reading a diff catches design mistakes, but not every missing space or misspelt key. Those break the tools that read the files, and they surface later, when someone renders or deploys. **Continuous integration (CI)** means every change is built and tested automatically as soon as it is proposed, so a broken change is caught before it is merged, and the result is shown on the pull request.

The test is the same every time and runs on a machine nobody logs in to, so "it works on my laptop" stops being an argument. Here the checks are small: `yamllint`, a linter that reads every YAML file and reports syntax errors and style problems (yamllint docs), and `tools/render.py`, which fills `templates/frr.conf.j2` with the data in `network.yaml` and `envs/<environment>.yaml` and fails on a missing key.

Why a separate program for this, when the renderer would trip over a broken file anyway? The first linter, a checker for C programs, began as a program of its own beside the compiler (Introduction). The same split works here. The renderer's job is to produce a configuration. The linter's only job is to tell a person what is wrong with the file, and where. Part 3 shows how much clearer its message is.

### A pipeline as code: workflows, jobs, steps

Gitea Actions is Gitea's CI system, and it can reuse most GitHub Actions workflows and actions (Gitea docs, Overview). A **workflow** is a YAML file in `.gitea/workflows/` of the repository itself (Gitea docs, Quick start). So the pipeline is versioned, reviewed and merged like any other change. A workflow has:

| Part | What it says | In this lab |
|---|---|---|
| `on:` | which events start a **run** | `pull_request`, and `push` to `main` |
| `jobs:` | one or more **jobs**; each runs on one runner, in a fresh directory | `lint` |
| `runs-on:` | the label a runner must offer to take the job | `pyite` |
| `steps:` | commands run one after another; a step that exits non-zero fails the job | check out, `yamllint`, render |
| `${{ … }}` | an expression filled in before the step runs, such as `gitea.sha` (the commit) or `gitea.ref` (the branch or pull request) | |

A step is either `run:` (a shell command) or `uses:` (an *action*, a packaged step that the runner downloads, by default from github.com: Gitea docs, Comparison). This lab has no internet, so every step here is `run:`. That also means nothing runs that you can't read in the workflow file.

Each job ends as **success** or **failure**, and Gitea records it as a **commit status** (a check) on the commit, named `<workflow> / <job> (<event>)`, for example `pipeline / lint (pull_request)`. Branch protection can require a check to be green before a merge (Gitea docs, Protected branches).

### The runner, its labels and host mode

Gitea doesn't run jobs itself: you "install and register a runner to run jobs" (Gitea docs, Overview). A **runner** is a program on another machine that asks Gitea every few seconds whether there is a job for it, runs the job, and sends back the log and the result. It connects out to Gitea; Gitea never connects to it.

A runner **registers** with a **registration token**, which Gitea issues "for the whole instance, an organization, a user, or a single repository"; the runner then takes jobs only from that scope (Gitea docs, Runner registration). A runner registers once, but the token isn't used up: it "can register any number of runners until it is reset" (same page). Registration writes the runner's own credentials to the file `.runner`, which the docs say to treat as a secret.

**Labels** decide where a job runs: "A runner needs all labels in `runs-on`" (Gitea docs, Runner labels). A label is a name and how to run it: `ubuntu-latest:docker://…` runs jobs in a container from that image; `pyite:host` runs them in **host mode**, straight on the runner's machine.

Host mode needs no Docker, which is why it fits this lab, and the docs are blunt about the price: "Host jobs run as the runner user without isolation. Allow them only for trusted repositories." So here the runner has a machine of its own and runs as `ci`, an account with no special rights.

Both halves of this setup, the scoped registration and the powerless account, answer a threat Gitea's developers name themselves. They see two kinds of attack: an "unknown runner stealing the code or secrets from your repository, or malicious scripts controlling your runner" ([Gitea blog, 2023](https://blog.gitea.com/hacking-on-gitea-actions/)).

Against the first, control who may register a runner, which is what the token is for. Against the second, limit what a job can reach once it runs, which is what the separate machine and the account are for. They also say a company with a private Gitea may worry less, because it can hold its colleagues accountable. That is a judgment about people, so make it on purpose.

### The job token

Each job needs to fetch the commit it tests, and the repository is private. Gitea gives every job a built-in token, `GITEA_TOKEN`, valid for that job; by default it "can access the job's repository and read public repositories" (Gitea docs, Job token permissions). A workflow reads it as `${{ gitea.token }}`. With `permissions: contents: read` at the top, the token can read the code and nothing more; without it, the token gets Gitea's default permissions, which may include writing.

## Part 1 — A runner for netops

### The idea

The runner is installed but unregistered: `/etc/gitea-runner/config.yaml` is written (read it on runner) and a systemd unit waits for `/var/lib/gitea-runner/.runner`. The configuration's main lines:

| Key | Value | Why |
|---|---|---|
| `runner.labels` | `pyite:host` | jobs with `runs-on: pyite` run here, in host mode |
| `runner.file` | `/var/lib/gitea-runner/.runner` | where registration stores the runner's identity |
| `runner.fetch_interval` | `2s` | how often it asks Gitea for a job |
| `runner.node_download` | `false` | never download Node.js, which only JavaScript actions need |
| `cache.enabled` | `false` | no cache server; nothing here uses `actions/cache` |

```show
title: "The runner asks Gitea for work"
text: "Live: after Task 1, the runner on runner:eth1 sends Gitea a request every 2 seconds (FetchTask), the runner's side of the connection. Nothing comes from Gitea unasked."
live:
  link: runner:eth1
  filter: tcp port 3000
```

**Predict.** You register the runner with a token for the organization `netops`. Could it run a job for a repository in another organization?

**Task 1.** On runner, get a registration token for `netops` from Gitea's application programming interface (API), register as the account `ci`, then start the service:

```bash on:runner
TOKEN=$(curl -sS -u sam:sam-lab-pw1 -X POST \
  http://git:3000/api/v1/orgs/netops/actions/runners/registration-token | jq -r .token)
runuser -u ci -- gitea-runner -c /etc/gitea-runner/config.yaml register \
  --no-interactive --instance http://git:3000 --token "$TOKEN" --name runner
systemctl enable --now gitea-runner
systemctl --no-pager status gitea-runner | head -n 4
```

| Part | What it does |
|---|---|
| `POST /orgs/netops/actions/runners/registration-token` | a registration token for the organization; an owner (sam) may ask for one (Gitea API) |
| `runuser -u ci --` | runs the command as `ci`, so `.runner` belongs to the account the service runs as |
| `--instance http://git:3000` | Gitea's address, its `ROOT_URL` (Gitea docs, Runner registration) |
| `--no-interactive` | no questions: the name comes from `--name`, the labels from `runner.labels` in the file |
| `enable --now` | start it now and at every boot |

### What happened

```text
level=info msg="Registering runner, arch=arm64, os=linux, version=v6.2.1."
level=warning msg="Runner in user-mode."
level=debug msg="Successfully pinged the Gitea instance server"
level=info msg="Runner registered successfully."
● gitea-runner.service - Gitea runner (host mode) for netops
     Active: active (running)
```

The warning is expected: `register` ran as `ci`, not as root (run as root, it doesn't print that line), and an account with no special rights is what this lab wants.

On ctl, ask Gitea which runners netops has:

```bash on:ctl
curl -sS -H "Authorization: token $(cat ~/.config/gitea/token)" \
  http://git:3000/api/v1/orgs/netops/actions/runners | jq -c '.runners[] | {name, status, labels: [.labels[].name]}'
```

```text
{"name":"runner","status":"online","labels":["pyite"]}
```

```show
title: "Registered on runner, online in Gitea"
text: "Task 1 on runner, then the runners list asked from ctl: what each side printed."
simplifies: "Each output is cut to its main lines; the registration-token request and the debug line are left out."
scene:
  - {type: terminal, id: runner, host: "root@runner", prompt: "#", from: "cicd-pipe-runner, gitea-runner 6.2.1, README run of Task 1"}
  - {type: terminal, id: ctl, host: "root@ctl", prompt: "#", from: "cicd-pipe-runner, Gitea 28.5 API, README run"}
simulate:
  - caption: "register runs as ci and exchanges the registration token for the runner's own credentials, written to .runner. The warning only says it isn't root, which is what this lab wants."
    run:
      runner:
        cmd: "runuser -u ci -- gitea-runner -c /etc/gitea-runner/config.yaml register … --name runner"
        out: |
          level=info msg="Registering runner, arch=arm64, os=linux, version=v6.2.1."
          level=warning msg="Runner in user-mode."
          level=info msg="Runner registered successfully."
        hl: {"Runner registered successfully.": ok, "Runner in user-mode.": info}
  - caption: "The service starts. From now on the runner asks Gitea for a job every 2 seconds; Gitea never calls it."
    run:
      runner:
        cmd: systemctl enable --now gitea-runner; systemctl --no-pager status gitea-runner | head -n 4
        out: |
          ● gitea-runner.service - Gitea runner (host mode) for netops
               Active: active (running)
        hl: {"active (running)": ok}
  - caption: "On ctl, Gitea lists netops' runner as online, with its label's name, pyite. How to run it (host mode) stays on the runner."
    run:
      ctl:
        cmd: "curl -sS -H \"Authorization: token …\" http://git:3000/api/v1/orgs/netops/actions/runners | jq -c …"
        out: '{"name":"runner","status":"online","labels":["pyite"]}'
        hl: {"\"online\"": ok, "\"pyite\"": info}
```

Gitea knows the label's name, `pyite`; how to run it (`host`) stays on the runner. The runner needed the registration token only to register: from now on it proves who it is with the credentials in `.runner`.

The Predict: no. A token for `netops` makes a runner that takes jobs from netops' repositories only. An instance-wide runner would need a token from the site administrator, or `gitea actions generate-runner-token` on the server.

```quiz
question: "Someone copies /var/lib/gitea-runner/.runner to their own machine and starts a runner there. What can they do?"
choices:
  - text: "Take jobs from netops' repositories, with their secrets and job tokens, as if they were this runner"
    correct: true
    why: "The file is the runner's identity. Gitea hands jobs to whoever presents it, which is why the docs say to treat it as a secret."
  - text: "Nothing: a runner needs a new registration token every time it starts"
    why: "The runner uses the registration token only to register; after that it authenticates with what register wrote into .runner."
  - text: "Only read the job logs"
    why: "A runner's job is to run jobs, not read logs; with this file a stranger's machine receives the jobs themselves."
```

## Part 2 — A workflow of run steps

### The idea

The first job, `lint`, has three steps. The first is the checkout: a fresh, empty Git repository in the job's directory, a fetch of the ref the run is for, using the job token in the Uniform Resource Locator (URL) of that one command (so it is never written to `.git/config`), and a checkout of the exact commit.

```show
title: "One pull request, one run"
text: Step through what happens after you open the pull request.
simplifies: "The runner's polling is drawn as one request; each HTTP exchange is one dot."
tables:
  "checks on the head commit":
    columns: [check, state]
    rows: []
simulate:
  - caption: "ctl pushes the branch ci and opens a pull request. Gitea reads .gitea/workflows/pipeline.yaml on that branch: on pull_request matches, so it queues a run with one job, lint, for label pyite."
    send: [{path: [ctl, sw1, git], label: "push + POST /pulls", color: "#e8590c"}]
    tables: {"checks on the head commit": {set: [["pipeline / lint (pull_request)", waiting]]}}
  - caption: "The runner's next poll gets the job: the workflow, the commit, the event and a job token."
    send: [{path: [runner, sw1, git], label: FetchTask, color: "#1c7ed6"}, {path: [git, sw1, runner], label: "job: lint", color: "#2b8a3e", at: 0.9}]
    tables: {"checks on the head commit": {set: [["pipeline / lint (pull_request)", running]]}}
  - caption: "The checkout step fetches refs/pull/1/head from Gitea with the job token."
    send: [{path: [runner, sw1, git], label: "git fetch (token)", color: "#1c7ed6"}]
  - caption: "yamllint and render.py run on runner as ci. Each step's output streams back to Gitea as the job log; the last report carries the result."
    send: [{path: [runner, sw1, git], label: "log + result", color: "#2b8a3e"}]
    tables: {"checks on the head commit": {set: [["pipeline / lint (pull_request)", success]]}}
  - caption: "alex-bot sees a green check and approves; you merge. The push to main starts a second run, with the same job."
    tables: {"checks on the head commit": {set: [["pipeline / push to main", "lint again"]]}}
```

```show
title: "Pull request #1, from run to merge"
text: "Task 2 as Gitea recorded it: the run the pull request started, its check, alex's review, and the run the merge started."
simplifies: "One job per run; the job's own steps are on the card above."
scene:
  type: lanes
  lanes: [{run1: "run 1: PR #1"}, {run2: "run 2: push main"}]
  slots: [{lint: "job: lint"}, {check: "check on the PR"}, {review: "review"}, {merge: "merge"}]
  from: "cicd-pipe-runner, pr runs 2, pr checks 1, pr merge 1 (README run; run 2 from a Dec 21 run)"
simulate:
  - caption: "pr open pushes the branch ci and opens #1. The pull_request event starts run 1 for its commit, 08a7f083f5. The push of ci starts nothing: push runs are for main only."
    pins: {now: lint}
    mark: {run1.lint: {text: "job 1: success", tone: ok}}
  - caption: "The job's result becomes a check on the pull request: pipeline / lint (pull_request), success."
    pins: {now: check}
    mark: {run1.check: {text: success, tone: ok}}
  - caption: "alex sees the green check and approves the same commit."
    pins: {now: review}
    mark: {run1.review: {text: "alex: APPROVED", tone: info}}
  - caption: "pr merge 1 merges. The merge commit is a push to main, so run 2 starts and lints the merge commit itself."
    pins: {now: merge}
    mark: {run1.merge: {text: "merged #1", tone: ok}, run2.lint: {text: "job 2: success", tone: ok}, run2.check: {text: "no PR: push run", tone: muted}}
```

**Predict.** The workflow says `on: pull_request` and `push: branches: [main]`. You push your branch `ci` before you open the pull request. Does that push start a run?

**Task 2.** On a branch `ci`, add the workflow, then open the pull request with `pr` and merge it once alex approves:

```bash on:ctl
cd /root/routers
git switch -c ci
mkdir -p .gitea/workflows
cat > .gitea/workflows/pipeline.yaml <<'EOF'
# netops/routers' pipeline: Gitea Actions runs it for every pull request and every push to main.
# Only run: steps, so nothing is fetched from outside the lab.
name: pipeline
on:
  pull_request:
  push:
    branches: [main]
permissions:
  contents: read
jobs:
  lint:
    runs-on: pyite
    steps:
      - name: Check out the commit under test
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
          git log --oneline -1
      - name: The YAML files are well formed
        run: yamllint -f parsable .
      - name: Every router of both environments renders
        run: python3 tools/render.py staging prod
EOF
git add .gitea
git commit -m "A pipeline: lint and render every pull request"
pr open
```

`pr` is a short script on ctl around the Gitea API calls you made with `curl` in the gitops labs (read it: `cat /usr/local/bin/pr`). `pr open` pushes the branch and opens a pull request into `main`; `pr runs` lists the last runs with each job's state; `pr checks N` shows the checks and reviews of pull request N; `pr merge N` merges once the rules allow; `pr log JOB` prints a job's log.

| Part | What it does |
|---|---|
| `env: TOKEN: ${{ gitea.token }}` | the job token, given to this step only, as an environment variable |
| `"${{ gitea.ref }}"` | `refs/pull/1/head` for the pull request, `refs/heads/main` for a push to main |
| `--detach "${{ gitea.sha }}"` | the exact commit the run is for, whatever the branch does next |
| `yamllint -f parsable .` | every YAML file, one problem per line as `file:line:column: [level] message` |

Watch it, then merge:

```bash on:ctl
sleep 15; pr runs 2; pr checks 1
pr merge 1
```

### What happened

```text
run 1: pull_request , 08a7f083f5 A pipeline: lint and render every pull request: completed success
    job 1 lint: completed success
pull request #1, head 08a7f083f5:
  check  pipeline / lint (pull_request): success (Successful in 0s)
  review alex: APPROVED on 08a7f083f5
merged #1 (merge)
```

The Predict: no. The branch filter limits `push` runs to `main`; your branch got its run from the `pull_request` event instead. One commit, one run, no duplicates. Read the job's log with `pr log` and the job's number: each step's commands and output, in order. The job token never shows in it: the runner masks secrets and the token wherever they would appear.

After the merge, `pr runs` shows a second run, `push` on `main`, testing the merge commit. [Open Gitea](web:git:3000) as sam: **Actions** in netops/routers shows the same runs, and each step's log.

```quiz
question: "Why does the checkout step pass the token in the fetch URL rather than with git remote add?"
choices:
  - text: "A remote is saved in .git/config, where any later step, or anything that copies the directory, would find the token"
    correct: true
    why: "A URL given to one git fetch is used for that command only. The token lives in the step's environment and dies with the job."
  - text: "git remote add doesn't accept a token"
    why: "It accepts any URL, token included. The question is where the URL is stored afterwards."
  - text: "The job token only works with git fetch"
    why: "The job token works for Git over HTTP and the API alike (Gitea docs, Job token permissions)."
```

## Part 3 — A red check blocks the merge

### The idea

A check that nobody has to wait for is only advice. Branch protection's **status check** turns it into a rule: `main` merges a pull request only when the named checks on its newest commit are green (Gitea docs, Protected branches: "Each pattern must match at least one context on the pull request's head commit. All matches must pass."). The names are matched as patterns against the context names Actions reports.

```show
title: "The rule, and a red pull request"
text: "Task 3 after the rule is set: the broken pull request's check, the lint job's log, and the merge attempt."
simplifies: "The job log is cut to yamllint's two lines; pr merge keeps asking for 4 minutes, and only its first answer is shown."
scene: {type: terminal, host: "root@ctl: /root/routers", prompt: "#", from: "cicd-pipe-runner, Gitea 28.5 and yamllint, README run of Task 3"}
simulate:
  - caption: "main's rule now requires the check pipeline / lint (pull_request). Pull request #2 moves asn: one space to the left, and its lint check is red."
    run:
      cmd: pr checks 2
      out: |
        pull request #2, head 49d0a12f90:
          check  pipeline / lint (pull_request): failure (Failing after 0s)
      hl: {"failure": bad}
  - caption: "The lint job's log says why, with the file, line and column. yamllint failed first, so the render step never ran."
    run:
      cmd: pr log …    # the failed lint job
      out: |
        ./network.yaml:9:4: [error] wrong indentation: expected 4 but found 3 (indentation)
        ./network.yaml:10:14: [error] syntax error: mapping values are not allowed here (syntax)
      hl: {"wrong indentation: expected 4 but found 3": bad}
  - caption: "A merge is refused: the required check isn't green. An approval wouldn't change that; alex only comments until it is."
    run:
      cmd: pr merge 2
      out: "not yet: Not all required status checks successful"
      hl: {"Not all required status checks successful": warn}
```

**Predict.** `render.py` would have failed on this file too. Which step of `lint` fails first, and why does the order matter?

**Task 3.** Require the lint check on `main`, then propose a broken change and see it stopped:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X PATCH \
  http://git:3000/api/v1/repos/netops/routers/branch_protections/main \
  -d '{"enable_status_check": true, "status_check_contexts": ["pipeline / lint (pull_request)"]}' \
  | jq -c '{rule_name, required_approvals, enable_status_check, status_check_contexts}'
git switch main && git pull -q
git switch -c r2-tidy
sed -i 's/^    asn: 65002/   asn: 65002/' network.yaml
git commit -am "r2: tidy network.yaml"
pr open
sleep 15; pr checks 2
```

| Part | What it does |
|---|---|
| `PATCH …/branch_protections/main` | changes only the fields sent; the approval rules from `gitops-repo-push` stay (Gitea API, Edit a branch protection) |
| `status_check_contexts` | patterns for the checks that must pass; here one exact name |

### What happened

```text
pull request #2, head 49d0a12f90:
  check  pipeline / lint (pull_request): failure (Failing after 0s)
```

`pr runs 1` shows the failed job; `pr log` with its number shows why:

```text
./network.yaml:9:4: [error] wrong indentation: expected 4 but found 3 (indentation)
./network.yaml:10:14: [error] syntax error: mapping values are not allowed here (syntax)
```

The Predict: `yamllint` fails first, and the job stops there: a failed step skips the rest. The order matters for the reader: yamllint names the file, the line and the column, while a render failure would only say PyYAML couldn't parse the file.

Try `pr merge 2`: Gitea refuses it with `not yet: Not all required status checks successful`, and `pr merge` keeps asking for up to 4 minutes, so press Ctrl+C. alex has commented on the pull request that he'll review once it's green. Leave this pull request open; it shows the rule at work.

```quiz
question: "Could a colleague with write access merge pull request #2 by approving it themselves?"
choices:
  - text: "No: the required check is red, and an approval doesn't change that"
    correct: true
    why: "The rule needs both: one approval and every listed check green on the newest commit."
  - text: "Yes: an approval overrides a failed check"
    why: "Approvals and status checks are separate conditions of the same rule; each must hold."
  - text: "Yes, if they push to main directly instead"
    why: "Pushing to main is off for everyone in this rule (gitops-repo-push)."
```

## Summary

- Continuous integration tests every change when it is proposed, on a machine nobody logs in to, and shows the result on the pull request.
- The workflow is a file in the repository, so the pipeline is versioned, reviewed and merged like any other change.
- You registered a runner for the netops organization with a registration token. The runner takes jobs from that organization's repositories only, and proves who it is with its own credentials file, which has to be kept secret.
- In host mode a job runs straight on the runner's machine without isolation, so this runner has a machine of its own and runs as an account with no special rights.
- You wrote a workflow of shell steps that checks out the exact commit under test with the job token, lints every YAML file and renders every router.
- A branch filter limits push runs to main, so the pull request event starts a branch's run, and the merge starts a second run on the merge commit.
- You made the lint check a condition of merging and saw a red pull request refused. An approval doesn't override a failed check.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Continuous integration (CI) | every change is built and tested automatically as soon as it is proposed | Continuous integration: check every change, every time |
| Linter | a program that reads files and reports syntax errors and style problems | Continuous integration: check every change, every time |
| Workflow | a YAML file in the repository that says which events start a run and which jobs it has | A pipeline as code: workflows, jobs, steps |
| Commit status (check) | a job's success or failure, recorded on the commit | A pipeline as code: workflows, jobs, steps |
| Runner | a program on another machine that asks Gitea for jobs, runs them and sends back the log and the result | The runner, its labels and host mode |
| Registration token | what a runner registers with; its scope decides whose jobs the runner takes | The runner, its labels and host mode |
| Label | a name, and how to run the job; Gitea sends a job to a runner that has the labels it asks for | The runner, its labels and host mode |
| Host mode | jobs run straight on the runner's machine, as the runner's user, without isolation | The runner, its labels and host mode |
| Job token | a built-in token for each job, with access to the job's own repository | The job token |
| Required status check | a check that must be green on the newest commit before main merges a pull request | Part 3 — A red check blocks the merge |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cicd-pipe-runner
```

## Security lens

- A host-mode runner runs whatever a workflow says, as `ci`, on this machine. Anyone who can open a pull request can change the workflow in it, and that run executes the changed workflow. Keep host runners for repositories whose writers you trust, as the Gitea docs say, and never run them as root.
- `/var/lib/gitea-runner/.runner` is the runner's identity: with it another machine can take netops' jobs. Watch the runners list (`GET /orgs/netops/actions/runners`) for a runner you don't know, and delete it there.
- `permissions: contents: read` keeps the job token from writing to the repository or its pull requests if a step is compromised. Without it the job token gets Gitea's configured default, which may allow writes.
- No `uses:` means no code from outside the lab runs in the pipeline. In a real setup, actions pinned to a full commit, or mirrored onto your own Gitea (`DEFAULT_ACTIONS_URL = self`, as in this lab's `app.ini`), keep a supply-chain change out.

## Further consideration

1. The lint job takes a second here. What would you put in CI for a network repository if it could take ten minutes, and what would you leave to the later stages?
2. A runner polls Gitea; Gitea never connects to it. What does that let you do with where runners sit in a network, and what does it cost?

## Reference

- [Gitea docs, Actions overview](https://docs.gitea.com/usage/actions/overview): most GitHub Actions workflows and actions can be reused; you install and register a runner to run jobs (Concepts)
- [Gitea docs, Actions quick start](https://docs.gitea.com/usage/actions/quickstart): workflows in `.gitea/workflows/`, registration tokens per instance, organization and repository (Concepts, Part 1)
- [Gitea docs, Gitea Runner](https://docs.gitea.com/runner/): host jobs run "without isolation", `gitea-runner daemon` (Concepts, Security lens)
- [Gitea docs, Runner registration](https://docs.gitea.com/runner/registration/): token scopes, a token reusable until it is reset, `register` flags, `.runner` to be treated as a secret (Part 1)
- [Gitea docs, Runner labels](https://docs.gitea.com/runner/labels/): label format, how `runs-on` is matched (Concepts, Part 1)
- [Gitea docs, Runner configuration](https://docs.gitea.com/runner/configuration/) and `gitea-runner config generate`: `runner.labels`, `runner.file`, `fetch_interval`, `node_download`, `cache.enabled` (Part 1)
- [Gitea docs, Comparison with GitHub Actions](https://docs.gitea.com/usage/actions/comparison): actions without a host come from github.com unless `DEFAULT_ACTIONS_URL` is `self`; `permissions` control `GITEA_TOKEN` (Concepts, Security lens)
- [Gitea docs, Job token permissions](https://docs.gitea.com/usage/actions/token-permissions/): `GITEA_TOKEN` per job, its access, `permissions:` and default modes (Concepts, Part 2)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): status checks and their patterns (Part 3)
- [Gitea API, Edit a branch protection](https://docs.gitea.com/api/operations/repo-edit-branch-protection/) and [Get an organization's runner registration token](https://docs.gitea.com/api/): the calls in Tasks 1 and 3
- [GitHub Docs, Workflow syntax for GitHub Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax): `on`, `push` branch filters, `jobs`, `runs-on`, `steps`, `env`, `permissions` (Concepts, Part 2)
- Stephen C. Johnson, [post to the Unix Heritage Society mailing list, "What sparked lint?"](https://www.tuhs.org/pipermail/tuhs/2017-January/009413.html), 5 January 2017: the name from the dryer's lint trap, how the checker began as a compiler front end plus a small separate program (Introduction)
- [GitHub Docs, Continuous integration](https://docs.github.com/en/actions/get-started/continuous-integration): code linters among the tests a CI workflow can run (Introduction)
- wolfogre, ["Hacking on Gitea Actions"](https://blog.gitea.com/hacking-on-gitea-actions/), Gitea blog, 31 March 2023: the two types of attack, unknown runners and malicious scripts (Concepts)
- [yamllint documentation](https://yamllint.readthedocs.io/en/stable/): rules, configuration in `.yamllint`, the `parsable` output format (Concepts, Part 3)
