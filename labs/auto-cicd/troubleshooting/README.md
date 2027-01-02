# Pipeline troubleshooting

## Introduction

**The pipeline so far.** `cicd-primer` tells the story of continuous integration (CI), and the series
*A pipeline from pull request to production* built one pipeline for a router repository: a runner, lint and
validate checks on every pull request, a deploy to staging and, after an approval, to prod.

**What this lab is about.** A pipeline has more parties than a router: the workflow file, the Git server, the
runner, the secrets and the routers' deploy interface. When something goes wrong, the person who notices sees
a symptom at one of them, and the cause can sit at another. This lab practices a method for following the work
from party to party until the cause shows, and for fixing it through the same reviewed path as any other
change.

**Where this lab fits.** This is the last lab of the module on pipelines for network changes (`auto-cicd`).
It uses what `cicd-pipe-runner`, `cicd-pipe-validate`, `cicd-pipe-deploy` and `cicd-pipe-rollback` taught,
and brings three tickets from the team.

## Before you start

- `cicd-pipe-runner`, `cicd-pipe-validate`, `cicd-pipe-deploy`, `cicd-pipe-rollback`: the runner and its labels, workflows of `run:` steps, secrets, the staging and prod stages, the protected `prod` branch and promotions.
- `gitops-repo-review`: pull requests, reviews and updating a branch.

You also need to know that a Border Gateway Protocol (BGP) neighbor is another router that a router exchanges routes with, and how to read a router's routing table.

## Scenario

The team rebuilt its pipeline on Dec 14 as two workflows: `checks` for every pull request and `deploy` for every push to `main` and `prod`. A few days later, three tickets are waiting. Each comes from someone who saw a symptom, not a cause. Find the cause, fix it with the smallest change through the team's usual path, and confirm the fix the way the person who filed the ticket would.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: `/root/routers`, the helper `pr`, your application programming interface (API) token in `~/.config/gitea/token` | `eth1` `192.168.0.10/24` |
| `git` | Gitea 28.5 with Gitea Actions, `http://git:3000/`; alex-bot approves sam's pull requests when every check is green | `eth1` `192.168.0.20/24` |
| `runner` | the Gitea runner 6.2.1 in host mode, registered with `netops`, running as `ci` | `eth1` `192.168.0.30/24` |
| `s1`, `s2` | staging: FRRouting (FRR) 10.4, autonomous systems (AS) 65001 and 65002, deploy API on port 8080 | `eth1` `.11`, `.12`; `s1–s2` `10.0.1.0/31` |
| `p1`, `p2` | prod: FRR 10.4, AS65001 and AS65002, deploy API on port 8080 | `eth1` `.1`, `.2`; `p1–p2` `10.0.2.0/31` |

Each pair runs the Border Gateway Protocol (BGP) over its link. `main` needs one approval and both checks, `checks / lint (pull_request)` and `checks / validate (pull_request)`; `prod` needs one approval and `deploy / staging (push)`. Neither takes a direct push. Your account is `sam` (test password in `/root/gitea-login.txt`); the deploy tokens are in `/root/deploy-tokens.txt` on ctl.

> **What's real here.** Gitea, the runner, Git and FRR are the real programs; every state and log line you read comes from them. alex is a small program on `git` (alex-bot) that reviews your pull requests.

## Concepts for this lab

### A method for a pipeline problem

A pipeline has more parties than a router: the workflow file, Gitea, the runner, the secrets, the routers' deploy API. The method is the same for each ticket:

1. **Reproduce the symptom** and read the person's own evidence: the run, the job, the check on the pull request.
2. **Follow the work through its parties.** A job is queued by Gitea from the workflow file of the commit, taken by a runner whose labels match, run step by step, and reports a result. A deployment is a request the router logs. At each party, ask what it saw.
3. **Compare what the workflow says with what happened**: the job's state, each step's log (a skipped step says so), the router's `/var/log/netapply.log`, the commit the router reports as applied.
4. **Fix the cause** with a pull request, as any change. The pull request's own run tests the fixed workflow.
5. **Confirm** with the person's evidence and with the network: a green run and the routers running the commit.

### Where each piece of state lives

| Question | Where to ask |
|---|---|
| Which runs and jobs exist, and their state | `pr runs`, or **Actions** in Gitea |
| What a step printed, and whether it ran | `pr log JOB`; a step that didn't run is logged as skipped |
| Which runners netops has, online, with which labels | `GET /orgs/netops/actions/runners` |
| Which secrets the repository has (names only) | `GET /repos/netops/routers/actions/secrets` |
| Which checks a commit has | `pr checks N`, or `GET /repos/netops/routers/commits/SHA/statuses` |
| What a router applied, and who asked | `/var/log/netapply.log` and `GET /status` on the router |

A run's state is the sum of its jobs, and a job's state is the sum of its steps. So "the run is green" says that nothing failed; whether the network changed is a question for the network.

### Which workflow file a run uses

A run uses the workflow files of the commit it runs for: a push run, the pushed commit; a pull request run here, the pull request's newest commit (`gitea.sha` is that commit, as you saw in `cicd-pipe-runner`). A fix merged to `main` doesn't change a pull request whose branch was made before it. That branch needs the fix too, through a merge of `main` into it (**Update branch** in Gitea) or a new commit.

## Part 1 — Ticket 1: the checks never start

> **Ticket.** "Your pull request from r2-office-note has shown both checks as waiting since Thursday. I review only green ones, so it just sits there. — alex"

### Where to look

Start with the pull request's checks and the run behind them:

```bash on:ctl
pr list
pr checks 1
pr runs 4
```

```show
title: "From a queued job to a runner"
text: "How Gitea matches a queued job to a runner, with healthy values from cicd-pipe-runner. Read this lab's own values the same way: what the job asks for, and what each online runner offers."
simplifies: "One runner and one job, and they are cicd-pipe-runner's healthy baseline, not this lab's; the polling is left out."
scene: {type: table, from: "cicd-pipe-runner: the runners API (its Part 1) and runs-on in its pipeline.yaml, README run"}
tables:
  "runners of netops (the API)":
    columns: [name, status, labels]
    rows: []
  "jobs waiting (the workflow)":
    columns: [job, "asks for (runs-on)", taken by]
    rows:
      - [lint, pyite, "nobody yet: waiting"]
simulate:
  - caption: "A pull request is opened. Gitea reads the workflow files of its newest commit and queues each job with the labels from its runs-on: here lint, asking for pyite."
    mark: {"jobs waiting (the workflow)": {lint: warn}}
  - caption: "Ask Gitea which runners the organization has: name, online or offline, and the label names each one offers."
    tables: {"runners of netops (the API)": {set: [[runner, online, pyite]]}}
  - caption: "An online runner whose labels include everything runs-on asks for gets the job at its next poll. When no runner matches, the job just waits: Gitea doesn't fail it."
    tables: {"jobs waiting (the workflow)": {set: [[lint, pyite, "runner"]]}}
    mark: {"jobs waiting (the workflow)": {lint: ok}, "runners of netops (the API)": {runner: ok}}
```

Then ask each party what it knows: which runners netops has and what they offer, and what the queued job asks for.

```bash on:ctl
T=$(cat ~/.config/gitea/token)
curl -sS -H "Authorization: token $T" http://git:3000/api/v1/orgs/netops/actions/runners \
  | jq -c '.runners[] | {name, status, busy, labels: [.labels[].name]}'
cd /root/routers && git fetch -q && git show origin/r2-office-note:.gitea/workflows/checks.yaml | less
```

[Open Gitea](web:git:3000) as sam: **Actions** shows the run, and each job's page says what it waits for.

**Predict.** If the runner were stopped, how would that look different from what you see here?

**Task 1.** Make the checks of sam's pull request from `r2-office-note` run and pass, and get it merged with `main`'s rule as it is. Test it with **Pipeline runs** and **Open pull requests**.

**What the check confirms.** On git, the pull request from `r2-office-note` is merged and its newest commit has `checks / lint (pull_request)` and `checks / validate (pull_request)` both green.

## Part 2 — Ticket 2: green on main, not on staging

> **Ticket.** "The office prefix 10.2.2.0/24 behind r2 was merged to main on Dec 17, and every run on main is green. But s1 still has no route to the office, and neither does anyone else in staging. — network operations"

### Where to look

Reproduce it on s1, then follow the push run on `main`:

```bash on:s1
vtysh -c "show ip route 10.2.2.0/24"
tail -n 8 /var/log/netapply.log; cat /run/netapply/applied 2>/dev/null || echo "nothing applied yet"
```

```bash on:ctl
cd /root/routers && git switch -q main && git pull -q && git log --oneline -4
pr runs 4
pr log <the staging job's number>
```

```show
title: "Live: requests to the staging routers' deploy API"
text: "Live: the runner's traffic to port 8080 of s1 and s2. A push run that deploys sends POST /apply and GET /status here; watch it while a run on main is working."
live:
  link: s1:eth1
  filter: tcp port 8080
```

Compare three records: the commit `main` has, the commit s1 reports as applied, and what the staging job's log says it did, step by step.

**Predict.** s1's `/var/log/netapply.log` shows no request since the lab started. Before you look at the workflow, which parties does that rule out?

**Task 2.** Make a push to `main` deploy to s1 and s2, so staging gets the office prefix that is already on `main`. Test it with **What staging applied** and **BGP routes on s1**.

**What the check confirms.** s1 has a BGP route to `10.2.2.0/24` from s2, and s1 and s2 both report `main`'s newest commit as applied.

## Part 3 — Ticket 3: the prod deploy run is red

> **Ticket.** "The run for the push to prod has been red since the branch was made, so nobody dares to promote. Staging looks fine. — alex"

### Where to look

Find the run on `prod` and the step that failed, then ask the router that refused:

```bash on:ctl
pr runs 6
pr log <the prod job's number>
```

```bash on:p1
tail -n 8 /var/log/netapply.log
```

```show
title: "A deploy credential's path"
text: Step through where the prod job's token comes from.
simplifies: "Each HTTP exchange is one dot."
simulate:
  - caption: "The secrets live in Gitea, under names. The workflow names, in each step's env:, which secret that step gets."
  - caption: "When the runner takes the job, Gitea sends each step what it named."
    send: [{path: [git, sw1, runner], label: "job + secrets", color: "#2b8a3e"}]
  - caption: "The step sends p1 whatever it got as Authorization: Bearer. p1 checks it against its own token and answers."
    send: [{path: [runner, sw1, p1], label: "POST /apply", color: "#e8590c"}, {path: [p1, sw1, runner], label: "answer", color: "#1c7ed6", at: 0.9}]
```

Then list what the repository holds, and read the prod job in the workflow on `main`:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
curl -sS -H "Authorization: token $T" http://git:3000/api/v1/repos/netops/routers/actions/secrets | jq -r '.[].name'
sed -n '/^  prod:/,$p' /root/routers/.gitea/workflows/deploy.yaml
```

**Predict.** The job log shows `***` wherever a secret appears. Would it show `***` for a step whose secret was empty?

**Task 3.** Make the run for a push to `prod` deploy to p1 and p2 again, then promote `main`, with the office prefix, to prod through the approval. Test it with **What prod applied** and **BGP routes on p1**.

**What the check confirms.** The last run of a push to `prod` is green, p1 and p2 report `prod`'s newest commit as applied, and p1 has `10.2.2.0/24` in BGP from p2.

## Summary

- A ticket reports what someone saw, not the cause. Start by reproducing the symptom and reading that person's own evidence.
- A pipeline has more parties than a router. Follow the work from one party to the next, and ask each one what it saw.
- Compare what the workflow says with what happened, using the records each party keeps.
- Each piece of state has a place where you can ask for it. Know which question goes to Gitea, which to a job's log and which to the router.
- You fixed each cause with the smallest change, as a pull request through the protected branches, so the fix was reviewed and tested like any other change.
- Confirm a fix twice: with the evidence of the person who filed the ticket, and on the network itself.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Symptom | what the person who filed the ticket saw, as opposed to its cause | Scenario |
| Reproduce | see the symptom yourself, and read the person's evidence, before changing anything | A method for a pipeline problem |
| Party | one of the parts a pipeline's work passes through, each with its own view of what happened | A method for a pipeline problem |
| State | what a party can tell you now, such as which runs and jobs exist | Where each piece of state lives |
| alex-bot | the small program on the Git server that reviews your pull requests | Scenario |
| Confirm | check the fix with the person's evidence and with the network | A method for a pipeline problem |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cicd-troubleshooting
```

## Security lens

- A job that waits forever isn't harmless: a required check that never reports blocks every merge, and teams under pressure then turn the requirement off. Fix the cause, and keep the rule.
- Registering an extra runner to unblock a queue hands netops' jobs, and their secrets, to another machine. Add runners on purpose, for the jobs they are meant to run.
- The workflow decides which secret each step gets, so a change to a workflow is a change to who holds a credential. Review it like one.
- `/var/log/netapply.log` on each router is an independent record of what the pipeline did. When a run and the router disagree, believe the router.

## Further consideration

1. Ticket 2 went unnoticed for a day because every run was green. Which post-check would have turned it red at once, and on which stage?
2. Ticket 1's job waited without a time limit. What would you want Gitea or the team to do with a job that no runner has taken after ten minutes?

## Reference

- [Gitea docs, Runner labels](https://docs.gitea.com/runner/labels/): how `runs-on` is matched to a runner's labels (Ticket 1)
- [Gitea docs, Runner registration](https://docs.gitea.com/runner/registration/): a runner's scope and labels (Ticket 1)
- [Gitea API, List an organization's runners](https://docs.gitea.com/api/): `GET /orgs/{org}/actions/runners` (Ticket 1)
- [Gitea docs, Secrets](https://docs.gitea.com/usage/actions/secrets): names, levels, `${{ secrets.NAME }}` (Ticket 3)
- [Gitea API, List an repo's actions secrets](https://docs.gitea.com/api/operations/repo-list-actions-secrets/): names without values (Ticket 3)
- [GitHub Docs, Workflow syntax for GitHub Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax): `jobs.<id>.runs-on`, `jobs.<id>.steps[*].if`, `steps[*].env`, `needs` (Tickets 1–3)
- [GitHub Docs, Using secrets in GitHub Actions](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-secrets): a secret that isn't set reads as an empty string (Ticket 3)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): required checks and approvals (Scenario)
- [RFC 9110, HTTP Semantics, §15.5.2 401 Unauthorized](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.5.2): what a 401 answer means (Ticket 3)
