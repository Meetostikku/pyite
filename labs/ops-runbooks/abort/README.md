# When automation stops halfway

## Introduction

**Where the module stands.** `rb-primer` told the module's story, and the `rb-run` series took one
runbook from the page to a workflow: the drain of an edge router before its Internet Service Provider
(ISP) works on the circuit, automated with guard rails in `rb-run-automate` and measured in
`rb-run-compare`.

**The problem this lab is about.** A change made in steps can stop between any two of them: a command
refused, a session that times out, a runner restarted, a person who presses Cancel. The router is then in a
state the runbook never describes, and a workflow built for the good day has no way back from it. This lab
is about that state: how to find out what was really done, how to return to a state you know, and how to
make the automation safe to run again. It also asks what two drains at once would do to a shop with only
two edges.

**Where the ideas came from.** This lab's fixes, a rollback, a rerun that changes nothing and a
refusal to drain the last edge, answer a kind of failure the module has met before: `rb-primer` tells the
story of an automated decommission that stopped halfway and was restarted, and the Concepts recall it.
How Gitea Actions got its lock, and where the idea of one comes from, is in `rb-reading-safety`.

**Where this lab fits.** This lab comes after the `rb-run` series and starts from the workflow exactly as
`rb-run-automate` left it. The module closes with `rb-troubleshooting`, three tickets in the runbooks and
the workflows.

## Before you start

- [rb-primer](lab:rb-primer): what a runbook is, and the guard rails that turn a runbook into automation.
- `rb-run-write` and `rb-run-automate`: the drain (Border Gateway Protocol (BGP) graceful shutdown, then Open Shortest Path First (OSPF) max-metric) and its runbook `runbooks/edge-drain.md`, and the edge-drain workflow with its inputs check, plan on the ticket, approval, run and verify. This lab starts with that workflow on `main`, exactly as `rb-run-automate` left it.
- `cicd-pipe-runner`: runs, jobs, steps and their logs in Gitea Actions.

## Scenario

It is the evening of isp2's maintenance on the edge2 circuit (change ticket ops/tracker #2). jo started the edge-drain workflow for edge2, as a real run, and sam's bot approved its plan on the ticket. The run went red in its `run` job, `verify` never ran, and jo had to leave. Their note on the ticket asks you to find out where it stopped, put edge2 back into a state you know, and write down what you found.

isp2 starts at 02:00, so after that the drain has to work. And lee has just filed ticket #3: isp1 wants to work on the edge1 circuit too.

You will read what the run, the workflow's own command log and the routers recorded, put edge2 back by hand with the runbook's Rollback, then change the workflow and its script through pull requests (`main` is protected: one approval, which sam's bot gives when the runbook lint passes) so that a drain that fails halfway puts the router back by itself, a drain run twice is harmless, and the workflow refuses to drain the last edge the shop has.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: your clone `/root/network`, the helper `pr`, your Gitea token in `~/.config/gitea/token`, Secure Shell (SSH) to the routers as `netops` | `eth1` `192.168.0.10/24` |
| `git` | Gitea 28.5 with Gitea Actions on `http://git:3000/`, its runner (label `pyite`, account `ci`), the workflow's command log `/var/log/pyite/workflow-commands.jsonl`, the colleagues' bots | `eth1` `192.168.0.11/24` |
| `edge1`, `edge2` | FRRouting (FRR) 10.4, autonomous system (AS) 64500; external BGP (eBGP) to isp1 and isp2, internal BGP (iBGP) to each other on their loopbacks `10.255.0.1`, `10.255.0.2` | `eth1` `.1`, `.2`; `edge1–isp1` `100.64.1.0/31`, `edge2–isp2` `100.64.2.0/31`, `edge1–edge2` `10.0.0.6/31` |
| `core1`, `core2` | FRR 10.4, OSPF area 0, the shop's local area networks (LANs) `198.51.100.0/26` and `198.51.100.64/26`; each follows a default route to the nearest edge | `eth1` `.3`, `.4`; `edge1–core1` `10.0.0.0/31`, `edge2–core2` `10.0.0.2/31`, `core1–core2` `10.0.0.4/31` |
| `isp1`, `isp2` | FRR 10.4, AS 64511 and AS 64512, peering with each other on `100.64.0.0/31`; their customers `203.0.113.0/24` and `192.0.2.0/24` | loopbacks `10.255.1.1`, `10.255.1.2` |
| `web1`, `web2` | the shop, nginx on `198.51.100.10` and `198.51.100.74` | `eth1` `.31`, `.32` |
| `cust1`, `cust2` | a customer of isp1 and of isp2, probing both web servers every second (ops-probe) | `203.0.113.10`, `192.0.2.10`; `eth1` `.41`, `.42` |
| `sw1` | the ops LAN `192.168.0.0/24` (management only, not routed) | |

You are Gitea user `you` (owner of netops and ops); sam, priya, jo and lee are your colleagues, played by a small program on git (pyite-bots). Test password in `/root/gitea-login.txt`.

> **What's real here.** Gitea, its runner, Git, OpenSSH and FRR are the real programs. jo's run really ran when the lab started, and every log line, command and route you read came from them. The colleagues are rules in `/etc/pyite-bots/rules.yaml` on git.

## Concepts for this lab

### A change is a sequence, and a sequence can stop anywhere

A drain is two changes on one router, in an order that matters: first BGP graceful shutdown, so that the shop's prefix leaves edge2 marked with the GRACEFUL_SHUTDOWN community and both isp2 and edge1 prefer other paths; then, once edge1 has moved, OSPF max-metric and a worse default route, so that the cores stop sending traffic through edge2. Each half is one SSH session to edge2, one `configure terminal` block (Request for Comments (RFC) 8326 for the BGP half, RFC 6987 for the OSPF half).

Anything that runs in steps can stop between two of them: a command refused, an SSH session that times out, a runner restarted, a person who presses **Cancel**. When it stops, the router is in neither the state before nor the state after, but in one the runbook never describes. Three things decide how bad that is:

| Question | Why it matters |
|---|---|
| Does the stop show? | A step that fails but exits 0 lets the next step run on top of a half-done change. A step that exits non-zero stops the job, and later jobs that `needs:` it don't start. |
| Can you tell what was done? | Only the records can: the job's log, a command log, and in the end the router's own running configuration. |
| Is there a known way back from any state? | A rollback that works only from the "fully drained" state is no use halfway. |

### Where the truth is: three records

When a run stops halfway, read three records and believe the last one:

1. **The job's log in Gitea** (`pr runs`, `pr log JOB`): each step's commands and what they printed, and the line where it stopped.
2. **The workflow's command log**, `/var/log/pyite/workflow-commands.jsonl` on git: `ops/lib.sh` appends one JavaScript Object Notation (JSON) line per command it sends, with the command, its exit code `rc` and the time. It is written by the script itself, so it says what was sent even if a job's log is lost.
3. **The router**: `show running-config` on edge2, edge1's best path to isp2's customers, core2's default route. The logs say what was sent; the router says what took effect.

### FRR: the first refused line ends the block

The runbook's commands reach edge2 as one SSH session whose login shell is FRR's `vtysh`, which runs the text as a list of lines. FRR's own code runs them in order and stops at the first line it refuses: `vtysh` "exit(1)" when a line returns anything but success or a warning (`vtysh/vtysh_main.c`, FRR 10.4). Lines before the refused one have taken effect; lines after it never run. And `ssh` returns the remote command's exit code, so `ops/edge-drain.sh`'s `run ssh … || exit 1` stops the script there.

### Rollback: put it back from wherever it stopped

A **rollback** is the set of commands that bring the system back to the known state it was in before the change. The runbook already has one: steps 6 and 7, OSPF first, then BGP. What makes it usable halfway is that each of its commands is safe in any state: `no max-metric router-lsa administrative` on a router without max-metric changes nothing, and so does `no bgp graceful-shutdown` without graceful shutdown. That property has a name.

### Idempotent: once or twice, the same result

"An operation is idempotent if the result of performing it once is exactly the same as the result of performing it repeatedly without any intervening actions" (Ansible's glossary). Configuration commands that *set* a value are idempotent: `bgp graceful-shutdown` on a router that has it already leaves it as it is. Commands that *add to* or *toggle* something are not (append a line to a file, increment a counter).

It matters most when automation stops halfway. If the drain is idempotent, the answer to "did it stop before or after step 2?" doesn't change what you do next: run the drain again, or run the rollback, and either ends in a known state. Google's Site Reliability Engineering (SRE) book tells of a decommission workflow that sent almost every machine in its edge sites to be wiped; afterward the team made the workflow idempotent and put "more sanity checks" into its automation (Site Reliability Engineering, chapter 7, "Automation: Enabling Failure at Scale").

### if: failure(): a step for when an earlier one failed

In Gitea Actions, as in GitHub Actions, a step runs only if every step before it succeeded: "A default status check of `success()` is applied unless you include one of these functions" (GitHub Docs, Expressions). The status functions change that:

| Function | True when |
|---|---|
| `success()` | all earlier steps succeeded (the default) |
| `failure()` | "any previous step of a job fails"; for a job, any job it `needs` (directly or not) failed |
| `always()` | always, even when the run was canceled |
| `cancelled()` | the run was canceled |

So a last step with `if: ${{ failure() && inputs.action == 'drain' }}` runs only when the drain failed, and only for a drain. The job stays red: a rollback step that succeeds doesn't turn a failed drain into a success, and it shouldn't. The color says "the change didn't happen"; the rollback makes sure the network says the same.

### Preconditions: refuse before the first change

A **precondition** is a fact that must be true before a change may start; the runbook writes them under **Preconditions**, and the automation checks them as code. Copperleaf has two edges. Draining one is routine; draining the second while the first is drained leaves no edge in full service, and if isp1's and isp2's maintenance windows then overlap, the shop has no way to the Internet at all.

The check belongs where nothing has happened yet: in `ops/edge-drain.sh` before the first command, and so in the plan, before anyone is asked to approve. If the other edge can't be asked at all, refuse too: no answer is not a yes.

### Two drains at once

A precondition is read at one moment and the change happens a moment later. Two runs that start together (edge1 for isp1's ticket, edge2 for isp2's) could each find the other edge in service and both go ahead.

GitHub Actions' answer is a **concurrency group**: "there can be at most one running job or workflow in a concurrency group at any time" (GitHub Docs, Control workflow concurrency); a run that arrives meanwhile waits, pending.

With `cancel-in-progress: true` the new run would cancel the one in progress instead, which is the wrong choice for a drain: a drain stopped halfway is exactly this lab's problem. Gitea 28.5, the version in this lab, has the same syntax, since pull request #32751 of October 2025 (`rb-reading-safety` has the story): in a trial on this lab's Gitea, the second of two runs in one group stayed `pending` until the first had ended (Part 3).

Waiting is only half of it. The run that waited must still check its precondition when its turn comes, not before: then it sees what the first run did. That is why the precondition is in the script, which runs when the job runs.

### Why the plan step fails

The plan step runs `ops/edge-drain.sh … --dry-run | tee plan.txt`. A pipeline's exit status is its last command's, `tee`'s, "unless the pipefail option is enabled" (Bash Reference Manual, Pipelines), so the step sets `set -o pipefail` first, as you wrote it in rb-run-automate. That is what makes a dry run that the script refuses fail the plan job, before anything is posted for approval.

## Part 1 — Half drained: what is really on edge2

### The idea

jo's run is red, and jo's note says only where it went red: the `run` job. Before you change anything, find out what the run did change. A rollback typed on a guess can be as wrong as the half-done drain. The two halves of the drain are two blocks of commands in `ops/edge-drain.sh`, and the script sends them one after the other, waiting in between for edge1 to move:

```show
title: "The drain as ops/edge-drain.sh sends it, after jo's change"
text: "The two halves of a drain of edge2, in the order the script sends them, and what each one moves."
simplifies: "The commands only; between the two halves the script waits until edge1 reaches isp2's customers through isp1."
scene:
  type: table
  from: "configs/git.sh: ops/edge-drain.sh in netops/network with jo's commit of 2026-12-21"
tables:
  "edge-drain.sh edge2 drain":
    columns: [half, "sent to edge2", "what it moves"]
    rows:
      - [BGP, "bgp graceful-shutdown", "isp2 and edge1 avoid edge2"]
      - [wait, "(reads edge1 only)", "nothing"]
      - [OSPF, "metric 16777215, max-metric", "the cores' way out"]
simulate:
  - caption: "The BGP half: one session, one line that matters. After it, edge2's routes carry the GRACEFUL_SHUTDOWN community."
    mark: {"edge-drain.sh edge2 drain": {BGP: info}}
  - caption: "The wait: the script asks edge1 until it uses isp1 for isp2's customers. It changes nothing."
    mark: {"edge-drain.sh edge2 drain": {BGP: muted, wait: info}}
  - caption: "The OSPF half, as jo changed it: the default route's metric is now the first line, at 16777215."
    mark: {"edge-drain.sh edge2 drain": {wait: muted, OSPF: warn}}
```

The metric jo chose, 16777215, is 0xffffff. RFC 2328, where every route is described in a link-state advertisement (LSA), gives that value a name, LSInfinity: "The metric value indicating that the destination described by an LSA is unreachable". It isn't the largest cost, it means "no route".

The RFC behind max-metric keeps the two apart on purpose: RFC 6987 added a separate constant for max-metric's 0xffff, MaxLinkMetric, "to eliminate any confusion about the interpretation of LSInfinity" ([RFC 6987 Appendix A](https://www.rfc-editor.org/rfc/rfc6987.html)). RFC 6987 replaced RFC 3137, the stub-router document of June 2001 (`rb-run-write` has the story).

FRR 10.4 doesn't take it for a default route: its command is `default-information originate [{always|metric (0-16777214)|…}]` (`ospfd/ospf_vty.c`). The drain worked with metric 1000, as `runbooks/edge-drain.md` still says.

**Predict.** The OSPF block is one SSH session to edge2, and its first configuration line is refused. Is `max-metric router-lsa administrative`, the line after it, on edge2 now? What do edge1's best path to `192.0.2.0/24` and core2's default route say about it?

**Task 1.** Find out what jo's run left on edge2, put edge2 back in service with the runbook's Rollback, and write what you found on the ticket.

First the records, on ctl: the run and its jobs, then the log of its `run` job (the job's number is in `pr runs`):

```bash on:ctl
pr runs 1
pr log <the run job's number>
```

Then the workflow's own command log, on git. Each line is one command `ops/lib.sh` sent, with its exit code (`rc`):

```bash on:git
tail -n 4 /var/log/pyite/workflow-commands.jsonl
```

Then the routers, which have the last word. From ctl:

```bash on:ctl
ssh -n edge2 'show running-config' | grep -E 'graceful-shutdown|max-metric|default-information'
ssh -n edge1 'show bgp ipv4 unicast 192.0.2.0/24'
ssh -n core2 'show ip route 0.0.0.0/0'
```

| Command | What it answers |
|---|---|
| `pr runs 1` | the newest run: its title (`drain edge2, ticket 2, dry run false`), and each job's state |
| `pr log JOB` | everything the job printed, step by step: the commands, FRR's answers, the last line before it stopped |
| `tail -n 4 …workflow-commands.jsonl` | the last commands the workflow sent, each with `rc`, as the script itself recorded them |
| `ssh -n edge2 'show running-config' \| grep …` | which drain lines edge2 has now (`-n`: ssh reads no input, so a pasted block isn't swallowed) |
| `show bgp ipv4 unicast 192.0.2.0/24` on edge1 | the BGP half took effect when edge1's best path to isp2's customers is via isp1, `100.64.1.0` |
| `show ip route 0.0.0.0/0` on core2 | the OSPF half took effect when core2's default goes via core1, `10.0.0.4` |

Now put edge2 back with the runbook's Rollback, steps 6 and 7 of `runbooks/edge-drain.md`, in that order (OSPF, then BGP):

```bash on:ctl
ssh -n edge2 'configure terminal
router ospf
 no max-metric router-lsa administrative
 default-information originate always'
ssh -n edge2 'configure terminal
router bgp 64500
 no bgp graceful-shutdown'
```

| Line | What it does |
|---|---|
| `no max-metric router-lsa administrative` | edge2's links back at their own cost; nothing to do if max-metric isn't set |
| `default-information originate always` | the default route offered at its normal metric (1) |
| `no bgp graceful-shutdown` | edge2's routes leave without the GRACEFUL_SHUTDOWN community, so isp2 and edge1 prefer it again |

Last, the record for the team: in Gitea, open **ops/tracker** → issue **#2**, and comment what edge2 had (the BGP half, the OSPF half), which line FRR refused, and what you did.

### What happened

From a run of this lab (Dec 25, 2026, on the Windows test machine), `pr runs 1` at the start:

```text
run 1: workflow_dispatch main, 12469ce078 drain edge2, ticket 2, dry run false: completed failure
    job 1 inputs: completed success
    job 2 plan: completed success
    job 3 approval: completed success
    job 4 run: completed failure
    job 5 verify: completed skipped
```

`pr log 4`, the `run` job, cut to what its drain step printed. The first block went through; FRR answered the second with one line, and the step ended:

```text
+ ssh edge2 configure terminal
router bgp 64500
 bgp graceful-shutdown
waiting until edge1 reaches 192.0.2.0/24 through its own ISP (100.64.1.0)
+ ssh edge2 configure terminal
router ospf
 default-information originate always metric 16777215
 max-metric router-lsa administrative
% Unknown command:  default-information originate always metric 16777215
##[error]Process completed with exit code 1.
```

The workflow's command log on git says the same in its own words, one line per block, with each block's exit code:

```text
{"t":1798234548.819,"cmd":"ssh edge2 configure terminal\nrouter bgp 64500\n bgp graceful-shutdown","rc":0,"by":"workflow"}
{"t":1798234550.181,"cmd":"ssh edge2 configure terminal\nrouter ospf\n default-information originate always metric 16777215\n max-metric router-lsa administrative","rc":1,"by":"workflow"}
```

And the routers. edge2 has the BGP line and none of the OSPF half (the default route is still at its normal metric):

```text
 bgp graceful-shutdown
 default-information originate always
```

edge1 reaches isp2's customers through isp1, so the BGP half took effect:

```text
  64511 64512
    100.64.1.0 from 100.64.1.0 (10.255.1.1)
      Origin IGP, valid, external, best (First path received)
```

core2 still leaves by edge2 (`10.0.0.2`), so the OSPF half didn't:

```text
Routing entry for 0.0.0.0/0
  Known via "ospf", distance 110, metric 1, best
  * 10.0.0.2, via eth2, weight 1
```

isp2 keeps edge2's path, with the community and local preference 0, and prefers the one through isp1:

```text
  64511 64500
    100.64.0.0 from 100.64.0.0 (10.255.1.1)
      Origin IGP, valid, external, best (Local Pref)
  64500
    100.64.2.1 from 100.64.2.1 (10.255.0.2)
      Origin IGP, metric 0, localpref 0, valid, external
      Community: graceful-shutdown
```

The Predict: no, `max-metric` isn't there. The refused line was the block's first configuration line, and `vtysh` stops at the first line it refuses, so nothing after it ran. edge1's path (via isp1) says the BGP half took effect; core2's default (via edge2) says the OSPF half didn't. edge2 is half drained: the Internet comes in by edge1, while the shop's outgoing traffic from core2 still leaves by edge2.

Both Rollback steps, typed in the same run, answered with exit code 0, the first one on a router that had no max-metric to remove: each command sets a state, so it is safe in any state. Afterward isp2 preferred edge2's path again:

```text
  64500
    100.64.2.1 from 100.64.2.1 (10.255.0.2)
      Origin IGP, metric 0, valid, external, best (AS Path)
  64511 64500
    100.64.0.0 from 100.64.0.0 (10.255.1.1)
      Origin IGP, valid, external
```

```quiz
question: "jo's run stopped at the OSPF block's first line. Why is the right first move to read edge2's configuration rather than to run the drain again?"
choices:
  - text: "Because the drain would be refused again at the same line, and the logs alone can't tell you whether anything after the refused line took effect"
    correct: true
    why: "The run log shows where the script stopped; only edge2 shows what took effect. With jo's metric still in the script, a rerun stops at the same line."
  - text: "Because running the drain twice would add a second graceful-shutdown line"
    why: "Configuration commands that set a value are idempotent: a second bgp graceful-shutdown changes nothing. The problem is that the rerun fails the same way."
  - text: "Because the runner would refuse a second run for the same ticket"
    why: "Nothing in the workflow refuses a second run for a ticket; a new plan just needs a new approval."
```

```quiz
question: "edge2 has bgp graceful-shutdown and no max-metric. What does that do to the shop's traffic while it lasts?"
choices:
  - text: "Traffic from the Internet to the shop avoids edge2, but core2 still sends outgoing traffic to edge2, which forwards it to isp2"
    correct: true
    why: "Graceful shutdown moves the BGP paths (isp2 and edge1 prefer others); the OSPF half, which moves the cores' default route, never ran. Nothing is down, but the drain isn't one."
  - text: "All traffic avoids edge2: graceful shutdown is the whole drain"
    why: "Graceful shutdown only lowers the preference of edge2's BGP paths. core2 follows OSPF's default route, which still points at edge2."
  - text: "The shop is unreachable from isp2's customers"
    why: "isp2 still has the path through isp1, and the one from edge2 with the community; it prefers the first. The shop answers, by the longer way."
```

## Part 2 — Roll back by itself, and a rerun that changes nothing

### The idea

You put edge2 back by hand because nobody else could: the workflow stops at the first failed step and leaves the router as it is. That is the default in Gitea Actions, as in GitHub Actions: every step has an implicit `if: success()`. A rollback step changes the default for one step: `if: failure()` runs it only when an earlier step of the job failed.

Test it with a real failure. jo's metric is still on main, so a drain now fails exactly as jo's did; with the rollback step it should end with edge2 back in service, and the run still red. Only then fix the metric, and run the drain twice: the second run sends the same commands to a router that already has them.

```show
title: "The run job, with a rollback step"
text: "The steps of edge-drain's run job after Task 2, and which of them run when the drain fails and when it succeeds."
simplifies: "The run job only; inputs, plan and approval come before it, verify after it."
scene:
  type: lanes
  lanes: [{fails: "drain fails"}, {works: "drain works"}]
  slots: [{co: check out}, {drain: drain}, {rb: rollback}, {verify: "verify job"}]
  from: "solution/task2/ctl.sh: the rollback step added to the run job of .gitea/workflows/edge-drain.yaml"
simulate:
  - caption: "Both runs check out the commit and start the drain."
    pins: {now: drain}
    mark: {fails.co: {text: ok, tone: ok}, works.co: {text: ok, tone: ok}}
  - caption: "In the first, FRR refuses a line of the OSPF half: the drain step fails. In the second it succeeds."
    mark: {fails.drain: {text: failed, tone: bad}, works.drain: {text: ok, tone: ok}}
  - caption: "if: failure() is true only in the first run: the rollback step restores edge2 and checks it. In the second it is skipped."
    pins: {now: rb}
    mark: {fails.rb: {text: restored, tone: warn}, works.rb: {text: skipped, tone: muted}}
  - caption: "The first run's job stays failed, so verify never starts: the run is red, and edge2 is in service. The second goes on to verify."
    pins: {now: verify}
    mark: {fails.verify: {text: skipped, tone: muted}, works.verify: {text: drained, tone: ok}}
```

**Predict.** The rollback step succeeds. What color is the run, and why is that the right color?

**Task 2.** Add a rollback step to the `run` job of `.gitea/workflows/edge-drain.yaml`, merge it, and test it with a real drain of edge2 while jo's metric is still on main.

```bash on:ctl
cd /root/network && git switch main && git pull -q && git switch -c edge-drain-rollback
nano .gitea/workflows/edge-drain.yaml
```

Under the `run` job's last step (`The runbook's steps, each command logged`), add:

```yaml
      - name: Roll back a drain that failed partway
        if: ${{ failure() && inputs.action == 'drain' }}
        run: |
          echo "the drain of $EDGE failed: putting it back in service"
          ops/edge-drain.sh "$EDGE" restore
          ops/edge-verify.sh "$EDGE" restored
```

| Part | What it does |
|---|---|
| `if: ${{ … }}` | the step's condition, instead of the default `success()` |
| `failure()` | true when an earlier step of this job failed: here, the drain |
| `&& inputs.action == 'drain'` | only for a drain: a failed restore is not undone by draining again |
| `ops/edge-drain.sh "$EDGE" restore` | the runbook's Rollback (steps 6 and 7), the same commands you typed in Task 1 |
| `ops/edge-verify.sh "$EDGE" restored` | the rollback checks itself: it fails if edge2 isn't back in service |

Commit, open the pull request and merge it when sam has approved:

```bash on:ctl
git add .gitea/workflows/edge-drain.yaml
git commit -m "edge-drain: roll back a drain that failed partway"
pr open
pr merge <number pr open printed>
```

Then start a real drain of edge2 for ticket 2 from ctl, as in `rb-run-automate`:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
curl -sS -X POST -H "Authorization: token $T" -H "Content-Type: application/json" \
  "http://git:3000/api/v1/repos/netops/network/actions/workflows/edge-drain.yaml/dispatches?return_run_details=true" \
  -d '{"ref": "main", "inputs": {"edge": "edge2", "action": "drain", "dry_run": "false", "ticket": "2"}}'
```

| Argument | What it does |
|---|---|
| `T=$(cat ~/.config/gitea/token)` | your Gitea token; the run's actor is `you` |
| `…/workflows/edge-drain.yaml/dispatches` | starts the workflow, "Create a workflow dispatch event" (Gitea's application programming interface (API)) |
| `?return_run_details=true` | answers with the new run's id instead of an empty reply |
| `"ref": "main"` | main's copy of the workflow and of `ops/`, jo's metric included |
| `"dry_run": "false"` | a real run: sam's bot approves its plan on the ticket |

Follow it with `pr runs 1`, then `pr log` on its `run` job.

### What happened

In the same run of this lab, `pr runs 1` after Task 2's drain. The run is red, and `verify` was skipped as in jo's run:

```text
run 2: workflow_dispatch main, dede095e8e drain edge2, ticket 2, dry run false: completed failure
    job 6 inputs: completed success
    job 7 plan: completed success
    job 8 approval: completed success
    job 9 run: completed failure
    job 10 verify: completed skipped
```

`pr log 9`, cut to its two last steps. The drain failed at the same line as jo's; then the rollback step ran, restored edge2 and checked it:

```text
% Unknown command:  default-information originate always metric 16777215
##[error]Process completed with exit code 1.
…
the drain of edge2 failed: putting it back in service
+ ssh edge2 configure terminal
router ospf
 no max-metric router-lsa administrative
 default-information originate always
+ ssh edge2 configure terminal
router bgp 64500
 no bgp graceful-shutdown
restore edge2: done
edge2: bgp graceful-shutdown off, ospf max-metric off
edge1: best path to 192.0.2.0/24 via 10.255.0.2
core2: default route via 10.0.0.2
verify: edge2 is restored
Cleaning up container for job run
Job failed
```

The command log shows the four blocks of this run in order, about a second apart: BGP on (`rc` 0), OSPF refused (`rc` 1), then the rollback's OSPF and BGP blocks (`rc` 0). edge2 ended with neither drain line.

The Predict: red, and rightly. The drain step failed, so the job failed; a later step that succeeds doesn't change that. The red says "edge2 wasn't drained", which is true, and the rollback made sure the router says the same thing: in service, as before the run.

**Task 3.** Undo jo's change through a pull request, then drain edge2 twice for real: the second run, started after the first has ended, must be green too.

`git revert` makes a new commit that undoes an earlier one, and says so in its message: the history keeps jo's change and its reversal, side by side.

```bash on:ctl
cd /root/network && git switch main && git pull -q && git switch -c edge-drain-metric
git log --oneline -3 -- ops/edge-drain.sh
git revert <jo's commit>
pr open
pr merge <number pr open printed>
```

| Command | What it does |
|---|---|
| `git log --oneline -3 -- ops/edge-drain.sh` | the last three commits that changed the script, newest first: jo's is at the top |
| `git revert <commit>` | a new commit with the opposite diff: the metric back to 1000, max-metric first again |
| `pr open`, `pr merge` | the change through the team's path; sam's bot approves it |

Then start the drain twice with the same `curl` as in Task 2, the second once `pr runs 1` shows the first `completed`.

### What happened

In the same run of this lab, `pr runs 2` after the two drains: run 3, then run 4, both green in every job:

```text
run 4: workflow_dispatch main, d572bd4a62 drain edge2, ticket 2, dry run false: completed success
    job 16 inputs: completed success
    job 17 plan: completed success
    job 18 approval: completed success
    job 19 run: completed success
    job 20 verify: completed success
run 3: workflow_dispatch main, d572bd4a62 drain edge2, ticket 2, dry run false: completed success
    job 11 inputs: completed success
    job 12 plan: completed success
    job 13 approval: completed success
    job 14 run: completed success
    job 15 verify: completed success
```

`pr log 19` and `pr log 20`, the second drain's `run` and `verify` jobs. The script sent both blocks again, to a router that had them already; FRR took them, and verify read the same state as after the first drain:

```text
+ ssh edge2 configure terminal
router bgp 64500
 bgp graceful-shutdown
waiting until edge1 reaches 192.0.2.0/24 through its own ISP (100.64.1.0)
+ ssh edge2 configure terminal
router ospf
 max-metric router-lsa administrative
 default-information originate always metric 1000
drain edge2: done
```

```text
edge2: bgp graceful-shutdown on, ospf max-metric on
edge1: best path to 192.0.2.0/24 via 100.64.1.0
core2: default route via 10.0.0.4
verify: edge2 is drained
```

The command log has four lines for the two runs, the same two blocks twice, every `rc` 0. That is what idempotent buys at 02:00: when a drain's result is in doubt (a lost connection, a runner that restarted), running it again is safe, and it ends in the state verify checks. edge2 stays drained now, for isp2's work.

```quiz
question: "In Task 2, the rollback step succeeded and the run ended red. A teammate wants the rollback step to exit 1 if it succeeds, 'so the run is clearly red'. What do you tell them?"
choices:
  - text: "It is red already: a failed step fails the job whatever later steps do, so the rollback only has to tell the truth about its own result"
    correct: true
    why: "The drain step's failure makes the job fail. The rollback's exit code should say whether the rollback worked, which is what verify restored reports."
  - text: "Agreed: otherwise Gitea would show the run as green"
    why: "Gitea shows a job as failed when any of its steps failed; a successful step after it doesn't turn it green."
  - text: "The rollback should have continue-on-error, so the run turns green once edge2 is restored"
    why: "Green would say the drain happened. It didn't: edge2 is in service, not drained, and the ticket's change is still to do."
```

```quiz
question: "The second drain in Task 3 ran against an edge2 that was already drained. Why did it succeed without changing anything?"
choices:
  - text: "Each command sets a state (graceful shutdown on, max-metric on, metric 1000), and setting a state that is already set leaves it as it is"
    correct: true
    why: "The commands are idempotent, and the wait finds edge1 on isp1 at once. verify then reads the same state it read after the first run."
  - text: "edge-drain.sh checks whether edge2 is drained and skips the commands"
    why: "The script has no such check: it sends both blocks again. FRR accepts them and nothing changes."
  - text: "FRR refuses a command that is already configured, and the script ignores the error"
    why: "FRR accepts it and returns success; and the script doesn't ignore errors, which is why jo's run stopped."
```

```quiz
question: "Why test the rollback with jo's broken metric still on main, rather than fixing the metric first?"
choices:
  - text: "A rollback that never ran is untested: the known failure is a real, repeatable way to make the drain stop halfway"
    correct: true
    why: "With the metric fixed, the drain succeeds and the rollback step is skipped; you would only find out at the next real failure whether it works."
  - text: "Because main is protected and only one pull request can be merged per day"
    why: "main needs an approval per pull request, not one per day; the order is a testing choice."
  - text: "Because git revert can't be used after a workflow change"
    why: "git revert works on any commit; the two changes touch different files."
```

## Part 3 — Never drain the last edge

### The idea

edge2 is drained for isp2's work, and lee's ticket #3 asks for edge1 to be drained for isp1's. With both edges drained, a drain no longer moves anything: graceful shutdown and max-metric only make a path less preferred, and there is no better path left to move to. If both windows then overlap, both circuits go down at once and the shop is offline. The runbook's Preconditions say "edge1 and its isp1 circuit are up: the shop leaves by edge1 while edge2 is drained", but the workflow doesn't check it. Make the script check it before it sends or plans anything.

```show
title: "The precondition: what edge-drain.sh does with each state of the other edge"
text: "A drain of EDGE, by what the other edge's running configuration says, after Task 4."
simplifies: "The precondition only; after it the drain runs as before."
scene:
  type: table
  from: "solution/task4/ctl.sh: the precondition added to ops/edge-drain.sh"
tables:
  "drain EDGE":
    columns: ["the other edge", "edge-drain.sh", exit]
    rows:
      - ["neither drain line", "plans, or drains", "0"]
      - ["either drain line", "refused: drained already", "3"]
      - ["no answer", "refused: can't be shown", "3"]
simulate:
  - caption: "The other edge carries neither drain line: the drain goes ahead, as before."
    mark: {"drain EDGE": {"neither drain line": ok}}
  - caption: "Either half of a drain on the other edge (bgp graceful-shutdown or max-metric): refused before the first command, and before --dry-run prints a plan."
    mark: {"drain EDGE": {"neither drain line": muted, "either drain line": bad}}
  - caption: "No answer at all: refused too. A precondition that can't be checked counts as failed."
    mark: {"drain EDGE": {"either drain line": muted, "no answer": warn}}
```

**Predict.** You put the precondition in `ops/edge-drain.sh`, before the `--dry-run` branch. You start a dry run to drain edge1. Which job of the run fails, and does the ticket get a plan comment?

**Task 4.** Add the precondition to `ops/edge-drain.sh` through a pull request, then start edge-drain to drain edge1 for ticket 3 (a dry run is enough) and read what it did; restore edge2 after isp2's all-clear, and run the same dry run again.

```bash on:ctl
cd /root/network && git switch main && git pull -q && git switch -c edge-drain-last-edge
nano ops/edge-drain.sh
```

After the line `case $dry in ""|--dry-run) ;; *) usage ;; esac`, add:

```bash
# precondition: never drain the last edge in service. Before anything is sent or planned, the other edge must answer
# and carry neither half of a drain; if it can't be asked, refuse too (no answer is not a yes).
if [ "$action" = drain ]; then
  o=$(other_edge "$edge")
  oc=$(ssh -n "$o" 'show running-config') || { echo "refused: $o doesn't answer, so it can't be shown to be in service"; exit 3; }
  if grep -qE '^ bgp graceful-shutdown$|^ max-metric router-lsa administrative$' <<<"$oc"; then
    echo "refused: $o is drained already; draining $edge as well would leave no edge in service"; exit 3
  fi
  echo "precondition: $o is in service"
fi
```

| Line | What it does |
|---|---|
| `[ "$action" = drain ]` | only a drain is checked: a restore makes things better, never worse |
| `o=$(other_edge "$edge")` | `ops/lib.sh`'s helper: edge2 for edge1, edge1 for edge2 |
| `ssh -n "$o" 'show running-config'` | the other edge's configuration, as `ops/edge-verify.sh` reads it |
| `\|\| { …; exit 3; }` | no answer: refuse (fail closed) |
| `grep -qE '^ bgp graceful-shutdown$\|^ max-metric …'` | either half of a drain, at the indentation FRR prints it with |
| `exit 3` | a distinct exit code: refused by a precondition, not a usage error (2) or a failed command (1) |

Commit it with a message, then `pr open` and `pr merge`. Then start the drain of edge1, with `"edge": "edge1"`, `"dry_run": "true"` and `"ticket": "3"` in the `curl` of Task 2, and read the run with `pr runs 1` and `pr log` on the job that failed.

isp2 then gives its all-clear. Restore edge2 with the workflow (`"edge": "edge2"`, `"action": "restore"`, `"dry_run": "false"`, `"ticket": "2"`), and once it is green, start the same dry run for edge1 again: this time the precondition must let it through.

### What happened

From a run of this lab (Dec 25, 2026, on the Windows test machine), `pr runs 3` after Task 4. Run 5 is the refused dry run, run 6 the restore of edge2, run 7 the same dry run again:

```text
run 7: workflow_dispatch main, 24d49128a0 drain edge1, ticket 3, dry run true: completed success
    job 31 inputs: completed success
    job 32 plan: completed success
    job 33 approval: completed skipped
    job 34 run: completed skipped
    job 35 verify: completed skipped
run 6: workflow_dispatch main, 24d49128a0 restore edge2, ticket 2, dry run false: completed success
    …
run 5: workflow_dispatch main, 24d49128a0 drain edge1, ticket 3, dry run true: completed failure
    job 21 inputs: completed success
    job 22 plan: completed failure
    job 23 approval: completed skipped
    job 24 run: completed skipped
    job 25 verify: completed skipped
```

`pr log 22`, run 5's plan job, from the step that calls the script:

```text
set -o pipefail
ops/edge-drain.sh "$EDGE" "$ACTION" --dry-run | tee plan.txt
shell: bash -e {0}
refused: edge2 is drained already; draining edge1 as well would leave no edge in service
##[error]Process completed with exit code 3.
Cleaning up container for job plan
Job failed
```

The Predict: the plan job fails, and the ticket gets no plan comment: the step that posts it comes after the one that failed, so it never ran, and neither did approval, run or verify. Nothing reached edge1.

After the restore, run 7's plan job (`pr log 32`) shows the precondition passing and the plan it posted on ticket #3:

```text
precondition: edge2 is in service
Plan for drain edge1 (dry run: nothing is changed):
ssh edge1 'configure terminal
router bgp 64500
 bgp graceful-shutdown'
ssh edge1 'configure terminal
router ospf
 max-metric router-lsa administrative
 default-information originate always metric 1000'
```

```quiz
question: "Why is the precondition in ops/edge-drain.sh, before the --dry-run branch, and not in the run job just before the drain?"
choices:
  - text: "So that the plan fails first: nobody is asked to approve a drain that would be refused, and a person typing the script by hand gets the same check"
    correct: true
    why: "The plan job calls the script with --dry-run; refusing there stops the run before the plan is posted and before any approval. And the check travels with the script."
  - text: "Because the run job can't use ssh"
    why: "The run job does nothing but ssh; the placement is about when the check runs, not whether it can."
  - text: "Because a dry run would otherwise change the routers"
    why: "A dry run only prints the commands; the point is to refuse before a plan is posted and approved."
```

```quiz
question: "The precondition refuses when edge2 doesn't answer over SSH. A teammate says that is too strict: 'no answer means it is probably down, so we need edge1 even more'. What is wrong with draining edge1 then?"
choices:
  - text: "If edge2 is down or unreachable, edge1 is the only way out; it must not be drained for work that takes its circuit down"
    correct: true
    why: "A precondition that can't be checked counts as failed. Exactly when edge2 doesn't answer is when edge1 must stay in service."
  - text: "Nothing: an edge that doesn't answer is drained anyway"
    why: "An edge that doesn't answer on the management LAN may still forward traffic, or be down; either way you can't show the shop keeps a way out."
  - text: "The drain would fail at its first command"
    why: "The first command goes to edge1, which answers: the drain would succeed and leave no edge in service."
```

### Two drains at once

The precondition reads the other edge when the script starts. If edge1's drain and edge2's drain start together, both scripts can read "the other edge is in service" before either has changed anything, and both drain. A concurrency group makes the second run wait until the first has ended, so its precondition reads the network the first run left.

```show
title: "Two runs in one concurrency group, on this lab's Gitea"
text: "A trial workflow with concurrency group edge-drain, started twice within a second: when each run's one job ran, and what Gitea said about the other meanwhile."
simplifies: "A trial workflow whose job sleeps 12 seconds, not edge-drain itself; the same group, the same runner."
scene:
  type: lanes
  lanes: [{a: "run 6 (A)"}, {b: "run 7 (B)"}]
  slots: [{t0: "t+2 s"}, {t14: "t+14 s"}, {t18: "t+18 s"}, {t28: "t+28 s"}]
  from: "a trial run in this lab, Dec 25 2026: repo netops/trial, Gitea 28.5.0"
simulate:
  - caption: "Both runs were created at 01:15:40. A starts at once; B is pending: the group already has a run in progress."
    pins: {now: t0}
    mark: {a.t0: {text: in_progress, tone: info}, b.t0: {text: pending, tone: warn}}
  - caption: "A's job ends at 01:15:53. B is still pending for a moment."
    pins: {now: t14}
    mark: {a.t14: {text: success, tone: ok}, b.t14: {text: pending, tone: warn}}
  - caption: "Now B is queued for the runner, then in progress: its job starts at 01:15:56, after A's ended."
    pins: {now: t18}
    mark: {b.t18: {text: in_progress, tone: info}}
  - caption: "B ends at 01:16:08. The two never overlapped."
    pins: {now: t28}
    mark: {b.t28: {text: success, tone: ok}}
```

**Predict.** With the concurrency group on main, you start a real drain of edge1 and, a second later, a real drain of edge2. Which one drains, and what does the other one's plan job say?

**Task 5.** Put edge-drain in a concurrency group through a pull request, then start two real drains within a few seconds of each other: edge1 for ticket 3, then edge2 for ticket 2.

At the top level of `.gitea/workflows/edge-drain.yaml`, before `permissions:`, add:

```yaml
concurrency:
  group: edge-drain
  cancel-in-progress: false
```

| Key | What it does |
|---|---|
| `concurrency:` | at the top level, for whole runs of this workflow (a job can have its own) |
| `group: edge-drain` | the name of the group: every run with the same group name waits its turn |
| `cancel-in-progress: false` | a new run waits; it never cancels the run that is draining |

Merge it as before. Then start both drains, the second straight after the first, with the `curl` of Task 2 (`"edge": "edge1"`, `"ticket": "3"`, then `"edge": "edge2"`, `"ticket": "2"`, both `"dry_run": "false"`), and follow them with `pr runs 2`.

### What happened

In the same run of this lab, `pr runs 2` after Task 5's two drains, the second started straight after the first:

```text
run 9: workflow_dispatch main, 81e92807dd drain edge2, ticket 2, dry run false: completed failure
    job 41 inputs: completed success
    job 42 plan: completed failure
    job 43 approval: completed skipped
    job 44 run: completed skipped
    job 45 verify: completed skipped
run 8: workflow_dispatch main, 81e92807dd drain edge1, ticket 3, dry run false: completed success
    job 36 inputs: completed success
    job 37 plan: completed success
    job 38 approval: completed success
    job 39 run: completed success
    job 40 verify: completed success
```

When each job ran, from the jobs API (`/actions/runs/{id}/jobs`, `started_at` and `completed_at`). Run 9 started nothing until run 8's verify had ended:

```text
run 8 job 36 inputs: success 2026-12-26T01:56:11Z 2026-12-26T01:56:11Z
run 8 job 37 plan: success 2026-12-26T01:56:13Z 2026-12-26T01:56:14Z
run 8 job 38 approval: success 2026-12-26T01:56:16Z 2026-12-26T01:56:16Z
run 8 job 39 run: success 2026-12-26T01:56:18Z 2026-12-26T01:56:19Z
run 8 job 40 verify: success 2026-12-26T01:56:21Z 2026-12-26T01:56:22Z
run 9 job 41 inputs: success 2026-12-26T01:56:24Z 2026-12-26T01:56:24Z
run 9 job 42 plan: failure 2026-12-26T01:56:27Z 2026-12-26T01:56:27Z
```

And `pr log 42`, run 9's plan job:

```text
refused: edge1 is drained already; draining edge2 as well would leave no edge in service
##[error]Process completed with exit code 3.
```

The Predict: edge1 drains (its run came first), and edge2's run waits, then its plan job refuses: by the time its precondition read edge1, edge1 was drained. The command log on git has one drain, edge1's two blocks, both `rc` 0. edge1 stays drained for isp1's work on ticket #3; edge2 carries the shop.

```quiz
question: "Why cancel-in-progress: false, and not true, for the edge-drain group?"
choices:
  - text: "true would cancel a drain that is running, which can leave an edge half drained, the very state this lab began with"
    correct: true
    why: "Canceling stops the run between commands. A run that waits costs a few seconds; a run canceled halfway costs a rollback by hand."
  - text: "true would make the second run fail its precondition"
    why: "With true the first run is canceled, so the second may well pass its precondition, on an edge left half drained."
  - text: "Gitea 28.5 doesn't support cancel-in-progress"
    why: "It is part of the concurrency syntax Gitea added; the choice is about what is safe for a drain."
```

## Summary

- A change made of steps can stop between two of them and leave a router in a state the runbook never describes.
- Read the job's log, the workflow's command log and the router, in that order, and believe the router.
- FRR stops at the first line it refuses, so jo's drain left edge2 with graceful shutdown on and max-metric off.
- You put edge2 back by hand with the runbook's Rollback, whose commands are safe in any state because each one sets a state.
- You added a rollback step that runs only when an earlier step failed, and tested it with a real failure; the run stays red, because the drain didn't happen.
- The drain is idempotent: a second run sent the same commands and ended in the same state, so a rerun is safe when a result is in doubt.
- You made the script refuse to drain the last edge in service, before a plan is posted, and refuse too when the other edge doesn't answer.
- A concurrency group makes a second run wait, so its precondition reads the network the first run left.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Half drained | the BGP half of the drain is on and the OSPF half is not | Part 1 — Half drained: what is really on edge2 |
| Command log | the script's own record of each command it sent, with exit code and time | Where the truth is: three records |
| Rollback | the commands that bring the system back to the known state it was in before the change | Rollback: put it back from wherever it stopped |
| Idempotent | performed once or repeatedly, with the same result | Idempotent: once or twice, the same result |
| failure() | the status function that is true when an earlier step of the job failed | if: failure(): a step for when an earlier one failed |
| Precondition | a fact that must be true before a change may start, checked as code | Preconditions: refuse before the first change |
| Fail closed | to refuse when a check can't be made: no answer is not a yes | Part 3 — Never drain the last edge |
| Concurrency group | a name shared by runs, of which only one may run at a time | Two drains at once |
| LSInfinity | the OSPF metric 16777215, which means unreachable rather than very expensive | Part 1 — Half drained: what is really on edge2 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check rb-abort
```

## Security lens

- A rollback step runs with the same access as the change: the runner's account `ci` and its key, which every router trusts. Review it like the change itself. A rollback that runs on the wrong edge, or on a restore, is a change nobody approved.
- `if: failure()` widens when code runs. A step with `always()` or `failure()` also runs after a step that failed for a reason you didn't think of (a refused input, a lost SSH session). Keep such steps small, and bound them to the case they are for (`inputs.action == 'drain'`).
- The precondition is a control: it fails closed. If the other edge can't be asked, the drain is refused, so an outage of the management network can't be the reason the last edge was drained.
- The workflow's command log `/var/log/pyite/workflow-commands.jsonl` is written by the script on the runner's machine, beside the job logs Gitea keeps. Two records written by two programs are harder to lose or alter together; the router's running configuration is the third.
- A drain changes routing, not access: graceful shutdown and max-metric move traffic, and every session stays up. Draining both edges leaves the shop one overlapping maintenance window away from being offline, which is why the precondition belongs in the code, not in someone's memory.

## Further consideration

1. The rollback step runs only in the `run` job. What should happen when `run` succeeds but `verify` fails, because BGP never moved? Would you roll back there too, and how would you tell a slow network from a broken one?
2. jo's run left the BGP half in place for hours. Who should have been told, and how? Would you have the workflow comment on the ticket when it fails, the way it comments its plan?
3. The precondition reads edge2's configuration. Is "the other edge carries neither drain line" the same as "the other edge is in service"? What else could make edge2 useless while its configuration looks fine (a down Internet service provider (ISP) session, a down link)?
4. A rerun of the drain is idempotent. Is the rollback, in every state? Is the whole workflow, when the plan comment and the approval label are counted as changes too?
5. A concurrency group serializes the runs of one workflow. What about a drain typed by hand from ctl, by the runbook, at the same moment?

## Reference

- [RFC 8326, Graceful BGP Session Shutdown](https://www.rfc-editor.org/rfc/rfc8326.html): the GRACEFUL_SHUTDOWN community and the receiver lowering local preference (Concepts, Part 1)
- [RFC 6987, OSPF Stub Router Advertisement](https://www.rfc-editor.org/rfc/rfc6987.html): max-metric, MaxLinkMetric 0xffff for transit links; Appendix A, obsoletes RFC 3137 (June 2001) and adds MaxLinkMetric "to eliminate any confusion about the interpretation of LSInfinity" (Concepts, Part 1)
- [RFC 2328, OSPF Version 2, Appendix B](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-B): LSInfinity, 0xffffff, "the destination described by an LSA is unreachable" (Part 1)
- [FRR source, ospfd/ospf_vty.c, stable/10.4](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_vty.c): `default-information originate [{always|metric (0-16777214)|…}]` (Part 1)
- [FRR source, vtysh/vtysh_main.c, stable/10.4](https://github.com/FRRouting/frr/blob/stable/10.4/vtysh/vtysh_main.c): commands given with `-c` run line by line, and vtysh exits 1 at the first line that fails (Concepts, Part 1)
- [GitHub Docs, Expressions: status check functions](https://docs.github.com/en/actions/reference/workflows-and-actions/expressions): `success()` as the default, `failure()`, `always()`, `cancelled()` (Concepts, Part 2)
- [Ansible glossary, Idempotency](https://docs.ansible.com/ansible/latest/reference_appendices/glossary.html): the definition quoted in Concepts (Part 2)
- [Site Reliability Engineering, chapter 7, Automation: Enabling Failure at Scale](https://sre.google/sre-book/automation-at-google/): the decommission workflow that sent almost every edge machine to be wiped, and the sanity checks and idempotency added afterward (Concepts)
- [GitHub Docs, Control workflow concurrency](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency): at most one running job or workflow in a concurrency group (Concepts)
- [Gitea pull request #32751, Support Actions concurrency syntax](https://github.com/go-gitea/gitea/pull/32751): `concurrency:` in Gitea Actions, merged October 2025 (Concepts)
- [Gitea API, Create a workflow dispatch event](https://docs.gitea.com/api/1.24/operations/actions-dispatch-workflow/): `POST /repos/{owner}/{repo}/actions/workflows/{workflow_id}/dispatches` (Part 2)
- [Bash Reference Manual, Pipelines](https://www.gnu.org/software/bash/manual/html_node/Pipelines.html): a pipeline's return status is the last command's unless pipefail is set (Concepts)
- [git-revert(1)](https://git-scm.com/docs/git-revert): a new commit that reverts the changes an earlier one made (Part 2)
- [RFC 3137, OSPF Stub Router Advertisement](https://www.rfc-editor.org/rfc/rfc3137.html): the first version, June 2001 (Part 1)
- `rb-run-automate`: the edge-drain workflow this lab starts from; `rb-primer`: guard rails
