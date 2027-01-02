# Runbook troubleshooting

## Introduction

**Where the module stands.** `rb-primer` told the module's story, and the module's labs built the team's
runbooks, their lint and a workflow that drains an edge router with guard rails (`rb-run-follow` through
`rb-run-compare`, then `rb-abort`).

**The problem this lab is about.** Runbooks and workflows are procedures, and procedures fail in their
own way: nothing in the network breaks by itself, yet the network ends up in a state nobody meant. The
evidence is in what the procedures recorded, their runs, logs, commits and command logs, and in what the
routers show. This lab gives you three tickets, each written by a colleague who describes only what they
saw, and asks you to find the cause, fix it through the team's usual pull request, and confirm it the way
the ticket's author would.

**Where this lab fits.** This is the last lab of the runbooks module in the IT operations area. It uses
everything the module built and teaches no new mechanism: the Concepts give a method for a process
ticket.

## Before you start

- [rb-primer](lab:rb-primer): what a runbook is, its parts, and the guard rails that turn one into automation.
- `rb-run-follow`, `rb-run-fix`, `rb-run-write`, `rb-run-automate`: the team's runbooks, the drain (Border Gateway Protocol (BGP) graceful shutdown and Open Shortest Path First (OSPF) max-metric) and why it moves traffic without dropping it, `rb-lint` and `rb-follow`, the edge-drain workflow with its inputs, dry run, approval and verify. This lab starts where that series ended.
- `cicd-pipe-runner`: runs, jobs, steps and their logs in Gitea Actions.

## Scenario

A week after you wrote `runbooks/edge-drain.md` and turned it into the edge-drain workflow, isp2, one of the shop's two Internet service providers (ISPs), worked on its circuit to edge2 overnight (change ticket ops/tracker #2). jo drained edge2 with the workflow before the work, and lee ran it again after isp2's all-clear.

In the morning isp2's network operations center (NOC) is on the phone, and three tickets are waiting, from priya, sam and lee. Each one describes what its author saw, never the cause. Find the cause from what the systems recorded, fix it through the team's usual path (a pull request that sam reviews), and confirm it the way the ticket's author would.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: your clone `/root/network`, the helper `pr`, your Gitea token in `~/.config/gitea/token`; sam's account and clone (`/home/sam/network`) for rb-follow | `eth1` `192.168.0.10/24` |
| `git` | Gitea with Gitea Actions on `http://git:3000/`, the runner (account `ci`) and the colleagues' bots | `eth1` `192.168.0.11/24` |
| `edge1`, `edge2` | FRRouting (FRR) 10.4, autonomous system (AS) 64500; eBGP to isp1 and isp2, iBGP to each other on their loopbacks `10.255.0.1`, `10.255.0.2` | `eth1` `.1`, `.2`; `edge1–isp1` `100.64.1.0/31`, `edge2–isp2` `100.64.2.0/31`, `edge1–edge2` `10.0.0.6/31` |
| `core1`, `core2` | FRR 10.4, OSPF area 0, the shop's local area networks (LANs) `198.51.100.0/26` and `198.51.100.64/26`; each follows a default route to the nearest edge | `eth1` `.3`, `.4`; `edge1–core1` `10.0.0.0/31`, `edge2–core2` `10.0.0.2/31`, `core1–core2` `10.0.0.4/31` |
| `isp1`, `isp2` | FRR 10.4, AS 64511 and AS 64512, peering with each other on `100.64.0.0/31`; their customers `203.0.113.0/24` and `192.0.2.0/24` | loopbacks `10.255.1.1`, `10.255.1.2` |
| `web1`, `web2` | the shop, nginx on `198.51.100.10` and `198.51.100.74` | `eth1` `.31`, `.32` |
| `cust1`, `cust2` | a customer of isp1 and of isp2, probing both web servers every second (ops-probe) | `203.0.113.10`, `192.0.2.10`; `eth1` `.41`, `.42` |
| `sw1` | the ops LAN `192.168.0.0/24` (management only, not routed) | |

You are Gitea user `you` (owner of netops and ops); sam, priya, jo and lee are your colleagues, played by a small program on git (pyite-bots). `main` of netops/network needs one approval and takes no direct push; sam approves a pull request when `rb-lint` passes on the runbooks it changes. Test password in `/root/gitea-login.txt`.

> **What's real here.** Gitea, its runner, Git, OpenSSH and FRR are the real programs, and every run, log line, commit and route you read came from them: the night's runs ran when the lab started. The colleagues are rules in `/etc/pyite-bots/rules.yaml` on git.

## Concepts for this lab

### A method for a process ticket

A process fault is a procedure that does something other than what its author believes: a check that checks the wrong thing, a step that depends on one person's machine. Nothing in the network is broken by itself; the network is in the state the procedure left it in. The method is the same as for a network fault, with the procedure's records as the evidence:

1. **Reproduce the symptom** with the person's own evidence: their run, their step.
2. **Read the records end to end, not just their color.** A run is a list of jobs, a job a list of steps, each with its log. A runbook is a list of commands. Read what each one printed and about what.
3. **Compare the record with the system.** The run says one thing; the router or the step's error says another. The disagreement points at the part of the procedure to read.
4. **Read the procedure and its history.** `git log -p FILE` shows who changed what, and when, in the repository's own words.
5. **Fix the procedure through the team's path**, then **confirm** with a fresh run of the procedure, not with the fix itself.

### What a green run says

A run's state comes from its jobs, and a job's from its steps: a run is green when no step exited with a non-zero code. That is all the color says. Whether the router changed is a question for what each step did, which its log says, and for the router. In edge-drain, the verify job is the one meant to tie the color to the router: the workflow's header says "a run is green only when the router ends in the state the action asks for". That promise holds only as far as the job's script holds it.

A green verify job says one thing for certain: its script exited 0. What the script asked, of which router, and what it was told are in the job's log, line by line, and in the script itself. So a run is evidence in two layers: the color, which is a summary, and the logs and inputs, which are the facts the summary was made from. When the summary and the network disagree, go down to the facts.

### What a runbook step needs that it doesn't say

A command in a runbook runs in someone's shell, on some machine, as some account. Everything it uses without saying so is a hidden precondition: an installed program, a file, an alias, an environment variable, a key, a clone, a host name in a Secure Shell (SSH) client configuration. On the author's machine every one of them is simply there, so the author never sees them; on anyone else's machine the step fails, often with an error that names the symptom (a missing file, a refused key) rather than the precondition.

`rb-follow` runs every step "as someone who has never seen it": as sam, in a fresh login shell on ctl (`runuser -l`), which starts with a clean environment and in the user's own home directory (runuser(1)). A shell finds the program a command names in one of three ways, and each can differ from one account to the next:

- a name with a `/` in it is a path: `/x/y` from the root, `x/y` from the current directory;
- `~` and `$HOME` at the start of a word are replaced with the home directory of whoever runs the command (bash(1), Tilde Expansion), so `~/x` is a different file for each person;
- a bare name with no `/` is looked up in the directories of that account's `PATH`, in order.

The first word of the failing line, and the account that ran it, tell you which of the three applies.

### When a workflow runs for a pull request

A check on a pull request is a workflow run, and a run exists only if something started it. For a `pull_request` event, Gitea decides that per workflow file, from several things at once (Gitea's `matchPullRequestEvent`):

- **Which copy of the workflow file.** Gitea reads the workflow files of the pull request's own head commit, not `main`'s. A change on `main` reaches an open pull request only once its branch has that change.
- **Which activity.** By default a workflow starts when a pull request is opened, updated (a push to its branch, `synchronize`) or reopened; `types:` can name others. A pull request that just sits there starts nothing.
- **Which target branch.** `branches:` (or `branches-ignore:`) under `pull_request` compares the branch the pull request goes into.
- **Which files.** `paths:` (or `paths-ignore:`) compares the pull request's changed files: every file that differs between its branch and the point where it left `main` (its merge base), not just the last push. With `paths`, one changed file that matches a pattern is enough to start the run; with `paths-ignore`, the run is skipped only when every changed file matches the list. One event can't have both (GitHub Docs, Workflow syntax). Patterns are globs: `*` matches any characters except `/`, `**` any characters including `/`.

Any one of these can stop a run, and the workflow file's history (`git log -p`) shows when each of them last changed and why.

A run that never starts leaves no trace on the pull request: no run in **Actions**, and no commit status, not even a failed one (Gitea posts a skipped status only for a check that `main`'s branch protection lists as required). A check that never started looks just like a check nobody asked for, so "no red check" is not the same as "checked".

### Where to ask

| Question | Where to ask |
|---|---|
| Which runs exist, their event, jobs and state | `pr runs N` on ctl, or **Actions** in Gitea |
| What a job printed | `pr log JOB` (the job's number from `pr runs`) |
| What main's file says, and who changed it | `git -C /root/network pull -q`, then `git log -p -- FILE` |
| What a router runs | `ssh edge2 'show running-config'`, and **Tests** |
| What isp2 sees from us | **isp2's paths to the shop** in **Tests** |
| What a step does as someone else | `runuser -l sam -c '<the step's command>'` |
| The open pull requests, and a pull request's checks and reviews | `pr list`, then `pr checks N` on ctl |

## Part 1 — Ticket 1: the run is green, isp2 says no

> **Ticket (ops/tracker #3).** "isp2's NOC called again: they still get our 198.51.100.0/24 from edge2 marked graceful-shutdown, so every isp2 customer comes in through isp1, as during the maintenance. lee says he put edge2 back with the edge-drain workflow after their all-clear, and his run is green, every job. Which is right, the run or isp2? Please put edge2 back in service, and make a green run mean what it says. — priya (shop owner)"

### Where to look

First the network, then the run. Ask isp2 (**isp2's paths to the shop**), edge2 and core2:

```bash on:ctl
ssh -n edge2 'show running-config' | grep -E 'graceful-shutdown|max-metric'
ssh core2 'show ip route 0.0.0.0/0'
```

`-n`: ssh reads no input, so the second line still runs when you paste both.

```show
title: "Records: isp2's view of a drained and an undrained edge2"
text: "What isp2 records for our /24 while edge2 is in service, and while edge2 runs BGP graceful shutdown (rb-run's trial). Compare this lab's isp2 with both."
simplifies: "Two isp2 outputs from the rb-run trial, trimmed to the paths; the timestamps are that run's."
scene: {type: terminal, host: "isp2", prompt: "isp2#", from: "rb-run trial on the Yoga, FRR 10.4.1, Dec 24 2026"}
simulate:
  - caption: "edge2 in service: two paths, the direct one from edge2 (100.64.2.1) is best on the shorter AS path."
    run:
      cmd: show bgp ipv4 unicast 198.51.100.0/24
      out: |
        Paths: (2 available, best #1, table default)
          64500
            100.64.2.1 from 100.64.2.1 (10.255.0.2)
              Origin IGP, metric 0, valid, external, best (AS Path)
          64511 64500
            100.64.0.0 from 100.64.0.0 (10.255.1.1)
              Origin IGP, valid, external
      hl: {"best (AS Path)": ok}
  - caption: "edge2 under graceful shutdown: its path carries the community graceful-shutdown and localpref 0, so the path through isp1 wins on local preference."
    run:
      cmd: show bgp ipv4 unicast 198.51.100.0/24
      out: |
        Paths: (2 available, best #1, table default)
          64511 64500
            100.64.0.0 from 100.64.0.0 (10.255.1.1)
              Origin IGP, valid, external, best (Local Pref)
          64500
            100.64.2.1 from 100.64.2.1 (10.255.0.2)
              Origin IGP, metric 0, localpref 0, valid, external
              Community: graceful-shutdown
      hl: {"Community: graceful-shutdown": warn, "best (Local Pref)": info}
```

Then lee's run, and every job of it, line by line:

```bash on:ctl
pr runs 8
pr log <the inputs job's number>
pr log <the run job's number>
pr log <the verify job's number>
```

```show
title: "Records: what ops/edge-verify.sh prints"
text: "The verify script's own report, from rb-run's trial as the runner's account: four lines, each about one router. Read this lab's verify job the same way, line by line, next to what the routers themselves say."
simplifies: "Two runs of the script from the rb-run trial, before the week's changes to it."
scene: {type: terminal, host: "git (ci)", prompt: "$", from: "rb-run trial on the Yoga (t6), Dec 24 2026"}
simulate:
  - caption: "After a drain of edge2: edge2's two drain lines are on, edge1 reaches isp2's customers through isp1, core2 leaves by core1."
    run:
      cmd: ops/edge-verify.sh edge2 drained
      out: |
        edge2: bgp graceful-shutdown on, ospf max-metric on
        edge1: best path to 192.0.2.0/24 via 100.64.1.0
        core2: default route via 10.0.0.4
        verify: edge2 is drained
      hl: {"edge2: bgp graceful-shutdown on": info, "core2: default route via 10.0.0.4": info}
  - caption: "After a restore of edge2: the lines are off, edge1 goes through edge2's loopback again, core2 leaves by edge2."
    run:
      cmd: ops/edge-verify.sh edge2 restored
      out: |
        edge2: bgp graceful-shutdown off, ospf max-metric off
        edge1: best path to 192.0.2.0/24 via 10.255.0.2
        core2: default route via 10.0.0.2
        verify: edge2 is restored
      hl: {"verify: edge2 is restored": ok}
```

Then read the scripts the verify job ran, on main, and their history:

```bash on:ctl
cd /root/network && git pull -q && git log --oneline -6
git log -p -3 -- ops/edge-verify.sh
sed -n '1,30p' ops/edge-verify.sh
```

`git log -p` prints each commit with its diff: lines starting `-` were removed, `+` added. `-3` keeps the last three commits; `-- FILE` keeps the commits that touched that file.

**Predict.** lee's run has four green jobs after `inputs`. Before you read their logs: which of them could have changed edge2, and which only read it?

**Task 1.** Make a green edge-drain run mean what it says for the edge it was run for, through a pull request into `main`, and put edge2 back in service with the workflow on change ticket #2. Test it with **Is edge2 drained?**, **isp2's paths to the shop** and **Pipeline runs**.

To start the workflow from ctl rather than the **Run workflow** button in Gitea's **Actions** tab:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST \
  http://git:3000/api/v1/repos/netops/network/actions/workflows/edge-drain.yaml/dispatches \
  -d '{"ref": "main", "inputs": {"edge": "edge2", "action": "restore", "dry_run": "false", "ticket": "2"}}'
```

`POST .../actions/workflows/<file>/dispatches` is the application programming interface (API) form of **Run workflow**: `ref` is the branch whose workflow file runs, `inputs` the four values the form asks for, each a string. A real run (`dry_run` `false`) waits in its `approval` job for the label `approved` on the ticket, set by someone other than you.

**What the checks confirm.** edge2's running configuration has neither drain line; isp2's best path to `198.51.100.0/24` is the direct one from edge2; main's verify script, run for edge2, reports on the routers that run is about; and an edge-drain run that restored edge2 on ticket 2, started from `main` after your fix, ended green with its verify job green too.

## Part 2 — Ticket 2: the runbook stops at step 1 on ctl

> **Ticket (ops/tracker #4).** "jo wanted to practice runbooks/edge-drain.md on ctl before the next maintenance, and it stops at step 1 with "No such file or directory". I don't get it: I run that runbook on my laptop every time and it works for me, every step. Can you make it work on ctl, for anyone on the team? I'm out until Monday. — sam"

### Where to look

Reproduce it with step 1 as written, as you and as sam. Step 1 only reads edge1's table: it changes nothing.

```bash on:ctl
cd /root/network && git pull -q && sed -n '/^### 1\./,/^### 2\./p' runbooks/edge-drain.md
```

Copy the ```` ```sh ```` line of step 1 and run it twice, once as you and once in sam's own fresh login shell:

```bash on:ctl
<the step's command>
runuser -l sam -c '<the step's command>'
```

`runuser -l sam -c CMD` runs CMD as sam (`-l`: a login shell, with a clean environment, sam's own `HOME`, `PATH` and `USER`, starting in his home directory), which is what `rb-follow` does for every step.

```show
title: "Records: how rb-follow reports a step"
text: "rb-follow's report on another runbook, from rb-run's trial: one line per step, and at the first step whose command fails or whose output lacks an expected line, what it printed. A /follow comment on a pull request gets this report from sam."
simplifies: "The report on runbooks/isp-prefix-missing.md before its fix, in the rb-run trial, with step 3's long line cut at …; this lab's runbook differs."
scene: {type: terminal, host: "ctl (as sam)", prompt: "#", from: "rb-run trial on the Yoga (t8), Dec 24 2026"}
simulate:
  - caption: "Each step runs as sam in a fresh login shell; its output is compared with the step's expected output, line by line."
    run:
      cmd: rb-follow --ref ce860192a6 runbooks/isp-prefix-missing.md
      out: |
        rb-follow: runbooks/isp-prefix-missing.md at ce860192a6, 5 steps, as sam in a fresh login shell
        step 1. Is the BGP session to the ISP up?: ok
        step 2. What do we send to the ISP?: ok
      hl: {"as sam in a fresh login shell": info}
  - caption: "A step stops the follower: here because the output lacked an expected line. A command that exits non-zero stops it too, with its exit code and what it printed."
    run:
      cmd: ""
      out: |
        step 3. Does the outbound prefix list permit our prefix?: STUCK: the output lacks the …
          it printed:
            % Can't find specified prefix-list
        REACHED VERIFY: no
      hl: {"STUCK": warn}
```

Then ask what the step's command needs, and what the repository has:

```bash on:ctl
git -C /root/network log --stat -5 -- runbooks/edge-drain.md
git -C /root/network ls-files
```

`git log --stat` lists, per commit, the files it changed and how many lines; `-- FILE` keeps the commits that touched that file. `git ls-files` lists every file the repository tracks: what every clone, on every machine, is guaranteed to have.

**Predict.** sam says every step works on his laptop; on ctl step 1 fails for jo. Before you read the error closely: name three things that can differ between two people's shells running the same line. Which of them would give "No such file or directory", and which would give a different error?

**Task 2.** Make every step of `runbooks/edge-drain.md` on `main` run on ctl for anyone on the team, as written, through a pull request, with nothing installed by hand on ctl: what a step runs must come with every clone of the repository. Keep the steps' one-line checks of edge1's best path. Test it with step 1 as you and with `runuser -l sam -c`. (A `/follow runbooks/edge-drain.md` comment on your pull request makes sam follow every step, the drain included: it drains edge2 for real and puts it back at steps 6 and 7.)

**What the check confirms.** Every best-path command of main's `runbooks/edge-drain.md` runs on ctl with exit code 0, as sam and as you, each in a fresh login shell, and the program it runs is the one in that person's own clone of the repository.

## Part 3 — Ticket 3: no lint check on a runbook change

> **Ticket (ops/tracker #5).** "My pull request to runbooks/edge-drain.md (isp2's NOC number) has sam's approval, but it shows no runbook-lint check at all, not even a failed one. Our rule is that every runbook change is linted before it is merged, so I haven't merged it. Can you make the lint run on every runbook change again? — lee (on call)"

### Where to look

First lee's pull request, as Gitea records it:

```bash on:ctl
pr list
pr checks <lee's pull request's number>
pr runs 8
```

`pr list` prints each open pull request with its number, author and branch (`branch -> main`). `pr checks N` prints the commit statuses on the pull request's head commit, one per check (`check <context>: <state>`), then each review with the commit it was given on. `pr runs 8` lists the last eight Actions runs: is any of them for lee's branch?

Then what the pull request changes, and what decides whether the lint starts:

```bash on:ctl
cd /root/network && git pull -q && git fetch -q origin
git diff --stat origin/main...origin/<lee's branch>
sed -n '1,12p' .gitea/workflows/runbook-lint.yaml
git log -p -- .gitea/workflows/runbook-lint.yaml
```

`git diff --stat A...B` (three dots) lists the files that changed on B since it left A, their merge base: the same set of files the workflow's filter is compared with. The `sed` prints the workflow's first lines, its `on:` block among them. `git log -p -- FILE` prints every commit that changed the file, newest first, each with its diff.

```show
title: "Records: lee's pull request before and after"
text: "What Gitea records for lee's pull request in this lab: the files it changes, its checks while no lint run starts for it, and its checks and runs once a run has started. Read your own pull request list the same way: a check that never started shows as nothing at all."
simplifies: "Outputs from one run of this lab, the first two at its start and the last two once all three tickets were solved; pr runs is cut to the run for lee's branch, its title cut at …."
scene: {type: terminal, host: "ctl", prompt: "#", from: "rb-troubleshooting capture on the Mac, dispatch-logs 20261225-132911-rev-itops, Dec 25 2026"}
simulate:
  - caption: "lee's branch against main, from their merge base: one changed file, the runbook. This is the set of files Gitea compares with a workflow's on: block."
    run:
      cmd: git diff --stat origin/main...origin/edge-drain-isp2-noc
      out: |
         runbooks/edge-drain.md | 2 +-
         1 file changed, 1 insertion(+), 1 deletion(-)
      hl: {"runbooks/edge-drain.md": info}
  - caption: "At the lab's start: the pull request's head commit has no commit status at all. Not a failed lint, not a pending one: nothing started."
    run:
      cmd: pr checks 2
      out: |
        pull request #2, head f13b93e5c6:
      hl: {"head f13b93e5c6:": warn}
  - caption: "After the fix reached lee's branch: a new head commit, a runbook-lint check on it, and sam's approval given on that same commit."
    run:
      cmd: pr checks 2
      out: |
        pull request #2, head 233db5b301:
          check  runbook-lint / lint (pull_request): success (Successful in 0s)
          review sam: APPROVED on 233db5b301
      hl: {"runbook-lint / lint (pull_request): success": ok}
  - caption: "The run behind that check: a pull_request event for the merge commit on lee's branch, with its one lint job."
    run:
      cmd: pr runs 3
      out: |
        run 5: pull_request , 233db5b301 Merge remote-tracking branch …: completed success
            job 17 lint: completed success
      hl: {"pull_request": info}
```

**Predict.** sam's rule says every runbook change is linted, and it was, until some point. Before you read anything: which of the four things in **When a workflow runs for a pull request** could have changed since then without anyone noticing, and which record would show each change?

**Task 3.** Make the runbook-lint workflow on `main` start for every pull request that changes a runbook, through a pull request (sam reviews; `main` takes no direct push). Then show that a runbook-only change is linted again: bring `main` into lee's branch and push it, which updates his pull request (`git switch -C <lee's branch> origin/<lee's branch>`, `git merge origin/main`, `git push origin <lee's branch>`), and read `pr checks` on it. If no runbook-lint check shows up within about two minutes, close and reopen the pull request (in Gitea, or `PATCH .../pulls/N` with `{"state": "closed"}`, then `{"state": "open"}`) and look again.

**What happened.** Before the fix, lee's pull request had a review from sam and no check at all, and `pr runs` had no run for his branch. After the fix, once his branch carries `main`'s workflow, `pr checks` on it lists a check whose name starts with runbook-lint, on the new head commit.

**What the checks confirm.** Main's runbook-lint workflow, read as Gitea's filter rules read it, starts for a pull request whose only change is `runbooks/edge-drain.md`; and a pull request that changes only files under `runbooks/` got a runbook-lint commit status after main's workflow last changed.

## Summary

- A process fault is a procedure that does something other than what its author believes; the network is in the state the procedure left it in.
- Work through it as you would a network fault: reproduce the symptom, read the records, compare them with the system, read the procedure and its history, then fix it through the team's path and confirm with a fresh run.
- A run's color is a summary of exit codes; the logs, the inputs and the routers are the facts behind it, and when they disagree you go down to the facts.
- A command uses things it doesn't name, and they stay invisible to its author until another account or machine runs it.
- A check on a pull request exists only if a run was started for it, so what started the run is part of the evidence.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Process fault | a procedure that does something other than what its author believes | A method for a process ticket |
| Record | what a system wrote down as it worked: a log, a run, a commit, a configuration | A method for a process ticket |
| Run | a list of jobs, each a list of steps with its own log | A method for a process ticket |
| Exit code | the number a step ends with; any value but 0 fails the step and its job | What a green run says |
| Verify job | the job meant to tie a run's color to the router's state | What a green run says |
| Hidden precondition | something a command uses without saying so | What a runbook step needs that it doesn't say |
| Check | a workflow run on a pull request, whose result is shown there | When a workflow runs for a pull request |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check rb-troubleshooting
```

## Security lens

- A check in a workflow is a control: people act on its color. Review what a check reads as carefully as the change it guards, and test it against a state you know is wrong.
- Every command a runbook or a workflow runs on the routers is code with the routers' access. Keep it in the repository, reviewed like any change, and know exactly what each step calls.
- A check that doesn't start leaves no record at all, so its absence looks like success. When a rule says every change is checked, look for the check on each change, not for a red one.
- Every run, comment and commit here is a record with an author and a time; the routers' running configuration is the final record. When they disagree, believe the router and find out why the record is wrong.

## Further consideration

1. How would you test a workflow's own checks, before the night you need them?
2. edge-drain's dry run is the default. What should the color of a dry run tell the person who started it?
3. What would make the team notice that a runbook depends on something outside the repository before an on-call engineer does, at night?
4. Should the edge-drain workflow refuse to run for a ticket that has no maintenance window, or is that the approval's job?
5. How would the team notice that a check stopped running on the changes it is meant for? What could make its absence visible?

## Reference

- [RFC 8326, Graceful BGP Session Shutdown](https://www.rfc-editor.org/rfc/rfc8326.html): the GRACEFUL_SHUTDOWN community and the receiver lowering local preference (Part 1)
- [RFC 6987, OSPF Stub Router Advertisement](https://www.rfc-editor.org/rfc/rfc6987.html): max-metric (Part 1)
- [GitHub Docs, Events that trigger workflows](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows): `workflow_dispatch` inputs are strings (Part 1)
- [Gitea docs, Actions FAQ](https://docs.gitea.com/usage/actions/faq): the events Gitea Actions supports, `workflow_dispatch` among them (Part 1)
- [runuser(1)](https://man7.org/linux/man-pages/man1/runuser.1.html): `-l` starts a login shell with a clean environment in the user's home directory (Part 2)
- [bash(1) manual page, Tilde Expansion (man7.org)](https://man7.org/linux/man-pages/man1/bash.1.html): a bare `~` is replaced with the value of `HOME` (the home directory of the user running the shell when `HOME` is unset); `~name` with that login name's home directory (Part 2)
- [GitHub Docs, Workflow syntax for GitHub Actions](https://docs.github.com/en/actions/writing-workflows/workflow-syntax-for-github-actions): `on.pull_request` `paths` (at least one matching file runs the workflow) and `paths-ignore` (skipped only when every path matches; any path that doesn't match runs it), `paths` and `paths-ignore` not both on one event, `*` and `**` in patterns (Part 3)
- [Gitea source, modules/actions/workflows.go at v28.5.0](https://raw.githubusercontent.com/go-gitea/gitea/v28.5.0/modules/actions/workflows.go): `matchPullRequestEvent` starts a workflow by default for pull requests opened, reopened and synchronized (updated), and compares `paths` and `paths-ignore` with the files changed since the pull request's merge base (Part 3)
- [Gitea source, services/actions/notifier_helper.go at v28.5.0](https://raw.githubusercontent.com/go-gitea/gitea/v28.5.0/services/actions/notifier_helper.go): for a pull request, the workflows are read from the commit at the pull request's head; a filtered-out workflow gets a skipped commit status only when its check is required by branch protection, otherwise nothing is posted (Part 3)
