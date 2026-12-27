# LDP–IGP synchronization

## Before you start

- `mpls-ldp-mtu-label-stack`: Label Distribution Protocol (LDP) `/32` Label Switched Paths (LSPs) up across 1520-byte core links.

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

When a failed core link comes back up, IS-IS forms an adjacency in under a second and at once shifts traffic back onto the link. LDP is slower. It still has to exchange Hellos on User Datagram Protocol (UDP) port 646, open a Transmission Control Protocol (TCP) session on port 646, and send its Label Mapping messages. During that window, a router sends labeled traffic, such as Layer 3 Virtual Private Network (L3VPN) packets, down a link that has **no LDP label**. The traffic is lost. The same happens any time LDP fails while IS-IS stays up.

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

**The idea.** Don't send traffic over a link until it has labels. **LDP–IGP Synchronization** (RFC 5443) couples the two protocols to do that. Until `ldpd` tells `isisd` that the LDP session on an interface is `OPERATIONAL` and the label exchange is complete, IS-IS advertises that link with its **maximum wide metric (`16777214`, `2^24 - 2`)**. Any other synchronized path in the network then wins the Shortest Path First (SPF) calculation. Once LDP finishes, IS-IS restores the normal link metric (`10`).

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

What if LDP *never* comes up on the link? RFC 5443 allows an optional, configurable **holddown timer** and leaves its default undefined. In FRRouting (FRR), when the timer expires `isisd` restores the link's normal metric anyway; FRR shows it as `holddown timer in seconds`, and its default `0` means no timer: wait forever (`isisd/isis_ldp_sync.c`, `lib/ldp_sync.h`). Waiting forever is the safe choice when every link has an alternative. A finite holddown suits a link that is the only path somewhere: after the timer, plain Internet Protocol (IP) traffic at least flows normally over it, even if labeled traffic can't.

<details class="deeper"><summary>Going deeper: when is LDP "synchronized", and the same idea in other IGPs</summary>

RFC 5443 defines "LDP is operational" on a link as three things: a Hello adjacency on the link, a session with that peer, and all label bindings exchanged. The last is hard for a router to know, so the RFC accepts "some estimation". RFC 5919 adds a precise signal, the **End-of-LIB** notification, which a peer may send after its initial Label Mappings; on receiving it, a router knows the peer has finished and can tell the IGP to use the normal cost.

For IS-IS the RFC's maximum metric is 2^24 − 2 (`0xFFFFFE`, 16,777,214); 2^24 − 1 would take the link out of the topology altogether. For Open Shortest Path First (OSPF) it is `LSInfinity` (`0xFFFF`, 65,535). On broadcast segments such as a shared Ethernet, the RFC notes that the cost-out can only be applied to the link as a whole, not to one peer, so the operator must decide whether one peer without LDP should divert traffic from all of them.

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

Think of a highway bridge that just finished repaving. Opening the lanes before the toll booths boot up causes every car to pile up at the gate. LDP–IGP sync keeps the bridge's routing cost set to "avoid unless there is no other road" (`16777214`) until the toll booth (LDP) signals that it is open for traffic.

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

With `mpls ldp-sync` enabled, FRR's `isisd` subscribes to `ldpd` synchronization notifications via `zebra`. The moment `eth2` lost LDP, `isisd` flooded a new Level 2 LSP raising `p1–p2`'s metric to `16777214`. In a redundant core, that max metric steers traffic onto an alternate synchronized path instead of blackholing it — while still keeping `16777214` usable as a last-resort link if no other path exists. Once `eth2` rejoined LDP, `State` returned to `Sync achieved` and the metric dropped back to `10`.

> **Think about it:** Why does RFC 5443 raise the link metric to `16777214` instead of tearing down the IS-IS adjacency completely? (Hint: remember how LDP opens its TCP session between `/32` loopbacks!)

```quiz
question: "Why does LDP–IGP sync raise the metric instead of bringing the IS-IS adjacency down?"
choices:
  - text: "Because IS-IS can't bring an adjacency down on purpose"
    why: "It could; the RFC chose not to."
  - text: "The link may be the only path to the LDP peer's loopback, which the LDP session itself needs"
    correct: true
    why: "LDP's TCP session runs between loopbacks over IGP routes. Removing the link could make the session impossible to bring up."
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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-ldp-ldp-igp-sync
```

## Security lens

- Without LDP–IGP sync, an attacker who disrupts only LDP (TCP/646) on a primary core link causes silent MPLS blackholing because IS-IS keeps routing traffic over the broken link.
- Conversely, *with* LDP–IGP sync enabled, an attacker who resets TCP/646 on a link can force IS-IS to re-advertise max metric (`16777214`) and trigger core-wide SPF rerouting (traffic-engineering manipulation or link congestion on backup paths).
- Notice it: `show isis mpls ldp-sync` reveals `Sync not achieved`, and `show isis database detail` exposes links stuck at metric `16777214`.
- Stop it: authenticate the LDP TCP session so off-link attackers can't reset it (the TCP Message Digest 5 (MD5) signature, `neighbor A.B.C.D password` in FRR, or the TCP Authentication Option, RFC 5925), and alert on any link held at `16777214` for longer than a normal LDP start-up.
- Check the Generalized TTL Security Mechanism (GTSM, RFC 6720) before you count on it here. FRR's `ldpd` negotiates it by default on IPv4 link sessions and then accepts only session packets that arrive straight from the neighbor. In this chain that is fine: every link is the only path, so the session always runs over the link itself. Where another path exists, a link held at `16777214` sends the new session between loopbacks the long way round, GTSM drops it, and the link never comes back: RFC 6720 §3 and §4 describe this case, and `mpls-l3vpn-ldp-igp-sync` measures it. There, the core routers turn GTSM off per neighbor (`neighbor A.B.C.D ttl-security disable`): FRR's LDP documentation lists `ttl-security disable` and `ttl-security hops` for neighbors that are not one hop away.

## Further consideration

1. **The holddown timer:** When an LDP session drops on a link that is the *only* path between two routers, `16777214` still carries traffic. Why do operators configure a finite `mpls ldp-sync holddown <seconds>` timer in some designs and `0` (infinite) in others?
2. **Segment Routing over MPLS (SR-MPLS) vs LDP–IGP sync:** Why does SR-MPLS (`srmpls-segment-routing-prefix-node-sids`) eliminate the entire need for RFC 5443 LDP–IGP synchronization?

## Reference

- [RFC 5919](https://www.rfc-editor.org/rfc/rfc5919): LDP End-of-LIB
- [RFC 6720 §3–§4](https://www.rfc-editor.org/rfc/rfc6720): GTSM for LDP, and the multi-hop session between adjacent LSRs that it stops from forming
- [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925): TCP Authentication Option
- [FRR LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `neighbor A.B.C.D password`, `ttl-security disable` and multi-hop neighbors
- [RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305#section-3): IS-IS Extended IS Reachability (TLV 22) layout, 24-bit metric, 2^24 − 1 excluded from SPF
- [RFC 5305 §4](https://www.rfc-editor.org/rfc/rfc5305#section-4): Extended IP Reachability (TLV 135), 32-bit metric, prefixes above MAX_PATH_METRIC `0xFE000000` ignored
- [FRR 10.4 IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `mpls ldp-sync` and `show isis mpls ldp-sync`
- [RFC 5443 §2–§3](https://www.rfc-editor.org/rfc/rfc5443#section-2): LDP IGP Synchronization: maximum metric values, holddown, when LDP counts as operational (§2), broadcast links (§3)
- [FRR source isisd/isis_ldp_sync.c, lib/ldp_sync.h (stable/10.4)](https://github.com/FRRouting/frr/tree/stable/10.4/isisd): holddown default 0, metric restored on expiry