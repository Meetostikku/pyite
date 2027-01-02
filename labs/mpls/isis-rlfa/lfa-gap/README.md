# The LFA gap: why a ring defeats classic fast reroute

## Introduction

**What fast reroute is.** When a link in a network fails, the routers don't switch to another path at once. The Interior Gateway Protocol (IGP), here Intermediate System to Intermediate System (IS-IS), first has to notice the failure, tell every router, and let each of them compute new shortest paths and install them. Packets for the dead link are dropped the whole time. Fast reroute shortens that gap by doing the thinking in advance: a router computes a backup next hop before anything fails, and switches to it on its own the moment its link dies (Request for Comments (RFC) 5714, the framework for Internet Protocol (IP) Fast Reroute).

**The problem it solves.** The backup has to be safe while every other router still believes the old map. The simplest kind, the loop-free alternate (LFA), is a neighbor that won't send the packet straight back. LFA needs no help from other routers, but how much it protects depends on the network's shape ([RFC 5286 §1](https://www.rfc-editor.org/rfc/rfc5286.html#section-1)). Multiprotocol Label Switching (MPLS) networks already had a fast reroute of their own, built on signaled tunnels ([RFC 4090](https://www.rfc-editor.org/rfc/rfc4090.html)); LFA does it with ordinary routing.

**Where it came from.** Mike Shand and Stewart Bryant of Cisco described the framework for IP Fast Reroute in RFC 5714, January 2010. RFC 5286, the LFA specification, came out in September 2008, edited by A. Atlas of BT and A. Zinin of Alcatel-Lucent. RFC 6571, the study of LFA coverage, was published in June 2012 with authors from vendors and large operators. Its simulations on provider cores, and the ring that defeats LFA, are in Part 2. The fix for rings, Remote LFA ([RFC 7490](https://www.rfc-editor.org/rfc/rfc7490.html)), tunnels the packet with a Label Distribution Protocol (LDP) label to a router further away; its own history is in `mpls-isis-rlfa-remote-lfa`.

**Where this lab fits.** This is the first of four labs in the Remote LFA series of the MPLS module. Here you measure the outage that IS-IS alone leaves on a six-router ring, and find why classic LFA can't close it. `mpls-isis-rlfa-remote-lfa` builds the Remote LFA tunnel, `mpls-isis-rlfa-failover` protects both directions and measures the result, and `mpls-isis-rlfa-session-protection` keeps the LDP session itself alive through the cut.

## Before you start

- Intermediate System to Intermediate System (IS-IS) basics: routers flood link-state entries, and each one computes shortest paths from the same map.
- Multiprotocol Label Switching (MPLS) and Label Distribution Protocol (LDP) basics, from the MPLS primer or the LDP labs: how a label is pushed, swapped and popped, and what implicit null means.

## Scenario

A regional provider has built its Multiprotocol Label Switching (MPLS) core as a ring of six routers, `r1` to `r6`, because a ring is the cheapest shape, in links, that still survives any single fiber cut. Inside the ring it runs Intermediate System to Intermediate System (IS-IS) as its Interior Gateway Protocol (IGP), and the Label Distribution Protocol (LDP) gives every IS-IS route a label. A customer's voice traffic goes between `h1` (behind `r1`) and `h2` (behind `r2`), normally over the direct `r1–r2` link.

The customer's contract says an outage on a fiber cut must stay under 50 milliseconds (ms). Today the network relies on IS-IS alone to reroute. In this series you measure what that costs. You find out why the usual cheap fix, the loop-free alternate (LFA), can't help on a ring. Then you build the fix that can: Remote Loop-Free Alternate (RLFA), with a targeted LDP session.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `h1` | customer site, source of the probe | — | `eth1` 192.168.1.10/24 |
| `r1` | ring router; the Point of Local Repair (PLR) for the `r1–r2` link | 10.255.0.1 | `eth1` 10.0.1.0/31 (to `r2`), `eth2` 10.0.6.1/31 (to `r6`), `eth3` 192.168.1.1/24 |
| `r2` | ring router, attaches `h2` | 10.255.0.2 | `eth1` 10.0.1.1/31 (to `r1`), `eth2` 10.0.2.0/31 (to `r3`), `eth3` 192.168.2.1/24 |
| `r3` | ring router | 10.255.0.3 | `eth1` 10.0.2.1/31, `eth2` 10.0.3.0/31 |
| `r4` | ring router, opposite `r1` | 10.255.0.4 | `eth1` 10.0.3.1/31, `eth2` 10.0.4.0/31 |
| `r5` | ring router | 10.255.0.5 | `eth1` 10.0.4.1/31, `eth2` 10.0.5.0/31 |
| `r6` | ring router, `r1`'s other neighbor | 10.255.0.6 | `eth1` 10.0.5.1/31, `eth2` 10.0.6.0/31 |
| `h2` | customer site, destination of the probe | — | `eth1` 192.168.2.10/24 |

Every ring link has IS-IS metric 10, so the shortest path between neighbors is always the direct link. IS-IS runs Level 2 only, on point-to-point links.

To make the outages repeatable, every router has the same IS-IS timers: `lsp-gen-interval 1` and a Shortest Path First (SPF) back-off of 2 seconds (`spf-delay-ietf init-delay 2000 …`). Real networks use shorter delays. Request for Comments (RFC) 8405 §6 suggests 50 ms as the default initial delay where the back-off is on by default. But some delay always remains, and that delay is what you are about to measure.

## Concepts for this lab

### What happens between a cut and a working path

When a link fails, a router doesn't reroute by magic. It has to notice, tell the others, and recompute. Each step takes time, and packets for the dead link are dropped all along:

1. **Detect.** `r1` loses carrier on `eth1`. Here that happens at once. On a long fiber that fails without a carrier loss, Bidirectional Forwarding Detection (BFD) or IS-IS hellos would have to notice instead.
2. **Flood.** `r1` and `r2` each send a new Link State Protocol Data Unit (LSP) without the dead adjacency.
3. **Wait and compute.** Each router waits for its SPF delay, then runs SPF again.
4. **Install.** The new routes go into the forwarding table, and then into the kernel.

Only after step 4 on every router on the path does traffic flow again. In this lab that is about 2 seconds, mostly step 3.

On real equipment the steps vary a lot. RFC 5714, the framework for fast reroute, gives rough orders of size ([RFC 5714 §4](https://www.rfc-editor.org/rfc/rfc5714.html#section-4)):

- **Detect:** a few milliseconds when the physical layer reports the failure, but up to tens of seconds when missed hellos have to reveal it.
- **Flood:** 10 to 100 ms per hop to pass the news on.
- **Compute:** a few milliseconds.
- **Install:** possibly several hundred milliseconds to load the changed routes into the forwarding hardware.

The disruption lasts until every router whose path changed has finished its steps, and RFC 5714 concludes that keeping loss close to the detection time takes a repair path prepared in advance. Shorter timers alone shrink each step but do not remove them (the lesson's own summary of that analysis).

<details class="deeper"><summary>Going deeper: the SPF back-off timers</summary>

Why wait at all before running SPF? Because one fiber cut produces several LSPs, arriving close together: one from each end, and one from any router whose links changed. Running SPF on the first one and again on each of the others uses control-plane resources and can leave routers on intermediate results ([RFC 8405 §1](https://www.rfc-editor.org/rfc/rfc8405.html#section-1)). RFC 8405 standardizes a back-off state machine that waits briefly on the first event and longer if events keep coming:

| State | Entered when | SPF delay used |
|---|---|---|
| Quiet | nothing has happened for `HOLDDOWN` | `INITIAL_SPF_DELAY` for the first event |
| Short wait | an event arrives in Quiet | `SHORT_SPF_DELAY` for further events |
| Long wait | `TIME_TO_LEARN` has passed since the first event, whether or not more events came | `LONG_SPF_DELAY`: an event this late suggests an unstable network, so back off hard |

The router returns to Quiet only after `HOLDDOWN` with no new event. FRRouting (FRR), the routing software in this lab, sets exactly these five values with `spf-delay-ietf init-delay … short-delay … long-delay … holddown … time-to-learn …`. This lab uses a 2,000 ms initial delay so the outage is long enough to see.

For implementations that enable it by default, RFC 8405 §6 says the defaults SHOULD be 50 ms initial, 200 ms short, 5,000 ms long, 500 ms time-to-learn and 10,000 ms holddown; operators set their own values.

The delays follow from a guess about what the events mean. A single event is probably one simple change, so react fast. Several events close together are probably one failure reported by several routers, so wait a little and handle them all in one run. Events that still arrive later are probably separate failures, so slow down ([RFC 8405 §4](https://www.rfc-editor.org/rfc/rfc8405.html#section-4)). The state machine goes by time and not by the number of events, which helps routers that saw different LSPs stay in step.

Why does this need a standard at all, when each router computes alone? Because vendors had built their own back-off algorithms. Routers that run SPF at different moments forward on different maps for a while, and packets can loop between them. RFC 8405, published in June 2018, gives them one algorithm, and recommends the same values on every router. It makes such loops less likely; it doesn't prevent them ([RFC 8405 §8](https://www.rfc-editor.org/rfc/rfc8405.html#section-8)).

</details>

```show
title: "IGP convergence after the r1–r2 link fails"
text: Simulated, slowed down. Each step is one of the four phases; the probe's packets are lost until the last one.
start:
  ports:
    r1:eth1: {text: "primary", tone: ok}
simulate:
  - caption: h1 sends echo requests to h2 twenty times a second. r1's only route for 192.168.2.0/24 is out eth1, straight to r2.
    send:
      - {path: [h1, r1, r2, h2], label: "echo request", color: "#e8590c", pdu: {proto: ICMP echo request, source address: 192.168.1.10, destination: 192.168.2.10, interval: 50 ms}}
  - caption: The r1–r2 link fails. r1 notices the carrier loss on eth1 as soon as the kernel reports it, and loses its route out eth1. It has no other route yet, so no packet for h2 gets through.
    links: {r1:eth1: down}
    ports: {r1:eth1: {text: "down", tone: bad}}
    send:
      - {from: h1, to: r1, label: "echo request", color: "#e8590c"}
      - {from: r1, to: r2, label: "echo request", color: "#c92a2a", drop: "no route", pdu: {proto: ICMP echo request, destination: 192.168.2.10, r1 next hop: "none (eth1 is down)"}}
  - caption: r1 floods a new LSP without its adjacency to r2, out its only remaining link. r6, r5, r4 and r3 pass it on. r2 floods its own the other way.
    send:
      - {path: [r1, r6, r5, r4, r3, r2], label: "LSP", color: "#1c7ed6", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, IS reach: "r6 (metric 10)", removed: "r2 adjacency"}, new: [removed]}
  - caption: Every router waits for its SPF delay (2 s here) before recomputing, so that a burst of changes costs one SPF run, not ten. Packets keep dying at r1.
    send:
      - {from: r1, to: r2, label: "echo request", color: "#c92a2a", drop: "no route yet"}
  - caption: SPF runs, and r1 installs the new route via r6 with LDP's label from r6. Traffic flows the long way round the ring, about two seconds after the cut.
    ports: {r1:eth2: {text: "new primary", tone: ok}, r1:eth1: {text: "down", tone: muted}}
    send:
      - {path: [h1, r1, r6, r5, r4, r3, r2, h2], label: "echo request", color: "#e8590c", pdu: {proto: ICMP echo request, destination: 192.168.2.10, r1 next hop: "10.0.6.0 (eth2)", r1 label: "26 (r6's)"}, new: [r1 next hop, r1 label]}
```

### Fast reroute: decide before the failure

The fix for the waiting is to do the thinking in advance. A router that runs fast reroute computes a **backup next hop** for each destination before anything fails. It keeps the backup ready beside the primary one. (Where it waits differs by router; the failover lab later in this series shows how FRR does it.) When the primary link dies, the router flips to the backup on its own, without telling anyone and without running SPF.

That router is called the **Point of Local Repair**, the PLR. Here `r1` is the PLR for the `r1–r2` link. The rest of the network still reconverges at its own pace; the backup only has to carry traffic until it does.

What this buys is a shorter list. Of the four steps above, only detection and a local switch are left in the outage; flooding, waiting and computing happen while traffic already flows on the backup. The price is paid in advance (the lesson's own list): extra computation after every topology change, a second next hop to store for each protected route, and spare capacity on links that normally don't need it. The backup is also computed for one assumed failure. If something else breaks at the same moment, it may not help.

The Internet Engineering Task Force (IETF) calls the idea Internet Protocol (IP) Fast Reroute. MPLS networks already had a fast reroute of their own, built on signaled tunnels ([RFC 4090](https://www.rfc-editor.org/rfc/rfc4090.html); the reading on RSVP-TE, the Resource Reservation Protocol with Traffic Engineering extensions, covers it). RFC 5714 is the framework for doing it with ordinary IP routing. It sorts the possible repairs by how far the packet must be sent: to another equal-cost next hop, to a neighbor, or further away ([RFC 5714 §5.2](https://www.rfc-editor.org/rfc/rfc5714.html#section-5.2)). This lab tries the middle one, and the next lab the last.

The catch is choosing a backup that is safe to use while every other router still believes the old topology.

### The loop-free alternate rule

The simplest backup is a **loop-free alternate (LFA)** (RFC 5286). It is one of the PLR's other neighbors that will forward the packet onward, not back. Neighbor N is a safe alternate for destination D when N's own shortest path to D doesn't go through the PLR:

**dist(N, D) < dist(N, PLR) + dist(PLR, D)**

If that is true, N's best path to D avoids the PLR, so N won't send the packet straight back. If it is false, N's best path to D runs through the PLR, and while N hasn't reconverged it does exactly that.

Two details make the rule practical. First, the PLR can check it alone. Every IS-IS router holds the same map, so it just runs SPF again with each neighbor as the starting point and reads off the neighbor's distances ([RFC 5286 §3](https://www.rfc-editor.org/rfc/rfc5286.html#section-3)). No neighbor has to cooperate, or even know. Second, the sign is strictly "less than". On a tie, N has two equally good paths, and one of them leads back through the PLR, so N might use it.

The abstract of RFC 5286 calls LFA a simple approach that needs no support from other routers, with a reach that depends on the network's topology. So, the lesson infers, a provider can switch it on one router at a time. Where no neighbor passes the test, the network is no worse off than one without fast reroute ([RFC 5286 §1](https://www.rfc-editor.org/rfc/rfc5286.html#section-1)).

`r1` has only one other neighbor, `r6`. Try the rule for `h2`'s network 192.168.2.0/24, which sits on `r2`. All costs are 10:

- dist(`r6`, `r2`) = 20, through `r1`. The other way, through `r5`, `r4` and `r3`, is 40.
- dist(`r6`, `r1`) + dist(`r1`, `r2`) = 10 + 10 = 20.

20 < 20 is false. `r6` is not a loop-free alternate for `h2`'s network.

```show
title: "Why r6 is no alternate for 192.168.2.0/24"
text: Simulated. What would happen if r1 sent h2's traffic to r6 the instant the link fails, before r6 has recomputed.
start:
  ports:
    r1:eth1: {text: "down", tone: bad}
  links: {r1:eth1: down}
tables:
  "r6: route for 192.168.2.0/24 (not yet reconverged)":
    columns: [destination, next hop, cost]
    rows:
      - [192.168.2.0/24, "r1 (eth2)", 20]
simulate:
  - caption: The r1–r2 link is down. Suppose r1 simply sends h2's packet to its other neighbor, r6.
    send:
      - {path: [h1, r1, r6], label: "echo request", color: "#e8590c"}
  - caption: r6 hasn't heard about the failure yet. Its shortest path to 192.168.2.0/24 is cost 20 through r1, so it sends the packet straight back.
    send:
      - {from: r6, to: r1, label: "echo request", color: "#c92a2a", pdu: {proto: ICMP echo request, destination: 192.168.2.10, r6 route: "via r1, cost 20"}}
  - caption: r1 sends it to r6 again, and r6 back again, until the Time to Live (TTL) runs out or r6 reconverges. That is a micro-loop, and LFA's rule exists to prevent it.
    send:
      - {from: r1, to: r6, label: "echo request", color: "#c92a2a"}
      - {from: r6, to: r1, label: "echo request", color: "#c92a2a", drop: "TTL expired"}
```

RFC 5286 names this **Inequality 1**, the loop-free condition. Two stricter variants give stronger guarantees. In them, E is the primary next hop (`r2` here):

| Name | Condition | Guarantees |
|---|---|---|
| Loop-free (Inequality 1) | dist(N, D) < dist(N, PLR) + dist(PLR, D) | N won't send it back to the PLR |
| Downstream path (Inequality 2) | dist(N, D) < dist(PLR, D) | N is strictly closer to D, so no loop even if several routers repair at once |
| Node protecting (Inequality 3) | dist(N, D) < dist(N, E) + dist(E, D) | N's path avoids E, so the repair survives the death of the router E, not only the link |

Why does the basic rule need stricter relatives? Because a link failure can turn out to be a failure of the whole neighbor. Say all of E died, and two of its neighbors each picked the other as a link-protecting alternate. Each hands its packets to the other, and they loop until the network converges. A downstream path rules that out, but it "can severely limit the coverage of alternates". So RFC 5286 tells routers to prefer a node-protecting alternate when one is available ([RFC 5286 §1.1](https://www.rfc-editor.org/rfc/rfc5286.html#section-1.1), [§3.6](https://www.rfc-editor.org/rfc/rfc5286.html#section-3.6)).

The rule does pass for a few destinations. Take the `r3–r4` link, 10.0.3.0/31. `r6` reaches it in 30 by `r5` and `r4`; through `r1` it would cost 10 + 30 = 40. 30 < 40, so `r6` is a valid LFA for it. On a ring, LFA protects the destinations nearer the far side of the ring. The ones just beyond the failed link stay unprotected, and those are the ones carrying the traffic.

```show
title: "Where r6 is an alternate: the r3–r4 link"
text: Simulated. For 10.0.3.0/31, r6's own shortest path goes away from r1, so handing it the packet is safe.
start:
  ports:
    r1:eth1: {text: "down", tone: bad}
  links: {r1:eth1: down}
tables:
  "r6: route for 10.0.3.0/31":
    columns: [destination, next hop, cost]
    rows:
      - [10.0.3.0/31, "r5 (eth1)", 30]
simulate:
  - caption: "The rule: dist(r6, 10.0.3.0/31) = 30 is less than dist(r6, r1) + dist(r1, 10.0.3.0/31) = 10 + 30 = 40. r6 is a loop-free alternate for this destination."
  - caption: r1 switches to its pre-computed backup when eth1 goes down. r6 forwards on its normal route, which never touched r1.
    send:
      - {path: [r1, r6, r5, r4], label: "to 10.0.3.1", color: "#2b8a3e", pdu: {proto: IPv4, destination: 10.0.3.1, r1 backup: "10.0.6.0 (eth2)", r6 route: "via r5, cost 30"}}
```

## Part 1 — Measure the gap

The **Tests** tab has **Probe: 20 pings a second for 20 s**. Each echo request is 50 ms apart, so each lost reply means up to 50 ms of outage. That rate stays inside the lab traffic budget.

**Predict.** Every router has a 2-second SPF delay. If you pull the `r1–r2` cable while the probe runs, about how many replies will be lost?

**Try it.** Start the probe. While it runs, right-click the `r1–r2` link on the topology and choose **Take link down (pull the cable)**, or run this from your terminal:

```bash
labctl link mpls-isis-rlfa-lfa-gap r1:eth1 down
```

When the probe ends, bring the link back with **Bring link up** (`labctl link mpls-isis-rlfa-lfa-gap r1:eth1 up`) and wait about 10 seconds for IS-IS and LDP to settle.

A probe run while writing this lab, with `ping -D -O` to timestamp each request:

```text
[1796915169.147809] no answer yet for icmp_seq=64
...
[1796915171.202923] no answer yet for icmp_seq=104
400 packets transmitted, 359 received, +2 errors, 10.25% packet loss, time 20490ms
```

### What happened

41 echo requests got no reply, from sequence 64 to 104: 2.05 seconds without traffic. An earlier run gave the same 41, at sequence 41 to 81. That is the SPF delay plus a little for flooding and installing routes.

The two "errors" are Internet Control Message Protocol (ICMP) error messages that came back instead of replies. A second run printed them: `From 192.168.1.1 icmp_seq=62 Destination Net Unreachable`, and the same for 63. For a moment after the carrier loss, `r1`'s route via `eth1` was gone and the new one was not yet computed, so `r1` itself answered.

Tuning the SPF delay down to 50 ms would shrink the gap, but not to zero. On a large network, a fast SPF on every flap is its own danger. That is why providers want a repair that doesn't wait for SPF at all.

You can watch the wait itself. Run this on `r1` while the cut is fresh: once within half a second, and
again a few seconds later. (After half a second it already reads `LONG_WAIT`, as explained below.)

```on:r1
show isis spf-delay-ietf
```

```text
    SPF delay status: Pending, due in 1534 msec
    Current state:     SHORT_WAIT
    First event:       UTC Tue 2026-12-08 15:21:13.632600
    Last event:        UTC Tue 2026-12-08 15:21:13.639731
```

```text
    SPF delay status: Not scheduled
    Current state:     LONG_WAIT
```

(Other lines cut.) Read it as a story:

- **Before the cut** the state was `QUIET`, with `Init timer: 2000 msec`.
- **The first event**, `r1`'s own LSP change, moved it to `SHORT_WAIT`, with the SPF run due 2 seconds later. Half a second on, 1,534 ms were still to go.
- **A second event** arrived seven milliseconds after the first. It joined the same pending run instead of starting another.
- **After `TimeToLearn`** (500 ms, counted from the first event), it moved on to `LONG_WAIT`. No further event is needed for that; the timer alone does it. Only an event that arrives now would get the long delay, because RFC 8405 takes late events as a sign of an unstable network. It returns to `QUIET` after the 10-second `Holddown` with no new events.

Afterwards `show ip route 192.168.2.0/24` reads `metric 60`, `via 10.0.6.0, eth2, label 26`: the long way, with `r6`'s label. Timestamps are per run.

```show
title: "Part 1: the probe across the cut"
text: Simulated, Part 1. Sequence numbers are from the run printed above; the timers and the numbers of the two errors are from other runs. Yours will differ by a few packets.
tables:
  "h1: probe (50 ms apart)":
    columns: [what, seq]
    rows:
      - [last reply before the cut, "63"]
  "r1: SPF back-off":
    columns: [state, SPF]
    rows:
      - [QUIET, "not scheduled"]
start:
  ports: {r1:eth1: {text: "primary", tone: ok}}
simulate:
  - caption: "Echo requests every 50 ms take the direct r1–r2 link. Replies 1 to 63 come back."
    send:
      - {path: [h1, r1, r2, h2], label: "echo", color: "#e8590c"}
  - caption: "The cable is pulled. r1 loses its route via eth1 at once and, with nothing computed yet, answers h1 itself with Destination Net Unreachable: the two errors in the summary line (seq 62 and 63 in the run that printed them)."
    links: {r1:eth1: down}
    ports: {r1:eth1: {text: "down", tone: bad}}
    send:
      - {from: h1, to: r1, label: "echo", color: "#e8590c"}
      - {from: r1, to: h1, label: "Net Unreachable", color: "#c92a2a", at: 0.7, pdu: {proto: ICMP, Type: "3 (unreachable)", Code: "0 (net)", Source: 192.168.1.1}, tag: [Code]}
    tables: {"h1: probe (50 ms apart)": {set: [[errors, "2"]]}}
  - caption: "The topology change starts r1's back-off: SHORT_WAIT, SPF due in 2,000 ms. A second event 7 ms later (LSPs keep arriving round the ring) joins the same run."
    send:
      - {path: [r2, r3, r4, r5, r6, r1], label: "LSPs", color: "#1c7ed6"}
    tables: {"r1: SPF back-off": {set: [[SHORT_WAIT, "due in 2,000 ms"]]}}
  - caption: "Until SPF has run, requests are dropped silently. In all, 41 requests get no reply: 'no answer yet' for seq 64 to 104."
    send:
      - {from: h1, to: r1, label: "echo …104", color: "#e8590c", drop: "no route"}
    tables: {"h1: probe (50 ms apart)": {set: [[no answer, "64 … 104"]]}, "r1: SPF back-off": {set: [[LONG_WAIT, "ran once"]]}}
  - caption: "SPF runs. r1 installs 192.168.2.0/24 via r6 with label 26, metric 60, and replies return from seq 105 on: 2.05 seconds of the probe lost."
    ports: {r1:eth2: {text: "new primary", tone: ok}}
    send:
      - {path: [h1, r1, r6, r5, r4, r3, r2, h2], label: "echo · label 26", color: "#2b8a3e"}
    tables: {"h1: probe (50 ms apart)": {set: [[first reply after, "105"]]}}
```

```show
title: The probe moving to the long way round
text: Live. Start the probe, then pull the r1–r2 link; labeled echo requests appear on r1–r6 once SPF has run, about 2 s after the cut.
live:
  link: r1:eth2
  filter: mpls
  label: "echo · via r6"
  color: "#2b8a3e"
```

```quiz
question: "In the probe, which phase took most of the 2 seconds of outage?"
choices:
  - text: "Detecting the failure"
    why: "Detection was almost instant: r1 lost carrier on eth1, a pulled cable is the fastest failure to notice."
  - text: "Flooding the new LSPs around the ring"
    why: "The measured outage, 2.05 s, is barely more than the 2,000 ms SPF delay, so in this lab flooding and route installation together took only the remaining few tens of milliseconds. On real networks flooding time depends on hop count, link delay and LSP pacing."
  - text: "Waiting for the SPF delay before recomputing"
    correct: true
    why: "Every router waits 2 seconds (init-delay 2000) before running SPF, and nothing can be rerouted before that."
```

## Part 2 — Classic LFA on r1

**Predict.** Concepts showed why 192.168.2.0/24 can't be protected. After you enable LFA on `r1`'s `eth1`, how many routes do you expect `show isis fast-reroute summary level-2` to count under Classic LFA? Can you name them before you look?

```show
title: "Classic LFA: compute the backup in advance"
text: Simulated. What enabling LFA on r1's eth1 changes, before anything fails.
tables:
  "r1: forwarding entries after LFA runs":
    columns: [destination, primary, backup]
    rows:
      - [10.0.3.0/31, "r2 (eth1)", "—"]
      - [192.168.2.0/24, "r2 (eth1)", "—"]
simulate:
  - caption: After every normal SPF run, r1 runs extra computations, one from the point of view of each neighbor, on the topology as it is now. With those distances it tests each destination against the LFA rule.
  - caption: For 10.0.3.0/31 the rule holds through r6. r1 records r6 as a backup next hop now, while everything still works.
    tables: {"r1: forwarding entries after LFA runs": {set: [[10.0.3.0/31, "r2 (eth1)", "r6 (eth2)"]]}}
  - caption: For 192.168.2.0/24 the rule fails, and r1 has no other neighbor to try. The route stays unprotected, and a cut still costs a full IGP convergence.
    tables: {"r1: forwarding entries after LFA runs": {set: [[192.168.2.0/24, "r2 (eth1)", "none"]]}}
```

**Task 1.** On `r1`, enable classic LFA for Level 2 on `eth1`, the interface whose failure it should protect against.

```on:r1
configure terminal
interface eth1
 isis fast-reroute lfa level-2
exit
end
```

Then look at the summary and at the routing table:

```on:r1
show isis fast-reroute summary level-2
```

```text
 IS-IS L2 IPv4 Fast ReRoute summary:

 Protection \ Priority     Critical  High      Medium    Low       Total
 --------------------------------------------------------------------------
 Classic LFA               0         0         0         2         2
 Remote LFA                0         0         0         0         0
 Topology Independent LFA  0         0         0         0         0
 ECMP                      0         0         1         0         1
 Unprotected               0         0         4         5         9
 Protection coverage       0.00%     0.00%     20.00%    28.57%    25.00%
```

```on:r1
show ip route isis
```

> **Your label numbers may differ.** The labels shown here come from one run of the lab. In FRRouting (FRR), the routing software on these routers, `zebra` hands out label blocks in the order the daemons ask for them. Each daemon picks labels from its block in the order it learns prefixes. So the numbers can change between starts (`show debugging label-table` shows which blocks each daemon got). What each label does, push, swap or pop, does not change.

```text
I   10.0.1.0/31 [115/20] via 10.0.1.1, eth1 inactive, weight 1, backup 0, 00:00:12
  b                        via 10.0.6.0, eth2, weight 1
I>* 10.0.2.0/31 [115/20] via 10.0.1.1, eth1, label implicit-null, weight 1, 00:00:41
I>* 10.0.3.0/31 [115/30] via 10.0.1.1, eth1, label 16, weight 1, backup 0, 00:00:12
  b                        via 10.0.6.0, eth2, weight 1
```

### What happened

Only two routes gained a backup, shown on the `b` line under each:

- 10.0.3.0/31, the `r3–r4` link, as worked out in Concepts;
- 10.0.1.0/31, the protected link's own subnet.

The summary counts them under Classic LFA, and the Protection coverage is 25%. The routes that matter are not there. `show ip route 192.168.2.0/24` still lists a single next hop, `10.0.1.1, via eth1, label implicit-null`, with no `b` line. `r6` fails the LFA rule for every destination on `r2`'s side, exactly as in the second card.

The priority columns come from FRR's default classification: loopbacks (/32) are Medium, everything else Low. The single equal-cost multipath (ECMP) entry is `r4`'s loopback. `r1` reaches it equally both ways round the ring, so the other equal-cost path protects it for free.

So classic LFA adds almost nothing on a ring. This is not a quirk of FRR. RFC 7490, which defines the fix you build next, starts from the same observation: ring-based topologies "are not well protected by LFAs alone" ([RFC 7490 §1](https://www.rfc-editor.org/rfc/rfc7490.html#section-1)).

In a more meshed network the picture is much better. RFC 6571 simulated LFA on 11 provider core topologies. LFA protected between 67% and 99% of the destinations behind their links, 89% on average ([RFC 6571 §4.3](https://www.rfc-editor.org/rfc/rfc6571.html#section-4.3)). The RFC draws the same lesson from the wide spread: it calls for case-by-case analysis of each network. This lab's own point is that topology isn't a free choice either: where the fiber runs, and what it costs, can lead a backbone to a ring like this one.

The next lab sends the packet to a router far enough round the ring that its own shortest path no longer comes back.

```quiz
question: "Why does classic LFA leave 192.168.2.0/24 unprotected on r1?"
choices:
  - text: "Because LFA only protects loopback addresses"
    why: "LFA protects any IGP prefix; it protected the 10.0.3.0/31 link subnet here."
  - text: "Because r1's only other neighbor, r6, has its own shortest path to r2 through r1"
    correct: true
    why: "dist(r6, r2) = 20 is not less than dist(r6, r1) + dist(r1, r2) = 20, so r6 would send the packet straight back."
  - text: "Because LDP has no label for 192.168.2.0/24 on r6"
    why: "r6 has a label for it; classic LFA doesn't even need one, since it sends the packet as plain IP to a direct neighbor."
```

```quiz
question: "LFA is enabled on r1's eth1 only. Which failure does it protect against?"
choices:
  - text: "Failure of r1's link to r2"
    correct: true
    why: "In FRR fast reroute is configured on the protected interface: the backups are computed for the loss of that link."
  - text: "Failure of r1's link to r6"
    why: "That would need fast reroute on eth2. Configuring eth1 protects destinations whose primary next hop is out eth1."
  - text: "Any failure anywhere in the ring"
    why: "A PLR only protects its own links (or neighbors); a failure elsewhere is repaired by the router next to it, or by IGP convergence."
```

## Security lens

- Fast reroute prepares a second path that is not the shortest. Traffic can suddenly run through routers and links it never touched before, for as long as the repair lasts.
- What can go wrong: a backup through a link with a lower capacity, or through a site where you don't apply the same filters, carries all of the primary's traffic. RFC 7916 describes such a case: a router repairs a core link through the low-capacity links of a customer-facing router, and customers the failure never touched lose packets ([RFC 7916 §3.1](https://www.rfc-editor.org/rfc/rfc7916.html#section-3.1)).
- Notice it: `show ip route` marks backup next hops with `b`; `show isis fast-reroute summary` shows how many routes are protected.
- Stop it: exclude unsuitable alternates (FRR has `isis fast-reroute lfa level-2 exclude interface …` and tie-breakers), and plan the capacity of the backup paths, not only the primary ones.

## Summary

- After a cut, an IGP must detect the failure, flood it, compute new paths and install them. Packets for the dead link are lost until the last step is done.
- Shorter timers shrink the gap but don't close it. Loss close to the detection time needs a backup that was computed before the failure.
- The router next to the failure, the Point of Local Repair, switches to its backup alone, without telling anyone and without running SPF.
- A neighbor is a loop-free alternate only if its own shortest path to the destination doesn't lead back through that router. The test is a strict inequality, so a tie fails it.
- On a ring with equal metrics, the destinations on the far side of the failed link have no loop-free alternate, and those are the routes that matter.
- You measured 41 lost echo requests, 2.05 seconds, and nearly all of it was the 2-second SPF delay.
- You turned on classic LFA on r1 and it protected only two routes. The route to h2's network stayed unprotected.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Point of Local Repair (PLR) | The router next to the failure that switches traffic to a backup on its own | Fast reroute: decide before the failure |
| Convergence | Detecting, flooding, computing and installing, until every affected router has a working path | What happens between a cut and a working path |
| SPF delay | The wait between a topology change and the new shortest path computation | What happens between a cut and a working path |
| Fast reroute | Switching to a backup next hop that was computed before the failure | Fast reroute: decide before the failure |
| Loop-free alternate (LFA) | A neighbor that will forward the packet onward and not back to the PLR | The loop-free alternate rule |
| Inequality 1 | The loop-free condition: dist(N, D) < dist(N, PLR) + dist(PLR, D) | The loop-free alternate rule |
| Downstream path | A stricter condition: the neighbor is closer to the destination than the PLR is | The loop-free alternate rule |
| Node protecting | A stricter condition: the neighbor's path also avoids the next router, not only the link | The loop-free alternate rule |
| Micro-loop | Packets bouncing between two routers because one still uses its old route | The loop-free alternate rule |

## Verify

```console
labctl check mpls-isis-rlfa-lfa-gap
```

## Further consideration

1. Add a direct `r6–r2` link with metric 30 to the ring in your head. Is `r6` now an LFA for 192.168.2.0/24? Work out the inequality.
2. LFA also has node protection: a backup that survives the death of `r2` itself, not only the link. Why can't any backup protect 192.168.2.0/24 against the loss of `r2`?
3. The probe sends one echo request every 50 ms, so it can't see an outage shorter than that. How would you measure a repair that takes 10 ms?

## Reference

- [RFC 5286](https://www.rfc-editor.org/rfc/rfc5286.html): Basic Specification for IP Fast Reroute: Loop-Free Alternates, §3 for the inequality, §1 for its purpose and limits, §1.1 for node failures and downstream paths, §3.6 for the selection rules (Introduction, Concepts, Part 2)
- [RFC 4090](https://www.rfc-editor.org/rfc/rfc4090.html): Fast Reroute Extensions to RSVP-TE for LSP Tunnels, the MPLS fast reroute built on signaled tunnels (Introduction, Concepts)
- [RFC 5714](https://www.rfc-editor.org/rfc/rfc5714.html): IP Fast Reroute Framework, the PLR and repair phases; §4 for the rough duration of each step, §5.2 for the kinds of repair (Introduction, Concepts)
- [RFC 6571](https://www.rfc-editor.org/rfc/rfc6571.html): Loop-Free Alternate (LFA) Applicability in Service Provider (SP) Networks, §4.3 for coverage measured on 11 provider cores (Introduction, Part 2)
- [RFC 7490 §1](https://www.rfc-editor.org/rfc/rfc7490.html#section-1): Remote LFA, why rings are not well protected by LFAs alone (Introduction, Part 2)
- [RFC 7916 §3.1](https://www.rfc-editor.org/rfc/rfc7916.html#section-3.1): Operational Management of Loop-Free Alternates, a badly placed alternate that congests other traffic (Security lens)
- [RFC 8405](https://www.rfc-editor.org/rfc/rfc8405.html): SPF back-off delay algorithm for link-state IGPs, the `spf-delay-ietf` timers (Scenario, Part 1); §5–6 for the QUIET, SHORT_WAIT and LONG_WAIT states and the suggested default values, §1 and §4 for the reasoning, §8 for micro-loops (Going deeper)
- [FRR IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis fast-reroute lfa`, `show isis fast-reroute summary` (Part 2)
- Live output from this lab (FRR 10.4): a second probe run with its Destination Net Unreachable errors and sequence numbers, `show isis spf-delay-ietf` during the wait, `r1`'s route after convergence
