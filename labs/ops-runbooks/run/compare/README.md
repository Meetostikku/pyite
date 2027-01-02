# By hand or by the workflow: one drain, measured both ways

## Introduction

**Where the module stands.** `rb-primer` told the module's story. The `rb-run` series has written the
drain runbook for edge2 (`rb-run-write`) and turned it into a workflow with guard rails
(`rb-run-automate`). The workflow works. Whether it is better is another question.

**The problem this lab is about.** Automation is usually justified by a feeling: the task "takes forever"
by hand. Google's Site Reliability Engineering (SRE) Workbook warns
against that and asks teams to measure toil objectively, before and after they reduce it ([SRE Workbook,
ch. 6](https://sre.google/workbook/eliminating-toil/)). So this lab does the same drain twice, once by hand
and once by the workflow, and lets the systems' own records say how each went, for the team and for the
customers. Then it repeats the bad day: the same kind of typo against both.

**Where this lab fits.** This is the last of the five labs in the `rb-run` series, after
`rb-run-automate`. The next lab, `rb-abort`, takes the workflow to a night when it stops halfway.

## Before you start

- `rb-run-automate`: the `edge-drain` workflow, its inputs, its plan on the ticket, sam's approval and verify. Next lab starts each lab of this series from the reference state: it redeploys the topology and applies the earlier labs' solutions, so your own branches, pull requests and files from the earlier labs are replaced by the reference ones.
- `rb-run-write`: the drain runbook `runbooks/edge-drain.md`, which you follow here by hand.
- `rb-primer`, "Toil" and "Automate it, or keep a checklist?": why a task is worth measuring before and after it is automated, in hands-on work rather than elapsed time.

## Scenario

The workflow works, and sam wants to make it the team's way to drain an edge. priya, who owns the shop, asks the question an owner asks: is it better for the customers, or only nicer for us? Nobody knows, because nobody measured.

Today you do the same task twice, the drain of edge2 (Border Gateway Protocol (BGP) graceful shutdown, then Open Shortest Path First (OSPF) max-metric) and its restore, once by hand from the runbook and once with the workflow, and let the systems' own records say how each went. Then the bad day: the same kind of typo against both.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation; every command you type in its bash goes to `/var/log/pyite/commands.jsonl` | `192.168.0.10` |
| `git` | Gitea 28.5 with Actions and the runner; the workflow's commands go to `/var/log/pyite/workflow-commands.jsonl` | `192.168.0.11` |
| `edge2` | the edge router to isp2, FRRouting (FRR) 10.4 | `192.168.0.2` |
| `cust1`, `cust2` | a customer of each Internet Service Provider (ISP): `ops-probe` asks the shop (web1 or web2) every second and logs each answer to `/var/log/ops-probe.jsonl` | `192.168.0.41`, `.42` |

## Concepts for this lab

### Measured from records, never from a stopwatch

A comparison is only as good as what it measures. "It felt faster" is a feeling; the list of commands you typed, each with its exit code, is a record. The Site Reliability Engineering (SRE) Workbook asks for toil to be measured objectively, before and after, and the SRE book counts toil in hands-on time, not elapsed time (`rb-primer`).

The **Runs** tab of the **Experiments** view in this lab measures the drain from four records the systems keep anyway:

| Record | Kept by | What a run reads from it |
|---|---|---|
| `/var/log/pyite/commands.jsonl` on ctl | a hook in ctl's bash: one JavaScript Object Notation (JSON) line per command typed, `{"t", "cmd", "rc", "by": "you"}` | the commands you typed, and those whose exit code (`rc`) wasn't 0 |
| `/var/log/pyite/workflow-commands.jsonl` on git | `ops/lib.sh`, for every command the workflow's scripts send, `"by": "workflow"` | the commands the workflow ran on the routers, and their exit codes |
| `/var/log/ops-probe.jsonl` on cust1 and cust2 | `ops-probe`: one line per target per second, and a line for the shop as a whole (`"target": "shop"`, up while web1 or web2 answers) | the shop probes that failed, and the seconds with any failure |
| edge2's running configuration | FRR itself, read every second during the run | how long edge2 ran with `bgp graceful-shutdown` (drained) |

A run starts when you press **▶ Run** and ends by itself once edge2 has been seen drained, then restored, and 10 seconds have gone by. It never shows how long you took. The time it shows, **Time drained**, is the network's: how long edge2 carried the graceful-shutdown community, which is how long the shop had one ISP instead of two.

The tiles:

| Tile | From |
|---|---|
| Commands typed | ctl's log |
| Commands that failed | both logs, exit code not 0 |
| Probes lost | cust1's and cust2's shop probes that failed |
| Seconds with loss | seconds in which either customer lost a probe |
| Time drained | edge2's configuration, polled every second |

**Pin** a run (the pin on its card) and the next one is drawn against it: the bars side by side, and a verdict line that compares the two.

### What a typo does, each way

By hand, a command goes from your fingers to the router: `ssh edge2 '…'` hands the line to edge2's vtysh, and whatever FRR makes of it, it does. A line it doesn't understand is refused; a line it understands but you didn't mean (the wrong router, a `no` too many) is done. The runbook's expected output is the only check, and it comes after the command ran.

With the workflow, what you type is the inputs, and the `inputs` job reads them before any router is touched (`rb-run-automate`). The commands that reach the router are the ones in `ops/edge-drain.sh`, reviewed once and the same every time. The workflow moves the typo from the router command to the form, where it can be checked.

## Part 1 — By hand, from the runbook

### The idea

The runbook's steps, typed in ctl's terminal, each one checked against its expected output before the next. The drain in the trial looked like this from edge1 and isp2: the graceful-shutdown community on edge2's routes, and both neighbors choosing the other path.

```show
title: "The drain by hand: what moves"
text: "The first drain step typed on ctl, then isp2's and edge1's best paths afterward, from the rb-run trial."
simplifies: "Two of the runbook's checks after the BGP step; the OSPF step and the restore are left out."
scene: {type: terminal, host: "root@ctl: ~", prompt: "#", from: "rb-run trial on the Yoga, Dec 23, FRR 10.4.1 (rb-trial-outputs t4)"}
simulate:
  - caption: "Graceful shutdown on edge2: FRR prints nothing when it takes a configuration command."
    run:
      cmd: |
        ssh edge2 'configure terminal
        router bgp 64500
         bgp graceful-shutdown'
      out: ""
  - caption: "isp2 now prefers the path through isp1: edge2's own path has local preference 0 and the graceful-shutdown community."
    run:
      cmd: "isp2: show bgp ipv4 unicast 198.51.100.0/24"
      out: |
        64511 64500
          100.64.0.0 from 100.64.0.0 (10.255.1.1)
            Origin IGP, valid, external, best (Local Pref)
        64500
          100.64.2.1 from 100.64.2.1 (10.255.0.2)
            Origin IGP, metric 0, localpref 0, valid, external
            Community: graceful-shutdown
      hl: {"best (Local Pref)": ok, "localpref 0": warn, "Community: graceful-shutdown": warn}
  - caption: "edge1 reaches isp2's customers through isp1 now; in the trial it moved 4 seconds after the command."
    run:
      cmd: "edge1: show bgp ipv4 unicast 192.0.2.0/24"
      out: |
        64511 64512
          100.64.1.0 from 100.64.1.0 (10.255.1.1)
            Origin IGP, valid, external, best (First path received)
      hl: {"100.64.1.0 from 100.64.1.0": ok}
```

**Predict.** How many commands will you type for the drain and the restore, counting the checks the runbook asks for? Write your guess down before the run.

**Task 1.** Drain and restore edge2 by hand, following `runbooks/edge-drain.md`, inside a run.

1. Open the **Viewer** and its **Experiments** tab, **Runs**. Set **Method** to *Runbook by hand* and press **▶ Run**. The strip says "Do the task now: drain edge2, then restore it, the way the Method lever says."
2. In ctl's terminal, follow the runbook from step 1, every command as written, each in ctl's bash: `ssh edge2 '…'` on one command line, not an interactive `ssh edge2` session (vtysh isn't bash, so what you type there isn't logged).

   ```bash on:ctl
   cd /root/network && git pull -q && less runbooks/edge-drain.md
   ```

3. Drain, check, then restore and check, as the runbook says. The run ends by itself 10 seconds after edge2 is restored, and its card shows the tiles.
4. **Pin** that run.

### What happened

The tiles are counted from the records in Concepts. From a run of this lab (Dec 24, 2026), in which the lab's solution did Task 1, these are the lines ctl's command log got for it, from the first check to the last (`rc` is each command's exit code, `t` seconds since 1970):

```text
{"t":1798144234.475,"cmd":"ssh edge2 'show bgp summary'","rc":0,"by":"you"}
{"t":1798144234.709,"cmd":"ssh edge2 'configure terminal\nrouter bgp 64500\n bgp graceful-shutdown'","rc":0,"by":"you"}
{"t":1798144235.009,"cmd":"for i in $(seq 30); do ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24 json' | jq -e '.paths[] | select(.bestpath.overall) | .nexthops[0].ip == \"100.64.1.0\"' >/dev/null && break; sleep 2; done","rc":0,"by":"you"}
{"t":1798144235.205,"cmd":"ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24'","rc":0,"by":"you"}
{"t":1798144235.415,"cmd":"ssh edge2 'configure terminal\nrouter ospf\n max-metric router-lsa administrative\n default-information originate always metric 1000'","rc":0,"by":"you"}
{"t":1798144240.462,"cmd":"sleep 5","rc":0,"by":"you"}
{"t":1798144240.675,"cmd":"ssh core2 'show ip route 0.0.0.0/0'","rc":0,"by":"you"}
{"t":1798144251.148,"cmd":"ssh edge2 'configure terminal\nrouter ospf\n no max-metric router-lsa administrative\n default-information originate always'","rc":0,"by":"you"}
{"t":1798144256.180,"cmd":"sleep 5","rc":0,"by":"you"}
{"t":1798144256.445,"cmd":"ssh core2 'show ip route 0.0.0.0/0'","rc":0,"by":"you"}
{"t":1798144256.706,"cmd":"ssh edge2 'configure terminal\nrouter bgp 64500\n no bgp graceful-shutdown'","rc":0,"by":"you"}
{"t":1798144259.322,"cmd":"for i in $(seq 30); do ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24 json' | jq -e '.paths[] | select(.bestpath.overall) | .nexthops[0].ip == \"10.255.0.2\"' >/dev/null && break; sleep 2; done","rc":0,"by":"you"}
{"t":1798144259.564,"cmd":"ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24'","rc":0,"by":"you"}
```

**Commands typed** counts the lines typed during the run, like these, **Commands that failed** the ones whose `rc` isn't 0 (none here), and **Time drained** runs from the `bgp graceful-shutdown` line until edge2's configuration no longer has it. For the customers, every shop probe at cust1 and cust2 during these commands had `"ok":true`, as in these lines of cust1's `/var/log/ops-probe.jsonl` (compacted with jq) from the seconds of the drain:

```text
{"ts":"2026-12-24T20:30:34.000Z","ok":true,"target":"shop","node":"cust1"}
{"ts":"2026-12-24T20:30:35.000Z","ok":true,"target":"shop","node":"cust1"}
{"ts":"2026-12-24T20:30:36.000Z","ok":true,"target":"shop","node":"cust1"}
{"ts":"2026-12-24T20:30:37.000Z","ok":true,"target":"shop","node":"cust1"}
```

The results list every command the log recorded during the run, in order, with its exit code. That list is the runbook as you actually followed it, checks included: compare it with the runbook's steps.

```quiz
question: "Why does the Runs tab count the commands you typed instead of timing how long you took?"
choices:
  - text: "Toil is hands-on work, and the command log records it objectively; a stopwatch also counts the waiting and the reading"
    correct: true
    why: "The SRE book counts toil in hands-on time, not elapsed time, and the Workbook asks for it to be measured objectively. The log is a record the system keeps anyway, the same for every run."
  - text: "Because the time can't be measured in a lab"
    why: "It can: the run already polls edge2 every second for Time drained. That is the network's time, not yours."
  - text: "Because the workflow is always faster, so time would be an unfair tile"
    why: "Nothing says the workflow is faster: its run waits for sam's approval. The tiles measure work and effect, not speed."
```

```quiz
question: "During a run you type ssh edge2, then the drain's configuration lines inside the vtysh session it opens. What does Commands typed show for those lines?"
choices:
  - text: "Nothing: only lines typed in ctl's bash are logged, and vtysh on edge2 isn't that bash"
    correct: true
    why: "The log is written by a hook in ctl's bash, one line per command it runs. ssh edge2 itself is one such line; what you type inside the session goes to edge2's vtysh and never passes the hook."
  - text: "One per configuration line, because ssh forwards each line"
    why: "ssh forwards them to edge2, but the hook that writes the log runs in ctl's bash, which only sees the ssh command."
  - text: "They are counted by the workflow's log on git instead"
    why: "That log holds only what ops/lib.sh sends for the workflow, with \"by\": \"workflow\"."
```

## Part 2 — The same drain with the workflow

### The idea

You type the dispatch (or press the form's button); the workflow types the router commands. Its log on git holds the same commands the runbook has, sent by `ops/edge-drain.sh`, each with its exit code:

```show
title: "What the workflow ran"
text: "The workflow's command log on git after a drain and a restore of edge2 by ops/edge-drain.sh, from the rb-run trial."
simplifies: "The log's four lines, printed one field per line with jq; the times are seconds since 1970, as the log keeps them."
scene: {type: terminal, host: "root@git: ~", prompt: "#", from: "rb-run trial on the Yoga, Dec 23, FRR 10.4.1 (rb-trial-outputs t6)"}
simulate:
  - caption: "The drain: graceful shutdown, then about 3 seconds later the OSPF lines, once edge1 had moved. Both exit 0."
    run:
      cmd: "tail -n 4 /var/log/pyite/workflow-commands.jsonl | jq -r '\"rc \\(.rc), t \\(.t):\\n\\(.cmd)\"'"
      out: |
        rc 0, t 1798096650.084:
        ssh edge2 configure terminal
        router bgp 64500
         bgp graceful-shutdown
        rc 0, t 1798096653.388:
        ssh edge2 configure terminal
        router ospf
         max-metric router-lsa administrative
         default-information originate always metric 1000
      hl: {" bgp graceful-shutdown": warn, "rc 0, t 1798096653.388:": ok}
  - caption: "The restore, in reverse: OSPF first, then BGP. Four commands in all, the same every time the workflow runs."
    run:
      out: |
        rc 0, t 1798096665.994:
        ssh edge2 configure terminal
        router ospf
         no max-metric router-lsa administrative
         default-information originate always
        rc 0, t 1798096666.926:
        ssh edge2 configure terminal
        router bgp 64500
         no bgp graceful-shutdown
      hl: {" no bgp graceful-shutdown": ok}
```

**Predict.** Which tiles will change against the pinned run, and which won't? Will the customers notice the difference?

**Task 2.** Drain and restore edge2 with the workflow, inside a run, against the pinned one.

1. Set **Method** to *Workflow* and press **▶ Run**.
2. Start `edge-drain` for real: `edge2`, `drain`, dry run unticked, the change ticket's number (from the form in Gitea, or with the `curl` call from `rb-run-automate`). Wait until its verify job is green.
3. Start it again with `restore`. The run ends 10 seconds after edge2 is restored.

### What happened

In the same run, the solution's Task 2 left two dispatches in ctl's log, each with the line that reads the token:

```text
{"t":1798144260.390,"cmd":"T=$(cat ~/.config/gitea/token)","rc":0,"by":"you"}
{"t":1798144260.557,"cmd":"curl -sS --max-time 20 --retry 3 -X POST -H \"Authorization: token $T\" -H \"Content-Type: application/json\" \"http://git:3000/api/v1/repos/netops/network/actions/workflows/edge-drain.yaml/dispatches?return_run_details=true\" -d '{\"ref\": \"main\", \"inputs\": {\"edge\": \"edge2\", \"action\": \"drain\", \"dry_run\": \"false\", \"ticket\": \"2\"}}'","rc":0,"by":"you"}
{"t":1798144299.078,"cmd":"T=$(cat ~/.config/gitea/token)","rc":0,"by":"you"}
{"t":1798144299.963,"cmd":"curl -sS --max-time 20 --retry 3 -X POST -H \"Authorization: token $T\" -H \"Content-Type: application/json\" \"http://git:3000/api/v1/repos/netops/network/actions/workflows/edge-drain.yaml/dispatches?return_run_details=true\" -d '{\"ref\": \"main\", \"inputs\": {\"edge\": \"edge2\", \"action\": \"restore\", \"dry_run\": \"false\", \"ticket\": \"2\"}}'","rc":0,"by":"you"}
```

and four commands in the workflow's log on git, sent by runs 8 (the drain) and 9 (the restore):

```text
{"t":1798144274.288,"cmd":"ssh edge2 configure terminal\nrouter bgp 64500\n bgp graceful-shutdown","rc":0,"by":"workflow"}
{"t":1798144277.512,"cmd":"ssh edge2 configure terminal\nrouter ospf\n max-metric router-lsa administrative\n default-information originate always metric 1000","rc":0,"by":"workflow"}
{"t":1798144308.205,"cmd":"ssh edge2 configure terminal\nrouter ospf\n no max-metric router-lsa administrative\n default-information originate always","rc":0,"by":"workflow"}
{"t":1798144308.431,"cmd":"ssh edge2 configure terminal\nrouter bgp 64500\n no bgp graceful-shutdown","rc":0,"by":"workflow"}
```

Commands typed counts the four lines on ctl; the four router commands are the workflow's, and their `rc` counts for Commands that failed. Again every shop probe at both customers was `"ok":true`, as at cust2 in the seconds of the workflow's drain:

```text
{"ts":"2026-12-24T20:31:14.000Z","ok":true,"target":"shop","node":"cust2"}
{"ts":"2026-12-24T20:31:15.000Z","ok":true,"target":"shop","node":"cust2"}
{"ts":"2026-12-24T20:31:16.000Z","ok":true,"target":"shop","node":"cust2"}
{"ts":"2026-12-24T20:31:17.000Z","ok":true,"target":"shop","node":"cust2"}
```

What the comparison says, and what it doesn't. Fewer commands typed is the workflow's gain: the hands-on part of the task is a form and a check of the ticket.

What it doesn't change is what the customers see. The drain itself is the same commands in the same order, and graceful shutdown moves the traffic before the OSPF change. In the run above neither way lost a probe. Counted over the whole probe log, cust1's shop probes were:

```text
  {
    "target": "shop",
    "probes": 329,
    "failed": 16
  },
…
```

and those 16 failures (16 at cust2 too) were the log's first 16 seconds, 20:27:42 to 20:27:57, while the earlier labs' solutions were being applied, minutes before Task 1. Time drained is about the people, not the method: it runs from the moment edge2 is drained until it is restored, including the maintenance itself and, with the workflow, the wait for sam's approval of the restore.

```quiz
question: "In the workflow run, Commands typed counts the four lines on ctl. Where do the four configuration commands sent to edge2 count?"
choices:
  - text: "In the workflow's own log on git: Commands that failed reads both logs, Commands typed only ctl's"
    correct: true
    why: "ops/lib.sh logs each command the scripts send, with \"by\": \"workflow\". A failed router command would show in Commands that failed either way; it just isn't something you typed."
  - text: "In Commands typed too, so the tile shows 8"
    why: "Commands typed reads ctl's log, by you; the workflow's commands are in git's log."
  - text: "Nowhere: commands a workflow runs aren't recorded"
    why: "They are, twice: in the job's log in Gitea and in /var/log/pyite/workflow-commands.jsonl on git."
```

```quiz
question: "Time drained came out longer in the workflow run than in the run by hand. What does that most likely tell you?"
choices:
  - text: "Little about the method: it runs from the drain to the restore, so it includes the gap before you restored and the wait for the restore's approval"
    correct: true
    why: "Time drained is how long the shop had one ISP. It is set by when people drain and restore, not by who types the router commands."
  - text: "The workflow's commands are slower for FRR to apply"
    why: "They are the same commands; the workflow's log shows the OSPF half about 3 seconds after the BGP half, once edge1 had moved."
  - text: "The customers lost more probes with the workflow"
    why: "Probes lost is its own tile; in the recorded run it was 0 both ways."
```

## Part 3 — The bad day: a typo, both ways

### The idea

The same slip of the finger, once in a router command and once in the workflow's input. By hand, the line goes to edge2 as typed. With the workflow, the input meets the `inputs` job first.

```show
title: "One typo, two ways"
text: "A misspelled drain by hand and a misspelled edge in the workflow: how far each typo got."
simplifies: "The typo and where it stopped; the corrected drain after it is left out."
scene:
  type: lanes
  lanes: [{hand: "by hand"}, {flow: "workflow"}]
  slots: [{typed: typed}, {checked: checked by}, {router: reached edge2}]
  from: "rb-run-compare capture on the Mac, Dec 24 2026 (command log, pr runs 4)"
simulate:
  - caption: "By hand: 'bgp graceful-shutdwon' is typed into ssh edge2. Nothing checks it on ctl: the line goes straight to edge2's vtysh."
    pins: {now: typed}
    mark: {hand.typed: {text: "graceful-shutdwon", tone: warn}, hand.checked: {text: nothing, tone: muted}}
  - caption: "edge2 refuses the line it doesn't know, and nothing is drained; the command log keeps it with its exit code."
    pins: {now: router}
    mark: {hand.router: {text: refused by FRR, tone: bad}}
  - caption: "The workflow: edge3 in the edge input. The inputs job reads it before anything else and fails the run."
    pins: {now: checked}
    mark: {flow.typed: {text: edge3, tone: warn}, flow.checked: {text: inputs job, tone: ok}, flow.router: {text: not reached, tone: ok}}
```

FRR refusing an unknown word is the lucky case. A typo FRR understands is done as typed: `ssh edge1` for `ssh edge2` drains the wrong router, and `no bgp graceful-shutdown` in the drain step restores instead of draining. The runbook's expected output catches those afterward, if the person reads it. The workflow can't make either typo: the router name is a choice checked against a list, and the commands come from the script.

**Predict.** In a run by hand where your first drain command has a typo and the second is right, which tile shows it? And in a workflow run started first with edge3, then with edge2?

**Task 3.** Repeat the bad day against both, inside runs, then write down what you found.

1. **Method** *Runbook by hand*, **▶ Run**. Type the runbook's first drain step with a typo in the last word:

   ```bash on:ctl
   ssh -n edge2 'configure terminal
   router bgp 64500
    bgp graceful-shutdwon'
   echo "exit code: $?"
   ```

   Read what edge2 answers. Then drain and restore correctly, so the run can end.
2. **Method** *Workflow*, **▶ Run**. Start `edge-drain` from ctl with `"edge": "edge3"` (the `curl` call from `rb-run-automate`, Task 3), see the inputs job fail, then drain and restore with `edge2`.
3. Write your comparison in `~/compare.md` on ctl: for each way (by hand, and the workflow), the numbers its tiles showed (commands typed, commands that failed, probes lost), which typo reached a router, and when you would still follow the runbook by hand. The check looks for both ways and at least one number.

   ```bash on:ctl
   nano ~/compare.md
   ```

### What happened

From a run of this lab (Dec 24, 2026). The typo and the `echo` after it, as ctl's command log keeps them:

```text
{"t":1798144313.365,"cmd":"ssh edge2 'configure terminal\nrouter bgp 64500\n bgp graceful-shutdwon'","rc":1,"by":"you"}
{"t":1798144313.389,"cmd":"echo \"exit code: $?\"","rc":0,"by":"you"}
```

What edge2's vtysh answers, and the exit code, with the same line sent again from a script in that run (not typed, so not logged), then the drain check:

```text
% Unknown command:  bgp graceful-shutdwon
exit code: 1
edge2: not drained
```

The workflow's typo was run 10; `pr runs 4` listed it after Task 2's restore (run 9) and before the good drain and restore (runs 11 and 12):

```text
run 10: workflow_dispatch main, ea9d45202b drain edge3, ticket 2, dry run false: completed failure
    job 31 inputs: completed failure
    job 32 plan: completed skipped
    job 33 approval: completed skipped
    job 34 run: completed skipped
    job 35 verify: completed skipped
```

and `pr log 31`, its inputs job, ended:

```text
…
refused: edge is edge1 or edge2, not 'edge3'
##[error]Process completed with exit code 1.
Cleaning up container for job inputs
Job failed
job 'inputs' failed
```

The workflow's log on git has no line between the restore of Task 2 and run 11's drain: run 10 sent nothing to a router. In the by-hand run, the typo counts once in Commands typed and once in Commands that failed (`"rc":1`); in the workflow run, the edge3 dispatch adds its two lines to Commands typed, and nothing failed on a router.

When is by hand still right? When the runbook hasn't been followed often enough to trust as code, when the situation isn't the one the workflow was written for (edge2 already half-drained by someone else, the approval bot down at 3 a.m.), and when the workflow itself is what's broken. The runbook stays: it is the workflow's specification, and the fallback.

```quiz
question: "The workflow run shows fewer Commands typed than the pinned run by hand, and Probes lost is 0 in both. What can you conclude?"
choices:
  - text: "The workflow took the hands-on work out of the task; for the customers the two ways were the same"
    correct: true
    why: "Typed commands measure the person's part; the probes measure the customers'. The drain is the same commands either way, so equal loss is what you'd expect."
  - text: "The workflow is faster for the customers"
    why: "Nothing in these tiles measures the customers' speed; both lost nothing."
  - text: "The workflow drained edge2 for a shorter time"
    why: "Time drained isn't in the question, and it is mostly the time between the drain and the restore: the maintenance and the approval, not the method."
```

## Summary

- You did the same drain and restore twice, once by hand from the runbook and once with the workflow, and compared them from records the systems keep anyway.
- Commands typed measures the hands-on work, which is what toil counts; the lab never times you.
- The workflow took most of the typing out of the task, while the routers got the same drain commands either way.
- The customers saw no difference: in the recorded run neither way lost a probe.
- Time drained says when people drained and restored, not which method is better.
- By hand, a typo goes straight to the router, which refuses a line it doesn't know and carries out a line it does.
- In the workflow the typo is in an input, and the first job refuses it before any router is touched.
- The runbook stays as the workflow's specification and as the fallback when the workflow is broken or the situation isn't the one it was written for.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Command log | a record of each command with its time, exit code and who ran it; one on ctl for you, one on git for the workflow | Measured from records, never from a stopwatch |
| Hands-on work | what a person did, counted here in commands typed, as opposed to elapsed time | Measured from records, never from a stopwatch |
| Probe | the customers' request to the shop every second, logged as answered or failed | Measured from records, never from a stopwatch |
| Seconds with loss | the seconds in which either customer lost a probe | Measured from records, never from a stopwatch |
| Time drained | how long edge2 ran with graceful shutdown, so how long the shop had one ISP instead of two | Measured from records, never from a stopwatch |
| Pinned run | the run that the next one is drawn against | Measured from records, never from a stopwatch |
| Dispatch | starting the workflow, from the form or with curl, in place of typing the router commands | Part 2 — The same drain with the workflow |
| Fallback | following the runbook by hand when the workflow can't be used | Part 3 — The bad day: a typo, both ways |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check rb-run-compare
```

## Security lens

- The command log on ctl records everything typed in its bash, passwords typed on a command line included. A real team keeps such logs as carefully as its secrets, and never types a secret on a command line.
- A run by hand sends commands with your key; the workflow with `ci`'s. The routers trust both, so a change at 3 a.m. is traceable only through the logs: the command log for one, the job log and the workflow's log for the other.
- The workflow narrows what can be typed into a router to two choices. A person with `ssh edge2` can type anything; that is what makes the runbook the fallback, and why its access is worth limiting.

## Further consideration

1. Probes lost was 0 both ways. What change to the drain would make the two ways differ for the customers, and which way would you expect to do worse?
2. The tiles count commands, not how hard each was. What would you add to the comparison to capture a person reading output at 3 a.m.?
3. How many times should a runbook be followed by hand before it becomes a workflow, and who decides?

## Reference

- [Google SRE Workbook, ch. 6, Eliminating Toil](https://sre.google/workbook/eliminating-toil/): measure toil objectively, before and after (Introduction; Concepts)
- [Google SRE book, ch. 5, Eliminating Toil](https://sre.google/sre-book/eliminating-toil/): toil counted in hands-on time, not elapsed time (Concepts)
- [RFC 8326, Graceful BGP Session Shutdown](https://www.rfc-editor.org/rfc/rfc8326.html): the GRACEFUL_SHUTDOWN community and local preference 0 on receipt (Part 1)
- [FRR docs, BGP](https://docs.frrouting.org/en/latest/bgp.html): `bgp graceful-shutdown` (Part 1)
- `rb-run-write` (the runbook), `rb-run-automate` (the workflow and its inputs job), `rb-primer` (toil, automate or keep a checklist)
