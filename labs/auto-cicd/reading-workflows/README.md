# Reading a workflow file: on, jobs, runs-on, needs and run

## Before you start

- `cicd-primer`: what a pipeline, a job, a step, a runner, a label and a secret are, and why the labs'
  runner runs in host mode inside its own container.
- `py-reading-data-formats`: YAML, the format a workflow is written in. Helpful, not required.

## The big picture

`cicd-primer` described a pipeline as stages and gates. This lesson reads the file that is the pipeline,
one key at a time, so that in the labs you can write one and, when it misbehaves, read what it actually
says rather than what you meant.

Gitea Actions is, in its own words, "similar and mostly compatible to GitHub Actions", and its quick
start points to GitHub's workflow syntax for the details. So this lesson quotes GitHub's syntax
reference where Gitea follows it, and Gitea's own pages where Gitea differs. The outputs were measured for
this lesson with Gitea 28.5.0 and gitea-runner 6.2.1 in `pyite/auto`, offline. The names in the example
(jobs, secrets, the deploy script) are examples; each lab's own file is in its repository.

```mermaid
flowchart LR
  F[".gitea/workflows/pipeline.yaml"] --> O["on: which pushes<br/>and pull requests start it"]
  F --> J["jobs: lint, validate,<br/>staging, prod"]
  J --> R["runs-on: which runner"]
  J --> N["needs: which job waits<br/>for which"]
  J --> S["steps: run: shell scripts"]
  S --> T["the job token: clone<br/>the repository"]
  J --> C["one status check per job<br/>pipeline / lint (pull_request)"]
```

## Concepts for this lesson

- **Event.** Something that happens in the repository and can start a workflow: a push, a pull request
  opened or updated.
- **Expression.** Text between `${{` and `}}` that Gitea fills in before the job runs, such as
  `${{ gitea.sha }}`, the commit the run is for.
- **Context.** A named group of values an expression can read: `gitea` (the repository, the event, the
  commit), `secrets`, `env`.
- **Job token.** A token Gitea makes for each job, so the job can talk to Gitea (clone, call the
  Application Programming Interface (API)) without anyone's password.
- **Action.** A packaged step that someone else wrote, pulled in with `uses:`. The labs use none.

## The whole file first

A workflow for the router repository, of the kind the labs grow stage by stage. Read it once now; the
sections below take it apart.

```yaml
name: pipeline
on:
  push:
    branches: [main, prod]
  pull_request:
jobs:
  lint:
    runs-on: pyite
    steps:
      - name: Check out the commit
        run: |
          git clone -q "http://x-access-token:${{ gitea.token }}@git:3000/${{ gitea.repository }}.git" repo
          git -C repo checkout -q "${{ gitea.sha }}"
      - name: Lint the YAML
        run: cd repo && yamllint hosts/
  validate:
    needs: lint
    runs-on: pyite
    steps:
      - run: |
          git clone -q "http://x-access-token:${{ gitea.token }}@git:3000/${{ gitea.repository }}.git" repo
          git -C repo checkout -q "${{ gitea.sha }}"
          cd repo && python3 tools/render.py --check
  staging:
    needs: validate
    if: gitea.ref == 'refs/heads/main'
    runs-on: pyite
    steps:
      - run: ./deploy.sh staging
        env:
          DEPLOY_TOKEN: ${{ secrets.STAGING_DEPLOY_TOKEN }}
  prod:
    needs: validate
    if: gitea.ref == 'refs/heads/prod'
    runs-on: pyite
    steps:
      - run: ./deploy.sh prod
        env:
          DEPLOY_TOKEN: ${{ secrets.PROD_DEPLOY_TOKEN }}
```

(The deploy jobs are shortened: they too start with a checkout, as `lint` does. In the labs the
deploy step sends each router's rendered file to that router's small HTTP deploy interface, netapply on
port 8080, with the network's token as a Bearer token: `STAGING_DEPLOY_TOKEN` for `s1` and `s2`,
`PROD_DEPLOY_TOKEN` for `p1` and `p2`. `deploy.sh` stands for that step here.)

## Where it lives, and what starts it: `on:`

Gitea runs every `.yaml` file in `.gitea/workflows/` of the repository, once Actions is enabled for that
repository. `name: pipeline` names the workflow; it becomes the first part of every status check the workflow
reports.

`on:` says which events start it. GitHub's reference: "use `on` to define which events can cause the
workflow to run". Two events matter here:

| Key | Starts a run when | In the example |
|---|---|---|
| `push:` with `branches:` | a push updates one of the listed branches | pushes to `main` and `prod` |
| `pull_request:` | a pull request is opened, or its branch gets new commits | every pull request |

Measured: with `push: branches: [main]` and `pull_request:`, pushing a work branch named `change` started
nothing by itself. Opening a pull request from `change` into `main` started a run with
`gitea.event_name` `pull_request` and `gitea.ref` `refs/pull/1/head`, the pull request's own ref. A push to
`main` started a run with `gitea.ref` `refs/heads/main`.

That is how one file covers the whole path. A pull request gets the checks before anyone merges. The
merge pushes to `main`, which deploys to staging. The merge into `prod`, after an approval, deploys to
production.

```show
title: "Three pushes, and which ones start the workflow"
text: "on: has push to main and prod, and pull_request. Ben works on a branch, opens a pull request, and it is merged."
simplifies: "One workflow; the run's jobs are one arrow per run."
stage:
  nodes:
    ben: {at: [60, 140], icon: "👤", label: Ben}
    git: {at: [320, 140], kind: server, label: Gitea}
    runner: {at: [580, 140], icon: "⚙️", label: runner}
  links: [ben-git, git-runner]
tables:
  "runs":
    columns: [what happened, starts a run, gitea.ref]
    rows: []
simulate:
  - caption: "Ben pushes his branch add-peer. It isn't main or prod, and no pull request is open yet: no run."
    send: [{from: ben, to: git, label: "push add-peer", color: "#1c7ed6"}]
    tables: {"runs": {set: [[push add-peer, "no", ""]]}}
  - caption: "He opens pull request #1 into main. That is a pull_request event: the run checks the pull request's head, on its own ref."
    send: [{from: ben, to: git, label: "open #1", color: "#1c7ed6"}, {from: git, to: runner, label: "run: pull_request", color: "#2b8a3e", at: 0.6}]
    tables: {"runs": {set: [["open pull request #1", "yes", "refs/pull/1/head"]]}}
  - caption: "He pushes a fix to add-peer. The pull request's branch moved, so the pull_request event starts a fresh run on the new commit."
    send: [{from: ben, to: git, label: "push the fix", color: "#1c7ed6"}, {from: git, to: runner, label: "run: pull_request", color: "#2b8a3e", at: 0.6}]
    tables: {"runs": {set: [["push to #1's branch", "yes", "refs/pull/1/head"]]}}
  - caption: "#1 is merged. The merge pushes to main, which is in push: branches, so a run starts on main."
    send: [{from: git, to: runner, label: "run: push to main", color: "#2b8a3e"}]
    tables: {"runs": {set: [[merge into main, "yes", "refs/heads/main"]]}}
```

```quiz
question: "A workflow has on: push: branches: [main] and nothing else. Ben opens a pull request into main. When does the workflow first run?"
choices:
  - text: "Only after the pull request is merged, so its checks never appear on the pull request"
    correct: true
    why: "Without pull_request in on:, nothing starts for the pull request; the merge's push to main is the first event that matches."
  - text: "As soon as the pull request is opened"
    why: "Opening a pull request is a pull_request event, which this workflow doesn't list."
  - text: "On every push to Ben's branch"
    why: "push: is filtered to main, so pushes to other branches start nothing."
```

## Jobs, `runs-on`, `needs` and `if`

Under `jobs:` each key is a job's name: `lint`, `validate`, `staging`, `prod`. Each job runs
on one runner, from start to finish.

- **`runs-on:`** "Each job runs in a runner environment specified by `runs-on`." In Gitea that means
  labels: `runs-on: pyite` asks for a runner with the label `pyite`, and a list asks for a runner that
  has all of them. A job no runner matches waits, as `cicd-primer` showed.
- **`needs:`** "To run jobs sequentially, you can define dependencies on other jobs using the
  `jobs.<job_id>.needs` keyword." Without it, jobs "run in parallel by default". And "If a job fails or is
  skipped, all jobs that need it are skipped".
- **`if:`** "You can use the `jobs.<job_id>.if` conditional to prevent a job from running unless a
  condition is met." In the example, both deploy jobs need `validate`, but `if:` lets each run only for
  pushes to its own branch. A job whose `if:` is false is skipped, which counts as skipped for the jobs
  that need it.

So the example's graph is: `lint`, then `validate`, then one deploy job or none, chosen by the branch.
On a pull request both deploy jobs are skipped: nothing deploys from an unmerged change.

```show
title: "One file, three runs, three different graphs"
text: "The same four jobs. What gitea.ref is decides which deploy job runs."
simplifies: "All four jobs are shown for each run; the runner and the routers are left out."
stage:
  nodes:
    lint: {at: [60, 140], icon: "🔍", label: lint}
    validate: {at: [260, 140], icon: "✅", label: validate}
    stg: {at: [500, 40], icon: "🚀", label: staging}
    prod: {at: [500, 240], icon: "🚀", label: prod}
  links: [lint-validate, validate-stg, validate-prod]
tables:
  "what runs":
    columns: [run, lint, validate, staging, prod]
    rows: []
simulate:
  - caption: "Pull request #1 (gitea.ref refs/pull/1/head): lint and validate run. Neither deploy job's if: is true, so both are skipped."
    send: [{from: lint, to: validate, label: "needs", color: "#2b8a3e"}]
    ports: {stg:validate: {text: "if: false", tone: warn}, prod:validate: {text: "if: false", tone: warn}}
    tables: {"what runs": {set: [["#1", success, success, skipped, skipped]]}}
  - caption: "The merge pushes to main (refs/heads/main): after validate, staging's if: is true, and it deploys to staging."
    send: [{from: validate, to: stg, label: "needs + if", color: "#2b8a3e"}]
    ports: {stg:validate: {text: deploys, tone: ok}, prod:validate: {text: "if: false", tone: warn}}
    tables: {"what runs": {set: [[push to main, success, success, success, skipped]]}}
  - caption: "After approval, the merge into prod (refs/heads/prod): only prod runs."
    send: [{from: validate, to: prod, label: "needs + if", color: "#2b8a3e"}]
    ports: {stg:validate: {text: "if: false", tone: warn}, prod:validate: {text: deploys, tone: ok}}
    tables: {"what runs": {set: [[push to prod, success, success, skipped, success]]}}
  - caption: "A push to prod whose validate fails: both deploy jobs need validate, so both are skipped. Production is never touched by a change that doesn't validate."
    ports: {validate:lint: {text: failure, tone: bad}, stg:validate: {text: skipped, tone: warn}, prod:validate: {text: skipped, tone: warn}}
    tables: {"what runs": {set: [[push to prod, success, failure, skipped, skipped]]}}
```

```quiz
question: "The prod job has if: gitea.ref == 'refs/heads/prod' but no needs:. Someone pushes a broken change to prod. What happens?"
choices:
  - text: "The prod job starts at once, in parallel with lint and validate, and deploys the broken change"
    correct: true
    why: "Jobs run in parallel unless needs: links them; if: only checks the branch, not whether the checks passed."
  - text: "It waits for validate, because validate is listed above it"
    why: "Order in the file means nothing; only needs: makes a job wait."
  - text: "It is skipped, because validate failed"
    why: "Only jobs that need validate are skipped by its failure."
```

## Steps and `run:`: each one a shell script

A job's `steps:` run in order, on the same runner. "Each step runs in its own process in the runner
environment and has access to the workspace and filesystem." A `run:` step "Runs command-line programs
… using the operating system's shell", and "Each `run` keyword represents a new process and shell".

Two things follow:

1. **Nothing in the shell carries over between steps.** A `cd repo` or an `export` in one step is gone in
   the next, which is why the example's lint step says `cd repo && yamllint hosts/`. Files do carry over:
   the clone made by the first step is still in the job's working folder for the second.
2. **The shell is `bash -e`.** With no `shell:` given, the default on Linux is `bash -e {0}`: the step's
   text is written to a script file and run with `bash -e`. Bash's manual says `-e` makes the shell "Exit
   immediately if a pipeline … returns a non-zero status." So the first failing command ends the step, the
   step fails, and the job fails with it.

Measured: each step's log opens with the script it runs and the shell, and a failing step ends with the
exit code.

```text
::group::Run echo deploy; exit 3
echo deploy; exit 3
shell: bash -e {0}
::endgroup::
deploy
##[error]Process completed with exit code 3.
Cleaning up container for job deploy
Job failed
```

`::group::` and `::endgroup::` fold the lines between them in the web page's log view. The last two lines
come from the runner: in host mode, "Cleaning up container" means removing the job's working folder.

```show
title: "Two steps, and what the second one sees"
text: "Step 1 clones the repository and changes into it. Step 2 runs yamllint."
simplifies: "The job's working folder is shown as one path; the clone is one arrow."
stage:
  nodes:
    git: {at: [60, 140], kind: server, label: Gitea}
    s1: {at: [320, 40], icon: "①", label: "step 1: bash -e"}
    s2: {at: [320, 240], icon: "②", label: "step 2: bash -e"}
    wd: {at: [580, 140], icon: "📁", label: "job folder"}
  links: [git-s1, s1-wd, s2-wd]
tables:
  "the job":
    columns: [thing, after step 1, in step 2]
    rows: []
simulate:
  - caption: "Step 1, a new bash: git clone writes repo/ into the job's folder, then cd repo moves this shell into it."
    send: [{from: git, to: s1, label: "git clone", color: "#1c7ed6"}, {from: s1, to: wd, label: "repo/", color: "#1c7ed6", at: 0.6}]
    tables: {"the job": {set: [[repo/ on disk, "yes", ""], [current folder, "repo/", ""]]}}
  - caption: "Step 1's shell exits, and its current folder goes with it."
  - caption: "Step 2 is a new bash, started in the job's folder again. repo/ is still on disk, but this shell is not inside it."
    send: [{from: s2, to: wd, label: "yamllint hosts/", color: "#c92a2a"}]
    tables: {"the job": {set: [[repo/ on disk, "yes", "yes"], [current folder, "repo/", "the job's folder"]]}}
  - caption: "hosts/ is not in the job's folder, so yamllint exits non-zero, bash -e ends the step, and the job fails. Writing cd repo && yamllint hosts/ in step 2 fixes it."
    ports: {s2:wd: {text: exit 1, tone: bad}}
```

```quiz
question: "A step runs three lines: ./render.sh, then vtysh -C -f out/r1.conf, then echo done. render.sh exits 1. What does the step do?"
choices:
  - text: "It stops after render.sh and fails, because the shell is bash -e"
    correct: true
    why: "With -e the shell exits at the first command that returns a non-zero status, and the step fails with that code."
  - text: "It runs all three lines and passes, because the last line succeeded"
    why: "That is what a plain bash script without -e would do; run: steps get bash -e."
  - text: "It runs all three lines and fails at the end"
    why: "bash -e doesn't wait for the end; it stops at the failing command."
```

## Expressions and contexts: `${{ … }}`

`${{ gitea.sha }}` is an **expression**. Gitea fills it in before the step runs: the step's script is
written with the value already in it. The log above shows this: the `Run` line prints the script as it
will run.

The contexts the labs use:

| Expression | Value (measured) |
|---|---|
| `${{ gitea.repository }}` | the owner and repository, `admin/routers` |
| `${{ gitea.sha }}` | the commit the run is for |
| `${{ gitea.ref }}` | `refs/heads/main` for a push to main, `refs/pull/1/head` for pull request #1 |
| `${{ gitea.event_name }}` | `push` or `pull_request` |
| `${{ gitea.token }}` | the job token (next section) |
| `${{ secrets.ROUTER_PW }}` | the secret called `ROUTER_PW` |

The same values are also in the step's environment as variables: measured, `GITEA_REPOSITORY`,
`GITEA_REF`, `GITEA_EVENT_NAME`, `GITEA_ACTOR` and more `GITEA_` names.

Because the value is pasted into the script text, a value that someone else controls can become a
command. A pull request's title is written by whoever opened it. GitHub's guidance on secure use: for
inline scripts, set such a value "to an intermediate environment variable", so it is "used as a variable
and doesn't interact with the script generation process". The example does the same with secrets, which
go in through `env:` (`DEPLOY_TOKEN: ${{ secrets.PROD_DEPLOY_TOKEN }}`) and are read in the script as
`"$DEPLOY_TOKEN"`.

## The job token, and a checkout with `git clone`

A job starts in an empty folder: the repository isn't there until a step fetches it. It needs a
credential to do that, since the router repository is private. Gitea gives each job one: "Every Actions
job receives a built-in token (`GITEA_TOKEN`)", which "can be used to access Gitea (Git over HTTP(S), API
requests, etc.)". In a workflow it is `${{ gitea.token }}`.

What it can reach: "By default, `GITEA_TOKEN` only has access to" the job's own repository and public
repositories read-only; "Access to other private repositories is denied by default." What it may do there
depends on the default mode an administrator sets. In *Permissive* mode it gets "read and write
permissions for most units in the job's repository", in *Restricted* mode only read access to code,
releases and packages. A workflow can lower it further with the `permissions:` key, but "cannot exceed
your configured maximum".

Measured, with the default settings: the job token opened the job's own private repository (HTTP 200)
and was refused another private repository of the same owner (404).

So the checkout is two lines: clone over HTTP with the token as the password, then check out exactly
the commit the run is for. The user name in the URL can be anything (measured: `x-access-token` and `x` both
worked); the token is what Gitea checks. In the log the token shows as `***`, because the runner masks it like a secret.

The token is still a credential. Gitea's pages don't say how long it lives after the job, so don't write
it to a file, and in host mode never outside the job's folder.

```show
title: "Checkout without an action"
text: "The lint job clones the private repository netops/routers with its job token."
simplifies: "The token's permissions are reduced to two outcomes; Gitea's checks are one node."
stage:
  nodes:
    runner: {at: [60, 140], icon: "⚙️", label: "lint job"}
    git: {at: [320, 140], kind: server, label: Gitea}
    own: {at: [580, 40], icon: "📚", label: netops/routers}
    other: {at: [580, 240], icon: "📚", label: "another private repo"}
  links: [runner-git, git-own, git-other]
tables:
  "the job token":
    columns: [request, answer]
    rows: []
simulate:
  - caption: "The job starts with an empty folder and ${{ gitea.token }} filled into its script. In the log the token shows as ***."
  - caption: "git clone http://x-access-token:<token>@git:3000/netops/routers.git: the job's own repository, so Gitea lets the token read it."
    send: [{from: runner, to: git, label: "git clone (job token)", color: "#1c7ed6"}, {from: git, to: own, label: "own repo: allowed", color: "#2b8a3e", at: 0.6}]
    tables: {"the job token": {set: [[clone netops/routers, "allowed"]]}}
  - caption: "git checkout of gitea.sha: the working copy is now exactly the commit this run is checking, not whatever main is by then."
    tables: {"the job token": {set: [[checkout gitea.sha, "the run's own commit"]]}}
  - caption: "A step tries another private repository with the same token. It is not the job's repository, so the answer is 404, as if it didn't exist."
    send: [{from: runner, to: git, label: "GET another repo", color: "#c92a2a"}, {from: git, to: other, label: "denied", color: "#c92a2a", at: 0.6, drop: "404"}]
    tables: {"the job token": {set: [[read another private repo, "404"]]}}
```

```quiz
question: "Why does the checkout step end with git checkout \"${{ gitea.sha }}\" instead of using the branch's latest commit?"
choices:
  - text: "Someone may push again while the job runs; checking out gitea.sha tests exactly the commit this run and its status check belong to"
    correct: true
    why: "The status check is reported on the run's commit, so the job must test that commit and no later one."
  - text: "git clone can't check out branches"
    why: "It can; the point is which commit, not whether a branch works."
  - text: "The job token only allows access to single commits"
    why: "The token gives access to the repository; it doesn't limit which commits."
```

## The status check, and the rule that requires it

Each job reports a **status check** on the commit: the workflow's name, the job's name and the event.
Measured, with a test workflow named `ci`: a pull request run reported `ci / lint (pull_request)`; push
runs reported `ci / lint (push)`, `ci / deploy (push)` and so on, each moving from "Waiting to run" to
"In progress" to "Successful" or "Failing".

A protected branch turns those into a gate. Gitea's protected-branch rules: check **Enable status
check** and list patterns, one per line, in **Status check patterns**. Gitea then "requires at least one
context that matches each pattern to report success on the pull request head commit". The patterns are
globs, so for the example workflow, named `pipeline`, this list on `main`:

```text
pipeline / lint (pull_request)
pipeline / validate (pull_request)
```

requires both jobs to pass on the pull request, and `pipeline / * (pull_request)` would require at least
one `pipeline` job to pass. The labs' `prod` branch requires `pipeline / staging (push)`: the staging
deploy and its post-checks, run by the push to `main`, must have passed on the commit being merged. List only jobs that run on every pull request: the deploy jobs are skipped there, so
they don't belong in `main`'s list. Gitea's settings page offers a table of the check names seen in the
last week to pick from; a name typed with a typo matches nothing, and the merge waits forever.

## Why there are no `uses:` steps

On GitHub, almost every workflow's first step is `uses: actions/checkout@v4`. "Selects an action to run
as part of a step in your job." An action is code from another repository, so the runner has to fetch it.
Gitea's comparison page: actions without a host are fetched "from github.com by default, or from your own
instance when `[actions].DEFAULT_ACTIONS_URL` is set to `self`". Many actions are JavaScript programs and
also need Node.js on the runner.

The labs have no internet. Measured, a job whose only step was `uses: actions/checkout@v4` failed before
running anything:

```text
Prepare all required actions
##[error]git clone --no-checkout -- https://github.com/actions/checkout ...: exit status 128:
fatal: unable to access 'https://github.com/actions/checkout/': Could not resolve host: github.com
Job failed
```

And when the runner starts it tries, and fails, to download Node.js "for JavaScript actions". In these
labs that warning is expected and harmless: no job needs Node.js.

So every step is `run:`, and the checkout is the `git clone` above. Gitea Runner also has a
`builtin:checkout` that runs Git inside the job and downloads nothing; the labs still use plain `run:`
steps, so that every command a job runs is written in the workflow where a reviewer can read it.

## Check your understanding

1. A workflow has `on: pull_request:` only. A pull request is merged into `main`. Does `main` get a run?

   <details class="deeper"><summary>Answer</summary>

   No. The merge is a push to `main`, and `push:` isn't in `on:`. The pull request's head was checked
   before the merge; nothing runs for `main` itself.

   </details>

2. `staging` has `needs: validate`. `validate` is skipped because its own `if:` is false. Does
   `staging` run?

   <details class="deeper"><summary>Answer</summary>

   No: "If a job fails or is skipped, all jobs that need it are skipped".

   </details>

3. A step does `cd repo` and the next step runs `yamllint hosts/`. Why does the second step fail?

   <details class="deeper"><summary>Answer</summary>

   Each `run:` is a new shell, started in the job's folder; the `cd` ended with the first step's shell.

   </details>

4. The job token is refused (404) when a step reads another private repository. Is that a bug?

   <details class="deeper"><summary>Answer</summary>

   No: by default the token reaches only the job's own repository and public repositories; other private
   repositories are denied unless an owner allows them.

   </details>

5. `main` requires `pipeline / lint (pull_request)`, but the workflow's `name:` is changed to `checks`. What
   happens to the next pull request?

   <details class="deeper"><summary>Answer</summary>

   Its job reports `checks / lint (pull_request)`, which doesn't match the pattern, so the required check
   never reports success and the merge stays blocked until the pattern or the name is fixed.

   </details>

## Where you'll see this

- `cicd-pipe-runner`: the first workflow, with a checkout by `git clone` and the job token.
- `cicd-pipe-validate`: `needs:` to make validation a gate, and the status checks `main` requires.
- `cicd-pipe-deploy`: `if:` on the branch, secrets through `env:`, staging then `prod`.
- `cicd-pipe-rollback`: the same file deploying a revert.
- `cicd-troubleshooting`: a job on the wrong runner, a secret not passed, a pipeline green with nothing
  deployed.
- `cicd-primer`: stages, gates, runners, host mode and secrets.

## Reference

- [Gitea documentation: Gitea Actions overview](https://docs.gitea.com/usage/actions/overview): "similar and mostly compatible to GitHub Actions" (the big picture).
- [Gitea documentation: Quick Start](https://docs.gitea.com/usage/actions/quickstart): `.yaml` files in `.gitea/workflows/`, Actions enabled per repository, `on: [push]`, the link to GitHub's workflow syntax (where it lives).
- [GitHub Docs: Workflow syntax for GitHub Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax): `on` and its `push` branch and `pull_request` filters; jobs "run in parallel by default"; `runs-on`; `needs` and "If a job fails or is skipped, all jobs that need it are skipped"; `jobs.<job_id>.if`; `steps`, "Each step runs in its own process"; `run` and "Each `run` keyword represents a new process and shell"; the default shell `bash -e {0}` on non-Windows; `uses` "Selects an action to run" (on, jobs, steps, uses).
- [GNU Bash manual: The Set Builtin](https://www.gnu.org/software/bash/manual/html_node/The-Set-Builtin.html): `-e`, "Exit immediately if a pipeline … returns a non-zero status" (steps).
- [GitHub Docs: Secure use reference](https://docs.github.com/en/actions/reference/security/secure-use): untrusted input in inline scripts set "to an intermediate environment variable" (expressions).
- [Gitea documentation: Actions job token permissions](https://docs.gitea.com/usage/actions/token-permissions/): `GITEA_TOKEN` for Git over HTTP(S) and the API; own repository and public repositories only by default; Permissive and Restricted modes; `permissions:` limited by the configured maximum (the job token).
- [Gitea documentation: Secrets](https://docs.gitea.com/usage/actions/secrets/): `${{ secrets.SECRET_NAME }}` (expressions).
- [Gitea Runner: Jobs](https://docs.gitea.com/runner/jobs/): secrets masked in job logs; the built-in checkout runs `git` and downloads no action (the job token; uses).
- [Gitea documentation: Protected branches](https://docs.gitea.com/usage/access-control/protected-branches): Enable status check, Status check patterns as globs, "at least one context that matches each pattern", `*`, the table of recent check names (the status check).
- [Gitea documentation: Compared to GitHub Actions](https://docs.gitea.com/usage/actions/comparison/): actions fetched from github.com by default or from the instance with `DEFAULT_ACTIONS_URL = self`; `builtin:` actions in Gitea Runner (uses).
- Measured for this lesson with Gitea 28.5.0 and gitea-runner 6.2.1 in `pyite/auto`, offline, a runner registered with `--labels lab:host`: `gitea.ref` `refs/pull/1/head` and `refs/heads/main`; no run for a push to an unlisted branch; the status checks `ci / lint (pull_request)` and `ci / lint (push)`; a step's log with `shell: bash -e {0}` and `Process completed with exit code 3`; the job token answered 200 for its own private repository and 404 for another; the `GITEA_` environment variables; `uses: actions/checkout@v4` failing on `Could not resolve host: github.com`; the runner's failed Node.js download at start. The labs print their own.
