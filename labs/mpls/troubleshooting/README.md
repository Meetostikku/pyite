# MPLS troubleshooting

## Introduction

**What this lab is.** A troubleshooting lab: a working Multiprotocol Label Switching (MPLS) network, a Layer 3 Virtual Private Network (L3VPN) service on top of it, and a queue of trouble tickets with no causes given. The skill it trains is the one an on-call engineer needs most, working out which part of a layered system has stopped doing its job, with evidence rather than guesses.

**Where it came from.** MPLS and its labels are the story of `mpls-primer`, the Label Distribution Protocol (LDP) that of `mpls-reading-mpls-and-ldp`, and the Border Gateway Protocol (BGP)/MPLS L3VPN design that of `mpls-reading-l3vpn-architecture`. That design splits the knowledge between routers on purpose, so that no router holds the routes of every customer. The Concepts section below explains what that split means for the person troubleshooting, and the reading `mpls-reading-vpn-topologies-and-ops` teaches the layer-by-layer method used here.

**Where this lab fits.** This is the MPLS module's troubleshooting lab for the core and the L3VPN, after the `mpls-ldp`, `mpls-l3vpn` and `mpls-l3vpn-topologies` series; the last of those is `mpls-l3vpn-topologies-extranet-overlap`. The inter-AS labs follow, starting with `mpls-inter-as-option-a`, and `mpls-services-troubleshooting` comes near the end of the module.

## Before you start

Finish `mpls-l3vpn-topologies-extranet-overlap`. You should be comfortable with these, all on FRRouting (FRR):

- Intermediate System to Intermediate System (IS-IS) and the Label Distribution Protocol (LDP);
- Multiprotocol Border Gateway Protocol (MP-BGP) with VPN-IPv4 (VPNv4) routes;
- Linux Virtual Routing and Forwarding (VRF) tables and Route Targets (RTs);
- two-label Multiprotocol Label Switching (MPLS) forwarding.

## Scenario

You are the on-call service-provider engineer for **Autonomous System (AS) 65000**. Its MPLS core is a diamond with two paths: `pe1 — p1 — pe2` in the north is the primary, and `pe1 — p2 — pe2` in the south is the backup. The core carries two isolated Layer 3 Virtual Private Network (L3VPN) tenants: **Customer A** (`vrf cust-a`: `h1` ↔ `h2`) and **Customer B** (`vrf cust-b`: `h3` ↔ `h4`).

By design, the north path through the core Label Switching Router (LSR) **p1** has IS-IS metric `10` per link, a total Provider Edge (PE) to PE metric of `30`. The south backup path through **p2** has metric `30` per link, a total of `70`.

After a maintenance window, four separate trouble tickets landed in your queue:

1. **Ticket 1 (Core routing):** Telemetry shows PE-to-PE core traffic is riding the backup south path (`p2`) instead of the primary north path (`p1`). Restore normal primary routing across `pe1–p1–pe2` while keeping all configured core protection features enabled.
2. **Ticket 2 (Customer A outage):** `h1` (`192.168.1.10`) cannot reach `h2` (`192.168.2.10`). Restore end-to-end connectivity for VRF `cust-a`.
3. **Ticket 3 (Customer B outage):** `h3` (`192.168.11.10`) cannot reach `h4` (`192.168.12.10`). Restore end-to-end connectivity for VRF `cust-b`.
4. **Ticket 4 (Customer B Transmission Control Protocol (TCP) stalls):** Once basic connectivity is restored, bulk TCP transfers (`iperf3`) between `h3` and `h4` connect and then stall. Customer A (`h1 ↔ h2`) completes transfers cleanly. Restore reliable bulk TCP transfers between `h3` and `h4`. Don't change the core transit routers' hardware link parameters: the `p1` and `p2` physical links cannot be re-provisioned.

As in a real incident or an expert practical exam, **no root causes are given**. Work layer by layer: underlay first, then the overlay control plane, then the data plane.

| Node | Role | Loopback (`lo`) | Interfaces |
|------|------|-----------------|------------|
| h1 | Customer A Site 1 | — | `eth1` 192.168.1.10/24 → pe1 (`cust-a`) |
| h3 | Customer B Site 1 | — | `eth1` 192.168.11.10/24 → pe1 (`cust-b`) |
| pe1 | Provider Edge 1 (AS 65000) | 10.255.0.1/32 | `eth1` 10.0.1.0/31 → p1, `eth2` 10.0.3.0/31 → p2, `eth3` 192.168.1.1/24 (`cust-a`), `eth4` 192.168.11.1/24 (`cust-b`) |
| p1 | Primary Core LSR (North) | 10.255.0.2/32 | `eth1` 10.0.1.1/31 → pe1, `eth2` 10.0.2.0/31 → pe2 |
| p2 | Backup Core LSR (South) | 10.255.0.3/32 | `eth1` 10.0.3.1/31 → pe1, `eth2` 10.0.4.0/31 → pe2 |
| pe2 | Provider Edge 2 (AS 65000) | 10.255.0.4/32 | `eth1` 10.0.2.1/31 → p1, `eth2` 10.0.4.1/31 → p2, `eth3` 192.168.2.1/24 (`cust-a`), `eth4` 192.168.12.1/24 (`cust-b`) |
| h2 | Customer A Site 2 | — | `eth1` 192.168.2.10/24 → pe2 (`cust-a`) |
| h4 | Customer B Site 2 | — | `eth1` 192.168.12.10/24 → pe2 (`cust-b`) |

Connect with `labctl connect mpls-troubleshooting pe1`, or click any node in the topology.

## Concepts for this lab

For a refresher before you start, read `mpls-reading-vpn-topologies-and-ops`, and `mpls-reading-mpls-and-ldp` for LDP. This section reviews the protocols, the rules they must keep, and the layer-by-layer method you will use on all four tickets.

### The three layers of an MPLS L3VPN

**The plain idea.** A customer packet crosses the provider network only if three layers all work. The bottom layer finds paths between the PEs. The middle layer tells each PE which customer routes the other PE has. The top layer, the data plane, moves the labeled packet. Each layer relies on the one below, so check them from the bottom up. And always check **both directions** (`pe1 → pe2` and `pe2 → pe1`): a ping needs both.

**Why it is built in layers.** If every core router had to know every customer's routes, the number of sites the network could support would be limited by what one router can hold ([Request for Comments (RFC) 4364 §1.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.5)). So the design splits the knowledge. Core routers need only routes to the PEs and the Autonomous System Border Routers (ASBRs), and each PE holds routes only for the VPNs attached to it ([RFC 4364 §15](https://www.rfc-editor.org/rfc/rfc4364.html#section-15)).

The cost lands on the person troubleshooting (this paragraph is the lesson's own reasoning, not the RFC's). No single router sees the whole path, and each layer does its own job without checking the others. BGP doesn't test whether a labeled packet gets through, and a core router can't tell you which customer a packet belongs to. So a healthy answer from one layer is evidence about that layer only. The three layers, each with the question it answers:

1. **Underlay (Interior Gateway Protocol (IGP) and LDP).** IS-IS computes the shortest path between the PEs' `/32` loopbacks. A PE-to-PE IS-IS metric is the sum of the transit link metrics **plus** the remote PE's passive loopback metric (`10`). So two metric-`10` links give a total of `30`, and two metric-`30` links give `70`. LDP (`label local allocate host-routes`, `ordered-control`) attaches transport labels to those `/32` loopbacks.
2. **Overlay control plane (MP-BGP VPNv4 and VRF policy).** The PEs exchange 12-byte VPN-IPv4 routes (`RD:IPv4`) over MP-BGP, Address Family Identifier (AFI) 1 and Subsequent Address Family Identifier (SAFI) 128. Each route carries **Route Target** Extended Communities (RFC 4364 §4.3) and a 20-bit VPN service label of 16 or more (RFC 3032 §2.1, RFC 8277 §2). Export policy runs on the PE that originates a route. Import policy runs separately, on the PE that receives it.
3. **Data plane (Label Forwarding Information Base (LFIB), two-label stack, Maximum Transmission Unit (MTU)).** The ingress PE pushes two labels: `[outer LDP label (S=0) | inner VPN label (S=1)]`. Core LSRs swap the outer label, or pop it (Penultimate Hop Popping (PHP)). The egress PE pops the inner VPN label, using an inbound LFIB entry bound directly to the target VRF device (`dev <vrf> proto bgp`).

### LDP–IGP Synchronization (RFC 5443)

**The problem.** IS-IS can converge faster than LDP. A link whose IS-IS adjacency is `Up` before its LDP session is operational and synchronized would attract MPLS transit traffic, and silently blackhole it.

**The fix.** **LDP–IGP Synchronization** (RFC 5443 §2–§3). Whenever LDP is not synchronized on an IS-IS interface, IS-IS advertises that link with the **maximum wide metric `16,777,214` (`0xFFFFFE`)** (RFC 5305 §3). Transit traffic then takes any healthy backup path until LDP reaches `Operational` and has exchanged bindings.

The RFC's starting point was that LDP isn't a routing protocol: it follows the IGP's paths and has no way to steer traffic elsewhere ([RFC 5443 §1](https://www.rfc-editor.org/rfc/rfc5443.html#section-1)). So the RFC lets the protocol that *can* steer do it. RFC 5443 is by Markus Jork, Alia Atlas and Luyuan Fang (March 2009).

**Why the maximum metric, and not removing the link?** The link still works for plain Internet Protocol (IP) traffic, and it may be the last one left. The value is one below the largest the field can hold, because a link advertised at 16,777,215 (all ones) is left out of the normal path calculation ([RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305.html#section-3)). At one less, the link stays in the topology as a last resort ([RFC 5443 §2](https://www.rfc-editor.org/rfc/rfc5443.html#section-2)). The trade-off is that plain IP traffic also takes the longer path while LDP is not ready.

**How long to wait.** The RFC defines no default for the wait, and suggests a configurable hold-down timer as one simple approach ([RFC 5443 §2](https://www.rfc-editor.org/rfc/rfc5443.html#section-2)). In FRR the holddown timer defaults to `0`, which means: wait as long as it takes for sync.

### MPLS encapsulation overhead and blackholes

Each MPLS label is a 32-bit shim header, so it adds **4 bytes** on the wire (RFC 3032 §2.1). A two-label L3VPN stack adds **8 bytes** on PE–P links. A 1,500-byte customer Internet Protocol version 4 (IPv4) packet becomes **1,508 bytes** on the core wire.

What if an encapsulated frame is bigger than a transit link's MTU? By the standard, a router that meets such a packet with the Don't Fragment (DF) bit set creates an Internet Control Message Protocol (ICMP) *Fragmentation Needed* message, and sends it to the source if it can ([RFC 3032 §3.4](https://www.rfc-editor.org/rfc/rfc3032.html#section-3.4)).

A core router has no route back to a customer address. The RFC offers a way round: copy the label stack onto the ICMP message, so that it travels on to a router that does know the way back ([RFC 3032 §2.3.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.3.2)). That is an option the RFC describes, not something every router does. Linux's `mpls_router` simply drops the packet and sends nothing. When no message arrives, **Path MTU Discovery (PMTUD)** (RFC 1191) breaks.

**Why TCP depends on that message.** RFC 1191 was written so that hosts could send the largest packets a path could carry. Its answer was to send full-sized packets marked "don't fragment" and let any router that couldn't forward one say so ([RFC 1191 §2](https://www.rfc-editor.org/rfc/rfc1191.html#section-2)). It costs nothing while all is well, but (our reading) silence now has two meanings: "it fitted" and "nobody told me". RFC 2923 describes the second as a black hole, in which the sender keeps sending packets that keep disappearing ([RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html)). J. Mogul and S. Deering wrote RFC 1191 in 1990. RFC 4821 later let TCP find the size by probing, with no ICMP at all ([RFC 4821 §1](https://www.rfc-editor.org/rfc/rfc4821.html#section-1)).

The symptom depends on packet size. Small control packets (84-byte pings, 60-byte TCP handshakes) cross cleanly, while full-sized TCP data segments stall. To find the largest IPv4 packet a path carries intact, binary-search with DF pings: `ping -c2 -W1 -M do -s <payload> <dst>`. The total IPv4 size is `payload + 28`: a 20-byte IPv4 header plus an 8-byte ICMP header.

### Reading the diagnostic output in this lab

Each command below answers one question. The last column lists what a problem can look like there; a lab can break in any of these places, or in none.

| Command | What healthy output shows | What a problem can look like |
|---|---|---|
| `show bgp ipv4 vpn summary` | The session to the other PE is `Established`, with a non-zero prefix count (`PfxRcd`) | A state such as `Active` or `Idle` in place of the count: the BGP session is down, so no VPN routes arrive at all (RFC 4271 §8) |
| `show ip route vrf <name>` | The remote prefix, installed with a two-label recursive Forwarding Information Base (FIB) entry (`label <outer>/<inner>`), on both PEs | The prefix is missing, or its entry is not the full two-label stack |
| `show isis neighbor` | Every core neighbor `Up` | A neighbor missing or not `Up`: there is no adjacency, so IS-IS sends nothing over that link |
| `show mpls table` (or Linux `ip -f mpls route`) | On an egress PE, an inbound BGP label (`<label> BGP <vrf> -` / `<label> dev <vrf> proto bgp`) for every VRF that expects remote traffic | A VRF that expects remote traffic has no inbound entry |
| `show isis database detail` | No router advertises the overload bit | A router advertising the overload bit: the others route transit traffic around it (RFC 3277) |
| `show isis mpls ldp-sync` | Per interface: `LDP-IGP Synchronization enabled: yes`, `holddown timer in seconds: 0`, `State: Sync achieved` | `State: Sync not achieved` on an interface |
| `show bgp ipv4 vpn detail` | The `Route Distinguisher`, `Extended Community: RT:...`, a `Remote label` of 16 or more (dynamically allocated), and a `Next Hop` that is a reachable PE loopback with an LDP label | One of those fields missing, or not what the other PE expects |

## Part 1 — Ticket 1: Underlay path-selection triage

### The triage method

An MPLS L3VPN rests on a chain in the underlay. Healthy physical links carry IS-IS adjacencies, which give the shortest-path metrics (International Organization for Standardization (ISO) 10589, RFC 5305). Those feed LDP: discovery, the TCP transport sessions, and the loopback label bindings (RFC 5036 §2.5–§2.6).

In a core running LDP–IGP Synchronization, LDP state also feeds *back* into IS-IS (Concepts). An interface whose LDP session is not synchronized advertises the maximum wide metric `16777214` (`0xFFFFFE`).

```mermaid
flowchart TD
  A["Primary path bypassed"] --> B{"IS-IS adjacencies Up?"}
  B -->|no| C["Check link / IS-IS config"]
  B -->|yes| D{"Metric normal or 16777214?"}
  D -->|"16777214 (max)"| E["Check LDP-IGP sync & LDP neighbor on both ends"]
  D -->|other| F["Check configured interface metrics & LSDB"]
```

When a primary path is bypassed, rule out each underlay layer before you touch BGP or VRFs:

- **Link and adjacency layer:** verify interfaces are up and IS-IS adjacencies are `Up` (`show isis neighbor`).
- **Metric and topology layer:** check configured interface metrics, overload bits, and Link-State Database (LSDB) entries (`show isis interface`, `show isis database detail`, `show ip route 10.255.0.4/32`).
- **Label-switching layer:** check LDP discovery, operational sessions, loopback bindings, and synchronization state (`show mpls ldp discovery`, `show mpls ldp neighbor`, `show mpls ldp ipv4 binding`, `show isis mpls ldp-sync`).

```show
title: Underlay path comparison across the redundant core
text: "Expected primary forwarding uses pe1–p1–pe2 (metric 30). After Task 1, Live mode on pe1–p1 observes MPLS traffic returning to the primary path."
live: {link: "pe1:eth1", filter: "mpls", label: "Primary MPLS", color: "#2b8a3e"}
simulate:
  - {path: [pe1, p2, pe2], label: "Observed: backup path (metric 70)", at: 0, color: "#c92a2a"}
  - {path: [pe1, p1, pe2], label: "Target: primary path (metric 30)", at: 1.8, color: "#2b8a3e"}
```

```show
title: "Ticket 1 method: check the underlay bottom up"
text: Step through the order of checks. Run each command on pe1 and p1 and compare with the healthy output in Concepts.
simplifies: "The method only: which layer, in which order, with which command. No output is shown; what you find is yours to read."
scene:
  type: lanes
  from: "mpls-troubleshooting, the triage method in this Part (commands only, no output)"
  lanes: [{link: "1 links, IS-IS"}, {metric: "2 cost, topology"}, {label: "3 labels (LDP)"}]
  slots: [{a: "first"}, {b: "then"}, {c: "then"}, {d: "then"}, {e: "then"}, {f: "last"}]
  items:
    - {id: nbr, lane: link, at: a, text: "IS-IS neighbors Up?", hidden: true}
    - {id: ifm, lane: metric, at: b, text: "interface metrics", hidden: true}
    - {id: lsdb, lane: metric, at: c, text: "LSDB, overload bit", hidden: true}
    - {id: rt, lane: metric, at: d, text: "route to pe2's loopback", hidden: true}
    - {id: ldp, lane: label, at: e, text: "LDP Hellos, sessions", hidden: true}
    - {id: sync, lane: label, at: f, text: "labels and LDP sync", hidden: true}
simulate:
  - caption: "Links and adjacencies first: is every core neighbor Up? Command: show isis neighbor."
    pins: {now: a}
    add: [nbr]
  - caption: "Then the cost of each link, as configured: show isis interface."
    pins: {now: b}
    add: [ifm]
  - caption: "Then what every router advertises, including any overload bit (RFC 3277): show isis database detail."
    pins: {now: c}
    add: [lsdb]
  - caption: "Then the result of all that: the path pe1 chose to pe2's loopback, show ip route 10.255.0.4/32."
    pins: {now: d}
    add: [rt]
  - caption: "Only now the label layer: LDP Hellos and sessions, show mpls ldp discovery and show mpls ldp neighbor."
    pins: {now: e}
    add: [ldp]
  - caption: "Last, the loopback labels and LDP–IGP sync: show mpls ldp ipv4 binding and show isis mpls ldp-sync, on both ends of a link."
    pins: {now: f}
    add: [sync]
```

**Predict:** Inspect the underlay state on `pe1` and `p1` below. Compare what IS-IS *should* advertise for `pe1–p1–pe2` with what `pe1`'s Routing Information Base (RIB) and LSDB actually show. In which layer does the difference start, and what does that layer depend on?

```on:pe1
show ip route 10.255.0.4/32
show isis neighbor
show isis interface
show isis mpls ldp-sync
show mpls ldp neighbor
```

```vendors
ios-xe:
  cmd: |
    show ip route 10.255.0.4
    show mpls ldp neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-3/command_reference/b_173_9500_cr/mpls_commands.html
sros:
  cmd: show router ldp session
  doc: https://documentation.nokia.com/html/0_add-h-f/93-0075-HTML/7750_SR_OS_MPLS_Guide/LDP-CLI-Show-CLI.html
```

```on:p1
show isis neighbor
show isis mpls ldp-sync
show mpls ldp discovery
show mpls ldp neighbor
```

**Task 1.** Diagnose and resolve Ticket 1. `pe1` and `pe2` must forward across the primary north path (`pe1–p1–pe2`) at metric `30`, with a healthy underlay control plane and all core protection features still on.

Verify on `pe1` that `show ip route 10.255.0.4/32` selects `10.0.1.1` (`eth1`) at metric `30`, with a valid LDP label. Then check the control-plane state on both `pe1` and `p1`.

### What happened

Triage started at the symptom (`show ip route 10.255.0.4/32`). It then moved down to the IGP and label tables on both routers that share the avoided link. The key step was to tell a *protective reaction* apart from the *underlying defect*. Fixing the defect, rather than turning off a safeguard, restores the best path and keeps the blackhole protection for future link flaps.

> **Think about it:** Why should an engineer never "fix" an unexpected metric inflation by disabling core synchronization safeguards on a production backbone?

## Part 2 — Ticket 2: End-to-end L3VPN forwarding-stack triage

### The triage method

With the underlay healthy, isolate **Ticket 2** (Customer A: `h1` `192.168.1.10` ↔ `h2` `192.168.2.10`). An L3VPN outage can break at any boundary: between the customer VRF, MP-BGP VPNv4 (RFC 4364 §4, RFC 8277 §2), and the MPLS forwarding plane (RFC 3032 §2.1). Walk the four checkpoints in order:

```mermaid
flowchart TD
  A["1. MP-BGP VPNv4 Established?"] --> B["2. VPNv4 NLRI has valid RD, RT, next hop, label >= 16?"]
  B --> C["3. Ingress VRF RIB has 2-label stack?"]
  C --> D["4. Egress PE LFIB maps inbound label to VRF?"]
```

| Checkpoint | What must be true in both directions | Diagnostic command |
|---|---|---|
| 1. MP-BGP VPNv4 session | `Established` between PE loopbacks with VPNv4 prefixes exchanged | `show bgp ipv4 vpn summary` |
| 2. VPNv4 Network Layer Reachability Information (NLRI) | Remote prefix present, with a valid Route Distinguisher (RD), a matching RT, a reachable PE next hop, and a non-reserved service label (16 or more) | `show bgp ipv4 vpn detail` |
| 3. Ingress VRF RIB / FIB | Remote prefix installed with a complete two-label stack `[outer transport / inner service]` | `show ip route vrf cust-a` |
| 4. Core and egress LFIB | Core LSR swaps or pops the outer label; egress PE LFIB maps the inbound service label to the destination VRF | `show mpls table` |

```show
title: End-to-end L3VPN verification checkpoints for Customer A
text: "Walk all four checkpoints symmetrically (pe1 → p1 → pe2 and pe2 → p1 → pe1). After Task 2, Live mode on pe1–p1 animates Customer A MPLS traffic."
live: {link: "pe1:eth1", filter: "mpls", label: "Cust-A MPLS", color: "#e8590c"}
simulate:
  - {path: [h1, pe1, p1, pe2, h2], label: "Forward: VRF → VPNv4 → LFIB → VRF", at: 0, color: "#e8590c"}
  - {path: [h2, pe2, p1, pe1, h1], label: "Return: VRF → VPNv4 → LFIB → VRF", at: 1.8, color: "#c2255c"}
```

```show
title: "Ticket 2 method: four checkpoints, both ways"
text: Step through the checkpoints in order. Check each one for both directions, on pe1 and on pe2.
simplifies: "The method only: which checkpoint, in which order, with which command. No output is shown."
scene:
  type: lanes
  from: "mpls-troubleshooting, the triage method in this Part (commands only, no output)"
  lanes: [{bgp: "1 BGP session"}, {nlri: "2 VPN route"}, {rib: "3 ingress VRF"}, {lfib: "4 label tables"}]
  slots: [{a: "first"}, {b: "then"}, {c: "then"}, {d: "last"}]
  items:
    - {id: sess, lane: bgp, at: a, text: "VPNv4 Established?", hidden: true}
    - {id: route, lane: nlri, at: b, text: "RD, RT, next hop, label", hidden: true}
    - {id: fib, lane: rib, at: c, text: "two-label stack?", hidden: true}
    - {id: lbl, lane: lfib, at: d, text: "label into the VRF?", hidden: true}
simulate:
  - caption: "The PE-to-PE BGP session for VPN routes: up (Established), with prefixes received? Command: show bgp ipv4 vpn summary."
    pins: {now: a}
    add: [sess]
  - caption: "The VPN route itself: a Route Distinguisher, a matching Route Target, a reachable PE next hop and a label of 16 or more. Command: show bgp ipv4 vpn detail."
    pins: {now: b}
    add: [route]
  - caption: "The ingress PE's customer table: the remote prefix with both labels, outer and inner. Command: show ip route vrf cust-a."
    pins: {now: c}
    add: [fib]
  - caption: "The label tables: the core swaps or pops the outer label, and the egress PE maps the inner label to the VRF. Command: show mpls table."
    pins: {now: d}
    add: [lbl]
```

**Predict:** Run the diagnostic commands below on both `pe1` and `pe2`. Compare Customer A's forward entry (`pe1 → pe2`) with its return entry (`pe2 → pe1`). Then inspect `show mpls table` on both PEs. At which of the four checkpoints do the two directions differ?

```on:pe1
show bgp ipv4 vpn summary
show bgp ipv4 vpn detail
show ip route vrf cust-a
show mpls table
```

```vendors
ios-xe:
  cmd: |
    show bgp vpnv4 unicast all
    show ip route vrf cust-a
    show mpls forwarding-table
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: |
    show router bgp routes vpn-ipv4 detail
    show router 100 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```on:pe2
show ip route vrf cust-a
show mpls table
show running-config bgpd
```

**Task 2.** Diagnose and resolve Ticket 2. `h1` (`192.168.1.10`) must reach `h2` (`192.168.2.10`) across VRF `cust-a`, with a complete two-label MPLS stack in both directions.

Verify with `show ip route vrf cust-a` on `pe1` and `show mpls table` on `pe2`. Then run **Ping Customer A (h1 → h2)** in **Tests** (or `ping -c 3 192.168.2.10` on `h1`).

### What happened

Putting the two directions side by side (VRF entries, VPNv4 attributes and egress LFIBs) shows which checkpoint breaks the two-label chain. In an L3VPN, seeing a prefix in `show ip route vrf` is never enough. Check both labels in the stack. Then check that the egress PE has a matching inbound LFIB entry that points into the target VRF.

> **Think about it:** Suppose a junior engineer only ran `show bgp ipv4 vpn summary` and saw `Established` with non-zero `PfxRcd`. Why does a healthy BGP session count tell you almost nothing about whether the MPLS data plane can actually deliver customer packets?

## Part 3 — Ticket 3: Bidirectional VRF control-plane triage

### The triage method

Now investigate **Ticket 3** (Customer B: `h3` `192.168.11.10` ↔ `h4` `192.168.12.10`). A classic L3VPN trap is to check only the local PE (`pe1`) and assume reachability is symmetric.

RFC 4364 §4.3 runs export policy on the originating PE, and import policy separately on each receiving PE. So a prefix can sit in the remote PE's VPNv4 table and still fail to enter its VRF RIB. The result is a silent one-way failure: forward packets arrive, but replies cannot return.

```mermaid
flowchart LR
  v1["Origin PE VRF"] -->|"export RT"| vpn["MP-BGP VPNv4 table"]
  vpn -->|"import RT match?"| v2["Remote PE VRF"]
```

Audit **both** directions independently:

1. Check `show ip route vrf cust-b` on `pe1` and `pe2`. Which PE has the remote `/24`, and which does not?
2. Check `show bgp ipv4 vpn detail` on any PE missing a route. Is the prefix absent from VPNv4 altogether? That points at the origin, its export or the session. Or is it present, with Extended Communities, yet not imported? That points at the receiving VRF's policy.
3. Compare `show running-config bgpd` across `pe1` and `pe2` for VRF `cust-b`.

```show
title: Bidirectional VPNv4 control-plane audit for Customer B
text: "Trace 192.168.11.0/24 (pe1 → pe2) and 192.168.12.0/24 (pe2 → pe1) independently through MP-BGP VPNv4 and VRF cust-b."
simulate:
  - {path: [pe2, p1, pe1], label: "Audit: 192.168.12.0/24 → pe1 cust-b", at: 0, color: "#1c7ed6"}
  - {path: [pe1, p1, pe2], label: "Audit: 192.168.11.0/24 → pe2 cust-b", at: 1.4, color: "#1c7ed6"}
```

```show
title: "Ticket 3 method: audit each direction on its own"
text: Step through the three checks. Each one runs on both PEs, because export and import are separate on each.
simplifies: "The method only: which check, in which order, on which router. No output is shown."
scene:
  type: lanes
  from: "mpls-troubleshooting, the triage method in this Part (commands only, no output)"
  lanes: [{pe1: "pe1"}, {pe2: "pe2"}]
  slots: [{vrf: "1 VRF table"}, {vpn: "2 VPN table"}, {cfg: "3 config"}]
simulate:
  - caption: "On both PEs, the customer table: does it have the other site's /24? Command: show ip route vrf cust-b."
    pins: {now: vrf}
    mark: {pe1.vrf: {text: "remote /24 there?", tone: info}, pe2.vrf: {text: "remote /24 there?", tone: info}}
  - caption: "On a PE missing a route, the VPN table: is the prefix absent (look at the origin, its export or the session), or present with its Route Targets but not taken in (look at the receiving VRF)? Command: show bgp ipv4 vpn detail."
    pins: {now: vpn}
    mark: {pe1.vpn: {text: "absent or not taken?", tone: info}, pe2.vpn: {text: "absent or not taken?", tone: info}}
  - caption: "Then compare the two PEs' settings for VRF cust-b side by side: show running-config bgpd."
    pins: {now: cfg}
    mark: {pe1.cfg: {text: "cust-b settings", tone: info}, pe2.cfg: {text: "cust-b settings", tone: info}}
```

**Predict:** Inspect `show ip route vrf cust-b` on both PEs and `show bgp ipv4 vpn detail` on `pe2`. Before looking at the running config, can you tell from the RIB and VPNv4 table alone whether the break is on the exporting PE or the importing PE?

```on:pe1
show ip route vrf cust-b
```

```on:pe2
show bgp ipv4 vpn detail
show ip route vrf cust-b
show running-config bgpd
```

```vendors
ios-xe:
  cmd: |
    show bgp vpnv4 unicast all
    show ip route vrf cust-b
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: |
    show router bgp routes vpn-ipv4 detail
    show router 200 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

**Task 3.** Diagnose and resolve Ticket 3. Both `pe1` and `pe2` must carry Customer B's routes in VRF `cust-b` in both directions, and `h3` (`192.168.11.10`) must reach `h4` (`192.168.12.10`).

Verify with `show ip route vrf cust-b` on both PEs and run **Ping Customer B (h3 → h4)** in **Tests** (or `ping -c 3 192.168.12.10` on `h3`).

### What happened

Comparing the MP-BGP VPNv4 table with the VRF RIB on both PEs halves the search space. A route missing from the VPNv4 table points one way: at the origin PE or the session. A route that is in the VPNv4 table but not in the VRF points the other way: at the receiving PE. Once both VRFs held each other's routes, Customer B's pings came up cleanly.

> **Think about it:** Suppose you had run **Capture** on `pe2–h4` (`pe2:eth4`) while pinging from `h3` to `h4`, *before* fixing Ticket 3. What would you have seen? And how does capturing at the far end help tell a forward-path drop from a return-path routing failure?

## Part 4 — Ticket 4: Isolating bulk TCP transfer failures

### The triage method

Both Customer A and Customer B now pass standard ICMP pings. Run **Bulk TCP test Customer A (h1 → h2)** and **Bulk TCP test Customer B (h3 → h4)** from the **Tests** panel. Customer A finishes cleanly at 10 Mbit/s. Customer B connects, then stalls with repeated TCP retransmissions.

Small packets (84-byte pings, 60-byte TCP `SYN`/`SYN-ACK`/`ACK`) succeed while full-sized TCP segments stall. Isolate the transport path step by step:

```mermaid
flowchart TD
  A["Small ICMP & TCP SYN succeed<br/>Bulk TCP stalls"] --> B["Compare working vs failing host<br/>(ip link show)"]
  B --> C["Binary-search DF ping size<br/>(ping -M do -s N)"]
  C --> D["Account for MPLS label overhead<br/>(+4 bytes per label)"]
```

- **Compare working and failing endpoints:** inspect interface settings and routes (`ip link show`, `ip route show`) on `h1`/`h2` and on `h3`/`h4`. Check the transit router interfaces on `pe1`, `p1` and `pe2` too.
- **Binary-search packet sizes with DF probes:** use `ping -c2 -W1 -M do -s <payload> <dst>` to find the largest packet that crosses the core intact. The total IPv4 size is `payload + 28`, and each MPLS label adds 4 bytes (RFC 3032 §2.1).
- **Check Path MTU Discovery (RFC 1191, RFC 4821):** open **Capture** on `pe1–p1` and `pe1–h3` during a failing transfer or a large DF ping. See where frames disappear, and whether ICMP *Fragmentation Needed* ever comes back.

```show
title: Comparing small control packets against full-sized TCP segments
text: "Reproduce Ticket 4 with Bulk TCP test Customer B (h3 → h4) in Tests, then compare against Customer A (h1 → h2) to isolate where large frames are dropped."
simulate:
  - {path: [h3, pe1, p1, pe2, h4], label: "Small ICMP / TCP SYN (succeeds)", at: 0, color: "#2b8a3e"}
  - {path: [h3, pe1, p1], label: "Full-size TCP data segment (stalls)", at: 1.6, color: "#c92a2a"}
```

```show
title: "Ticket 4 method: compare, measure, then watch"
text: Step through the three checks in order, using Customer A as the working reference.
simplifies: "The method only: which check, in which order, with which command. No output or size is shown."
scene:
  type: lanes
  from: "mpls-troubleshooting, the triage method in this Part (commands only, no output)"
  lanes: [{hosts: "hosts"}, {core: "routers"}, {wire: "on the wire"}]
  slots: [{cmp: "1 compare"}, {size: "2 measure"}, {cap: "3 watch"}]
  items:
    - {id: hl, lane: hosts, at: cmp, text: "ip link, ip route: h1–h4", hidden: true}
    - {id: rl, lane: core, at: cmp, text: "ip link on pe1, p1, pe2", hidden: true}
    - {id: df, lane: hosts, at: size, text: "ping -M do -s <size>", hidden: true}
    - {id: cap, lane: wire, at: cap, text: "Capture pe1–p1, pe1–h3", hidden: true}
simulate:
  - caption: "Compare a working pair with the failing one: interface settings and routes on h1 and h2 against h3 and h4, then the routers' interfaces on the path (ip link show, ip route show)."
    pins: {now: cmp}
    add: [hl, rl]
  - caption: "Find the largest packet that crosses intact: Don't Fragment pings with a shrinking payload, ping -c2 -W1 -M do -s <payload> <dst>. IPv4 size = payload + 28; each label adds 4 bytes."
    pins: {now: size}
    add: [df]
  - caption: "Watch a failing transfer or a large DF ping in Capture on pe1–p1 and pe1–h3: where do the frames stop, and does an ICMP Fragmentation Needed ever come back?"
    pins: {now: cap}
    add: [cap]
```

**Predict:** Compare `ip link show eth1` on `h1` and `h3` (and on `p1`). Run `ping -c2 -W1 -M do -s <size> 192.168.12.10` from `h3` with decreasing payload sizes. What is the largest IPv4 packet that crosses the two-label MPLS core cleanly? And why did TCP stall instead of recovering on its own?

```bash on:h3
ip link show eth1
timeout 8 iperf3 -c 192.168.12.10 -b 10M -t 2
```

```bash on:h1
ip link show eth1
timeout 8 iperf3 -c 192.168.2.10 -b 10M -t 2
```

**Task 4.** Diagnose and resolve Ticket 4, so that bulk TCP transfers (`iperf3`) between `h3` and `h4` complete instead of stalling. Respect the constraint in the ticket: do **not** change the core routers' (`p1`/`p2`) link hardware parameters.

Verify by running **Bulk TCP test Customer B (h3 → h4)** in **Tests** (or `iperf3 -c 192.168.12.10 -b 10M -t 2` on `h3`). The transfer should complete at its capped 10 Mbit/s. A full-size segment is blackholed at 10 Mbit/s just as surely as at line rate, so a stall shows up as a receiver total near zero.

### What happened

Three tools worked together, without guessing: a working reference tenant (`h1 ↔ h2`), a binary search with DF pings, and a side-by-side comparison of interfaces. Remember why the symptom looked the way it did. Each MPLS label adds 4 bytes on PE–P links, and transit LSRs may not return ICMP *Fragmentation Needed* into customer VRFs. So a TCP connection whose full-sized segments don't fit the labeled path can't learn that, and it stalls instead of adapting.

> **Think about it:** In a network where you *do* control the core links, where would you make room for label overhead, and why there rather than anywhere else?

## Implementation notes

- **LDP's TTL check is off in this lab (`ttl-security disable`):** FRR's `ldpd` turns on the Generalized Time to Live (TTL) Security Mechanism (GTSM, RFC 6720) by default. For IPv4, both peers negotiate it in their Hellos. The session socket then only accepts packets that arrived with a TTL of 254 or more (`ldpd/neighbor.c`, `nbr_gtsm_setup`, which lowers the RFC's 255 by one for a Linux MPLS quirk).

  With LDP–IGP Synchronization, a link whose LDP session is not up yet is advertised at the maximum metric. So the TCP connection for a *new* session on that link is routed the long way round, and arrives a few hops down (TTL 253 was seen here). GTSM drops it and the session never forms, which also keeps the link at the maximum metric. FRR's LDP documentation says multi-hop neighbors need GTSM disabled or `ttl-security hops` raised. So all four routers carry `ttl-security disable` under `address-family ipv4`. This is the same on every router and is not one of the tickets.
- **Linux `mpls_router` drops silently:** Linux's `net/mpls/af_mpls.c` silently drops MPLS packets that hit TTL = 0 or exceed an outgoing link's MTU. It doesn't send RFC 4950 ICMP error messages back into a customer VRF. RFC 3032 §2.3.2 describes how a router with no route back to the source can still return such a message along the path; this kernel does not do that.
- **Inspecting Linux kernel state alongside FRR:** When `vtysh` output looks ambiguous, pair it with Linux shell tools (`labctl exec --shell mpls-troubleshooting <node> ...` or the **Kernel** tab). `ip route show vrf <name>` shows the programmed `encap mpls` label stacks. `ip -f mpls route` shows the inbound LFIB bindings. `ip link show` shows kernel link parameters, which FRR's `zebra` reads via Netlink rather than configuring.

## Summary

- An MPLS L3VPN works in three layers. The underlay finds paths between the PEs, the overlay control plane tells each PE the other's customer routes, and the data plane moves the labeled packet.
- Each layer relies on the one below it, so check from the bottom up.
- Check both directions every time. A ping needs the forward path and the return path.
- No single router sees the whole path. A healthy answer from one layer is evidence about that layer only.
- Core routers need only routes to the PEs and the border routers, and each PE holds routes only for the VPNs attached to it. This decides what each router can tell you.
- Each diagnostic command answers one question. Know its healthy output first, then compare.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay | The bottom layer: the IGP and LDP, which find paths between the PE loopbacks and label them | The three layers of an MPLS L3VPN |
| Overlay control plane | The middle layer: the PEs exchange customer routes over MP-BGP | The three layers of an MPLS L3VPN |
| Data plane | The top layer: routers push, swap and pop labels to move the packet | The three layers of an MPLS L3VPN |
| Ingress PE | The PE where a customer packet enters the core; it pushes the labels | The three layers of an MPLS L3VPN |
| Egress PE | The PE where the packet leaves the core for the customer | The three layers of an MPLS L3VPN |
| Core LSR (Label Switching Router) | A core router that forwards on the outer label and holds no customer routes | The three layers of an MPLS L3VPN |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-troubleshooting
```

## Further consideration

1. **LDP–IGP Synchronization holddown trade-offs (RFC 5443):** By default FRR's `mpls ldp-sync` waits indefinitely (`holddown timer in seconds: 0`) for LDP before restoring normal IS-IS metrics. Take a network carrying both native IPv4 Internet traffic and MPLS L3VPNs. When would you configure a finite holddown timer, and when an infinite one? What fails in each case if LDP crashes permanently on a link?
2. **A 90-second L3VPN triage playbook:** Build a minimal ordered checklist of 6 commands across the underlay, MP-BGP VPNv4, the VRF RIB and the LFIB. It should catch most MPLS L3VPN outages, symmetric and asymmetric, on any vendor's platform.
3. **MPLS encapsulation overhead budgeting:** Suppose a carrier backbone stacks an L3VPN label, 3 Segment Routing transport labels, 2 backup labels and an 802.1Q tag (4 bytes) on standard 1,500-byte Internet Protocol (IP) packets. What minimum Layer 2 payload MTU must every core link support to avoid fragmentation or TCP Maximum Segment Size (MSS) clamping?
4. **Proactive MPLS data-plane monitoring (RFC 8029):** Standard 84-byte ICMP pings miss packet-size blackholes, broken Equal-Cost Multi-Path (ECMP) members, and silent LFIB/FIB desynchronization. How does **MPLS Label Switched Path (LSP) Ping / Traceroute** (RFC 8029) check that the data plane matches the control plane's Forwarding Equivalence Class (FEC) at every hop?

## Reference

- [RFC 5443 §2–§3](https://www.rfc-editor.org/rfc/rfc5443.html#section-2): LDP IGP Synchronization — IS-IS maximum metric (`0xFFFFFE`) behavior (Part 1); [§1](https://www.rfc-editor.org/rfc/rfc5443.html#section-1) the problem and [§2](https://www.rfc-editor.org/rfc/rfc5443.html#section-2) why the link stays in the topology (Concepts); M. Jork, A. Atlas and L. Fang, March 2009 (Concepts)
- [RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305.html#section-3): IS-IS wide metrics; a link at the maximum metric, 2^24 - 1, is not considered in the normal SPF (Concepts)
- [RFC 4364 §15](https://www.rfc-editor.org/rfc/rfc4364.html#section-15): what P routers and PEs must hold (Concepts)
- [RFC 1191 §2](https://www.rfc-editor.org/rfc/rfc1191.html#section-2), [RFC 4821 §1](https://www.rfc-editor.org/rfc/rfc4821.html#section-1), J. Mogul and S. Deering, November 1990; M. Mathis and J. Heffner, March 2007 (Concepts)
- [FRR 10.4 lib/ldp_sync.h](https://github.com/FRRouting/frr/blob/stable/10.4/lib/ldp_sync.h): the default holddown is 0, meaning no timer (Concepts)
- [RFC 5036 §2.5–§2.6](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5): LDP discovery, session state machine, and label distribution diagnostics (Part 1)
- [RFC 6720 §3](https://www.rfc-editor.org/rfc/rfc6720.html#section-3) and [FRR LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): GTSM for LDP and `ttl-security disable` (Implementation notes)
- [RFC 4364 §4.3 & §5](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3): Route Target import/export policies and two-label MPLS L3VPN forwarding (Parts 2–3); [§1.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.5) why core routers hold no VPN routes (Concepts)
- [RFC 8277 §2](https://www.rfc-editor.org/rfc/rfc8277.html#section-2): BGP MPLS label encoding in VPNv4 updates (Part 2)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): MPLS 4-byte label stack entry overhead (Part 4); [§2.3.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.3.2) and [§3.4](https://www.rfc-editor.org/rfc/rfc3032.html#section-3.4) ICMP for labeled packets that are too big (Concepts)
- [Linux kernel 6.8 source, net/mpls/af_mpls.c](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c): too-big labeled packets are dropped with no ICMP (Concepts)
- [RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html), K. Lahey, TCP Problems with Path MTU Discovery: black holes (Concepts)
- [RFC 4271 §8](https://www.rfc-editor.org/rfc/rfc4271.html#section-8): the BGP finite state machine, `Idle` and `Active` before `Established` (Concepts table)
- [RFC 3277](https://www.rfc-editor.org/rfc/rfc3277.html): IS-IS transient blackhole avoidance with the overload bit (Concepts table)
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html) & [RFC 4821](https://www.rfc-editor.org/rfc/rfc4821.html): Path MTU Discovery and Packetization Layer PMTUD under blackhole conditions (Part 4)
- [RFC 8029](https://www.rfc-editor.org/rfc/rfc8029.html): Detecting Multiprotocol Label Switched (MPLS) Data-Plane Failures (LSP Ping) (Further consideration)
- [FRR 10.4 IS-IS, LDP, and BGP L3VPN documentation](https://docs.frrouting.org/en/latest/): `show isis mpls ldp-sync`, `show mpls ldp`, `show bgp ipv4 vpn`, and `show mpls table` (Parts 1–4)
