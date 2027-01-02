# Follow a runbook by hand, and find the step that no longer matches

## Introduction

**Where the module stands.** `rb-primer` told the module's story: a runbook is the written steps for one
operations task, with the output each step should show, and most of the ideas behind it come from
Google's *Site Reliability Engineering* (SRE) book. This is the first lab where you use one.

**The problem this lab is about.** A runbook is right on the day it was last tested. After that the
network changes and the runbook often doesn't. Google's SRE Workbook puts it plainly: details in playbooks
"go out of date at the same rate as production environment changes" ([SRE Workbook, ch.
8](https://sre.google/workbook/on-call/)). The person following the runbook is the one who finds out,
usually on a day when something is already wrong. What protects them is the habit of comparing every
step's output with the output the runbook expects, and stopping when neither matches.

**Where it's used today.** Runbooks followed by hand are still the ordinary kind. PagerDuty's guide lists
them first of its three types: manual runbooks, "step-by-step instructions followed by the operator"
([PagerDuty, What is a runbook?](https://www.pagerduty.com/resources/automation/learn/what-is-a-runbook/)).
The other two types add automated steps, which this module reaches in `rb-run-automate`.

**Where this lab fits.** This is the first of five labs in the `rb-run` series, after the two readings
`rb-primer` and `rb-reading-safety`. You follow priya's runbook for an Internet Service Provider (ISP) that
no longer sees the shop's prefix, and find the step that describes another network. The next lab,
`rb-run-fix`, fixes that step in a pull request; `rb-run-write` then writes a new runbook from scratch.

## Before you start

- `rb-primer`: what a runbook is, its parts, and the loop you run at every step: match, branch, or stop. This lab
  is that loop, for real, on one ticket.
- Basic routing with the Border Gateway Protocol (BGP): a session between two routers, and a prefix announced
  over it. The Concepts explain the rest: prefix lists, what a router sends a neighbor, and how a path is chosen.
- `bash-git`: the shell on `ctl`. Nothing in this lab needs Git yet; `rb-run-fix` does.

## Scenario

Copperleaf Outfitters sells outdoor gear from a small web shop. Its network is one autonomous system (AS), AS 64500,
with two edge routers, each with a Border Gateway Protocol (BGP) session to its own Internet Service Provider (ISP):
`edge1` to `isp1` (AS 64511), `edge2` to `isp2` (AS 64512). Both edges announce the shop's address block,
`198.51.100.0/24`, so customers of either ISP come in through their own ISP's circuit.

This morning priya, who owns the shop, opened ticket 1 in the tracker `ops/tracker`:

```text
isp2 doesn't see our prefix 198.51.100.0/24

isp2's NOC called: since this morning they get our 198.51.100.0/24 only through isp1, not from us directly on
the edge2 circuit. Customers on isp2 still reach the shop (through isp1), so nothing is down, but we have one way
in instead of two.

Please follow runbooks/isp-prefix-missing.md in netops/network and fix it. Note in this ticket what you found.
```

A Network Operations Center (NOC) is the team at an ISP that watches its network around the clock. Nothing is
down, so this is not an emergency, but the shop has lost its spare way in: if `isp1` or `edge1` failed now, `isp2`'s
customers would lose the shop. You take the ticket. The team has a runbook for exactly this, written by priya
in October after the last time it happened. You follow it by hand from `ctl`, your workstation.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | your workstation: `ssh <router> '<command>'` runs one command in that router's FRRouting (FRR) | `eth1` `192.168.0.10/24` |
| `git` | Gitea on `http://git:3000/` (the runbooks in `netops/network`, the tickets in `ops/tracker`), and the colleagues' bots | `eth1` `192.168.0.11/24` |
| `edge1` | FRR 10.4, AS 64500, eBGP to `isp1`, iBGP to `edge2` | loopback `10.255.0.1`, `eth1` `192.168.0.1/24`, `eth2` `100.64.1.1/31`, `eth3` `10.0.0.0/31`, `eth4` `10.0.0.6/31` |
| `edge2` | FRR 10.4, AS 64500, eBGP to `isp2`, iBGP to `edge1` | loopback `10.255.0.2`, `eth1` `192.168.0.2/24`, `eth2` `100.64.2.1/31`, `eth3` `10.0.0.2/31`, `eth4` `10.0.0.7/31` |
| `core1` | FRR 10.4, shop local area network (LAN) A `198.51.100.0/26` | loopback `10.255.0.3`, `eth1` `192.168.0.3/24`, `eth2` `10.0.0.1/31`, `eth3` `10.0.0.4/31`, `eth4` `198.51.100.1/26` |
| `core2` | FRR 10.4, shop LAN B `198.51.100.64/26` | loopback `10.255.0.4`, `eth1` `192.168.0.4/24`, `eth2` `10.0.0.3/31`, `eth3` `10.0.0.5/31`, `eth4` `198.51.100.65/26` |
| `isp1` | FRR 10.4, AS 64511, customers `203.0.113.0/24`, peers with `isp2` | `eth1` `100.64.1.0/31`, `eth2` `100.64.0.0/31`, `eth3` `203.0.113.1/24` |
| `isp2` | FRR 10.4, AS 64512, customers `192.0.2.0/24`, peers with `isp1` | `eth1` `100.64.2.0/31`, `eth2` `100.64.0.1/31`, `eth3` `192.0.2.1/24` |
| `web1`, `web2` | the shop's web servers (nginx), health check `/healthz` | `198.51.100.10` behind `core1`, `198.51.100.74` behind `core2` |
| `cust1`, `cust2` | a customer of `isp1` and one of `isp2`, each asking both web servers every second (ops-probe) | `203.0.113.10`, `192.0.2.10` |

A BGP session to another AS is external BGP (eBGP). Inside AS 64500 the four routers run Open Shortest Path First (OSPF); the two edges also run internal BGP (iBGP)
between their loopbacks. The ops LAN `192.168.0.0/24` through `sw1` is for management only:
`ctl` reaches the routers' Secure Shell (SSH) servers there, and nothing is routed over it.

## Concepts for this lab

### Following a runbook: compare, then decide

A runbook step is a command and the output you should see when all is well (`rb-primer`, "The parts of a
runbook"). Following it is a loop you run at every step: run the command, compare what you see with the
expected output, then go on, take a branch the runbook names, or stop.

The comparison is the whole skill, and it has a subtlety this lab is built around. When you follow a runbook
*because something is broken*, some steps are supposed to show something other than "all is well": that is the
fault showing itself. A good runbook says so ("when it is missing, step 3 shows why"). So at each step there are
really three answers:

| What you see | What it means | What you do |
|---|---|---|
| the expected output | this part of the network is as the runbook assumes | next step |
| something the runbook names (a decision point, or its text says "when it is missing…") | the fault, as the runbook foresaw it | follow what the runbook says for it |
| something the runbook doesn't account for at all | the runbook describes a network that isn't this one | stop; note the step; escalate or find out why before changing anything |

The third case is a **stale runbook**: the network changed and nobody changed the runbook.

The danger is not the
step that mismatches, which only reads. It is the steps after it, which change things and were written for the
network the runbook remembers.

### What a prefix list is

A **prefix list** is a named, ordered list of rules that each match a range of addresses: `permit` or `deny`
a prefix, with an optional `le`/`ge` to match longer ones too. FRR evaluates the rules from the lowest sequence
number (`seq`) up; "the matching will stop once any rule has been applied", and when a defined list has no
matching rule, "default deny is applied" (FRR docs, prefix lists). Rules are written one per command:

```text
ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24
```

| Part | Meaning |
|---|---|
| `ISP-OUT` | the list's name; any command that names it adds to it, or **creates it** if there is none by that name |
| `seq 10` | the rule's place in the list; writing the same `seq` again replaces that rule |
| `permit 198.51.100.0/24` | match exactly this prefix (no `le`, so not the /25s or /26s inside it) |

A BGP neighbor uses a list with `neighbor 100.64.2.0 prefix-list ISP-OUT out` under `address-family ipv4
unicast`: only routes the list permits go out to that neighbor. Every other route meets the implicit deny.

Why filter what you send at all? Because a network that sends an ISP everything it knows can become a path
between two ISPs that nobody pays it to be. The Internet Engineering Task Force (IETF)'s operational advice for a
"leaf" network like Copperleaf is that it "will only announce its local routes", and that listing the allowed
prefixes and denying the rest "is sufficient" (Request for Comments (RFC) 7454 §6.3.2, §6.2.1.2). That is exactly `ISP-OUT`: one permit,
for the shop's /24.

That advice is a Best Current Practice (BCP): it records "the best way to perform some operations" rather
than a protocol to implement ([RFC 2026 §5](https://www.rfc-editor.org/rfc/rfc2026.html#section-5); more in
the fold below).

<details class="deeper"><summary>Going deeper: where the advice came from</summary>

The advice behind the shop's outbound prefix list is BCP 194, written by Jerome Durand, Ivan Pepelnjak and
Gert Doering and published in February 2015 ([RFC 7454](https://www.rfc-editor.org/rfc/rfc7454.html)). A BCP
goes through the same consensus process as a standard. The IETF's reasoning is that an Internet run by many
organizations needs operators to "follow some common guidelines" ([RFC 2026
§5](https://www.rfc-editor.org/rfc/rfc2026.html#section-5)).

</details>

Two FRR habits matter in this lab. First, each routing daemon keeps its own copy of the prefix lists, so
`show ip prefix-list` answers three times: once for `ZEBRA` (the daemon that holds the routing table), once for
`OSPF`, once for `BGP`. Second, FRR doesn't print anything when it accepts a configuration command, and it
doesn't ask "did you mean the list that already exists?": a new name is simply a new list.

### What a BGP router sends, and how to read it

A BGP router keeps, per neighbor, the set of routes it has chosen to send after its outbound policy: RFC 4271
calls it the Adj-RIB-Out, the routing information base (RIB) "out" for that peer (RFC 4271 §3.2). FRR shows it
with `show bgp ipv4 unicast neighbors <peer> advertised-routes`, the routes "permitted by outbound policy and
advertised to this peer" (FRR docs, BGP, show bgp … advertised-routes). The summary has a count of it, the
column `PfxSnt`.

When you change an outbound policy, the routes already sent don't change by themselves in every case; `clear bgp
ipv4 unicast 100.64.2.0 soft out` asks FRR to "clear peer using soft reconfiguration" in the outbound direction:
it works out the Adj-RIB-Out again through the policy as it is now and sends the difference, without resetting
the session (FRR docs, BGP, clear bgp … soft). The session stays up; only UPDATE messages, which announce or
withdraw routes, cross the link.

On the ISP's side, BGP picks one best path per prefix. Among paths that are otherwise equal, a shorter AS path
wins (FRR docs, BGP, Route Selection, step 5, "Prefer shortest hop-count AS_PATHs"). `isp2` can reach
`198.51.100.0/24` two ways: straight from `edge2` (AS path `64500`), or through `isp1` (AS path `64511 64500`).
The direct one is shorter, so when `edge2` sends the prefix, it wins.

## Part 1 — Steps 1 and 2: the symptom the runbook expects

### The idea

Open the runbook in Gitea, or read it on `ctl`:

```bash on:ctl
less /root/network/runbooks/isp-prefix-missing.md
```

It has five steps: is the session up, what do we send, does the outbound prefix list permit our prefix, correct
the list, send the routes again. Steps 1 to 3 only read. Steps 4 and 5 change `edge2`. That split is worth
noticing before you start: a mismatch anywhere in 1 to 3 costs nothing, as long as you stop before 4.

**Predict.** The ticket says `isp2` gets the prefix only through `isp1`. Before you run step 1: will the BGP session
from `edge2` to `isp2` be up? What will `PfxSnt` say?

Run steps 1 and 2 as the runbook writes them (the workbook adds `-n` to the first `ssh`, explained below), and compare each output with its
expected output, line by line:

```bash on:ctl
ssh -n edge2 'show bgp summary'
ssh edge2 'show bgp ipv4 unicast neighbors 100.64.2.0 advertised-routes'
```

| Part | What it does |
|---|---|
| `ssh edge2` | logs in to `edge2` as `netops`, with your key; `~/.ssh/config` on `ctl` sets the user |
| `-n` | ssh reads no input, so the rest of the block still runs when you paste several lines at once (without it, ssh would read the next lines as its input) |
| `'show bgp summary'` | the account's login shell is FRR's `vtysh`, so the quoted text runs as an FRR command and SSH prints its output |
| `neighbors 100.64.2.0 advertised-routes` | what `edge2` sends `isp2` (`100.64.2.0` is `isp2`'s end of the circuit) |

```show
title: "Steps 1 and 2: what the runbook expects, and what edge2 says"
text: "The runbook's expected output on the left, today's output on the right. Both differ, and the runbook foresaw both."
simplifies: "The summary is trimmed to its column header and its two neighbor lines, without the message and queue counters (MsgRcvd to OutQ); the runbook's own '...' stands for counters that change from run to run."
scene:
  - type: terminal
    id: book
    host: "runbooks/isp-prefix-missing.md"
    prompt: "expected:"
    from: "netops/network, runbooks/isp-prefix-missing.md (priya, 2026-10-14)"
  - type: terminal
    id: ctl
    host: "root@ctl"
    prompt: "#"
    from: "rb-run-follow at start (the fault in place), Yoga VM trial, FRR 10.4.1"
simulate:
  - caption: "Step 1. The runbook expects isp2's line with a number under State/PfxRcd (the session is up) and PfxSnt 1. edge2's session is up too: it received 2 prefixes from isp2."
    run:
      book:
        cmd: "ssh edge2 'show bgp summary'"
        out: |
          Neighbor        V         AS  Up/Down State/PfxRcd   PfxSnt Desc
          100.64.2.0      4      64512 ... 2        1 isp2
        hl: {"2        1 isp2": ok}
      ctl:
        cmd: "ssh edge2 'show bgp summary'"
        out: |
          Neighbor        V         AS  Up/Down State/PfxRcd   PfxSnt Desc
          10.255.0.1      4      64500  00:01:22            2        2 edge1
          100.64.2.0      4      64512  00:01:33            2        0 isp2
        hl: {"2        0 isp2": warn}
  - caption: "But PfxSnt is 0: edge2 sends isp2 nothing. The runbook's text says PfxSnt is 1 'when all is well', so 0 is the symptom it was written for, not a surprise."
    run:
      ctl:
        hl: {"0 isp2": bad}
  - caption: "Step 2. The runbook expects our /24 in what edge2 sends. Today the command prints nothing at all. Its text foresaw that too: 'when it is missing, step 3 shows why'. So go on to step 3."
    run:
      book:
        cmd: "ssh edge2 'show bgp ipv4 unicast neighbors 100.64.2.0 advertised-routes'"
        out: |2
               Network          Next Hop            Metric LocPrf Weight Path
           *>  198.51.100.0/24  0.0.0.0                  0         32768 i
          ...
          Total number of prefixes 1
        hl: {"198.51.100.0/24": ok}
      ctl:
        cmd: "ssh edge2 'show bgp ipv4 unicast neighbors 100.64.2.0 advertised-routes'"
        out: ""
```

### What happened

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.255.0.1      4      64500         8         8        4    0    0 00:01:22            2        2 edge1
100.64.2.0      4      64512        14         6        4    0    0 00:01:33            2        0 isp2
```

The Predict: the session is up. `State/PfxRcd` shows `2`, a count of prefixes received, which only an
Established session has; a session that is down shows its state there instead (`Active`, `Idle`, `Connect`).
`isp2` sends `edge2` its own customers' `192.0.2.0/24` and `isp1`'s `203.0.113.0/24`. What is missing is the other
direction: `PfxSnt 0`.

Step 2 prints nothing, not even a header. FRR prints the table only when there is a route in it, so an empty
Adj-RIB-Out is an empty answer. `edge2` has `198.51.100.0/24` in its own BGP table (it sends it to `edge1`: `PfxSnt
2` on that line), and it sends `isp2` nothing. Something between the table and `isp2` filters it: the outbound
policy.

Neither output is the "all is well" output, and you were right to go on anyway. Step 1's text says `PfxSnt` is 1
*when all is well*, and step 2's text says what to do when the prefix is missing. That is a runbook doing its job:
it foresaw the symptom and points you to the next step. Contrast that with what step 3 is about to do.

```quiz
question: "Step 1 printed PfxSnt 0 where the expected output shows 1. Why is that not a reason to stop?"
choices:
  - text: "The runbook's own text names it: 1 is the value when all is well, and the ticket says all is not well"
    correct: true
    why: "An output the runbook foresees is a branch, not a mismatch; the fault is supposed to show up here."
  - text: "Counters in expected output never matter"
    why: "Counters that change from run to run are written as '...'; PfxSnt 1 was written out on purpose."
  - text: "Because the session is up, every other column is irrelevant"
    why: "The session being up is half of step 1; PfxSnt 0 is the half that tells you where the fault is."
```

## Part 2 — Step 3: the step that describes another network

### The idea

Step 3 asks whether the outbound prefix list permits the shop's prefix. Its expected output is three copies of
the list `TO-ISP2` with one rule, `seq 10 permit 198.51.100.0/24`. Whatever today's output is, it should be one of
two things: that list with the right rule (then the list is not the problem), or that list with a wrong rule (then
step 4 fixes it). The runbook has no third case.

**Predict.** What does FRR print for `show ip prefix-list` with a name that doesn't exist? An error with a failing
exit code, or something else?

**Task 1.** Run step 3 as written, then write down where the run left the runbook (below):

```bash on:ctl
ssh edge2 'show ip prefix-list TO-ISP2'
```

```show
title: "Step 3: the output the runbook has no case for"
text: "Left, the runbook's expected output; right, edge2. Then the list edge2 really uses."
simplifies: "Each output is shown whole; the exit codes come from the same run (rc 0 for all three commands)."
scene:
  - type: terminal
    id: book
    host: "runbooks/isp-prefix-missing.md"
    prompt: "expected:"
    from: "netops/network, runbooks/isp-prefix-missing.md (priya, 2026-10-14)"
  - type: terminal
    id: ctl
    host: "root@ctl"
    prompt: "#"
    from: "rb-run-follow at start (the fault in place), Yoga VM trial, FRR 10.4.1"
simulate:
  - caption: "The runbook expects the list TO-ISP2 with one rule permitting our /24, once per daemon."
    run:
      book:
        cmd: "ssh edge2 'show ip prefix-list TO-ISP2'"
        out: |
          ZEBRA: ip prefix-list TO-ISP2: 1 entries
             seq 10 permit 198.51.100.0/24
          OSPF: ip prefix-list TO-ISP2: 1 entries
             seq 10 permit 198.51.100.0/24
          BGP: ip prefix-list TO-ISP2: 1 entries
             seq 10 permit 198.51.100.0/24
        hl: {"BGP: ip prefix-list TO-ISP2: 1 entries": ok}
  - caption: "edge2 has no list by that name. vtysh asks each daemon and each says it can't find it; the command still exits with 0. This is neither the expected output nor anything the runbook names: stop here."
    run:
      ctl:
        cmd: "ssh edge2 'show ip prefix-list TO-ISP2'"
        out: |
          % Can't find specified prefix-list
          % Can't find specified prefix-list
          % Can't find specified prefix-list
        hl: {"% Can't find specified prefix-list": bad}
  - caption: "Stopping means not running step 4, not giving up. Read what edge2 does have: the session to isp2 uses a list called ISP-OUT."
    run:
      ctl:
        cmd: "ssh edge2 'show running-config' | grep prefix-list"
        out: |
          ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/25
          ip prefix-list ISP-IN seq 10 deny 198.51.100.0/24 le 32
          ip prefix-list ISP-IN seq 20 permit 0.0.0.0/0 le 24
            neighbor 100.64.2.0 prefix-list ISP-IN in
            neighbor 100.64.2.0 prefix-list ISP-OUT out
        hl: {"neighbor 100.64.2.0 prefix-list ISP-OUT out": info}
  - caption: "And ISP-OUT permits 198.51.100.0/25, half of the shop's block. Our route is the /24, which no rule matches, so the implicit deny drops it: the fault."
    run:
      ctl:
        hl: {"ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/25": bad}
```

### What happened

```text
% Can't find specified prefix-list
% Can't find specified prefix-list
% Can't find specified prefix-list
```

The Predict: no error code. The command exits with 0 and prints one line per daemon. A script that trusts exit
codes would sail past this; only comparing the output with the expected output catches it.

This is the third kind of answer from the Concepts table. The expected output assumes a list that isn't there,
and nothing in the step says what to do then. The runbook's picture of `edge2` is wrong, so every step after this
one was written for a router you are not looking at. Before you change anything, find out why.

The published
documentation in `netops/docs` keeps a change history in `devices.md`. Read it from `ctl`:

```bash on:ctl
curl -sS -H "Authorization: token $(cat ~/.config/gitea/token)" http://git:3000/api/v1/repos/netops/docs/raw/devices.md | tail -n 3
```

```text
Change history:
- 2026-11-18 (CHG-0412, jo): edges' outbound prefix lists renamed to one name on both, ISP-OUT (were TO-ISP1 on
  edge1, TO-ISP2 on edge2).
```

So the runbook went stale on November 18th, a month after priya wrote and tested it (its `Last tested:` line
says 2026-10-14). The rename was a good change, one name on both edges, and it broke a document nobody thought of.
That is the usual way runbooks rot: not wrong when written, wrong after the network moved on.

Write down where the run left the runbook's script, in `~/runbook-run.md` on `ctl`. Say
which step's output didn't match, what it printed, and what you found instead. Something like:

```bash on:ctl
cat > ~/runbook-run.md <<'EOF'
# runbooks/isp-prefix-missing.md, followed for ops/tracker #1

- Step 1: session to isp2 up, PfxSnt 0: the symptom the runbook expects.
- Step 2: edge2 advertises nothing to isp2: the symptom; the text says step 3 shows why.
- Step 3: did not match. show ip prefix-list TO-ISP2 prints "% Can't find specified prefix-list" (x3).
  The list was renamed ISP-OUT (CHG-0412, 2026-11-18). ISP-OUT seq 10 permits 198.51.100.0/25, not our /24.
EOF
```

This note is what `rb-run-fix` starts from: the runbook gets fixed at exactly the step that failed.

### Step 4 as written: a change that "works" and does nothing

Step 4 reads:

```text
ssh edge2 'configure terminal
ip prefix-list TO-ISP2 seq 10 permit 198.51.100.0/24'
```

with the expected output "nothing: FRR prints nothing when it takes a command". Picture someone tired at 3 a.m.
who skipped the comparison in step 3. They run step 4, it prints nothing, which is exactly what it expects, and
they move on. Here is what it did on `edge2` in the trial:

```show
title: "Step 4 as written, run against today's edge2"
text: "The step 'succeeds' and changes nothing that matters."
simplifies: "Outputs trimmed to the BGP daemon's copy of each list. The trial removed TO-ISP2 again straight after."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "rb-run trial on the Yoga VM (rbt), FRR 10.4.1, before the fix"}
simulate:
  - caption: "Step 4's command, as written. FRR takes it without a word, and the exit code is 0: exactly the 'expected output'."
    run:
      cmd: |
        ssh edge2 'configure terminal
        ip prefix-list TO-ISP2 seq 10 permit 198.51.100.0/24'
      out: ""
  - caption: "There was no list TO-ISP2, so FRR made one. It now exists, with the right rule in it."
    run:
      cmd: "ssh edge2 'show ip prefix-list TO-ISP2'"
      out: |
        BGP: ip prefix-list TO-ISP2: 1 entries
           seq 10 permit 198.51.100.0/24
      hl: {"BGP: ip prefix-list TO-ISP2: 1 entries": warn}
  - caption: "But no neighbor uses TO-ISP2. The session to isp2 still filters through ISP-OUT, which still permits only the /25: isp2 still gets nothing."
    run:
      cmd: "ssh edge2 'show ip prefix-list ISP-OUT'"
      out: |
        BGP: ip prefix-list ISP-OUT: 1 entries
           seq 10 permit 198.51.100.0/25
      hl: {"seq 10 permit 198.51.100.0/25": bad}
```

Two things went wrong in that step, and both are worth remembering. The name was stale, and FRR, like most
router operating systems, creates a list when you name one that doesn't exist, so a typo or an old name is never
an error. And the expected output was *empty*: a step that expects nothing can't tell success from a change that
missed. A safer step would show the list after changing it, so that its expected output proves the change landed
where it should. `rb-run-fix` makes step 4 like that.

**Task 2.** Fix the fault on the list the session really uses, take away any `TO-ISP2` a stale step 4 left
behind, and send the routes to `isp2` again. Check first that you are changing the list the session uses:

```bash on:ctl
ssh -n edge2 'show running-config' | grep 'neighbor 100.64.2.0 prefix-list'
ssh -n edge2 'configure terminal
ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24'
ssh -n edge2 'show ip prefix-list ISP-OUT'
ssh edge2 'clear bgp ipv4 unicast 100.64.2.0 soft out'
```

| Line | What it does |
|---|---|
| `grep 'neighbor 100.64.2.0 prefix-list'` | which lists the session to `isp2` uses, in and out: change only the one marked `out` |
| `configure terminal` then the rule | several lines in one quoted SSH command run one after the other, as if typed; `seq 10` replaces the /25 rule |
| `show ip prefix-list ISP-OUT` | the proof: the rule now permits `198.51.100.0/24` |
| `clear bgp ipv4 unicast 100.64.2.0 soft out` | step 5 of the runbook: work out what to send `isp2` again, through the new list, without resetting the session |

If you did run step 4 as written, `ssh edge2 'show ip prefix-list'` lists `TO-ISP2`. Remove it, so the next
person doesn't find a list that looks important and isn't:

```bash on:ctl
ssh -n edge2 'configure terminal
no ip prefix-list TO-ISP2'
```

```show
title: "Live: the UPDATE edge2 sends after the soft clear"
text: "Start this card, then run the clear (Task 2). One UPDATE for 198.51.100.0/24 crosses edge2–isp2."
live:
  link: edge2:eth2
  filter: BGP
  match: UPDATE
```

### What happened

```text
BGP: ip prefix-list ISP-OUT: 1 entries
   seq 10 permit 198.51.100.0/24
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  198.51.100.0/24  0.0.0.0                  0         32768 i
 * i 198.51.100.0/24  0.0.0.0                  0         32768 i

Total number of prefixes 1
```

That is step 2 again, and now it matches its expected output. The second line, marked `i`, is the copy `edge1`
sends `edge2` over iBGP; only the best (`>`) goes to `isp2`, and the total is 1. Run step 1 again too: `PfxSnt`
for `isp2` is `1`. The session never went down: the soft clear sent one UPDATE and nothing else.

Notice what you did that the runbook didn't: you read before you wrote (`grep` for the list in use), and you
showed the list after writing. Neither is clever. Both turn a change you hope landed into one you saw land.

```quiz
question: "Why did 'ssh edge2 'configure terminal / ip prefix-list TO-ISP2 seq 10 permit 198.51.100.0/24'' succeed?"
choices:
  - text: "Naming a prefix list that doesn't exist creates it; FRR accepts the command and prints nothing"
    correct: true
    why: "A list is created by the first rule that names it, so an old name or a typo is a new list, not an error."
  - text: "FRR renamed TO-ISP2 to ISP-OUT automatically"
    why: "Nothing links the two names; the trial showed TO-ISP2 as its own list, used by no neighbor."
  - text: "It didn't succeed: the command failed and FRR hid the error"
    why: "It exited with 0 and the list exists afterward; it just isn't the list the session uses."
```

```quiz
question: "Which change to step 4 would have caught the stale name, whoever ran it?"
choices:
  - text: "Show the prefix list after changing it, and expect the corrected rule in that output"
    correct: true
    why: "Then a change to the wrong list leaves the real list unchanged, and the output visibly doesn't match."
  - text: "Run it twice"
    why: "Running it twice creates the same unused list twice; nothing in its output changes."
  - text: "Add 'write memory' after it"
    why: "That saves the wrong list to the startup configuration; it proves nothing about the session's list."
```

## Part 3 — Verify from the customer's side, and tell priya

### The idea

The runbook's Verify section asks for two things: step 2 again (done), and the shop answering a customer of
`isp2`. Both matter, for different reasons. Step 2 proves `edge2` sends the prefix; only the customer's side
proves that `isp2` took it and that traffic now uses the direct way in. A fix verified only on the router you
changed is a fix verified by the person who made it.

```show
title: "How isp2's customers reach web2, before and after the fix"
text: "Step through it on the lab's topology: the path cust2's packets take to web2, from traceroute."
simplifies: "One packet per path; the replies, the OSPF inside AS 64500 and the probes to web1 are left out. Hops as traceroute printed them."
simulate:
  - caption: "Before: edge2 sends isp2 nothing, so isp2's only path to 198.51.100.0/24 is through isp1 (AS path 64511 64500). cust2's packets go isp2, isp1, edge1, core1, core2, web2."
    send:
      - path: [cust2, isp2, isp1, edge1, core1, core2, web2]
        label: "to web2 via isp1"
        color: "#e8590c"
  - caption: "The fix: edge2's ISP-OUT now permits the /24, and the soft clear sends isp2 an UPDATE for it with AS path 64500."
    send:
      - from: edge2
        to: isp2
        label: "UPDATE 198.51.100.0/24"
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "64500", NEXT_HOP: 100.64.2.1}
  - caption: "isp2 has two paths now, and the direct one has the shorter AS path, so it becomes best. cust2's packets go isp2, edge2, core2, web2."
    send:
      - path: [cust2, isp2, edge2, core2, web2]
        label: "to web2 via edge2"
        color: "#e8590c"
```

**Task 3.** Verify from `cust2`, look at `isp2`'s paths, and note on priya's ticket what you found and did:

```bash on:cust2
curl -s http://198.51.100.74/healthz
traceroute -n 198.51.100.74
```

Then run **isp2's paths to the shop** from **Tests**, and comment on the ticket from `ctl`:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" \
  -X POST http://git:3000/api/v1/repos/ops/tracker/issues/1/comments \
  -d "$(jq -n --arg b "Cause: edge2's ISP-OUT permitted 198.51.100.0/25, not our /24, so edge2 sent isp2 nothing. Fixed ISP-OUT seq 10, soft clear out to isp2. isp2's best path is direct from edge2 again; cust2 reaches web2 through edge2. The runbook is stale at step 3 (TO-ISP2, renamed ISP-OUT in CHG-0412); fixing it next." '{body: $b}')" \
  | jq -r '"comment \(.id) on ops/tracker #1"'
```

| Part | What it does |
|---|---|
| `traceroute -n 198.51.100.74` | each router on the way to `web2`, by address (`-n`: no name lookups) |
| `~/.config/gitea/token` | your Gitea access token, made for `ctl` when the lab started |
| `/repos/ops/tracker/issues/1/comments` | Gitea's application programming interface (API) for the comments on issue 1 of `ops/tracker`; a POST adds one |
| `jq -n --arg b "…" '{body: $b}'` | builds the JavaScript Object Notation (JSON) body `{"body": "…"}` safely, whatever quotes the text holds |

You can write the comment in the web page instead: [Open Gitea](web:git:3000), sign in as `you` (password
`you-lab-pw1`, a test password for this lab), **ops/tracker** → **Issues** → ticket 1.

### What happened

```text
ok
traceroute to 198.51.100.74 (198.51.100.74), 30 hops max, 60 byte packets
 1  192.0.2.1  0.094 ms
 2  100.64.2.1  0.125 ms
 3  10.0.0.3  0.077 ms
 4  198.51.100.74  0.089 ms
```

Hop 2 is `100.64.2.1`, `edge2`'s end of the `isp2` circuit: the direct way in. Hop 3 is `core2`, and `web2` is
behind it. **isp2's paths to the shop** shows why:

```text
BGP routing table entry for 198.51.100.0/24, version 4
Paths: (2 available, best #1, table default)
  64500
    100.64.2.1 from 100.64.2.1 (10.255.0.2)
      Origin IGP, metric 0, valid, external, best (AS Path)
  64511 64500
    100.64.0.0 from 100.64.0.0 (10.255.1.1)
      Origin IGP, valid, external
```

Two paths, and FRR says why it chose: `best (AS Path)`, the shorter AS path. Before the fix the same command
showed one path, through `isp1`, marked `best (First path received)`: with nothing to compare, the only path
wins. The ticket's "one way in instead of two" is visible right here, as a count of paths.

`curl` printed `ok` before the fix as well. That is why the fault went unnoticed until `isp2`'s NOC called:
the shop never stopped working, it only lost its redundancy. A health check from the customer's side proves
the shop answers; it doesn't prove which way the answer came. The traceroute and `isp2`'s table do.

The ticket comment closes the loop for priya, who asked for it. Gitea keeps it with the ticket, so the next
person who meets "isp2 doesn't see our prefix" can read what it was last time.

```quiz
question: "cust2's curl to web2 printed ok both before and after the fix. What did the fix change for isp2's customers?"
choices:
  - text: "They now come in directly through edge2, and isp1 is no longer the only way in for them"
    correct: true
    why: "isp2 has two paths again and prefers the direct one; if isp1 or edge1 failed, the shop would stay reachable."
  - text: "Nothing: the shop answered either way"
    why: "Reachability was the same, but before the fix a single failure on the isp1 side would have cut isp2's customers off."
  - text: "Their packets are faster because they skip the ISP"
    why: "They still cross isp2; what they skip is isp1 and the extra hops through edge1 and core1."
```

## Implementation notes

<details class="deeper"><summary>Going deeper: what FRR 10.4.1 did in the trial</summary>

- **`show ip prefix-list NAME` for a missing name exits with 0** in FRR 10.4.1, and prints `% Can't find
  specified prefix-list` once per daemon (`ZEBRA`, `OSPF`, `BGP`). Measured from `ctl` over SSH in the trial.
- **Several lines in one SSH command.** `netops`'s login shell is `vtysh`, which runs each line of the quoted
  command in turn and keeps the configuration context between them, so `configure terminal`, a newline and a rule
  in one quoted command work as if typed. It prints nothing and exits with 0 when every line is accepted.
- **Three copies of every list.** vtysh sends `show ip prefix-list` to each daemon that keeps prefix lists, and
  each answers with its own copy; they are the same list, configured once.
- **The traceroute before the fix** went `192.0.2.1`, `100.64.0.0` (`isp1`), `10.0.0.6`, `10.0.0.1`, `10.0.0.3`,
  `198.51.100.74`. Hop 3 is `edge1`, answering from its address on the `edge1`–`edge2` link: Linux sends an Internet Control Message Protocol (ICMP)
  error "with the primary address of the exiting interface" by default (kernel docs, ip-sysctl,
  `icmp_errors_use_inbound_ifaddr`), and `edge1` sends replies for `192.0.2.0/24` to `edge2`, its iBGP best path.
  So even under the fault only the way *in* went through `isp1`; the way back already used `edge2`. Hop 5,
  `core2`, answers from its `edge2` link for the same reason.
- **`ZEBRA`** in the output is FRR's zebra daemon, which holds the routing table and the interfaces; the
  other two copies belong to ospfd and bgpd.

</details>

## Summary

- You followed a runbook step by step, comparing each output with its expected output before going on.
- When you follow a runbook because something is broken, some outputs should differ from "all is well"; go on when the runbook names the difference, and stop when it doesn't.
- Step 3 matched nothing the runbook names, because the outbound prefix list had been renamed after the runbook was last tested.
- FRR creates a prefix list when you name one that doesn't exist and prints nothing, so a step with an empty expected output looks right even when it changes the wrong list.
- You found the list the session really uses, corrected its rule, showed the list, and sent the routes again with a soft clear that never reset the session.
- You verified from a customer of isp2: isp2 has two paths again and prefers the direct one, because its AS path is shorter.
- The shop answered before and after the fix; only the traceroute and isp2's table show which path the traffic takes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Expected output | what a step prints when all is well, which you compare with what you see | Following a runbook: compare, then decide |
| Stale runbook | a runbook that describes a network that has since changed | Following a runbook: compare, then decide |
| Prefix list | a named, ordered list of rules that permit or deny ranges of addresses | What a prefix list is |
| Implicit deny | a route that no rule in the list matches is refused | What a prefix list is |
| Best Current Practice (BCP) | an IETF document that records the best way to perform an operation | What a prefix list is |
| Adj-RIB-Out | the routes a BGP router has chosen to send one neighbor, after its outbound policy | What a BGP router sends, and how to read it |
| Soft clear | working out what to send a neighbor again without resetting the session | What a BGP router sends, and how to read it |
| AS path | the list of autonomous systems a route has crossed; among otherwise equal paths the shorter one wins | What a BGP router sends, and how to read it |

## Verify

```console
labctl check rb-run-follow
```

## Security lens

- The outbound prefix list is a security control, not only tidiness: without it, `edge2` would send `isp2` the
  routes it learned from `isp1` and offer to carry traffic between two ISPs (RFC 7454 §6.3.2). A change that
  removes `neighbor 100.64.2.0 prefix-list ISP-OUT out` "fixes" this ticket and opens that leak. Task 2's check
  counts what `edge2` sends for that reason: exactly one prefix.
- Anyone with the `netops` key can change an edge router with one SSH command, and FRR doesn't ask twice. Who
  did what is in the command log on `ctl`: `tail /var/log/pyite/commands.jsonl` lists each command typed there,
  with its time and exit code.
- An unused list like `TO-ISP2` is harmless today and a trap later: someone attaches it to a neighbor, thinking
  it is the real one. Compare `ssh edge2 'show ip prefix-list'` with `ssh edge2 'show running-config' | grep
  'neighbor .* prefix-list'` to find lists nothing uses.

## Further consideration

- Steps 1 and 2 differed from "all is well" and you went on; step 3 differed and you stopped. Write the rule you
  used in one sentence, so that someone else would make the same calls.
- The rename in CHG-0412 was a good change that broke a runbook. What could the change process have done to
  find the runbooks that name `TO-ISP2` before the change, not a month after?
- The runbook's step 4 changes a prefix list on a production edge router. Which of its preconditions would you
  add before that step: a change ticket, a second person, a maintenance window? Which would be too much for a
  fix that restores the design?
- The ticket came from `isp2`'s NOC, not from Copperleaf's own monitoring. What would you measure to notice
  "one way in instead of two" yourself?

## Reference

- [FRR docs, prefix lists](https://docs.frrouting.org/en/latest/filter.html#ip-prefix-list): rules by
  sequence number, matching stops at the first rule that applies, default deny when no rule matches; `show ip
  prefix-list [NAME]` (Concepts; Part 2).
- [FRR docs, BGP, show bgp … advertised-routes](https://docs.frrouting.org/en/latest/bgp.html#clicmd-show-bgp-afi-safi-neighbor-PEER-routes-advertised-routes-received-routes-A.B.C.D-M-X-X-X-X-M-detail-json):
  the routes "permitted by outbound policy and advertised to this peer" (Concepts; Part 1).
- [FRR docs, BGP, clear bgp … soft in|out](https://docs.frrouting.org/en/latest/bgp.html#clicmd-clear-bgp-ipv4-ipv6-PEER-soft-in-out):
  soft reconfiguration of a peer without resetting it (Concepts; Part 2).
- [FRR docs, BGP, Route Selection](https://docs.frrouting.org/en/latest/bgp.html#bgp-route-selection): step 5,
  "Prefer shortest hop-count AS_PATHs" (Concepts; Part 3).
- [FRR docs, BGP, neighbor PEER prefix-list NAME in|out](https://docs.frrouting.org/en/latest/bgp.html#clicmd-neighbor-PEER-prefix-list-NAME-in-out):
  a prefix list applied to one neighbor and direction (Concepts).
- [RFC 4271 §3.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.2): Adj-RIBs-Out, the routes a speaker
  selects for advertisement to each peer (Concepts).
- [RFC 7454 §6.3.2](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.3.2) and
  [§6.2.1.2](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.2.1.2): a leaf network announces only its local
  routes; a list of allowed prefixes and deny the rest is sufficient (Concepts, why `ISP-OUT` exists).
- [RFC 7454, BGP Operations and Security](https://www.rfc-editor.org/rfc/rfc7454.html): BCP 194, Jerome Durand,
  Ivan Pepelnjak and Gert Doering, February 2015
  (Concepts, the fold "where the advice came from").
- [RFC 2026 §5, Best Current Practice (BCP) RFCs](https://www.rfc-editor.org/rfc/rfc2026.html#section-5): the
  BCP as "the best way to perform some operations", and operators following "some common guidelines"
  (Concepts and its fold).
- [Linux kernel docs, IP sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `icmp_errors_use_inbound_ifaddr`,
  the source address of ICMP errors (Implementation notes, the traceroute's hop addresses).
- [Google SRE Workbook, ch. 8, On-Call](https://sre.google/workbook/on-call/), Maintaining Playbooks:
  "details in playbooks go out of date at the same rate as production environment changes" (Introduction).
- [PagerDuty, What is a runbook?](https://www.pagerduty.com/resources/automation/learn/what-is-a-runbook/):
  manual runbooks, "step-by-step instructions followed by the operator", the first of three types (Introduction).
- `rb-primer`: the parts of a runbook, and following one: match, branch, or stop (Concepts; every Part).
