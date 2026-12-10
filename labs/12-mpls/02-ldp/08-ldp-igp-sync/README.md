# LDP–IGP synchronization

## Scenario

Your four-router Intermediate System to Intermediate System (IS-IS) and Label Distribution Protocol (LDP) core (`pe1 — p1 — p2 — pe2`) now runs Ordered Control, host-route label filtering, Pipe-mode Time to Live (TTL), and 1520-byte core Maximum Transmission Units (MTUs). One classic failure mode remains: IS-IS and LDP are independent protocols, so IS-IS can bring a link into the shortest path **before** LDP finishes exchanging labels — silently blackholing Multiprotocol Label Switching (MPLS) traffic. In this lab you enable **LDP–IGP Synchronization** (Request for Comments (RFC) 5443) so IS-IS holds a link at maximum metric until LDP is ready.

| Node | Role | Loopback (`lo`) | Core Interfaces |
|------|------|-----------------|-----------------|
| `pe1` | Label Edge Router (LER) | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → `p1` |
| `p1` | Core Label Switching Router (LSR) | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `pe1`, `eth2` `10.0.2.0/31` → `p2` |
| `p2` | Core LSR | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `p1`, `eth2` `10.0.3.0/31` → `pe2` |
| `pe2` | LER | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → `p2` |

## Concepts for this lab

For the full background on LDP and Interior Gateway Protocol (IGP) interaction, read `mpls-reading-mpls-and-ldp`. Everything you need for this lab is taught here.

### The IGP-before-LDP blackhole

When a failed core link comes back up, IS-IS forms an adjacency in under a second and immediately shifts traffic back onto the link. LDP, however, still has to exchange User Datagram Protocol (UDP)/646 Hellos, open a Transmission Control Protocol (TCP)/646 session, and send Label Mapping messages. During that window — or anytime LDP fails while IS-IS stays up — a router sends labeled traffic (such as Layer 3 Virtual Private Network (L3VPN) packets) down a link that has **no LDP label**, blackholing the flow.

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
  - caption: LDP is still sending Hellos and opening its TCP session, so p1 has no label from p2 yet. A labelled VPN packet from pe1 reaches p1, which has no outgoing label and sends it on without one.
    send:
      - {from: pe1, to: p1, label: "[label|VPN] packet", color: "#e8590c", pdu: {proto: MPLS + VPN packet, transport label: "p1's label", VPN label: "pe2's label"}}
      - {from: p1, to: p2, label: "no transport label", color: "#c92a2a", drop: "black hole", pdu: {proto: MPLS + VPN packet, transport label: none, VPN label: "pe2's label (meaningless at p2)"}}
  - caption: A few seconds later LDP is OPERATIONAL and the labels arrive. Until then, everything sent over the link was lost.
    ports: {p1:eth2: {text: "IS-IS up · LDP up", tone: ok}}
```

### How RFC 5443 closes the window

**LDP–IGP Synchronization** (RFC 5443) couples the two protocols: until `ldpd` notifies `isisd` that the LDP session on an interface is `OPERATIONAL` and label exchange is complete, IS-IS advertises that link with its **maximum wide metric (`16777214`, `2^24 - 2`)**. Any alternate synchronized path in the network automatically wins Shortest Path First (SPF) until LDP finishes; only then does IS-IS restore the normal link metric (`10`).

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

A note on names: IS-IS calls its link-state database entries **Link State Protocol Data Units (PDUs)**, also abbreviated LSP. In this lab "LSP" in an IS-IS context (`show isis database`) means that database entry, not a Label Switched Path.

### The holddown timer

What if LDP *never* comes up on the link? RFC 5443 allows an optional, configurable **holddown timer** and leaves its default undefined. In FRR, when the timer expires `isisd` restores the link's normal metric anyway; FRR shows it as `holddown timer in seconds`, and its default `0` means no timer: wait forever (`isisd/isis_ldp_sync.c`, `lib/ldp_sync.h`). Waiting forever is the safe choice when every link has an alternative. A finite holddown suits a link that is the only path somewhere: after the timer, plain Internet Protocol (IP) traffic at least flows normally over it, even if labelled traffic can't.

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

## Before you start

- `mpls-ldp-mtu-label-stack`: LDP `/32` Label Switched Paths (LSPs) up across 1520-byte core links.

## LDP–IGP synchronization

Think of a highway bridge that just finished repaving. Opening the lanes before the toll booths boot up causes every car to pile up at the gate. LDP–IGP sync keeps the bridge's routing cost set to "avoid unless there is no other road" (`16777214`) until the toll booth (LDP) signals that it is open for traffic.

```show
title: IS-IS advertises max metric 16777214 whenever LDP is down on a link
text: Step through p1 after Task 1, when LDP on its link to p2 goes down and comes back while IS-IS stays up.
simulate:
  - caption: LDP stops on p1's eth2 while the IS-IS adjacency to p2 stays up. ldpd tells isisd, and the interface becomes "sync not achieved".
    ports: {p1:eth2: {text: "sync not achieved", tone: bad}}
  - caption: p1 floods a new LSP with the p1–p2 link at the maximum wide metric, 16777214. Traffic avoids the link if any other path exists, so no labelled packet is sent where there is no label.
    send:
      - {from: p1, to: pe1, label: "IS-IS LSP: p1–p2 metric 16777214", color: "#e8590c", pdu: {proto: IS-IS L2 LSP, LSP ID: p1.00-00, IS reach: "p2, metric 16777214"}, new: [IS reach], tag: [IS reach]}
  - caption: LDP comes back on eth2, the session is OPERATIONAL and the labels have been exchanged. Sync is achieved.
    ports: {p1:eth2: {text: "sync achieved", tone: ok}}
  - caption: p1 floods its LSP again with the normal metric 10, and traffic returns to the link, now with labels in place.
    send:
      - {from: p1, to: pe1, label: "IS-IS LSP: p1–p2 metric 10", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: p1.00-00, IS reach: "p2, metric 10"}, new: [IS reach], tag: [IS reach]}
```

**Predict:** After you enable `mpls ldp-sync` under `router isis core`, if you remove `eth2` from LDP on `p1` while leaving IS-IS running, will `p1`'s IS-IS adjacency to `p2` stay `Up`, and besides the neighbor entry for `p2` (`0000.0000.0003.00`), which other entry in `p1`'s IS-IS Link-State Protocol Data Unit (LSP) will change?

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

`eth2` immediately transitions to `State: Sync not achieved`, and `p1`'s IS-IS LSP raises the link metric to `p2` from `10` to **`16777214`**:

```text
  Extended Reachability: 0000.0000.0001.00 (Metric: 10)
  Extended Reachability: 0000.0000.0003.00 (Metric: 16777214)
  IPv4 Interface Address: 10.255.0.2
  Extended IP Reachability: 10.0.1.0/31 (Metric: 10)
  Extended IP Reachability: 10.255.0.2/32 (Metric: 10)
  Extended IP Reachability: 10.0.2.0/31 (Metric: 16777214)
```

The link's own subnet, `10.0.2.0/31`, gets the maximum metric too, while `show isis neighbor` still lists `p2` on `eth2` as `Up`: the adjacency stays, only the cost changes.

That cost is one field in one neighbour entry of the **Extended IS Reachability**
Type-Length-Value (TLV) element, type 22, which `show isis database detail` prints as `Extended Reachability`. Each
neighbour takes 11 bytes plus any sub-TLVs (RFC 5305 §3), and the metric is only 3 bytes of them:

```figure
type: header
title: p1's Extended IS Reachability entry for p2 while LDP is down on eth2
note: "Layout from RFC 5305 §3; the cost-out value from RFC 5443 §2."
fields:
  - {name: Neighbor System ID and pseudonode, short: Neighbor ID, bytes: 7, value: "0000.0000.0003.00", about: "p2's system ID, 6 bytes, and pseudonode 0: a point-to-point neighbour"}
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

With `mpls ldp-sync` enabled, FRRouting (FRR)'s `isisd` subscribes to `ldpd` synchronization notifications via Zebra. The moment `eth2` lost LDP, `isisd` flooded a new Level 2 LSP raising `p1–p2`'s metric to `16777214`. In a redundant core, that max metric steers traffic onto an alternate synchronized path instead of blackholing it — while still keeping `16777214` usable as a last-resort link if no other path exists. Once `eth2` rejoined LDP, `State` returned to `Sync achieved` and the metric dropped back to `10`.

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
  - text: "Labelled traffic that needs the LSP across that link, such as VPN packets"
    correct: true
    why: "The upstream router has no label for the next hop, so the VPN label is exposed or the packet unlabelled, and it dies downstream."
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
- Check the Generalized TTL Security Mechanism (GTSM, RFC 6720) before you count on it here. FRR's `ldpd` negotiates it by default on IPv4 link sessions and then accepts only session packets that arrive straight from the neighbour. In this chain that is fine: every link is the only path, so the session always runs over the link itself. Where another path exists, a link held at `16777214` sends the new session between loopbacks the long way round, GTSM drops it, and the link never comes back: RFC 6720 §3 and §4 describe this case, and `mpls-l3vpn-ldp-igp-sync` measures it. There, the core routers turn GTSM off per neighbour (`neighbor A.B.C.D ttl-security disable`): FRR's LDP documentation lists `ttl-security disable` and `ttl-security hops` for neighbours that are not one hop away.

## Further consideration

1. **The holddown timer:** When an LDP session drops on a link that is the *only* path between two routers, `16777214` still carries traffic. Why do operators configure a finite `mpls ldp-sync holddown <seconds>` timer in some designs and `0` (infinite) in others?
2. **Segment Routing over MPLS (SR-MPLS) vs LDP–IGP sync:** Why does SR-MPLS (`srmpls-segment-routing-prefix-node-sids`) eliminate the entire need for RFC 5443 LDP–IGP synchronization?

## Reference

- [RFC 5443](https://www.rfc-editor.org/rfc/rfc5443): LDP IGP Synchronization (§2: holddown, max metric values)
- [RFC 5919](https://www.rfc-editor.org/rfc/rfc5919): LDP End-of-LIB
- [RFC 6720 §3–§4](https://www.rfc-editor.org/rfc/rfc6720): GTSM for LDP, and the multi-hop session between adjacent LSRs that it stops from forming
- [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925): TCP Authentication Option
- [FRR LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `neighbor A.B.C.D password`, `ttl-security disable` and multi-hop neighbours
- [RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305#section-3): IS-IS Extended IS Reachability (TLV 22) layout, 24-bit metric, 2^24 − 1 excluded from SPF
- [RFC 5305 §4](https://www.rfc-editor.org/rfc/rfc5305#section-4): Extended IP Reachability (TLV 135), 32-bit metric, prefixes above MAX_PATH_METRIC `0xFE000000` ignored
- [FRR 10.4 IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `mpls ldp-sync` and `show isis mpls ldp-sync`
- [RFC 5443 §2–§3](https://www.rfc-editor.org/rfc/rfc5443#section-2): maximum metrics, holddown, when LDP counts as operational (§2), broadcast links (§3)
- [FRR source isisd/isis_ldp_sync.c, lib/ldp_sync.h (stable/10.4)](https://github.com/FRRouting/frr/tree/stable/10.4/isisd): holddown default 0, metric restored on expiry