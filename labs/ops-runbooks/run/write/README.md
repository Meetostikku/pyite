# Write a runbook: drain edge2 before isp2's maintenance, and have sam follow it

## Introduction

**Where the module stands.** `rb-primer` told the module's story. In `rb-run-follow` and `rb-run-fix` you
followed a runbook someone else wrote and fixed its stale step. This lab starts one from nothing.

**The problem this lab is about.** Some tasks have never been written down because one person always
does them. At Copperleaf that task is the **drain**: before an Internet Service Provider (ISP) works on
its circuit, the shop's traffic is moved off the edge router on that circuit, so that the circuit carries
nothing when it goes down, and moved back afterwards. sam has always done it from memory. Writing it down
means doing it once by hand, watching what moves, and writing each step with the output that proves it.
Then someone else follows it, word for word, to show that the page alone is enough.

**Where the drain came from.** Each half of the drain is a standard of its own. The Border Gateway
Protocol (BGP) half, graceful shutdown, is Request for Comments (RFC) 8326, published in March 2018 and
edited by Pierre Francois and Bruno Decraene (Orange) with Cristel Pelsser, Keyur Patel and Clarence
Filsfils ([RFC 8326](https://www.rfc-editor.org/rfc/rfc8326.html)). The Open Shortest Path First (OSPF)
half, max-metric, is older than the number of RFC 6987 suggests. Alvaro Retana, Liem Nguyen, Russ White,
Alex Zinin and Danny McPherson first published it as [RFC 3137](https://www.rfc-editor.org/rfc/rfc3137.html)
in June 2001, and RFC 6987 replaced it in September 2013. Besides editorial updates, the new version added
a constant, and `rb-abort` shows why it matters ([RFC 6987 Appendix
A](https://www.rfc-editor.org/rfc/rfc6987.html)).

**Where this lab fits.** This is the third of five labs in the `rb-run` series. The runbook you write here
is the one the series keeps: `rb-run-automate` turns it into a workflow, `rb-run-compare` measures a drain
both ways, and `rb-abort` asks what happens when the automated drain stops halfway.

## Before you start

- `rb-primer`: what a runbook is, its parts, and following one by matching each step's output. This lab writes one.
- `rb-run-fix`: the team's runbook layout, `rb-lint`, and a pull request that sam reviews. You use all three again.
- Basic routing with the Border Gateway Protocol (BGP) and Open Shortest Path First (OSPF): what a best path and a link's cost are. The Concepts explain the two commands that drain an edge.

## Scenario

isp2 has announced maintenance on the edge2–isp2 circuit. Before the window the shop's traffic has to leave edge2, and after it the traffic comes back, so nobody outside notices. sam has always done this from memory. This time you do it by hand once, watch what moves, write it down as `runbooks/edge-drain.md`, and ask sam to follow your runbook word for word before it is merged.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | your workstation: `ssh edge2 '<command>'` runs a command in edge2's FRRouting (FRR) | `eth1` `192.168.0.10/24` |
| `git` | Gitea on `http://git:3000/` (netops/network, ops/tracker), its runner, and the bots that play sam and the others | `eth1` `192.168.0.11/24` |
| `edge1`, `edge2` | Copperleaf's edges, autonomous system (AS) 64500, loopbacks `10.255.0.1`, `10.255.0.2` | edge1–isp1 `100.64.1.1`, edge2–isp2 `100.64.2.1`, edge1–edge2 `10.0.0.6/31` |
| `core1`, `core2` | the cores, Open Shortest Path First (OSPF) area 0 with the edges; a default route to the nearest edge | edge1–core1 `10.0.0.0/31`, edge2–core2 `10.0.0.2/31`, core1–core2 `10.0.0.4/31` |
| `isp1`, `isp2` | the Internet service providers (ISPs), AS 64511 and AS 64512, peering with each other | isp1–isp2 `100.64.0.0/31`; their customers `203.0.113.0/24`, `192.0.2.0/24` |
| `web1`, `web2` | the shop, behind core1 and core2 | `198.51.100.10`, `198.51.100.74` |
| `cust1`, `cust2` | a customer of each ISP, asking both web servers every second (`ops-probe`, metrics on port 9115) | `192.168.0.41`, `192.168.0.42` |

## Concepts for this lab

### Why drain before maintenance

When a circuit goes down without warning, the routers on both ends notice only after a while (a missing interface, a Border Gateway Protocol (BGP) hold timer), and until every router has picked another path, packets go to a dead end. Even a fast network loses traffic for that moment.

A **drain** turns this around: first you tell the network to prefer the other paths, wait until the traffic has actually moved, and only then does the circuit go down, carrying nothing. Request for Comments (RFC) 8326 §1 names the loss it avoids: "transient lack of reachability during BGP convergence". Restoring is the same in reverse: the circuit is back and healthy first, then you give it the traffic.

Copperleaf has two ways in and two ways out, so a drain of edge2 has to move four things:

| Traffic | Normally | While edge2 is drained |
|---|---|---|
| isp2's customers to the shop | isp2 → edge2 | isp2 → isp1 → edge1 |
| the shop to isp2's customers, from edge1 | edge1 → edge2 → isp2 (iBGP, the internal BGP session) | edge1 → isp1 → isp2 |
| core2's way out (its default route) | core2 → edge2 | core2 → core1 → edge1 |
| transit between the cores and edge1 | may cross edge2 | never crosses edge2 |

The first two are BGP's, the last two OSPF's. Each protocol needs its own lever.

### BGP graceful shutdown (RFC 8326)

`bgp graceful-shutdown` under `router bgp 64500` makes edge2 send every route again, tagged with the well-known community GRACEFUL_SHUTDOWN, `65535:0` (RFC 8326 §5; FRR docs). A community is a label on a route that the receiver's policy can act on.

The receiver is asked to set LOCAL_PREF to a low value (local preference: the higher value wins, and it is compared before the AS path length in the best-path decision); RFC 8326 §4 says it "SHOULD be lower than any of the alternative paths" and recommends 0. FRR's docs add two things: an FRR receiver does this on its own, and toward iBGP peers FRR announces LOCAL_PREF 0 itself. So isp2 now prefers its path through isp1, and edge1 prefers its own path through isp1.

Honoring the community is the receiver's choice: RFC 8326 §4.1 describes it as an inbound policy the ISP configures, and FRR's docs say the community "needs to be supported from your peers side". isp1 and isp2 here carry the policy explicitly (`route-map FROM-COPPERLEAF`, `match community GSHUT`, `set local-preference 0`), although FRR 10.4 did the same without it in the trial: other vendors' routers need it, and the explicit lines show what an ISP has agreed to.

Why a community, and not something operators already had? RFC 8326 §3 explains the loss: alternate paths "can be hidden by nodes of an AS", because border routers don't pick them as best or route reflectors don't pass them on, so some routers briefly have no path at all.

Its Appendix A lists two alternatives the authors considered and rejected "due to their limited applicability": raising the Multi-Exit Discriminator (MED), and making the next hop look farther away in the interior gateway protocol (IGP). Both work only when the alternate paths are already as good as the old ones on LOCAL_PREF and AS path length. A well-known community lets routers offer a graceful shutdown that "does not require any router reconfiguration at maintenance time" (§1): each receiving border router is configured ahead of time with an inbound policy that matches the community (§4.1) ([RFC 8326 §1, §3, §4.1, Appendix A](https://www.rfc-editor.org/rfc/rfc8326.html)).

### OSPF max-metric (RFC 6987), and the default route's cost

`max-metric router-lsa administrative` under `router ospf` makes edge2 describe its links to other routers with cost 65535 (MaxLinkMetric, `0xFFFF`), "for whatever reason" until removed (RFC 6987 §2; FRR docs). Its own addresses stay reachable (RFC 6987 §1); only paths *through* it become the most expensive.

RFC 6987 §1 lists the reasons to steer traffic around a router while still reaching it: a router in "a critical condition" (a very high processor load, or too little memory for the routing table), the "graceful introduction and removal of the router", and administrative reasons such as this drain. §2 says why the router doesn't simply withdraw its router link-state advertisement (LSA): others could then no longer reach the prefixes attached to it. The RFC also warns that the benefit is real only in networks "designed with at least some level of redundancy" ([RFC 6987 §1, §2, Appendix A](https://www.rfc-editor.org/rfc/rfc6987.html)). Copperleaf's second edge is that redundancy.

Max-metric alone doesn't move core2's way out. The default route starts *at* edge2, as a type 2 external route of metric 1, and for type 2 routes OSPF compares the external metric first and uses "the internal distance to the advertising routers" only to break a tie (RFC 2328 §2.3). Both edges offer metric 1, so core2 picks the nearer one, and core2's distance to edge2 is core2's own link, cost 10, which max-metric doesn't touch.

So the drain also offers edge2's default at a higher metric: `default-information originate always metric 1000` (`always`: even with no default in edge2's own routing table, FRR docs). Then edge1's metric 1 wins for every core, and core2 leaves through core1.

### What "settled" looks like

A drain is done when you can see it, not when the commands are typed. From ctl you can see three things:

- edge1's best path to isp2's customers, `192.0.2.0/24`: `100.64.1.0 from 100.64.1.0` (isp1) drained, `10.255.0.2` (edge2) normally;
- core2's default route: `* 10.0.0.4, via eth3` (core1) drained, `* 10.0.0.2, via eth2` (edge2) normally;
- the customers' loss counters: `ops_probe_failures_total{...,target="shop"}` on `http://cust1:9115/metrics` and `cust2`, which must not move.

isp2's view is not yours to log in to; a real ISP offers a looking glass. Here the **Tests** entry "isp2's paths to the shop" is that looking glass.

## Part 1 — Drain edge2 by hand, and watch it settle

### The idea

Before writing a runbook you do the task once and copy what you see. The expected outputs of the runbook come from this run (the team's `runbooks/README.md`: "copied from a real run").

```show
title: "What the drain moves, step by step"
text: "The best paths and core2's way out, read on the routers in the trial run of this series."
simplifies: "Three of the network's views, one value each; the BGP messages and the OSPF flooding behind each change are left out."
scene:
  type: lanes
  from: "rb-run trial on the Yoga, FRR 10.4.1 (rb-trial-outputs t4-t6)"
  lanes: [{isp2: "isp2 to the shop"}, {edge1: "edge1's exit"}, {core2: "core2's default"}]
  slots: [{before: before}, {gshut: graceful shutdown}, {maxm: max-metric only}, {m1000: default metric 1000}, {back: restored}]
simulate:
  - caption: "Before: isp2 reaches the shop straight through edge2, edge1 reaches isp2's customers through edge2 (iBGP), core2 leaves by edge2."
    pins: {now: before}
    mark: {isp2.before: {text: "100.64.2.1 edge2", tone: info}, edge1.before: {text: "10.255.0.2 edge2", tone: info}, core2.before: {text: "10.0.0.2 edge2", tone: info}}
  - caption: "bgp graceful-shutdown on edge2. isp2's best is now through isp1, best (Local Pref); edge1 took about 4 seconds to switch to isp1."
    pins: {now: gshut}
    mark: {isp2.gshut: {text: "100.64.0.0 isp1", tone: ok}, edge1.gshut: {text: "100.64.1.0 isp1", tone: ok}, core2.gshut: {text: "10.0.0.2 edge2", tone: warn}}
  - caption: "max-metric router-lsa administrative alone: edge2's router links cost 65535, yet core2's default still goes to edge2."
    pins: {now: maxm}
    mark: {isp2.maxm: {text: "100.64.0.0 isp1", tone: ok}, edge1.maxm: {text: "100.64.1.0 isp1", tone: ok}, core2.maxm: {text: "10.0.0.2 edge2", tone: bad}}
  - caption: "default-information originate always metric 1000: core2's default moves to core1 (10.0.0.4). edge2 is drained."
    pins: {now: m1000}
    mark: {isp2.m1000: {text: "100.64.0.0 isp1", tone: ok}, edge1.m1000: {text: "100.64.1.0 isp1", tone: ok}, core2.m1000: {text: "10.0.0.4 core1", tone: ok}}
  - caption: "Restore, OSPF first and BGP second: edge1 is back through edge2 and core2 leaves by edge2 again. The probes counted 0 failures in drain and restore."
    pins: {now: back}
    mark: {isp2.back: {text: "see Tests", tone: muted}, edge1.back: {text: "10.255.0.2 edge2", tone: info}, core2.back: {text: "10.0.0.2 edge2", tone: info}}
```

```show
title: "Live: edge2 announces its routes again, tagged"
text: "Start this card, then send the graceful-shutdown command in Task 1. An UPDATE crosses edge2–isp2 at once: the same prefix, now with the community 65535:0."
live:
  link: edge2:eth2
  filter: BGP
  match: UPDATE
```

**Predict.** After `bgp graceful-shutdown`, has any route been withdrawn? What does isp2 still have from edge2, and why does it matter that it still has it?

**Task 1.** From ctl, drain edge2, read the three views after each half, then restore it. Type (or paste) each block into ctl's terminal; each `ssh edge2 '...'` sends all the lines inside the quotes to FRR, one after the other, as if typed there.

BGP first:

```bash on:ctl
ssh -n edge2 'configure terminal
router bgp 64500
 bgp graceful-shutdown'
ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24 bestpath'
```

`bestpath` prints only the best path. Run the `show` again until it says `100.64.1.0 from 100.64.1.0 (10.255.1.1)`. Then OSPF:

```bash on:ctl
ssh -n edge2 'configure terminal
router ospf
 max-metric router-lsa administrative
 default-information originate always metric 1000'
ssh core2 'show ip route 0.0.0.0/0'
```

Look at the customers, then restore (OSPF first, then BGP) and read the same views again:

```bash on:ctl
for c in cust1 cust2; do curl -s http://$c:9115/metrics | grep '^ops_probe_failures_total{.*target="shop"'; done
ssh -n edge2 'configure terminal
router ospf
 no max-metric router-lsa administrative
 default-information originate always'
ssh -n edge2 'configure terminal
router bgp 64500
 no bgp graceful-shutdown'
ssh -n edge1 'show bgp ipv4 unicast 192.0.2.0/24 bestpath'
ssh core2 'show ip route 0.0.0.0/0'
```

Keep the outputs: Part 2 copies lines from them.

### What happened

Before the drain, edge1's best path came from edge2 (real output at the start of this lab):

```text
  64512
    10.255.0.2 (metric 10) from 10.255.0.2 (10.255.0.2)
      Origin IGP, metric 0, localpref 100, valid, internal, best (AS Path)
```

After graceful shutdown, isp2 kept edge2's path but marked it down (trial run):

```text
  64511 64500
    100.64.0.0 from 100.64.0.0 (10.255.1.1)
      Origin IGP, valid, external, best (Local Pref)
  64500
    100.64.2.1 from 100.64.2.1 (10.255.0.2)
      Origin IGP, metric 0, localpref 0, valid, external
      Community: graceful-shutdown
```

Nothing was withdrawn: the tagged path is still there, so if isp1 failed during the window, isp2 would still have a way in. That is the difference from shutting the session: the drain changes preference, not reachability. `best (Local Pref)` says which rule decided, and LOCAL_PREF is compared before AS path length, which is why the longer `64511 64500` path wins.

core2's default after the OSPF half went to `* 10.0.0.4, via eth3, weight 1`. With max-metric alone it had stayed on `10.0.0.2`, for the tie-break reason in Concepts.

The restore order matters too: OSPF first gives the cores their way through edge2 back while BGP still sends traffic via isp1; then BGP's routes go out untagged and edge1 and isp2 move back.

```quiz
question: "Right after bgp graceful-shutdown on edge2, why does isp2 send its customers' traffic through isp1?"
choices:
  - text: "edge2's path now carries GRACEFUL_SHUTDOWN, isp2 sets its LOCAL_PREF to 0, and LOCAL_PREF is compared before AS path length"
    correct: true
    why: "isp2's output says best (Local Pref) on the path through isp1, and localpref 0 with Community: graceful-shutdown on edge2's."
  - text: "edge2 withdrew 198.51.100.0/24 from isp2"
    why: "Nothing was withdrawn: isp2 still lists edge2's path, tagged. It is only less preferred."
  - text: "OSPF max-metric told isp2 to avoid edge2"
    why: "isp2 doesn't run OSPF with Copperleaf, and the OSPF half came after the BGP half."
```

```quiz
question: "Why did max-metric router-lsa administrative on its own leave core2's default route on edge2?"
choices:
  - text: "Both edges offered the default as type 2 metric 1, so core2 broke the tie by its distance to each edge, and its own link to edge2 still costs 10"
    correct: true
    why: "max-metric raises the cost of edge2's links out to other routers, not core2's link to edge2. The metric 1000 on edge2's default ends the tie."
  - text: "max-metric needs a restart of ospfd to take effect"
    why: "The new router-LSA went out at once: core2's copy of it, 9 seconds old, already listed edge2's links at 65535."
```

## Part 2 — Write it down as a runbook

### The idea

A runbook step is a command plus the lines that show it worked. Three things make a step work for anyone, not just for you:

- **It runs in a clean shell.** Your terminal has history, variables you set an hour ago, the folder you `cd`'d into. Someone else's login shell has none of them. A step that says `ssh $EDGE ...` because you once typed `EDGE=edge2`, or `./ops/...` because you were in `~/network`, works for you only. A variable set and used inside the same block is fine.
- **It waits for what it needs.** edge1 switched about 4 seconds after the graceful-shutdown command. A `show` run straight after the command can print the old path, so a step reads "wait until": try every 2 seconds, up to a limit, then show the result.
- **Its expected output is the lines that matter.** Not a timestamp (`Last update: Thu Dec 24 07:15:04 2026`), not an uptime, not a counter's value. `rb-follow` compares line by line, and `...` stands for anything (`tools/rb-follow.py`). The loss counters are a case in point: in one run of this lab, before anything was solved, they already read 9 on cust1 and 15 on cust2, from the seconds before routing had converged:

```show
title: "A counter is a difference, not a value"
text: "The customers' loss counters at the start of this lab: not 0, and different on each customer."
simplifies: "Both outputs come from one run; how many rounds are lost before routing settles differs from run to run."
scene:
  type: terminal
  host: "you@ctl"
  prompt: "$"
  from: "rb-run-write capture at its start (nothing solved), Windows test machine, Dec 24 2026"
simulate:
  - caption: "cust2 lost 15 rounds of the shop while the lab was still starting; its probe of web2 lost one more."
    run:
      cmd: "curl -s http://cust2:9115/metrics | grep '^ops_probe_failures_total'"
      out: |
        ops_probe_failures_total{customer="cust2",target="web1"} 15
        ops_probe_failures_total{customer="cust2",target="web2"} 16
        ops_probe_failures_total{customer="cust2",target="shop"} 15
      hl: {'target="shop"} 15': warn}
  - caption: "cust1 lost 9, a different number. An expected output that says 0 would fail here on day one; save the counters before the drain and compare after."
    run:
      cmd: "curl -s http://cust1:9115/metrics | grep '^ops_probe_failures_total'"
      out: |
        ops_probe_failures_total{customer="cust1",target="web1"} 9
        ops_probe_failures_total{customer="cust1",target="web2"} 10
        ops_probe_failures_total{customer="cust1",target="shop"} 9
      hl: {'target="shop"} 9': warn}
```

A wait step, as the runbook writes it:

```text
for i in $(seq 30); do ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24 bestpath' | grep -q '100.64.1.0 from' && break; sleep 2; done
ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24 bestpath'
```

`seq 30` with `sleep 2` waits at most a minute; `grep -q` prints nothing and only says whether the line is there; `break` leaves the loop as soon as it is. The last line prints the result either way, and the expected output decides. A wait without a limit (`until ...; do sleep 2; done`) can hang forever, and a follower can't tell that from slow.

**Task 2.** In `/root/network` on ctl, on a branch `edge-drain`, write `runbooks/edge-drain.md` with the team's sections (`runbooks/README.md`): Purpose, When to use, Preconditions, Steps, Verify, Rollback, Escalation, Owner. The Steps, in order:

1. edge1's session to isp1 is Established (`ssh edge1 'show bgp neighbors 100.64.1.0' | grep 'BGP state'`), with an **If** that stops the drain when it isn't;
2. save the customers' loss counters to a file in your home (`> ~/edge2-drain.before`);
3. graceful shutdown; 4. wait until edge1 goes through isp1;
5. max-metric and the default at metric 1000; 6. wait until core2 goes through core1;
7. compare the counters with the saved ones (`diff ~/edge2-drain.before -`);
8. after isp2's work, the edge2–isp2 session is Established again;
9. restore OSPF; 10. restore BGP; 11. wait until edge1 and core2 are back through edge2.

Copy every expected output from your Part 1 run, trimmed to the lines that matter, with `...` for what changes. A configuration step's expected output is an empty ```` ```text ```` block (FRR prints nothing when it takes a command). Then:

```bash on:ctl
cd /root/network && git switch -c edge-drain origin/main
rb-lint runbooks/edge-drain.md
git add runbooks/edge-drain.md && git commit -m "runbooks: edge-drain, drain and restore edge2 around isp2's maintenance"
pr open
```

`pr open` pushes the branch and opens the pull request; `pr checks <number>` shows the runbook-lint check and sam's review.

### What happened

The runbook-lint workflow ran `tools/rb-lint.py` on the pull request's head and sam's bot ran the same lint and approved. Both check the layout only: that each step has a command and an expected output, not that the command works. `rb-lint`'s own help says so: "whether the commands are right is what following the runbook shows."

```quiz
question: "Your step 4 is ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24 bestpath' with no loop, straight after step 3. It worked when you tried it. Why might it fail for sam?"
choices:
  - text: "edge1 needs a few seconds to switch paths after the graceful-shutdown command; when you tried it, your own typing was the wait"
    correct: true
    why: "edge1 took about 4 seconds in the trial. A follower that runs step 4 right after step 3 can read the old path."
  - text: "sam can't log in to edge1"
    why: "sam has his own key, which the routers trust: rb-follow runs every step as sam over Secure Shell (SSH)."
```

## Part 3 — sam follows it, literally

### The idea

A review reads a runbook; a **literal follower** runs it. Comment `/follow runbooks/edge-drain.md` on the pull request and sam's bot runs `rb-follow` on ctl: it takes the file at the pull request's head commit, runs each step's ```` ```sh ```` block as sam in a fresh login shell, compares the output with the step's expected output, and stops at the first step that fails. It comments one line per step and ends with `REACHED VERIFY: yes` or `no`.

This is what the follow lab's runbook got in the trial:

```show
title: "A follow report, read line by line"
text: "sam's comment on the fix lab's pull request in the trial: ok, ok, then stuck."
simplifies: "The comment's first sentence is left out; the report is as rb-follow printed it."
scene:
  type: terminal
  host: "sam@ctl (rb-follow, through sam's bot)"
  prompt: "$"
  from: "rb-run trial on the Yoga, rb-follow on isp-prefix-missing.md (rb-trial-outputs t8)"
simulate:
  - caption: "The header: which file, at which commit, how many steps, as whom."
    run:
      cmd: "rb-follow --ref ce860192a6 runbooks/isp-prefix-missing.md"
      out: |
        rb-follow: runbooks/isp-prefix-missing.md at ce860192a6, 5 steps, as sam in a fresh login shell
        step 1. Is the BGP session to the ISP up?: ok
        step 2. What do we send to the ISP?: ok
      hl: {"at ce860192a6": info, ": ok": ok}
  - caption: "Stuck: the line rb-follow looked for, then the tail of what the command really printed. Everything after step 3 was never run."
    run:
      cmd: ""
      out: |
        step 3. Does the outbound prefix list ...: STUCK: the output lacks the expected line: ZEBRA: ...
          it printed:
            % Can't find specified prefix-list
        REACHED VERIFY: no
      hl: {"STUCK": bad, "REACHED VERIFY: no": bad}
```

A stuck report leaves the network where the step left it. If your runbook gets stuck at step 4 or 6, edge2 is half drained: follow your own Rollback before you change the runbook and ask again.

```show
title: "Expected next to real: the step that waited for the wrong thing"
text: "A draft whose OSPF step had only max-metric. Its expected output on the left, what core2 really printed on the right."
simplifies: "One step of the draft; the real output is core2's own, read after max-metric alone in the trial."
scene:
  - {type: terminal, id: want, host: "runbook: expected output", prompt: "#", from: "runbooks/edge-drain.md, step 6"}
  - {type: terminal, id: got, host: "core2, as the follower saw it", prompt: "$", from: "rb-run trial on the Yoga, FRR 10.4.1 (rb-trial-outputs t5)"}
simulate:
  - caption: "The step waits for a default via core1, as the author saw it after the full drain."
    run:
      want: {cmd: "ssh core2 'show ip route 0.0.0.0/0'", out: "  * 10.0.0.4, via eth3, weight 1", hl: {"10.0.0.4": info}}
  - caption: "With max-metric alone, core2's default never leaves edge2. The wait runs out and the line is missing: stuck, and rightly so. The fix is in the configuration step, not the expected output."
    run:
      got: {cmd: "ssh core2 'show ip route 0.0.0.0/0'", out: "Routing entry for 0.0.0.0/0\n  Known via \"ospf\", distance 110, metric 1, best\n  * 10.0.0.2, via eth2, weight 1", hl: {"10.0.0.2": bad}}
```

A missing wait doesn't always get stuck. In a run of this lab (Dec 24, 2026), sam followed a draft of `runbooks/edge-drain.md` whose step 4 read edge1's best path once, with no wait, and every step came back `ok`, `REACHED VERIFY: yes`: that time edge1 had already moved when step 4 ran. A follow that passes shows the runbook worked once, at that speed; the wait is what makes it pass on a slower day too.

**Task 3.** Ask sam to follow your runbook, and keep going until he reaches Verify:

```bash on:ctl
pr comment <number> /follow runbooks/edge-drain.md
pr comments <number>
```

sam's bot answers within seconds of the follow finishing; a full run waits for BGP and OSPF, so give it a minute.

For each STUCK: read the expected line and what was printed, decide whether the command, the wait or the expected output is wrong, run the Rollback if edge2 was left drained, fix the file, commit, `git push`, and comment `/follow` again. Each push makes sam review again; his approval is on the head commit only.

**Task 4.** Once sam's newest report says `REACHED VERIFY: yes` for the head commit, merge:

```bash on:ctl
pr checks <number>
pr merge <number>
git switch main && git pull --ff-only
```

### What happened

From a run of this lab (Dec 24, 2026), `pr comments <number>` on the edge-drain pull request before the merge:

```text
--- you, 2026-12-24T20:15:51Z:
/follow runbooks/edge-drain.md

--- sam, 2026-12-24T20:17:02Z:
I followed `runbooks/edge-drain.md` at b29eb6471c, every step as written, from my own account on ctl:
…
rb-follow: runbooks/edge-drain.md at b29eb6471c, 11 steps, as sam in a fresh login shell
step 1. Can edge1 take all the traffic?: ok
step 2. Note what the customers have lost so far: ok
step 3. BGP: announce edge2's routes as going away: ok
step 4. Wait until edge1 leaves through isp1: ok
step 5. OSPF: no transit through edge2, and its default route offered at a high cost: ok
step 6. Wait until core2 leaves through core1: ok
step 7. Drained: the customers lost nothing: ok
step 8. After isp2's work: is the circuit back?: ok
step 9. OSPF: edge2 carries transit again, its default at the usual cost: ok
step 10. BGP: announce edge2's routes as usual: ok
step 11. Wait until the paths are back through edge2: ok
REACHED VERIFY: yes
…
```

The check reads sam's newest report and wants it for the head commit: a runbook changed after its last follow has not been followed.

A report that reached Verify ran all eleven steps, so edge2 was drained and restored by sam's account, and the last step proved it. What `rb-follow` can't tell you is whether the runbook is *right* for a real window: it can't wait for isp2's call, and the lab's circuit never goes down. That judgment stays with the reviewer.

```quiz
question: "sam's report says step 7: STUCK: the command exited with 1. Step 7 is the diff of the loss counters. What does it mean?"
choices:
  - text: "A customer lost probes during the drain: diff found a difference and exited with 1"
    correct: true
    why: "diff exits 0 when the files match and 1 when they differ; rb-follow stops on any non-zero exit."
  - text: "The counters are counted from zero at every drain"
    why: "They count from the probe's start; that is why step 2 saves them first."
```

## Implementation notes

<details class="deeper"><summary>Going deeper: FRR, the RFCs and other routers</summary>

- FRR 10.4.1 honored GRACEFUL_SHUTDOWN on receipt with the ISPs' route-map removed (trial t4), as its docs say; RFC 8326 §4.1 leaves it to the receiver's policy. Keep the explicit policy wherever the ISP doesn't run FRR.
- FRR also sends LOCAL_PREF 0 to iBGP peers under graceful shutdown (FRR docs), which is why edge1 moved without any policy of its own. RFC 8326 §4.2's initiator does it with an inbound policy instead.
- `bgp graceful-shutdown` saved to the startup configuration survives a bgpd restart and "will need to be explicitly disabled" (FRR docs). This lab never saves it.

</details>

## Summary

- A drain moves traffic to other paths first, so that the circuit carries nothing when it goes down; restoring is the same in reverse.
- BGP graceful shutdown moves the traffic to and from the ISPs: edge2 tags its routes with a community, and neighbors that honor it make those paths the least preferred.
- OSPF max-metric makes paths through edge2 the most expensive, but the cores' default route moves only when edge2 also offers it at a higher metric.
- You drained edge2 by hand and saw it settle in three places: edge1's best path, core2's default route and the customers' loss counters.
- Nothing was withdrawn during the drain, so edge2's paths stayed available as a fallback.
- A step works for anyone when it runs in a clean shell, waits up to a limit for what it needs, and expects only the lines that matter.
- sam's bot followed your runbook literally and stopped at the first step that failed; a stuck follow can leave edge2 half drained, so roll back first.
- A follow that reaches Verify shows the runbook worked once, for that commit; whether it is right for a real maintenance window is still a person's judgment.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Drain | making the network prefer other paths, and waiting until the traffic has moved, before a circuit goes down | Why drain before maintenance |
| Community | a label on a BGP route that the receiver's policy can act on | BGP graceful shutdown (RFC 8326) |
| Graceful shutdown | sending every route again with a community that asks receivers to prefer other paths | BGP graceful shutdown (RFC 8326) |
| LOCAL_PREF | the preference BGP compares before AS path length; graceful shutdown sets it to 0 | BGP graceful shutdown (RFC 8326) |
| Max-metric | describing a router's links with the highest cost, so that paths through it are the last choice | OSPF max-metric (RFC 6987), and the default route's cost |
| Type 2 external route | a route whose external metric OSPF compares first, using internal distance only to break a tie | OSPF max-metric (RFC 6987), and the default route's cost |
| Settled | the state in which the best paths, the default route and the loss counters show that the traffic has moved | What "settled" looks like |
| Wait step | a loop that tries until the line appears or a limit is reached, then shows the result | Part 2 — Write it down as a runbook |
| Literal follower | a program that runs each step exactly as written, as another user in a fresh login shell | Part 3 — sam follows it, literally |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check rb-run-write
```

## Security lens

- A runbook that drains a router is a lever on the whole shop's traffic. Who may merge it matters as much as who may run it: main needs a pull request and an approval, and `pr checks <number>` shows whose.
- `rb-follow` runs whatever a runbook's ```` ```sh ```` blocks say, as sam, with sam's router key. A `/follow` on a pull request from someone you don't know runs their commands: read the diff before you ask.
- A drain is also how an insider could steer traffic: an unexpected `Community: graceful-shutdown` on isp2's path, or `max-metric` in `ssh edge2 'show running-config'`, means someone drained edge2. The **Tests** entry "Is edge2 drained?" reads exactly that.

## Further consideration

1. Your runbook drains edge2 and restores it in one run. During a real window, hours pass between step 7 and step 8. How would you split the runbook so that two people on two shifts can follow it, and what must the second one check first?
2. RFC 8326 §4.2 has the initiator wait for convergence on both border routers, the routers on each end of the circuit, before the session goes down. What would you add to step 6 if isp2 gave you a looking glass?

## Reference

- [RFC 8326 §1, §4, §4.1, §4.2, §5](https://www.rfc-editor.org/rfc/rfc8326.html): the loss during convergence, the receiver's LOCAL_PREF, the initiator's procedure and waiting, the community value (Concepts, Part 1)
- [RFC 8326 §3, §4.1, Appendix A](https://www.rfc-editor.org/rfc/rfc8326.html) (Francois and Decraene, editors, with Pelsser, Patel and Filsfils, March 2018): hidden alternate paths as the cause of loss; MED tweaking and IGP distance poisoning rejected "due to their limited applicability"; no reconfiguration "at maintenance time" (§1); the inbound policy pre-configured on each receiving border router (§4.1) (Introduction; Concepts)
- [RFC 6987 §1, §2](https://www.rfc-editor.org/rfc/rfc6987.html): stub router advertisement, MaxLinkMetric, the router's own addresses still reachable; the reasons to avoid a router, why not flush its router-LSA, the need for redundancy; Appendix A, changes from RFC 3137 (Retana, Nguyen, Zinin, White, McPherson, September 2013) (Introduction; Concepts)
- [RFC 3137, OSPF Stub Router Advertisement](https://www.rfc-editor.org/rfc/rfc3137.html): the first version, June 2001, same five authors (Introduction)
- [RFC 2328 §2.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-2.3): type 2 external metrics and the tie-break by internal distance (Concepts, Part 1)
- [FRR docs, bgp graceful-shutdown](https://docs.frrouting.org/en/latest/bgp.html#clicmd-bgp-graceful-shutdown): re-announcing with GRACEFUL_SHUTDOWN, receivers running FRR, LOCAL_PREF 0 to iBGP peers, startup configuration (Concepts, Implementation notes)
- [FRR docs, BGP communities](https://docs.frrouting.org/en/latest/bgp.html#clicmd-neighbor-A.B.C.D-X-X-X-X-WORD-graceful-shutdown): `graceful-shutdown` as `65535:0`, peer support needed (Concepts)
- [FRR docs, max-metric router-lsa administrative](https://docs.frrouting.org/en/latest/ospfd.html#clicmd-max-metric-router-lsa-administrative): transit links at infinite distance (Concepts)
- [FRR docs, default-information originate always metric](https://docs.frrouting.org/en/latest/ospfd.html#clicmd-default-information-originate-always-metric-0-16777214): the type-5 default, `always`, its metric (Concepts, Part 1)
- `tools/rb-follow.py` and `tools/rb-lint.py` in netops/network: how steps are run and compared, what the lint checks (Parts 2–3)
