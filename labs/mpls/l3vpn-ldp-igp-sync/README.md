# LDP–IGP synchronization on a redundant L3VPN core

## Introduction

**Where the story stands.** `mpls-ldp-ldp-igp-sync` told where synchronization between the Label Distribution Protocol (LDP) and the Interior Gateway Protocol (IGP) came from. The IGP can use a link before LDP has labels on it, and traffic that needs labels dies there; Request for Comments (RFC) 5443 keeps such a link at maximum cost until LDP is ready. That lab showed it on a chain of routers, where the expensive link was still the only path.

**The problem this lab takes on.** A Layer 3 Virtual Private Network (L3VPN) is where the black hole hurts most. Its packets cross a core whose routers know no customer routes, so without the transport label a core router has nothing it can use; RFC 5443 names Multiprotocol Label Switching (MPLS) VPNs and cores without the Border Gateway Protocol (BGP) as exactly the networks that need the labels ([RFC 5443 §3](https://www.rfc-editor.org/rfc/rfc5443.html#section-3)). On a redundant core, synchronization finally has somewhere else to send the traffic while LDP catches up. The loss it prevents comes after a repaired link returns, not during the cut.

**Where the code came from.** In FRRouting (FRR), the routing software these routers run, Lynne Morrison and Karen Schoener, whose sign-offs carry Volta Networks e-mail addresses, contributed the feature in July 2020 ([FRR commit 1cbf96a8ad](https://github.com/FRRouting/frr/commit/1cbf96a8ad)).

**Where this lab fits.** This lab comes near the end of the MPLS module, after `mpls-reading-mpls-oam-and-bgp-pic`, and joins two earlier threads: the L3VPN of `mpls-l3vpn-bgp-free-core` and `mpls-l3vpn-rd-rt-labels`, and the synchronization of `mpls-ldp-ldp-igp-sync`. You make the loss happen, measure it, fix it, and compare measured runs with synchronization off and on. `mpls-services-troubleshooting` follows.

## Before you start

- `mpls-l3vpn-bgp-free-core` and `mpls-l3vpn-rd-rt-labels`: how a Layer 3 Virtual Private Network (L3VPN) packet crosses the core with two labels.
- `mpls-ldp-ldp-igp-sync`: the `mpls ldp-sync` setting on a chain of routers, where it had no other path to use.
- `mpls-reading-mpls-oam-and-bgp-pic`: the black hole when the Interior Gateway Protocol (IGP) is up on a link and the Label Distribution Protocol (LDP) is not, in theory.
- Link-state routing in outline: adjacencies, link metrics, and how each router computes its shortest paths from flooded entries.

## Scenario

A service provider (Autonomous System (AS) 65000) carries Customer A's L3VPN between `pe1` and `pe2`, in a Virtual Routing and Forwarding (VRF) table called `cust-a` on each. Its core is a square. The primary path `pe1–p1–pe2` uses Intermediate System to Intermediate System (IS-IS) metric 10 per link. A backup path `pe1–p2–pe2` uses metric 20 per link, so it is only used when the primary breaks. LDP runs on all four core links. Everything works: `h1` pings `h2`, and the VPN packets cross `p1`.

The four core routers already carry two settings that a tuned core would have, and that this lab needs. IS-IS regenerates its link-state entries quickly after a change (`lsp-gen-interval 1`). And LDP's Time to Live (TTL) check is off between core neighbors (`neighbor … ttl-security disable`). Concepts explains both.

The operations team has a complaint. Whenever the `pe1–p1` fiber is repaired after a cut, Customer A loses traffic for a while, *after* the repair, not during the cut. In this lab you make that happen, measure it, and fix it with **LDP–IGP synchronization** (Request for Comments (RFC) 5443). Then you compare measured runs with it off and on.

| Node | Role | Loopback (`lo`) | Interfaces |
|------|------|-----------------|------------|
| `pe1` | Provider Edge (PE), AS 65000 | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → `p1`, `eth3` `10.0.3.0/31` → `p2` (metric 20), `eth2` `10.0.11.0/31` → `ce1` (VRF `cust-a`) |
| `p1` | Core Label Switching Router (LSR), primary | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `pe1`, `eth2` `10.0.2.0/31` → `pe2` |
| `p2` | Core LSR, backup | `10.255.0.6/32` | `eth1` `10.0.3.1/31` → `pe1`, `eth2` `10.0.4.0/31` → `pe2` (both metric 20) |
| `pe2` | PE, AS 65000 | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `p1`, `eth3` `10.0.4.1/31` → `p2` (metric 20), `eth2` `10.0.12.0/31` → `ce2` (VRF `cust-a`) |
| `ce1` | Customer Edge (CE), AS 65100 | `10.255.0.4/32` | `eth1` `10.0.11.1/31` → `pe1`, `eth2` `192.168.1.1/24` → `h1` |
| `ce2` | CE, AS 65100 | `10.255.0.5/32` | `eth1` `10.0.12.1/31` → `pe2`, `eth2` `192.168.2.1/24` → `h2` |
| `h1` | Site 1 host | — | `eth1` `192.168.1.10/24` |
| `h2` | Site 2 host | — | `eth1` `192.168.2.10/24` |

The PEs run Multiprotocol Border Gateway Protocol (MP-BGP) for VPN routes between their loopbacks, and external BGP (eBGP) with their CEs inside `cust-a`. The core routers `p1` and `p2` run no BGP and know nothing about `192.168.1.0/24` or `192.168.2.0/24`.

## Concepts for this lab

The background is in `mpls-reading-mpls-and-ldp` and `mpls-reading-l3vpn-architecture`. Everything this lab uses is taught here.

### Two protocols build one path

**The plain idea.** Two separate protocols must agree before a VPN packet can cross a core link. The IGP, here IS-IS, decides *which way* to go. LDP hands out the *labels* the packets wear on that way. Neither waits for the other.

**Why the VPN needs both.** When `pe1` sends `h1`'s packet to `h2`, it pushes two Multiprotocol Label Switching (MPLS) labels:

- the **VPN label**, chosen by `pe2` and learned over MP-BGP. It tells `pe2` which customer table the packet belongs to;
- the **transport label**, learned from the next router over LDP. It is the label for `pe2`'s loopback, the Forwarding Equivalence Class (FEC) `10.255.0.3/32`, and it carries the packet across the core to `pe2`.

`p1` switches on the transport label alone; it never reads the inner label or the customer address. That is what makes the core "BGP-free". It is also the weakness this lab is about: without the transport label, `p1` has nothing it can use. A plain Internet Protocol (IP) packet for `192.168.2.10` would not help either, because `p1` has no route to `192.168.2.0/24`. RFC 5443 names exactly these networks, MPLS VPNs and BGP-free cores, as the ones that need the labels: their traffic can cross the core only when LDP forwarding state is there all the way ([RFC 5443 §3](https://www.rfc-editor.org/rfc/rfc5443.html#section-3)).

**What the split buys.** (This paragraph is the lesson's own reasoning.) Keeping customer routes out of the core is worth a lot: p1 and p2 hold a handful of loopback routes, however many customers the edge serves. Letting the IGP choose the path and LDP only label it means one place to set metrics. The price is that a fault in the smaller protocol is invisible to the one that steers. A core router with a healthy IS-IS and a dead LDP still invites traffic it can't deliver.

```figure
type: stack
title: h1's ping to h2, hop by hop, on the primary path
layers:
  - {name: Ethernet, bytes: 14}
  - {name: Transport label, bytes: 4, about: "LDP label for pe2's loopback 10.255.0.3/32, from the next router"}
  - {name: VPN label, bytes: 4, about: "chosen by pe2, learned over MP-BGP"}
  - {name: IPv4, bytes: 20}
hops:
  - {at: "ce1 → pe1", values: {IPv4: "192.168.1.10 → .2.10"}, drop: [Transport label, VPN label]}
  - {at: "pe1 → p1", values: {Transport label: "p1's label", VPN label: "pe2's label", IPv4: "192.168.1.10 → .2.10"}}
  - {at: "p1 → pe2", values: {VPN label: "pe2's label", IPv4: "192.168.1.10 → .2.10"}, drop: [Transport label]}
  - {at: "pe2 → ce2", values: {IPv4: "192.168.1.10 → .2.10"}, drop: [Transport label, VPN label]}
```

`p1` is the last router before `pe2`, so `pe2` asked it to pop the transport label (penultimate hop popping, from the LDP labs). On the `p1–pe2` link only the VPN label is left.

### How IS-IS comes back on a repaired link

When the `pe1–p1` cable is plugged back in, IS-IS has to rebuild the adjacency before it will use the link:

1. Both ends send Intermediate System Hellos (IIHs) on the link. FRRouting (FRR) sends them every 3 seconds by default, and a neighbor is declared down after 10 missed Hellos, a 30-second hold time (`DEFAULT_HELLO_INTERVAL` 3 and `DEFAULT_HELLO_MULTIPLIER` 10 in `isisd/isis_constants.h`).
2. On a point-to-point link, each Hello lists the neighbor the sender can hear (RFC 5303's three-way handshake). Once each side sees itself in the other's Hello, the adjacency is `Up`.
3. Each router builds a new Link State PDU (LSP) that lists the neighbor with the link's metric, and floods it.
4. Every router runs Shortest Path First (SPF) again. `pe1` sees that `pe2` is 20 away through `p1` (10 + 10) and 40 through `p2` (20 + 20), and moves its route to `10.255.0.3/32` back to `p1`. The route itself shows metric 30 through `p1` and 50 through `p2`: `pe2` adds 10 for its loopback, the default metric of an IS-IS interface, `isis passive` or not.

Step 3 has a brake. FRR waits at least the **LSP generation interval** between two versions of the same IS-IS LSP: 30 seconds by default (`generation-interval` in `yang/frr-isisd.yang`, `lsp-gen-interval` on the command line). So a router that has just announced the cut may have to wait up to 30 seconds before it may announce the repair. In our test of this lab with that default, `pe1`'s route went back to `p1` about 30 seconds after the cut, however early the repair came. Cores tuned for fast convergence shorten it. This lab's core routers use `lsp-gen-interval 1`, the smallest value FRR accepts.

The brake helps on the days when a link flaps (the lesson's own reasoning, not the FRR project's stated purpose). Each new version of an entry is flooded to every router, and each router then recalculates its paths, so a limit on how often one router may speak protects all the others. The trade is stability against speed. This lab chooses speed, and so makes the race below easier to lose.

A note on names: in IS-IS, LSP means a link-state database entry, not a Label Switched Path. This lab says "IS-IS LSP" when it means the database entry.

### How LDP comes back on a repaired link

LDP has more steps, defined in RFC 5036:

1. **Discovery.** Each router sends LDP Link Hellos to the link's multicast address on User Datagram Protocol (UDP) port 646 (RFC 5036 §2.4.1). FRR sends one every 5 seconds and keeps a Hello adjacency for 15 seconds without one (`DEFAULT_HELLO_INTERVAL` 5 and `LINK_DFLT_HOLDTIME` 15 in `ldpd/ldp.h`; 15 seconds is also the RFC's default, §3.5.2).
2. **Transport.** The router with the higher transport address opens a Transmission Control Protocol (TCP) connection to port 646 (§2.5.2). Here `p1` (`10.255.0.2`) connects to `pe1` (`10.255.0.1`).
3. **Initialization.** The two exchange Initialization and KeepAlive messages, and the session is `OPERATIONAL` (§2.5.3, §2.5.4).
4. **Label Mapping.** Each side sends a Label Mapping message per FEC. These routers run Ordered Control (`ordered-control`): a router advertises a label for a FEC only once it has a label from its own next hop for it, or is the FEC's egress (§2.6.1.2).

Only after step 4 does `pe1` have `p1`'s label for `10.255.0.3/32`, and only then can a VPN packet use the link.

Why so many steps? In our reading, each one settles something the next depends on. Hellos find a neighbor and carry the address to connect to. TCP gives the label messages reliable, ordered delivery. Initialization agrees on timers and label modes, and lets the passive side match the session to a Hello it has heard ([RFC 5036 §2.5.3](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.3)). IS-IS has less to settle before it uses a link, which is why it can finish first.

Step 1 hides a wait. A router only learns of its LDP neighbor from that neighbor's Hello, and only then can the active router, `p1`, open TCP. FRR's `ldpd` sends a Hello the moment an interface comes up, then one every 5 seconds.

In our tests, `pe1`'s first Hello sometimes left before `p1` had joined the Hello multicast group on its end of the repaired link. `p1` missed it, and heard nothing from `pe1` until the next Hello, 5 seconds later. Then it set up the whole session in the same millisecond. `ldpd`'s debug log on `p1` showed it: no neighbor for 5 seconds after the repair, then `adj_new`, `nbr_new` and `OPERATIONAL` together.

<details class="deeper"><summary>Going deeper: why the session had to start from scratch</summary>

When the cable was pulled, `pe1` and `p1` lost their only LDP Hello adjacency with each other. In FRR, when a neighbor's last adjacency goes, the session is shut down and the neighbor deleted (`adj_del()` in `ldpd/adjacency.c`), even though TCP could have reached `p1`'s loopback the long way round through `p2`. So the repair starts LDP from discovery again, with every label exchanged anew.

Sometimes the TCP connection arrives before the receiving router has heard a Hello from that peer. RFC 5036 says to refuse it with a "No Hello" notification, which makes the other side back off for at least 15 seconds before retrying (§2.5.3). FRR's `ldpd` holds such a connection for up to five seconds instead, waiting for the Hello, to avoid that backoff (`session_accept()` and `pending_conn_timeout()` in `ldpd/packet.c`).

</details>

### The race after a repair

Put the two lists side by side. Both protocols start when the cable comes back, independently. With this lab's timers, IS-IS takes about half a second; LDP takes about as long when `p1` hears `pe1`'s first Hello, and about 5 seconds when it misses it. If IS-IS finishes first, there is a gap: IS-IS has moved `pe1`'s route to `pe2` onto `p1`, and LDP has no label from `p1` yet. RFC 5443 §1 lists exactly this case: "The link has just come up and has an IGP adjacency but LDP has either not yet established an adjacency or session, or has not yet distributed all the label bindings."

What happens to VPN traffic in the gap depends on the router. In our reasoning, a router that keeps forwarding would push only the VPN label and send the packet to `p1`. `p1` would read `pe2`'s VPN label as if it were one of its own labels, and drop or misroute the packet.

FRR goes the other way. `bgpd` treats a VPN route as usable only if its next hop is reached through a labeled path (`bgp_isvalid_nexthop_for_l3vpn()` and `BGP_NEXTHOP_LABELED_VALID` in `bgpd/bgp_nht.c`). With no label toward `10.255.0.3`, `pe1`'s route to `192.168.2.0/24` stops being valid, and `pe1` has nothing to forward `h1`'s packets with. Either way the customer loses traffic, and the backup path through `p2`, which has labels, sits unused.

```show
title: "Without sync: IS-IS takes the link back before LDP is ready"
text: Simulated, the starting network. The pe1–p1 cable has just been plugged back in.
start:
  ports:
    pe1:eth1: {text: "LDP down", tone: warn}
    pe1:eth3: {text: "in use", tone: ok}
simulate:
  - caption: Traffic is on the backup path. pe1 pushes p2's transport label and pe2's VPN label, and h1's pings get through.
    send:
      - {path: [pe1, p2, pe2], label: "[LDP|VPN] ping", color: "#e8590c", pdu: {proto: MPLS + IPv4, transport label: "p2's, for 10.255.0.3", VPN label: "pe2's", destination: 192.168.2.10}, tag: [transport label]}
  - caption: The IS-IS adjacency on pe1–p1 comes up. pe1 floods an IS-IS LSP listing p1 at the normal metric 10.
    send:
      - {from: pe1, to: p2, label: "IS-IS LSP", color: "#1c7ed6", pdu: {proto: IS-IS L2 LSP, LSP ID: pe1.00-00, IS reach: "p1, metric 10"}, tag: [IS reach]}
    ports: {pe1:eth1: {text: "IGP up, no LDP", tone: bad}}
  - caption: SPF on pe1 says pe2 is cheaper through p1 (20 against 40). But LDP has no label from p1 yet, so FRR's bgpd marks the VPN route invalid and pe1 has no way to send h1's packets.
    send:
      - {path: [ce1, pe1, p1], label: "ping to h2", color: "#c92a2a", drop: "no labeled path", pdu: {proto: IPv4, source address: 192.168.1.10, destination: 192.168.2.10}}
    ports: {pe1:eth3: {text: "not used", tone: muted}}
  - caption: LDP finishes, p1's Label Mapping for 10.255.0.3/32 arrives, and the VPN route is valid again. Every packet sent in between was lost.
    send:
      - {from: p1, to: pe1, label: "LDP Label Mapping", color: "#2b8a3e", pdu: {proto: LDP Label Mapping, FEC: 10.255.0.3/32, label: "p1's label"}}
    ports: {pe1:eth1: {text: "IGP + LDP up", tone: ok}}
```

### RFC 5443: keep the link expensive until LDP is ready

LDP is not a routing protocol, so it cannot steer traffic away from a link it is not ready on (RFC 5443 §1). The IGP can. RFC 5443 §2 couples them: while LDP is not "fully operational" on a link, the IGP advertises that link with the **maximum metric**, so every router's SPF prefers any other path. For IS-IS that is 2^24 − 2, **16777214**; the RFC avoids 2^24 − 1, the maximum link metric in RFC 5305, because a link configured with it is not advertised in the topology, and the link should stay usable "as a last resort". For Open Shortest Path First (OSPF) it is 65535.

**Why this design.** The RFC keeps the whole fix inside each router: it is "a local implementation issue" with no protocol change ([RFC 5443 §2](https://www.rfc-editor.org/rfc/rfc5443.html#section-2)). It compares the idea with something OSPF already had. RFC 3137 lets a router raise the cost of *all* its links, to say "don't route through me". RFC 5443 does the same for one link at a time.

**What it costs.** Plain IP traffic is moved off the link too, although it could have used it. And the traffic must fit somewhere else: the RFC says the mechanism is only as useful as the bandwidth on the other paths ([RFC 5443 §3](https://www.rfc-editor.org/rfc/rfc5443.html#section-3)). If many links lose LDP together, costing them all out can overload what is left (§5).

```figure
type: header
title: IS-IS Extended IS Reachability (TLV 22), pe1's entry for p1 while sync waits
width: 32
fields:
  - {name: Type, bits: 8, value: 22, about: "Extended IS Reachability (RFC 5305 §3)"}
  - {name: Length, bits: 8, about: Length of the TLV value in octets}
  - {name: Neighbor system ID + pseudonode, bits: 56, short: Neighbor ID, value: "0000.0000.0002.00", about: "p1's system ID and pseudonode number 0 (a point-to-point link)"}
  - {name: Default metric, bits: 24, value: 16777214, highlight: true, about: "2^24 - 2: the largest metric that keeps the link in the topology"}
  - {name: Sub-TLV length, bits: 8, about: Length of the sub-TLVs that follow}
  - {name: Sub-TLVs, bytes: var, about: "Optional: interface addresses and traffic-engineering data"}
```

The metric is 24 bits wide in this Type-Length-Value (TLV) field (RFC 5305 §3), so 16777214 is `0xFFFFFE`. Each router advertises its *own* side of a link: `pe1`'s IS-IS LSP holds the metric from `pe1` to `p1`, and `p1`'s IS-IS LSP holds the metric from `p1` to `pe1`. Traffic from `pe1` toward `pe2` follows `pe1`'s number; replies from `pe2` toward `pe1` cross `p1` and follow `p1`'s. That is why both ends need synchronization.

When is LDP "fully operational"? RFC 5443 §2 asks for three things: a Hello adjacency on the link, a session with that peer, and all label bindings exchanged. The third can't generally be known, so the RFC allows "some estimation", such as a timer after the session comes up. RFC 5919 later added an exact signal, the **End-of-LIB** notification, which a peer sends after its initial Label Mappings; Label Information Base (LIB) is LDP's table of labels.

RFC 5919 explains why a signal beats a guess: too short a wait and traffic is dropped, too long and it stays on the worse path for nothing ([RFC 5919 §5.1](https://www.rfc-editor.org/rfc/rfc5919.html#section-5.1)). The signal may also never come, so the RFC keeps a timer as a backstop and recommends 60 seconds ([RFC 5919 §4.1](https://www.rfc-editor.org/rfc/rfc5919.html#section-4.1)).

### How FRR implements it

RFC 5443 calls the coupling a local matter, so each implementation decides how its IGP and LDP talk. FRR runs them as separate programs, which is why there is a message path to describe at all.

FRR splits the job between `isisd` and `ldpd`, which talk through `zebra`.

**In `isisd`** (`isisd/isis_ldp_sync.c`), `mpls ldp-sync` under `router isis core` turns it on for every IS-IS interface of the router:

- It acts only on point-to-point circuits; on a broadcast link the state is `Sync not required: non-p2p link`. These core links are `isis network point-to-point`.
- When an adjacency comes `Up`, `isisd` sets the interface to "sync required, not up", replaces its metric with 16777214 (`ISIS_WIDE_METRIC_INFINITY`, `0xFFFFFE`, in `isisd/isis_tlvs.h`), schedules a new IS-IS LSP, and asks `ldpd` for the interface's state.
- When `ldpd` reports "sync complete", `isisd` puts the saved metric back and floods again.
- `mpls ldp-sync holddown <seconds>` is a cap: if `ldpd` never reports, the metric comes back when it runs out. Its default 0 means no cap (`LDP_IGP_SYNC_HOLDDOWN_DEFAULT` in `lib/ldp_sync.h`).

**In `ldpd`** (`ldpd/interface.c`), every LDP interface has its own small state machine, whether an IGP listens or not. When the session to the peer on that interface becomes `OPERATIONAL`, `ldpd` starts a **wait-for-sync** timer, 10 seconds by default (`DFLT_WAIT_FOR_SYNC` in `ldpd/ldp.h`, `wait-for-sync` under `mpls ldp`). When it runs out, `ldpd` reports "sync complete". That timer is FRR's estimate of RFC 5443's "all label bindings exchanged"; FRR's `ldpd` does not use End-of-LIB for this.

```mermaid
stateDiagram-v2
  direction LR
  [*] --> MaxMetric: IS-IS adjacency Up
  MaxMetric --> MaxMetric: LDP Hellos, TCP, Init
  MaxMetric --> Waiting: LDP session OPERATIONAL
  Waiting --> Normal: wait-for-sync ran out (10 s)
  Normal --> MaxMetric: LDP adjacency or session lost
  Waiting --> MaxMetric: LDP session lost
```

`MaxMetric` and `Waiting` both advertise 16777214; `show isis mpls ldp-sync` calls them `Sync not achieved`. `Normal` is `Sync achieved`.

### Why the core turns LDP's TTL check off

**The plain idea.** Synchronization holds the link expensive until LDP is up on it, so LDP must be able to come up *while* the link is expensive. Here that means going the long way round: the LDP session runs between loopbacks, and while `pe1–p1` costs 16777214, `p1`'s route to `10.255.0.1` runs through `pe2` and `p2`. LDP's TTL check refuses a session that arrives that way, so out of the box the session never comes back and the link stays expensive for good.

The check is the **Generalized TTL Security Mechanism (GTSM)** for LDP, RFC 6720. A router sends its session packets with TTL 255, and accepts only those that still have 255. A packet from a directly connected neighbor does; a packet from further away can't (§2.3).

In our reading it is a cheap defense: an attacker elsewhere can forge addresses and ports, but every router on the way lowers the TTL. The weakness is the assumption behind it, that a neighbor's packets always arrive over the shared link. RFC 6720 says outright that LDP–IGP synchronization relies on sessions that may take several hops, and "would not work with GTSM" unless the check is disabled ([RFC 6720 §1.2](https://www.rfc-editor.org/rfc/rfc6720.html#section-1.2)). Two sensible features, each right on its own, block each other.

Routers agree to it in their Link Hellos, with the `G` flag of the Common Hello Parameters TLV. A router that supports GTSM sets it unless configured otherwise (§2.1–§2.2). FRR's `ldpd` sets it in IPv4 Link Hellos, and enforces it when the neighbor set it too (`send_hello()` and `recv_hello()` in `ldpd/hello.c`). Its sockets then accept TTL 254 or more, one below the RFC's 255 to allow for a Linux MPLS quirk (`nbr_gtsm_setup()` in `ldpd/neighbor.c`).

RFC 6720 names this trap. Its §3 lists "two adjacent LSRs forming a multi-hop LDP peering session" because of how routing is set up, "either temporarily or permanently". Its §4 warns that GTSM "may cause the LDP peering session to not get established" when routing puts a directly connected peer more than one hop away. FRR's LDP documentation says such neighbors need GTSM disabled for them, or `ttl-security hops` raised.

This lab's core routers carry `neighbor <LSR ID> ttl-security disable` under `mpls ldp` for each core neighbor, so GTSM stays on for anything else.

<details class="deeper"><summary>Going deeper: who wrote GTSM for LDP</summary>

C. Pignataro and R. Asati wrote RFC 6720 in August 2012.

</details>

<details class="deeper"><summary>Going deeper: what we saw with GTSM left on</summary>

We ran this lab without the `ttl-security` lines first. With synchronization on, after a repair of `pe1–p1`, the IS-IS adjacency came up at once and both ends advertised the link at 16777214. `p1` sent its TCP connection request (a segment with the synchronize flag, SYN) to `10.255.0.1` through `pe2` and `p2`. `pe1` answered with a SYN plus acknowledgment (SYN-ACK) that came back the same long way, and `p1` dropped it. A packet capture on `p1` showed the SYN-ACK arriving and `p1` retrying its SYN, never sending the final acknowledgment (ACK).

The LDP session stayed down for the whole 90 seconds a run probes after the repair, and `show isis mpls ldp-sync` stayed `Sync not achieved`. When we then added `ttl-security disable` on both ends, the session was `OPERATIONAL` 18 seconds later, and `Sync achieved` followed 11 seconds after that.

Without synchronization it fails differently. The session still can't form the long way. So it waits until IS-IS routes `p1`'s loopback over the repaired link again, and then for TCP's next SYN retry, whose gaps double (we saw 1, 2, 4, 8 and 16 seconds). With FRR's default 30-second LSP generation interval, the route went back to `p1` about 30 seconds after the cut. The session came up 9 to 14 seconds after that: three runs lost 9.8, 13.0 and 13.9 seconds of traffic after the repair.

Turning GTSM off for a neighbor gives up its protection against spoofed packets from further away. RFC 6720 §4 points to authentication of the TCP session instead (the TCP Authentication Option, RFC 5925); FRR offers the older TCP Message Digest 5 (MD5) signature as `neighbor <LSR ID> password`.

</details>

## Part 1 — The redundant core and the labeled path

**Why.** Synchronization can only steer traffic if there is somewhere else to send it. In the chain of `mpls-ldp-ldp-igp-sync`, a link at metric 16777214 was still the only path. Here, `p2` is the alternative, and its links have LDP and labels all the time.

```show
title: "Primary path, and the backup that waits"
text: Simulated, the starting network. Labels follow the IS-IS shortest path; the backup path has its labels ready too.
start:
  ports:
    pe1:eth1: {text: "metric 10", tone: ok}
    pe1:eth3: {text: "metric 20", tone: info}
simulate:
  - caption: IS-IS on pe1 adds up the metrics. Through p1, pe2's loopback costs 10 + 10 = 20; through p2, 20 + 20 = 40. pe1 uses p1.
    send:
      - {from: p1, to: pe1, label: "IS-IS LSP", color: "#1c7ed6", pdu: {proto: IS-IS L2 LSP, LSP ID: p1.00-00, IS reach: "pe1 10, pe2 10"}, tag: [IS reach]}
      - {from: p2, to: pe1, label: "IS-IS LSP", color: "#1c7ed6", pdu: {proto: IS-IS L2 LSP, LSP ID: p2.00-00, IS reach: "pe1 20, pe2 20"}, tag: [IS reach]}
  - caption: Both p1 and p2 give pe1 a label for 10.255.0.3/32. pe1 keeps both, but only uses p1's, because p1 is its IS-IS next hop.
    send:
      - {from: p1, to: pe1, label: "LDP Label Mapping", color: "#2b8a3e", pdu: {proto: LDP Label Mapping, FEC: 10.255.0.3/32, label: "p1's label"}}
      - {from: p2, to: pe1, label: "LDP Label Mapping", color: "#2b8a3e", pdu: {proto: LDP Label Mapping, FEC: 10.255.0.3/32, label: "p2's label"}}
  - caption: h1's ping leaves pe1 with p1's transport label over pe2's VPN label. p1 pops the transport label and pe2 delivers it to ce2.
    send:
      - {path: [h1, ce1, pe1, p1, pe2, ce2, h2], label: "ping", color: "#e8590c"}
```

Look at the path and the labels. Run **Traceroute h1 → h2** from **Tests**: it is drawn across `pe1–p1–pe2`. Then, on `pe1`:

```on:pe1
show isis route
show mpls ldp binding 10.255.0.3/32
show bgp vrf cust-a ipv4 unicast 192.168.2.0/24
```

- `show isis route` lists `10.255.0.3/32` with metric 30 (20 to `pe2`, plus 10 for its loopback) via `10.0.1.1` on `eth1`.
- `show mpls ldp binding` shows the local label `pe1` gave this FEC and a remote label from each LDP neighbor, `10.255.0.2` and `10.255.0.6`. Only `p1`'s is in use, because `p1` is the IS-IS next hop. Keeping a label from a neighbor that is not the next hop is LDP's liberal label retention mode (RFC 5036 §2.6.2.2), and it is why the backup is ready the moment IS-IS chooses it.
- The BGP route to `192.168.2.0/24` is valid and best, with next hop `10.255.0.3` and the VPN label `pe2` chose.

What we saw on `pe1` (trimmed; label values can differ in your lab):

```text
IS-IS L2 IPv4 routing table:

 Prefix         Metric  Interface  Nexthop   Label(s)
 ------------------------------------------------------
 10.255.0.2/32  20      eth1       10.0.1.1  -
 10.255.0.3/32  30      eth1       10.0.1.1  -
 10.255.0.6/32  30      eth3       10.0.3.1  -

AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 10.255.0.3/32        10.255.0.2      17          17               yes
ipv4 10.255.0.3/32        10.255.0.6      17          18                no

BGP routing table entry for 192.168.2.0/24, version 4
Paths: (1 available, best #1, vrf cust-a)
  Imported from 10.255.0.3:100:192.168.2.0/24
  65100
    10.255.0.3 (metric 30) from 0.0.0.0 (10.255.0.1) vrf default(0) announce-nh-self
      Origin IGP, metric 0, localpref 100, valid, sourced, local, best (First path received)
      Extended Community: RT:65000:100
      Remote label: 80
```

The binding table's `Nexthop` column is the neighbor's LSR ID, not an interface address: `10.255.0.2` is `p1`, `10.255.0.6` is `p2`. `In Use` is `yes` only for `p1`'s label. In the BGP entry, `Remote label: 80` is `pe2`'s VPN label and `(metric 30)` is the IS-IS cost to the next hop.

**Predict.** When the `pe1–p1` cable is pulled, does `pe1` have to wait for LDP before it can send the VPN traffic through `p2`? And when the cable goes back in, should anything be lost at all?

Now break the primary and watch traffic move. Start **Steady ping h1 → h2 (40 s)** in **Tests**, then right away **Bounce pe1–p1 (down 10 s, then back up)**. While the cable is out (10 seconds), run `show isis route` on `pe1` again and `10.255.0.3/32` now costs 50 via `10.0.3.1` on `eth3`.

### What happened

When `pe1`'s `eth1` went down, both ends lost carrier at once, so IS-IS dropped the adjacency without waiting for its 30-second hold time, flooded new IS-IS LSPs and ran SPF. `pe1` already had `p2`'s label for `10.255.0.3/32`, so its VPN route stayed valid and traffic moved to `p2` within the time IS-IS took: about 1.2 seconds in our runs. That is the *failure* half, and it is not what the operations team complained about. Look at the steady ping's summary: some of the loss came after the cable was back. Part 2 is about that.

In our three tries, the steady ping lost 24, 6 and 30 of its 200 pings. About 6 of each were the cut itself (1.2 seconds at five pings a second); the rest, about 5 seconds' worth, came after the repair. In the try that lost only 6, LDP was ready as fast as IS-IS, which Part 2 explains. The `+N errors` in the summary are Internet Control Message Protocol (ICMP) "Destination Host Unreachable" messages from `pe1` (`10.0.11.0`) while it had no usable route.

```quiz
question: "pe1 has a label for 10.255.0.3/32 from p2 even while it routes through p1. Why does that matter when pe1–p1 is cut?"
choices:
  - text: "It doesn't: pe1 has to ask p2 for a label after the cut"
    why: "pe1 keeps the labels its other LDP neighbors sent (liberal label retention), so p2's label is already there when IS-IS switches the route."
  - text: "pe1 can switch the VPN traffic to p2 as soon as IS-IS chooses p2, with no wait for LDP"
    correct: true
    why: "The route change is the only thing left to do; the transport label for the new next hop is already known."
  - text: "pe1 load-shares between p1 and p2"
    why: "Through p1 the cost is 20, through p2 40; IS-IS uses only the cheapest path, so there is no equal-cost sharing here."
```

## Part 2 — The black hole after the repair

**Why.** The repair is where the two protocols race. IS-IS needs an exchange of Hellos, one flood and an SPF run. LDP needs discovery, a TCP session, initialization and Label Mappings. If IS-IS wins, there is a window in which `pe1` prefers `p1` and has no label from it.

**Predict.** When the cable comes back, which comes first on `pe1`: the IS-IS route to `10.255.0.3/32` via `p1`, or `p1`'s label for it? And while one is there without the other, what happens to `h1`'s pings, given that `p1` has no route to `192.168.2.0/24`?

Watch both protocols come back on the link. This card animates real IS-IS and LDP packets captured on `pe1–p1`:

```show
title: "IS-IS and LDP come back on pe1–p1"
text: Live, on the pe1–p1 link. Start the card, then run Bounce pe1–p1 from Tests and watch the packets after the repair.
live:
  link: pe1:eth1
  filter: isis or tcp port 646 or udp port 646
```

**Try it** (exploration, not graded). Run **Steady ping h1 → h2 (40 s)** and right after it **Bounce pe1–p1**. When the bounce says `pe1 eth1 up again`, run these on `pe1`, several times, a second or two apart:

```on:pe1
show isis neighbor
show mpls ldp neighbor
show ip route 10.255.0.3/32
show bgp vrf cust-a ipv4 unicast 192.168.2.0/24
```

Look for the moment `show isis neighbor` lists `p1` as `Up` and the route to `10.255.0.3/32` is back via `10.0.1.1`, while `show mpls ldp neighbor` still has no `OPERATIONAL` session to `10.255.0.2`. In that moment, the BGP route to `192.168.2.0/24` is no longer valid. About 5 seconds later the LDP session is up, the route is valid again, and the pings come back. If the BGP route never goes invalid, LDP won the race this time: bounce again.

What we saw on `pe1` 1.5 seconds after the repair (trimmed):

```text
 System Id           Interface   L  State         Holdtime SNPA
 p1                  eth1        2  Up            29       2020.2020.2020
 p2                  eth3        2  Up            28       2020.2020.2020
AF   ID              State       Remote Address    Uptime
ipv4 10.255.0.6      OPERATIONAL 10.255.0.6      00:29:54
Routing entry for 10.255.0.3/32
  Known via "isis", distance 115, metric 30, best
  * 10.0.1.1, via eth1, weight 1
BGP routing table entry for 192.168.2.0/24, version 153
Paths: (1 available, no best path)
  Not advertised to any peer
  Imported from 10.255.0.3:100:192.168.2.0/24
  65100
    10.255.0.3 (metric 30) from 0.0.0.0 (10.255.0.1) vrf default(0) announce-nh-self
      Origin IGP, metric 0, localpref 100, invalid, sourced, local, multipath
```

Read it line by line:

- `p1` is `Up` in IS-IS, and the route to `10.255.0.3/32` is back on `eth1` with metric 30, but with no `label` on the next hop. (Before the bounce, `show ip route 10.255.0.3/32` on `pe1` ends `* 10.0.1.1, via eth1, label 17, weight 1`.)
- There is no LDP session to `10.255.0.2`.
- The BGP path is `invalid`, and there is `no best path`. So `pe1` has withdrawn `192.168.2.0/24` from `ce1` (`Not advertised to any peer`).

The packets die at `pe1`, which answers them with ICMP "Destination Host Unreachable", and `ce1` loses its route to Site 2 until the session is up.

**Missed it?** Open **Flows → History**: the recorder keeps every IS-IS and LDP packet on every link. You can replay the IS-IS Hellos and LDP Hellos, the TCP session to port 646 and the Label Mappings around the repair, and see their order.

### What happened

In the three Part 4 runs with synchronization off, IS-IS moved `pe1`'s route to `10.255.0.3/32` back to `p1`, unlabeled, 0.4 to 0.6 seconds after the repair. The labeled path came 4.9 seconds after that, and the probe lost 4.9 seconds of traffic each time.

IS-IS was ready first. Its adjacency needs only a few Hellos each way, and with `lsp-gen-interval 1` the new IS-IS LSPs go out at once. LDP had missed `pe1`'s first Hello and waited 5 seconds for the next one; TCP, Initialization, KeepAlive and the Label Mappings then took milliseconds. Ordered Control did not slow it down: `p1` already had `pe2`'s label for `10.255.0.3/32`, over the untouched `p1–pe2` link.

As soon as SPF on `pe1` chose `p1`, the VPN route lost its labeled path and `pe1` could no longer carry Customer A's packets, although the backup path through `p2` had labels the whole time.

The replies hit the same gap in the other direction. `pe2`'s route to `pe1`'s loopback moves back to `p1` as soon as `p1` advertises its side of the link at metric 10, and `p1` has no label from `pe1` for `10.255.0.1/32` until their session is up. In the same window, `pe2` showed `10.255.0.1/32` via `10.0.2.0` with no label, and its BGP path to `192.168.1.0/24` `invalid`, `no best path`.

Plain IP traffic between the routers' loopbacks would not notice this window: every core router has an IP route to every loopback. That is why the problem is easy to miss with a ping between routers, and why RFC 5443 calls out VPNs and BGP-free cores.

```show
title: "What happened: the seconds after the pe1–p1 repair, sync off"
text: "Step through one bounce as the Part 4 runs measured it: IS-IS back on pe1–p1, LDP not yet, and the pings in between."
start:
  ports:
    pe1:eth1: {text: cable back, tone: info}
    pe1:eth3: {text: labeled, tone: ok}
tables:
  "pe1: route to 10.255.0.3/32 (pe2)":
    columns: [next hop, label]
    rows:
      - [10.0.3.1 via p2, labeled]
simulate:
  - caption: "IS-IS Hellos go both ways on pe1–p1 and the adjacency is Up. 0.4 to 0.6 seconds after the repair, SPF on pe1 moves the route to pe2's loopback back to p1, with no label."
    send: [{from: pe1, to: p1, label: IS-IS Hello, color: "#e8590c"}, {from: p1, to: pe1, label: IS-IS Hello, color: "#e8590c", at: 0.5}]
    ports: {pe1:eth1: {text: "IS-IS · no LDP", tone: warn}, pe1:eth3: {text: unused, tone: muted}}
    tables: {"pe1: route to 10.255.0.3/32 (pe2)": {del: [10.0.3.1 via p2], set: [[10.0.1.1 via p1, none]]}}
  - caption: "The VPN route to 192.168.2.0/24 now resolves over an unlabeled path: it is invalid, no best path. pe1 withdraws it from ce1, and h1's pings die at pe1 with Destination Host Unreachable."
    send: [{from: pe1, to: ce1, label: "UPDATE: withdraw", color: "#c92a2a"}, {path: [h1, ce1, pe1], label: ping h2, color: "#1c7ed6", at: 0.8, drop: no VPN path}, {path: [pe1, ce1, h1], label: Host Unreachable, color: "#c92a2a", at: 2.4}]
  - caption: "The replies hit the same gap: pe2's route to pe1's loopback moves back to p1, unlabeled, and pe2's path to 192.168.1.0/24 is invalid too."
    ports: {pe2:eth1: {text: no label, tone: warn}}
  - caption: "LDP missed pe1's first Hello and waits 5 seconds for the next. Then the TCP session to port 646, Initialization, KeepAlive and the Label Mappings take milliseconds; p1 already had pe2's label over p1–pe2."
    send: [{from: pe1, to: p1, label: LDP Hello, color: "#2b8a3e"}, {from: p1, to: pe1, label: Label Mapping, color: "#2b8a3e", at: 1.0}]
    ports: {pe1:eth1: {text: LDP OPERATIONAL, tone: ok}, pe2:eth1: {text: labeled, tone: ok}}
    tables: {"pe1: route to 10.255.0.3/32 (pe2)": {set: [[10.0.1.1 via p1, labeled]]}}
  - caption: "The route is labeled again, the VPN route is valid, and the pings come back over p1. The probe lost 4.9 seconds of traffic."
    send: [{path: [h1, ce1, pe1, p1, pe2, ce2, h2], label: "[LDP|VPN] ping", color: "#1c7ed6"}]
```

> **Think about it:** The cable was out for only 10 seconds here. Would a longer outage make the black hole after the repair longer, shorter, or the same?

```quiz
question: "In the window after the repair, IS-IS uses pe1–p1 and LDP has no label on it. Why can't p1 just route h1's packet to 192.168.2.10 as plain IP?"
choices:
  - text: "p1 has no route to 192.168.2.0/24: customer routes live only in the PEs' VRFs"
    correct: true
    why: "The core is BGP-free. Only the labels get a VPN packet across it, so without the transport label there is no fallback."
  - text: "Because MPLS routers never forward plain IP"
    why: "They do, for prefixes they have routes to, such as the core loopbacks. The problem is that p1 has no route for the customer's prefix."
  - text: "Because IS-IS has not finished converging"
    why: "IS-IS has finished; that is the trouble. It chose p1 before LDP was ready on the link."
```

```quiz
question: "Why does the loss happen after the repair and not only during the cut?"
choices:
  - text: "IS-IS takes the repaired link back as soon as its adjacency is up, before LDP has labels on it"
    correct: true
    why: "Two independent protocols come back at different speeds, and the faster one decides the path."
  - text: "The backup path loses its labels when the primary comes back"
    why: "p2's labels stay; pe1 simply stops using them once IS-IS prefers p1 again."
  - text: "BGP has to re-establish the pe1–pe2 session"
    why: "The iBGP session between the loopbacks stays up through p2 the whole time; only the route's next-hop resolution changes."
```

## Part 3 — Turn on LDP–IGP synchronization

**Why.** RFC 5443's fix needs no new protocol messages (§2): each router keeps the IS-IS metric of a link at 16777214 until LDP is ready on it, so SPF keeps using `p2` until then.

**How.** Each router decides about its own side of each link. On `pe1–p1`, `pe1` holds back the direction `pe1` → `p1` (`h1`'s pings to `h2`) and `p1` holds back `p1` → `pe1` (`h2`'s replies). So Task 1 enables it on both.

```show
title: "With sync: max metric until ldpd says the labels are there"
text: Simulated, after Tasks 1 and 2. The pe1–p1 cable has just been plugged back in.
start:
  ports:
    pe1:eth1: {text: "no sync", tone: warn}
    pe1:eth3: {text: "in use", tone: ok}
simulate:
  - caption: The IS-IS adjacency on pe1–p1 comes up. Before anything else, isisd sets the link's metric to 16777214 and asks ldpd for its state.
    ports: {pe1:eth1: {text: "max metric", tone: warn}}
  - caption: pe1 floods its IS-IS LSP with p1 at 16777214, and p1 does the same for its side. SPF still prefers p2, so the pings keep their labels and keep flowing.
    send:
      - {from: pe1, to: p2, label: "IS-IS LSP", color: "#e8590c", pdu: {proto: IS-IS L2 LSP, LSP ID: pe1.00-00, IS reach: "p1, metric 16777214"}, new: [IS reach], tag: [IS reach]}
      - {path: [pe1, p2, pe2], label: "[LDP|VPN] ping", color: "#e8590c"}
  - caption: Meanwhile LDP comes up on the link. The session is OPERATIONAL and ldpd starts its wait-for-sync timer, 10 seconds by default.
    send:
      - {from: p1, to: pe1, label: "LDP Label Mapping", color: "#2b8a3e", pdu: {proto: LDP Label Mapping, FEC: 10.255.0.3/32, label: "p1's label"}}
    ports: {pe1:eth1: {text: "LDP up, waiting", tone: info}}
  - caption: The timer runs out. ldpd tells isisd that label exchange is complete, pe1 restores metric 10 and floods again. Traffic moves back to p1, which now has a label for pe2.
    send:
      - {from: pe1, to: p2, label: "IS-IS LSP", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: pe1.00-00, IS reach: "p1, metric 10"}, new: [IS reach], tag: [IS reach]}
      - {path: [pe1, p1, pe2], label: "[LDP|VPN] ping", color: "#e8590c"}
    ports: {pe1:eth1: {text: "sync achieved", tone: ok}, pe1:eth3: {text: "metric 20", tone: info}}
```

**Task 1.** Enable LDP–IGP synchronization under `router isis core` on both ends of the primary link, `pe1` and `p1`:

```on:pe1
configure terminal
router isis core
 mpls ldp-sync
exit
end
show isis mpls ldp-sync
```

```on:p1
configure terminal
router isis core
 mpls ldp-sync
exit
end
show isis mpls ldp-sync
```

`show isis mpls ldp-sync` prints one block per IS-IS interface (loopbacks are left out). The format comes from `isis_circuit_ldp_sync_print_vty()` in `isisd/isis_ldp_sync.c`. This is `pe1` after Task 1 in our test:

```text
eth1
  LDP-IGP Synchronization enabled: yes
  holddown timer in seconds: 0
  State: Sync achieved
eth3
  LDP-IGP Synchronization enabled: yes
  holddown timer in seconds: 0
  State: Sync achieved
```


`State: Sync achieved` means `ldpd` answered that the LDP session on this link is up and its wait-for-sync has long run out, so the metric stays normal. Before the task the same command printed `State: Sync not required`, the sign that `router isis core` has no `mpls ldp-sync`. Don't go by the first line: FRR 10.4 printed `LDP-IGP Synchronization enabled: yes` before the task too. `holddown timer in seconds: 0` is the cap from "How FRR implements it", off.

**Task 2.** Any core link can fail and come back, so give the rest of the core the same protection: enable `mpls ldp-sync` on `p2` and `pe2` too.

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
show isis mpls ldp-sync
```

LDP's own view is `show mpls ldp igp-sync`. Its format is `show_ldp_sync_msg()` in `ldpd/ldp_vty_exec.c`: per interface, `Status: initial label exchange complete` or `label exchange not complete`, the wait time and whether its timer is running, and the peer's LDP identifier.

```on:pe1
show mpls ldp igp-sync
```

On `pe1` after the tasks, in our test:

```text
eth1:
    Status: initial label exchange complete
    Wait time: 10 seconds
    Timer is not running
    Peer LDP Identifier: 10.255.0.2:0
eth3:
    Status: initial label exchange complete
    Wait time: 10 seconds
    Timer is not running
    Peer LDP Identifier: 10.255.0.6:0
```

`Wait time: 10 seconds` is the wait-for-sync default; `Timer is not running` because it ran out long ago.

### See the metric jump without breaking anything

**Predict.** If `p1` stops running LDP on `eth1` but IS-IS stays up, does the IS-IS adjacency between `pe1` and `p1` go down? Which path does `pe1` use to reach `pe2`, and how does the LDP session between `pe1` and `p1` still reach `p1`'s loopback?

Try it (exploration, not graded): take `eth1` out of LDP on `p1` while IS-IS stays up. That is the "IGP up, LDP down" case without a repair: the LDP session to `pe1` goes, and both ends should cost the link out.

```on:p1
configure terminal
mpls ldp
 address-family ipv4
  no interface eth1
 exit-address-family
exit
end
```

```on:pe1
show isis mpls ldp-sync interface eth1
show isis database detail pe1.00-00
show ip route 10.255.0.3/32
```

`pe1`'s `eth1` is `Sync not achieved`, its IS-IS LSP lists `p1` with metric 16777214, and the route to `10.255.0.3/32` uses `p2`, while `show isis neighbor` still shows `p1` as `Up`. Put LDP back on `p1`:

```on:p1
configure terminal
mpls ldp
 address-family ipv4
  interface eth1
  exit
 exit-address-family
exit
end
```

Watch `show isis mpls ldp-sync interface eth1` on `pe1`. It stays `Sync not achieved` after the LDP session is back, until the wait-for-sync timer runs out; only then does the route return to `p1`.

What we saw, after Tasks 1 and 2. Within a second of `no interface eth1` on `p1` (trimmed):

```text
eth1
  LDP-IGP Synchronization enabled: yes
  holddown timer in seconds: 0
  State: Sync not achieved
  Extended Reachability: 0000.0000.0002.00 (Metric: 16777214)
  Extended Reachability: 0000.0000.0006.00 (Metric: 20)
Routing entry for 10.255.0.3/32
  Known via "isis", distance 115, metric 50, best
  * 10.0.3.1, via eth3, label 18, weight 1
```

It did not wait for LDP's 15-second Hello hold time: `p1` closed the session to `pe1` itself when the interface left LDP, and `pe1` saw it go at once. It stayed like this for the 25 seconds we watched.

After `interface eth1` went back on `p1`, the LDP session to `10.255.0.2` was `OPERATIONAL` 4.0 seconds later (a Hello had to arrive first). `Sync achieved`, metric 10 and the route back on `eth1` with `label 17` followed at 13.9 seconds: the 10-second wait-for-sync after the session came up. In another run, the session was up within about a second, and the route was back on `eth1` about 11 seconds after `interface eth1`. How soon the session comes depends on when the next Hello arrives; the 10 seconds after it do not vary.

The same run on a timeline:

```show
title: "LDP back on p1's eth1: the order on pe1"
text: Step through our run after Tasks 1 and 2, from p1 taking eth1 out of LDP to the route coming back.
simplifies: "One run; columns are not to scale. The other run had the session up within about a second."
scene:
  type: lanes
  from: "mpls-l3vpn-ldp-igp-sync, show isis mpls ldp-sync and show ip route on pe1 (this README)"
  lanes: [{isis: "IS-IS with p1"}, {ldp: "LDP with p1"}, {metric: "pe1's cost to p1"}, {route: "to pe2's lo"}]
  slots: [{gone: "LDP off on eth1"}, {back: "0 s: LDP back on"}, {sess: "4.0 s"}, {sync: "13.9 s"}]
simulate:
  - caption: "p1 takes eth1 out of LDP. The LDP session ends at once, but the IS-IS neighbor stays up. pe1 is out of sync (Sync not achieved), so it costs the link out at 16777214, and the route to 10.255.0.3 goes via p2 (eth3, label 18)."
    pins: {now: gone}
    mark: {isis.gone: {text: "Up", tone: ok}, ldp.gone: {text: "down", tone: bad}, metric.gone: {text: "16777214", tone: warn}, route.gone: {text: "via p2, label 18", tone: info}}
  - caption: "eth1 goes back into LDP on p1. Nothing changes yet: a Hello has to arrive before the session can start."
    pins: {now: back}
    mark: {isis.back: {text: "Up", tone: ok}, ldp.back: {text: "waiting for Hello", tone: muted}, metric.back: {text: "16777214", tone: warn}, route.back: {text: "via p2", tone: info}}
  - caption: "4.0 seconds later the session is up (OPERATIONAL). ldpd now starts its 10-second wait-for-sync timer, and the link stays costed out meanwhile."
    pins: {now: sess}
    mark: {ldp.sess: {text: "OPERATIONAL", tone: ok}, metric.sess: {text: "16777214", tone: warn}, route.sess: {text: "via p2", tone: info}}
  - caption: "At 13.9 seconds the wait is over: Sync achieved. pe1 puts the metric back to 10 and the route returns to eth1, with p1's label 17 already in place."
    pins: {now: sync}
    mark: {ldp.sync: {text: "OPERATIONAL", tone: ok}, metric.sync: {text: "10 (Sync achieved)", tone: ok}, route.sync: {text: "via p1, label 17", tone: ok}}
```

### What happened

With `mpls ldp-sync`, `isisd` no longer trusts an interface just because its IS-IS adjacency is `Up`: it asks `ldpd`, and until `ldpd` reports "complete" the link costs 16777214 in that router's IS-IS LSP. Removing `eth1` from LDP on `p1` ended the LDP session with `pe1`. `ldpd` on each end reported the interface out of sync, and each end costed out its own direction of the link. The adjacency stayed up the whole time: RFC 5443 raises the metric instead of tearing the adjacency down, so the link stays in the topology as a last resort.

When LDP came back on `eth1`, the new session between the loopbacks ran through `p2`, because the link was still costed out. It could do that only because GTSM is off between core neighbors ("Why the core turns LDP's TTL check off").

```quiz
question: "Task 1 turns sync on on pe1 only, not p1. After a repair of pe1–p1, which traffic can still be lost?"
choices:
  - text: "None: one end is enough to cost the link out"
    why: "Each router advertises only its own side of the link. p1 would still advertise p1 → pe1 at metric 10."
  - text: "h2's replies toward h1, which cross p1 on their way to pe1"
    correct: true
    why: "pe2's path to pe1's loopback uses p1's side of the link, so it moves back to p1 before p1 has pe1's label."
  - text: "h1's pings toward h2"
    why: "Those follow pe1's own metric for the link, which pe1 holds at 16777214 until LDP is ready."
```

```quiz
question: "Why does FRR wait 10 seconds after the LDP session is up before restoring the metric?"
choices:
  - text: "RFC 5443 requires exactly 10 seconds"
    why: "The RFC leaves the timer's default undefined, because LIB sizes and equipment vary."
  - text: "It is FRR's estimate that the initial Label Mappings have all arrived, since ldpd does not use End-of-LIB for this"
    correct: true
    why: "RFC 5443 allows an estimate; FRR's ldpd uses its wait-for-sync timer, 10 seconds unless configured."
  - text: "IS-IS needs 10 seconds to flood the new metric"
    why: "Flooding takes milliseconds in this lab; the 10 seconds are ldpd's timer."
```

## Part 4 — Measure it: sync off against sync on

**Why.** A single bounce shows the loss, but timings vary from run to run. The viewer can repeat the failure and the repair as measured runs while `h1` pings `h2` 100 times a second, with synchronization as a lever, and keep probing *after* the repair, which is where this lab's loss is.

On the lab page, click **⛶ Open the viewer**; it opens on its **Experiments** tab. Choose **Pull the pe1–p1 cable** and **LDP–IGP sync on the core: Off**, then click **▶ Run**. A run:

1. sets the levers on `pe1`, `p1`, `p2` and `pe2`, and waits until the network is settled (every adjacency, session and route as before);
2. pulls the cable a second into the run and waits until traffic is back on `p2`;
3. repairs it, and keeps probing for up to 90 seconds, until all of these hold: every IS-IS adjacency, LDP and BGP session and route toward `h1` and `h2` is back as it was; `pe1`'s route to `pe2`'s loopback and `pe2`'s route to `pe1`'s are back on `p1` with a label; and the probe has answered for 5 seconds.

The four tiles and the first line of the verdict are about the cut. The verdict then says what happened **after the repair**: how long traffic was lost again and when it came back. The event strip carries both halves. After the repair it shows route changes on `pe1`, `pe2`, `ce1` and `ce2`, and the two watched loopback routes (whether they are labeled or not). It also shows the probe's loss and its return, and when the network was back as before. Pin that run, set the lever to **On (Tasks 1 and 2)**, and run again: the pinned run is drawn gray under the new one.

While a run goes, this card shows the IS-IS LSPs `pe1` sends to `p2`: after the repair, with sync on, you should see one with the high metric and, about the wait-for-sync later, one with the normal metric.

```show
title: "pe1's IS-IS LSPs toward p2 during a run"
text: Live, on pe1–p2. Start it, then run the experiment.
live:
  link: pe1:eth3
  filter: isis
  match: LSP
  label: IS-IS LSP
```

**Predict.** With sync on, should a run lose anything after the repair? With sync off, which happens first after the repair: `pe1`'s IS-IS adjacency with `p1` coming up, or the LDP session between them? And after a silent failure, which of IS-IS's 30-second hold time and LDP's 15-second Hello hold time runs out first?

These are our runs. Values vary from run to run.

| Failure | LDP–IGP sync | Downtime during the cut | Lost after the repair | Network back as before after the repair |
|---|---|---|---|---|
| Pull the `pe1–p1` cable | off | 1.24, 1.24, 1.26 s | 4.9, 4.9, 4.9 s | 5.4, 5.7, 5.6 s |
| Pull the `pe1–p1` cable | on | 1.25, 1.25, 1.26 s | nothing | 15.6, 15.6, 15.5 s |
| `pe1–p1` goes silent | off | 30.0, 29.9, 29.4 s | 2.5, 2.5, 2.6 s | 3.1, 4.9, 4.9 s |
| `pe1–p1` goes silent | on | 13.2, 12.8, 12.4 s | nothing | 12.3, 11.8, 11.8 s |

"Downtime" is the tile; "lost after the repair" and "back as before" are from the verdict and the strip, counted from the repair.

```show
title: "Sync off against sync on, three runs each"
text: Step through our measured runs, one failure at a time. Values vary from run to run.
simplifies: "Three runs per row, as in the table above; the event strips are left out."
scene:
  type: table
  from: "mpls-l3vpn-ldp-igp-sync, viewer Experiments runs, three per row (this README)"
tables:
  "measured runs":
    columns: [run, down during cut, lost after repair, back as before]
    rows: []
simulate:
  - caption: "Pull the cable, sync off. The cut costs about 1.25 s. The repair costs another 4.9 s: IS-IS uses the link before LDP has a label on it."
    tables: {"measured runs": {set: [["cable pulled, sync off", "1.24, 1.24, 1.26 s", "4.9, 4.9, 4.9 s", "5.4, 5.7, 5.6 s"]]}}
    mark: {"measured runs": {"cable pulled, sync off": {"lost after repair": bad}}}
  - caption: "The same with sync on. The cut costs the same, and the repair costs nothing. The network takes longer to be back as before (about 15.5 s), because it waits on p2 for the labels."
    tables: {"measured runs": {set: [["cable pulled, sync on", "1.25, 1.25, 1.26 s", nothing, "15.6, 15.6, 15.5 s"]]}}
    mark: {"measured runs": {"cable pulled, sync on": {"lost after repair": ok}}}
  - caption: "The link goes silent, sync off. With the carrier up, IS-IS notices only when its 30-second hold time runs out, so about 30 s are lost, then 2.5 s more after the repair."
    tables: {"measured runs": {set: [["link silent, sync off", "30.0, 29.9, 29.4 s", "2.5, 2.5, 2.6 s", "3.1, 4.9, 4.9 s"]]}}
    mark: {"measured runs": {"link silent, sync off": {"down during cut": bad, "lost after repair": bad}}}
  - caption: "Silent, sync on. LDP's 15-second hold time runs out first, sync costs the link out, and traffic is back on p2 more than 16 s sooner. Nothing is lost after the repair."
    tables: {"measured runs": {set: [["link silent, sync on", "13.2, 12.8, 12.4 s", nothing, "12.3, 11.8, 11.8 s"]]}}
    mark: {"measured runs": {"link silent, sync on": {"down during cut": warn, "lost after repair": ok}}}
```

What the runs show:

- **The cut costs the same either way.** Synchronization changes nothing while the cable is out: carrier loss takes the adjacency down at once, and `pe1` already holds `p2`'s label. All six cut runs lost 1.24 to 1.26 seconds.
- **Without sync, the loss comes after the repair.** In a typical run the repair came at 3.4 s:
  - Half a second later `pe1`'s route to `10.255.0.3/32` was back on `p1`, unlabeled; `pe1` removed `192.168.2.0/24` at the same moment, `ce1` lost it 50 ms later, and the probe stopped.
  - About a second after that `pe2` did the same for `192.168.1.0/24`, the replies' direction.
  - At +5.4 s both loopback routes were labeled again, the VPN routes came back, and so did the probe. That is the 5-second wait for `p1` to hear `pe1`'s next LDP Hello.
- **With sync, the repair costs nothing.** No probe was lost after the repair in any run. Both loopback routes stayed on `p2`, labeled, until they moved back to `p1` with a label 15.3 seconds after the repair: about 5 seconds for the LDP session, then the 10-second wait-for-sync. The run waits for those watched routes, so it ends only once the metric is back to 10: 15.5 seconds after the repair.
- **A silent failure is different.** With the carrier up, IS-IS notices only after its hold time, the 30 seconds `p1` advertises in its Hellos: without sync, the probe was down 29.4 to 30.0 seconds. LDP's Hello adjacency on the same link times out after 15 seconds, 10 to 15 seconds after the fault depending on when the last Hello came. Without sync that only made things worse in a way you can't see: at 10 to 12 seconds `pe1` and `pe2` lost their labels and withdrew the VPN routes, while traffic was already lost.

  With sync, losing the LDP session made `pe1` and `p1` cost the link out at 11.3 to 12.1 seconds, and traffic was back on `p2` after 12.4 to 13.2 seconds, more than 16 seconds sooner. The verdict's first line says the hold time noticed the failure, and quotes IS-IS's 30 seconds. But in these runs it was LDP's hold time and synchronization that moved the traffic, as the strip's IS-IS LSP floods at about 12 seconds show.

### What happened

The numbers line up with the timers. After the repair, IS-IS needs about half a second, and LDP needs a Hello from the passive side. When `p1` missed `pe1`'s first one, the next came 5 seconds later. With synchronization off, those 5 seconds were the customer's loss. With it on, the same 5 seconds plus the 10-second wait-for-sync were spent on `p2`, costing nothing but a later return to the primary path.

Without synchronization the repaired link was used the moment IS-IS was ready, and Customer A paid for the time LDP still needed. With it, the repaired link cost 16777214 from both ends until `ldpd` had had its session up for the wait-for-sync time. So traffic stayed on `p2`, whose labels were there all along, and moved back only when `p1` had labels too. Synchronization does not make anything converge faster; it chooses which path waits.

That is worth remembering when someone asks for the shortest repair time. After a pulled cable, the network took almost three times as long to be back as before with synchronization on, and that was the better result. Time spent converging costs a customer nothing while a working path carries the traffic. What to measure is lost packets, not how soon the preferred path returns.

```quiz
question: "With sync on, traffic returns to pe1–p1 later after a repair than with sync off. Is that a problem?"
choices:
  - text: "Yes: the customer uses the slower backup path for longer"
    why: "The backup costs more in IS-IS metric, but it delivers every packet; the alternative was losing them."
  - text: "No: RFC 5443 trades a short time on a less preferred path for not dropping labeled traffic"
    correct: true
    why: "Its applicability section says the procedure suits networks where avoiding black holes for MPLS traffic matters more than always taking the optimal IP path."
  - text: "It only matters if p2's links are slower"
    why: "Capacity on the alternate path does matter (RFC 5443 §3), but here it is about where the loss goes, not link speed."
```

## Implementation notes

- **Timers with similar names mean different things.** RFC 5443's hold-down is the estimate: how long to allow for the session and its labels before calling LDP ready. In FRR that is `ldpd`'s `wait-for-sync` (default 10 s). FRR's IS-IS `mpls ldp-sync holddown` is something else: the longest the metric stays high if LDP never comes up (default 0, no limit). Nokia SR Linux 25.10 calls its estimate `hold-down-timer`, 60 seconds by default, and can end it early with `end-of-lib true` when the peer's End-of-LIB arrives.
- **SR Linux supports it for IS-IS.** SR Linux 25.10's documentation describes `ldp-synchronization` under an IS-IS instance (`network-instance default protocols isis instance <name> ldp-synchronization`) and says it is supported for IS-IS. It does not apply on local area network (LAN) interfaces without a point-to-point IGP connection, or on passive interfaces. This lab uses FRR, as the rest of the module does; we have not run SR Linux's version.
- **FRR also has it for OSPF.** `ospfd` has `mpls ldp-sync` too (`ospfd/ospf_ldp_sync.c`), with OSPF's maximum metric 65535.
- **Point-to-point only in FRR's IS-IS.** On a broadcast circuit `isisd` reports `Sync not required: non-p2p link` and never raises the metric, so leave out `isis network point-to-point` and synchronization silently does nothing. RFC 5443 §3 explains why broadcast links are hard: the metric applies to the link as a whole, not to one peer.
- **FRR does not forward VPN traffic without a transport label.** `bgpd` marks a VPN route invalid when its next hop has no labeled path (`bgpd/bgp_nht.c`). Other implementations may instead send the packet with only the VPN label; either way it is lost.
- **FRR's documentation says little about this feature.** The FRR 10.4 user guide lists only `debug ospf ldp-sync`. The latest guide adds `debug isis ldp-sync`, but still not the configuration commands. Everything about FRR's behavior in this lab comes from the source files named in Reference, and from what the lab shows.

## Summary

- A VPN packet needs two protocols on every core link: the IGP chooses the way, and LDP supplies the transport label. Neither waits for the other.
- After a repair, IS-IS can take the link back before LDP has labels on it. Labeled traffic is then lost, although the backup path still has its labels.
- LDP–IGP synchronization makes each router advertise its side of the link at 16777214 until LDP is ready, so traffic stays on the backup path. Both ends need it.
- FRR judges LDP ready 10 seconds after the session comes up. This is an estimate that all the labels have arrived.
- GTSM blocks an LDP session that takes the long way round, and synchronization needs exactly such a session. The two work together only if GTSM is off for that neighbor.
- In your runs you compared the two settings. In ours, a repair without synchronization cost 4.9 seconds of traffic, and with it nothing was lost.
- With synchronization the network took almost three times as long to be back as before, and that was the better result. Measure lost packets, not how soon the preferred path returns.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Transport label | The label, learned over LDP, that carries a packet across the core to the egress PE | Two protocols build one path |
| VPN label | The label, chosen by the egress PE, that names the customer table | Two protocols build one path |
| LSP generation interval | The shortest time between two versions of a router's own IS-IS entry | How IS-IS comes back on a repaired link |
| Ordered Control | A router advertises a label only after its own next hop has sent one, or as the egress | How LDP comes back on a repaired link |
| Maximum metric | 16777214 for IS-IS; the link stays in the topology as a last resort | RFC 5443: keep the link expensive until LDP is ready |
| End-of-LIB | A notification that a peer has sent its initial Label Mappings | RFC 5443: keep the link expensive until LDP is ready |
| Wait-for-sync timer | The 10 seconds ldpd waits after the session is up before it reports the link as synchronized | How FRR implements it |
| Holddown (FRR IS-IS) | A cap on how long the metric stays high if LDP never reports; 0 means no cap | How FRR implements it |
| Generalized TTL Security Mechanism (GTSM) | LDP accepts only session packets that arrive with the TTL of a direct neighbor | Why the core turns LDP's TTL check off |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-ldp-igp-sync
```

## Further consideration

1. Every link in this core has an alternative, so FRR's default of no IS-IS holddown is safe. Add a PE with a single uplink: what happens to *its* traffic when LDP never comes up on that uplink, with holddown 0 and with holddown 60?
2. FRR estimates "labels exchanged" with a 10-second timer; SR Linux can use End-of-LIB. In a core with tens of thousands of FECs, what goes wrong with a fixed timer that is too short, and with one that is too long?
3. LDP's session here runs between loopbacks, so after Task 1 it can come up over `p2` while `pe1–p1` is costed out. What would happen if the IGP took the link out of the topology entirely (metric 2^24 − 1) instead?
4. With synchronization on, an attacker who resets LDP sessions (TCP port 646) on core links no longer black-holes VPN traffic where another path exists. What can they still do to the network, and what would you monitor to notice it (RFC 5443 §5)?
5. Segment Routing over MPLS (SR-MPLS) takes its labels from the IGP itself. Why does it not need LDP–IGP synchronization, and which other problem from this lab does it still have to solve after a link repair?

## Reference

- [RFC 5443 §1–§3, §5](https://www.rfc-editor.org/rfc/rfc5443.html): LDP IGP Synchronization: the problem and its causes (§1), maximum metrics 0xFFFFFE and LSInfinity, "fully operational" and estimation (§2), applicability and broadcast links (§3), security (Introduction, §5)
- [RFC 5919 §4](https://www.rfc-editor.org/rfc/rfc5919.html#section-4): LDP End-of-LIB notification, its backstop timer (§4.1) and its use for LDP–IGP synchronization (§5.1)
- [FRR commit 1cbf96a8ad](https://github.com/FRRouting/frr/commit/1cbf96a8ad): LDP–IGP synchronization added to IS-IS, July 2020 (Introduction)
- [RFC 5036 §2.4.1, §2.5.2–§2.5.4, §2.6.1.2, §3.5.2](https://www.rfc-editor.org/rfc/rfc5036.html): LDP discovery on UDP 646, active role and TCP 646, session initialization and the 15 s backoff, Ordered Control, the 15 s default Link Hello hold time
- [RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305.html#section-3): IS-IS Extended IS Reachability TLV 22 and its 3-octet metric
- [RFC 5303](https://www.rfc-editor.org/rfc/rfc5303.html): IS-IS three-way handshake on point-to-point links
- [RFC 6720 §1.2, §2.1–§2.3, §3, §4](https://www.rfc-editor.org/rfc/rfc6720.html): GTSM for LDP: the conflict with LDP–IGP synchronization (§1.2), the `G` flag in Link Hellos, set by default, TTL 255 on the session, the multi-hop session between adjacent LSRs, and GTSM preventing the session (Going deeper: who wrote GTSM for LDP)
- [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925.html): TCP Authentication Option, the alternative RFC 6720 §4 points to
- [FRR LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `ttl-security disable`, `neighbor A.B.C.D ttl-security disable`, `ttl-security hops`, multi-hop neighbors and GTSM, `neighbor A.B.C.D password`
- [FRR ldpd/hello.c](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/hello.c) and [ldpd/neighbor.c](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/neighbor.c): the `G` flag in IPv4 Link Hellos and its negotiation, `nbr_gtsm_setup()` and its TTL 254
- [FRR yang/frr-isisd.yang](https://github.com/FRRouting/frr/blob/stable/10.4/yang/frr-isisd.yang) and [FRR IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): LSP `generation-interval` default 30 s, `lsp-gen-interval (1-120)`, `debug isis ldp-sync`
- [FRR isisd/isis_ldp_sync.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_ldp_sync.c): adjacency Up starts sync, max metric, point-to-point only, holddown, `show isis mpls ldp-sync` output
- [FRR isisd/isis_tlvs.h](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_tlvs.h) and [lib/ldp_sync.h](https://github.com/FRRouting/frr/blob/stable/10.4/lib/ldp_sync.h): `ISIS_WIDE_METRIC_INFINITY` 0xFFFFFE, holddown default 0
- [FRR isisd/isis_constants.h](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): IS-IS Hello interval 3 s, multiplier 10
- [FRR ldpd/interface.c](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/interface.c) and [ldpd/ldp.h](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/ldp.h): the per-interface sync state machine, wait-for-sync default 10 s, LDP Hello interval 5 s and hold time 15 s
- [FRR ldpd/adjacency.c](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/adjacency.c), [ldpd/packet.c](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/packet.c) and [ldpd/ldp_vty_exec.c](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/ldp_vty_exec.c): session shut down with the last adjacency, the five-second wait for a Hello, `show mpls ldp igp-sync` output
- [FRR bgpd/bgp_nht.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_nht.c): a VPN route needs a labeled path to its next hop
- [Nokia SR Linux 25.10 MPLS guide, Configuring LDP](https://documentation.nokia.com/srlinux/25-10/books/mpls/configuring-ldp.html): LDP-IGP synchronization for IS-IS, `hold-down-timer` (60 s) and `end-of-lib`
