# Clos fabrics and the eBGP underlay

Before any virtual network can stretch across a data center, the physical switches underneath must move Internet Protocol (IP) packets between racks quickly, predictably, and without wasted links. That physical routing foundation is the **underlay**. This lesson explains how a leaf-spine Clos topology works, why large data centers run External Border Gateway Protocol (eBGP) on every switch link, how Equal-Cost Multi-Path (ECMP) spreads flows across spines, and what goes wrong when routing policy or timers are misconfigured.

## From Spanning Tree to a Clos fabric

Traditional campus networks were built as three-tier trees: access switches plugged into distribution switches, which plugged into core switches. Because Ethernet frames have no Time to Live (TTL) field, any physical loop in a Layer 2 (L2) network causes broadcast storms within milliseconds. Switches therefore ran Spanning Tree Protocol (STP) to block redundant links until a failure occurred.

That design breaks down in a modern data center where most traffic is **east-west** (server to server inside the building) rather than **north-south** (server to the Internet). Blocking half the uplinks wastes half the paid bandwidth, forces traffic through one root bridge, and turns every Layer 2 fault into a building-wide outage.

A **Clos fabric** (named after Charles Clos, who designed non-blocking telephone exchanges in 1953) replaces the Layer 2 tree with a routed two-stage graph described in Request for Comments (RFC) 7938 §3.2:

- **Leaves** sit at the top of each rack and connect directly to servers.
- **Spines** sit in the middle and connect to every leaf.
- Every leaf connects to every spine; leaves never connect to other leaves, and spines never connect to other spines.

```mermaid
flowchart TD
  S1["spine1 · AS 65001"]
  S2["spine2 · AS 65002"]
  L1["leaf1 · AS 65101"]
  L2["leaf2 · AS 65102"]
  L3["leaf3 · AS 65103"]
  S1 --- L1
  S1 --- L2
  S1 --- L3
  S2 --- L1
  S2 --- L2
  S2 --- L3
```

Because every leaf-spine link is a routed Layer 3 (L3) point-to-point subnet—typically a `/31` prefix (RFC 3021)—there are no Layer 2 loops and no STP. Every path between servers in different racks crosses exactly three switches: `leaf → spine → leaf`. Latency is uniform across the entire building.

### Scaling, oversubscription, and super-spines

Two numbers govern the size of a two-stage Clos fabric: the port count of each spine and the uplink count of each leaf.

Suppose every switch has 32 ports of 100 Gbit/s. Each spine can connect to at most 32 leaves. On each leaf, if you dedicate 8 ports as uplinks to 8 spines and 24 ports to servers, the leaf has 2,400 Gbit/s of server-facing capacity and 800 Gbit/s of spine-facing capacity—a **3:1 oversubscription ratio**. If you instead connect 16 ports to 16 spines and 16 ports to servers, the ratio is **1:1 (non-blocking)**: every server can transmit at full line rate simultaneously without saturating the uplinks.

When a data center needs more than 32 leaves, operators group 32 leaves into a **pod** and add a third stage of **super-spines** above the pod spines (RFC 7938 §3.2.3). Traffic within a pod still takes three hops; traffic between pods takes five (`leaf → spine → super-spine → spine → leaf`).

## Why eBGP in the underlay

Routing a Clos fabric requires a dynamic protocol to advertise every switch's `/32` loopback address (and any directly attached server subnets). You could run a link-state Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS). Many enterprises do. Yet large-scale data centers widely prefer **eBGP** on every leaf-spine link (RFC 7938 §4.3, §5.1).

The difference is like a shared whiteboard versus signed memos between departments. In a link-state IGP, every switch floods its link state to every other switch in the area; a single flapping cable forces every switch to re-run Shortest Path First (SPF) across the whole graph. In eBGP, each switch is its own Autonomous System (AS). A link flap affects only the prefixes reachable across that link, policy can be applied at every hop, and the operator uses one protocol family (Border Gateway Protocol (BGP)) for both the underlay and the overlay.

### Private ASN allocation schemes

Each switch needs an **Autonomous System Number (ASN)**. Operators draw from the private 16-bit range `64512–65534` (1,023 numbers, RFC 6996 §4) or, in fabrics larger than a thousand switches, the private 32-bit range `4200000000–4294967294` (RFC 6996 §5). Two allocation patterns dominate two-stage fabrics (RFC 7938 §5.1):

| Scheme | Spine ASNs | Leaf ASNs | Built-in valley protection? | Needs multipath relax? |
|---|---|---|---|---|
| **Shared spine ASN** | One ASN for all spines (e.g., `65000`) | Unique per leaf (`65101`, `65102`, …) | Yes (AS_PATH loop check) | No |
| **Unique spine ASNs** | Unique per spine (`65001`, `65002`, …) | Unique per leaf (`65101`, `65102`, …) | No (must enforce leaf export policy) | Yes |

Both patterns work, and both appear in production networks. Unique spine ASNs make it obvious from the `AS_PATH` attribute which spine advertised a route, which is useful in multi-pod fabrics, but they require two extra safeguards: multipath relax for ECMP and strict leaf export policies to block valley routes.

### RFC 8212: default deny on eBGP

Historically, some routers accepted and advertised all routes on an eBGP session by default, causing accidental Internet route leaks. **RFC 8212 §4** changed the standard: an eBGP speaker MUST NOT accept routes from or advertise routes to an external peer unless an explicit import policy and export policy are configured. Modern network operating systems enforce this rule strictly. A session can reach the `established` state and still exchange zero routes until both policies are attached.

## ECMP, multipath relax, and 5-tuple hashing

When `leaf1` learns `leaf2`'s loopback (`10.255.0.12/32`) through both `spine1` and `spine2`, `leaf1`'s BGP Routing Information Base (RIB) holds two valid paths. By default, BGP installs only **one** best path into the Forwarding Information Base (FIB) (RFC 4271 §9.1.2.2). When all attributes tie—Local Preference, `AS_PATH` length, Origin, and Multi-Exit Discriminator (MED)—BGP breaks the tie on the lowest BGP router ID (`10.255.0.1 < 10.255.0.2`), leaving `spine2` completely idle.

Raising the eBGP maximum-paths limit enables **Equal-Cost Multi-Path (ECMP)**, allowing BGP to install multiple next hops into the FIB simultaneously. However, classic BGP multipath adds a strict requirement: two paths only join the ECMP group if their `AS_PATH` attributes match **element for element**, not merely in length (RFC 7938 §5.3).

Consider a worked example with unique spine ASNs:

- Path via `spine1`: `AS_PATH [65001, 65102]`, length 2, next hop `10.0.1.1`.
- Path via `spine2`: `AS_PATH [65002, 65102]`, length 2, next hop `10.0.2.1`.

Both paths are two hops long, but `65001 ≠ 65002`. Strict BGP multipath rejects the second path and keeps `spine2` idle. Enabling **multipath relax** (often called `allow-multiple-as` or `as-path multipath-relax`) relaxes that single check: paths with the **same `AS_PATH` length** qualify for ECMP even when their ASN lists differ, provided Local Preference, Origin, and MED still tie.

```mermaid
flowchart TD
  P["Two valid eBGP paths"] --> T{"Same Local-Pref, Origin,<br/>MED, and AS_PATH length?"}
  T -->|No| S["Install 1 best path"]
  T -->|Yes| E{"Identical ASN list?"}
  E -->|Yes| M["Install ECMP group"]
  E -->|No| R{"Multipath relax on?"}
  R -->|No| S
  R -->|Yes| M
```

### How the forwarding plane picks an uplink

Once `leaf1` installs both `spine1` and `spine2` in its FIB, it does not round-robin individual packets across them. Round-robin forwarding would send packet 1 via `spine1` and packet 2 via `spine2`; if one path had slightly higher queueing delay, packets would arrive out of order and trigger Transmission Control Protocol (TCP) fast retransmits.

Instead, the switch hashes each packet's **5-tuple**—source IP, destination IP, IP protocol number, source port, and destination port—modulo the number of ECMP next hops. Every packet belonging to one TCP stream hashes to the same uplink and arrives in order, while hundreds of concurrent server flows spread evenly across every spine.

```mermaid
flowchart TD
  P["Packet 5-tuple<br/>src IP, dst IP, protocol,<br/>src port, dst port"] --> H["Hash function<br/>+ per-switch seed"]
  H --> B["Hash mod 2"]
  B -->|bucket 0| S1["spine1"]
  B -->|bucket 1| S2["spine2"]
```

## Valley routes and BGP path hunting

When a leaf uses an unrestricted export policy, it re-advertises routes learned from `spine1` right back up to `spine2`. Trace what happens to `leaf2`'s subnet `192.168.2.0/24`:

1. `leaf2` (AS `65102`) advertises `192.168.2.0/24` to `spine1` (`AS_PATH [65102]`).
2. `spine1` (AS `65001`) advertises it down to `leaf1` (`AS_PATH [65001, 65102]`).
3. `leaf1` (AS `65101`) advertises it back up to `spine2` (`AS_PATH [65101, 65001, 65102]`).

If `spine2` has a unique ASN (`65002`), it does not see `65002` in `[65101, 65001, 65102]` and accepts the 3-hop path as a valid backup route. That path dips down through `leaf1` and climbs back up to `spine1`—a **valley route** (RFC 7938 §5.1).

```mermaid
flowchart LR
  S2["spine2 · 65002"] -.->|"valley [65101 65001 65102]"| L1["leaf1 · 65101"]
  L1 -.-> S1["spine1 · 65001"]
  S1 -.-> L2["leaf2 · 65102"]
  S2 -->|"direct [65102]"| L2
```

Valley routes cause two severe operational failures:

- **Transit through a top-of-rack switch:** If the direct `spine2–leaf2` link fails, `spine2` switches to the 3-hop valley route and pushes inter-rack transit traffic down through `leaf1`, saturating a leaf switch sized only for its own rack.
- **BGP path hunting:** When `leaf2` fails completely, `spine2` withdraws the direct route, temporarily switches to the stale valley route via `leaf1`, advertises it, waits for `leaf1`'s withdrawal, and repeats across every leaf in the fabric—slowing convergence from milliseconds to seconds (RFC 7938 §7.2).

Two defenses stop valley routing completely. First, a **shared spine ASN** (`65000` on every spine) lets BGP's built-in `AS_PATH` loop check discard `[65101, 65000, 65102]` automatically at `spine2`. Second, a **scoped leaf export policy** permits a leaf to advertise only its own loopback and local server prefixes, rejecting everything learned from a spine. Production fabrics typically enforce the leaf export policy even when spines share an ASN, as defense in depth.

## Timers, hold-time negotiation, and fast failure detection

A BGP session stays alive by exchanging periodic `KEEPALIVE` messages (RFC 4271 §4.2). During session setup, each peer proposes a **Hold Time** inside its `OPEN` message. Both peers compare the two proposed values and negotiate the **smaller** one as the active hold time (unless one peer proposes `0`, which disables keepalives). Each router then sends `KEEPALIVE` messages at one-third of the negotiated hold time.

| Setting | Default (RFC 4271) | Tightened fabric timers | With Bidirectional Forwarding Detection (BFD) |
|---|---|---|---|
| Keepalive / Hello | 30 s | 3 s | 50–300 ms |
| Detection time | 90 s | 9 s | 150–900 ms |
| Runs in | BGP control plane | BGP control plane | Hardware / dedicated process |

```figure
type: header
title: BGP OPEN message (RFC 4271 §4.1, §4.2)
fields:
  - {name: Marker, bits: 128, about: "All ones; a fixed pattern that marks the start of every BGP message"}
  - {name: Length, bits: 16, about: "Total size of the message in bytes, header included"}
  - {name: Type, bits: 8, value: 1, about: "Message type: 1 means OPEN"}
  - {name: Version, bits: 8, value: 4, about: "BGP version number"}
  - {name: My Autonomous System, short: My AS, bits: 16, about: "The sender's Autonomous System Number (ASN)"}
  - {name: Hold Time, bits: 16, highlight: true, about: "Seconds the sender will wait without hearing from its peer before declaring the session dead"}
  - {name: BGP Identifier, bits: 32, about: "The sender's Router ID"}
  - {name: Optional Parameters Length, short: Opt Param Len, bits: 8, about: "Size in bytes of the optional parameters (such as capabilities) that follow"}
  - {name: Optional Parameters, bytes: var, about: "Optional parameters, such as capabilities"}
```

On a direct copper or fiber link, a physical cable pull drops carrier and tears down the eBGP session in milliseconds. Soft failures—such as a unidirectional optical fault, an intermediate patch switch failing silently, or a wedged routing process—leave physical carrier up. With default `30 s / 90 s` timers, traffic hashes into a blackhole for up to 90 seconds.

Tightening BGP timers to `3 s / 9 s` cuts that window tenfold, and because BGP negotiates the lower value, configuring it on the leaves lowers both ends automatically. Going lower than `3 s / 9 s` in BGP itself is risky: a brief processor spike on the router can delay a `KEEPALIVE` and flap every BGP session at once. For sub-second detection without risking control-plane flaps, fabrics pair moderate BGP timers with **Bidirectional Forwarding Detection (BFD)** (RFC 5880), which runs lightweight hellos in hardware or a dedicated fast path and notifies BGP the instant three hellos vanish.

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| eBGP session is `established`, but `received-routes` and `sent-routes` are both `0` | Missing import/export policy (RFC 8212 default deny) | BGP peer-group policy configuration and neighbor route counts |
| Both spine sessions are `established` and BGP holds 2 valid paths, but the FIB installs only 1 next hop | `maximum-paths` is still `1`, or `allow-multiple-as` is `false` with unique spine ASNs | BGP multipath state and IPv4 route-table next hops |
| A spine shows a 3-hop `AS_PATH` (`[leaf, spine, leaf]`) for another rack's prefix | Leaf export policy is too broad (`accept-all`) and spines use unique ASNs | Spine BGP table `AS_PATH` and leaf `sent-routes` count |
| A single flow uses only one spine even with ECMP active | Normal 5-tuple hashing (not a fault) | Test with multiple parallel flows (different TCP ports) and compare uplink counters |
| Soft link failure blackholes traffic for 90 seconds | Default BGP `30 s / 90 s` timers with no BFD | Negotiated BGP hold time and BFD session state |

## Check your understanding

1. A two-stage Clos fabric uses 64-port switches. Each leaf connects 16 ports to spines and 48 ports to servers. How many spines can the fabric hold, how many leaves at most, and what is the oversubscription ratio?

   <details class="deeper"><summary>Answer</summary>

   16 spines (one per leaf uplink), at most 64 leaves (one per spine port), and a 3:1 oversubscription ratio (48 server ports to 16 uplinks).

   </details>

2. `leaf1` learns `192.168.2.0/24` with `AS_PATH [65001, 65102]` from `spine1` and `[65002, 65102]` from `spine2`. You raise `ebgp maximum-paths` to `2` but leave multipath relax off. How many next hops enter `leaf1`'s FIB?

   <details class="deeper"><summary>Answer</summary>

   One. Classic BGP multipath requires identical `AS_PATH` lists, not just identical lengths. Until multipath relax (`allow-multiple-as`) is enabled, `spine2` stays out of the FIB.

   </details>

3. Why does giving every spine the same ASN (`65000`) prevent valley routes without any export filter, whereas unique spine ASNs (`65001`, `65002`) require a leaf export policy?

   <details class="deeper"><summary>Answer</summary>

   With a shared spine ASN, any route reflected from `spine1` through `leaf1` to `spine2` carries `65000` in its `AS_PATH`, so `spine2` drops it via standard BGP loop detection. With unique spine ASNs, `spine2` (`65002`) does not see its own ASN in `[65101, 65001, 65102]` and accepts the valley route unless `leaf1`'s export policy blocks re-advertisement.

   </details>

4. `leaf1` proposes a BGP hold time of `9 s` and `spine1` proposes `90 s`. What hold time and keepalive interval do they negotiate?

   <details class="deeper"><summary>Answer</summary>

   Hold time `9 s` and keepalive interval `3 s` (one-third of the lower proposed hold time, per RFC 4271 §4.2).

   </details>

## Where you'll see this

- `dc-leaf-spine-underlay-ebgp-underlay`: bringing up the two-stage Clos fabric and RFC 8212 eBGP policies.
- `dc-leaf-spine-underlay-ecmp-multipath-relax`: observing strict BGP multipath reject different spine ASNs, then enabling `allow-multiple-as` and testing 5-tuple hashing.
- `dc-leaf-spine-underlay-valley-routes`: inspecting a live 3-hop valley route on `spine2` and eliminating it with `export-local`.
- `dc-leaf-spine-underlay-fast-failover`: negotiating `3 s / 9 s` BGP timers and running a spine link failure drill.
- `dc-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
