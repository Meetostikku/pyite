# The pre-check: go, or no-go for a fault that was already there

## Introduction

**What a pre-check is, and the problem it solves.** A **pre-check** is a set of measurements of the network taken
just before a change, saved as a snapshot. It answers one question before anyone touches a router: is the network
healthy now? If it isn't, the change waits. Starting on top of a fault that was already there mixes two problems:
if customers complain during the window, nobody can tell the change from the old fault, and the rollback won't fix
the old one.

**Where it came from.** `chg-primer` tells where change management came from, and `chg-window-request` wrote
CHG-1001, the change this lab starts. Operators have wanted to compare configurations for a long time. When the
Internet Architecture Board (IAB) asked network operators in 2002 what their tools lacked, at the workshop
`chg-reading-window` describes and whose report is Request for Comments (RFC) 3535, two of the answers were that "It must be easy to do consistency checks of
configurations over time", to "determine the changes between two configurations", and that "A mechanism to dump
and restore configurations is a primitive operation needed by operators" ([RFC 3535 §3, Operator
Requirements](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)). A pre-check snapshot and a diff against Git
are both answers to that list.

**Where this lab fits.** This is the second lab of the window series in `ops-change`, after `chg-window-request`.
You run the pre-check for CHG-1001, find something wrong, trace it to the running configuration against Git, and
decide go or no-go. `chg-window-run` then carries the change out.

## Before you start

- `chg-window-request`: CHG-1001 is written, reviewed and approved (issue #5 in `ops/tracker`). Next lab starts each
  lab of this series from the reference state, so the numbers in this workbook are the ones you get.
- `chg-reading-window`: the pre-check, the go or no-go decision, and why a fault found before the work is a no-go.
- `bgp-ebgp` (optional): Border Gateway Protocol (BGP) sessions between two autonomous systems (AS). You need to know
  that a working session is in the Established state.

## Scenario

CHG-1001's window is open in name: it is approved, it is scheduled, priya knows. Before anything on `core2` is
touched, you take the pre-check, a snapshot of how the network is right now. If it is clean, you call go. If it is
not, you stop, whatever the clock says. Copperleaf's pre-check script is ready for you: `chg-check`.

| Node | Role | Addresses |
|---|---|---|
| `edge1` | Internet edge, AS 64500, external BGP (eBGP) to `isp1` (AS 64511) | lo `10.255.0.1`, eth2 `100.64.1.1/31` |
| `edge2` | Internet edge, AS 64500, eBGP to `isp2` (AS 64512) | lo `10.255.0.2`, eth2 `100.64.2.1/31`, peer `100.64.2.0` |
| `core1`, `core2` | the two cores, Open Shortest Path First (OSPF) area 0 | lo `10.255.0.3`, `10.255.0.4` |
| `isp1`, `isp2` | the providers, peering with each other on `100.64.0.0/31` | lo `10.255.1.1`, `10.255.1.2` |
| `web1`, `web2` | the shop | `198.51.100.10`, `198.51.100.74` |
| `cust1`, `cust2` | customers probing the shop every second | `203.0.113.10` (behind `isp1`), `192.0.2.10` (behind `isp2`) |
| `ctl`, `git` | your workstation, Gitea | `192.168.0.10`, `192.168.0.11` |

## Concepts for this lab

### A snapshot of "before"

A **pre-check** is a set of measurements taken just before the work, saved as a **snapshot**. It has two jobs. It
tells you whether it is safe to start. And it defines what "back to normal" will mean at the end: the post-check
runs the same measurements and compares. The National Institute of Standards and Technology (NIST) Special
Publication (SP) 800-53, control CM-3, notes that auditing changes "includes activities before and after changes
are made"; the snapshot is the before.

`chg-check pre CHG-1001` reads the four Copperleaf routers over Secure Shell (SSH), and the customers' probe record:

| What | Where it comes from | A clean answer |
|---|---|---|
| OSPF adjacencies | `show ip ospf neighbor json` on each router | every one `Full` |
| BGP sessions | `show bgp summary json` on each router | every one `Established` |
| routes selected | `show ip route json` | (kept for the comparison) |
| drained | `show running-config`: `max-metric`, `graceful-shutdown` | none |
| probe loss, last 60 s | `probe-history`, per customer: shop, web1, web2 | 0 % |

It saves the snapshot as `~/changes/CHG-1001/pre.json`, attaches it to the change request and comments a summary.

### Go or no-go

**Go** means: start the work now. Call it only if the pre-check is clean, the window is open and the people the
plan names can be reached. A pre-check that finds something already wrong is a **no-go**, even when the fault has
nothing to do with the change. Starting anyway mixes two problems. If customers complain during the window, nobody
can tell the change from the old fault, the rollback won't fix the old fault, and the network has less spare
capacity than the plan assumed.

### Drift: when a router no longer matches its record

A router's **running configuration** is what it is doing now. Copperleaf's record of what each router *should* run
is `routers/<router>.conf` in `netops/network`, reviewed and deployed by the pipeline. When the two differ, the
router has **drifted**: someone changed it by hand and the record never heard of it. SP 800-53's CM-6(2) lists the
responses to such an unauthorized change: "alerting designated organizational personnel, restoring established
configuration settings, or—in extreme cases—halting affected system processing".

A pre-check snapshot and a diff against Git answer two sides of the same question: one compares the network with
itself over time, the other with its record.

## Part 1 — The pre-check, and the decision it feeds

### Why

The plan says "chg-check pre; /go only if it is clean". The reason to run it now, and not trust that everything
was fine this morning, is that networks change between looks. The snapshot is only worth something if it is taken
right before the work.

### How

`chg-check pre CHG-1001` does the reading in the table above, prints a summary, saves `pre.json`, and posts the
same summary on CHG-1001, so the reviewer and priya see what you saw. `chg-watch --once` gives one line of what the
customers see over the last 30 seconds, the measurement the rollback trigger names.

```show
title: "CHG-1001's pre-check"
text: "The summary chg-check prints and posts on the change request."
simplifies: "Two commands; chg-watch's line is cut after the time (…) to fit."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-precheck, PYITE run 2026-12-27"}
simulate:
  - caption: "The snapshot: OSPF adjacencies, BGP sessions, routes and drains on the four routers. Read the BGP line."
    run:
      cmd: chg-check pre CHG-1001
      out: |
        attached pre.json to #5 (http://git:3000/attachments/baad7524-55a8-4fd8-9293-53a08301afa8)
        Snapshot 2026-12-28T04:13:39Z
        - OSPF adjacencies: 8, not Full: none
        - BGP sessions: 4, not Established: edge2→100.64.2.0 (isp2) Idle (Admin)
        - routes selected: edge1 22, edge2 22, core1 18, core2 18
        - drained: none
        - cust1 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        - cust2 probe loss, last 60 s: shop 3.4%, web1 15.3%, web2 23.7%
        saved /root/changes/CHG-1001/pre.json
      hl: {"not Established: edge2→100.64.2.0 (isp2) Idle (Admin)": bad}
  - caption: "The last lines are the customers: cust1 clean, cust2 losing probes to both web servers."
    run:
      hl: {"shop 3.4%, web1 15.3%, web2 23.7%": warn}
  - caption: "chg-watch reads the same record for the last 30 s. cust2's shop loss is over the 5 % the trigger names, before anyone has touched core2."
    run:
      cmd: chg-watch --once
      out: "04:14:04Z  … cust1   0.0% (0/30)   cust2  13.3% (4/30)   TRIGGER: over 5.0% (cust2 13.3%)"
      hl: {"TRIGGER: over 5.0% (cust2 13.3%)": bad}
```

**Predict.** CHG-1001 touches only `edge2 eth3`, `core2 eth2` and the spare pair. Should a problem on `edge2`'s
provider session stop it?

**Task 1.** Take the pre-check and read it:

```bash on:ctl
chg-check pre CHG-1001
chg-watch --once
ssh -n edge2 'show bgp summary'
```

`ssh -n edge2 '<command>'` logs in to `edge2` as `netops`, whose login shell is FRRouting's (FRR's) `vtysh`, and
runs that one command. `-n`: ssh reads no input, so the lines after it in the block still run. In
`show bgp summary`, the column `State/PfxRcd` holds a number of prefixes for a working session and the state's name
for any other.

**Task 2.** Call it: no-go, with the reason, on CHG-1001:

```bash on:ctl
chg comment "$(chg number CHG-1001)" "/no-go edge2's BGP session to isp2 is down (Idle, Admin) and cust2 loses probes: a fault from before CHG-1001. Fixing it under its own ticket first."
```

`/no-go <reason>` is the team's word for the decision (`ops/tracker`'s README). priya answers that the approval
stands.

### What happened

The pre-check found `edge2`'s session to `isp2` not `Established`, and `cust2` losing probes.

`Idle` is where the session's finite state machine (FSM) starts: "Initially, the BGP peer FSM is in the Idle state",
and in it the router "refuses all incoming BGP connections for this peer" (Request for Comments (RFC) 4271 §8.2.2). On
`edge2`, FRR shows `Idle (Admin)`: the session is down because its configuration says so, as Part 2 shows.

The Predict: yes. With `edge2`'s provider down, `isp2` reaches Copperleaf only through `isp1`, over the providers'
congested peering, so `cust2` already loses probes. Start CHG-1001 now, and the loss during the window belongs to
nobody: the trigger would fire on the old fault, and the rollback would not end it.

```show
title: "Why cust2 loses probes before anyone touches core2"
text: "edge2's session to isp2 is shut, so isp2 has only one way to the shop: through isp1."
simplifies: "One probe and its answer, drawn hop by hop; isp1's loss on the peering is in the lab's setup, a congested link between the providers."
simulate:
  - caption: "isp2 has no session with edge2, so it learned the shop's 198.51.100.0/24 only from isp1, over their peering."
    links: {edge2:eth2: down}
    ports: {edge2:eth2: {text: "Idle (Admin)", tone: bad}}
  - caption: "cust2's probe goes to isp2, across the peering to isp1, into edge1 and core1, to web1."
    send:
      - {path: [cust2, isp2, isp1, edge1, core1, web1], label: "GET /healthz", color: "#e8590c"}
  - caption: "The answer goes back the same way. Some packets are lost on the peering from isp1 toward isp2: the providers' link is congested."
    send:
      - {path: [web1, core1, edge1, isp1, isp2], label: "200 OK", color: "#c2255c", drop: "congested peering"}
  - caption: "With edge2's session up, isp2 would reach the shop directly through edge2, and the peering would not be on the path at all."
    ports: {isp1:eth2: {text: congested, tone: warn}}
```

```quiz
question: "The pre-check shows a BGP session down on edge2, and CHG-1001 only touches the edge2-core2 link. sam suggests going ahead because \"the change doesn't touch BGP\". What is wrong with that?"
choices:
  - text: "The fault is already costing customers probes; any loss in the window would mix with it, and the rollback wouldn't fix it"
    correct: true
    why: "The rollback trigger watches customer loss. With the old fault present it could fire on a good change, or hide a bad one."
  - text: "Nothing: the blast radius doesn't include BGP"
    why: "The blast radius is what the change could hurt. A fault already present changes how much any mistake hurts, and blurs the post-check."
  - text: "The pre-check must be repeated until the session comes back by itself"
    why: "A session shut in the configuration stays down. Waiting only uses up the window."
```

## Part 2 — Find the cause: the running configuration against Git

### Why

A no-go is not the end: you want the window back. To fix the fault you need its cause, and "the session is down"
is a symptom. The question is: was it shut on purpose, by whom, and does the record agree?

### How

Compare the router with its record. `ssh edge2 'show running-config'` is what `edge2` runs; `routers/edge2.conf` in
your clone `/root/network` is what it should run. FRR's `neighbor PEER shutdown` is the command that drops a
session and keeps its configuration: "When you want to preserve the configuration, but want to drop the BGP peer,
use this syntax" (FRR docs, BGP). Then look for a ticket that explains it: `ops/tracker` holds the team's work, not
only changes.

```show
title: "edge2 against its record"
text: "The same grep on the router and on the file in Git, then the ticket that explains the difference."
simplifies: "Each grep keeps the neighbor 100.64.2.0 lines, with line numbers (-n); the ticket's empty attachments line is left out and its two long lines are wrapped."
scene: {type: terminal, host: "root@ctl: /root/network", prompt: "#", from: "captured: chg-window-precheck, PYITE run 2026-12-24"}
simulate:
  - caption: "What edge2 runs: the lines for its isp2 neighbor."
    run:
      cmd: "ssh -n edge2 'show running-config' | grep -n 'neighbor 100.64.2.0'"
      out: |
        62: neighbor 100.64.2.0 remote-as 64512
        63: neighbor 100.64.2.0 description isp2
        64: neighbor 100.64.2.0 shutdown
        69:  neighbor 100.64.2.0 prefix-list ISP-IN in
        70:  neighbor 100.64.2.0 prefix-list ISP-OUT out
      hl: {"neighbor 100.64.2.0 shutdown": bad}
  - caption: "What Git says edge2 should run. The difference is one line, the shutdown."
    run:
      cmd: "grep -n 'neighbor 100.64.2.0' /root/network/routers/edge2.conf"
      out: |
        50: neighbor 100.64.2.0 remote-as 64512
        51: neighbor 100.64.2.0 description isp2
        58:  neighbor 100.64.2.0 prefix-list ISP-IN in
        59:  neighbor 100.64.2.0 prefix-list ISP-OUT out
      hl: {"51: neighbor 100.64.2.0 description isp2": warn}
  - caption: "OPS-311, last night: isp2's optic swap. jo shut the session for it, closed the ticket in the morning, and never opened it again."
    run:
      cmd: chg show 2
      out: |
        #2 [closed] OPS-311 isp2: optic swap on the edge2 circuit
        by jo, 2026-12-24T19:55:49Z  labels: ticket

        isp2's NOC (+1 555 0192) asks us to take our side of the edge2 circuit down while they swap
        a failing optic tonight, about 01:00-02:00 UTC.

        jo: I'll shut the BGP session to isp2 on edge2 while they work (ssh edge2), traffic goes
        through edge1 and isp1.

        --- jo, 2026-12-24T19:55:50Z
        isp2 swapped the optic at 01:40. Circuit is clean on their side. Closing.
      hl: {"jo: I'll shut the BGP session to isp2 on edge2": warn, "Closing.": info}
```

**Predict.** If you left `edge2` as it is and went on with CHG-1001, what would the pipeline's deploy of the
CHG-1001 pull request do to `edge2`'s session?

**Task 3.** Find the difference and its ticket, record the fault in a ticket of its own, restore the reviewed
configuration on `edge2`, and close the ticket:

```bash on:ctl
cd /root/network && git pull -q
ssh -n edge2 'show running-config' | grep 100.64.2.0
grep 100.64.2.0 routers/edge2.conf
chg show 2
cat > /tmp/ops-312.md <<'EOF'
Found by CHG-1001's pre-check: edge2's BGP session to isp2 (100.64.2.0) is Idle (Admin). edge2's running configuration has "neighbor 100.64.2.0 shutdown", which routers/edge2.conf in netops/network does not. It was shut for isp2's optic swap (OPS-311) and not reopened when isp2 finished. Since then isp2 reaches the shop only through isp1, and cust2 loses probes.

Fix: restore the reviewed configuration on edge2 (no neighbor 100.64.2.0 shutdown), so it matches Git again. Check: chg-check show, edge2's session Established and cust2's loss at 0 %.
EOF
chg open "OPS-312 edge2: BGP session to isp2 left shut after OPS-311" /tmp/ops-312.md ticket
ssh -n edge2 'configure terminal
router bgp 64500
 no neighbor 100.64.2.0 shutdown
end'
sleep 10; ssh -n edge2 'show bgp summary'
```

| Part | Meaning |
|---|---|
| `chg open TITLE FILE ticket` | an issue in `ops/tracker` with the label `ticket`: work for the network team, not a change request |
| `ssh edge2 'configure terminal …'` | the quoted text, line by line, typed into `edge2`'s `vtysh` |
| `router bgp 64500` | the BGP instance of AS 64500, where neighbor settings live |
| `no neighbor 100.64.2.0 shutdown` | remove the shutdown; the neighbor's other settings stay as they were |

Then record and close the ticket (`chg open` printed its number, `#6`):

```bash on:ctl
chg comment 6 "Restored: no neighbor 100.64.2.0 shutdown on edge2. Session Established; edge2 matches routers/edge2.conf again."
chg close 6
```

### What happened

`edge2`'s session to `isp2` came back to `Established` within seconds. In `show bgp summary` the `State/PfxRcd`
column now counts the prefixes `isp2` sends.

The Predict: the deploy sends `routers/edge2.conf`, which has no shutdown line, and FRR's `frr-reload.py` applies
only the difference: it would have opened the session in the middle of `core2`'s window. A change nobody reviewed
for CHG-1001, riding along with it. That is the other reason drift is a no-go: the next deploy decides for you.

Is typing on a router allowed here? You didn't make a new change: you restored what the reviewed record says, the
response CM-6(2) names, and you wrote it down in its own ticket first. A fix that went beyond Git, a new setting,
would need a change request of its own.

```quiz
question: "Why open OPS-312 instead of noting the fix in a comment on CHG-1001?"
choices:
  - text: "The fault and its fix are not part of CHG-1001; a ticket of their own keeps each record honest about what it changed and why"
    correct: true
    why: "CHG-1001's record should hold only CHG-1001's work. The next person who asks why edge2's session flapped finds OPS-312, linked to OPS-311."
  - text: "Gitea doesn't allow comments on an approved change"
    why: "It does; the team posts /go and /no-go there. The point is what each record is about."
  - text: "Tickets are faster to approve than changes"
    why: "OPS-312 needs no approval because it restores the reviewed configuration, not because tickets are faster."
```

## Part 3 — Pre-check again, then go

### Why

The fault is fixed, but the snapshot in `pre.json` still shows it. The post-check will compare against whatever
`pre.json` holds, so a snapshot with a fault in it would make the change look like it fixed something. Take it again,
once the customers' numbers have had time to settle.

### How

`chg-check` reads probe loss over the last 60 seconds, so wait until a whole minute has passed since the fix.
`chg-watch --for 60 --once` tells you: it exits 0 when no customer's loss over that minute is above 5 %.

```show
title: "The second pre-check"
text: "A minute after the fix: the customers, then the snapshot that CHG-1001 will be compared against."
simplifies: "Two commands; chg-watch over 30 s in the capture, where Task 4 asks for 60 s."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-precheck, PYITE run 2026-12-24"}
simulate:
  - caption: "The last 30 s: no customer over the trigger's 5 %."
    run:
      cmd: chg-watch --once
      out: "00:34:36Z  shop loss over the last 30s: cust1   0.0% (0/30)   cust2   0.0% (0/30)"
      hl: {"cust1   0.0%": ok, "cust2   0.0%": ok}
  - caption: "The snapshot again: every adjacency Full, every session Established, nothing drained, no loss. This is the before."
    run:
      cmd: chg-check pre CHG-1001
      out: |
        attached pre.json to #5 (http://git:3000/attachments/3c38a387-3cdc-4716-a202-3ac75e8bf85e)
        Snapshot 2026-12-25T00:34:41Z
        - OSPF adjacencies: 8, not Full: none
        - BGP sessions: 4, not Established: none
        - routes selected: edge1 22, edge2 22, core1 18, core2 18
        - drained: none
        - cust1 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        - cust2 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        saved /root/changes/CHG-1001/pre.json
      hl: {"not Established: none": ok, "drained: none": ok, "shop 0.0%, web1 0.0%, web2 0.0%": ok}
```

**Predict.** Should the first, faulty `pre.json` be kept somewhere?

**Task 4.** When `chg-watch` shows no customer over the trigger for a minute (it exits 0), take the pre-check again and call go:

```bash on:ctl
until chg-watch --for 60 --once; do sleep 10; done
chg-check pre CHG-1001
chg comment "$(chg number CHG-1001)" "/go pre-check clean (OPS-312 fixed edge2's session to isp2). Starting CHG-1001 in its window."
```

`until … do sleep 10; done` repeats `chg-watch --for 60 --once` every 10 seconds until it exits 0.

### What happened

`pre.json` now holds a clean snapshot, and CHG-1001 has a `/go` from you and priya's acknowledgment. The Predict: it
already is. `chg-check` attached each snapshot to the issue when it took it, so the first one, with the fault, is
in CHG-1001's record next to the `/no-go`. A reviewer can see what stopped the window and what it took to restart
it. The next lab does the work itself: drain `core2`, move the link, and compare.

```quiz
question: "The second pre-check is clean, but chg-watch over the last ten minutes shows cust1 at 0.2 %: one probe of 600 lost, some minutes ago. The trigger is \"over 5 % for 30 s\". Go or no-go?"
choices:
  - text: "Go: the snapshot taken just now is clean, and the trigger is not crossed"
    correct: true
    why: "The pre-check asks how the network is now, and the trigger was agreed in review so that nobody has to judge small numbers in the window. One old lost probe is neither a fault nor a crossing."
  - text: "No-go: any loss is a fault"
    why: "Then a single dropped probe, long past, would stop every change. A fault is something the snapshot still shows."
  - text: "Go, and lower the trigger to 0.2 % to be safe"
    why: "Changing the trigger in the window brings back the argument the review settled; a new threshold is a new review."
```

## Summary

- You took the pre-check just before the work, because networks change between looks and the snapshot defines "back to normal".
- It found edge2's session to isp2 shut, so you called no-go, although CHG-1001 doesn't touch that session.
- Starting on top of an old fault mixes two problems: nobody can tell them apart, and the rollback fixes only one.
- You found the cause by comparing the running configuration with Git, and the reason in an older ticket.
- You restored the reviewed configuration under a ticket of its own; a setting that isn't in Git would have needed a change request.
- Left alone, the drift would have been undone by CHG-1001's own deploy, in the middle of its window.
- You took a second, clean snapshot before calling go, because the post-check compares with whatever the snapshot holds.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Pre-check | a set of measurements taken just before the work | A snapshot of "before" |
| Snapshot | the saved measurements, which the post-check is compared with | A snapshot of "before" |
| Go | the decision to start now: clean pre-check, open window, the people in the plan reachable | Go or no-go |
| No-go | the decision not to start, also for a fault unrelated to the change | Go or no-go |
| Running configuration | what a router is doing now, as opposed to what its record says | Drift: when a router no longer matches its record |
| Drift | a difference between a router and its reviewed record, made by hand and never recorded | Drift: when a router no longer matches its record |
| Idle (Admin) | how FRR shows a BGP session that its own configuration keeps down | Part 1 — The pre-check, and the decision it feeds |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check chg-window-precheck
```

## Security lens

- A session shut by hand and never reopened is drift, and drift hides. Compare each router's running configuration
  with Git regularly, not only before a change: `ssh edge2 'show running-config'` against `routers/edge2.conf`.
- Every SSH login to a router uses a key, and `netops` logs in to `vtysh` only. Who typed `neighbor 100.64.2.0
  shutdown` is in the ticket, not in the router: a shared account makes the ticket the only record.
- `chg-check` attaches every snapshot to its change request. Keep them: during an incident they answer "what did
  the network look like before the change?".

## Further consideration

1. jo shut the session for a provider's maintenance and closed the ticket without reopening it. What would you
   add to the team's ticket for maintenance on a circuit so that the restore can't be forgotten?
2. The pipeline would have undone the drift as a side effect of CHG-1001's deploy. Should a deploy refuse to run
   when a router has drifted from Git, or fix the drift quietly? What does each choice cost?


## Reference

- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), control text from [NIST's OSCAL catalog](https://github.com/usnistgov/oscal-content): CM-3 discussion, auditing includes activities before and after changes (Concepts); CM-6(2) responses to unauthorized changes, restoring established configuration settings (Concepts, Part 2)
- [RFC 3535, Overview of the 2002 IAB Network Management Workshop](https://www.rfc-editor.org/rfc/rfc3535.html) (Juergen Schoenwaelder, May 2003): §3 Operator Requirements 7 (dump and restore configurations) and 8 (consistency checks of configurations over time, the changes between two configurations) (Introduction)
- [RFC 4271 §8.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-8.2.2): the Idle state, where a session starts and refuses incoming connections (Part 1)
- [FRR 10.4 documentation, BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): `neighbor PEER shutdown`, drop the peer and keep its configuration; `show bgp summary` and its State/PfxRcd column (Parts 1 and 2)
- [Google SRE Workbook, Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/): precision, the share of detected events that were significant (taught in the request lab, Part 2)
- This series' tools on `ctl` (`configs/ctl.sh`): `chg-check`'s snapshot (its docstring lists what it reads), `chg-watch`'s window and exit codes, `chg`'s commands (Parts 1–3).
