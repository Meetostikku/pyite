# Reading a workflow file: on, jobs, runs-on, needs and run

## Introduction

**The pipeline, in brief.** `cicd-primer` told where pipelines came from: continuous integration (CI), a
check on every change, and continuous deployment (CD), the change put on its way to production by the same
automatic path. A pipeline is a row of jobs and gates that the Git server starts on every push. This lesson
is about the file that is the pipeline: a workflow, written in YAML Ain't Markup Language (YAML).

**Where the file format comes from.** GitHub announced built-in CI/CD for Actions on 8 August 2019, with "a clean
new syntax for expressing workflows based on YAML". The idea it stressed was that "workflows and steps are just
code in a repository, so you can create, share, reuse, and fork your software development practices"
([GitHub blog, 2019](https://github.blog/news-insights/product-news/github-actions-now-supports-ci-cd/)). Gitea's
version arrived in release 1.19.0 ([Gitea blog, 1.19.0](https://blog.gitea.com/release-of-1.19.0/)).

Why does one product's file format run on another's server? The format is GitHub's, and Gitea's release notes
give the reason for copying it:
"you can reuse your familiar workflows and Github Actions in your self-hosted Gitea instance"
([Gitea blog, 1.19.0](https://blog.gitea.com/release-of-1.19.0/)). You gain a syntax you may already know, and the documentation of a second forge (a server that keeps Git
repositories and adds pull requests and reviews around them).

The price is that two products share one format without being the same product, so a key can be valid in
the file and still do nothing. This lesson points out each place where that matters.

**Where this lesson fits.** This is the second reading lesson of the module on pipelines for network changes
(`auto-cicd`), after `cicd-primer`. It reads one workflow file key by key. The labs that follow,
starting with `cicd-pipe-runner`, write such files and grow them stage by stage.

## Before you start

- `cicd-primer`: what a pipeline, a job, a step, a runner, a label and a secret are, and why the labs'
  runner runs in host mode inside its own container.
- `py-reading-data-formats`: YAML Ain't Markup Language (YAML), the format a workflow is written in. Helpful,
  not required.

You also need Git's everyday terms (commit, branch, clone, pull request) and what a protected branch is, from the
GitOps primer, and to know that a shell command ends with an exit status, 0 for success.

## The big picture

`cicd-primer` described a pipeline as stages and gates. This lesson reads the file that is the pipeline,
one key at a time, so that in the labs you can write one and, when it misbehaves, read what it actually
says rather than what you meant.

Gitea Actions can reuse most GitHub Actions workflows and actions (Gitea documentation, Actions overview), and its quick
start points to GitHub's workflow syntax for the details. So this lesson quotes GitHub's syntax
reference where Gitea follows it, and Gitea's own pages where Gitea differs. The outputs were measured for
this lesson with Gitea 28.5.0 and gitea-runner 6.2.1 in `pyite/auto`, offline. The names in the example
(jobs, secrets, the deploy script) are examples; each lab's own file is in its repository.

```show
title: "From a push to a status check"
text: "What happens between git push and the check on the commit, and which key of the file each step reads."
simplifies: "One job; the runner's polling is one message, and the run's other jobs are left out."
scene:
  type: ladder
  parties: [{dev: you}, {git: Gitea}, {runner: "runner (pyite)"}]
  from: "cicd-pipe-runner, Gitea 28.5.0 and gitea-runner 6.2.1 (the runs in this lesson)"
simulate:
  - caption: "You push to a branch. Gitea reads .gitea/workflows/ in the pushed commit and checks on: for whether this push starts the workflow."
    send: [{from: dev, to: git, label: "git push"}]
    mark: {git: {text: "on: matches", tone: info}}
  - caption: "It makes a run with one job per key under jobs:, and holds back any job whose needs: haven't finished."
    mark: {git: {text: "run: jobs queued", tone: info}}
  - caption: "A runner whose label matches runs-on: asks for work and gets the job, with a job token for the repository."
    send: [{from: runner, to: git, label: "any job for pyite?"}, {from: git, to: runner, label: "job lint + token", at: 0.5}]
  - caption: "It runs each run: step in a new shell and reports the result. Gitea shows it on the commit as pipeline / lint (push)."
    send: [{from: runner, to: git, label: "lint: success"}]
    mark: {git: {text: "pipeline / lint (push)", tone: ok}}
```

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
- **Action.** A packaged, reusable step, often from another repository, pulled in with `uses:`. The labs use none.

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

```show
title: "The file as Gitea reads it"
text: "The example workflow drawn as a tree: the triggers, then the four jobs and what each one waits for."
simplifies: "Keys only; the steps' scripts are in the file above."
scene:
  type: tree
  layout: outline
  nodes:
    - {id: wf, label: "pipeline.yaml"}
    - {id: on, label: "on:", parent: wf}
    - {id: push, label: "push: main, prod", parent: on}
    - {id: prq, label: "pull_request", parent: on}
    - {id: jobs, label: "jobs:", parent: wf}
    - {id: lint, label: "lint", parent: jobs}
    - {id: val, label: "validate (needs lint)", parent: jobs}
    - {id: stg, label: "staging (needs validate)", parent: jobs}
    - {id: prod, label: "prod (needs validate)", parent: jobs}
simulate:
  - caption: "on: says what starts a run: a push to main or prod, and any pull request. A push to another branch starts nothing."
    mark: {push: info, prq: info}
  - caption: "Every job runs on a runner labeled pyite. lint has no needs:, so it starts first."
    mark: {lint: {text: starts first, tone: ok}}
  - caption: "validate needs lint: it starts only once lint has passed, and is skipped if lint fails."
    mark: {val: {text: after lint, tone: info}}
  - caption: "Both deploy jobs need validate, and each has an if: on gitea.ref, so a run deploys to staging (main) or to prod (prod), never from a pull request."
    mark: {stg: {text: "if ref is main", tone: warn}, prod: {text: "if ref is prod", tone: warn}}
```

```quiz
question: "In the labs, how does a deploy job get a router's new configuration onto that router?"
choices:
  - text: "It sends the rendered file to the router's netapply deploy interface on port 8080, with that network's token as a Bearer token"
    correct: true
    why: "STAGING_DEPLOY_TOKEN for s1 and s2, PROD_DEPLOY_TOKEN for p1 and p2; deploy.sh stands for that step in the example file."
  - text: "The runner logs in to the router over SSH and types the lines"
    why: "No job in this workflow opens an SSH session; it is one HTTP request per router."
  - text: "The runner copies the file into the router's container with docker"
    why: "The deploy step talks to each router over the network, through netapply; nothing in it touches containers."
```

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
text: "A throwaway on cicd-pipe-runner: a workflow refs.yaml with push to main and prod and pull_request, which prints the event and ref of each run."
simplifies: "The lab's own pipeline.yaml started a run beside refs.yaml each time; only refs.yaml's runs are rows. Ids from one throwaway run."
scene:
  type: lanes
  lanes: [{push: "push add-peer"}, {open: "open #3"}, {fix: "push the fix"}, {merge: "merge #3"}]
  slots: [{event: "event, ref"}, {run: "refs.yaml run"}]
  from: "cicd-pipe-runner throwaway: pr runs after each step, and the refs job logs (Dec 21)"
simulate:
  - caption: "Push the branch add-peer: it isn't main or prod, and no pull request is open yet. Nothing starts."
    pins: {now: run}
    mark: {push.event: {text: "push: not listed", tone: muted}, push.run: {text: no run, tone: muted}}
  - caption: "Open pull request #3 into main: a pull_request event. Run 7 checks the pull request's head, on its own ref."
    mark: {open.event: {text: refs/pull/3/head, tone: info}, open.run: {text: "run 7: success", tone: ok}}
  - caption: "Push a fix to add-peer: the pull request's branch moved, so pull_request starts run 9 on the new commit, 6ed5d7297e."
    mark: {fix.event: {text: refs/pull/3/head, tone: info}, fix.run: {text: "run 9: success", tone: ok}}
  - caption: "Merge #3: the merge is a push to main, which push: branches lists. Run 11 prints event=push ref=refs/heads/main."
    mark: {merge.event: {text: refs/heads/main, tone: info}, merge.run: {text: "run 11: success", tone: ok}}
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

<details class="deeper"><summary>Going deeper: which commit a pull request run really tests</summary>

A pull request is a question: "if this branch were merged, would `main` still be good?" There are two
ways a forge can try to answer it, and they test two different commits.

The first way tests the branch as its author pushed it: the pull request's newest commit, its *head*.
That is what the measured runs here show. In Gitea, `gitea.ref` for pull request #1 was
`refs/pull/1/head`, and `gitea.sha` is the pull request's newest commit. The troubleshooting lab says the
same: "a pull request run here, the pull request's newest commit". The labs' own checkout fetches
`gitea.ref` and then checks out `gitea.sha`, so it tests exactly that commit.

The second way tests the merge itself. GitHub does this. Its events reference gives, for a
`pull_request` run, `GITHUB_REF` as the "PR merge branch `refs/pull/PULL_REQUEST_NUMBER/merge`" and
`GITHUB_SHA` as the "Last merge commit on the `GITHUB_REF` branch". GitHub builds a merge of the pull
request into its base branch and runs the workflow on that. It also says that "Workflows will not run on
`pull_request` activity if the pull request has a merge conflict", since there is then no merge to test.

Why does the difference matter? Picture two pull requests, both opened from the same `main`. Each one
passes on its own head. The first is merged. The second still shows a green check, but that check was
earned on a head that doesn't contain the first change. Each change can be fine alone, and the two
together can still break: two peers given the same address, say, one in each pull request. A head-only
check can't see that.

Fowler calls this kind of clash a **semantic conflict**. A textual conflict, two edits to the same lines, is
one Git notices by itself. In a semantic conflict the text merges cleanly and only the meaning is wrong, so
"the version-control system can't help us" and only a test of the combined result can
([Fowler](https://martinfowler.com/articles/continuousIntegration.html)).

Some teams close the gap before the merge. GitHub's merge queue
builds a temporary branch from the latest target branch, the pull requests ahead in the queue and the new
one, and merges only if the required checks pass on that combination
([GitHub Docs](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/configuring-pull-request-merges/managing-a-merge-queue)).
The cost is waiting: every change is tested once more, in line behind the others.

The example workflow has an answer built in. `on:` lists `push:` for `main` as well as `pull_request:`.
So the merge itself is a push, and the push run lints and validates the merged commit before `staging`
deploys it. A pull request check is an early warning. The push run on `main` is the check on the code
that actually ships.

One more consequence comes from the same rule. A run uses the workflow files of the commit it runs for.
So a fix to the workflow merged into `main` does not reach a pull request whose branch was made before
the fix. That branch needs the fix too: merge `main` into it (**Update branch** in Gitea), or push a new
commit. `cicd-troubleshooting` relies on this rule.

Which pull request actions start a run? GitHub's reference: "By default, a workflow only runs when a
`pull_request` event's activity type is `opened`, `synchronize`, or `reopened`". *Synchronize* means new
commits on the branch. The runs measured here match the first two: opening pull request #3 started run 7,
and pushing a fix to its branch started run 9.

</details>

<details class="deeper"><summary>Going deeper: branch patterns, path filters, and pull requests from forks</summary>

**Patterns, not just names.** The list under `branches:` takes glob patterns, not only exact names.
GitHub's syntax reference says these "accept glob patterns that use characters like `*`, `**`, `+`, `?`,
`!`". Two of them do most of the work. A single `*` "Matches zero or more characters, but does not match
the `/` character": `feature/*` matches `feature/my-branch`. A double `**` matches "any character
including slash (`/`)": `feature/**` also matches `feature/beta-a/my-branch`. The example needs neither.
It lists two exact names, `main` and `prod`, because those are the only branches that deploy.

There is also `branches-ignore:`, the list of branches *not* to run for. You can't have both for one
event: "You cannot use both the `branches` and `branches-ignore` filters for the same event in a
workflow."

**Path filters.** A workflow can also say which *files* a change must touch, with `paths:` or
`paths-ignore:`. With both `branches:` and `paths:` set, the workflow runs only when both filters are
satisfied: a push to `main` that touches no listed path starts nothing. That sounds like a cheap way to
save runner time. Be careful with it: the fold on skipped checks, later in this lesson, shows how a path filter interacts with
a required status check in Gitea.

**Pull requests from forks.** A fork is someone else's copy of the repository. A pull request from a fork
runs code that the repository's owners did not write: the fork's own workflow files and scripts. So both
forges hold back credentials for it. Gitea's secrets page: "Fork pull requests get only the job token
(`GITEA_TOKEN` and `GITHUB_TOKEN`) unless the event is `pull_request_target`." Its token page adds that
fork pull requests "get at most read access to repository contents" and "cannot access other private
repositories."

`pull_request_target` is a different event that runs in the context of the target repository, with its
secrets. GitHub's events reference warns: "Running untrusted code on the `pull_request_target` trigger may
lead to security vulnerabilities." The defensive rule: never use it to build or run a fork's code.

The labs have no forks. Every pull request comes from a branch of `netops/routers` itself, pushed by
someone who may write to that repository. That is a trust decision too: such a run does get the
repository's secrets, as the secrets fold below explains.

</details>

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
text: "cicd-pipe-deploy's pipeline.yaml: the same four jobs in every run. The event and gitea.ref decide which deploy job runs."
simplifies: "Four runs from a Dec 21 run of the series: the customer prefix's three, and a pull request with a bad prefix."
scene:
  type: lanes
  lanes: [{pr: "PR #7"}, {main: "push main"}, {prod: "push prod"}, {bad: "PR #15: bad"}]
  slots: [lint, validate, staging, prod]
  from: "cicd-pipe series, the runs and jobs API (Dec 21 run: runs 12, 13, 15 and 29)"
simulate:
  - caption: "Pull request #7 (refs/pull/7/head): lint and validate run. Neither deploy job's if: is true, so both are skipped. Nothing deploys from an unmerged change."
    pins: {now: validate}
    mark: {pr.lint: {text: success, tone: ok}, pr.validate: {text: success, tone: ok}, pr.staging: {text: skipped, tone: muted}, pr.prod: {text: skipped, tone: muted}}
  - caption: "The merge pushes to main (refs/heads/main): after validate, staging's if: is true, and it deploys to s1 and s2."
    pins: {now: staging}
    mark: {main.lint: {text: success, tone: ok}, main.validate: {text: success, tone: ok}, main.staging: {text: success, tone: ok}, main.prod: {text: skipped, tone: muted}}
  - caption: "After alex's approval, the fast-forward into prod (refs/heads/prod): only prod runs, and deploys to p1 and p2."
    pins: {now: prod}
    mark: {prod.lint: {text: success, tone: ok}, prod.validate: {text: success, tone: ok}, prod.staging: {text: skipped, tone: muted}, prod.prod: {text: success, tone: ok}}
  - caption: "A pull request with the prefix 10.1.1.0/33: validate fails, and both deploy jobs need validate, so both are skipped whatever their if: says."
    pins: {now: validate}
    mark: {bad.lint: {text: success, tone: ok}, bad.validate: {text: failure, tone: bad}, bad.staging: {text: skipped, tone: muted}, bad.prod: {text: skipped, tone: muted}}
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

<details class="deeper"><summary>Going deeper: what a label is, and why "parallel" jobs still wait in line</summary>

**A label has two halves.** On the runner side, a label is a name plus a way to run the job. The labs'
runner is configured with one label, `pyite:host`. The name is `pyite`. The part after the colon says
how: `host` runs the job straight on the runner's machine, with no container. Gitea Runner's labels page
shows the other kinds. `ubuntu-latest:docker://docker.gitea.com/runner-images:ubuntu-latest` runs the job
in a Docker container from that image. A bare name with nothing after it runs on the runner host, like
`host`.

On the workflow side you write only the name: "In `runs-on`, use the name before `:docker`,
`:kubernetes://<image>` or `:host`." So `runs-on: pyite` never says *how* the job runs. The runner that
takes it decides. The same workflow could run in host mode on one runner and in a container on another,
if both offered a label named `pyite`. That is one reason a repository should know which runners can take
its jobs.

With a list under `runs-on:`, "A runner needs all labels in `runs-on`." When more than one of a runner's
labels could choose the environment, "The first matching label selects the environment, with exact
matches taking priority."

Labels can change after registration. Set `runner.labels` in the runner's configuration file and restart
the runner. The page warns that "`daemon --labels` and `GITEA_RUNNER_LABELS` take priority" over that
setting, so a label passed on the command line wins over the file.

**Parallel is a permission, not a promise.** GitHub's reference says jobs "run in parallel by default".
That means nothing makes them wait for each other. Whether they really run at the same time depends on
how many runner slots are free. Gitea Runner's `runner.capacity` is the "Maximum number of jobs that can
run at once", and its default is `1`. The labs' runner keeps that default, with the comment "one job at a
time", and asks Gitea for work every 2 seconds (`fetch_interval: 2s`).

So in the labs, jobs without `needs:` are *allowed* to run together, but the one runner takes them one
after another. That doesn't change what `needs:` is for. `needs:` is about order and about gating: "only
if that job passed". It is not about speed. In the quiz above, a `prod` job with no `needs:` may start
before `lint` has finished, or before it has even started. Nothing in the file stops it.

**A job that never ends holds the slot.** With capacity 1, a job that hangs blocks every job behind it.
The runner's `runner.timeout` is the "Maximum job duration", default `3h`, and "Gitea's own job timeout
may stop a job earlier." Three hours is a long time for a deploy to sit stuck. A deploy step that talks to
a router should set its own short timeout on each request, so it fails fast and says why.

</details>

<details class="deeper"><summary>Going deeper: running a job after a failure with success(), failure() and always()</summary>

The example's deploy jobs say `if: gitea.ref == 'refs/heads/prod'`, and the lesson says they are skipped
when `validate` fails. Where in that `if:` is there anything about `validate`? Nowhere you can see.
GitHub's expressions reference explains it: "A default status check of `success()` is applied unless you
include one of these functions." So the deploy job's real condition is "every job I need succeeded, *and*
the ref is `prod`". The hidden `success()` is why `needs:` gates.

The status functions, as GitHub defines them:

| Function | True when |
|---|---|
| `success()` | "all previous steps have succeeded" (the default) |
| `failure()` | "any previous step of a job fails" |
| `cancelled()` | "the workflow was canceled" |
| `always()` | always: it "returns `true`, even when canceled" |

Inside a job, these let a step run after an earlier step failed. A step with `if: failure()` can print a
router's last log lines so the job log explains the failure. At the job level, GitHub's `needs` example
has a third job that "uses the `always()` conditional expression so that it always runs after `job1` and
`job2` have completed, regardless of whether they were successful." That is the shape of a job that
collects reports or sends a note when a run is red.

There are two traps. The first: `always()` ignores the gate, so never put it on a deploy job. A deploy
with `if: always()` deploys the very change that `validate` just rejected. GitHub warns: "Avoid using
`always` for any task that could suffer from a critical failure". It recommends `if: ${{ !cancelled() }}`
instead, which still runs after a failure but stops when someone cancels the run.

The second trap is in how you write it. GitHub's reference says that in `if:` "you can, optionally, omit
the `${{ }}` expression syntax". The example does omit it. But "You must always use the `${{ }}`
expression syntax or escape with `''`, `""`, or `()` when the expression starts with `!`." So write
`${{ !cancelled() }}` in full.

A related key is `continue-on-error: true` on a step. It "Prevents a job from failing when a step fails."
It can be useful for a step that only reports. On a check step it turns a real failure into a green job,
which is the opposite of a gate.

Gitea follows GitHub's expression syntax here. Its comparison page lists no difference for these
functions; it does note that "Gitea checks context availability in `run-name`, `uses` and
`jobs.<job_id>.if`", which is about which contexts those keys may read, not about the status functions.

</details>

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
text: "A throwaway on cicd-pipe-runner: step 1 clones and runs cd repo; step 2 runs yamllint hosts/ without cd repo."
simplifies: "The Run headers and env: lines are left out, and step 1's listing is cut after network.yaml (templates/ and tools/ follow)."
scene:
  - {type: terminal, host: "the lint job's log", prompt: "Run", from: "cicd-pipe-runner throwaway: the steps-demo job log, gitea-runner 6.2.1 (Dec 21)"}
  - type: tree
    from: "cicd-pipe-runner throwaway: ls -F in each step (Dec 21)"
    nodes:
      - {id: job, label: "the job folder"}
      - {id: repo, parent: job, label: "repo/", hidden: true}
      - {id: hosts, parent: repo, label: "hosts/", hidden: true}
      - {id: nw, parent: repo, label: network.yaml, hidden: true}
simulate:
  - caption: "Step 1 is a new bash in the job's folder. It clones into repo/, changes into it and lists it: hosts/ is there."
    add: [repo, hosts, nw]
    run:
      cmd: "git clone … repo; cd repo && git checkout …; pwd; ls -F"
      out: |
        /var/lib/gitea-runner/work/2161175400033b02/hostexecutor/repo
        README.md
        envs/
        hosts/
        network.yaml
      hl: {"hosts/": ok}
    mark: {repo: {text: "step 1 is here", tone: info}}
  - caption: "Step 1's shell exits. repo/ stays on disk; the cd went with the shell."
    mark: {repo: {text: on disk, tone: muted}}
  - caption: "Step 2 is a new bash, started in the job's folder again. It sees repo/ only."
    run:
      cmd: pwd; ls -F
      out: |
        /var/lib/gitea-runner/work/2161175400033b02/hostexecutor
        repo/
    mark: {job: {text: "step 2 is here", tone: info}}
  - caption: "yamllint hosts/ finds no hosts/ there. bash -e ends the step and the job fails. cd repo && yamllint hosts/ fixes it."
    run:
      cmd: yamllint hosts/
      out: |
        [Errno 2] No such file or directory: 'hosts/'
        ##[error]Process completed with exit code 255.
      hl: {"exit code 255": bad}
    mark: {hosts: {text: "not from here", tone: bad}}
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

<details class="deeper"><summary>Going deeper: where bash -e does not stop a step</summary>

`bash -e` is the safety net that makes a failing command fail the step. It has holes, and each hole is a
way for a step to stay green while something inside it went wrong. Bash's manual lists the cases where a
failing command does *not* end the shell:

- a command in the test of an `if`, or in the condition of a `while` or `until` loop;
- any command in a `&&` or `||` list except the one after the last `&&` or `||`;
- any command in a pipeline except the last one, unless `pipefail` is set;
- a command whose status is inverted with `!`.

The first is on purpose. `if grep -q 10.2.2.0 out/s1.conf; then …` is meant to be allowed to fail. The
others catch people out.

**A `&&` list in the middle of a script.** The example's lint step is `cd repo && yamllint hosts/`. It is
the step's only line, so the step ends with yamllint's exit status, and a lint error fails the step.
GitHub's reference explains why: "`sh`-like shells exit with the exit code of the last command executed
in a script."

Now put the same line in the *middle* of a longer step. If `cd repo` fails, yamllint never
runs, and by the manual's rule the failing `cd` does not end the shell. The script goes on to the next
line. If the last line succeeds, the step is green, with no lint run at all.

**A pipeline.** Suppose a step renders and keeps a copy of the output:
`python3 tools/render.py staging | tee build.log`. A pipeline's status is the status of its *last*
command, here `tee`, and `tee` succeeds as long as it can write the file. The render can fail and the
step stays green. The fix is `pipefail`. The manual: "If set, the return value of a pipeline is the value
of the last (rightmost) command to exit with a non-zero status". It is off by default.

GitHub's reference has a detail that matters here. With no `shell:` key, a step runs `bash -e {0}`. With
`shell: bash` written out, it runs `bash --noprofile --norc -eo pipefail {0}`. The page notes that the
default "runs a different command to when `bash` is specified explicitly", and that for `bash`, "`-o
pipefail` is also applied to enforce early exit from pipelines".

So you have two ways to close the
pipeline hole. Write `shell: bash` on the step, or make the step's first line `set -o pipefail`. In that
line, `set` changes a shell option, `-o` names the option to turn on, and `pipefail` is the option.

**A command that succeeds at failing.** Some programs exit 0 even when the thing they did went wrong.
`curl` is the one a deploy step is most likely to meet. Its manual says: "By default, curl does not
consider HTTP response codes to indicate failure." A deploy request refused with HTTP 401 or 500 still
exits 0, and `bash -e` sees nothing wrong.

With `-f` (`--fail`), curl will "Fail with error code 22 and
with no response body output at all" for HTTP response codes of 400 or greater. The labs' own calls to Gitea's API
check the status code another way: `-w '%{http_code}\n'` prints the code, so a script or a person can
compare it.

The lesson from all three is the same one `cicd-troubleshooting` teaches: a green job says that no
command the shell checked failed. It does not say the network changed. Make every check that matters a
command whose exit status says so, and confirm on the network itself.

</details>

```quiz
question: "A step's only line is python3 tools/render.py staging | tee build.log, with no shell: key. render.py exits 1 and tee works. What does the step report?"
choices:
  - text: "Success, because a pipeline's status is its last command's, and bash -e without pipefail ignores the others"
    correct: true
    why: "The default shell is bash -e {0}. Without pipefail the pipeline returns tee's status, 0. shell: bash, or set -o pipefail, turns it into a failure."
  - text: "Failure, because bash -e stops at any command that fails"
    why: "Bash's manual excepts every command of a pipeline but the last unless pipefail is set."
  - text: "Failure with exit code 22"
    why: "Exit code 22 is what curl --fail returns for an HTTP error; nothing here runs curl."
```

## Expressions and contexts: `${{ … }}`

`${{ gitea.sha }}` is an **expression**. Gitea fills it in before the step runs: the step's script is
written with the value already in it. The log above shows this: the `Run` line prints the script as it
will run.

The contexts the labs use:

| Expression | Value (measured) |
|---|---|
| `${{ gitea.repository }}` | the owner and repository, `netops/routers` in the labs |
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

```show
title: "The same expression, two events"
text: "Values measured for this lesson in the labs' repository, for a pull request and for the push that merged it."
simplifies: "Four contexts; the job token and the secrets are never printed."
scene: {type: table, from: "cicd-pipe-runner throwaway: the refs job logs (Dec 21)"}
tables:
  "filled in before the step runs":
    columns: [expression, pull request 1, push to main]
    rows:
      - ["gitea.repository", netops/routers, netops/routers]
      - ["gitea.event_name", pull_request, push]
      - ["gitea.ref", refs/pull/1/head, refs/heads/main]
      - ["a PR's title", typed by its author, "-"]
simulate:
  - caption: "gitea.repository is the same in every run of this repository: the checkout uses it to build the clone URL."
    mark: {"filled in before the step runs": {"gitea.repository": ok}}
  - caption: "event_name and ref say why the run started. The deploy jobs' if: reads gitea.ref, so a pull request's refs/pull/1/head deploys nothing."
    mark: {"filled in before the step runs": {"gitea.event_name": info, "gitea.ref": info}}
  - caption: "Gitea pastes each value into the script's text before the shell sees it. A value someone else writes, such as a pull request's title, can carry a command that way."
    mark: {"filled in before the step runs": {"a PR's title": bad}}
  - caption: "The safe form: put it in env: and read it as \"$VAR\" in the script, as the example does with the deploy tokens. Then it is data, not script."
    tables: {"filled in before the step runs": {set: [["a PR's title", "via env: only", "-"]]}}
    mark: {"filled in before the step runs": {"a PR's title": ok}}
```

```quiz
question: "A step pastes a pull request's title into its run: script through a ${{ }} expression. Why is that risky?"
choices:
  - text: "The value is written into the script text before it runs, so a title containing shell syntax becomes part of the command; pass it in through env: and read the variable instead"
    correct: true
    why: "GitHub's secure-use guidance: an intermediate environment variable keeps the value out of the script generation process. The example does the same with secrets."
  - text: "Expressions are evaluated only after the step finishes"
    why: "They are filled in before the step runs; the Run line in the log shows the script with the values already in it."
  - text: "The title would be masked in the log like a secret"
    why: "Only secrets are masked. The danger is not what the log shows but what the shell runs."
```

<details class="deeper"><summary>Going deeper: secrets, who can read them, and what the mask can't catch</summary>

**Names and levels.** Gitea keeps secrets at three levels: a user's, an organization's and a
repository's. The labs' deploy tokens are secrets of the repository `netops/routers`. When two levels
have a secret of the same name, "Repository secrets override matching user or organization secrets."
Names follow rules: "Use only `a-z`, `A-Z`, `0-9` and `_`." A name can't start with a digit, `GITHUB_` or
`GITEA_`, the name `CI` is reserved, and case is ignored. So `prod_deploy_token` and `PROD_DEPLOY_TOKEN`
are the same secret.

**The mask is for logs, not for safety.** Gitea Runner's jobs page: "The runner masks secrets and
`::add-mask::` values in logs, summaries and container names." That is why the job token shows as `***`.
Masking works by spotting the secret's exact text in the output. Change the text and the mask may miss
it. GitHub's secure-use guide: "Because there are multiple ways a secret value can be transformed,
automatic redaction is not guaranteed." Encode a token in another form, cut part of it out, or wrap it in
a larger blob, and the log can show it.

GitHub's advice follows from that. Keep each sensitive value in
its own secret, and "do not use a blob of JSON, XML, or YAML (or similar) to encapsulate a secret value".
(JSON is JavaScript Object Notation, and XML is Extensible Markup Language: two text formats for
structured data, like YAML.)

If a step makes a new sensitive value from a secret, register that too: a
value that is not a secret can be masked with the `::add-mask::VALUE` line. Gitea's runner page adds one
more guard: "`needs.<job>.outputs.<name>` returns an empty value for outputs containing secrets."

**Any job that names a secret gets it.** This is the point that matters most for defense. A step gets a
secret when the workflow names it, as the example does with
`DEPLOY_TOKEN: ${{ secrets.PROD_DEPLOY_TOKEN }}`. The `if:` on the `prod` job decides whether that *job*
runs. It does not tie the secret to the `prod` branch.

The one case Gitea's secrets page names for holding
secrets back is a fork pull request. And GitHub's way of binding a secret to a protected stage, an *environment*, is not
available: Gitea's comparison page says "Gitea ignores `jobs.<job_id>.environment`."

Put that next to a rule from the first fold: a run uses the workflow files of the commit it runs for. A
pull request from a branch of `netops/routers` runs that branch's workflow, with the repository's
secrets. So whoever may push a branch and open a pull request could, by changing the workflow in that
branch, have a job read a secret. GitHub's guide says the same of its own platform: "Any user with write
access to your repository has read access to all secrets configured in your repository."

This risk has a name. The Open Worldwide Application Security Project (OWASP) lists it among its top ten
CI/CD risks as **poisoned pipeline execution**: someone who can write to the repository, but not to the
build machine, gets the pipeline to run their commands. The *direct* form changes the workflow file. The
*indirect* form leaves that file alone and changes something it calls ([OWASP, CICD-SEC-4](https://owasp.github.io/www-project-top-10-ci-cd-security-risks/CICD-SEC-04-Poisoned-Pipeline-Execution)). The
second is easier to miss in review.

In the example, the renderer is a Python script in the same
repository, so an edit to it runs on the runner just as surely as an edit to the workflow. OWASP's first
recommendation is to run unreviewed code on isolated nodes that hold no secrets.

That is why the defenses are about people and review, not about the file alone:

- Give write access to the repository only to the people who would be trusted with its secrets.
- Review a change to `.gitea/workflows/` like a change to who holds a credential. `cicd-troubleshooting`
  makes the same point in its security notes.
- Keep each token as narrow as the job needs. The labs keep one token per network:
  `STAGING_DEPLOY_TOKEN` for `s1` and `s2`, `PROD_DEPLOY_TOKEN` for `p1` and `p2`.
- After any leak, rotate the secret: replace it with a new value, so the old one stops working. That is
  the first thing the tj-actions advisory, later in this lesson, asks for.

</details>

## The job token, and a checkout with `git clone`

A job starts in an empty folder: the repository isn't there until a step fetches it. It needs a
credential to do that, since the router repository is private. Gitea gives each job one: a built-in token, `GITEA_TOKEN`, for "Git over HTTP(S) or API requests". In a workflow it is `${{ gitea.token }}`.

What it can reach: by default, `GITEA_TOKEN` "can access the job's repository and read public repositories". Other
private repositories stay closed to it unless a cross-repository access setting grants read access. What it may do there
depends on the default mode an administrator sets. In *Permissive* mode it gets "read and write
access to most units in the job's repository", in *Restricted* mode only read access to code,
releases and packages. A workflow can lower it further with the `permissions:` key, but never above
the maximum.

Measured, with the default settings: the job token opened the job's own private repository (HTTP 200)
and was refused another private repository of the same owner (404).

So the checkout is two lines: clone over HTTP with the token as the password, then check out exactly
the commit the run is for. The user name in the URL can be anything (measured: `x-access-token` and `x` both
worked); the token is what Gitea checks. In the log the token shows as `***`, because the runner masks it like a secret.

The token is still a credential. Gitea's pages don't say how long it lives after the job, so don't write
it to a file, and in host mode never outside the job's folder.

```show
title: "Checkout without an action"
text: "A throwaway on cicd-pipe's repository: a job uses its job token on its own private repository, then on another private repository of netops."
simplifies: "Each Git request is shown as the first one git makes, GET …/info/refs, asked with curl in the job. One throwaway run."
scene:
  type: ladder
  parties: [{job: "job: checkout"}, {git: Gitea}]
  from: "cicd-pipe series throwaway: the token-demo job log (Dec 21)"
simulate:
  - caption: "The job starts with an empty folder and the job token in its step's env. The log masks it: token: ***."
    mark: {job: {text: "token: ***", tone: info}}
  - caption: "The first request of a clone of netops/routers, the job's own private repository, with the token as the password: 200. The clone and the checkout of the run's commit follow."
    send: [{from: job, to: git, label: "GET netops/routers.git/info/refs"}, {from: git, to: job, label: "200", at: 0.5}]
  - caption: "The same token on netops/other, another private repository of the same owner: 404, as if it didn't exist. git ls-remote says the repository is not found."
    send: [{from: job, to: git, label: "GET netops/other.git/info/refs"}, {from: git, to: job, label: "404", at: 0.5}]
  - caption: "The API agrees: GET /api/v1/repos/netops/routers is 200, netops/other is 404. The token reaches the job's own repository only."
    send: [{from: job, to: git, label: "GET /api/v1/repos/netops/other"}, {from: git, to: job, label: "404", at: 0.5}]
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

<details class="deeper"><summary>Going deeper: permissions:, giving each job less than the default</summary>

The job token's power has three layers. Gitea's token page calls the top one the *maximum*: an
administrator's ceiling. Below it are the repository's or owner's *default* permissions, Permissive or
Restricted. At the bottom is the workflow's own `permissions:` key, which can only take power away:
it can never go above the maximum.

The key takes a scope and a value. The scopes Gitea supports are `contents` (which covers code and
releases), `issues`, `pull-requests`, `actions`, `wiki`, `projects`, and `packages` where supported. Each
gets `read`, `write` or `none`. `read-all` and `write-all` set every scope at once. Some of GitHub's
scopes are not supported: `statuses`, `checks`, `deployments`, `id-token`, `security-events` and `pages`.

`permissions:` can sit at the top of the workflow, for every job, or under a single job as
`jobs.<job_id>.permissions`. The job's own setting wins over the workflow's. With neither, the
repository's or owner's defaults apply, and everything is still capped by the maximum.

The labs' pipeline in `cicd-pipe-deploy` starts with:

```yaml
permissions:
  contents: read
```

`contents: read` lets every job's token clone the repository, which is all a checkout needs. It gives no
write access to code, so a job can't push to the repository with its token.

GitHub's guide states the principle:
"You should therefore make sure that the `GITHUB_TOKEN` is granted the minimum required permissions." It
also notes that permissions "can then be increased, as required, for individual jobs within the workflow
file." So the pattern is a narrow default at the top, and a wider grant only on the one job that needs
it.

**Reaching another repository.** The measured 404 for `netops/other` is the default, not a fault. Gitea's
page describes how an owner opens it up. For repositories with the same owner, turn on **Cross-Repository
Access** in the user's or organization's settings. For a repository of a different owner, that
repository's settings must add the other owner as a collaborative owner, and only that owner's private
repositories become reachable. Fork pull requests are limited further: they "get at most
read access to repository contents".

</details>

## The status check, and the rule that requires it

Each job reports a **status check** on the commit: the workflow's name, the job's name and the event.
Measured, with a test workflow named `ci`: a pull request run reported `ci / lint (pull_request)`; push
runs reported `ci / lint (push)`, `ci / deploy (push)` and so on, each moving from "Waiting to run" to
"In progress" to "Successful" or "Failing".

A protected branch turns those into a gate. Gitea's protected-branch rules: check **Enable status
check** and list patterns, one per line, in **Status check patterns**. Gitea then says: "Each pattern must match at least one
context on the pull request's head commit. All matches must pass." The head commit is the pull request's newest commit. The
patterns are globs, the wildcard patterns that the fold on branch patterns describes, so for the example workflow, named `pipeline`, this list on `main`:

```text
pipeline / lint (pull_request)
pipeline / validate (pull_request)
```

requires both jobs to pass on the pull request, and `pipeline / * (pull_request)` would require at least
one `pipeline` job to pass. The labs' `prod` branch requires `pipeline / staging (push)`: the staging
deploy and its post-checks, run by the push to `main`, must have passed on the commit being merged.

List only jobs that run on every pull request: the deploy jobs are skipped there, so
they don't belong in `main`'s list. Gitea's settings page offers a table of the check names seen in the
last week to pick from; a name typed with a typo matches nothing, and the merge waits forever.

```show
title: "Six checks on one pull request, and the ones the rule asks for"
text: "pr checks 15 in cicd-pipe-policy, read against main's required checks before and after the policy job is added."
simplifies: "Each check and pattern starts with pipeline / , left out of the cells; two of the six checks on #15 are not shown, and the rule's required approval is left out."
scene: {type: table, from: "cicd-pipe-policy, pr checks 15 (Dec 21 run)"}
tables:
  "checks on #15":
    columns: ["check (pipeline / …)", result]
    rows:
      - ["lint (pull_request)", success]
      - ["validate (pull_request)", success]
      - ["policy (pull_request)", failure]
      - ["staging (push)", skipped]
  "main requires":
    columns: ["pattern (pipeline / …)"]
    rows:
      - ["lint (pull_request)"]
      - ["validate (pull_request)"]
simulate:
  - caption: "Every job reports a check named workflow / job (event). On a pull request the deploy jobs are skipped by their if:."
    mark: {"checks on #15": {"staging (push)": muted}}
  - caption: "main's rule lists two patterns. Each must match a successful check on the pull request's head commit: both do."
    mark: {"main requires": {"lint (pull_request)": ok, "validate (pull_request)": ok}}
  - caption: "The policy job failed, but no pattern asks for it, so it doesn't block the merge. A red check that isn't required is only advice."
    mark: {"checks on #15": {"policy (pull_request)": warn}}
  - caption: "The lab adds the policy job's name to the list. Now a red policy check refuses the merge, whoever approves."
    tables: {"main requires": {set: [["policy (pull_request)"]]}}
    mark: {"main requires": {"policy (pull_request)": bad}}
```

```quiz
question: "main's rule lists the pattern `pipeline / deploy (pull_request)`. Every pull request now waits forever. Why?"
choices:
  - text: "The deploy jobs are skipped on pull requests, so no check with that name ever reports success"
    correct: true
    why: "Gitea waits for a matching context to succeed on the pull request's head commit. List only jobs that run on every pull request."
  - text: "Status check patterns can't contain spaces"
    why: "The example's own patterns, such as pipeline / lint (pull_request), contain spaces and work."
  - text: "Gitea only checks push runs"
    why: "A pull request run reported ci / lint (pull_request) in the measured test; those are exactly the checks the rule reads."
```

<details class="deeper"><summary>Going deeper: a skipped check is not the same on every forge</summary>

A required check can end in four ways: success, failure, still waiting, or skipped. The first three are
clear. *Skipped* is where Gitea and GitHub disagree, and the difference decides whether a rule is a wall
or a hole.

**Two ways to skip.** A job can be skipped by its own `if:`, or by a `needs:` job that failed. A whole
workflow can be skipped too: its branch or path filters in `on:` don't match, so no run starts at all.

**GitHub.** Its documentation on job conditions says: "A job that is skipped will report its status as
"Success"." And: "It will not prevent a pull request from merging, even if it is a required check." GitHub's
page on troubleshooting required checks adds that a job skipped because a job it needs failed may not
block merging either, and suggests `always()` with `needs:` for a required check that depends on other
jobs.

A *workflow*
skipped by path or branch filters goes the other way: "Associated checks stay in a "Pending" state and
block merging." GitHub's advice: "Avoid requiring workflows that can be skipped."

**Gitea.** The comparison page gives the opposite rule for filters: "If branch or path filters skip a
required check, it counts as successful." It also says that "Filtered `pull_request` workflows from forks
stay pending."

**Why this is a defense question.** Suppose someone adds a path filter to save runner time, so the
pipeline runs only when `hosts/` changes:

```yaml
on:
  pull_request:
    paths: ['hosts/**']
```

A pull request that changes only `tools/render.py` now starts no run. Under Gitea's rule, the required
`pipeline / lint (pull_request)` and `pipeline / validate (pull_request)` count as successful. The change
to the renderer, the code that writes every router's configuration, can merge untested. On GitHub the
same filter would leave the pull request blocked and waiting instead. Neither result is what the author
of the filter wanted.

The rules to keep, on either forge:

- Don't put branch or path filters on a workflow whose jobs are required checks.
- Require the jobs that run on every pull request. Leave out jobs that are skipped there by design, like
  the deploy jobs.
- After changing a workflow or a protection rule, open a test pull request and read its checks. A rule is
  only as good as the check names it really matches, as the `name:` question at the end of this lesson
  shows.

</details>

```quiz
question: "main requires pipeline / lint (pull_request). Someone adds paths: ['hosts/**'] under pull_request:. A pull request changes only tools/render.py. What does Gitea do?"
choices:
  - text: "No run starts, and the required check counts as successful, so the pull request can merge untested"
    correct: true
    why: "Gitea's comparison page: if branch or path filters skip a required check, it counts as successful. Keep filters off workflows whose jobs are required."
  - text: "The pull request waits forever for the check"
    why: "That is GitHub's documented behavior for a workflow skipped by filters; Gitea's comparison page gives the opposite rule."
  - text: "The run starts anyway, because required checks ignore path filters"
    why: "The filter decides whether a run starts at all; the protection rule only reads the checks that result."
```

## Why there are no `uses:` steps

On GitHub, the step `uses: actions/checkout@v4` checks out your repository on the runner, so the workflow
can reach its files. GitHub's workflow syntax says that `uses` "Selects an action to run as part of a step
in your job." The action can be defined in the workflow's own repository, in a public repository or in a
published Docker image. This one is in another repository, so the runner has to fetch it.
Gitea's comparison page: actions without a host are fetched from github.com by default, or from your own
instance when `[actions].DEFAULT_ACTIONS_URL` is set to `self`. Many actions are JavaScript programs and
also need Node.js on the runner.

The labs have no internet. Measured, a job whose only step was `uses: actions/checkout@v4` failed before
running anything:

```text
Prepare all required actions
##[error]git clone --no-checkout -- https://github.com/actions/checkout ...: exit status 128:
fatal: unable to access 'https://github.com/actions/checkout/': Could not resolve host: github.com
Job failed
```

```show
title: "A uses: step in a lab with no internet"
text: "The measured job whose only step was uses: actions/checkout@v4, read line by line."
simplifies: "The job log above; the clone's full URL is cut where the log cuts it."
scene: {type: terminal, host: "the job's log", prompt: "log", from: "measured for this lesson: Gitea 28.5.0, gitea-runner 6.2.1, offline"}
simulate:
  - caption: "Before any step runs, the runner fetches every action the job uses. That is where this job stops."
    run:
      cmd: Prepare all required actions
      out: |
        ##[error]git clone --no-checkout -- https://github.com/actions/checkout ...: exit status 128:
      hl: {"https://github.com/actions/checkout": warn}
  - caption: "The action is code in another repository, here on github.com. The lab has no DNS for it, so the clone fails."
    run:
      out: |
        fatal: unable to access 'https://github.com/actions/checkout/': Could not resolve host: github.com
      hl: {"Could not resolve host: github.com": bad}
  - caption: "The job fails without running a single step. With run: steps and a git clone from the lab's own Gitea, nothing has to be fetched."
    run:
      out: Job failed
      hl: {"Job failed": bad}
```

And when the runner starts it tries, and fails, to download Node.js "for JavaScript actions". In these
labs that warning is expected and harmless: no job needs Node.js.

So every step is `run:`, and the checkout is the `git clone` above. That keeps every command a job
runs written in the workflow, where a reviewer can read it.

Keeping every command readable in the workflow has a real incident behind it. `tj-actions/changed-files` was an action used by more
than 23,000 repositories on GitHub. Workflows named it by a version tag, such as `@v44.5.1`, which is only a
movable label on a commit.

On 14 and 15 March 2025, attackers who got into the action's repository
moved several of its version tags to point at a commit of their own. Workflows that ran the action in
that window ran their code, which read secrets from the runner's memory and printed them in the job's
log, readable by anyone where logs were public (CVE-2025-30066).

Nothing in those workflow files had changed, so no review could have caught it: the code that ran was
in another repository. GitHub's own hardening guide warns that a tag can be moved or deleted by whoever
gains access to the action's repository, and **recommends pinning each action to a full-length commit
SHA**, the commit's hash, which nobody can move. The labs take the rule one step further: no fetched code at all, only `run:` steps you can read.

```show
title: A tag moved under 23,000 repositories
text: "How a workflow that never changed ran an attacker's code, March 2025 (GitHub advisory GHSA-mrrh-fwg8-r2c3, CVE-2025-30066)."
simplifies: "One workflow and one moved tag; the advisory lists several tags and the attacker's way in is left out."
stage:
  nodes:
    wf: {at: [40, 130], kind: host, label: your workflow file}
    runner: {at: [250, 130], kind: server, label: runner}
    action: {at: [460, 130], kind: cloud, label: tj-actions repo}
  links:
    - wf-runner
    - {runner-action: by tag}
start:
  ports: {wf:runner: "uses: …@tag"}
simulate:
  - caption: "Before 14 March: the workflow names the action by a tag. The runner fetches whatever commit the tag points at."
    send:
      - {from: wf, to: runner, label: run the workflow}
      - {from: runner, to: action, label: fetch @tag, at: 0.6}
  - caption: "14 March 2025: with access to the action's repository, attackers move several version tags to a malicious commit (GHSA-mrrh-fwg8-r2c3)."
    ports: {action:runner: {text: tags moved, tone: bad}}
  - caption: "The workflow file is unchanged, but the next run fetches the attacker's commit through the same tag."
    send:
      - {from: runner, to: action, label: fetch @tag}
      - {from: action, to: runner, label: malicious commit, color: "#c92a2a", at: 0.6}
  - caption: "That code reads secrets from the runner's memory and prints them in the job log, readable wherever logs are public. More than 23,000 repositories used the action."
    ports: {runner:wf: {text: secrets in log, tone: bad}}
  - caption: "The advice afterwards: rotate the secrets, and pin each action to a full commit hash, which nobody can move (GitHub, Secure use reference). The labs fetch no actions at all."
    links: {runner:action: none}
    ports: {action:runner: null, runner:wf: null, wf:runner: {text: "run: steps only", tone: ok}}
```

```quiz
question: "In a lab, a job whose only step is `uses: actions/checkout@v4` fails before running anything. Why?"
choices:
  - text: "The action is code from another repository, fetched from github.com by default, and the labs have no internet"
    correct: true
    why: "Gitea's comparison page: actions without a host come from github.com unless DEFAULT_ACTIONS_URL is set to self. The labs use plain run: steps and a git clone instead."
  - text: "Gitea doesn't support uses: steps"
    why: "It does; it just has to fetch the action's code from somewhere first."
  - text: "The checkout needs a token the job doesn't have"
    why: "Each job gets a job token, gitea.token; the failure comes before any login, at the fetch."
```

<details class="deeper"><summary>Going deeper: if a workflow ever does need an action</summary>

The labs use no actions, but most real workflows do. If you write one that does, the tj-actions story
gives three questions to ask of every `uses:` line.

**Where does the code come from?** An action without a host is fetched from github.com by default.
Gitea's comparison page gives the alternative: fetch it from your own instance, by setting
`[actions].DEFAULT_ACTIONS_URL` to `self`. It also has a prefix for a single step: "Use `self:`
for actions and workflows on your instance", as in `uses: self:owner/repo@v1`.

With a copy of the
action in a repository on your own Gitea, the runner needs no internet, and the code it runs is code
your own instance holds. Someone still has to bring that copy in, read it, and update it on purpose.

**Which commit, exactly?** A tag like `@v1` is a label on a commit, and labels move. GitHub's guide says
to pin each action to a full-length commit SHA (Secure Hash Algorithm), the commit's own hash. A hash
names one commit and can't be moved to another. The price is that updates no longer arrive by
themselves. That is the point: each update becomes a change to the workflow that someone reviews.

**What else does it need?** Many actions are JavaScript programs that run on Node.js. A runner that
can't get Node.js can't run them. The labs' runner is set up with `node_download: false`, with the
comment "never download Node.js (it is what JavaScript actions run on)". Gitea's comparison page also
lists Go actions as supported.

Whatever the language, the action runs inside the job, on the same runner as the job's
`run:` steps and next to the credentials the job was given. The tj-actions code read its secrets from the
runner's memory. So an action is code you have handed your credentials to, and it deserves the same
review as a script in your own repository.

</details>

## Summary

- The workflow file lists the events that start it. A pull request run checks a change before the merge; the merge is
  a push, so it starts a run of its own on main.
- Jobs run in parallel unless one needs another. A job whose needed job failed or was skipped is skipped too, and a
  condition on the branch decides which deploy job runs.
- Each run step is a new shell, so a change of directory ends with the step, while files stay for the next one. The
  shell stops at the first failing command, and the step and the job fail with it.
- Gitea fills in an expression before the step runs. A value someone else wrote, such as a pull request's title, must
  go in through an environment variable, or it becomes part of the script.
- Each job gets its own token. By default it reaches the job's own repository and public repositories read-only, which
  is enough for a checkout with git clone.
- Each job reports a status check named after the workflow, the job and the event. A protected branch requires checks by
  patterns on those names, so list only jobs that run on every pull request.
- An action often comes from another repository, and a tag that names it can be moved. The labs have no internet and
  use none, so every command a job runs is written in the workflow.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Event | something in the repository that can start a workflow, such as a push or a pull request | Concepts for this lesson |
| Expression | text that Gitea fills in before the step runs, such as the commit the run is for | Concepts for this lesson |
| Context | a named group of values an expression can read | Concepts for this lesson |
| Job token | a token Gitea makes for each job, so the job can clone and call the API without anyone's password | The job token, and a checkout with git clone |
| Action | a packaged, reusable step, from the workflow's own repository, a public one or a Docker image | Concepts for this lesson |
| Status check | the result a job reports on the commit, named workflow, job and event | The status check, and the rule that requires it |
| Head | a pull request's newest commit | Where it lives, and what starts it: on: |
| Semantic conflict | two changes that merge cleanly as text but are wrong together | Where it lives, and what starts it: on: |
| Pipefail | a shell option that makes a pipeline fail when any command in it fails, not only the last | Steps and run:: each one a shell script |
| Poisoned pipeline execution | someone who can write to the repository gets the pipeline to run their commands | Expressions and contexts: ${{ … }} |
| Pinning | naming an action by its full commit hash, which nobody can move | Why there are no uses: steps |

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

- GitHub Advisory Database, ["tj-actions/changed-files: CVE-2025-30066" (GHSA-mrrh-fwg8-r2c3)](https://github.com/advisories/GHSA-mrrh-fwg8-r2c3), published 15 March 2025: version tags retroactively modified to reference a malicious commit, 14–15 March 2025; secrets extracted from the Runner Worker's memory and printed in logs; over 23,000 repositories; rotate secrets (why there are no `uses:` steps).
- GitHub Docs, ["Secure use reference"](https://docs.github.com/en/actions/reference/security/secure-use): pin actions to a full-length commit SHA; a tag can be moved or deleted if a bad actor gains access to the action's repository (why there are no `uses:` steps).
- GitHub blog, ["GitHub Actions now supports CI/CD, free for public repositories"](https://github.blog/news-insights/product-news/github-actions-now-supports-ci-cd/), 8 August 2019: the YAML-based syntax, workflows as code in a repository (Introduction).
- Gitea blog, ["Gitea 1.19.0 is released"](https://blog.gitea.com/release-of-1.19.0/): Gitea Actions as a preview, reusing workflows from GitHub (Introduction).
- Martin Fowler, ["Continuous Integration"](https://martinfowler.com/articles/continuousIntegration.html), martinfowler.com: textual and semantic conflicts (going deeper: which commit a pull request run tests).
- [GitHub Docs: Managing a merge queue](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/configuring-pull-request-merges/managing-a-merge-queue): temporary branches that combine the target branch and the queued pull requests (going deeper: which commit a pull request run tests).
- OWASP, ["CICD-SEC-4: Poisoned Pipeline Execution (PPE)"](https://owasp.github.io/www-project-top-10-ci-cd-security-risks/CICD-SEC-04-Poisoned-Pipeline-Execution), Top 10 CI/CD Security Risks: direct and indirect forms, isolated nodes for unreviewed code (going deeper: secrets).
- [Gitea documentation: Gitea Actions overview](https://docs.gitea.com/usage/actions/overview): most GitHub Actions workflows and actions can be reused (the big picture).
- [Gitea documentation: Quick Start](https://docs.gitea.com/usage/actions/quickstart): `.yaml` files in `.gitea/workflows/`, Actions enabled per repository, `on: [push]`, the link to GitHub's workflow syntax (where it lives).
- [GitHub Docs: Workflow syntax for GitHub Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax): `on` and its `push` branch and `pull_request` filters; jobs "run in parallel by default"; `runs-on`; `needs` and "If a job fails or is skipped, all jobs that need it are skipped"; `jobs.<job_id>.if`; `steps`, "Each step runs in its own process"; `run` and "Each `run` keyword represents a new process and shell"; the default shell `bash -e {0}` on non-Windows; `uses` "Selects an action to run", from the same repository, a public repository or a Docker image (on, jobs, steps, uses).
- [GitHub: actions/checkout](https://github.com/actions/checkout): checks out the repository under `$GITHUB_WORKSPACE` so the workflow can access it; `v4` is one of its version tags, and newer major versions exist (why there are no `uses:` steps).
- [GNU Bash manual: The Set Builtin](https://www.gnu.org/software/bash/manual/html_node/The-Set-Builtin.html): `-e`, "Exit immediately if a pipeline … returns a non-zero status", and its exceptions (`if`, `while`, `until`, `&&` and `||` lists, pipelines, `!`); `pipefail`, off by default (steps; going deeper: where bash -e does not stop).
- [GitHub Docs: Secure use reference](https://docs.github.com/en/actions/reference/security/secure-use): untrusted input in inline scripts set "to an intermediate environment variable" (expressions).
- [Gitea documentation: Actions job token permissions](https://docs.gitea.com/usage/actions/token-permissions/): `GITEA_TOKEN` for Git over HTTP(S) and the API; own repository and public repositories only by default; Permissive and Restricted modes; `permissions:` limited by the configured maximum; supported and unsupported scopes, `read`/`write`/`none`, job level over workflow level; fork pull requests at most read; Cross-Repository Access and collaborative owners (the job token; going deeper: permissions, forks).
- [Gitea documentation: Secrets](https://docs.gitea.com/usage/actions/secrets/): `${{ secrets.SECRET_NAME }}`; name rules; user, organization and repository levels, repository overriding; fork pull requests get only the job token unless the event is `pull_request_target` (expressions; going deeper: secrets, forks).
- [Gitea Runner: Jobs](https://docs.gitea.com/runner/jobs/): secrets and `::add-mask::` values masked in logs, summaries and container names; outputs containing secrets come back empty.
- [Gitea documentation: Protected branches](https://docs.gitea.com/usage/access-control/protected-branches): Enable status check, Status check patterns as globs, each pattern must match at least one context, `*`, the table of recent check names (the status check).
- [Gitea documentation: Compared to GitHub Actions](https://docs.gitea.com/usage/actions/comparison/): actions fetched from github.com by default or from the instance with `DEFAULT_ACTIONS_URL = self`; `builtin:` actions in Gitea Runner; the `self:` prefix; Go actions; `jobs.<job_id>.environment` ignored; branch or path filters that skip a required check count as successful; filtered fork `pull_request` workflows stay pending (uses; going deeper folds).
- [GitHub Docs: Events that trigger workflows](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows): for `pull_request`, `GITHUB_REF` is `refs/pull/PULL_REQUEST_NUMBER/merge` and `GITHUB_SHA` the last merge commit; default activity types `opened`, `synchronize`, `reopened`; no run on a merge conflict; the `pull_request_target` warning (going deeper: which commit a pull request run tests; forks).
- [GitHub Docs: Workflow syntax, filter pattern cheat sheet](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax): glob characters in `branches`; `*` doesn't match `/`, `**` does; no `branches` with `branches-ignore`; `branches` and `paths` must both match; `shell: bash` runs `bash --noprofile --norc -eo pipefail {0}`; `sh`-like shells exit with the last command's code; `needs` with `always()`; `${{ }}` optional in `if` except before `!`; `continue-on-error` (going deeper folds).
- [GitHub Docs: Expressions](https://docs.github.com/en/actions/reference/workflows-and-actions/expressions): the default `success()` status check; `success()`, `failure()`, `cancelled()`, `always()`; avoid `always` for critical tasks, use `!cancelled()` (going deeper: running a job after a failure).
- [GitHub Docs: Using conditions to control job execution](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-jobs-with-conditions): a skipped job reports "Success" and doesn't block a required check (going deeper: a skipped check).
- [GitHub Docs: Troubleshooting required status checks](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/collaborating-on-repositories-with-code-quality-features/troubleshooting-required-status-checks): workflows skipped by path or branch filters stay Pending and block merging; avoid requiring workflows that can be skipped (going deeper: a skipped check).
- [GitHub Docs: Secure use reference](https://docs.github.com/en/actions/reference/security/secure-use): automatic redaction not guaranteed for transformed secrets; no JSON, XML or YAML blobs as secrets; `::add-mask::`; write access means read access to secrets; minimum `GITHUB_TOKEN` permissions, raised per job (going deeper: secrets; permissions).
- [Gitea Runner: Labels](https://docs.gitea.com/runner/labels/): `docker://`, `kubernetes://` and `host` labels; a bare name runs on the host; `runs-on` uses the name only; all labels must match; first match selects the environment; `runner.labels`, and `daemon --labels` taking priority (going deeper: labels).
- [Gitea Runner: Configuration](https://docs.gitea.com/runner/configuration/): `runner.capacity`, default `1`; `runner.timeout`, default `3h`, and Gitea's own job timeout (going deeper: labels).
- [curl manual](https://curl.se/docs/manpage.html): HTTP response codes aren't failures by default; `--fail` exits 22 for codes of 400 or more (going deeper: where bash -e does not stop).
- The labs' own files, `labs/auto-cicd/pipe/configs/runner.sh` (`capacity: 1`, `fetch_interval: 2s`, `node_download: false`, `pyite:host`) and the `cicd-pipe-deploy` workflow (`permissions: contents: read`); `cicd-troubleshooting`, "Which workflow file a run uses" (going deeper folds).
- Measured for this lesson with Gitea 28.5.0 and gitea-runner 6.2.1 in `pyite/auto`, offline, a runner registered with `--labels lab:host`: `gitea.ref` `refs/pull/1/head` and `refs/heads/main`; no run for a push to an unlisted branch; the status checks `ci / lint (pull_request)` and `ci / lint (push)`; a step's log with `shell: bash -e {0}` and `Process completed with exit code 3`; the job token answered 200 for its own private repository and 404 for another; the `GITEA_` environment variables; `uses: actions/checkout@v4` failing on `Could not resolve host: github.com`; the runner's failed Node.js download at start. The labs print their own.
