# Pipelines for network changes: CI, CD and the runner

## Before you start

- `gitops-primer`: pull requests, reviews, protected branches and status checks, and why a revert is how a
  shared branch is undone. This module builds on them and doesn't teach them again.
- `gitops-repo-review`: a reviewed router repository on the lab's Gitea. The pipeline labs start from one
  like it.
- `auto-iac-pipeline` (Networking course, optional): a validate, apply and verify pipeline run by a script
  on the controller. This module moves that idea onto a Git server, where nobody has to remember to run it.

## The big picture

In `auto-gitops` a change to a router became a diff that a colleague read before it was merged. Two jobs
were still done by hand: checking that the change is well formed, and putting the merged change on the
routers. A **pipeline** does both, the same way every time, started by the Git server itself when someone
pushes.

The labs build one with Gitea Actions, the pipeline system built into Gitea, and a program called a
**runner** that does the work. Everything runs inside the lab, offline. This reading lesson has nothing to
run; it explains the ideas the labs use. `cicd-reading-workflows` then reads the pipeline file itself,
line by line.

```mermaid
flowchart TD
  P["cicd-primer<br/>(this lesson)"] --> W["cicd-reading-workflows<br/>a workflow file, line by line"]
  W --> R["cicd-pipe-runner<br/>a runner in host mode, a lint and render workflow"]
  R --> V["cicd-pipe-validate<br/>FRR's own parser on a candidate, a saved plan"]
  V --> D["cicd-pipe-deploy<br/>staging, post-checks, approval, prod"]
  D --> B["cicd-pipe-rollback<br/>a bad change undone by revert"]
  B --> T["cicd-troubleshooting<br/>three tickets"]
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

GitHub's documentation for GitHub Actions, which Gitea Actions is "similar and mostly compatible to", defines **continuous integration (CI)** as "a
software practice that requires frequently committing code to a shared repository", with the change
built and tested every time. Its point: "Committing code more often detects errors sooner and reduces the
amount of code a developer needs to debug." For a router repository, "built and tested" means: the YAML
parses, the templates render, and the router's own parser accepts the result.

**Continuous deployment (CD)**, in the same documentation, is "the practice of using automation to
publish and deploy software updates". For a network, deploying means putting the merged configuration on
the routers: the step a person did by hand at night in `gitops-primer`'s story.

Why have a server do it? `gitops-primer` showed that a pre-commit hook helps but enforces nothing: a clone
has no hooks, and `--no-verify` skips them. A pipeline runs on the server's side for every push, whoever
pushed and however their machine is set up. Its result is a **status check** on the commit, and a
protected branch can refuse the merge until that check is green. That is what makes it binding.

```show
title: "One push, one check, one merge"
text: "Ben pushes a branch with a YAML file indented wrongly. main requires the pipeline's check."
simplifies: "One job and one reviewer; the pull request's web pages are one node."
stage:
  nodes:
    ben: {at: [60, 140], icon: "👤", label: Ben}
    git: {at: [320, 140], kind: server, label: "Gitea (main protected)"}
    runner: {at: [580, 40], icon: "⚙️", label: runner}
    ana: {at: [580, 240], icon: "👤", label: Ana (reviewer)}
  links: [ben-git, git-runner, git-ana]
tables:
  "pull request #3":
    columns: [field, value]
    rows:
      - [check, "none yet"]
      - [mergeable, "no"]
simulate:
  - caption: "Ben pushes his branch and opens pull request #3. Gitea sees a workflow in the repository and queues its job for this commit."
    send: [{from: ben, to: git, label: "push + open #3", color: "#1c7ed6"}]
    tables: {"pull request #3": {set: [[check, "waiting to run"]]}}
  - caption: "The runner, which keeps asking Gitea for work, takes the job, clones the commit and runs yamllint. It exits 1 on the bad indent."
    send: [{from: runner, to: git, label: "fetch job", color: "#1c7ed6"}, {from: git, to: runner, label: "lint, commit 9c1e…", color: "#1c7ed6", at: 0.6}]
    ports: {runner:git: {text: yamllint exit 1, tone: bad}}
  - caption: "The runner sends back the log and the result. The check on Ben's commit is red, so main's protection keeps the merge button locked, whoever approves."
    send: [{from: runner, to: git, label: "log + failure", color: "#c92a2a"}]
    tables: {"pull request #3": {set: [[check, "failure"], [mergeable, "no"]]}}
  - caption: "Ben fixes the indent and pushes again. The pull request updates, a new run starts on the new commit, and this time the check is green."
    send: [{from: ben, to: git, label: "push the fix", color: "#1c7ed6"}, {from: runner, to: git, label: "log + success", color: "#2b8a3e", at: 0.7}]
    ports: {runner:git: {text: green, tone: ok}}
    tables: {"pull request #3": {set: [[check, "success"]]}}
  - caption: "Ana reviews a change a machine has already checked, and approves. Green check plus an approval: #3 can be merged."
    send: [{from: ana, to: git, label: approve, color: "#2b8a3e"}]
    tables: {"pull request #3": {set: [[mergeable, "yes"]]}}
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
| 4 | post-checks on staging | the routers still do what they should: neighbours up, routes present, pings answered |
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
text: "Ana's change renders fine but has an unknown FRR command in it. Watch which jobs run."
simplifies: "One runner, so the jobs run one after another; with more runners, jobs without needs: between them could run at once."
stage:
  nodes:
    git: {at: [60, 140], kind: server, label: Gitea}
    runner: {at: [300, 140], icon: "⚙️", label: runner}
    stg: {at: [560, 40], kind: router, label: "staging s1, s2"}
    prod: {at: [560, 240], kind: router, label: "prod p1, p2"}
  links: [git-runner, runner-stg, runner-prod]
tables:
  "run #12":
    columns: [job, needs, result]
    rows:
      - [lint, "", "waiting"]
      - [validate, lint, "waiting"]
      - [deploy-staging, validate, "waiting"]
      - [post-checks, deploy-staging, "waiting"]
      - [deploy-prod, post-checks, "waiting"]
simulate:
  - caption: "lint needs nothing, so it starts first. Every YAML file parses."
    send: [{from: git, to: runner, label: "job: lint", color: "#1c7ed6"}]
    tables: {"run #12": {set: [[lint, "", "success"]]}}
  - caption: "validate needed lint, which passed. It renders each router's file and asks FRR's parser to check it without applying it. One line is not an FRR command: exit 2."
    send: [{from: git, to: runner, label: "job: validate", color: "#1c7ed6"}]
    ports: {runner:git: {text: vtysh -C exit 2, tone: bad}}
    tables: {"run #12": {set: [[validate, lint, "failure"]]}}
  - caption: "deploy-staging needs validate, which failed, so it is skipped. So is everything that needs it, all the way to prod."
    tables: {"run #12": {set: [[deploy-staging, validate, "skipped"], [post-checks, deploy-staging, "skipped"], [deploy-prod, post-checks, "skipped"]]}}
  - caption: "No router was touched. The run's red check sits on Ana's commit with the parser's message in the validate job's log, and the merge stays blocked."
    ports: {stg:runner: {text: untouched, tone: ok}, prod:runner: {text: untouched, tone: ok}}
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

Gitea itself doesn't run jobs. A **runner** does: in its documentation's words, Gitea Runner "asks a Gitea
instance for jobs, runs them, and sends their logs and results back". The runner opens the connection;
"Runners only connect to your Gitea instance", so nothing needs to reach the runner from outside.

A runner joins in two steps:

1. **Registration token.** An administrator makes one, on the web page or with
   `gitea actions generate-runner-token`, for the whole instance, or limited with `-s` to one owner or
   one repository. "Each token can be used to create multiple runners, until it is replaced with a new
   token."
2. **Register, then run.** `gitea-runner register --no-interactive --instance <url> --token <token>
   --name <name> --labels <labels>` exchanges the token for the runner's own credentials, written to a
   file named `.runner`. The documentation says to "Treat it as a secret". `gitea-runner daemon` then
   starts asking for jobs. The `--instance` URL is Gitea's `ROOT_URL`; Gitea's quick start warns that a
   loopback address such as `127.0.0.1` is a bad idea, since jobs must reach Gitea by the same address.

**Labels** decide which runner takes which job. "The runner's labels determine where each job runs." A
label is a name and, optionally, how to run the job: `name:docker://<image>` runs it in a container from
that image, `name:host` (or just the name) runs it "directly on the runner's machine". A job's `runs-on`
names labels, and Gitea's frequently asked questions: "The job runs on a runner that has all of the labels".

Measured for this lesson: a runner registered with `--labels lab:host`, and a workflow with three jobs.
`runs-on: lab` ran at once; `runs-on: ubuntu-latest` and `runs-on: [lab, staging]` stayed "Waiting to
run", because no runner had all their labels. A job with no runner doesn't fail: it waits, with nothing in
the log to say why.

```show
title: "Two runners, three jobs, one that never starts"
text: "Runner A has the label lab. Runner B has lab and staging. Each job asks for labels in runs-on."
simplifies: "Each runner takes one job at a time (the default capacity is 1); the polling is one arrow."
stage:
  nodes:
    git: {at: [320, 140], kind: server, label: Gitea}
    ra: {at: [60, 40], icon: "⚙️", label: "runner A: lab"}
    rb: {at: [60, 240], icon: "⚙️", label: "runner B: lab, staging"}
  links: [ra-git, rb-git]
tables:
  "the queue":
    columns: [job, runs-on, taken by]
    rows:
      - [lint, lab, ""]
      - [deploy-staging, "[lab, staging]", ""]
      - [deploy-prod, "[lab, prod]", ""]
simulate:
  - caption: "Both runners ask Gitea for work. lint needs only lab, which both have: runner A gets it."
    send: [{from: ra, to: git, label: "any job for [lab]?", color: "#1c7ed6"}, {from: git, to: ra, label: lint, color: "#2b8a3e", at: 0.6}]
    tables: {"the queue": {set: [[lint, lab, "runner A"]]}}
  - caption: "deploy-staging needs lab and staging. Only runner B has both, so only B is offered it."
    send: [{from: rb, to: git, label: "any job for [lab, staging]?", color: "#1c7ed6"}, {from: git, to: rb, label: deploy-staging, color: "#2b8a3e", at: 0.6}]
    tables: {"the queue": {set: [[deploy-staging, "[lab, staging]", "runner B"]]}}
  - caption: "deploy-prod needs lab and prod. Neither runner has prod. The job waits, with no error, until a runner with both labels registers."
    ports: {git:ra: {text: "deploy-prod: waiting", tone: warn}}
    tables: {"the queue": {set: [[deploy-prod, "[lab, prod]", "nobody: waiting to run"]]}}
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
documentation is blunt about the second: "Host jobs run as the runner's user without isolation. Use them
only for trusted repositories."

What that means in practice, measured for this lesson on a host-mode runner whose user is `runner`:

- Each job got its own working folder under `~/.cache/act/` (the default parent, `$HOME/.cache/act/`, set
  by `host.workdir_parent` in the runner's configuration), which the runner cleaned up afterwards.
- Anything outside that folder stayed. One job wrote `/tmp/left-by-c`; the next job, from the same run,
  found it there.
- A job could read every file the `runner` user can read, and run every program installed on the machine.

So a job in host mode can see what earlier jobs left behind, and anything the runner's user can reach. A
workflow is code the runner executes: whoever can push a workflow file can run commands as that user. The
labels documentation also advises distinct host label names, so that workflows written for GitHub's
`ubuntu-latest` don't run "directly on your machine without a sandbox".

Why do the labs use host mode at all? Container mode needs Docker or Podman beside the runner, which a lab
node doesn't have, and an image for every job to start from. So the labs give the runner a
container of its own: a lab node with nothing on it but the runner, the tools the jobs use, and access to
the lab's routers. In the labs the runner runs in its own container, as an unprivileged account (`ci`,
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
text: "Job c and then job d run on the same runner, as the user runner."
simplifies: "The runner's machine is one node; the working folder's name is shortened."
stage:
  nodes:
    git: {at: [60, 140], kind: server, label: Gitea}
    runner: {at: [320, 140], icon: "⚙️", label: "runner (host mode)"}
    disk: {at: [580, 140], icon: "💾", label: "the runner's disk"}
  links: [git-runner, runner-disk]
tables:
  "on the runner's disk":
    columns: [path, after c, after d]
    rows:
      - ["~/.cache/act/<job>/", "", ""]
      - ["/tmp/left-by-c", "", ""]
simulate:
  - caption: "Job c starts. The runner makes it a working folder of its own under ~/.cache/act/."
    send: [{from: git, to: runner, label: "job c", color: "#1c7ed6"}]
    tables: {"on the runner's disk": {set: [["~/.cache/act/<job>/", "c's folder", ""]]}}
  - caption: "Job c writes a file in /tmp, outside its folder. Nothing stops it: it runs as the runner's user, on the runner's machine."
    send: [{from: runner, to: disk, label: "touch /tmp/left-by-c", color: "#e8590c"}]
    tables: {"on the runner's disk": {set: [["/tmp/left-by-c", "written", ""]]}}
  - caption: "Job c ends. The runner removes c's working folder, and only that."
    tables: {"on the runner's disk": {set: [["~/.cache/act/<job>/", "removed", ""]]}}
  - caption: "Job d starts in a new folder, and finds /tmp/left-by-c where c left it. Had c written a token or a password there, d could read it."
    send: [{from: git, to: runner, label: "job d", color: "#1c7ed6"}, {from: runner, to: disk, label: "ls /tmp/left-by-c", color: "#c92a2a", at: 0.7}]
    tables: {"on the runner's disk": {set: [["~/.cache/act/<job>/", "removed", "d's folder"], ["/tmp/left-by-c", "written", "still there"]]}}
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
token: `STAGING_DEPLOY_TOKEN` for `s1` and `s2`, `PROD_DEPLOY_TOKEN` for `p1` and `p2`. The obvious place, a file
in the repository next to the workflow, is the one place it must never be: `gitops-primer` showed that
every clone holds every commit, and deleting the file later doesn't take it out of the history.

Gitea keeps such values as **secrets**. "Secrets allow you to store sensitive information in your user,
organization or repository." A workflow refers to one by name, `${{ secrets.PROD_DEPLOY_TOKEN }}`, and the
runner gets the value only when it runs the job. The value is not in the repository, so no clone, fork or
review ever shows it. Names may hold letters, digits and underscores, must not start with a digit,
`GITEA_` or `GITHUB_`, and are not case-sensitive. If the same name exists at several levels, "the secret
at the lowest level takes precedence": the repository's beats the organization's.

The runner also **masks** secrets: it "masks secrets and `::add-mask::` values in job logs". Measured for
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
  - text: "The repository's, because the secret at the lowest level takes precedence"
    correct: true
    why: "Gitea resolves a name from the most specific level: repository before organization before user."
  - text: "The organization's, because it is set by an owner"
    why: "Who set it doesn't matter; the level does, and the repository is the lowest."
  - text: "Neither: Gitea refuses a duplicate name"
    why: "Names must be unique at one level only; the same name at two levels is allowed and the lower one wins."
```

## Staging, then a person, then prod

A change that is well formed can still be wrong: a route-map that sends traffic the long way, a filter
that drops one customer's prefix. No parser catches those, because the configuration is valid. Running the
change somewhere that looks like production first does: a **staging** copy of the network. In the labs it
is a second small pair of routers in the same lab, `s1` and `s2`, built like the production pair, `p1`
and `p2`.

The order, as gates:

1. The pull request is merged into `main` after a green check and a review.
2. The pipeline deploys `main` to staging and runs **post-checks**: are the neighbours up, are the routes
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
post-checks, must be green. The merge is fast-forward only, so `prod` moves to the very commit that
staging checked, with no new merge commit that staging never saw. The approval is a review of the pull
request from `main` into `prod`. The record of who said go, and when, is that pull request.

```show
title: "From merge to prod, with a person in the middle"
text: "Ben's BGP route-map change is merged into main. Staging first, then Ana approves, then prod."
simplifies: "Post-checks are one arrow per network; in the labs they are a script of show commands and pings."
stage:
  nodes:
    git: {at: [60, 140], kind: server, label: Gitea}
    runner: {at: [300, 140], icon: "⚙️", label: runner}
    stg: {at: [560, 40], kind: router, label: "staging s1, s2"}
    prod: {at: [560, 240], kind: router, label: "prod p1, p2"}
    ana: {at: [60, 280], icon: "👤", label: "Ana (approver)"}
  links: [git-runner, runner-stg, runner-prod, ana-git]
tables:
  "the change":
    columns: [gate, state]
    rows:
      - [merged into main, "yes"]
      - [staging deploy, ""]
      - [staging post-checks, ""]
      - [approval into prod, ""]
      - [prod deploy, ""]
simulate:
  - caption: "The merge into main starts the workflow. The staging job deploys main to the staging routers."
    send: [{from: git, to: runner, label: "push to main", color: "#1c7ed6"}, {from: runner, to: stg, label: "apply main", color: "#1c7ed6", at: 0.6}]
    tables: {"the change": {set: [[staging deploy, "done"]]}}
  - caption: "Post-checks on staging: BGP sessions Established, the routes present, pings answered. All green."
    send: [{from: runner, to: stg, label: "post-checks", color: "#2b8a3e"}]
    ports: {stg:runner: {text: checks green, tone: ok}}
    tables: {"the change": {set: [[staging post-checks, "green"]]}}
  - caption: "Prod hasn't moved. Ben opens a pull request from main into prod. prod is protected: nobody can push to it, and the merge needs Ana's approval and a green pipeline / staging (push)."
    send: [{from: git, to: ana, label: "review requested: main → prod", color: "#1c7ed6"}]
  - caption: "Ana reads what will reach prod, sees the green staging run, and approves. The merge into prod is the go."
    send: [{from: ana, to: git, label: "approve + fast-forward merge", color: "#2b8a3e"}]
    tables: {"the change": {set: [[approval into prod, "Ana, 14:02"]]}}
  - caption: "The push to prod starts the prod job: apply, then the same post-checks on the production routers."
    send: [{from: runner, to: prod, label: "apply + post-checks", color: "#2b8a3e"}]
    ports: {prod:runner: {text: checks green, tone: ok}}
    tables: {"the change": {set: [[prod deploy, "done, checks green"]]}}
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

```show
title: "A change that broke traffic, undone through the pipeline"
text: "Ben's change passed every check, but a customer's prefix disappeared from prod."
simplifies: "The revert's review and the staging run are shortened to one step each."
stage:
  nodes:
    oncall: {at: [60, 50], icon: "👤", label: on-call}
    git: {at: [60, 250], kind: server, label: Gitea}
    runner: {at: [320, 150], icon: "⚙️", label: runner}
    prod: {at: [580, 150], kind: router, label: "prod p1, p2"}
  links: [oncall-git, oncall-prod, git-runner, runner-prod]
tables:
  "main against prod":
    columns: [moment, main says, prod has]
    rows:
      - [after the change, "new filter", "new filter, prefix lost"]
simulate:
  - caption: "The quick way: the on-call engineer types the old lines on the router. Traffic recovers, but main still holds the change."
    send: [{from: oncall, to: prod, label: "typed by hand", color: "#e8590c"}]
    tables: {"main against prod": {set: [[typed fix, "new filter", "old filter"]]}}
  - caption: "The next pipeline run applies main again, as it should, and the broken change comes back. Fixing by hand made drift, not a fix."
    send: [{from: runner, to: prod, label: "apply main", color: "#c92a2a"}]
    tables: {"main against prod": {set: [[next run, "new filter", "new filter, prefix lost"]]}}
  - caption: "The right way: git revert of Ben's commit, pushed on a branch and merged into main through a pull request. A new commit, nothing rewritten."
    send: [{from: oncall, to: git, label: "revert, PR, merge", color: "#2b8a3e"}]
  - caption: "The pipeline treats the revert like any change: checks, staging, approval into prod, then the prod routers. main and prod agree again, and the history shows both."
    send: [{from: git, to: runner, label: "push to prod", color: "#2b8a3e"}, {from: runner, to: prod, label: "apply the revert", color: "#2b8a3e", at: 0.6}]
    ports: {prod:runner: {text: prefix back, tone: ok}}
    tables: {"main against prod": {set: [[after the revert, "old filter", "old filter, prefix back"]]}}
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
- `cicd-troubleshooting`: three tickets with hidden faults.
- `gitops-primer`: protected branches, status checks and `git revert`, which this module builds on.
- `auto-iac-pipeline`: the same stages as a script on the controller, in the Networking course.

## Reference

- [GitHub Docs: Continuous integration](https://docs.github.com/en/actions/get-started/continuous-integration): "a software practice that requires frequently committing code to a shared repository"; errors detected sooner (CI and CD).
- [GitHub Docs: Continuous deployment](https://docs.github.com/en/actions/get-started/continuous-deployment): "the practice of using automation to publish and deploy software updates"; environments that require approval (CI and CD; staging).
- [Gitea documentation: Gitea Actions overview](https://docs.gitea.com/usage/actions/overview): Gitea Actions, "similar and mostly compatible to GitHub Actions"; Gitea Runner (the big picture).
- [Gitea documentation: Quick Start](https://docs.gitea.com/usage/actions/quickstart): Actions enabled by default since 1.21.0 and per repository; registration tokens at instance, organization and repository level, reusable until reset; `register --no-interactive --instance --token`; no loopback address; the `.runner` file; `daemon`; workflows as `.yaml` files in `.gitea/workflows/` (a pipeline as code; runners).
- [Gitea documentation: Gitea Runner (registration tokens)](https://docs.gitea.com/usage/actions/runner/): instance, organization and repository runners; `gitea actions generate-runner-token` (runners).
- [Gitea documentation: Command line, actions generate-runner-token](https://docs.gitea.com/administration/command-line/): `--scope`/`-s` to limit a token to an owner or repository (runners).
- [Gitea Runner: What is the Gitea Runner?](https://docs.gitea.com/runner/): asks Gitea for jobs, runs them, sends logs and results back; "Host jobs run as the runner's user without isolation. Use them only for trusted repositories."; Docker or Podman for container jobs (runners; host mode).
- [Gitea Runner: Registration](https://docs.gitea.com/runner/registration/): `--instance` is `ROOT_URL`, `--token-file`, `--name`, the `.runner` file to "Treat it as a secret", ephemeral runners (runners).
- [Gitea Runner: Labels](https://docs.gitea.com/runner/labels/): `docker://`, `kubernetes://` and `host` labels; distinct host label names so `ubuntu-latest` workflows don't run on the machine "without a sandbox" (runners; host mode).
- [Gitea Runner: Configuration](https://docs.gitea.com/runner/configuration/) and [Example configuration](https://docs.gitea.com/runner/reference/config-example/): `runner.capacity` default 1, `runner.timeout` 3h, `host.workdir_parent` default `$HOME/.cache/act/` (runners; host mode).
- [Gitea Runner: Jobs](https://docs.gitea.com/runner/jobs/): secrets and `::add-mask::` values masked in job logs (secrets).
- [Gitea documentation: Design of Gitea Actions](https://docs.gitea.com/usage/actions/design/): gRPC over Gitea's HTTP port; the label format `label[:schema[:args]]` (runners).
- [Gitea documentation: Frequently Asked Questions](https://docs.gitea.com/usage/actions/faq/): "The job runs on a runner that has all of the labels"; "Runners only connect to your Gitea instance"; approval required for fork pull requests (runners; secrets).
- [Gitea documentation: Secrets](https://docs.gitea.com/usage/actions/secrets/): user, organization and repository secrets; naming rules; `${{ secrets.SECRET_NAME }}`; the lowest level takes precedence (secrets).
- [Gitea documentation: Actions job token permissions](https://docs.gitea.com/usage/actions/token-permissions/): fork pull requests restricted to read-only contents (secrets).
- [Gitea documentation: Compared to GitHub Actions](https://docs.gitea.com/usage/actions/comparison/): `jobs.<job_id>.environment` ignored (staging, then a person).
- [Gitea documentation: Protected branches](https://docs.gitea.com/usage/access-control/protected-branches): status check patterns, push and merge allowlists, disable push (CI and CD; staging, then a person).
- [GitHub Docs: Workflow syntax for GitHub Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax), which Gitea's quick start points to: jobs "run in parallel by default", "A job contains a sequence of tasks called `steps`", `needs:` and "If a job fails or is skipped, all jobs that need it are skipped" (a pipeline as code).
- [git-revert](https://git-scm.com/docs/git-revert): "records some new commits" that reverse earlier ones (rollback).
- FRR `vtysh --help` in `pyite/frr`: `-C, --dryrun  Check configuration for validity and exit` (a pipeline as code).
- Measured for this lesson with Gitea 28.5.0 and gitea-runner 6.2.1 in `pyite/auto`, offline, a runner registered with `--labels lab:host`: the status checks `ci / lint (push)`, `ci / deploy (push)` and `ci / after (push)` with success, failure and skipped; jobs for `ubuntu-latest` and `[lab, staging]` left "Waiting to run"; the per-job folder under `~/.cache/act/` and a file in `/tmp` seen by the next job; a secret printed as `***`; a job with `environment: prod` run at once. The labs print their own.
