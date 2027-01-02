# Deploy to staging, post-checks, then prod after an approval

## Introduction

**The pipeline so far.** `cicd-primer` tells the story of continuous integration (CI): merge at least daily,
and let an automated build with tests check each merge. In `cicd-pipe-runner` and `cicd-pipe-validate` the
pipeline learned to check every pull request: lint, render, and a dry run on the routers' own software. Nothing
it checks reaches a router yet.

**What this lab adds: delivery.** Continuous Delivery (CD) is the next step after integration. Martin Fowler
describes it as building software so that it "can be released to production at any time": the pipeline pushes
each build into increasingly production-like environments, and when to release becomes a business decision. It
is sometimes confused with continuous deployment, where every change that passes goes into production
automatically; with delivery you may choose not to
([Fowler, Continuous Delivery](https://martinfowler.com/bliki/ContinuousDelivery.html)).

**Where it came from.** Fowler's article is from 30 May 2013. It credits the Continuous Delivery working group
at Thoughtworks with its list of signs that a team is doing it, and calls the book by Jez Humble and Dave Farley
the foundation book on the topic
([Fowler, Continuous Delivery](https://martinfowler.com/bliki/ContinuousDelivery.html)). For routers, the
"production-like environment" is a staging copy of the network, and the decision is an approval.

**Where this lab fits.** This is the third lab of the series *A pipeline from pull request to production* in
the module on pipelines for network changes (`auto-cicd`). A merge to `main` goes to staging and is checked
there; prod changes only after someone approves. `cicd-pipe-rollback` then undoes a change that got through,
by the same path.

## Before you start

- `cicd-pipe-validate`: the secret, the validate stage and its plan, and required checks on a protected branch. Next lab starts each lab of this series from the reference state: it redeploys the topology and applies the earlier labs' solutions, so your own branches, pull requests and files from the earlier labs are replaced by the reference ones.
- `bgp-ebgp`: an external Border Gateway Protocol (eBGP) session, its Established state and the prefixes it carries, which the post-checks read.

## Scenario

Every pull request is now linted and dry-run on FRR. Nothing reaches a router yet: someone still copies files by hand after a merge. Today the pipeline takes over delivery, through each router's deploy application programming interface (API). A merge to `main` goes to staging and is checked there; prod changes only when someone approves a promotion of a commit that staging has passed. The first real change through it is a customer prefix, `10.1.1.0/24`, behind r1.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation | `192.168.0.10` |
| `git` | Gitea 28.5 with Actions; alex-bot | `192.168.0.20` |
| `runner` | the runner, label `pyite` | `192.168.0.30` |
| `s1`, `s2` | staging, FRRouting (FRR) 10.4, AS65001 and AS65002 | `192.168.0.11`, `.12`; `s1–s2` `10.0.1.0/31` |
| `p1`, `p2` | prod, FRR 10.4, AS65001 and AS65002, loopbacks `10.255.0.1`, `10.255.0.2` | `192.168.0.1`, `.2`; `p1–p2` `10.0.2.0/31` |

## Concepts for this lab

### Continuous delivery: stages and gates

Continuous Delivery (CD) means every change that passes the pipeline can be released at any time, through the same automated path, and a person decides when (Fowler, Continuous Delivery). The path is a row of **stages**, each a little closer to the real thing, with a **gate** between them: a condition the change must meet to go on. Here:

| Stage | Runs on | Gate to the next |
|---|---|---|
| lint, validate | every pull request | the required checks on `main`, and alex's approval |
| staging | every push to `main` | its post-checks, then an approved promotion |
| prod | every push to `prod` | its post-checks |

Staging exists because a test only proves what it tests. A change that breaks the Border Gateway Protocol (BGP) between s1 and s2 breaks it before anyone depends on it. It works only if staging is a faithful copy: the same software, the same template, data that differs only where it must (names and addresses, in `envs/staging.yaml`).

Even a faithful copy has limits, and Google's engineers warn their readers about them: "your test environments aren't 100% identical to production, and your tests probably don't cover 100% of possible scenarios. Some defects will reach production" ([Google, The Site Reliability Workbook](https://sre.google/workbook/canarying-releases/)). So the prod job here doesn't stop at staging's result: it runs the same post-checks again, on prod itself.

### Push deployment and post-checks

In `gitops-repo-push` each router pulled its file from `main`. Here the pipeline **pushes**: the `staging` job sends each router its file through `POST /apply`, the router dry-runs it, applies only the difference with `frr-reload.py --reload`, and remembers the commit. Pushing puts the deployment in the pipeline's run, with a log and a result, so a failed deployment fails the job.

Why apply only the difference, when replacing the whole configuration would be simpler to write? Because a router is carrying traffic while you change it. Operators asked for exactly this at a 2002 workshop on network management: given configuration A and configuration B, a tool should generate the steps from one to the other "with minimal state changes and effects on network and systems" ([Request for Comments (RFC) 3535 §3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)).

FRR's reload script works that way: it reads the running configuration, calculates the delta to the file, and executes the commands that close the gap ([FRR docs](https://docs.frrouting.org/en/latest/frr-reload.html)). So a new customer prefix adds its own lines, and the lines that hold the BGP session are left alone.

Applying isn't the end: **post-checks** ask the network whether it is now what the data says. `deploy.py ENV verify` reads each router's `GET /status` and fails unless every BGP session is `Established` and every prefix its peer should announce (the peer's `originate` in `network.yaml`) has arrived, retrying for up to 60 seconds while BGP converges.

### An approval in Gitea 28: a protected branch

Some continuous integration (CI) systems attach approvals to a job's **environment** ("prod waits for a reviewer"). Gitea doesn't: `jobs.<job_id>.environment` "is ignored" (Gitea docs, Comparison with GitHub Actions), and its "approve a run" call is for runs that need approval before they start, such as pull requests from forks, not for deployments. Gitea's gate is a branch. `prod` is a protected branch; a push to it deploys prod; and the only way to move it is a pull request from `main` that:

- has an approval from someone who isn't its author (`required_approvals: 1`);
- has a green `pipeline / staging (push)` check on its commit (`enable_status_check`), so only a commit staging has passed can go;
- can't be pushed to directly (`enable_push: false`).

The rule that the approver isn't the author is the heart of it. GitHub offers the same as an option on its environments, and gives the reason: it "ensures that deployments to protected environments are always reviewed by more than one person" ([GitHub Docs](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments)).

GitHub's version also keeps the environment's secrets from the job until someone approves. A branch gate can't do that. Gitea hands the prod token to any job whose workflow names it, so here the token's safety rests on the review of the workflow file.

Merge the promotion as **fast-forward only**: `prod` then moves to the very commit staging tested, instead of a new merge commit that staging never saw.

## Part 1 — main goes to staging

### The idea

The `staging` job runs only for a push to `main`. An `if:` on the job says so; on a pull request the job is **skipped**, which Gitea reports as its own check state, neither green nor red.

```show
title: "Live: deploy traffic from the runner"
text: "Live: the runner's requests to the routers' deploy API (port 8080). After Task 1, a merge to main sends POST /check, then POST /apply and GET /status to s1 and s2 only."
live:
  link: runner:eth1
  filter: tcp port 8080
```

**Predict.** After you merge, which routers does the push run talk to, and in which order?

**Task 1.** On a branch `staging`, add this job at the end of the workflow, then open the pull request and merge it:

```yaml
  staging:
    needs: validate
    if: gitea.event_name == 'push' && gitea.ref == 'refs/heads/main'
    runs-on: pyite
    steps:
      - name: Check out the commit under test
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
      - name: Render staging
        run: python3 tools/render.py staging
      - name: Deploy to s1 and s2
        env:
          DEPLOY_TOKEN: ${{ secrets.STAGING_DEPLOY_TOKEN }}
        run: python3 tools/deploy.py staging apply
      - name: Post-checks on staging
        env:
          DEPLOY_TOKEN: ${{ secrets.STAGING_DEPLOY_TOKEN }}
        run: python3 tools/deploy.py staging verify
```

```bash on:ctl
cd /root/routers && git switch main && git pull -q && git switch -c staging
nano .gitea/workflows/pipeline.yaml     # add the job above
git commit -am "pipeline: deploy main to staging, then post-checks"
pr open
pr merge 5
sleep 30; pr runs 2
```

`pr open` prints the new pull request's number. Every start of this lab is the same reference state, so the commands use the numbers you get: 5 to 8. If you open an extra pull request along the way, the later numbers move up: merge the number `pr open` (or, in Task 3, `pr promote`) printed.

| Part | What it does |
|---|---|
| `if: gitea.event_name == 'push' && …` | the job runs only for a push to `main`; otherwise it is skipped (GitHub Docs, `jobs.<id>.if`) |
| `deploy.py staging apply` | `POST /apply?commit=<gitea.sha>` to each router: dry run, then `frr-reload.py --reload` |
| `deploy.py staging verify` | `GET /status` on each: sessions `Established`, the peer's prefixes received |

### What happened

```text
run 9: push main, b60e0c1288 Merge pull request 'pipeline: deploy main to staging, then post-checks' (#5) …: completed success
    job 25 lint: completed success
    job 26 validate: completed success
    job 27 staging: completed success
```

The staging job's log (`pr log` with the staging job's number, 27 here):

```text
== s1 (http://192.168.0.11:8080): apply -> 200
== s2 (http://192.168.0.12:8080): apply -> 200
== s1: HTTP 200, sessions {'10.0.1.1': 'Established'}, missing from the peer: nothing
== s2: HTTP 200, sessions {'10.0.1.0': 'Established'}, missing from the peer: nothing
```

```show
title: "Run 9: the merge goes to staging"
text: "The push run on main after Task 1: its three jobs, one after the other, and what the staging job printed."
simplifies: "Three jobs of one run; the staging job's log is cut to its four result lines."
scene:
  - type: lanes
    lanes: [{run9: "run 9: push main"}]
    slots: [{lint: "job 25: lint"}, {validate: "job 26: validate"}, {staging: "job 27: staging"}]
    from: "cicd-pipe-deploy, pr runs 2, README run"
  - {type: terminal, host: "root@ctl: /root/routers", prompt: "#", from: "cicd-pipe-deploy, pr log 27, README run"}
simulate:
  - caption: "Merging #5 is a push to main, so a run starts with all three jobs. lint needs nothing and goes first."
    pins: {now: lint}
    mark: {run9.lint: {text: success, tone: ok}}
  - caption: "validate needs lint: it dry-runs each staging router's file. Nothing is applied yet."
    pins: {now: validate}
    mark: {run9.validate: {text: success, tone: ok}}
  - caption: "staging needs validate, and its if: is true for a push to main. It applies each router's file: 200 from both."
    pins: {now: staging}
    run:
      cmd: pr log 27
      out: |
        == s1 (http://192.168.0.11:8080): apply -> 200
        == s2 (http://192.168.0.12:8080): apply -> 200
      hl: {"apply -> 200": ok}
  - caption: "Then the post-checks: each session up (Established), nothing missing from the peer. The job, and the run, end green."
    mark: {run9.staging: {text: success, tone: ok}}
    run:
      out: |
        == s1: HTTP 200, sessions {'10.0.1.1': 'Established'}, missing from the peer: nothing
        == s2: HTTP 200, sessions {'10.0.1.0': 'Established'}, missing from the peer: nothing
      hl: {"'Established'": ok, "missing from the peer: nothing": ok}
```

The Predict: s1 then s2 for `/check` in validate, then s1 and s2 again for `/apply` and `/status`. p1 and p2 heard nothing: their token isn't in this workflow at all. Run *What staging applied* from **Tests**: s1 applied the merge commit, sent by `192.168.0.30`. On the pull request's own run, the job was `skipped`.

```quiz
question: "The staging job's apply succeeded but its post-check failed. What does main look like, and what do s1 and s2 run?"
choices:
  - text: "main has the change, and so do s1 and s2: the run is red and the change goes no further than staging"
    correct: true
    why: "The deploy happened; the red check stops the promotion to prod, which needs pipeline / staging (push) green."
  - text: "main rolls back by itself"
    why: "Nothing moves main back automatically. A red staging run is a signal for a person, and the fix is a new commit (cicd-pipe-rollback)."
  - text: "s1 and s2 keep the old configuration, because the job failed"
    why: "Apply ran before verify and succeeded; a failed post-check doesn't undo it."
```

## Part 2 — A gate in front of prod

### The idea

Three pieces: the prod token as its own secret, a `prod` job that runs only for a push to `prod`, and the protected `prod` branch.

```show
title: "The gate in front of prod"
text: Step through a promotion once Task 2 is done.
simplifies: "Each HTTP exchange is one dot; alex-bot runs on git."
tables:
  "promotion pull request main → prod":
    columns: [condition, state]
    rows:
      - ["pipeline / staging (push) on its commit", "?"]
      - ["approval", none]
simulate:
  - caption: "ctl opens a pull request from main into prod. Its commit is main's newest, which staging deployed and checked."
    send: [{path: [ctl, sw1, git], label: "POST /pulls main→prod", color: "#1c7ed6"}]
    tables: {"promotion pull request main → prod": {set: [["pipeline / staging (push) on its commit", success]]}}
  - caption: "alex-bot sees the green staging check and approves. Only now may it merge."
    tables: {"promotion pull request main → prod": {set: [[approval, "alex: approved"]]}}
  - caption: "The fast-forward merge moves prod to that commit. The push to prod starts a run whose prod job deploys p1 and p2."
    send: [{path: [runner, sw1, p1], label: "POST /apply", color: "#e8590c"}, {path: [runner, sw1, p2], label: "POST /apply", color: "#e8590c", at: 0.5}]
```

```show
title: "prod moves only to what staging tested"
text: "Task 3's history on main and prod, with prod's rule beside it: each condition the promotion must meet."
simplifies: "The commits from before Task 3 are one node; the ids are from a Dec 21 run of the series, the rule from this README's run."
scene:
  - type: tree
    layout: graph
    rows: [main, r1-customer]
    pins: {main: info, prod: warn}
    from: "cicd-pipe-deploy, git log --graph --oneline main prod (Dec 21 series run)"
    nodes:
      - {id: e868eb7, row: main, label: "Merge #6 (prod job)"}
      - {id: 53ee9a3, row: r1-customer, parents: [e868eb7], label: customer prefix, hidden: true}
      - {id: 789108d, row: main, parents: [e868eb7, 53ee9a3], label: "Merge #7", hidden: true}
  - {type: table, from: "cicd-pipe-deploy, the prod branch protection (README run, Task 2)"}
tables:
  "prod's rule":
    columns: [condition, on the promotion]
    rows:
      - [no direct push, "-"]
      - ["staging (push) green", "-"]
      - [one approval, "-"]
start: {pins: {main: e868eb7, prod: e868eb7}}
simulate:
  - caption: "Before Task 3, main and prod point at the same commit. A push to prod is refused: the rule allows no direct push."
    mark: {"prod's rule": {no direct push: info}}
    tables: {"prod's rule": {set: [[no direct push, "refused for everyone"]]}}
  - caption: "The customer prefix is a commit on r1-customer, merged into main as pull request #7. main moves; prod stays where it was."
    add: [53ee9a3, 789108d]
    pins: {main: 789108d}
  - caption: "The push to main runs the staging job on that merge commit: it deploys s1 and s2 and its post-checks pass. That green check is on 789108d itself."
    mark: {789108d: {text: "staging: success", tone: ok}}
    tables: {"prod's rule": {set: [["staging (push) green", "yes, on 789108d"]]}}
  - caption: "pr promote opens main → prod. alex-bot sees the green staging check and approves."
    tables: {"prod's rule": {set: [[one approval, "alex: approved"]]}}
  - caption: "The fast-forward merge moves prod to 789108d, the very commit staging tested: no new commit is made. The push to prod deploys it to p1 and p2."
    pins: {prod: 789108d}
    mark: {"prod's rule": {"staging (push) green": ok, one approval: ok}}
```

**Predict.** Right after Task 2 you create `prod` from `main`. Does anything happen on p1 and p2?

**Task 2.** Store the prod token, add the `prod` job and the `prod` branch to the workflow, merge it, then create the branch `prod` and protect it:

```bash on:ctl
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/routers
V=$(sed -n 's/^prod: //p' /root/deploy-tokens.txt)
curl -sS -o /dev/null -w '%{http_code}\n' -H "Authorization: token $T" -H "Content-Type: application/json" \
  -X PUT $U/actions/secrets/PROD_DEPLOY_TOKEN -d "$(jq -n --arg v "$V" '{data: $v}')"
git switch main && git pull -q && git switch -c prod-job
nano .gitea/workflows/pipeline.yaml     # branches: [main, prod]; copy the staging job as prod (below)
git commit -am "pipeline: deploy prod to p1 and p2"
pr open
pr merge 6
```

The `prod` job is the `staging` job with four changes: the name `prod:`, `if: … gitea.ref == 'refs/heads/prod'`, `render.py prod` and `deploy.py prod apply|verify`, and `${{ secrets.PROD_DEPLOY_TOKEN }}`. Rename its steps too (Render prod, Deploy to p1 and p2, Post-checks on prod), or the log will say staging where it means prod. And under `on: push:`, `branches: [main, prod]`. Once `pr runs 1` shows the push run's staging job green:

```bash on:ctl
curl -sS -o /dev/null -w '%{http_code}\n' -H "Authorization: token $T" -H "Content-Type: application/json" \
  -X POST $U/branches -d '{"new_branch_name": "prod", "old_ref_name": "main"}'
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST $U/branch_protections \
  -d '{"rule_name": "prod", "enable_push": false, "enable_force_push": false, "required_approvals": 1,
       "dismiss_stale_approvals": true, "block_on_rejected_reviews": true,
       "enable_status_check": true, "status_check_contexts": ["pipeline / staging (push)"]}' \
  | jq -c '{rule_name, required_approvals, status_check_contexts}'
```

### What happened

The Predict: creating `prod` is a push to `prod`, so a run starts and its `prod` job deploys `main`'s newest commit to p1 and p2.

p1 and p2 already run that configuration, so `frr-reload.py` finds nothing to change; *What prod applied* in **Tests** shows the commit and the request from `192.168.0.30`. From now on, `prod` moves only through the gate:

```text
{"rule_name":"prod","required_approvals":1,"status_check_contexts":["pipeline / staging (push)"]}
```

```quiz
question: "Why does the prod job read PROD_DEPLOY_TOKEN, a second secret, instead of one token for both environments?"
choices:
  - text: "So that a job that only ever deploys staging, or a pull request run, can't change prod even if its steps are rewritten"
    correct: true
    why: "Each job gets only the secrets its steps name. A pull request's run never names the prod token, so a malicious workflow there has nothing for prod."
  - text: "Gitea allows each secret in one job only"
    why: "Any job may name any secret of the repository; the separation is a choice, made in the workflow and on the routers."
  - text: "The prod routers need a longer token"
    why: "Length is not the point: two tokens mean a leak of one doesn't open the other environment."
```

## Part 3 — A change from pull request to prod

### The idea

The customer prefix: one entry in `network.yaml`, under r1. It renders into `s1.conf` and `p1.conf` alike; staging gets it on the merge, prod on the promotion.

```show
title: "Where 10.1.1.0/24 is, step by step"
text: Step through Task 3.
simplifies: "Each deploy is one dot per router; BGP updates are one dot."
tables:
  "routers with 10.1.1.0/24":
    columns: [router, has it]
    rows:
      - [s1, "no"]
      - [s2, "no"]
      - [p1, "no"]
      - [p2, "no"]
simulate:
  - caption: "The pull request runs lint and validate: s1's dry run shows two lines to add. Nothing is applied."
    send: [{path: [runner, sw1, s1], label: "POST /check", color: "#e8590c"}]
  - caption: "The merge to main: the staging job applies s1 and s2. s1 originates the prefix and s2 learns it over BGP."
    send: [{path: [runner, sw1, s1], label: "POST /apply", color: "#e8590c"}, {path: [s1, s2], label: "BGP update", color: "#2b8a3e", at: 0.6}]
    tables: {"routers with 10.1.1.0/24": {set: [[s1, "yes, originates"], [s2, "yes, BGP"]]}}
  - caption: "pr promote, alex's approval, the fast-forward merge: prod moves to the same commit, and the prod job applies p1 and p2."
    send: [{path: [runner, sw1, p1], label: "POST /apply", color: "#e8590c"}, {path: [p1, p2], label: "BGP update", color: "#2b8a3e", at: 0.6}]
    tables: {"routers with 10.1.1.0/24": {set: [[p1, "yes, originates"], [p2, "yes, BGP"]]}}
```

```show
title: "Task 3's runs, job by job"
text: "The three runs the customer prefix started, from pr runs: which jobs ran and which were skipped by their if:."
simplifies: "Run and job numbers are this README's run; the promotion pull request's own run is left out (lint and validate only, like the first row)."
scene:
  type: lanes
  lanes: [{pr: "PR #7"}, {main: "push main"}, {prod: "push prod"}]
  slots: [lint, validate, staging, prod]
  from: "cicd-pipe-deploy, pr runs (README run 13; the PR and main rows: a Dec 21 run)"
simulate:
  - caption: "The pull request's run checks the change: lint and validate pass. Both deploy jobs are skipped, because their if: wants a push."
    pins: {now: validate}
    mark: {pr.lint: {text: success, tone: ok}, pr.validate: {text: success, tone: ok}, pr.staging: {text: skipped, tone: muted}, pr.prod: {text: skipped, tone: muted}}
  - caption: "The merge is a push to main: the staging job runs and puts 10.1.1.0/24 on s1 and s2. prod is skipped: its if: wants refs/heads/prod."
    pins: {now: staging}
    mark: {main.lint: {text: success, tone: ok}, main.validate: {text: success, tone: ok}, main.staging: {text: success, tone: ok}, main.prod: {text: skipped, tone: muted}}
  - caption: "The promotion is a push to prod, run 13: job 42, staging, is skipped and job 43, prod, puts the prefix on p1 and p2."
    pins: {now: prod}
    mark: {prod.lint: {text: success, tone: ok}, prod.validate: {text: success, tone: ok}, prod.staging: {text: "job 42: skipped", tone: muted}, prod.prod: {text: "job 43: success", tone: ok}}
```

**Predict.** Between the merge to `main` and the promotion, which routers carry `10.1.1.0/24`?

**Task 3.** Add the prefix, take it through `main` to staging, then promote it to prod:

```bash on:ctl
git switch main && git pull -q && git switch -c r1-customer
sed -i '0,/originate: \[\]/s//originate:\n      - 10.1.1.0\/24/' network.yaml
git commit -am "r1: announce the customer prefix 10.1.1.0/24"
pr open
pr merge 7
sleep 40; pr runs 1
pr promote
pr merge 8 fast-forward-only
sleep 30; pr runs 3
```

| Part | What it does |
|---|---|
| `pr promote` | opens the pull request `main` → `prod` |
| `pr merge 8 fast-forward-only` | merges only if `prod` can simply move forward to `main`'s commit (Gitea API, Merge a pull request, `Do`) |

### What happened

While `pr merge 8` waited, it printed `not yet: Does not have enough approvals` until alex-bot approved: he looks for a green `pipeline / staging (push)` on the commit first.

The newest run in `pr runs 3` may be a pull request run of alex's, *r1: announce only customer space to r2*: he opens it as soon as the prefix is in prod, and it is the next lab's story. The run on `prod`:

```text
run 13: push prod, 178f55d7fd Merge pull request 'r1: announce the customer prefix 10.1.1.0/24' (#7) …: completed success
    job 40 lint: completed success
    job 41 validate: completed success
    job 42 staging: completed skipped
    job 43 prod: completed success
```

Run *BGP routes on p2* from **Tests**: `10.1.1.0/24` with next hop `10.0.2.0`, path `65001`. The Predict: s1 and s2 had it as soon as the merge's staging job ran; p1 and p2 only after the promotion.

The commit that prod runs, `178f55d7fd`, is the same one staging ran and checked: fast-forward kept it.

```quiz
question: "Someone merges a promotion with a merge commit instead of fast-forward-only. What changes?"
choices:
  - text: "prod gets a new commit that no staging run deployed, though its files equal main's"
    correct: true
    why: "A merge commit is a new commit with its own id. Its content may match, but the record no longer says 'prod runs what staging tested'."
  - text: "The promotion fails: prod's rule refuses merge commits"
    why: "The rule here doesn't restrict merge styles; the choice of fast-forward is the team's."
  - text: "Nothing: Git treats both the same"
    why: "History differs: fast-forward moves the branch to an existing commit, a merge commit adds one."
```

## Summary

- Continuous delivery means that every change that passes the pipeline can be released at any time through the same path, and a person decides when.
- Staging shows a broken change before anyone depends on it, as long as it is a faithful copy. No copy is perfect, so the prod job runs the same post-checks again.
- You added a staging job that runs only for a push to main. It sends each router its file, and the router applies only the difference, so the lines that hold the BGP session are left alone.
- Post-checks ask the network whether it is what the data says: every session up, and every expected prefix received. A failed post-check doesn't undo the deployment; it stops the change from going further.
- Gitea ignores a job's environment, so you built the approval from a protected prod branch: no direct push, one approval from someone other than the author, and a green staging check.
- The staging and prod tokens are two secrets, so a job that only names one can't change the other network.
- You took a customer prefix from a pull request to prod. The fast-forward merge moved prod to the very commit that staging had tested.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Continuous delivery (CD) | every change that passes the pipeline can be released at any time, and a person decides when | Continuous delivery: stages and gates |
| Stage | one step of the path to production, each a little closer to the real thing | Continuous delivery: stages and gates |
| Gate | a condition the change must meet to go on to the next stage | Continuous delivery: stages and gates |
| Push deployment | the pipeline sends each router its file, instead of the router fetching it | Push deployment and post-checks |
| Post-check | a test after applying that asks the network whether it is now what the data says | Push deployment and post-checks |
| Environment | what some CI systems attach an approval to; Gitea ignores it | An approval in Gitea 28: a protected branch |
| Promotion | the pull request from main to prod that moves a commit staging has passed to production | Part 2 — A gate in front of prod |
| Fast-forward only | a merge that moves the branch to an existing commit instead of making a new one | An approval in Gitea 28: a protected branch |
| Skipped | the state of a job whose condition is false, neither green nor red | Part 1 — main goes to staging |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cicd-pipe-deploy
```

## Security lens

- Whoever can merge into `prod` changes prod. The rule needs one approval from someone else; Gitea's approvals allowlist can limit whose approvals count, and the merge allowlist who may merge.
- The prod job runs on the same runner as everything else. A workflow change merged to `main` reaches the runner before it reaches prod, so the review of `main` is part of prod's protection too.
- Every apply is in two logs: the run's job log in Gitea and `/var/log/netapply.log` on the router, with the commit. A router change with no matching run is a change made outside the pipeline.
- The deploy API's token is the router's only lock here. A real device API also belongs on a management network that only the runner can reach, with the token rotated when people leave.

## Further consideration

1. Staging has two routers; prod would have hundreds. What would you change in the prod job to deploy a few routers first and stop if their post-checks fail?
2. The post-checks read BGP state. What other signal would tell you a deployment hurt traffic, and how long should a job wait for it?

## Reference

- [Martin Fowler, Continuous Delivery](https://martinfowler.com/bliki/ContinuousDelivery.html): 30 May 2013: a change deployable at any time, release a business decision; increasingly production-like environments; continuous deployment compared; the Thoughtworks working group and the book by Jez Humble and Dave Farley (Introduction, Concepts)
- [Google, The Site Reliability Workbook, "Canarying Releases"](https://sre.google/workbook/canarying-releases/): test environments aren't identical to production (Concepts)
- J. Schoenwaelder, [RFC 3535, Overview of the 2002 IAB Network Management Workshop](https://www.rfc-editor.org/rfc/rfc3535.html#section-3), May 2003, section 3: from configuration A to B with minimal state changes (Concepts)
- [GitHub Docs, Deployments and environments](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments): required reviewers, preventing self-review, secrets held back until approval (Concepts)
- [Gitea docs, Comparison with GitHub Actions](https://docs.gitea.com/usage/actions/comparison): `jobs.<job_id>.environment` is ignored (Concepts)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): required approvals, status checks, approvals and merge allowlists (Concepts, Part 2, Security lens)
- [Gitea API, Approve a workflow run](https://docs.gitea.com/api/): `POST /repos/{owner}/{repo}/actions/runs/{run}/approve`, for runs that require approval (Concepts)
- [Gitea API, Merge a pull request](https://docs.gitea.com/api/operations/repo-merge-pull-request/): `Do`: merge, squash, fast-forward-only (Part 3)
- [Gitea API, Create a branch](https://docs.gitea.com/api/operations/repo-create-branch/): `new_branch_name`, `old_ref_name` (Part 2)
- [GitHub Docs, Workflow syntax for GitHub Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax): `jobs.<id>.if`, `on.push.branches` (Parts 1–2)
- [GitHub Docs, Contexts reference](https://docs.github.com/en/actions/reference/workflows-and-actions/contexts): `event_name`, `ref`, `sha` (Gitea's `gitea.*` context carries the same fields) (Part 1)
- [FRR docs, frr-reload.py](https://docs.frrouting.org/en/latest/frr-reload.html): applying only the difference (Concepts)
- [FRR docs, BGP](https://docs.frrouting.org/en/latest/bgp.html): `network`, `show bgp ipv4 unicast summary json` session states (Concepts, Part 3)
