# SRv6 troubleshooting

## Introduction

**What this lab is.** Segment Routing over IPv6 (SRv6) writes a packet's path as Internet Protocol
version 6 (IPv6) addresses called Segment Identifiers (SIDs). `srv6-primer` tells its story, and the
labs after it built each piece: locators and SIDs, host steering, virtual private networks and
micro-SIDs. This lab hands you a network built from those pieces, with open trouble tickets, and asks
you to find and fix each fault yourself.

**Why a method matters here.** Segment routing keeps the path in the packet, not in the routers in
the middle. That makes the core simple to run, and it changes how you look for a fault: the routers
have less to tell you, and the packets more. "Concepts for this lab" explains why, and gives you a
step-by-step method to work through.

**Where this lab fits.** This is the last lab of the SRv6 module. Its network looks like the one in the
`srv6-host-steering-*` labs: a core of four routers, with Linux gateway hosts and application
servers on either side.

## Before you start

Finish these labs first:

- `srv6-locators-sids-srh-forwarding`: how a segment list steers a packet, and how Segments Left counts down.
- `srv6-host-steering-h-encaps-dx4`: how a Linux host wraps IPv4 packets for an IPv6-only core, and how the far host unwraps them.
- `srv6-l3vpn-end-dt46`: service Segment Identifiers (SIDs), the addresses that make a router remove the outer header and look a packet up in a customer's table.

You should know how to inspect three things:

- Intermediate System to Intermediate System (IS-IS) advertisements for Segment Routing over IPv6 (SRv6);
- Linux `seg6` and `seg6local` routes;
- live packet captures.

## Scenario

An operations team recently deployed an SRv6 core (`r1`–`r4`) that runs only Internet Protocol version 6 (IPv6). Two Linux SRv6 gateway hosts (`h1`, `h2`) connect the dual-stack application servers `app1` and `app2`. The design intent is:

- Native IPv6 traffic between `h1` (`2001:db8:1::10`) and `h2` (`2001:db8:2::10`) is steered symmetrically over the south path (`r3`, `fc00:0:3::`).
- Internet Protocol version 4 (IPv4) traffic between `app1` (`192.168.1.10`) and `app2` (`192.168.2.10`) crosses the IPv6-only core in SRv6 encapsulation, through `h1` and `h2`. It goes forward via `r3` and returns via `r2`. That includes full-size 1500-byte IPv4 packets with Don't Fragment (DF) set.

| Node | Role | Underlay / Loopback | SRv6 locator | App-side interface |
|------|------|---------------------|--------------|--------------------|
| `app1` | Site A server | — | — | `eth1` `192.168.1.10/24`, `2001:db8:10::10/64` |
| `h1` | Site A SRv6 host | `eth1` `2001:db8:1::10/64` | `fc00:0:10::/48` | `eth2` `192.168.1.1/24`, `2001:db8:10::1/64` |
| `r1` | West edge | `lo` `2001:db8:ffff::1/128` | `fc00:0:1::/48` | `eth1` → `r2`, `eth2` → `r3`, `eth3` → `h1` |
| `r2` | North transit | `lo` `2001:db8:ffff::2/128` | `fc00:0:2::/48` | `eth1` → `r1`, `eth2` → `r4` |
| `r3` | South transit | `lo` `2001:db8:ffff::3/128` | `fc00:0:3::/48` | `eth1` → `r1`, `eth2` → `r4` |
| `r4` | East edge | `lo` `2001:db8:ffff::4/128` | `fc00:0:4::/48` | `eth1` → `r2`, `eth2` → `r3`, `eth3` → `h2` |
| `h2` | Site B SRv6 host | `eth1` `2001:db8:2::10/64` | `fc00:0:20::/48` | `eth2` `192.168.2.1/24`, `2001:db8:20::1/64` |
| `app2` | Site B server | — | — | `eth1` `192.168.2.10/24`, `2001:db8:20::10/64` |

Three trouble tickets are open. Diagnose and fix each one without bypassing the intended SRv6 design: do not remove the south steering policies, and do not add IPv4 routing to `r1`–`r4`.

## Concepts for this lab

This section reviews the whole SRv6 forwarding chain, and a step-by-step method for isolating outages in the control and data planes. For deeper background on the protocols, see `srv6-reading-sids-and-srh` and `srv6-reading-vpn-and-services`.

### Why SRv6 faults often leave every link and adjacency `Up`

**The problem.** A cut fiber or a dead Interior Gateway Protocol (IGP) adjacency is easy to spot. An SRv6 failure can be much quieter.

It can happen **inside** a node: where the control plane is turned into forwarding state, or while a packet is processed. Meanwhile the underlay looks completely healthy. Every physical interface can show `UP`, every IS-IS Level 2 adjacency can stay `Up`, and every router loopback can answer pings. Yet steered or encapsulated customer traffic silently disappears.

**The price of a simple core.** Segment routing puts the path in the packet and keeps per-flow state only where the packet enters ([Request for Comments (RFC) 8402 §1](https://www.rfc-editor.org/rfc/rfc8402.html#section-1)). That's what makes the core so light: there are no sessions or path entries to maintain.

It also means there is no session to turn red when a path stops working. A network that signals its paths keeps state in the middle that can go red. Here a router in the middle holds no state for the path, so it has nothing of its own to report when the path stops working. This is the lesson's reading of RFC 8402, which says only where the per-flow state is kept.

**The gain for you** is that the packet carries its own evidence. The segment list says where it was meant to go, and Segments Left says how far it got. One capture at one node answers questions that would otherwise need several tables from several routers.

**The method.** End-to-end SRv6 forwarding depends on four layers. Each must work at every hop, on both the forward and the return path. To isolate a fault quickly, check each layer in order rather than guessing at configuration lines. Each layer below lists ways it can break; a ticket may involve any of them, or none.

The order isn't arbitrary. Each layer uses the one below it, so a check higher up means little until the lower one has passed. It also runs from cheap to expensive: one command covers the first layer for a whole router, while the last one can need a capture on every node.

**Layer 1 — Underlay IPv6 reachability.** SRv6 rides natively over IPv6. So any underlay black hole or routing loop breaks SRv6 at once. What must hold:

- IS-IS Level 2 adjacencies are `Up`.
- Point-to-point and Local Area Network (LAN) interfaces carry valid IPv6 addressing and compatible link parameters.
- Edge routers have routes to the host-owned locator prefixes (`fc00:0:10::/48`, `fc00:0:20::/48`), and IS-IS carries those routes to the other routers.
- Every router loopback is reachable from every other router.

**Layer 2 — SRv6 control plane.** On FRRouting (FRR) routers, Zebra owns each locator and hands SIDs from it to the routing daemons. IS-IS then advertises three things per router, each in its own record (RFC 9352):

| What | Where in the router's IS-IS advertisement | RFC 9352 |
|---|---|---|
| "I can process SRv6" | SRv6 Capabilities sub-TLV (type 25) of the Router Capability Type-Length-Value (TLV) 242 | §2 |
| How many SIDs it can handle: Maximum SID Depths (MSDs) | node MSD sub-TLV of the same Router Capability TLV | §4 |
| Its locator and the SIDs inside it | SRv6 Locator TLV 27, plus IPv6 Reachability TLV 236 for routers without SRv6 | §5, §7 |

Every remote router installs the `/48` locator prefix in two places: the FRR Routing Information Base (RIB) and the Linux kernel IPv6 Forwarding Information Base (FIB). It never installs the remote router's individual SIDs. RFC 9352 §5 says those are reached only through the covering locator route.

That's a deliberate saving, with a side effect worth remembering. One summary per router keeps every other table small. But a summary says "that router is this way", not "that router can do this job". To learn what a SID does, ask the router that owns it.

Ways this layer breaks, even with a clean IS-IS neighbor table:

- A route is in FRR's RIB but missing from the kernel FIB. Linux forwards only from the kernel table, so compare `show ipv6 route` with `ip -6 route show`.
- A router has no locator route for a SID's owner, so it drops packets for that SID.
- A segment list is deeper than a router on the path advertises it can handle (its Maximum SID Depths, RFC 9352 §4; see the fold below).
- Two routers are configured with the same locator prefix. The `/48` then leads to whichever one IS-IS prefers, not necessarily the SID's owner.

**Layer 3 — Headend policies and the local SID data plane (RFC 8986).** This is where a design turns into action: one node, the headend, chooses the path, and the nodes on it carry it out. Two kinds of kernel route do the SRv6 work on a Linux node:

- **Headend steering** uses `encap seg6` routes: `mode inline` for native IPv6 `H.Insert`, and `mode encap` or `mode encap.red` for the outer encapsulation of `H.Encaps`.
- **Each waypoint or egress endpoint** needs an `encap seg6local` route in the kernel FIB. It carries an RFC 8986 behavior (`End`, `End.X`, `End.DT4`, `End.DT6`, `End.DT46` or `End.DX4`) and, where the behavior needs one, a next hop or a Virtual Routing and Forwarding (VRF) table. In the behavior names, DT means decapsulation followed by a table lookup, and DX means decapsulation followed by a cross-connect to a fixed next hop.

A Segment Routing Header (SRH) can also arrive addressed to one of the node's own interface addresses, rather than to a `seg6local` SID route. Linux then processes it only if the `seg6_enabled` sysctl allows it. The kernel takes the smaller of `net.ipv6.conf.all.seg6_enabled` and the receiving interface's value, so both must be 1. Otherwise it drops the packet silently (`ipv6_srh_rcv()` in `net/ipv6/exthdrs.c`).

Ways this layer breaks:

- `seg6_enabled` is 0 on the node or on the receiving interface.
- The headend has no `encap seg6` route for the destination, so the packet is never steered into SRv6.
- An endpoint has no `seg6local` route for the SID it should own.
- The headend's segment list names a SID that no node owns, or lists the segments in the wrong order.
- A `seg6local` route's behavior, next hop or table doesn't match what the design expects of that SID. For example, `End.DX4` sends the inner packet to one fixed IPv4 next hop (RFC 8986 §4.5), so a wrong next hop delivers it to the wrong neighbor.

**Layer 4 — Packet and link mechanics (RFC 8754, RFC 8200, RFC 8201).** Transit routers ignore the SRH. They route strictly by Longest-Prefix Match (LPM) on the active IPv6 destination address. Endpoint nodes inspect two fields:

- `Segments Left` (`SL`);
- the inner `Next Header`: `58` for Internet Control Message Protocol for IPv6 (ICMPv6), `41` for IPv6-in-IPv6, `4` for IPv4-in-IPv6.

They drop the packet when `SL` or `Next Header` contradicts the local SID's behavior.

Encapsulation also adds bytes. The outer IPv6 header (40 bytes) plus an SRH (`8 + 16 × N` bytes) make every frame bigger on the wire, so link Maximum Transmission Unit (MTU) limits matter. IPv6 routers never fragment packets in flight (RFC 8200 §4.5). So a node that can't send the encapsulated packet on its next link drops it, and returns an ICMPv6 Packet Too Big (Type 2) error. That interacts with IPv4 Don't Fragment (`DF`) packets and with Path MTU Discovery (PMTUD), RFC 8201.

Ways this layer breaks:

- A packet reaches a decapsulating SID with `Segments Left` above 0. The behavior requires 0, so the packet is dropped (RFC 8986 §4.7 for `End.DT4`).
- A filter meant for the domain border, which drops outside packets aimed at SIDs inside the domain (RFC 8754 §5.1), is applied on an internal link.
- A long path uses up the outer Hop Limit. A router then discards the packet (RFC 8200 §3) and answers with ICMPv6 Time Exceeded (RFC 4443 §3.3).
- Some link on the path has an MTU too small for the encapsulated packet.
- ICMPv6 Packet Too Big messages are filtered on the way back, so the sender never learns the path MTU (RFC 4890 §4.3.1 says they must not be dropped).

### What silence does and doesn't tell you

When a ping gets no answer, it's tempting to conclude "nothing sent an error, so nobody dropped it". That's not safe with SRv6, for three reasons:

- **Errors go to the outer source.** A router that discards an encapsulated packet reports to the address in the outer header, the headend. The application behind the headend hears something only if the headend passes it on. RFC 2473 §8 describes how a tunnel's entry node should do that.
- **The standard and the software can differ.** RFC 8986 asks for an ICMPv6 Parameter Problem in several cases. The Linux code for a local SID (version 6.8, read and not tested) just discards a packet it can't process.
- **Counters may be off.** RFC 8986 §6 recommends packet and byte counters for every local SID, counting only packets processed successfully. On Linux they exist only if the route was created with the count option, according to the ip-route manual.

**Can you ping a SID?** The operations standard for SRv6, RFC 9259 from June 2022, says a ping to a SID can show that it's reachable and present on its node, provided the node allows it. It adds a limit: for some behaviors, the ping doesn't exercise the job the SID really does ([RFC 9259 §2.2](https://www.rfc-editor.org/rfc/rfc9259.html#section-2.2)).

On Linux, the manual says a plain End action accepts only packets with Segments Left above zero and drops the rest. So an unanswered ping to such a SID is normal there and proves nothing. Read the node's own tables instead.

### Systematic bisection and reading diagnostic output

**Bisect with captures.** When a ping fails across a multi-hop SRv6 path, cut the path in half with live captures (`tcpdump -ni any`). Linux prints `In` and `Out` next to each interface name. So watching a single node proves three things at once:

- whether the packet arrived;
- whether its outer destination address and `segleft` were rewritten as expected;
- whether it left toward the next hop.

Start in the middle and not at one end. Each capture then rules out about half of the remaining nodes. Remember the return path as well: it has its own policy and its own nodes, so first find out which direction fails. If requests arrive at the far end and replies don't come back, everything on the forward path is already cleared.

**Then read that node's tables.** Once you find the node where packets enter and never leave, compare its control-plane state with its Linux kernel FIB and interface properties. These commands help:

| Command | Where | What healthy state shows |
|---|---|---|
| `show isis neighbor` | FRR router | Every core neighbor in state `Up` |
| `show isis segment-routing srv6 node` | FRR router | One row per router whose IS-IS Link State Protocol Data Unit (LSP) carries a Router Capability TLV (242), where the SRv6 capability and MSDs live: System ID, algorithm, and four MSDs (`SRH Max SL`, `SRH Max End Pop`, `SRH Max H.encaps`, `SRH Max End D`) |
| `show ipv6 route isis` | FRR router | `/48` locator routes for every remote core router (`fc00:0:<i>::/48`) |
| `show segment-routing srv6 sid` | FRR router | Local SIDs, their RFC 8986 `Behavior`, `Context`, and `Locator` |
| `ip -6 route show` | Router or host shell | Remote `/48` locators plus local `encap seg6local` and `encap seg6` entries |
| `nf-srv6 show` | Linux gateway host | Active `seg6` headend policies and `seg6local` endpoint actions |
| `sysctl net.ipv6.conf.all.seg6_enabled` | Router or host shell | `= 1` where a node must process an SRH sent to its own address (check the receiving interface too) |
| `tcpdump -ni any ip6 proto 43` | Router or host shell | `In` and `Out` SRH packets showing `DA`, `segleft`, `last-entry`, and inner header |

<details class="deeper"><summary>Going deeper: what the four SRv6 MSD columns mean</summary>

An MSD is a promise about how much SRv6 work a router can do on one packet. With it, a headend can avoid building a segment list the path can't process. RFC 9352 §4 defines four, and `show isis segment-routing srv6 node` prints one column for each:

| Column | RFC 9352 name (MSD type) | Meaning | If 0 or not advertised |
|---|---|---|---|
| `SRH Max SL` | Maximum Segments Left (41) | the largest `Segments Left` it accepts before running a SID's behavior | 0 |
| `SRH Max End Pop` | Maximum End Pop (42) | how many SIDs it can have in an SRH and still remove it (the Penultimate Segment Pop (PSP) or Ultimate Segment Pop (USP) flavors) | it cannot pop the SRH |
| `SRH Max H.encaps` | Maximum H.Encaps (44) | how many SIDs it can push as a headend | it can only use one-SID policies, with no SRH |
| `SRH Max End D` | Maximum End D (45) | how many SIDs an SRH may hold when it decapsulates (`End.DT4`, `End.DX4` …) | it cannot decapsulate a packet that has an SRH |

FRR 10.4 advertises 3, 3, 2 and 5 by default (`isisd/isis_srv6.h`).

</details>

<details class="deeper"><summary>Going deeper: reading an SRH in tcpdump</summary>

The SRH has an 8-byte fixed part followed by 16 bytes per segment (RFC 8754 §2). Its fields, in order: `Next Header` (what follows the SRH: 4 for IPv4, 41 for IPv6, 58 for ICMPv6), `Hdr Ext Len`, `Routing Type` (4), `Segments Left`, `Last Entry`, `Flags`, `Tag`, then `Segment List[0]` … `[n]`. The list is stored in reverse: `[0]` is the **last** segment of the path. `Segments Left` is the index of the next one to visit.

`tcpdump` prints these as `type=4`, `segleft=`, `last-entry=`, `tag=` and one `[i]address` per entry (`print-rt6.c`). Three readings settle most questions:

- **At a transit router**, the destination address and `segleft` are the same on `In` and `Out`: transit nodes never touch the SRH (RFC 8754 §4.2).
- **At a segment endpoint running `End`**, `segleft` goes down by one on the way `Out`, and the new destination address equals `[segleft]`.
- **At the final SID**, `segleft` must be 0. A decapsulating behavior then removes the outer header, so on the egress interface you see the inner packet with no IPv6 wrapper at all.

</details>

## Part 1 — A methodical SRv6 troubleshooting workflow

### How to divide an SRv6 outage into layers

Test the four layers from the bottom up so you isolate the exact node and table before changing any configuration:

```mermaid
flowchart TD
  L1["1. Underlay IPv6 IGP<br/>Are IS-IS adjacencies and loopbacks up?"] --> L2["2. SRv6 Control Plane<br/>Are locators advertised in IS-IS and installed in FIB?"]
  L2 --> L3["3. Local SID Data Plane<br/>Does each node program the right seg6local action?"]
  L3 --> L4["4. Packet & Link Mechanics<br/>Do SRH fields, encapsulation, and link limits match?"]
```

Compare what enters a node (`ethX In` in `tcpdump`) with what leaves it (`ethY Out`). A packet that enters a router or host and never leaves pinpoints the node where forwarding stopped. Then check that node's routing table, `seg6local` entries, sysctls and interface parameters.

**Predict:** Suppose every IS-IS adjacency across `r1`–`r4` is `Up`, yet steered SRv6 traffic disappears somewhere in the core. Which layer in the workflow above would you check first, and which command separates a control-plane advertisement failure from a data-plane forwarding failure?

```show
title: The four layers on the return path through r2
text: Step through one IPv4 reply from app2 crossing the core via r2, and which view shows each layer. Simulated.
tables:
  "Triage by layer":
    columns: [layer, healthy sign, where to look]
    rows: []
  "r4: IS-IS IPv6 routes (excerpt)":
    columns: [prefix, next hop]
    rows: []
simulate:
  - caption: "Layer 1, underlay. IS-IS Hellos keep every core adjacency Up, here r1–r2 and r2–r4. Up adjacencies and pingable loopbacks prove only this layer."
    send:
      - {path: [r2, r1], label: IS-IS Hello, color: "#1c7ed6"}
      - {path: [r2, r4], label: IS-IS Hello, color: "#1c7ed6", at: 0.3}
    tables:
      "Triage by layer": {set: [["1 · underlay", "neighbors Up, loopbacks reachable", "show isis neighbor"]]}
  - caption: "Layer 2, SRv6 control plane. r2's LSP carries its SRv6 capability and its locator fc00:0:2::/48 with the End SID fc00:0:2:: (RFC 9352). r1 and r4 install the /48, not the SID itself: the locator route is how every router reaches r2's SIDs."
    send:
      - path: [r2, r4]
        label: r2's LSP
        color: "#2b8a3e"
        pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0002.00-00, Router cap: SRv6 (sub-TLV 25), SRv6 Locator: fc00:0:2::/48, End SID: "fc00:0:2::"}
      - {path: [r2, r1], label: r2's LSP, color: "#2b8a3e", at: 0.3}
    tables:
      "r4: IS-IS IPv6 routes (excerpt)": {set: [[fc00:0:2::/48, r2]]}
      "Triage by layer": {set: [["2 · SRv6 control plane", "a /48 locator route per remote router", "show isis segment-routing srv6 node, show ipv6 route isis"]]}
  - caption: "Layer 3, headend. h2's policy for 192.168.1.0/24 wraps app2's IPv4 reply in an outer IPv6 header and an SRH listing fc00:0:2:: then fc00:0:10::d4. r4 is transit: it routes on the destination address by its fc00:0:2::/48 route and leaves the SRH alone."
    send:
      - {path: [app2, h2], label: IPv4 reply, color: "#c2255c"}
      - path: [h2, r4, r2]
        label: IPv6 + SRH
        color: "#c2255c"
        at: 0.8
        pdu: {proto: IPv6 + SRH, Destination IP: "fc00:0:2::", Next Header: 43 (Routing), Segments Left: 1, SRH Next Hdr: 4 (IPv4)}
    tables:
      "Triage by layer": {set: [["3 · headend & local SIDs", "a policy at the headend, a seg6local route per SID", "nf-srv6 show, ip -6 route show"]]}
  - caption: "Layer 4, packet mechanics. fc00:0:2:: is r2's End SID, so r2 lowers Segments Left to 0 and writes the next segment into the destination address. h1 owns the final SID and hands the inner IPv4 packet to app1. To find where a packet stops, capture In and Out at each node and compare the destination address and segleft."
    send:
      - path: [r2, r1, h1]
        label: IPv6 + SRH
        color: "#c2255c"
        pdu: {proto: IPv6 + SRH, Destination IP: "fc00:0:10::d4", Next Header: 43 (Routing), Segments Left: 0, SRH Next Hdr: 4 (IPv4)}
        new: [Destination IP, Segments Left]
      - {path: [h1, app1], label: IPv4 reply, color: "#c2255c", at: 1.6}
    tables:
      "Triage by layer": {set: [["4 · packet & link", "DA and segleft change only at endpoints", "tcpdump -ni any ip6 proto 43"]]}
```

```show
title: "The four layers as an order of checks"
text: Step through the layers from the bottom up, one check each. Run them on every node along the path, not only at the ends.
simplifies: "The method only: which layer, in which order, with which command (the table in the card above). No output is shown."
scene:
  type: lanes
  from: "srv6-troubleshooting, the four-layer workflow in Part 1 (commands only, no output)"
  lanes: [{igp: "1 underlay"}, {ctl: "2 locators"}, {sid: "3 SIDs, policies"}, {pkt: "4 packets, links"}]
  slots: [{a: "first"}, {b: "then"}, {c: "then"}, {d: "last"}]
  items:
    - {id: i1, lane: igp, at: a, text: "neighbors, loopbacks", hidden: true}
    - {id: i2, lane: ctl, at: b, text: "a /48 per remote router", hidden: true}
    - {id: i3, lane: sid, at: c, text: "policy, seg6local routes", hidden: true}
    - {id: i4, lane: pkt, at: d, text: "In vs Out per node", hidden: true}
simulate:
  - caption: "Layer 1, the IPv6 underlay: IS-IS neighbors up and loopbacks reachable. Command: show isis neighbor. This proves only this layer."
    pins: {now: a}
    add: [i1]
  - caption: "Layer 2, the SRv6 control plane: every router advertises its locator, and every other router installs it as a /48 route. Commands: show isis segment-routing srv6 node, show ipv6 route isis."
    pins: {now: b}
    add: [i2]
  - caption: "Layer 3, the headends and local SIDs: a policy at the headend, and a seg6local route for each SID on the router that owns it. Commands: nf-srv6 show, ip -6 route show."
    pins: {now: c}
    add: [i3]
  - caption: "Layer 4, the packets and the links: capture In and Out at each node and compare the destination address and segleft. Command: tcpdump -ni any ip6 proto 43. A packet that goes in and never comes out marks the node to look at."
    pins: {now: d}
    add: [i4]
```

## Part 2 — Ticket 1: host-to-host IPv6 black hole

### Symptom

Click **Ticket 1 test: ping h1 → h2 (IPv6)** in **Tests**, or run:

```bash on:h1
ping -6 -c3 -W1 2001:db8:2::10
```

All packets time out, even though `h1` can ping its gateway `2001:db8:1::1` and all IS-IS adjacencies across `r1`–`r4` are `Up`.

```show
title: Tracing Ticket 1 across the south path
text: Use Capture or tcpdump hop by hop along h1 → r1 → r3 → r4 → h2 to locate the exact node where packets stop.
simulate:
  - {from: h1, to: r1, label: "ICMPv6 via SRv6 policy", at: 0, color: "#e8590c"}
  - {path: [r1, r3, r4, h2], label: "Capture In / Out at each hop", at: 0.9, color: "#1c7ed6"}
```

**Predict:** Before checking the routers, list two distinct reasons a packet carrying an SRH targeting `fc00:0:3::` might never reach `h2` even when plain IS-IS adjacencies are `Up`.

**Task 1.** Investigate the core routers and host policies to find why `h1` cannot reach `h2` (`2001:db8:2::10`) over the south SRv6 path, and fix the underlying fault without removing the south steering policy on `h1` or `h2`.

When a capture shows where the packets stop, compare that node's SRv6 control-plane and routing tables with what the design says it should have. On an FRR router, for example `r1`, the first router on the path:

```on:r1
show isis segment-routing srv6 node
show ipv6 route isis
```

```vendors
ios-xr:
  cmd: |
    show isis segment-routing srv6
    show route ipv6 isis
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
junos:
  cmd: show isis database extensive
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-isis-database.html
sros:
  cmd: show router isis segment-routing-v6 locator
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1235-srv6-for-vprn-md-cli.html
eos:
  cmd: show isis database detail
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Once fixed, confirm both the ping and the south path (`2001:db8:0:4::1` at hop 3). IS-IS has to advertise the change and run Shortest Path First (SPF) again first. If the ping still fails right after your fix, give it up to a minute (15–45 s was seen in testing) before you look further.

```bash on:h1
ping -6 -c3 -W1 2001:db8:2::10
traceroute -6 -n -I -m 6 -q1 -w1 2001:db8:2::10
```

**What happened:** Record the root cause in your own words: where did the packets stop, what did that node's tables show compared with the design, why did IS-IS adjacencies stay `Up` anyway, and what changed in the control plane and kernel FIB after your fix?

## Part 3 — Ticket 2: IPv4 application traffic fails across the core

### Symptom

After resolving Ticket 1, click **Ticket 2 test: ping app1 → app2 (small IPv4)** in **Tests**, or run:

```bash on:app1
ping -c3 -W1 192.168.2.10
```

Small IPv4 pings between `app1` and `app2` fail with 100% packet loss, even though `app1` can ping `h1` (`192.168.1.1`) and `app2` can ping `h2` (`192.168.2.1`).

```show
title: Tracing Ticket 2 across the IPv4-over-SRv6 path
text: "Follow the packet hop by hop: h1 encapsulates IPv4 in SRv6, r3 transits on the outer IPv6 header, and h2 decapsulates toward app2."
simulate:
  - {from: app1, to: h1, label: "IPv4 echo request", at: 0, color: "#1c7ed6"}
  - {path: [h1, r1, r3, r4, h2], label: "Outer IPv6 + SRH: capture In / Out at each node", at: 0.7, color: "#e8590c"}
```

**Predict:** If you capture at each node on the path while `app1` pings `192.168.2.10`, how does the last place you see the packet, and what its headers look like there, tell you which node and which of its tables to inspect next?

**Task 2.** Trace the IPv4-over-SRv6 packet from `app1` through `h1`, `r3`, and `h2` to identify why `app1` cannot reach `app2` (`192.168.2.10`), and apply the fix.

Inspect the SRv6 policies and local SIDs on both gateway hosts:

```bash on:h1
nf-srv6 show
```

```bash on:h2
nf-srv6 show
```

Once fixed, verify from `app1`:

```bash on:app1
ping -c3 -W1 192.168.2.10
```

**What happened:** Record the root cause in your own words: which node dropped the packet, what that node's SRv6 state looked like compared with the design, how RFC 8986's endpoint behaviors explain the drop, and why an IPv6-only core router (`r3`) saw no error at all.

## Part 4 — Ticket 3: large application packets vanish

### Symptom

Small IPv4 pings now pass cleanly between `app1` and `app2`. But full-size 1500-byte IPv4 packets with the DF flag set fail completely. Click **Ticket 3 test: ping app1 → app2 (1472-byte DF IPv4)** in **Tests**, or run:

```bash on:app1
ping -M do -s 1472 -c3 -W1 192.168.2.10
```

Notice that smaller payloads (for example, `-s 1300`) succeed while `-s 1472` fails.

```mermaid
block-beta
  columns 4
  O["Outer IPv6<br/>header"]:1 S["SRH<br/>(2 SIDs)"]:1 I["Inner IPv4<br/>header"]:1 P["ICMP<br/>payload"]:1
```

**Predict:** Small pings pass and `-s 1472` fails. Binary-search the largest DF payload that still passes (`ping -M do -s <size>`). What does that size, together with the headers in the figure above, tell you about where and what to check next?

**Task 3.** Use size tests and packet captures along the `app1 → h1 → r1 → r3 → r4 → h2 → app2` path to find why full-size 1500-byte DF IPv4 packets drop, and resolve the fault so `ping -M do -s 1472 -c3 -W1 192.168.2.10` succeeds with 0% loss.

Once fixed, verify from `app1`:

```bash on:app1
ping -M do -s 1472 -c3 -W1 192.168.2.10
```

**What happened:** Record the root cause in your own words: the largest size that crossed, how it relates to the headers SRv6 adds to a full-size IPv4 packet, why small pings masked this fault completely, and which ways of fixing it you would consider in a production network.

```show
title: What a full-size DF packet becomes on the forward path
text: Step through the byte count of one 1500-byte IPv4 packet as it crosses the core, and how to find where a large packet stops. Simulated.
tables:
  "Bytes per packet":
    columns: [part, bytes]
    rows: []
simulate:
  - caption: "app1 sends a 1500-byte IPv4 packet with Don't Fragment (DF) set: 1472 bytes of ICMP data, an 8-byte ICMP header and a 20-byte IPv4 header."
    send:
      - path: [app1, h1]
        label: "IPv4, 1500 B, DF"
        color: "#e8590c"
        pdu: {proto: IPv4 ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Total length: 1500, DF: set}
    tables:
      "Bytes per packet": {set: [[inner IPv4 packet, "1500"]]}
  - caption: "h1 is the headend. Its policy for 192.168.2.0/24 adds an outer IPv6 header (40 bytes) and an SRH with two segments (8 + 16 × 2 = 40 bytes, RFC 8754 §2)."
    send:
      - path: [h1, r1]
        label: IPv6 + SRH
        color: "#e8590c"
        pdu: {proto: IPv6 + SRH, Destination IP: "fc00:0:3::", Payload length: 1540, Next Header: 43 (Routing), Segments Left: 1, SRH Next Hdr: 4 (IPv4)}
    tables:
      "Bytes per packet": {set: [[outer IPv6 header, "40"], [SRH (2 segments), "40"], [IPv6 packet on the core, "1580"]]}
  - caption: "r1 and r4 forward on the outer destination address; r3, the first segment, runs End and rewrites it to fc00:0:20::d4. No IPv6 router fragments a packet in flight (RFC 8200 §4.5), so each hop either sends the whole packet on or drops it."
    send:
      - {path: [r1, r3, r4, h2], label: IPv6 + SRH, color: "#e8590c"}
  - caption: "h2 removes the outer header and SRH and hands the original 1500-byte IPv4 packet to app2. To find where a large packet stops, ping with DF just above the largest size that passes and capture at each node: the last node where it shows In with no matching Out is where to read interface parameters and counters."
    send:
      - {path: [h2, app2], label: "IPv4, 1500 B", color: "#e8590c"}
```

## Implementation notes

- Always cross-check FRR's control-plane tables (`show isis segment-routing srv6 node`, `show segment-routing srv6 sid`) against the Linux kernel FIB (`ip -6 route show`), because Linux forwards strictly from the kernel table.
- In `tcpdump -ni any`, Linux prints `In` and `Out` alongside the interface name, letting you verify both ingress reception and egress rewrite in a single capture.
- `nf-srv6 show` summarizes both `encap seg6` headend policies (IPv4 and IPv6) and `encap seg6local` endpoint actions installed in the Linux kernel.

## Summary

- An SRv6 failure can sit inside one node while every link, adjacency and loopback looks healthy, because a router in the middle keeps no state for the path that could go red.
- The packet carries its own evidence. The segment list says where it was meant to go, and Segments Left says how far it got.
- SRv6 forwarding depends on four layers: the IPv6 underlay, the SRv6 control plane, the headend policies and local SIDs, and the packets and links. Check them in that order, because each one uses the one below it.
- Cut the path in half with captures. A packet that enters a node and never leaves marks the node to look at.
- Work out first which direction fails, because the return path has its own policy and its own nodes.
- Then compare that node's tables with the design. Linux forwards only from the kernel table, so read the kernel's routes as well as FRR's.
- Silence proves little. Errors go to the outer source, and Linux may drop a packet without sending one.
- Faults like these leave every adjacency Up, so the evidence has to come from the nodes themselves. After a fix, repeat the test that failed.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay | the plain IPv6 network that SRv6 rides on; the first layer to check | Why SRv6 faults often leave every link and adjacency Up |
| Locator route | the prefix every other router installs to reach a router's SIDs | Why SRv6 faults often leave every link and adjacency Up |
| Headend | the node that chooses the path and steers packets into it | Why SRv6 faults often leave every link and adjacency Up |
| Local SID route | the kernel route that gives a SID its behavior on the node that owns it | Why SRv6 faults often leave every link and adjacency Up |
| Forwarding Information Base (FIB) | the kernel's table, the only one Linux forwards from | Why SRv6 faults often leave every link and adjacency Up |
| Segments Left | the index of the next segment to visit; it changes only at a segment endpoint | Systematic bisection and reading diagnostic output |
| Bisection | capturing in the middle of the path, so that each capture rules out about half of the remaining nodes | Systematic bisection and reading diagnostic output |
| Maximum SID Depth (MSD) | a router's advertised limit on the SRv6 work it can do on one packet | Systematic bisection and reading diagnostic output |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-troubleshooting
```

## Further consideration

1. **Silent black holes in SRv6:** Why did all three faults in this lab leave every IS-IS adjacency `Up` and every physical link `UP`? What proactive telemetry or synthetic probes would catch such failures before customers open tickets, for example Bidirectional Forwarding Detection (BFD) or Seamless BFD over SRv6 policies?
2. **Validating SID state in automation:** How can Yet Another Next Generation (YANG) models, gRPC Network Management Interface (gNMI) state validation, or automated audits of the SID behaviors in Border Gateway Protocol (BGP) and IS-IS prevent SRv6 configuration drift in production?
3. **MTU engineering for SRv6:** A carrier backbone supports jumbo frames everywhere except one legacy 1500-byte peering link. What are the operational pros and cons of each option: (a) lowering the customer Maximum Segment Size (MSS) with Transmission Control Protocol (TCP) MSS clamping, (b) relying on PMTUD (RFC 8201), or (c) adopting SRv6 micro-SIDs (`srv6-usid`) to shrink header overhead?
4. **Control plane vs data plane drift:** Suppose `show segment-routing srv6 sid` in FRR shows a local SID, but `ip -6 route show` in Linux does not. What failure modes cause this drift between Zebra and the kernel? Why should an engineer always check both the control plane and the kernel FIB during an outage?

## Reference

- [RFC 8200 §3, §4.5](https://www.rfc-editor.org/rfc/rfc8200.html#section-4.5): Hop Limit; IPv6 fragmentation rules
- [RFC 8201](https://www.rfc-editor.org/rfc/rfc8201.html): Path MTU Discovery for IPv6
- [RFC 8986 §4, §4.5, §4.7](https://www.rfc-editor.org/rfc/rfc8986.html#section-4): SRv6 endpoint behaviors and inner-protocol matching; `End.DX4` (fixed IPv4 next hop); `End.DT4` (Segments Left must be 0)
- [RFC 8754 §2, §4.2, §4.3, §5.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-2): SRH fields; transit nodes don't process the SRH; SRH processing and drop conditions; filtering SRH packets at the domain border
- [RFC 4443 §3.2, §3.3](https://www.rfc-editor.org/rfc/rfc4443.html#section-3.2): ICMPv6 Packet Too Big (Type 2) and Time Exceeded (Type 3)
- [RFC 4890 §4.3.1](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.3.1): ICMPv6 Packet Too Big messages must not be dropped by filters
- [RFC 9352 §2, §4, §5, §7](https://www.rfc-editor.org/rfc/rfc9352.html#section-7): IS-IS SRv6 Capabilities sub-TLV, SRv6 MSD types, locator reachability rules, Locator TLV
- [FRR 10.4 source, `isisd/isis_srv6.c` and `isisd/isis_srv6.h`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_srv6.c): `show isis segment-routing srv6 node` columns and default MSD values
- [Linux `net/ipv6/exthdrs.c`](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/exthdrs.c) and [seg6 sysctl documentation](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6_enabled` (all and per-interface)
- [RFC 8402 §1](https://www.rfc-editor.org/rfc/rfc8402.html#section-1): per-flow state only at the ingress node
- [RFC 2473 §8](https://www.rfc-editor.org/rfc/rfc2473.html#section-8): how a tunnel's entry node reports tunnel errors to the original sender
- [RFC 8986 §6](https://www.rfc-editor.org/rfc/rfc8986.html#section-6): counters per local SID
- [RFC 9259 §2.2](https://www.rfc-editor.org/rfc/rfc9259.html#section-2.2): Operations, Administration, and Maintenance (OAM) in SRv6: ping and traceroute to a SID, and what they don't test
- [Linux net/ipv6/seg6_local.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c) and [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): local SID actions, what they drop, and the count option
- [tcpdump `print-rt6.c`](https://github.com/the-tcpdump-group/tcpdump/blob/master/print-rt6.c): how tcpdump prints Routing Header fields
- [FRRouting 10.4 SRv6 Documentation](https://docs.frrouting.org/en/latest/zebra.html#srv6): SRv6 locator and SID diagnostics
