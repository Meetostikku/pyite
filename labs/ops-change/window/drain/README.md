# Measure the drain: core2 taken out with and without max-metric

## Introduction

**What a drain is, and the question this lab answers.** A **drain** moves traffic off a router before working on
it, while it still forwards, so that taking it down later costs nothing. It adds steps and time to every window,
and some engineers skip it: restart the router in a quiet hour and let the routing protocol sort it out. This lab
answers with measurements: the same failure, with and without the drain, while a customer's probes cross the
router.

**Where it came from.** `chg-primer` tells where change management came from, and `chg-reading-window` tells where
both drains came from: the Open Shortest Path First (OSPF) stub router of Request for Comments (RFC) 3137 and RFC
6987, and the Border Gateway Protocol (BGP) graceful shutdown of RFC 8326. The RFC itself sets the limit this lab
measures against: the OSPF drain helps only in networks designed with some redundancy (RFC 6987 §1), because
traffic needs somewhere else to go.

**Where this lab fits.** This is the fifth lab of the window series in `ops-change`, after `chg-window-run` drained
`core2` and `chg-window-rollback` rolled a change back. Part 3 drains an edge with BGP graceful shutdown, which
`chg-window-standard` then makes a standard change.

## Before you start

- `chg-window-run`: you drained `core2` with max-metric before moving its uplink. This lab measures what that drain
  bought.
- `chg-reading-window`: Open Shortest Path First (OSPF) stub-router advertisement and Border Gateway Protocol (BGP)
  graceful shutdown, and why a drain needs a wait.
- Assumed: OSPF picks the path with the lowest total cost, and every router recomputes when a link changes.
- `ospf-convergence-max-metric-frr` (optional): max-metric in depth, in the Networking area.
- Next lab starts each lab of this series from the reference state: it redeploys the network and applies the earlier
  labs' solutions.

## Scenario

CHG-1001 went well, and in the review lee, the IT operations manager, asks a fair question: the drain added steps and
time to the window. Would the customers have noticed without it? Some on the team restart a core in a quiet hour and
let the routing protocol sort it out. In this lab you answer with measurements: the same failure of `core2`, with and
without the drain, while `cust2` probes `web1` through `core2`.

| Node | Role | Addresses |
|---|---|---|
| `edge2` | Internet edge, to `isp2` | lo `10.255.0.2`, eth5 `10.0.0.2/31` → core2, eth4 `10.0.0.7/31` → edge1 (cost 100) |
| `edge1` | Internet edge, to `isp1` | lo `10.255.0.1`, eth3 `10.0.0.0/31` → core1, eth4 `10.0.0.6/31` → edge2 (cost 100) |
| `core1` | Harbor Street core | lo `10.255.0.3`, eth2 `10.0.0.1/31`, eth3 `10.0.0.4/31` → core2, eth4 `198.51.100.1/26` (web1) |
| `core2` | Millbrook core | lo `10.255.0.4`, eth5 `10.0.0.3/31` → edge2, eth3 `10.0.0.5/31` → core1, eth4 `198.51.100.65/26` (web2) |
| `web1` | the shop at Harbor Street | `198.51.100.10` |
| `cust2` | a customer behind `isp2` | `192.0.2.10` |
| `ctl` | your workstation | `192.168.0.10` |

## Concepts for this lab

### Two ways to lose a router

A router can leave the network loudly or quietly. Loudly: its cables go dark, and its neighbors see their
interfaces go down at once. Quietly: the router stops working, a frozen process or a hung restart, while its
interfaces stay up. Then its neighbors keep sending it traffic until their OSPF timers say
it has gone.

The timer that decides is the **dead interval**: how long a router waits without hearing a Hello, OSPF's "I'm here"
message, before it declares the neighbor down. The FRRouting (FRR) documentation calls it the "RouterDeadInterval
timer value used for Wait Timer and Inactivity Timer". Copperleaf sets `ip ospf hello-interval 1` and
`ip ospf dead-interval 4` on its core links: a Hello every second, and a neighbor that has sent none for 4 seconds is
declared down.

### A drain moves the traffic while the router still forwards

Request for Comments (RFC) 6987 lets a router ask the others "not to use a specific router as a transit point but to
still route to it". It re-advertises its Router Link-State Advertisement (LSA), the list of its links, with every
non-stub link at MaxLinkMetric, "the 16-bit binary value of all ones: 0xffff", 65535. Its own addresses keep their
cost, so you can still log in. In FRR that is `max-metric router-lsa administrative` under `router ospf`; the
`administrative` form stays on "indefinitely" until someone removes it (FRR docs, OSPFv2).

The RFC also says why it doesn't take the simpler road of withdrawing the router. Flushing its Router-LSA would
keep traffic off it, but then "other routers will not be able to use links to router X", so its own networks
would vanish too ([RFC 6987 §2](https://www.rfc-editor.org/rfc/rfc6987.html#section-2)). And it names the limit: the
drain helps only "in networks designed with at least some level of redundancy" ([RFC 6987
§1](https://www.rfc-editor.org/rfc/rfc6987.html#section-1)). Copperleaf has it: with core2 drained, edge2 can still
reach web1's local area network (LAN) through edge1, and Part 1 lets you watch the traffic take that path.

### The drain needs a wait

A drain is a request, and the others need time to act on it. The new LSA has to reach every router, and each must run
its shortest path first (SPF) calculation again and install the new path. Start the work before that, and the
neighbors are still sending traffic to `core2`, exactly as if there had been no drain.

So the procedure waits, and it waits for evidence, not for a clock. RFC 8326 writes the same wait into its BGP
procedure: a session is shut down only after its routes have been re-announced and BGP has converged on the border
routers at both ends.

## Part 1 — Drain core2 by hand and watch the traffic move

### Why

`cust2`'s requests to `web1` come in through `isp2` and `edge2`. From `edge2`, `web1`'s LAN, `198.51.100.0/26`, is cheaper
through `core2` and `core1`, whose links keep FRR's automatic cost, than through `edge1`: the `edge1`–`edge2` link is set
to cost 100, a last resort. So the probe crosses `core2`, the router you want to work on.

```show
title: "cust2's way to web1, before and after the drain"
text: "The path edge2 picks toward web1's LAN, with core2 in service and drained."
simplifies: "The request direction only; the replies' way back is left out. Costs are OSPF interface costs from the routers' configurations."
simulate:
  - caption: "core2 in service: edge2 reaches web1's LAN through core2 and core1. The other way, through edge1, starts with a link of cost 100."
    send: [{path: [cust2, isp2, edge2, core2, core1, web1], label: "probe", color: "#e8590c"}]
  - caption: "core2 floods a Router-LSA with its links to edge2 and core1 at 65535. edge2 runs SPF again: through core2 now costs far more than 100."
    send: [{from: core2, to: edge2, label: "Router-LSA max-metric", color: "#1c7ed6"}, {from: core2, to: core1, label: "Router-LSA max-metric", color: "#1c7ed6", at: 0.3}]
  - caption: "The probe now crosses edge1. core2 still forwards and keeps its adjacencies: nothing has gone down yet."
    send: [{path: [cust2, isp2, edge2, edge1, core1, web1], label: "probe", color: "#2b8a3e"}]
```

**Predict.** After the drain, will `edge2` still reach `core2`'s own loopback, `10.255.0.4`, directly over `eth5`?

**Task 1.** Drain `core2`, check where `edge2` sends traffic for `web1`, and save a snapshot of the drained network:

```bash on:ctl
ssh -n edge2 'show ip route 198.51.100.10'
ssh -n core2 'configure terminal
router ospf
 max-metric router-lsa administrative'
ssh -n core2 'show ip ospf' | grep -A1 'stub / maximum-distance'
ssh -n edge2 'show ip route 198.51.100.10'
ssh -n edge2 'show ip route 10.255.0.4'
chg-watch --once
mkdir -p ~/changes/core2-drain && chg-check show | tee ~/changes/core2-drain/drained.txt
```

| Part | Meaning |
|---|---|
| `ssh core2 'configure terminal …'` | three lines typed into `core2`'s FRR shell (`vtysh` is `netops`' login shell): configuration mode, the OSPF section, the drain |
| `show ip ospf` | the OSPF process; when drained it says the stub Router-LSA is "Administratively activated" |
| `show ip route 198.51.100.10` | the route `edge2` uses for `web1`, with its next hop and interface |
| `chg-watch --once` | one line: each customer's loss over the last 30 s |
| `chg-check show \| tee …` | the snapshot of now, printed and saved; its `drained:` line names `core2` |

```show
title: "edge2's route to web1, before and after"
text: "Task 1's drain on core2, read where the traffic decides: edge2's route for web1's LAN, core2's own word for it, and core2's loopback."
simplifies: "The route before the drain is the same network at the end of chg-window-run; core2's show ip ospf is cut to its stub Router-LSA lines."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-drain, PYITE run 2026-12-24"}
simulate:
  - caption: "Before: edge2 reaches web1's LAN through core2, on eth5."
    run:
      cmd: "ssh -n edge2 'show ip route 198.51.100.0/26'"
      out: |
        Routing entry for 198.51.100.0/26
          Known via "ospf", distance 110, metric 30, best
          Last update 00:00:10 ago
          * 10.0.0.3, via eth5, weight 1
      hl: {"* 10.0.0.3, via eth5": info}
      from: "captured: chg-window-run solved, PYITE run 2026-12-24"
  - caption: "core2 confirms the drain: the stub Router-LSA is on, with no end time."
    run:
      cmd: "ssh -n core2 'show ip ospf' | grep -i -B1 -A2 'max-metric\\|administrativ'"
      out: |
           Originating stub / maximum-distance Router-LSA
             Administratively activated (indefinitely)
           Number of fully adjacent neighbors in this area: 2
           Area has no authentication
      hl: {"Administratively activated (indefinitely)": warn}
  - caption: "After: edge2's route goes to edge1 on eth4, at a higher metric. It is the best path left."
    run:
      cmd: "ssh -n edge2 'show ip route 198.51.100.10'"
      out: |
        Routing entry for 198.51.100.0/26
          Known via "ospf", distance 110, metric 120, best
          Last update 00:03:10 ago
          * 10.0.0.6, via eth4, weight 1
      hl: {"metric 120": ok, "* 10.0.0.6, via eth4": ok}
  - caption: "core2's own loopback is still reached over eth5, at metric 10: the router is out of the path, not out of reach."
    run:
      cmd: "ssh -n edge2 'show ip route 10.255.0.4/32'"
      out: |
        Routing entry for 10.255.0.4/32
          Known via "ospf", distance 110, metric 10, best
          Last update 00:03:53 ago
          * 10.0.0.3, via eth5, weight 1
      hl: {"* 10.0.0.3, via eth5": ok}
  - caption: "The snapshot names the drain, and the customers lost nothing."
    run:
      cmd: "chg-check show | grep drained; chg-watch --once"
      out: |
        - drained: core2 (ospf max-metric)
        00:59:13Z  shop loss over the last 30s: cust1   0.0% (0/31)   cust2   0.0% (0/31)
      hl: {"drained: core2 (ospf max-metric)": warn, "cust2   0.0%": ok}
```

```show
title: "cust2's probes to web1, now on the edge link"
text: "Live, after Task 1: on edge2 eth4, the link to edge1, only cust2's requests to web1. Before the drain they crossed core2; now they take the cost-100 link."
live:
  link: edge2:eth4
  filter: "tcp dst port 80 and src host 192.0.2.10 and dst host 198.51.100.10"
  after: 1
simulate:
  - caption: "cust2's probe arrives from isp2. edge2's best route to web1's LAN points at edge1 now (metric 120, via eth4), so the request leaves on eth4."
    send: [{path: [cust2, isp2, edge2, edge1, core1, web1], label: "GET /healthz", color: "#2b8a3e"}]
    ports: {edge2:eth4: {text: "to web1", tone: warn}}
  - caption: "web1's answer goes back the way it always did: core1 sends it to edge1, and edge1's route to 192.0.2.0/24 points over the same link to edge2. The card shows only the requests."
    send: [{path: [web1, core1, edge1, edge2, isp2, cust2], label: "HTTP 200", color: "#2b8a3e"}]
```

### What happened

The Predict: yes. The loopback is a stub link, and RFC 6987 raises only the non-stub links, so `edge2` still reaches
`10.255.0.4` over `eth5` at its usual cost. `web1`'s LAN is behind `core2` only as transit, so `edge2` moved it to
`edge1`. This is the wait the concepts asked for, done the right way: you looked where the traffic decides, on `edge2`,
and saw the other path chosen. `chg-watch` stayed clean, because `core2` forwarded the whole time.

**Task 2.** Undrain `core2`, see the probe's path come back, and save a snapshot of the restored network:

```bash on:ctl
ssh -n core2 'configure terminal
router ospf
 no max-metric router-lsa administrative'
ssh -n edge2 'show ip route 198.51.100.10'
chg-check show | tee ~/changes/core2-drain/restored.txt
```

The route goes back to `10.0.0.3` on `eth5` and the snapshot says `drained: none`. A drain left on is still a drain,
across restarts if it was saved: the restore is part of the procedure, not an afterthought.

```quiz
question: "You drained core2 and want to know whether the drain has taken effect before you start. Which observation tells you?"
choices:
  - text: "edge2's route to web1's LAN has moved to the path through edge1"
    correct: true
    why: "The drain works when the neighbors choose another path; edge2's route table is where that decision is visible."
  - text: "core2's OSPF adjacencies have gone down"
    why: "A drain keeps them up: core2 still forwards while the traffic moves away."
  - text: "Ten seconds have passed since the command"
    why: "A clock says nothing about whether every router has recomputed. The route table does."
```

## Part 2 — Runs: the same failure, with and without the drain

### Why

Part 1 showed the traffic move. It didn't show what the drain saves. For that, `core2` has to fail while the probe
runs, once with the drain and once without, and the loss has to be counted packet by packet.

### How

Open the **Viewer** and its **Experiments** tab. Along the top is a strip of levers for this lab:

| Lever | What it sets | The commands it types |
|---|---|---|
| **Failure** | What happens a second into the run: `core2` *freezes* (its interfaces stay up, as when its routing software hangs), or `core2`'s uplink to `edge2` is pulled (both ends lose carrier) | nothing: the run puts it in and repairs it |
| **core2 drained first** | *No drain*, or *max-metric on core2* before the failure | `core2`: `router ospf`, `max-metric router-lsa administrative` (or the `no` form) |

**▶ Run** sets the levers and waits until the network has settled: adjacencies up, routes as they were, no new LSA
flooded for a few seconds. With the drain on, that wait is the one Part 1 made by hand, so every drained run starts
with the traffic already moved. Then `cust2` pings `web1` about 100 times a second, and a second later the failure goes
in. The run follows OSPF until traffic is back, then repairs it. **Reset** puts back the series' state: no drain.

A run gives tiles (**Downtime**, **Detected in**, **Probes lost**) and a verdict; open **Why** for the reasoning, and
the event strip for each router's adjacency changes, LSAs, SPF runs and route changes. **Pin this run** keeps a run to
compare the next one against.

```show
title: "A frozen core2, without and with the drain"
text: "What the probe meets when core2 freezes: the order of events, two ways."
simplifies: "The order of events only; the Experiments tab measures the times and the loss."
scene:
  type: lanes
  from: "FRR 10.4 ospfd documentation (dead interval); RFC 6987 §1–§3; chg-window-drain Runs"
  lanes: [{nod: "no drain"}, {drn: "drained first"}]
  slots: [{before: before}, {freeze: core2 freezes}, {dead: dead interval}, {after: after}]
simulate:
  - caption: "Before the freeze. Without the drain the probe crosses core2; drained, it already crosses edge1."
    pins: {now: before}
    mark: {nod.before: {text: via core2, tone: info}, drn.before: {text: via edge1, tone: ok}}
  - caption: "core2 freezes. Its interfaces stay up, so no neighbor is told. Without the drain, every probe sent to core2 is lost."
    pins: {now: freeze}
    mark: {nod.freeze: {text: probes lost, tone: bad}, drn.freeze: {text: nothing lost, tone: ok}}
  - caption: "core2's neighbors hear no Hello for 4 s and declare it down. They flood new LSAs and run SPF."
    pins: {now: dead}
    mark: {nod.dead: {text: neighbor down, tone: warn}, drn.dead: {text: neighbor down, tone: muted}}
  - caption: "Without the drain, traffic comes back only after that. Drained, the same events changed nothing the probe used."
    pins: {now: after}
    mark: {nod.after: {text: back after reroute, tone: warn}, drn.after: {text: never touched, tone: ok}}
```

**Predict.** Without the drain, roughly how long will the probe lose traffic when `core2` freezes, and what sets that
time? With the drain, how much?

1. **Reset**, keep **Failure** at *core2 freezes* and **core2 drained first** at *No drain*, **▶ Run**. **Pin this run**.
2. **core2 drained first** *max-metric on core2*, **▶ Run**.
3. **Failure** *Pull core2's uplink to edge2*, **core2 drained first** *No drain*, **▶ Run**.
4. **Reset** when you're done, so `core2` is undrained and the checks see the series' state.

Write your own numbers into the table; run each case at least 3 times and note the lowest and highest values.
The numbers depend on the machine, so this workbook doesn't print any. What to look for: run 1's downtime comes
close to the 4 s dead interval (the routers find out by timer), run 2 loses no probes, and run 3 loses less than run 1
(the carrier goes down at both ends, so the routers find out at once).

| Run | Levers | Detected in | Downtime | Probes lost | Runs |
|---|---|---|---|---|---|
| 1 | Freeze, no drain | | | | |
| 2 | Freeze, drained first | | | | |
| 3 | Uplink pulled, no drain | | | | |

### What happened

Run 1 is a quiet failure on an undrained router. `core2`'s interfaces stayed up, so `edge2` and `core1` learned that it
was gone only when their dead interval ran out, and only then flooded and rerouted. The strip shows that order:
nothing, then the adjacency down, then the LSAs and the route change. The dead interval sets most of the downtime.

Run 2 is the same freeze with the drain. The run waited until `edge2` had moved `web1`'s route to `edge1`, the same
evidence you read by hand in Part 1. When `core2` froze, nothing the probe used went through it. OSPF still noticed
after its dead interval, but no route the probe needed changed.

Run 3 is the loud failure: pulling the cable takes the carrier away at both ends, so the routers knew at once. That is
the case the people who "just restart it" are thinking of. A real router doesn't promise to fail that way.

```quiz
question: "In run 2, OSPF still declared core2 down after its dead interval. Why did the probe lose nothing?"
choices:
  - text: "The drain had already moved edge2's route to the path through edge1, so the dead router carried none of the probe's traffic"
    correct: true
    why: "The drain moved the traffic while core2 still forwarded; the failure then removed a router nothing was using."
  - text: "max-metric makes the dead interval shorter"
    why: "The timers are unchanged; the strip shows the adjacency going down after the same wait."
  - text: "A drained router can't freeze"
    why: "It froze the same way. The difference is what was still flowing through it."
```

## Part 3 — Draining an edge: BGP graceful shutdown first

### Why

`core2` was easy: the traffic chooses between the cores with OSPF. Between the edges it chooses with BGP. A drain
of `edge1` (next lab: `isp1` has maintenance on `edge1`'s circuit) must change what `isp1` and `edge2` prefer, and OSPF
max-metric doesn't reach them.

### How

RFC 8326 adds a well-known community, GRACEFUL_SHUTDOWN, 65535:0. FRR's `bgp graceful-shutdown` works "by re-announcing
routes to eBGP peers with the GRACEFUL_SHUTDOWN community included", eBGP being external BGP, the sessions to the
providers. A **community** is a tag on a route that the receiving router's policy can act on. A receiver running FRR
then treats them with the lowest preference by itself, and FRR also announces "a LOCAL_PREF of 0 to iBGP peers",
internal BGP, here the session between the two edges. LOCAL_PREF is BGP's preference within one network, and the
higher value wins. RFC 8326's recommended low value: "The RECOMMENDED value is 0."

Copperleaf's runbook script `ops/edge-drain.sh` in `netops/network` does three steps:

1. graceful shutdown;
2. a wait until the other edge reaches the provider's customers through its own provider;
3. OSPF max-metric, with the edge's default route offered at metric 1000, so the cores leave by the other edge.

```show
title: "edge1 drains: who is told what"
text: "The three steps of ops/edge-drain.sh edge1 drain, as messages."
simplifies: "The order of the script's steps and what each peer receives; values are the protocols' defined ones, not a run's."
scene:
  type: ladder
  from: "netops/network ops/edge-drain.sh; RFC 8326 §4; FRR 10.4 BGP documentation"
  parties: [{isp: isp1}, {e1: edge1}, {e2: edge2}, {cores: "core1, core2"}]
simulate:
  - caption: "Step 1: edge1 re-announces its routes to isp1 with the community 65535:0. isp1's inbound policy matches it, sets local preference 0 and uses its other path."
    send: [{from: e1, to: isp, label: "UPDATE community 65535:0"}]
  - caption: "To edge2, over iBGP, edge1 announces what it learned from isp1 with LOCAL_PREF 0. edge2 prefers its own provider."
    send: [{from: e1, to: e2, label: "UPDATE LOCAL_PREF 0"}]
  - caption: "Step 2: the script waits until edge2's best path to isp1's customers goes through isp2. That is its evidence."
    mark: {e2: {text: best via isp2, tone: ok}}
  - caption: "Step 3: OSPF max-metric, and the default route at metric 1000, so the cores send outbound traffic to edge2."
    send: [{from: e1, to: cores, label: "Router-LSA, default metric 1000"}]
    mark: {cores: {text: leave by edge2, tone: ok}}
```

Read the plan without changing anything; `--dry-run` only prints the commands:

```bash on:ctl
cd /root/network && git pull -q && ops/edge-drain.sh edge1 drain --dry-run
```

### What happened

The plan lists the graceful-shutdown commands first and the OSPF ones second. The wait between them can't be printed:
the script checks `edge2`'s best path every 2 seconds and gives up after 2 minutes. The order matters. BGP decides
which edge traffic enters and leaves by, so it moves first; OSPF inside Copperleaf follows.

Restoring runs the same steps in reverse. In `chg-window-standard`'s run the restore brought every path back as the
pre-check had it: `isp1` prefers `edge1`'s shorter autonomous system (AS) path again. That is BGP's path selection,
not the restore: where two eBGP paths tie, FRR keeps the one already selected, so an edge in such a tie would not win
its traffic back by itself.

```quiz
question: "Why does edge-drain.sh wait between graceful shutdown and max-metric, instead of sending both at once?"
choices:
  - text: "So that edge2 has moved to its own provider before edge1 stops being a path inside Copperleaf; otherwise traffic could head for edge1 with nowhere better to go yet"
    correct: true
    why: "RFC 8326's procedure waits for convergence before the session is shut down; the script waits for the same evidence on edge2."
  - text: "FRR refuses two configuration changes within a second"
    why: "It doesn't; the wait is about the other routers acting on the first change."
  - text: "max-metric would cancel graceful shutdown"
    why: "They are separate protocols and settings; the script keeps both on while edge1 is drained."
```

## Summary

- You drained core2 by hand and saw edge2's route to web1's LAN move to edge1, while core2's own loopback stayed reachable over the direct link.
- A drain is in effect when the neighbors have chosen another path; their route tables show it, a clock doesn't.
- A frozen router fails quietly: its interfaces stay up, so its neighbors keep sending to it until their dead interval runs out.
- Without the drain, the dead interval sets most of the outage; with it, the same freeze costs the probe nothing.
- A pulled cable fails loudly and is noticed at once, but a real router doesn't promise to fail that way.
- An edge drains with BGP graceful shutdown first, then a wait, then OSPF max-metric, because BGP decides which edge traffic uses.
- A drain stays on until someone removes it, so the restore is part of the procedure.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Drain | moving traffic off a router while it still forwards | A drain moves the traffic while the router still forwards |
| Quiet failure | a router that stops working while its interfaces stay up | Two ways to lose a router |
| Loud failure | a router whose links go dark, so its neighbors know at once | Two ways to lose a router |
| Dead interval | how long a neighbor may send no Hello before it is declared down; 4 seconds here | Two ways to lose a router |
| Max-metric | OSPF's drain: the router's transit links advertised at 65535, its own addresses at their usual cost | A drain moves the traffic while the router still forwards |
| Router-LSA | the list of a router's links that it floods to the others | A drain moves the traffic while the router still forwards |
| Graceful shutdown | BGP's drain: routes re-announced with a community that asks peers to prefer another path | Part 3 — Draining an edge: BGP graceful shutdown first |
| Restore | removing the drain, in the reverse order of its steps | Part 3 — Draining an edge: BGP graceful shutdown first |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check chg-window-drain
```

## Security lens

- A drain is a routing change like any other. Whoever can type `max-metric` on a core can move the shop's traffic
  onto a path of their choice; `chg-check show`'s `drained:` line and each router's FRR log show when one is on.
- `bgp graceful-shutdown` changes what Copperleaf's providers prefer. A stray one left on an edge moves the inbound
  traffic for good: the post-check should always list both drains as off.
- A run's event strip shows how long a quiet failure goes unnoticed. Each second of the dead interval is a second traffic
  goes to a router that isn't there.

## Further consideration

1. The probe crossed `core2` only on its way in. Which way do `web1`'s replies to `cust2` go, and does the drain help
   them too? Look with `ssh edge1 'show ip route 10.255.0.2'` and `ssh core1 'show ip route 0.0.0.0/0'`.
2. Shorter OSPF timers, or Bidirectional Forwarding Detection (BFD), would shorten run 1's outage. Why does a drain
   still matter for planned work if detection is fast?

## Reference

- [RFC 6987, OSPF Stub Router Advertisement](https://www.rfc-editor.org/rfc/rfc6987.html): §1 not a transit point but still routed to; §2 non-stub links at MaxLinkMetric; §3 MaxLinkMetric 0xffff; §2 why flushing the router-LSA would not do; §1 real benefits only with some redundancy (Introduction, Concepts, Part 1)
- [FRR 10.4 documentation, OSPFv2](https://docs.frrouting.org/en/stable-10.4/ospfd.html): `max-metric router-lsa administrative`, enabled "administratively (and indefinitely)"; `ip ospf dead-interval`, `ip ospf hello-interval`, `ip ospf cost` (Concepts, Parts 1–2)
- [RFC 8326, Graceful BGP Session Shutdown](https://www.rfc-editor.org/rfc/rfc8326.html): the GRACEFUL_SHUTDOWN community; §4 recommended LOCAL_PREF 0; §4.2 the wait for re-advertisement and convergence before shutdown (Concepts, Part 3)
- [FRR 10.4 documentation, BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): `bgp graceful-shutdown` re-announces to eBGP peers with the community, automatic on an FRR receiver, LOCAL_PREF 0 to iBGP peers, persists if saved (Part 3)
- Copperleaf's `netops/network`: `ops/edge-drain.sh` and `ops/lib.sh` (the edge drain's steps and its wait), the routers' OSPF costs and timers in `routers/*.conf` (Parts 1, 3)
