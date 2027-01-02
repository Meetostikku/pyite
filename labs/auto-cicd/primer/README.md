# Pipelines for network changes: CI, CD and the runner

## Introduction

**What a pipeline is, and the problem it solves.** In `auto-gitops` a change to a router became a diff that a colleague read before it was merged. Two jobs
were still done by hand: checking that the change is well formed, and putting the merged change on the
routers. A **pipeline** does both, the same way every time, started by the Git server itself when someone
pushes. Checking every change as it is pushed is called **continuous integration (CI)**; putting each change
that passes on its way to production is **continuous deployment (CD)**, and the letters CD also stand for
**continuous delivery**. The section "CI and CD" below defines each, and the difference between the two.

**Where it came from: the project that never finished integrating.** Martin Fowler remembers a summer internship in the 1980s at a
large English electronics company. Its programmers had spent years writing their separate parts of the
software. They had finished coding, and the parts were now being integrated, put together for the first time.
That had already taken several months, and nobody knew how much longer it would take. Continuous integration,
Fowler writes, was developed as a practice by Kent Beck as part of Extreme Programming in the 1990s. Fowler's
article was first published on 10 September 2000
([Fowler](https://martinfowler.com/articles/continuousIntegration.html)). The card in "CI and CD" walks through
the same story, step by step.

**The first CI server.** Fowler credits his colleagues at Thoughtworks with Cruise Control, which he calls "the
first CI Service" ([Fowler](https://martinfowler.com/articles/continuousIntegration.html)). Its first release is
dated 30 March 2001. Its build loop ran as a daemon that periodically checked version control for changes, built
them if necessary and published the result ([Wikipedia](https://en.wikipedia.org/wiki/CruiseControl)). Gitea
Actions keeps the idea and moves the trigger to the push itself.

**Gitea's runner.** Gitea 1.19.0 brought Actions in as a new feature, and the project's developers explained its
design on their blog soon after, on 31 March 2023. The runner grew from act, an open-source tool by the nektos
project that runs GitHub Actions workflows on your own machine. Gitea forked it and changed what a server needs, for example starting "a new container for every job instead of reusing to ensure isolation"
([Gitea blog, 2023](https://blog.gitea.com/hacking-on-gitea-actions/)). The runner's default work folder still
carries act's name, as the section "Host mode" shows.

**Where it's used today.** Pipelines are built into today's code hosts. GitHub Actions runs CI workflows on
GitHub's own virtual machines or on machines you host, and shows each test's result in the pull request
([GitHub Docs](https://docs.github.com/en/actions/get-started/continuous-integration)). In GitLab a pipeline is a
`.gitlab-ci.yml` file in the project, made of stages such as build, test and deploy, and runners execute its
jobs ([GitLab Docs](https://docs.gitlab.com/ci/)). Gitea, the Git server in these labs, has Gitea Actions. Network
teams use the same idea for configurations: the Batfish project, a configuration analysis tool, calls checking a
change before deployment "a critical gap in existing network automation workflows"
([Batfish README](https://github.com/batfish/batfish)).

**Where this lesson fits.** This is the first lesson of the module on pipelines for network changes
(`auto-cicd`), which builds on `auto-gitops`. It explains the ideas and has nothing to run.
`cicd-reading-workflows` then reads a workflow file line by line, and the labs build one pipeline stage by
stage: `cicd-pipe-runner`, `cicd-pipe-validate`, `cicd-pipe-deploy`, `cicd-pipe-rollback` and
`cicd-pipe-policy`. `cicd-troubleshooting` ends the module with three tickets.

## Before you start

- `gitops-primer`: pull requests, reviews, protected branches and status checks, and why a revert is how a
  shared branch is undone. This module builds on them and doesn't teach them again.
- `gitops-repo-review`: a reviewed router repository on the lab's Gitea. The pipeline labs start from one
  like it.
- `auto-iac-pipeline` (`auto-iac-intro`, optional): a validate, apply and verify pipeline run by a script
  on the controller. This module moves that idea onto a Git server, where nobody has to remember to run it.

You also need to know that a router's configuration can be rendered from a template and a data file, here in
YAML Ain't Markup Language (YAML), and that a router's neighbors are the routers it exchanges routes with. The
labs' routers run FRRouting (FRR).

## The big picture

The labs build a pipeline with Gitea Actions, the pipeline system built into Gitea, and a program called a
**runner** that does the work. Everything runs inside the lab, offline. This reading lesson has nothing to
run; it explains the ideas the labs use. `cicd-reading-workflows` then reads the pipeline file itself,
line by line.

```show
title: "Two jobs a person did by hand"
text: "After auto-gitops, a change was reviewed in Git, but checking it and putting it on the routers were still someone's evening."
simplifies: "Two of the pipeline's jobs; the labs add validation, staging, approval and rollback stage by stage."
scene:
  type: lanes
  lanes: [{hand: by hand}, {pipe: pipeline}]
  slots: [{check: "is it well formed?"}, {deploy: put it on routers}, {who: who starts it}]
simulate:
  - caption: "By hand, checking the change depends on someone remembering to run yamllint, and a pre-commit hook can be skipped."
    pins: {now: check}
    mark: {hand.check: {text: if someone runs it, tone: warn}, pipe.check: {text: every push, tone: ok}}
  - caption: "Putting the merged change on the routers was a person logging in. In the pipeline a job sends each router its file, the same way every time."
    pins: {now: deploy}
    mark: {hand.deploy: {text: a person at night, tone: warn}, pipe.deploy: {text: "a job, the same way", tone: ok}}
  - caption: "Gitea itself starts the pipeline on a push, and a runner does the work. Its result is a status check a protected branch can require."
    pins: {now: who}
    mark: {hand.who: {text: whoever remembers, tone: warn}, pipe.who: {text: "Gitea, on every push", tone: ok}}
```

```mermaid
flowchart TD
  P["cicd-primer<br/>(this lesson)"] --> W["cicd-reading-workflows<br/>a workflow file, line by line"]
  W --> R["cicd-pipe-runner<br/>a runner in host mode, a lint and render workflow"]
  R --> V["cicd-pipe-validate<br/>FRR's own parser on a candidate, a saved plan"]
  V --> D["cicd-pipe-deploy<br/>staging, post-checks, approval, prod"]
  D --> B["cicd-pipe-rollback<br/>a bad change undone by revert"]
  B --> C["cicd-pipe-policy<br/>a policy stage that fails a pull request, waivers"]
  C --> T["cicd-troubleshooting<br/>three tickets"]
```

## Concepts for this lesson

- **Pipeline.** A fixed sequence of automatic checks and actions that every change goes through, from the
  push to the network.
- **Workflow.** Gitea's word for one pipeline written as a file in the repository, in
  `.gitea/workflows/`.
- **Job.** One part of a workflow that runs on one runner, such as "lint" or "deploy to staging". Jobs
  run in parallel unless one is told to wait for another.
- **Step.** One command, or a short script, inside a job. The steps of a job run in order.
- **Runner.** The program that asks Gitea for jobs, runs them, and sends the log and the result back.
- **Label.** A name a runner carries. A job names the label it needs, and only a runner with that label
  takes it.
- **Gate.** A point the change can't pass until something is true: a check is green, a person has
  approved.
- **Secret.** A value such as a password or token, stored on the Git server and handed to a job when it
  runs, never written in the repository.
- **Staging.** A copy of the network, as close to production as you can afford, where a change goes
  first.

## CI and CD: the check nobody skips, the deploy nobody types

GitHub's documentation for GitHub Actions, whose workflows and actions Gitea Actions can mostly reuse (Gitea documentation, Actions overview), defines **continuous integration (CI)** as "a
software practice that requires frequently committing code to a shared repository", with the change
built and tested every time. Its point: "Committing code more often detects errors sooner and reduces the
amount of code a developer needs to debug." For a router repository, "built and tested" means: the YAML
parses, the templates render, and the router's own parser accepts the result.

The practice was a reaction to the opposite habit: developers write their parts separately, and
the parts are put together for the first time at the end. Martin Fowler, who wrote the best-known
description of continuous integration, drew his lesson from one such project (the Introduction tells the story):
integrating the work of many developers, left to the end, is long and unpredictable.

His article turns the lesson into a rule:
**every member of the team merges their changes with everyone else's at least daily, and an automated
build with tests checks each merge**. Integration stops being a phase and becomes something that happens
every day, a few lines at a time, so a broken join is found the day it is made. That is the check this
module runs on every push.

```show
title: Integration as a phase, then every day
text: "Fowler's account of where continuous integration came from (Martin Fowler, Continuous Integration, 2000, rewritten 2006 and 2024)."
simplifies: "Four points from Fowler's article; its history of daily builds and of who coined the term is left out. Three developers stand for a whole team."
stage:
  nodes:
    dev1: {at: [40, 30], kind: host, label: developer}
    dev2: {at: [40, 130], kind: host, label: developer}
    dev3: {at: [40, 230], kind: host, label: developer}
    code: {at: [260, 130], kind: server, label: shared code}
    build: {at: [470, 130], kind: server, label: automated build}
  links:
    - dev1-code
    - dev2-code
    - dev3-code
    - {code-build: build + test}
start:
  links: {code:build: none}
tables:
  "integration":
    columns: [when, how it went]
    rows: []
simulate:
  - caption: "1980s, a large English electronics company: the parts were written separately over years, then integrated. That has taken several months, and nobody knows when it will end (Fowler)."
    send:
      - {from: dev1, to: code, label: years of work}
      - {from: dev2, to: code, label: years of work}
      - {from: dev3, to: code, label: years of work}
    ports: {code:dev2: {text: "months, no end", tone: bad}}
    tables: {"integration": {set: [[1980s, "months, end unknown"]]}}
  - caption: "1990s: Kent Beck develops continuous integration as a practice within Extreme Programming (Fowler)."
    ports: {code:dev2: null}
    tables: {"integration": {set: [[1990s, Extreme Programming]]}}
  - caption: "10 September 2000: Fowler publishes the rule. Everyone merges at least daily, and an automated build with tests checks every merge."
    links: {code:build: up}
    send:
      - {from: dev1, to: code, label: daily merge}
      - {from: dev2, to: code, label: daily merge}
      - {from: dev3, to: code, label: daily merge}
      - {from: code, to: build, label: build + tests, at: 0.8}
    ports: {build:code: {text: every merge, tone: ok}}
    tables: {"integration": {set: [[September 2000, "daily, built and tested"]]}}
  - caption: "Today a pipeline does the build and test on every push, so a broken join is found the day it is made, not months later."
    send:
      - {from: dev2, to: code, label: push}
      - {from: code, to: build, label: build + tests, at: 0.6}
      - {path: [build, code, dev2], label: result, at: 1.4}
    ports: {build:code: {text: every push, tone: ok}}
    tables: {"integration": {set: [[every push, a pipeline checks it]]}}
```

A server is not part of the definition. Fowler says a team can integrate by hand, building each merge on
one agreed machine, but sees "little point in a manual process when automation is so freely available"
([Fowler](https://martinfowler.com/articles/continuousIntegration.html)). With Gitea Actions the trigger is
the push: Gitea receives it, so it knows at once that there is a commit to check. The runner's part is to ask
Gitea for work, which "Runners and labels" below explains.

**Continuous deployment (CD)**, in the same documentation, is "the practice of using automation to
publish and deploy software updates". For a network, deploying means putting the merged configuration on
the routers: the step a person did by hand at night in `gitops-primer`'s story.

The letters CD also stand for **continuous delivery**, and the difference is who takes the last step.
With continuous deployment, "every change goes through the pipeline and automatically gets put into
production". With continuous delivery, "you are able to do frequent deployments but may choose not to do
it" ([Fowler, 2013](https://martinfowler.com/bliki/ContinuousDelivery.html)).

The labs do both, one per network. A merge to the main branch reaches staging
with nobody's help. Production is always ready to receive the same commit, and waits for a person to say
so. What that buys is a human decision before the change touches the network customers use. What it costs is that prod can lag behind
staging for as long as nobody decides.

Why have a server do it? `gitops-primer` showed that a pre-commit hook helps but enforces nothing: a clone
has no hooks, and `--no-verify` skips them. A pipeline runs on the server's side for every push, whoever
pushed and however their machine is set up. Its result is a **status check** on the commit, and a
protected branch can refuse the merge until that check is green. That is what makes it binding.

```show
title: "One push, one check, one merge"
text: "sam's pull request #2 in cicd-pipe-runner: a YAML file indented wrongly, a red check, a fix, a green check, alex's approval and the merge."
simplifies: "One job per run, and the runner's polling is one message per job; the run and commit ids are from a Dec 21 run."
scene:
  type: ladder
  parties: [{sam: sam}, {git: Gitea}, {runner: runner}, {alex: alex}]
  from: "cicd-pipe-runner, pr runs and pr checks 2 before and after the fix (Dec 21 run)"
simulate:
  - caption: "sam pushes the branch r2-tidy and opens pull request #2. Gitea finds the workflow in the commit and queues a lint job for 203a33fd68."
    send: [{from: sam, to: git, label: "push r2-tidy, open #2"}]
  - caption: "The runner, which keeps asking for work, takes the job. yamllint exits 1 on the bad indent, and the runner reports the failure."
    send: [{from: runner, to: git, label: "any job? → run 3, lint"}, {from: runner, to: git, label: "run 3: failure", at: 0.5}]
    mark: {git: {text: "#2: check red", tone: bad}}
  - caption: "main's rule requires pipeline / lint (pull_request): with it red, the merge is refused whoever approves. alex waits."
    send: [{from: sam, to: git, label: "pr merge 2"}, {from: git, to: sam, label: "refused: the required check is red", at: 0.5}]
  - caption: "sam fixes the indent and pushes 8e7f8f31db to the same branch. The pull request moved, so run 4 lints the new commit, and passes."
    send: [{from: sam, to: git, label: "push the fix"}, {from: runner, to: git, label: "run 4: success", at: 0.5}]
    mark: {git: {text: "#2: check green", tone: ok}}
  - caption: "alex reviews a change a machine already checked, and approves 8e7f8f31db."
    send: [{from: alex, to: git, label: "APPROVED on 8e7f8f31db"}]
  - caption: "Green check and an approval: pr merge 2 merges. The merge commit, 2ed408f001, is a push to main, and run 5 lints it too."
    send: [{from: sam, to: git, label: "pr merge 2 → merged"}, {from: runner, to: git, label: "run 5 (push main): success", at: 0.5}]
```

```quiz
question: "The team has a pre-commit yamllint hook and now adds the same check as a pipeline job that main's protection requires. What does the pipeline add?"
choices:
  - text: "It runs for every push on the server's side, so a clone without hooks or a commit made with --no-verify still can't merge broken YAML"
    correct: true
    why: "The hook runs only where it is installed and can be skipped; the status check is computed by the server and the protected branch requires it."
  - text: "Nothing; the two do exactly the same"
    why: "They run the same linter, but only one of them can be skipped by the author."
  - text: "It makes the hook unnecessary, so it should be removed"
    why: "The hook still catches the mistake earlier and cheaper, on the author's own machine; the pipeline is the part that enforces."
```

## A pipeline as code: workflow, jobs, steps and gates

A pipeline is written down, in the repository, as a **workflow** file. Gitea's quick start: put a file
"with the extension `.yaml` in the directory `.gitea/workflows/`", and once Actions is enabled for the
repository, a push starts it. Because the workflow is a file in the repository, a change to the pipeline
is itself a diff that someone reviews. Nobody changes the gates quietly on a server's settings page.

A workflow has **jobs**, and a job has **steps**. GitHub's workflow syntax, which Gitea follows: "A
workflow run is made up of one or more `jobs`, which run in parallel by default", and "A job contains a
sequence of tasks called `steps`." To make one job wait for another you write `needs:`, and "If a job
fails or is skipped, all jobs that need it are skipped".

That last rule is what turns jobs into **stages** and **gates**. A typical network pipeline:

| Stage | Job | What it proves before the next stage starts |
|---|---|---|
| 1 | lint | every YAML file parses; style rules hold |
| 2 | render and validate | every template renders, and FRR's parser accepts the result (`vtysh -C`, a dry run) |
| 3 | deploy to staging | the change applies to the staging routers |
| 4 | post-checks on staging | the routers still do what they should: neighbors up, routes present, pings answered |
| 5 | deploy to prod | after a person's approval (below) |

Measured for this lesson on Gitea 28.5 with gitea-runner 6.2.1: a workflow named `ci` with three jobs,
`lint`, `deploy` (needs `lint`) and `after` (needs `deploy`), where `deploy` exits 3. Gitea recorded one
status check per job:

```text
ci / lint (push)     success   Successful in 0s
ci / deploy (push)   failure   Failing after 0s
ci / after (push)    skipped   Skipped
```

The check's name is the workflow's name, a slash, the job's name, and the event in brackets.
`cicd-reading-workflows` uses those names to write the protected-branch rule that requires them.

```show
title: "Five stages, one gate at a time"
text: "A five-stage workflow on cicd-pipe's repository, linked by needs: only, run on a pull request that announces the bad prefix 10.1.1.0/33."
simplifies: "The three deploy stages of this throwaway workflow only echo; the lab's own pipeline ran beside it with the same result. One throwaway run."
scene:
  type: lanes
  lanes: [{run: "run 28: PR #15"}]
  slots: [lint, validate, {stg: "deploy-staging"}, {post: "post-checks"}, {prod: "deploy-prod"}]
  from: "cicd-pipe series throwaway: pr runs and pr checks 15 (Dec 21)"
simulate:
  - caption: "lint needs nothing, so it starts first: yamllint and the render pass. The prefix is a well-formed string."
    pins: {now: lint}
    mark: {run.lint: {text: "job 92: success", tone: ok}}
  - caption: "validate needs lint. It dry-runs each candidate on staging's FRR, and FRR refuses the /33: the job fails."
    pins: {now: validate}
    mark: {run.validate: {text: "job 93: failure", tone: bad}}
  - caption: "deploy-staging needs validate, which failed, so it is skipped. A skipped job counts as not passed for the jobs that need it."
    pins: {now: stg}
    mark: {run.stg: {text: skipped, tone: muted}}
  - caption: "post-checks and deploy-prod are skipped in turn, down the chain. Nothing reached a router."
    pins: {now: prod}
    mark: {run.post: {text: skipped, tone: muted}, run.prod: {text: skipped, tone: muted}}
```

```quiz
question: "A workflow has lint and validate with no needs: between them, and deploy with needs: [lint, validate]. lint fails. What happens to validate and deploy?"
choices:
  - text: "validate still runs, because it doesn't need lint; deploy is skipped, because one of the jobs it needs failed"
    correct: true
    why: "Jobs run in parallel unless needs: links them, and a job is skipped if any job it needs fails or is skipped."
  - text: "Both are skipped, because the run has failed"
    why: "A failure only skips the jobs that need the failed one; validate doesn't."
  - text: "deploy runs once validate passes"
    why: "deploy needs both; a failed lint is enough to skip it."
```

## Runners and labels: who does the work

Gitea itself doesn't run jobs. A **runner** does: it fetches jobs from Gitea, runs them and reports the results back over Gitea's HTTP port (Gitea documentation, Design of Gitea Actions). The runner opens the connection;
the same page says it "needs no inbound internet access", so nothing needs to reach the runner from outside.

Why is the runner a separate program, and why does it do the calling? Gitea's developers explained both
on the project's blog. They made
the runner "an external part of Gitea", meant for a different server, and advised keeping the two apart
so that jobs don't eat the resources Gitea needs. For the conversation between them they "did not think it was a good idea to have
Gitea listen on a new port", so the runner speaks gRPC, a remote procedure call protocol, over the Hypertext Transfer Protocol (HTTP)
port Gitea already has ([Gitea blog, 2023](https://blog.gitea.com/hacking-on-gitea-actions/)).

For a network team that is convenient: a runner
can sit deep in a management network, and the firewall in front of it only has to let one connection out.



A runner joins in two steps:

1. **Registration token.** An administrator makes one, on the web page or with
   `gitea actions generate-runner-token`, for the whole instance, or limited with `-s` to one owner or
   one repository. A token isn't used up by one runner: it "can register any number of runners until it is
   reset" ([Gitea docs, Registration](https://docs.gitea.com/runner/registration/)).
2. **Register, then run.** `gitea-runner register --no-interactive --instance <url> --token <token>
   --name <name> --labels <labels>` exchanges the token for the runner's own credentials, written to a
   file named `.runner`. The documentation says to "Treat it as a secret". `gitea-runner daemon` then
   starts asking for jobs. The `--instance` value is Gitea's Uniform Resource Locator (URL), its `ROOT_URL`; Gitea's quick start warns that a
   loopback address such as `127.0.0.1` is a bad idea, since jobs must reach Gitea by the same address.

**Labels** decide which runner takes which job and where it runs: a runner needs all the labels a job asks for,
and the first matching label selects the environment (Gitea Runner documentation, Labels). A
label is a name and, optionally, how to run the job: `name:docker://<image>` runs it in a container from
that image, `name:host` (or just the name) runs it on the runner's own machine. A job's `runs-on`
names labels, and a runner takes the job only if it has all of them (Gitea documentation, Frequently Asked Questions).

Measured for this lesson: a runner registered with `--labels lab:host`, and a workflow with three jobs.
`runs-on: lab` ran at once; `runs-on: ubuntu-latest` and `runs-on: [lab, staging]` stayed "Waiting to
run", because no runner had all their labels. A job with no runner doesn't fail: it waits, with nothing in
the log to say why.

```show
title: "Two runners, three jobs, one that never starts"
text: "Two more runners on cicd-pipe-runner's runner node: A with the label lab, B with lab and staging. A workflow asks for three label sets."
simplifies: "The lab's own runner (label pyite) is left out: no job asked for pyite. Values from one throwaway run."
scene: {type: table, from: "cicd-pipe-runner throwaway: runners API and the run's jobs API (Dec 21)"}
tables:
  "runners (online)":
    columns: [runner, labels]
    rows:
      - [runner-a, lab]
      - [runner-b, "lab, staging"]
  "the run's jobs":
    columns: [job, runs-on, taken by]
    rows:
      - [lint, lab, "?"]
      - [deploy-staging, "[lab, staging]", "?"]
      - [deploy-prod, "[lab, prod]", "?"]
simulate:
  - caption: "Both runners are online and ask Gitea for work. A push to labels-demo queues the three jobs, each with the labels its runs-on names."
  - caption: "lint needs only lab, which both runners have. Whichever asks first gets it: here runner-b."
    tables: {"the run's jobs": {set: [[lint, lab, "runner-b: success"]]}}
    mark: {"the run's jobs": {lint: ok}}
  - caption: "deploy-staging needs lab and staging. Only runner-b has both, so only runner-b is offered it."
    tables: {"the run's jobs": {set: [[deploy-staging, "[lab, staging]", "runner-b: success"]]}}
    mark: {"the run's jobs": {deploy-staging: ok}, "runners (online)": {runner-b: ok}}
  - caption: "deploy-prod needs lab and prod. No runner has prod, so it stays queued, with no runner and no error, and the run with it."
    tables: {"the run's jobs": {set: [[deploy-prod, "[lab, prod]", "nobody: queued"]]}}
    mark: {"the run's jobs": {deploy-prod: warn}}
```

```quiz
question: "A deploy job has sat at \"Waiting to run\" for ten minutes and its log is empty. What do you check first?"
choices:
  - text: "Whether any online runner has every label in the job's runs-on"
    correct: true
    why: "A job is offered only to a runner with all its labels; without one it waits, and nothing has run that could write a log."
  - text: "The deploy script, since it must be stuck"
    why: "The script hasn't started: an empty log means no runner has taken the job."
  - text: "The routers' passwords"
    why: "Nothing has tried to log in yet; the job hasn't left the queue."
```

## Host mode: what "no isolation" means

A runner can run a job two ways. In a **container**, each job gets a fresh one from an image, and it is
thrown away afterwards. On the **host**, the job's commands run directly on the runner's machine. Gitea's
documentation is blunt about the second: "Host jobs run as the runner user without isolation. Allow them
only for trusted repositories."

What that means in practice, measured for this lesson on a host-mode runner whose user is `runner`:

- Each job got its own working folder under `~/.cache/act/` (the default parent, `$HOME/.cache/act/`, set
  by `host.workdir_parent` in the runner's configuration), which the runner cleaned up afterwards.
- Anything outside that folder stayed. One job wrote `/tmp/left-by-c`; the next job, from the same run,
  found it there.
- A job could read every file the `runner` user can read, and run every program installed on the machine.

So a job in host mode can see what earlier jobs left behind, and anything the runner's user can reach. A
workflow is code the runner executes: whoever can push a workflow file can run commands as that user. The
labels documentation also advises distinct host label names, so that jobs written for GitHub's
`ubuntu-latest` stay off the host.

The project follows its own advice. On gitea.com, its public service, "Our runners always run jobs with
isolated containers. While it is possible to do this directly on the host, we choose not to for more
security" ([Gitea blog, 2023](https://blog.gitea.com/hacking-on-gitea-actions/)). The difference is who can start a job. A public server runs work for
people its operators have never met. A company's own server runs work for colleagues, who can be asked what
they did.

Why do the labs use host mode at all? Container mode needs Docker or Podman beside the runner, which a lab
node doesn't have, and an image for every job to start from. So the labs give the runner a
container of its own: a lab node with nothing on it but the runner, the tools the jobs use, and access to
the lab's routers.

In the labs the runner runs in its own container, as an unprivileged account (`ci`,
started by systemd), so a job can reach what that account can in that container, and nothing outside it
but what the lab's network allows. The isolation is around the
runner, not between its jobs.

| | Container mode | Host mode |
|---|---|---|
| Where a job runs | a fresh container from the label's image | on the runner's machine, as the runner's user |
| What one job leaves for the next | nothing outside the workspace the runner manages | anything written outside the job's folder |
| What a job can reach | what the container is given | every file and program the runner's user can reach |
| Needs | Docker or Podman, the job images | only the runner and the tools the jobs call |
| In these labs | not used | the runner, alone in its own lab container |

```show
title: "Two jobs on one host-mode runner"
text: "A throwaway on cicd-pipe's runner: job c, then job d (needs: c), both on the host-mode runner, as the account ci."
simplifies: "The lab's runner sets host.workdir_parent to /var/lib/gitea-runner/work; the default is ~/.cache/act. One throwaway run."
scene:
  - {type: terminal, host: "the two jobs' logs", prompt: "Run", from: "cicd-pipe series throwaway: the host-demo job logs, gitea-runner 6.2.1 (Dec 21)"}
  - type: tree
    from: "cicd-pipe series throwaway: ls in each job (Dec 21)"
    nodes:
      - {id: disk, label: "the runner's disk"}
      - {id: work, parent: disk, label: "gitea-runner/work/"}
      - {id: jc, parent: work, label: "4934b8c3a551a231/ (c)", hidden: true}
      - {id: jd, parent: work, label: "d065a510e6c77bb6/ (d)", hidden: true}
      - {id: tmp, parent: disk, label: "/tmp/"}
      - {id: left, parent: tmp, label: left-by-c, hidden: true}
simulate:
  - caption: "Job c runs as ci, in a folder of its own that the runner made for it."
    add: [jc]
    run:
      cmd: echo "job c as $(id -un) in $(pwd)"
      out: job c as ci in /var/lib/gitea-runner/work/4934b8c3a551a231/hostexecutor
  - caption: "Job c writes a file in /tmp, outside its folder. Nothing stops it: it runs as the runner's user, on the runner's machine."
    add: [left]
    run:
      cmd: touch /tmp/left-by-c && ls -l /tmp/left-by-c
      out: -rw-r--r-- 1 ci ci 0 Dec 22 06:55 /tmp/left-by-c
    mark: {left: {text: "written by c", tone: warn}}
  - caption: "Job c ends, and the runner removes c's folder, and only that. Job d gets a new folder: it is the only one left under work/."
    del: [jc]
    add: [jd]
    run:
      cmd: echo "job d as $(id -un) in $(pwd)"; ls /var/lib/gitea-runner/work/
      out: |
        job d as ci in /var/lib/gitea-runner/work/d065a510e6c77bb6/hostexecutor
        d065a510e6c77bb6
  - caption: "Job d finds /tmp/left-by-c where c left it. Had c written a token there, d could read it."
    run:
      cmd: ls -l /tmp/left-by-c
      out: -rw-r--r-- 1 ci ci 0 Dec 22 06:55 /tmp/left-by-c
      hl: {"/tmp/left-by-c": bad}
    mark: {left: {text: "still there for d", tone: bad}}
```

```quiz
question: "A colleague wants to let pull requests from anyone in the company run on the lab's host-mode runner. What is the risk?"
choices:
  - text: "A workflow is code the runner executes as its own user, with no isolation, so anyone who can push one can read what that user can read and leave files for the next job"
    correct: true
    why: "Gitea's documentation says host jobs run without isolation and should be used only for trusted repositories."
  - text: "None, because each job gets its own working folder"
    why: "The folder is only where the job starts; nothing keeps the job inside it."
  - text: "Only that the jobs will be slower than in containers"
    why: "Speed isn't the issue; what a job can reach and leave behind is."
```

## Secrets: why the repository never holds the prod password

The deploy job has to log in to the routers, so it needs a password, a key or a token. In the labs each
router has a small HTTP deploy interface, netapply on port 8080, and each network has its own Bearer
token: `STAGING_DEPLOY_TOKEN` for `s1` and `s2`, `PROD_DEPLOY_TOKEN` for `p1` and `p2`.

The obvious place, a file
in the repository next to the workflow, is the one place it must never be: `gitops-primer` showed that
every clone holds every commit, and deleting the file later doesn't take it out of the history.

Gitea keeps such values as **secrets**, which you manage in user, organization or repository settings (Gitea documentation, Secrets). A workflow refers to one by name, `${{ secrets.PROD_DEPLOY_TOKEN }}`, and the
runner gets the value only when it runs the job. The value is not in the repository, so no clone, fork or
review ever shows it. Names may hold letters, digits and underscores, must not start with a digit,
`GITEA_` or `GITHUB_`, and are not case-sensitive. If the same name exists at several levels, the repository's wins: "Repository secrets override matching user or organization secrets."

The runner also **masks** secrets: it "masks secrets and `::add-mask::` values in logs, summaries and container names". Measured for
this lesson, a step that ran `echo "secret: ${{ secrets.ROUTER_PW }}"` printed `secret: ***`. Masking
protects the log, and only the log. The job itself has the real value, and in host mode a job can write it
anywhere the runner's user can. So secrets are only as safe as the workflows allowed to use them, which is
one more reason a workflow change is reviewed like any other.

Pull requests from forks get less: their job token can only read the repository's contents, and Gitea's
list of frequently asked questions says "To run actions for fork pull requests, approval is required."

```show
title: "The prod token: in the repository, or in Gitea"
text: "Two ways to give the prod deploy job the token for p1 and p2."
simplifies: "One secret and one clone; the runner's connection to Gitea is one arrow."
stage:
  nodes:
    repo: {at: [60, 50], icon: "📚", label: router-config repo}
    clone: {at: [60, 250], icon: "📁", label: "anyone's clone"}
    git: {at: [320, 150], kind: server, label: "Gitea (Actions secrets)"}
    runner: {at: [560, 150], icon: "⚙️", label: runner}
  links: [repo-clone, repo-git, git-runner]
tables:
  "who can see the password":
    columns: [where, in the repo, as a secret]
    rows: []
simulate:
  - caption: "In the repository: the password is in vars.yml. Every clone, every fork, every reviewer gets it, along with the history that keeps it after it is deleted."
    send: [{from: repo, to: clone, label: "clone: vars.yml included", color: "#c92a2a"}]
    tables: {"who can see the password": {set: [[a clone, "yes", ""], [the job log, "if printed", ""]]}}
  - caption: "As a secret: an owner stores PROD_DEPLOY_TOKEN in the repository's Actions settings. The repository holds only its name."
    ports: {git:runner: {text: "secret: PROD_DEPLOY_TOKEN", tone: ok}}
    tables: {"who can see the password": {set: [[a clone, "yes", "no, only the name"]]}}
  - caption: "The deploy job runs. Gitea hands the value to the runner for this job only."
    send: [{from: git, to: runner, label: "job + secrets", color: "#2b8a3e"}]
  - caption: "If a step prints it, the log shows ***: the runner masks secrets in job logs. The job itself still has the real value, which is why who may change the workflow matters."
    send: [{from: runner, to: git, label: "log: secret: ***", color: "#2b8a3e"}]
    tables: {"who can see the password": {set: [[the job log, "if printed", "masked as ***"], [the job itself, "yes", "yes"]]}}
```

```quiz
question: "PROD_DEPLOY_TOKEN is set as an organization secret and, with a different value, as a secret of the repository netops/routers. Which value does a job in netops/routers get?"
choices:
  - text: "The repository's, because repository secrets override matching organization secrets"
    correct: true
    why: "A repository secret overrides a matching user or organization secret, so the job gets the repository's value."
  - text: "The organization's, because it is set by an owner"
    why: "Who set it doesn't matter; the level does, and the repository's secret wins."
  - text: "Neither: Gitea refuses a duplicate name"
    why: "Names must be unique at one level only; the same name at two levels is allowed and the repository's wins."
```

## Staging, then a person, then prod

A change that is well formed can still be wrong: a route-map that sends traffic the long way, a filter
that drops one customer's prefix. No parser catches those, because the configuration is valid. Running the
change somewhere that looks like production first does: a **staging** copy of the network. In the labs it
is a second small pair of routers in the same lab, `s1` and `s2`, built like the production pair, `p1`
and `p2`.

How close is close enough? Fowler's rule is that the test environment should be "as exact a mimic of our
production environment as possible", because "If we test in a different environment, every difference
results in a risk that what happens under test won't happen in production" ([Fowler](https://martinfowler.com/articles/continuousIntegration.html)). Read that as
a way to judge a staging network.

The labs' pairs run the same FRR and the same template, so those can't
surprise anyone. They differ in addresses, and a mistake in prod's own data file is one that staging can't
show. A real network adds bigger differences: scale, live traffic, and neighbors that belong to someone else.

The order, as gates:

1. The pull request is merged into `main` after a green check and a review.
2. The pipeline deploys `main` to staging and runs **post-checks**: are the neighbors up, are the routes
   there, do the pings answer?
3. Only then does a person decide that production may change.
4. The pipeline deploys to production and runs the same post-checks there.

On GitHub, step 3 is often an **environment** with required reviewers: the deploy job names
`environment: prod` and waits for an approval. Gitea Actions doesn't have this. Its comparison page says
`jobs.<job_id>.environment` is ignored, and measured for this lesson, a job with `environment: prod` ran at
once without waiting for anybody.

So the labs use what Gitea does have: a protected branch. Production is deployed from a branch named
`prod`, and the workflow's production job runs only on a push to it. `prod` is protected: direct
pushes disabled, a merge needs one approval (Gitea can count only the approvals of an allowlist of
reviewers), and the required status check `pipeline / staging (push)`, the staging deploy and its
post-checks, must be green.

The merge is fast-forward only, so `prod` moves to the very commit that
staging checked, with no new merge commit that staging never saw. The approval is a review of the pull
request from `main` into `prod`. The record of who said go, and when, is that pull request.

```show
title: "From merge to prod, with a person in the middle"
text: "The customer prefix from cicd-pipe-deploy: merged into main, deployed to staging, approved by alex, then deployed to prod."
simplifies: "Two runs of one change from a Dec 21 run of the series; the promotion pull request's own run (lint and validate only) is left out."
scene:
  type: lanes
  lanes: [{main: "run 13: main"}, {prod: "run 15: prod"}]
  slots: [lint, validate, staging, {gate: "approval"}, prod]
  from: "cicd-pipe-deploy, pr runs and pr checks after Task 3 (Dec 21 series run)"
simulate:
  - caption: "Pull request #7 is merged into main. The push starts run 13: lint, validate on staging's FRR, then the staging job deploys s1 and s2 and runs its post-checks."
    pins: {now: staging}
    mark: {main.lint: {text: success, tone: ok}, main.validate: {text: success, tone: ok}, main.staging: {text: "job 34: success", tone: ok}, main.prod: {text: skipped, tone: muted}}
  - caption: "prod is a protected branch: nobody may push to it. The promotion is pull request #8, main into prod. It may merge only with pipeline / staging (push) green on its commit and one approval: alex's."
    pins: {now: gate}
    mark: {main.gate: {text: "alex: approved", tone: info}}
  - caption: "The fast-forward merge moves prod to the very commit staging tested. Run 15: the staging job is skipped by its if:, and the prod job deploys p1 and p2, with the same post-checks."
    pins: {now: prod}
    mark: {prod.lint: {text: success, tone: ok}, prod.validate: {text: success, tone: ok}, prod.staging: {text: "job 42: skipped", tone: muted}, prod.prod: {text: "job 43: success", tone: ok}}
```

```quiz
question: "A workflow copied from GitHub has environment: prod on its deploy job, and the team expects it to wait for approval. On Gitea, what happens?"
choices:
  - text: "The job runs at once: Gitea Actions ignores environment, so the approval has to come from somewhere else, such as a protected branch"
    correct: true
    why: "Gitea's comparison with GitHub Actions lists jobs.<job_id>.environment as ignored."
  - text: "The job waits until someone approves it on the Actions page"
    why: "That is GitHub's environments feature; Gitea doesn't have it."
  - text: "Gitea refuses to run the workflow"
    why: "It runs it; the key is ignored, not rejected, which is why it is easy to miss."
```

## Rollback: revert the commit, let the pipeline apply it

Sometimes a change passes every check and still breaks something nobody tested: the post-checks pinged
the loopbacks, but a customer's prefix is gone. The fastest fix is often to put the network back as it
was.

There are two ways. One is to log in to the routers and type the old lines back. That is a change made
outside the pipeline: nothing checks it, and now `main` says one thing and the routers another, which is
drift. The next run of the pipeline applies `main` again and puts the broken change back.

The other is the one `gitops-primer` taught for a shared branch: `git revert`, which "records some new
commits" that reverse earlier ones. The revert is a commit like any other, so it goes through the same
pipeline: lint, validate, staging, approval, prod. The network goes back to the old state, `main` agrees
with the routers, and the history shows the change, its undoing and who approved both. The pipeline that
deploys is the pipeline that undoes.

Software teams arrived at the same habit. When a merged change breaks the build, Fowler's usual advice is
to revert it, "taking the system back to the last-known good build", so that a few people can study the
problem elsewhere while everyone else keeps working ([Fowler](https://martinfowler.com/articles/continuousIntegration.html)).

The order matters: restore first,
understand second. On a network the pressure is higher, because the people waiting are the ones whose
traffic is gone. The cost is that a revert takes out the whole change, including the parts that were right.

```show
title: "A change that broke traffic, undone through the pipeline"
text: "The rollback from cicd-pipe-rollback: alex's change passed every check, but p2 lost the route to p1's loopback. The fix is a revert, not hand edits."
simplifies: "The ids are from a Dec 21 run of the series, whose solution gives the revert its own message; with --no-edit, Git's message starts Revert \"Merge pull request …\" instead."
scene:
  type: tree
  layout: graph
  rows: [main, alex/r1-export, revert-export]
  pins: {main: info, prod: warn}
  from: "cicd-pipe-rollback, git log --graph --oneline main prod (Dec 21 series run)"
  nodes:
    - {id: c6ce572, row: main, label: "Merge #7: customer"}
    - {id: 11115f2, row: alex/r1-export, parents: [c6ce572], label: "alex: export filter"}
    - {id: 676747d, row: main, parents: [c6ce572, 11115f2], label: "Merge #9"}
    - {id: 97d9dae, row: revert-export, parents: [676747d], label: "Revert the filter", hidden: true}
    - {id: 65e59fe, row: main, parents: [676747d, 97d9dae], label: "Merge #11", hidden: true}
start: {pins: {main: 676747d, prod: 676747d}}
simulate:
  - caption: "After Task 1, main and prod both point at alex's merge, #9. p2 has lost the route to p1's loopback."
    mark: {676747d: {text: "p2: no route to p1", tone: bad}}
  - caption: "git revert -m 1 makes one new commit on a branch: the exact opposite of what #9 brought in, measured against its first parent, c6ce572. 676747d itself stays in the history."
    add: [97d9dae]
  - caption: "The revert goes through a pull request like any change. Merging it moves main forward to 65e59fe, and the staging job deploys it."
    add: [65e59fe]
    pins: {main: 65e59fe}
    mark: {65e59fe: {text: "staging: success", tone: ok}}
  - caption: "The promotion is a fast-forward: prod moves to 65e59fe too. Its files equal those of c6ce572, and the history shows the change, the revert and who approved both."
    pins: {prod: 65e59fe}
    mark: {676747d: {text: "undone, still recorded", tone: muted}, 65e59fe: {text: "p1, p2: route back", tone: ok}}
```

```quiz
question: "A bad change reached prod. An engineer fixes it by typing on the router, and the outage ends. Why is that not finished?"
choices:
  - text: "main still holds the bad change, so the next pipeline run puts it back; the fix must be a revert that goes through the pipeline"
    correct: true
    why: "The pipeline applies main; a fix that isn't in main is drift and is undone at the next deploy."
  - text: "Because typed commands are slower than the pipeline"
    why: "Speed isn't the problem; the next run overwriting the fix is."
  - text: "It is finished; the pipeline only runs on new pull requests"
    why: "It runs on every push to main and prod, including the next unrelated change."
```

## Summary

- A pipeline runs the same checks and actions on every change, on the server's side, so it can't be skipped the way
  a pre-commit hook can. A protected branch that requires its status check makes the result binding.
- Continuous integration checks each change as it is pushed. Continuous deployment puts every change that passes
  into production; continuous delivery keeps it ready and leaves the last step to a person.
- A workflow is a file in the repository, made of jobs, which run in parallel by default, and steps, which run in
  order. A job that needs another job is skipped when that job fails, and that turns jobs into gates.
- A runner asks Gitea for jobs: it opens the connection, so nothing needs to reach it from outside. It takes only a job whose labels it has all of; a job
  that no runner matches waits, without an error or a log.
- A host-mode job runs as the runner's user without isolation. It can read what that user can read and leave files for
  the next job, so the labs give the runner a container of its own.
- The production token lives in Gitea as a secret, never in the repository. Masking hides it in the job log only; the
  job itself has the real value.
- A change goes to staging first, then post-checks, then a person's approval, then production. Gitea ignores a job's
  environment, so the labs use a protected branch as the approval.
- The way back is a revert that goes through the same pipeline. A fix typed on the router is drift, and the next run
  puts the broken change back.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Continuous integration (CI) | every member of the team merges at least daily, and an automated build with tests checks each merge | CI and CD: the check nobody skips, the deploy nobody types |
| Continuous deployment | every change that passes the pipeline is put into production automatically | CI and CD: the check nobody skips, the deploy nobody types |
| Continuous delivery | every change is ready for production, and a person decides when it goes | CI and CD: the check nobody skips, the deploy nobody types |
| Status check | a pipeline's result on a commit, which a protected branch can require before a merge | CI and CD: the check nobody skips, the deploy nobody types |
| Workflow | one pipeline, written as a file in the repository | A pipeline as code: workflow, jobs, steps and gates |
| Job | one part of a workflow, which runs on one runner | A pipeline as code: workflow, jobs, steps and gates |
| Gate | a point the change can't pass until something is true, such as a green check or an approval | Concepts for this lesson |
| Runner | the program that asks Gitea for jobs, runs them, and sends the log and the result back | Runners and labels: who does the work |
| Label | a name a runner carries; a job names the labels it needs | Runners and labels: who does the work |
| Host mode | jobs run directly on the runner's machine, as the runner's user, without isolation | Host mode: what "no isolation" means |
| Secret | a password or token stored on the Git server and handed to a job when it runs | Secrets: why the repository never holds the prod password |
| Staging | a copy of the network, as close to production as you can afford, where a change goes first | Staging, then a person, then prod |

## Check your understanding

1. A protected `main` requires the check `ci / lint (pull_request)`. Someone commits with `--no-verify`.
   What stops the broken file?

   <details class="deeper"><summary>Answer</summary>

   The pipeline runs on the server's side for the pushed commit and reports `ci / lint` as failed; the
   protected branch refuses the merge until it is green. `--no-verify` only skips hooks on the author's
   machine.

   </details>

2. A job asks for `runs-on: [lab, prod]`, and the only runner has the labels `lab` and `staging`. What
   does the job do?

   <details class="deeper"><summary>Answer</summary>

   It waits, "Waiting to run", until a runner with both `lab` and `prod` is online. It doesn't fail and
   writes no log.

   </details>

3. Why do the labs give the host-mode runner a lab container of its own?

   <details class="deeper"><summary>Answer</summary>

   Host jobs run as the runner's user without isolation: they can reach everything that user can and see
   what earlier jobs left. A container holding only the runner and its tools limits what a job can touch
   to that container and the lab.

   </details>

4. Where does the prod password live, and what does masking protect?

   <details class="deeper"><summary>Answer</summary>

   In Gitea, as an Actions secret, never in the repository. Masking replaces it with `***` in the job
   log; the job itself still has the value, so the workflows that may use it are reviewed.

   </details>

5. Gitea ignores `environment:`. How do the labs make production wait for a person?

   <details class="deeper"><summary>Answer</summary>

   Production deploys only on a push to the protected `prod` branch, which takes no direct pushes and
   needs one approval and a green `pipeline / staging (push)` to merge, fast-forward only. The approval of the pull request from
   `main` into `prod` is the go.

   </details>

## Where you'll see this

- `cicd-reading-workflows`: the workflow file read line by line, the job token, and why there are no
  `uses:` steps offline.
- `cicd-pipe-runner`: register a runner in host mode and run a workflow that lints and renders on every
  push.
- `cicd-pipe-validate`: add a validate stage with FRR's own parser on a candidate configuration.
- `cicd-pipe-deploy`: deploy to staging, run post-checks, then to prod after an approval.
- `cicd-pipe-rollback`: a change that passes the checks and breaks traffic, undone by a revert through
  the pipeline.
- `cicd-pipe-policy`: the security team's rules as a policy stage that fails a pull request, and a waiver with
  an owner, a reason and an expiry for a temporary exception.
- `cicd-troubleshooting`: three tickets with hidden faults.
- `gitops-primer`: protected branches, status checks and `git revert`, which this module builds on.
- `auto-iac-pipeline`: the same stages as a script on the controller, in `auto-iac-intro`.

## Reference

- Martin Fowler, ["Continuous Integration"](https://martinfowler.com/articles/continuousIntegration.html), martinfowler.com, first published 10 September 2000 (rewritten 2006 and 2024): the 1980s internship at a large English electronics company whose project had been integrating for several months; the definition, merging at least daily with an automated build and tests; developed by Kent Beck as part of Extreme Programming in the 1990s; Cruise Control as "the first CI Service"; testing in a clone of production; reverting a faulty commit (CI and CD; staging; rollback; Introduction).
- Martin Fowler, ["Continuous Delivery"](https://martinfowler.com/bliki/ContinuousDelivery.html), martinfowler.com, 30 May 2013: continuous deployment and continuous delivery compared (CI and CD).
- Wikipedia, ["CruiseControl"](https://en.wikipedia.org/wiki/CruiseControl): first release 30 March 2001 (citing the project's SourceForge page); the build loop as a daemon that checks version control periodically (Introduction).
- wolfogre, ["Hacking on Gitea Actions"](https://blog.gitea.com/hacking-on-gitea-actions/), Gitea blog, 31 March 2023: the runner as an external part of Gitea, gRPC over the existing HTTP port, the fork of nektos/act and its changes, isolated containers on gitea.com (runners; host mode; Introduction).
- [GitHub Docs: Continuous integration](https://docs.github.com/en/actions/get-started/continuous-integration): "a software practice that requires frequently committing code to a shared repository"; errors detected sooner (CI and CD); workflows on GitHub-hosted or self-hosted machines, results shown in the pull request (Introduction).
- [GitLab Docs: Get started with GitLab CI/CD](https://docs.gitlab.com/ci/): a pipeline defined in `.gitlab-ci.yml`, made of stages such as build, test and deploy, whose jobs runners execute (Introduction).
- [Batfish on GitHub, README](https://github.com/batfish/batfish): pre-deployment validation as "a critical gap in existing network automation workflows" (Introduction).
- [GitHub Docs: Continuous deployment](https://docs.github.com/en/actions/get-started/continuous-deployment): "the practice of using automation to publish and deploy software updates"; environments that require approval (CI and CD; staging).
- [Gitea documentation: Gitea Actions overview](https://docs.gitea.com/usage/actions/overview): Gitea Actions can reuse most GitHub Actions workflows and actions; Gitea Runner (the big picture).
- [Gitea documentation: Quick Start](https://docs.gitea.com/usage/actions/quickstart): Actions enabled for the instance and per repository; registration tokens; `register --no-interactive --instance --token`; no loopback address; the `.runner` file; `daemon`; workflows as `.yaml` files in `.gitea/workflows/` (a pipeline as code; runners).
- [Gitea documentation: Gitea Runner (registration tokens)](https://docs.gitea.com/usage/actions/runner/): instance, organization and repository runners; `gitea actions generate-runner-token` (runners).
- [Gitea documentation: Command line, actions generate-runner-token](https://docs.gitea.com/administration/command-line/): `--scope`/`-s` to limit a token to an owner or repository (runners).
- [Gitea Runner: What is the Gitea Runner?](https://docs.gitea.com/runner/): requirements; where jobs run (container or host); "Host jobs run as the runner user without isolation. Allow them only for trusted repositories."; Docker or Podman for container jobs (runners; host mode).
- [Gitea Runner: Registration](https://docs.gitea.com/runner/registration/): a token registers any number of runners until it is reset; `--instance` is `ROOT_URL`, `--token-file`, `--name`, the `.runner` file to "Treat it as a secret", ephemeral runners (runners).
- [Gitea Runner: Labels](https://docs.gitea.com/runner/labels/): `docker://`, `kubernetes://` and `host` labels; distinct host label names to keep `ubuntu-latest` jobs off the host (runners; host mode).
- [Gitea Runner: Configuration](https://docs.gitea.com/runner/configuration/) and [Example configuration](https://docs.gitea.com/runner/reference/config-example/): `runner.capacity` default 1, `runner.timeout` 3h, `host.workdir_parent` default `$HOME/.cache/act/` (runners; host mode).
- [Gitea Runner: Jobs](https://docs.gitea.com/runner/jobs/): secrets and `::add-mask::` values masked in logs, summaries and container names (secrets).
- [Gitea documentation: Design of Gitea Actions](https://docs.gitea.com/usage/actions/design/): the runner "needs no inbound internet access" and fetches jobs and reports results over Gitea's HTTP port; the label format `label[:schema[:args]]` (runners).
- [Gitea documentation: Frequently Asked Questions](https://docs.gitea.com/usage/actions/faq/): a runner needs all of a job's labels; approval required for fork pull requests (runners; secrets).
- [Gitea documentation: Secrets](https://docs.gitea.com/usage/actions/secrets/): user, organization and repository secrets; naming rules; `${{ secrets.SECRET_NAME }}`; repository secrets override matching user or organization secrets (secrets).
- [Gitea documentation: Actions job token permissions](https://docs.gitea.com/usage/actions/token-permissions/): fork pull requests restricted to read-only contents (secrets).
- [Gitea documentation: Compared to GitHub Actions](https://docs.gitea.com/usage/actions/comparison/): `jobs.<job_id>.environment` ignored (staging, then a person).
- [Gitea documentation: Protected branches](https://docs.gitea.com/usage/access-control/protected-branches): status check patterns, push and merge allowlists, disable push (CI and CD; staging, then a person).
- [GitHub Docs: Workflow syntax for GitHub Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax), which Gitea's quick start points to: jobs "run in parallel by default", "A job contains a sequence of tasks called `steps`", `needs:` and "If a job fails or is skipped, all jobs that need it are skipped" (a pipeline as code).
- [git-revert](https://git-scm.com/docs/git-revert): "records some new commits" that reverse earlier ones (rollback).
- FRR `vtysh --help` in `pyite/frr`: `-C, --dryrun  Check configuration for validity and exit` (a pipeline as code).
- Measured for this lesson with Gitea 28.5.0 and gitea-runner 6.2.1 in `pyite/auto`, offline, a runner registered with `--labels lab:host`: the status checks `ci / lint (push)`, `ci / deploy (push)` and `ci / after (push)` with success, failure and skipped; jobs for `ubuntu-latest` and `[lab, staging]` left "Waiting to run"; the per-job folder under `~/.cache/act/` and a file in `/tmp` seen by the next job; a secret printed as `***`; a job with `environment: prod` run at once. The labs print their own.
