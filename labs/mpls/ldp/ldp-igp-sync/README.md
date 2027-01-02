# LDP–IGP synchronization

## Introduction

**The problem.** The routing protocol and the Label Distribution Protocol (LDP) are separate
protocols. When a core link comes back, Intermediate System to Intermediate System (IS-IS) can move
traffic onto it before LDP has exchanged labels there. For that window, and for as long as LDP stays
broken on a link the routing still uses, labeled traffic is dropped while every route looks fine.
LDP–Interior Gateway Protocol (IGP) synchronization makes the routing protocol wait for LDP.

**Where it came from.** `mpls-primer` and `mpls-reading-mpls-and-ldp` tell the Multiprotocol Label
Switching (MPLS) and LDP stories. Markus Jork, Alia Atlas and Luyuan Fang published Request for Comments (RFC) 5443 in
March 2009. The idea was older: the RFC points to a 2004 article in the Institute of Electrical and
Electronics Engineers (IEEE) Communications Magazine, by a group that included Atlas and Fang, on
detecting LDP failures and recovering from them
([RFC 5443 §6.2](https://www.rfc-editor.org/rfc/rfc5443.html#section-6.2)).

**Where this lab fits.** This is the last lab of the `mpls-ldp` series, after
`mpls-ldp-mtu-label-stack`, and it finishes the core the `mpls-l3vpn` series runs on.
`mpls-l3vpn-ldp-igp-sync`, later in the module, comes back to the same fix on a core with a
redundant path and a Virtual Private Network (VPN) running over it.

## Before you start

- `mpls-ldp-mtu-label-stack`: the previous lab, which leaves the Label Distribution Protocol (LDP) `/32` Label Switched Paths (LSPs) up across 1520-byte core links.
- From the earlier LDP labs: how LDP finds a neighbor and opens its session, and why a labeled packet is lost where a router has no label for it.
- Intermediate System to Intermediate System (IS-IS) basics: adjacencies, link metrics, and how each router computes shortest paths from the flooded link-state database.

## Scenario

Your four-router Intermediate System to Intermediate System (IS-IS) and LDP core (`pe1 — p1 — p2 — pe2`) now runs Ordered Control, host-route label filtering, Pipe-mode Time to Live (TTL), and 1520-byte core Maximum Transmission Units (MTUs). One classic failure mode remains. IS-IS and LDP are independent protocols, so IS-IS can bring a link into the shortest path **before** LDP finishes exchanging labels. Multiprotocol Label Switching (MPLS) traffic is then silently black-holed. In this lab you enable **LDP–Interior Gateway Protocol (IGP) Synchronization** (Request for Comments (RFC) 5443) so IS-IS holds a link at maximum metric until LDP is ready.

| Node | Role | Loopback (`lo`) | Core Interfaces |
|------|------|-----------------|-----------------|
| `pe1` | Label Edge Router (LER) | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → `p1` |
| `p1` | Core Label Switching Router (LSR) | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `pe1`, `eth2` `10.0.2.0/31` → `p2` |
| `p2` | Core LSR | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `p1`, `eth2` `10.0.3.0/31` → `pe2` |
| `pe2` | LER | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → `p2` |

## Concepts for this lab

For the full background on LDP and IGP interaction, read `mpls-reading-mpls-and-ldp`. Everything you need for this lab is taught here.

### The IGP-before-LDP black hole

When a failed core link comes back up, IS-IS can form an adjacency and move traffic onto the link before LDP is ready, which RFC 5443 lists as one cause of the problem ([RFC 5443 §1](https://www.rfc-editor.org/rfc/rfc5443.html#section-1)). LDP still has to exchange Hellos on User Datagram Protocol (UDP) port 646, open a Transmission Control Protocol (TCP) session on port 646, and send its Label Mapping messages. During that window, a router sends labeled traffic, such as Layer 3 Virtual Private Network (L3VPN) packets, down a link that has **no LDP label**. The traffic is lost. The same happens any time LDP fails while IS-IS stays up.

Why don't the two just wait for each other? The RFC's account is that LDP sets up label paths along whatever route Internet Protocol (IP) forwarding has chosen, and has no way to correct the problem. It puts it plainly: LDP "is not a routing protocol", so it can't send traffic another way ([RFC 5443 §1](https://www.rfc-editor.org/rfc/rfc5443.html#section-1)). One link without labels anywhere on the shortest path is enough to break the service that depends on it.

A slow start isn't the only cause. The RFC also lists configuration errors and implementation bugs, and those don't heal by themselves. The lesson's own example: someone who adds a core link and forgets to turn LDP on creates the same hole, and it stays open until somebody finds it.

**A note on names.** IS-IS calls its link-state database entries **Link State Protocol Data Units**, and also abbreviates them LSP. In this lab, "LSP" in an IS-IS context (the cards below, `show isis database`) means that database entry, not a Label Switched Path.

```show
title: "IS-IS is back before LDP is"
text: Simulated, without LDP–IGP sync. The p1–p2 link has just come back up.
start:
  ports:
    p1:eth2: {text: "IS-IS up · LDP down", tone: warn}
simulate:
  - caption: The IS-IS adjacency on p1–p2 comes up within a second, and p1 floods an LSP with the link at its normal metric 10. Traffic moves back onto it.
    send:
      - {from: p1, to: pe1, label: "IS-IS LSP", color: "#1c7ed6", pdu: {proto: IS-IS L2 LSP, LSP ID: p1.00-00, IS reach: "p2, metric 10"}}
  - caption: LDP is still sending Hellos and opening its TCP session, so p1 has no label from p2 yet. A labeled VPN packet from pe1 reaches p1, which has no outgoing label and sends it on without one.
    send:
      - {from: pe1, to: p1, label: "[label|VPN] packet", color: "#e8590c", pdu: {proto: MPLS + VPN packet, transport label: "p1's label", VPN label: "pe2's label"}}
      - {from: p1, to: p2, label: "no transport label", color: "#c92a2a", drop: "black hole", pdu: {proto: MPLS + VPN packet, transport label: none, VPN label: "pe2's label (meaningless at p2)"}}
  - caption: A few seconds later LDP is OPERATIONAL and the labels arrive. Until then, everything sent over the link was lost.
    ports: {p1:eth2: {text: "IS-IS up · LDP up", tone: ok}}
```

### How RFC 5443 closes the window

**The idea.** Don't send traffic over a link until it has labels. **LDP–IGP Synchronization** (RFC 5443) couples the two protocols to do that. While LDP is not ready on an interface, IS-IS advertises that link with its **maximum wide metric (`16777214`, `2^24 - 2`)**. Any other synchronized path in the network then wins the Shortest Path First (SPF) calculation. Once LDP is ready, IS-IS restores the normal link metric (`10`).

In FRRouting (FRR), two of the router's own processes work this out. The LDP process, `ldpd`, tells the IS-IS process, `isisd`, that the interface is synchronized when two things are true: the LDP session is `OPERATIONAL`, and a wait-for-sync timer has run out. The timer is 10 seconds by default in the FRR 10.4 source. It only allows time for the labels; ldpd does not check that every label has arrived.

**What it buys and what it costs.** The RFC says the fix needs no protocol changes and is a local implementation issue ([RFC 5443 §2](https://www.rfc-editor.org/rfc/rfc5443.html#section-2)). The lesson's own reading: each router only passes a note between two of its own processes, so you can turn it on one router at a time.

In return, plain IP traffic may take a longer path for a while, since a cost change applies to all traffic and not only to labeled packets. The RFC says the mechanism applies where keeping labeled traffic alive matters more than always using the best IP path. It also warns that it only helps if another path exists with enough bandwidth ([RFC 5443 §3](https://www.rfc-editor.org/rfc/rfc5443.html#section-3)).

```mermaid
stateDiagram-v2
  [*] --> NotAchieved: Link up (IS-IS up, LDP down)
  NotAchieved --> NotAchieved: IS-IS advertises metric 16777214
  NotAchieved --> SyncAchieved: LDP OPERATIONAL + labels synced
  SyncAchieved --> SyncAchieved: IS-IS restores metric 10
  SyncAchieved --> NotAchieved: LDP session drops
```

Step by step, when the `p1–p2` link comes back after a failure:

1. The link comes up. IS-IS exchanges hellos and the adjacency reaches `Up`.
2. `isisd` asks: is LDP synchronized on this interface? Not yet, so `p1` floods its IS-IS link-state packet with the `p1–p2` link at metric `16777214`. Every router's SPF keeps using the old path; the link is usable only if there is no other way.
3. LDP Hellos are exchanged, the TCP session opens (or an existing session gains this adjacency) and Label Mappings arrive.
4. `ldpd` tells `isisd`, through `zebra`, that the interface is synchronized. `p1` floods a new LSP with the normal metric `10`, and traffic moves onto the link, now with labels in place.

### The holddown timer

What if LDP *never* comes up on the link? RFC 5443 mentions a configurable **holddown timer** as a simple way to judge when LDP is ready: give the session time to form, then declare it operational. It leaves the default undefined, because label tables and equipment vary so much ([RFC 5443 §2](https://www.rfc-editor.org/rfc/rfc5443.html#section-2)).

In FRR, when the timer expires `isisd` restores the link's normal metric anyway; FRR shows it as `holddown timer in seconds`, and its default `0` means no timer: wait forever (`isisd/isis_ldp_sync.c`, `lib/ldp_sync.h`).

The lesson's own reasoning: waiting forever is the safe choice when every link has an alternative. A finite holddown suits a link that is the only path somewhere: after the timer, plain Internet Protocol (IP) traffic at least flows normally over it, even if labeled traffic can't.

<details class="deeper"><summary>Going deeper: when is LDP "synchronized", and the same idea in other IGPs</summary>

RFC 5443 defines "LDP is operational" on a link as three things: a Hello adjacency on the link, a session with that peer, and all label bindings exchanged. The last is hard for a router to know, so the RFC accepts "some estimation". RFC 5919 adds a precise signal, the **End-of-LIB** notification, which a peer may send after its initial Label Mappings; on receiving it, a router knows the peer has finished and can tell the IGP to use the normal cost.

Guessing can go wrong both ways, which is the reason RFC 5919 gives for the signal. Guess too soon and traffic is dropped; guess too late and it stays on the longer path for no reason ([RFC 5919 §5.1](https://www.rfc-editor.org/rfc/rfc5919.html#section-5.1)).

For IS-IS the RFC's maximum metric is 2^24 − 2 (`0xFFFFFE`, 16,777,214); 2^24 − 1 would take the link out of the topology altogether. For Open Shortest Path First (OSPF) it is `LSInfinity` (`0xFFFF`, 65,535). On broadcast segments such as a shared Ethernet, the RFC notes that this cost-out (raising the link to its maximum cost) can only be applied to the link as a whole, not to one peer, so the operator must decide whether one peer without LDP should divert traffic from all of them.

RFC 6138 takes another route for those segments. The router whose link is coming up leaves the link out of its link-state advertisement until LDP is working with every neighbor there. It makes one exception: if the link is the only way to reach that network, it is advertised at once ([RFC 6138 §4](https://www.rfc-editor.org/rfc/rfc6138.html#section-4)). RFC 6138 was edited by S. Kini and W. Lu of Ericsson in February 2011.

</details>

```show
title: "With LDP–IGP sync: max metric until the labels are there"
text: Simulated, after Task 1. LDP on p1's eth2 goes down and then recovers.
start:
  ports:
    p1:eth2: {text: "sync achieved", tone: ok}
simulate:
  - caption: The LDP session on eth2 drops. ldpd tells isisd through zebra, and IS-IS marks the interface "sync not achieved".
    ports: {p1:eth2: {text: "sync not achieved", tone: bad}}
  - caption: p1 floods a new LSP with the p1–p2 link at the maximum wide metric, 16777214. Any other path wins; with no other path, the link remains a last resort.
    send:
      - {from: p1, to: pe1, label: "IS-IS LSP", color: "#e8590c", pdu: {proto: IS-IS L2 LSP, LSP ID: p1.00-00, IS reach: "p2, metric 16777214"}, new: [IS reach]}
  - caption: LDP comes back, the session is OPERATIONAL and the label exchange is done. Sync is achieved, and the metric returns to 10.
    ports: {p1:eth2: {text: "sync achieved", tone: ok}}
    send:
      - {from: p1, to: pe1, label: "IS-IS LSP", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: p1.00-00, IS reach: "p2, metric 10"}, new: [IS reach]}
```

```show
title: "One real bounce of LDP on p1's eth2, timed"
text: "A real run after Task 1: p1 took eth2 out of LDP, waited 40 seconds, and put it back, while a script read p1's state about once a second."
scene:
  type: lanes
  from: "mpls-ldp-ldp-igp-sync after Task 1: ldp-sync, ldp neighbor, isis database p1.00-00 on p1"
  lanes: [{ldp: "LDP with p2"}, {sync: "eth2 sync state"}, {metric: "p1's cost to p2"}]
  slots: [{brk: "0 s: LDP off"}, {lsp: "24 s"}, {lon: "40 s: LDP on again"}, {sync: "+10.6 s"}, {cost: "+15.3 s"}]
simplifies: "Times are from one run, read about once a second, so each is good to about a second. The cost is the metric in p1's own LSP, the one other routers use."
simulate:
  - caption: "p1 takes eth2 out of LDP. The session to p2 ends and the state turns to Sync not achieved at once. But p1's LSP still says cost 10 to p2: no new LSP yet."
    pins: {now: brk}
    mark: {ldp.brk: {text: "none", tone: bad}, sync.brk: {text: "not achieved", tone: bad}, metric.brk: {text: "10 (old LSP)", tone: warn}}
  - caption: "24 seconds after the break, p1 floods a new LSP (sequence 0x07 → 0x08) with the cost to p2 at 16777214. Only now do the other routers learn to avoid the link."
    pins: {now: lsp}
    mark: {ldp.lsp: {text: "none", tone: bad}, sync.lsp: {text: "not achieved", tone: bad}, metric.lsp: {text: "16777214", tone: ok}}
  - caption: "eth2 goes back into LDP. The session is OPERATIONAL within a second, but the state stays Sync not achieved and the cost stays at 16777214."
    pins: {now: lon}
    mark: {ldp.lon: {text: "OPERATIONAL", tone: ok}, sync.lon: {text: "not achieved", tone: warn}, metric.lon: {text: "16777214", tone: warn}}
  - caption: "10.6 seconds after LDP came back: Sync achieved. The labels have had time to arrive."
    pins: {now: sync}
    mark: {ldp.sync: {text: "OPERATIONAL", tone: ok}, sync.sync: {text: "achieved", tone: ok}, metric.sync: {text: "16777214", tone: warn}}
  - caption: "15.3 seconds after LDP came back, p1 floods another LSP with the cost back at 10. The link carries labeled traffic again."
    pins: {now: cost}
    mark: {ldp.cost: {text: "OPERATIONAL", tone: ok}, sync.cost: {text: "achieved", tone: ok}, metric.cost: {text: "10", tone: ok}}
```

## Turn on LDP–IGP sync and watch the metric

As an analogy (ours, not from a source), think of a highway bridge that just finished repaving. Opening the lanes before the toll booths boot up causes every car to pile up at the gate. LDP–IGP sync keeps the bridge's routing cost set to "avoid unless there is no other road" (`16777214`) until the toll booth (LDP) signals that it is open for traffic.

```show
title: IS-IS advertises max metric 16777214 whenever LDP is down on a link
text: Step through p1 after Task 1, when LDP on its link to p2 goes down and comes back while IS-IS stays up.
simulate:
  - caption: LDP stops on p1's eth2 while the IS-IS adjacency to p2 stays up. ldpd tells isisd, and the interface becomes "sync not achieved".
    ports: {p1:eth2: {text: "sync not achieved", tone: bad}}
  - caption: p1 floods a new LSP with the p1–p2 link at the maximum wide metric, 16777214. Traffic avoids the link if any other path exists, so no labeled packet is sent where there is no label.
    send:
      - {from: p1, to: pe1, label: "IS-IS LSP: p1–p2 metric 16777214", color: "#e8590c", pdu: {proto: IS-IS L2 LSP, LSP ID: p1.00-00, IS reach: "p2, metric 16777214"}, new: [IS reach], tag: [IS reach]}
  - caption: LDP comes back on eth2, the session is OPERATIONAL and the labels have been exchanged. Sync is achieved.
    ports: {p1:eth2: {text: "sync achieved", tone: ok}}
  - caption: p1 floods its LSP again with the normal metric 10, and traffic returns to the link, now with labels in place.
    send:
      - {from: p1, to: pe1, label: "IS-IS LSP: p1–p2 metric 10", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: p1.00-00, IS reach: "p2, metric 10"}, new: [IS reach], tag: [IS reach]}
```

**Predict:** After Task 1 you will remove `eth2` from LDP on `p1` and leave IS-IS running. You know the neighbor entry for `p2` (`0000.0000.0003.00`) in `p1`'s IS-IS LSP will jump to the maximum metric. Which other entry in that LSP will change too, and why?

**Task 1.** Enable `mpls ldp-sync` under `router isis core` on `pe1`, `p1`, `p2`, and `pe2`:

```on:pe1
configure terminal
router isis core
 mpls ldp-sync
exit
end
```

```vendors
ios-xe:
  cmd: |
    router isis core
     mpls ldp sync
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mpls/command/mp-cr-book/mp-m2.html
```

```on:p1
configure terminal
router isis core
 mpls ldp-sync
exit
end
```

```on:p2
configure terminal
router isis core
 mpls ldp-sync
exit
end
```

```on:pe2
configure terminal
router isis core
 mpls ldp-sync
exit
end
```

Verify LDP–IGP sync state on `p1`:

```on:p1
show isis mpls ldp-sync
```

```text
eth1
  LDP-IGP Synchronization enabled: yes
  holddown timer in seconds: 0
  State: Sync achieved
eth2
  LDP-IGP Synchronization enabled: yes
  holddown timer in seconds: 0
  State: Sync achieved
```

### Break LDP on `p1–p2` and watch the IS-IS metric jump

Try it (exploration, not a graded task): remove `eth2` from LDP on `p1` while leaving IS-IS untouched, then inspect `show isis mpls ldp-sync` and `show isis database detail p1.00-00`:

```on:p1
configure terminal
mpls ldp
 address-family ipv4
  no interface eth2
 exit-address-family
exit
end
```

```on:p1
show isis mpls ldp-sync
show isis database detail p1.00-00
```

`eth2` turns to `State: Sync not achieved` at once. The metric changes only when `p1` floods a new LSP, which can take a while: in one run it came 24 seconds after the break (the timed card in Concepts). If the entry for `p2` still shows `Metric: 10`, wait half a minute and look again. Then `p1`'s IS-IS LSP has the link metric to `p2` raised from `10` to **`16777214`**:

```text
  Extended Reachability: 0000.0000.0001.00 (Metric: 10)
  Extended Reachability: 0000.0000.0003.00 (Metric: 16777214)
  IPv4 Interface Address: 10.255.0.2
  Extended IP Reachability: 10.0.1.0/31 (Metric: 10)
  Extended IP Reachability: 10.255.0.2/32 (Metric: 10)
  Extended IP Reachability: 10.0.2.0/31 (Metric: 16777214)
```

The link's own subnet, `10.0.2.0/31`, gets the maximum metric too, while `show isis neighbor` still lists `p2` on `eth2` as `Up`: the adjacency stays, only the cost changes.

That cost is one field in one neighbor entry of the **Extended IS Reachability**
Type-Length-Value (TLV) element, type 22, which `show isis database detail` prints as `Extended Reachability`. Each
neighbor takes 11 bytes plus any sub-TLVs (RFC 5305 §3), and the metric is only 3 bytes of them:

```figure
type: header
title: p1's Extended IS Reachability entry for p2 while LDP is down on eth2
note: "Layout from RFC 5305 §3; the cost-out value from RFC 5443 §2."
fields:
  - {name: Neighbor System ID and pseudonode, short: Neighbor ID, bytes: 7, value: "0000.0000.0003.00", about: "p2's system ID, 6 bytes, and pseudonode 0: a point-to-point neighbor"}
  - {name: Default Metric, short: Metric, bits: 24, value: "16777214 (0xFFFFFE)", highlight: true, about: "a 24-bit wide metric; normally 10 here"}
  - {name: Sub-TLV length, short: Len, bits: 8, value: 0, about: "no sub-TLVs in this lab"}
```

Why `0xFFFFFE` and not the largest 24-bit number, `0xFFFFFF`? RFC 5305 §3 says a link advertised
with 2^24 − 1 must not be used by the normal SPF at all; RFC 5443 §2 picks one less so the link
stays in the topology as a last resort. The prefix entry, `10.0.2.0/31`, lives in a different TLV
(type 135, Extended IP Reachability) whose metric is 4 bytes wide, so `16777214` there is an
ordinary large cost; a prefix is only ignored above `0xFE000000` (RFC 5305 §4).

The width matters for this feature. The original IS-IS neighbor entry had only 6 bits for the metric, a range of 0 to 63, and lifting that limit was one of the goals T. Li and H. Smit give for the extended version ([RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305.html#section-3)).

The prefix metric is wider, 32 bits, and RFC 5305 §3 says it chose its path-metric ceiling (0xFE000000) so that adding one link metric to it cannot overflow 32 bits.

Restore `eth2` under LDP on `p1` before running checks:

```on:p1
configure terminal
mpls ldp
 address-family ipv4
  interface eth2
  exit
 exit-address-family
exit
end
```

### What happened

With `mpls ldp-sync` enabled, FRR's `isisd` subscribes to `ldpd` synchronization notifications via `zebra`. When `eth2` lost LDP, `isisd` marked the interface out of sync at once.

Its next Level 2 LSP then raised `p1–p2`'s metric to `16777214`. That LSP can lag by up to the LSP generation interval, 30 seconds by default in FRR ([frr-isisd.yang](https://github.com/FRRouting/frr/blob/stable/10.4/yang/frr-isisd.yang)), which is why the timed run saw it 24 seconds later.

In a redundant core, that max metric steers traffic onto an alternate synchronized path instead of blackholing it — while still keeping `16777214` usable as a last-resort link if no other path exists. Once `eth2` rejoined LDP, `State` returned to `Sync achieved` and the metric dropped back to `10`.

The lag cuts both ways. While the old LSP is still out, other routers keep sending traffic toward a link that has lost its labels. So synchronization protects a *repair* well, because the high metric goes out before anyone uses the link. It protects a sudden LDP *failure* only as fast as the routers can flood. The L3VPN lab on this subject (LDP–IGP synchronization on a redundant core) has a second path and a one-second interval, and shows the difference.

And a link that stays out of sync is a fault, not a safe resting state. The RFC asks implementations to raise a management alert when a link is costed out because of a real problem, so an operator can fix it ([RFC 5443 §3](https://www.rfc-editor.org/rfc/rfc5443.html#section-3)). On FRR, the sync state command in this lab shows it.

> **Think about it:** Why does RFC 5443 raise the link metric to `16777214` instead of tearing down the IS-IS adjacency completely? (One reason is above: the link stays a last resort. For a second one, remember how LDP opens its TCP session between `/32` loopbacks.)

```quiz
question: "Why does LDP–IGP sync raise the metric instead of bringing the IS-IS adjacency down?"
choices:
  - text: "Because IS-IS can't bring an adjacency down on purpose"
    why: "It could; the RFC chose not to."
  - text: "So that IP traffic can still use the link as a last resort when no other path exists"
    correct: true
    why: "That is the reason RFC 5443 §2 gives. It also helps LDP itself (our reasoning): its session runs between loopbacks over IGP routes, and this link may be the only path to the peer's loopback."
  - text: "Because max metric also stops LDP Hellos"
    why: "Hellos are link-local multicast and keep flowing; the metric only steers transit traffic."
```

```quiz
question: "Without sync, what is lost while IS-IS is up and LDP is not on a link?"
choices:
  - text: "Only plain IP traffic"
    why: "Plain IP traffic between loopbacks still works; the routers can route it."
  - text: "Labeled traffic that needs the LSP across that link, such as VPN packets"
    correct: true
    why: "The upstream router has no label for the next hop, so the VPN label is exposed or the packet unlabeled, and it dies downstream."
  - text: "The IS-IS adjacency"
    why: "IS-IS is unaffected; that is exactly why it attracts traffic too early."
```

## Summary

- IS-IS and LDP start independently on a link. If IS-IS uses the link before LDP has labels for it, labeled traffic is lost while plain IP traffic still flows.
- The same hole opens whenever LDP fails or was never configured on a link where IS-IS is up, and it stays open until somebody fixes it.
- LDP–IGP synchronization keeps the link at the maximum metric, 16777214, until LDP is ready, so traffic takes any other path first.
- The maximum is one less than the largest 24-bit number, because a link at the largest value is left out of the topology. The link therefore stays usable as a last resort.
- The mechanism only helps if another path exists with enough bandwidth, and plain IP traffic takes the longer path too.
- You enabled synchronization on all four routers and removed LDP from one link. The state changed at once, but the new metric went out only with p1's next link-state packet, 24 seconds later in one run.
- Synchronization protects a repair well, because the high metric goes out before anyone uses the link. It protects a sudden LDP failure only as fast as the routers can flood.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| LDP–IGP synchronization | Keeping a link at maximum cost until LDP is ready on it | How RFC 5443 closes the window |
| Black hole | Traffic is lost silently because the link in use has no label for it | The IGP-before-LDP black hole |
| Maximum wide metric | 16777214, the highest cost at which a link still stays in the topology | How RFC 5443 closes the window |
| Wait-for-sync timer | FRR's timer, 10 seconds by default, that must run out before the link counts as synchronized | How RFC 5443 closes the window |
| Holddown timer | The time after which the normal metric returns even without LDP; 0 in FRR means wait forever | The holddown timer |
| End-of-LIB | A notification that a peer has sent all its initial Label Mappings | The holddown timer |
| Link State Protocol Data Unit (LSP) | An IS-IS link-state database entry; it shares its abbreviation with Label Switched Path | The IGP-before-LDP black hole |
| Extended IS Reachability | The IS-IS element that lists each neighbor with its 24-bit metric | Break LDP on p1–p2 and watch the IS-IS metric jump |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-ldp-ldp-igp-sync
```

## Security lens

- Without LDP–IGP sync, an attacker who disrupts only LDP (TCP/646) on a primary core link causes silent MPLS blackholing because IS-IS keeps routing traffic over the broken link (RFC 5443 §5 names a Denial-of-Service attack on LDP as one possible cause of blackholing).
- Conversely, *with* LDP–IGP sync enabled, an attacker who resets TCP/646 on a link can force IS-IS to re-advertise max metric (`16777214`) and trigger core-wide SPF rerouting (traffic-engineering manipulation or link congestion on backup paths).
- Notice it: `show isis mpls ldp-sync` reveals `Sync not achieved`, and `show isis database detail` exposes links stuck at metric `16777214`.
- Stop it: authenticate the LDP TCP session so off-link attackers can't reset it (the TCP Message Digest 5 (MD5) signature, `neighbor A.B.C.D password` in FRR, or the TCP Authentication Option, RFC 5925), and alert on any link held at `16777214` for longer than a normal LDP start-up.
- Check the Generalized TTL Security Mechanism (GTSM, RFC 6720) before you count on it here. FRR's `ldpd` negotiates it by default on IPv4 link sessions and then accepts only session packets that arrive straight from the neighbor.
  - In this chain that is fine: every link is the only path, so the session always runs over the link itself.
  - Where another path exists, a link held at `16777214` sends the new session between loopbacks the long way round, GTSM drops it, and the link never comes back: RFC 6720 §3 and §4 describe this case, and `mpls-l3vpn-ldp-igp-sync` measures it.
  - In that lab, the core routers turn GTSM off per neighbor (`neighbor A.B.C.D ttl-security disable`): FRR's LDP documentation lists `ttl-security disable` and `ttl-security hops` for neighbors that are not one hop away.

## Further consideration

1. **The holddown timer:** When an LDP session drops on a link that is the *only* path between two routers, `16777214` still carries traffic. Why do operators configure a finite `mpls ldp-sync holddown <seconds>` timer in some designs and `0` (infinite) in others?
2. **Segment Routing over MPLS (SR-MPLS) vs LDP–IGP sync:** Why does SR-MPLS (`srmpls-segment-routing-prefix-node-sids`) eliminate the entire need for RFC 5443 LDP–IGP synchronization?

## Reference

- [RFC 5919](https://www.rfc-editor.org/rfc/rfc5919.html): LDP End-of-LIB, and why an estimate is not enough (§5.1)
- [RFC 6720 §3–§4](https://www.rfc-editor.org/rfc/rfc6720.html): GTSM for LDP, and the multi-hop session between adjacent LSRs that it stops from forming
- [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925.html): TCP Authentication Option
- [FRR LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `neighbor A.B.C.D password`, `ttl-security disable` and multi-hop neighbors
- [RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305.html#section-3): IS-IS Extended IS Reachability (TLV 22) layout, 24-bit metric, 2^24 − 1 excluded from SPF
- [RFC 5305 §4](https://www.rfc-editor.org/rfc/rfc5305.html#section-4): Extended IP Reachability (TLV 135), 32-bit metric, prefixes above MAX_PATH_METRIC `0xFE000000` ignored
- [FRR isisd/isis_ldp_sync.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_ldp_sync.c): the code behind `mpls ldp-sync` and `show isis mpls ldp-sync`; the [FRR IS-IS user guide](https://docs.frrouting.org/en/latest/isisd.html) doesn't list either command
- [FRR yang/frr-isisd.yang (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/yang/frr-isisd.yang): LSP generation interval, default 30 seconds
- [RFC 5443 §2–§3](https://www.rfc-editor.org/rfc/rfc5443.html#section-2): LDP IGP Synchronization: the problem (§1), maximum metric values, holddown, when LDP counts as operational (§2), applicability and broadcast links (§3), security (§5), the 2004 article (§6.2)
- [RFC 6138 §4](https://www.rfc-editor.org/rfc/rfc6138.html#section-4): LDP IGP Synchronization for Broadcast Networks
- [FRR source isisd/isis_ldp_sync.c, lib/ldp_sync.h (stable/10.4)](https://github.com/FRRouting/frr/tree/stable/10.4/isisd): holddown default 0, metric restored on expiry
- [FRR source ldpd/interface.c, ldpd/ldp.h (stable/10.4)](https://github.com/FRRouting/frr/tree/stable/10.4/ldpd): the wait-for-sync timer (10 seconds by default) that ends ldpd's sync-start