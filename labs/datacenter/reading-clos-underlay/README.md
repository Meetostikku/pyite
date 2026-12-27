# Clos fabrics and the eBGP underlay

Before any virtual network can stretch across a data center, the switches underneath must move Internet Protocol (IP) packets between racks. They must do it quickly, predictably, and without wasted links. That routed foundation is the **underlay**.

This lesson covers four things:

- how a leaf-spine Clos topology works;
- why large data centers run External Border Gateway Protocol (eBGP) on every switch link;
- how Equal-Cost Multi-Path (ECMP) spreads flows across spines;
- what goes wrong when routing policy or timers are misconfigured.

## From Spanning Tree to a Clos fabric

Traditional campus networks were built as three-tier trees: access switches plugged into distribution switches, which plugged into core switches. Ethernet frames have no Time to Live (TTL) field, so nothing stops a frame that goes round a loop. Any physical loop in a Layer 2 (L2) network causes broadcast storms within milliseconds. Switches therefore ran Spanning Tree Protocol (STP) to block redundant links until a failure occurred.

That design breaks down in a modern data center. There, most traffic is **east-west** (server to server inside the building) rather than **north-south** (server to the Internet). Blocking half the uplinks wastes half the paid bandwidth. It forces traffic through one root bridge. And it turns every Layer 2 fault into a building-wide outage.

A **Clos fabric** replaces the Layer 2 tree with a routed graph of two tiers of switches. It is named after Charles Clos, who designed non-blocking telephone exchanges in 1953. Request for Comments (RFC) 7938 §3.2 describes it for data centers, as a *folded three-stage* Clos. A packet's path, leaf → spine → leaf, crosses three stages. The first and last stage are the same row of switches, folded together.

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

Every leaf-spine link is a routed Layer 3 (L3) point-to-point subnet, typically a `/31` prefix (RFC 3021). So there are no Layer 2 loops and no STP. Every path between servers in different racks crosses exactly three switches: `leaf → spine → leaf`. Latency is uniform across the entire building.

```show
title: No loops to block, so every link carries traffic
text: Three racks on two spines, every link a routed /31.
simplifies: Three leaves and two spines; the routing that fills the tables is the next section's job.
stage:
  nodes:
    spine1: {at: [300, 40], label: AS65001}
    spine2: {at: [700, 40], label: AS65002}
    leaf1: {at: [150, 240], label: AS65101}
    leaf2: {at: [500, 240], label: AS65102}
    leaf3: {at: [850, 240], label: AS65103}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, leaf3-spine1, leaf3-spine2]
simulate:
  - caption: Each leaf-spine link is its own little routed subnet. A routed packet carries a TTL and is never flooded, so there is nothing for STP to block.
    ports: {leaf1:spine1: {text: /31 routed, tone: ok}, leaf1:spine2: {text: /31 routed, tone: ok}}
  - caption: Traffic between leaf1's rack and leaf3's rack crosses three switches, through either spine.
    send:
      - {path: [leaf1, spine1, leaf3], label: "east-west flow", color: "#e8590c"}
      - {path: [leaf1, spine2, leaf3], label: "another flow", color: "#c2255c", at: 0.3}
  - caption: leaf2 to leaf3 is also three switches. Every pair of racks is the same distance apart, so latency is the same everywhere in the building.
    send: [{path: [leaf2, spine2, leaf3], label: "east-west flow", color: "#e8590c"}]
```

### Scaling, oversubscription, and super-spines

Two numbers govern the size of a two-tier Clos fabric: the port count of each spine and the uplink count of each leaf.

Suppose every switch has 32 ports of 100 Gbit/s. Each spine can connect to at most 32 leaves.

**Oversubscription** compares a leaf's server-facing capacity with its spine-facing capacity. Say each leaf uses 8 ports as uplinks to 8 spines and 24 ports for servers. It then has 2,400 Gbit/s toward servers and 800 Gbit/s toward spines: a **3:1 oversubscription ratio**. If you instead connect 16 ports to 16 spines and 16 ports to servers, the ratio is **1:1 (non-blocking)**. Every server can then transmit at full line rate at the same time without saturating the uplinks.

When a data center needs more than 32 leaves, operators group 32 leaves into a **pod** and add a third stage of **super-spines** above the pod spines (RFC 7938 §3.2.3). Traffic within a pod still takes three hops; traffic between pods takes five (`leaf → spine → super-spine → spine → leaf`).

```show
title: Three switches inside a pod, five between pods
text: Two pods joined by a super-spine.
simplifies: One spine per pod and one super-spine; a real pod has several spines and the super-spine layer several switches.
stage:
  nodes:
    super1: {at: [500, 40], label: super-spine}
    spineA: {at: [250, 180], label: pod A spine}
    spineB: {at: [750, 180], label: pod B spine}
    leafA1: [100, 340]
    leafA2: [400, 340]
    leafB1: [750, 340]
  links: [super1-spineA, super1-spineB, spineA-leafA1, spineA-leafA2, spineB-leafB1]
simulate:
  - caption: Inside pod A, leafA1 reaches leafA2 through its pod spine, three switches as before.
    send: [{path: [leafA1, spineA, leafA2], label: "in-pod · 3 switches", color: "#e8590c"}]
  - caption: Between pods, the packet climbs one more stage. leafA1 to leafB1 is five switches, leaf, spine, super-spine, spine, leaf.
    send: [{path: [leafA1, spineA, super1, spineB, leafB1], label: "cross-pod · 5 switches", color: "#c2255c"}]
```

```quiz
question: "Each leaf has 24 server ports and 8 spine uplinks, all 100 Gbit/s. Every server sends at full rate to other racks. What happens?"
choices:
  - text: "The uplinks can carry only a third of it: the fabric is 3:1 oversubscribed"
    correct: true
    why: "2,400 Gbit/s of server traffic must squeeze into 800 Gbit/s of uplinks, so queues fill and packets are dropped or delayed."
  - text: "It all fits, because ECMP spreads it over 8 spines"
    why: "ECMP spreads traffic over the uplinks, but the 8 uplinks together still total only 800 Gbit/s."
  - text: "STP blocks half the uplinks, making it 6:1"
    why: "A Clos fabric is routed, not bridged; no STP runs on the leaf-spine links, so all 8 uplinks are active."
```

```quiz
question: "Why is a Clos fabric free of layer 2 loops even though every leaf has several paths through the spines?"
choices:
  - text: "Every leaf-spine link is a routed point-to-point subnet, so frames are never bridged across it"
    correct: true
    why: "Routing decrements TTL and never floods unknown destinations, so the redundant paths can't form a broadcast storm."
  - text: "STP blocks all but one spine"
    why: "That's the old tree design; in a Clos fabric nothing is blocked and every spine carries traffic."
  - text: "Leaves never connect to each other, so there is no cycle in the cabling"
    why: "There are cycles: leaf1–spine1–leaf2–spine2–leaf1. What prevents trouble is that the links are routed."
```

## Why eBGP in the underlay

Routing a Clos fabric needs a dynamic protocol to advertise every switch's `/32` loopback address, and any directly attached server subnets. You could run a link-state Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS). Many enterprises do. Yet large-scale data centers widely prefer **eBGP** on every leaf-spine link (RFC 7938 §4.3, §5.1).

The difference is like a shared whiteboard versus memos between neighboring desks. In a link-state IGP, every switch floods its link state to every other switch in the area, as if writing on one whiteboard everyone reads. A single flapping cable forces every switch to rerun its Shortest Path First (SPF) calculation across the whole graph. In eBGP, each switch is its own Autonomous System (AS) and talks only to its direct neighbors. A link flap affects only the prefixes reachable across that link. Policy can be applied at every hop. And the operator uses one protocol, Border Gateway Protocol (BGP), for both the underlay and the overlay.

```show
title: A link flap in eBGP touches only the routes behind that link
text: Every switch is its own AS; the leaf1–spine1 link flaps.
simplifies: Only leaf1's loopback is shown; in an IGP the same flap would make every switch rerun SPF, which this card only describes.
stage:
  nodes:
    spine1: {at: [300, 40], label: AS65001}
    spine2: {at: [700, 40], label: AS65002}
    leaf1: {at: [150, 240], label: AS65101}
    leaf2: {at: [500, 240], label: AS65102}
    leaf3: {at: [850, 240], label: AS65103}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, leaf3-spine1, leaf3-spine2]
tables:
  "leaf3: next hops for 10.255.0.11":
    columns: [via, state]
    rows:
      - [spine1, ECMP]
      - [spine2, ECMP]
simulate:
  - caption: The leaf1–spine1 cable drops. Only spine1 and leaf1 notice, because only their session ran over it.
    links: {leaf1:spine1: down}
  - caption: spine1 withdraws the prefixes it had learned across that link, leaf1's own loopback and subnet, and nothing else.
    send:
      - {from: spine1, to: leaf2, label: "WITHDRAW 10.255.0.11", color: "#c92a2a"}
      - {from: spine1, to: leaf3, label: "WITHDRAW 10.255.0.11", color: "#c92a2a"}
    tables: {"leaf3: next hops for 10.255.0.11": {del: [spine1]}}
  - caption: leaf2 and leaf3 keep reaching leaf1 through spine2. Routes between leaf2 and leaf3 never changed, and no switch reran a whole-fabric calculation.
    send: [{path: [leaf3, spine2, leaf1], label: "traffic for leaf1", color: "#e8590c"}]
```

### Private ASN allocation schemes

Each switch needs an **Autonomous System Number (ASN)**. Operators draw from the private ranges that RFC 6996 §5 reserves:

- the 16-bit range `64512–65534`, 1,023 numbers;
- in fabrics larger than a thousand switches, the 32-bit range `4200000000–4294967294`, about 95 million numbers.

Two allocation patterns are common in two-tier fabrics. The first is the one RFC 7938 §5.2.1 describes:

| Scheme | Spine ASNs | Leaf ASNs | Built-in valley protection? | Needs multipath relax? |
|---|---|---|---|---|
| **Shared spine ASN** | One ASN for all spines (e.g., `65000`) | Unique per leaf (`65101`, `65102`, …) | Yes (AS_PATH loop check) | No |
| **Unique spine ASNs** | Unique per spine (`65001`, `65002`, …) | Unique per leaf (`65101`, `65102`, …) | No (must enforce leaf export policy) | Yes |

Both patterns work, and both appear in production networks. With unique spine ASNs, the `AS_PATH` attribute shows which spine advertised a route, which is useful in multi-pod fabrics. But they need two extra safeguards: multipath relax for ECMP, and strict leaf export policies to block valley routes. Both come later in this lesson.

<details class="deeper"><summary>Going deeper: ASN plans for multi-pod fabrics</summary>

RFC 7938 §5.2.1 gives the reference plan for a five-stage fabric: one ASN for all the super-spines (its "Tier 1"), one ASN per pod's spines ("Tier 2"), and one ASN per leaf ("Tier 3"). The loop check then does two jobs: a pod's spines never accept a route that has already passed through their own pod, and the super-spines never accept a route back from below.

With 1,023 private 16-bit ASNs and thousands of leaves, operators run out. Two answers are common. The first is four-byte private ASNs, which give room for any fabric. The second reuses the same leaf ASNs in every pod (RFC 7938 §5.2.2). A leaf then needs `allowas-in`: permission to accept a route with its own ASN in the path, because another pod's leaf may share it. That knob also switches off the protection the loop check gives at the leaf, so it's set as narrowly as possible. RFC 7938 argues the design stays loop-free, because the spine and super-spine tiers still reject routes carrying their own ASNs.

Many fabrics built on FRRouting (FRR) avoid per-link addressing entirely with **BGP unnumbered**. Each session runs over the interface's IPv6 link-local address, discovered from router advertisements. It carries IPv4 routes with an IPv6 next hop (RFC 8950). Nothing changes in the decision process; only the configuration shrinks to "peer on interface swp1".

</details>

### RFC 8212: default deny on eBGP

Historically, some routers accepted and advertised all routes on an eBGP session by default. That caused accidental Internet route leaks. **RFC 8212 §3** changed the standard. An eBGP speaker MUST NOT accept routes from, or advertise routes to, an external peer unless an explicit import policy and export policy are configured. Modern network operating systems enforce this rule strictly. A session can reach the `established` state and still exchange zero routes until both policies are attached.

Precisely, RFC 8212 adds two sentences to BGP's decision process:

- Routes from an eBGP peer are not *eligible* for best-path selection without an import policy.
- Nothing is placed in the Adj-RIB-Out for an eBGP peer without an export policy. A router keeps its routes in Routing Information Bases (RIBs); the Adj-RIB-Out is the one kept per neighbor, the list of routes to send it.

The routes still arrive and can be listed as received; they just never become candidates. That's why the symptom is "established, 0 accepted" rather than a session error.

<details class="deeper"><summary>Going deeper: the six states a BGP session passes through</summary>

A BGP session is a small state machine (RFC 4271 §8.2.2). It runs over a Transmission Control Protocol (TCP) connection. The first message each side sends is a BGP OPEN message with its settings. Routes travel later, in BGP UPDATE messages. Knowing the states tells you where a broken session is stuck.

| State | What's happening | Stuck here usually means |
|---|---|---|
| Idle | Not trying yet, or waiting after an error before retrying | The neighbor is shut down, or no route to its address |
| Connect | Waiting for the TCP three-way handshake to port 179 to finish | Nothing answers on port 179: wrong address, filter, peer not configured |
| Active | The TCP attempt failed; listening and retrying | Same as Connect; the two often alternate |
| OpenSent | TCP is up; our OPEN is sent, waiting for theirs | The peer rejects us, often with a NOTIFICATION |
| OpenConfirm | Both OPENs are accepted; waiting for the first KEEPALIVE | Rare; a timer or one-way problem |
| Established | UPDATEs flow | Healthy, even if no routes are exchanged |

A peer rejects an OPEN with a NOTIFICATION message that names the reason (RFC 4271 §6.2). Three common reasons:

- the peer's AS number isn't the one configured (`Bad Peer AS`);
- the BGP identifier is not a valid unicast address (`Bad BGP Identifier`);
- the proposed hold time is 1 or 2 seconds (`Unacceptable Hold Time`).

After a NOTIFICATION the session drops back to Idle and retries.

</details>

```show
title: RFC 8212, established but silent until policies are attached
text: leaf1's eBGP session with spine1 is up, with no import or export policy yet.
simplifies: One session and one prefix; the OPEN and KEEPALIVE exchange that brings the session up is summarized.
stage:
  nodes:
    spine1: {at: [500, 40], label: AS65001}
    leaf1: {at: [250, 240], label: AS65101}
    leaf2: {at: [750, 240], label: AS65102}
  links: [leaf1-spine1, leaf2-spine1]
tables:
  "spine1: leaf1 session":
    columns: [item, value]
    rows:
      - [state, established]
      - [received routes, "0"]
simulate:
  - caption: The session is established and KEEPALIVEs flow, but leaf1 has no export policy, so under RFC 8212 it advertises nothing.
    send: [{from: leaf1, to: spine1, label: KEEPALIVE, color: "#1c7ed6"}]
    ports: {leaf1:spine1: {text: no policy, tone: warn}}
  - caption: The operator attaches an export policy on leaf1 that allows its loopback. leaf1 now sends an UPDATE.
    send: [{from: leaf1, to: spine1, label: "UPDATE 10.255.0.11/32", color: "#2b8a3e"}]
    ports: {leaf1:spine1: {text: export ok, tone: ok}}
  - caption: spine1 still needs its own import policy. With one attached it accepts the route and counts it.
    tables: {"spine1: leaf1 session": {set: [[received routes, "1"]]}}
```

```quiz
question: "leaf1's eBGP session to spine1 shows `established`, but spine1 has received 0 routes. What's the most likely cause?"
choices:
  - text: "No import or export policy is attached, so RFC 8212 default deny blocks the routes"
    correct: true
    why: "An eBGP speaker following RFC 8212 neither sends nor accepts routes until explicit policies say so, even on a working session."
  - text: "The hold timer hasn't expired yet"
    why: "The hold timer only matters for detecting a dead peer; it doesn't hold routes back on a healthy session."
  - text: "The two switches have the same ASN"
    why: "Equal ASNs would make it an Internal BGP (iBGP) session (or refuse it if configured as eBGP); it wouldn't explain an eBGP session up with zero routes."
```

```quiz
question: "Why does a link flap disturb less of an eBGP fabric than of a single-area link-state IGP?"
choices:
  - text: "Only the prefixes reachable across that link are withdrawn; other switches don't recompute the whole graph"
    correct: true
    why: "In eBGP each switch only hears changes to the routes that changed, while a link-state IGP floods the change and every router reruns SPF."
  - text: "eBGP sessions ignore link failures until the hold timer expires"
    why: "On a direct link, losing carrier tears the eBGP session down as soon as the interface goes down; eBGP reacts, it just reacts locally."
  - text: "eBGP has no routes for the failed link"
    why: "The routes learned over that link are exactly what gets withdrawn."
```

## ECMP, multipath relax, and 5-tuple hashing

`leaf1` learns `leaf2`'s loopback (`10.255.0.12/32`) through both `spine1` and `spine2`. Its BGP table, the RIB, now holds two valid paths. By default, BGP installs only **one** best path into the Forwarding Information Base (FIB), the table the switch forwards with (RFC 4271 §9.1.2.2). Here all the attributes tie: Local Preference, `AS_PATH` length, Origin, and Multi-Exit Discriminator (MED). So BGP breaks the tie on the lowest BGP router ID (`10.255.0.1 < 10.255.0.2`). `spine2` sits completely idle.

Raising the eBGP maximum-paths limit turns on **ECMP**: BGP may install several next hops in the FIB at once. But classic BGP multipath adds a strict requirement. Two paths only join the ECMP group if their `AS_PATH` attributes match **element for element**, not merely in length (RFC 7938 §6.2).

Consider a worked example with unique spine ASNs:

- Path via `spine1`: `AS_PATH [65001, 65102]`, length 2, next hop `10.0.1.1`.
- Path via `spine2`: `AS_PATH [65002, 65102]`, length 2, next hop `10.0.2.1`.

Both paths are two hops long, but `65001 ≠ 65002`. Strict BGP multipath rejects the second path and keeps `spine2` idle. **Multipath relax** loosens that single check. Paths with the **same `AS_PATH` length** then qualify for ECMP even when their ASN lists differ, provided Local Preference, Origin, and MED still tie. SR Linux calls the knob `allow-multiple-as`; FRRouting (FRR) calls it `as-path multipath-relax`.

```show
title: From one best path to an ECMP group on leaf1
text: leaf1's two paths to leaf2's loopback 10.255.0.12/32, step by step through the multipath rules.
simplifies: The table shows only the attributes that matter here; Local Preference, Origin and MED tie.
stage:
  nodes:
    spine1: {at: [300, 40], label: "AS65001 · 10.255.0.1"}
    spine2: {at: [700, 40], label: "AS65002 · 10.255.0.2"}
    leaf1: {at: [300, 260], label: AS65101}
    leaf2: {at: [700, 260], label: AS65102}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2]
tables:
  "leaf1: paths to 10.255.0.12/32":
    columns: [via, AS path, in FIB]
    rows:
      - [spine1, "65001 65102", "yes (best)"]
      - [spine2, "65002 65102", "no"]
simulate:
  - caption: Every attribute ties, so BGP's last tie-breaker picks the lower router ID, spine1's 10.255.0.1. Only that path enters the FIB.
    ports: {leaf1:spine2: {text: idle, tone: warn}}
  - caption: Maximum-paths is raised to 2. spine2's path still doesn't qualify, because 65002 65102 is not identical to 65001 65102.
    ports: {leaf1:spine2: {text: "idle · AS diff", tone: warn}}
  - caption: Multipath relax is turned on. Same length is now enough, and both next hops enter the FIB.
    ports: {leaf1:spine2: {text: ECMP, tone: ok}, leaf1:spine1: {text: ECMP, tone: ok}}
    tables: {"leaf1: paths to 10.255.0.12/32": {set: [[spine1, "65001 65102", "yes (ECMP)"], [spine2, "65002 65102", "yes (ECMP)"]]}}
```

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

Once `leaf1` installs both `spine1` and `spine2` in its FIB, it does not round-robin individual packets across them. Round-robin would send packet 1 via `spine1` and packet 2 via `spine2`. If one path had slightly more queueing delay, packets would arrive out of order and trigger Transmission Control Protocol (TCP) fast retransmits.

Instead, the switch hashes each packet's **5-tuple**: source IP, destination IP, IP protocol number, source port, and destination port. The hash, modulo the number of ECMP next hops, picks the uplink. Every packet of one TCP stream hashes to the same uplink and arrives in order. Meanwhile, hundreds of concurrent server flows spread evenly across every spine.

```show
title: The 5-tuple hash pins each flow to one spine
text: Three TCP flows from leaf1's rack to leaf2's rack; the bucket number is the hash modulo 2.
simplifies: Hash results are made up for the example; a real switch also mixes in a per-switch seed.
stage:
  nodes:
    spine1: [300, 40]
    spine2: [700, 40]
    leaf1: [300, 260]
    leaf2: [700, 260]
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2]
simulate:
  - caption: Flow A, source port 40001 to destination port 443, hashes to bucket 0, spine1.
    send: [{path: [leaf1, spine1, leaf2], label: "A · sport 40001 · b0", color: "#e8590c"}]
  - caption: Flow B, source port 40002, hashes to bucket 1, spine2. One changed port is enough to move a flow.
    send: [{path: [leaf1, spine2, leaf2], label: "B · sport 40002 · b1", color: "#c2255c"}]
  - caption: Flow A's next packet has the same 5-tuple, so it hashes to bucket 0 again and stays in order behind the first.
    send: [{path: [leaf1, spine1, leaf2], label: "A · next packet · b0", color: "#e8590c"}]
  - caption: Flow C also lands in bucket 0. With few flows the split is uneven; with hundreds it evens out.
    send: [{path: [leaf1, spine1, leaf2], label: "C · sport 40003 · b0", color: "#2b8a3e"}]
```

```mermaid
flowchart TD
  P["Packet 5-tuple<br/>src IP, dst IP, protocol,<br/>src port, dst port"] --> H["Hash function<br/>+ per-switch seed"]
  H --> B["Hash mod 2"]
  B -->|bucket 0| S1["spine1"]
  B -->|bucket 1| S2["spine2"]
```

<details class="deeper"><summary>Going deeper: hashing in real switches and in Linux</summary>

**What gets hashed is configurable.** Most switch chips can hash on the outer 5-tuple, on the inner headers of a tunnel, and on fields such as the ingress interface or IPv6 flow label. The Linux kernel, which forwards for FRR, hashes only source and destination address by default (`net.ipv4.fib_multipath_hash_policy = 0`). Policy 1 adds the protocol and ports (the 5-tuple), policy 2 uses the inner headers of an encapsulated packet, and policy 3 lets you choose the fields (`fib_multipath_hash_fields`).

**Weighted and consistent hashing.** RFC 7938 §6.3 and §6.4 describe two refinements. Weighted ECMP gives a path more buckets when it has more capacity, for example when one spine has lost a link. Consistent (resilient) hashing keeps flows on their path when another path is added or removed. The next-hop group is a table of, say, 128 buckets, and a failure reassigns only the dead path's buckets. Plain `hash mod N` recomputes every flow's path when N changes. Going from 4 paths to 3 moves most flows, including many whose spine never failed, and reorders their packets.

**How ECMP fails in practice.** A single heavy flow can't be split. So large storage replication, or artificial intelligence (AI) training traffic with few, huge flows, sees uneven links even on a healthy fabric. You see it as one uplink at 95 % utilization and its neighbor at 10 %, with no fault anywhere. The fixes are more flows (parallel streams), per-flowlet or per-packet spraying in newer hardware, or a different hash input.

</details>

```quiz
question: "leaf1 has maximum-paths 2 and multipath relax on. One large file copy between h1 and h2 is the only traffic. How much of each uplink does it use?"
choices:
  - text: "It all goes over one spine; the other uplink stays idle"
    correct: true
    why: "ECMP hashes per flow, and one flow has one 5-tuple, so it always lands in the same bucket."
  - text: "Half over each spine, packet by packet"
    why: "Switches don't round-robin packets, because uneven delays would reorder a TCP stream."
  - text: "It alternates spines every second to balance load"
    why: "The hash is stateless and fixed per 5-tuple; nothing moves a flow unless the set of next hops changes."
```

```quiz
question: "Maximum-paths is 2 but multipath relax is off. Paths via spine1 `[65001, 65102]` and spine2 `[65002, 65102]` tie on everything else. What's in leaf1's FIB?"
choices:
  - text: "Only the path via spine1, chosen by the lower router ID"
    correct: true
    why: "Classic multipath needs identical AS lists, so spine2's path is excluded and the router-ID tie-break picks spine1."
  - text: "Both paths, because maximum-paths is 2"
    why: "Maximum-paths is the upper limit; each path still has to qualify, and these differ in ASN."
  - text: "Only the path via spine2, because 65002 is higher"
    why: "ASN values aren't compared as numbers in best-path selection; the lower router ID wins the final tie."
```

## Valley routes and BGP path hunting

When a leaf uses an unrestricted export policy, it re-advertises routes learned from `spine1` right back up to `spine2`. Trace what happens to `leaf2`'s subnet `192.168.2.0/24`:

1. `leaf2` (AS `65102`) advertises `192.168.2.0/24` to `spine1` (`AS_PATH [65102]`).
2. `spine1` (AS `65001`) advertises it down to `leaf1` (`AS_PATH [65001, 65102]`).
3. `leaf1` (AS `65101`) advertises it back up to `spine2` (`AS_PATH [65101, 65001, 65102]`).

If `spine2` has a unique ASN (`65002`), it does not see `65002` in `[65101, 65001, 65102]` and accepts the 3-hop path as a valid backup route. That path dips down through `leaf1` and climbs back up to `spine1`: a **valley route**. RFC 7938 §5.1 points out that a well-planned ASN scheme, plus BGP's own loop check, is what keeps this kind of path out of the fabric.

```mermaid
flowchart LR
  S2["spine2 · 65002"] -.->|"valley [65101 65001 65102]"| L1["leaf1 · 65101"]
  L1 -.-> S1["spine1 · 65001"]
  S1 -.-> L2["leaf2 · 65102"]
  S2 -->|"direct [65102]"| L2
```

Valley routes cause two severe operational failures:

- **Transit through a top-of-rack switch:** If the direct `spine2–leaf2` link fails, `spine2` switches to the 3-hop valley route. It pushes inter-rack transit traffic down through `leaf1`, saturating a leaf switch sized only for its own rack.
- **BGP path hunting:** When `leaf2` fails completely, `spine2` withdraws the direct route. It then switches for a while to the stale valley route via `leaf1`, advertises it, and waits for `leaf1`'s withdrawal. That repeats across every leaf in the fabric. Each round adds updates, and time, before the prefix is finally gone (RFC 7938 §5.1, §7.2).

```show
title: Path hunting through a stale valley route
text: Spines have unique ASNs and leaf1 exports everything, so spine2 holds a valley backup for leaf2's 192.168.2.0/24.
simplifies: Three leaves; on a real fabric the hunt repeats once per leaf that leaked the route, which is what makes it slow.
stage:
  nodes:
    spine1: {at: [300, 40], label: AS65001}
    spine2: {at: [700, 40], label: AS65002}
    leaf1: {at: [150, 240], label: AS65101}
    leaf2: {at: [500, 240], label: AS65102}
    leaf3: {at: [850, 240], label: AS65103}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, leaf3-spine1, leaf3-spine2]
tables:
  "spine2: paths to 192.168.2.0/24":
    columns: [via, AS path, state]
    rows:
      - [leaf2, "65102", best]
      - [leaf1, "65101 65001 65102", backup (valley)]
simulate:
  - caption: leaf2 fails completely. spine2 loses its direct path.
    links: {leaf2:spine1: down, leaf2:spine2: down}
    tables: {"spine2: paths to 192.168.2.0/24": {del: [leaf2]}}
  - caption: Instead of giving up, spine2 promotes the stale valley path through leaf1 and advertises it to leaf3 as if leaf2 were still reachable.
    send: [{from: spine2, to: leaf3, label: "UPDATE · via valley", color: "#c92a2a"}]
    tables: {"spine2: paths to 192.168.2.0/24": {set: [[leaf1, "65101 65001 65102", "best (stale)"]]}}
  - caption: Only when spine1's withdrawal has reached leaf1, and leaf1 withdraws its copy, does spine2 finally withdraw the prefix. Each leaked copy adds another round of this.
    send:
      - {from: leaf1, to: spine2, label: WITHDRAW, color: "#c92a2a"}
      - {from: spine2, to: leaf3, label: WITHDRAW, color: "#c92a2a", at: 0.7}
    tables: {"spine2: paths to 192.168.2.0/24": {del: [leaf1]}}
```

Two defenses stop valley routing completely. First, a **shared spine ASN** (`65000` on every spine) lets BGP's built-in `AS_PATH` loop check discard `[65101, 65000, 65102]` automatically at `spine2`. Second, a **scoped leaf export policy** permits a leaf to advertise only its own loopback and local server prefixes, rejecting everything learned from a spine. Production fabrics typically enforce the leaf export policy even when spines share an ASN, as defense in depth.

<details class="deeper"><summary>Going deeper: why path hunting is slow, and the advertisement timer</summary>

Path hunting is a property of any path-vector protocol. When a prefix disappears, each router that held a backup path promotes it and advertises it before learning that the backup also depended on the dead prefix. In a full mesh of *n* routers, the number of messages before the network agrees the prefix is gone can grow very quickly with *n*.

BGP slows this down further with the **Minimum Route Advertisement Interval (MRAI)**: the minimum gap between two UPDATEs for the same prefix to the same neighbor. RFC 4271 §9.2.1.1 defines the timer, and §10 suggests 30 seconds for eBGP and 5 for Internal BGP (iBGP). So each round of hunting can cost up to one MRAI. Data center implementations lower it sharply, but the rounds still cost time and churn.

RFC 4271 lets MRAI apply to withdrawals too. But RFC 7938 §7.2 notes that the first UPDATEs carrying withdrawals after an event are commonly not delayed by it. That's why a fabric with no valley paths, where every spine simply withdraws, converges much faster than one that hunts.

</details>

```quiz
question: "Spines use unique ASNs and leaf1 exports every route. Which defense alone stops spine2 learning a valley path through leaf1?"
choices:
  - text: "A leaf export policy that advertises only leaf1's own loopback and server subnets"
    correct: true
    why: "If leaf1 never re-advertises spine-learned routes, spine2 has no valley path to learn."
  - text: "Enabling multipath relax on spine2"
    why: "Multipath relax only decides which equal-length paths share traffic; it doesn't filter routes."
  - text: "BGP's AS_PATH loop check on spine2"
    why: "spine2's ASN 65002 isn't in `[65101, 65001, 65102]`, so the loop check lets the route in; it only works with a shared spine ASN."
```

```quiz
question: "leaf2 fails. Why can a valley route make the fabric take seconds to converge?"
choices:
  - text: "spine2 falls back to the stale path through a leaf and advertises it, then waits for that leaf's withdrawal, round after round"
    correct: true
    why: "That's BGP path hunting: each leaked copy is tried before the prefix is finally withdrawn."
  - text: "spine2 has to wait for the 90-second hold timer"
    why: "leaf2's links went down, so the sessions drop at once; the delay is from trying stale alternatives."
  - text: "ECMP rehashing takes several seconds"
    why: "Rehashing happens in the forwarding hardware almost instantly; the delay is in the control plane."
```

## Timers, hold-time negotiation, and fast failure detection

A BGP session stays alive by exchanging periodic `KEEPALIVE` messages (RFC 4271 §4.2). During session setup, each peer proposes a **Hold Time** inside its `OPEN` message. Both peers compare the two proposed values and negotiate the **smaller** one as the active hold time (unless one peer proposes `0`, which disables keepalives). Each router then sends `KEEPALIVE` messages at one-third of the negotiated hold time.

| Setting | Default (RFC 4271) | Tightened fabric timers | With Bidirectional Forwarding Detection (BFD) |
|---|---|---|---|
| Keepalive / Hello | 30 s | 3 s | 50–300 ms |
| Detection time | 90 s | 9 s | 150–900 ms |
| Runs in | BGP control plane | BGP control plane | Hardware / dedicated process |

```figure
type: header
title: BGP OPEN message
note: "Layout from RFC 4271 §4.1, §4.2."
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

**Hard failures are easy.** On a direct copper or fiber link, pulling the cable drops carrier, and the interface goes down. With fast external fallover (tear down an eBGP session the moment its interface goes down), the session drops at once. How quickly that happens depends on the platform.

**Soft failures are the problem.** A unidirectional optical fault, a patch switch in between failing silently, or a wedged routing process all leave carrier up. With default `30 s / 90 s` timers, traffic hashes into a blackhole for up to 90 seconds.

Tightening BGP timers to `3 s / 9 s` cuts that window tenfold. Because BGP negotiates the lower value, configuring it on the leaves lowers both ends automatically. Going lower than `3 s / 9 s` in BGP itself is risky: a brief processor spike on the router can delay a `KEEPALIVE` and flap every BGP session at once.

For sub-second detection without risking control-plane flaps, fabrics pair moderate BGP timers with **BFD** (RFC 5880). BFD runs lightweight hellos in hardware or a dedicated fast path. When a set number of hellos in a row go missing (three in this lesson's examples), it tells BGP at once.

<details class="deeper"><summary>Going deeper: the BFD control packet and its timers</summary>

A BFD control packet is 24 bytes. For a single-hop session it is sent in User Datagram Protocol (UDP) to destination port 3784 (RFC 5881 §4, §5). Its IP Time to Live is 255, so a receiver can reject anything that crossed a router. Its main fields (RFC 5880 §4.1):

| Field | Size | Meaning |
|---|---|---|
| Version, Diagnostic | 3 + 5 bits | version 1; a code saying why the session last went down (1 = detection time expired, 3 = neighbor signaled down) |
| State | 2 bits | 0 AdminDown, 1 Down, 2 Init, 3 Up: the sender's view of the session |
| Detect Mult | 8 bits | how many intervals the receiver may miss before declaring down |
| My / Your Discriminator | 32 bits each | session IDs, so many sessions can share one address pair |
| Desired Min TX, Required Min RX | 32 bits each | intervals in microseconds |

The detection time on one side is the remote side's Detect Mult times the agreed interval, where the agreed interval is the larger of "how fast the remote wants to send" and "how fast I can receive". With 300 ms both ways and a multiplier of 3, the answer is 900 ms. A session comes up through a three-way handshake: Down → Init when it hears a Down peer, Init → Up when it hears a peer in Init or Up.

On hardware switches BFD usually runs on the line card or in the forwarding chip; on FRR it runs in the `bfdd` daemon, in software. That's why a software router can't safely go as low as a hardware switch: a scheduling hiccup in `bfdd` looks the same as a dead link.

</details>

```show
title: Hold-time negotiation in OPEN, then a silent failure
text: leaf1 proposes 9 s, spine1 proposes 90 s; later leaf1's packets to spine1 vanish while the link stays up.
simplifies: "One session. The silent failure was made with tc netem (100% loss on leaf1's side of the link) for this capture; TCP's own acknowledgments and a connection collision on reconnect are left out."
scene:
  type: ladder
  from: "two throwaway runs of dc-leaf-spine-underlay-fast-failover, captures on leaf1 and spine1 e1-1"
  parties: [{leaf1: "leaf1 (AS 65101)"}, {spine1: "spine1 (AS 65001)"}]
start: {mark: {leaf1: {text: "configured hold 9 s", tone: info}, spine1: {text: "configured hold 90 s", tone: muted}}}
simulate:
  - caption: "Each side proposes its own hold time in its OPEN message: spine1 90 s, leaf1 9 s."
    send:
      - {from: spine1, to: leaf1, label: "OPEN: hold time 90 s", time: "+13 ms", pdu: {proto: BGP OPEN, My AS: "65001", Hold Time: 90 s}, tag: [Hold Time]}
      - {from: leaf1, to: spine1, label: "OPEN: hold time 9 s", time: "+24 ms", pdu: {proto: BGP OPEN, My AS: "65101", Hold Time: 9 s}, tag: [Hold Time]}
  - caption: "Both pick the smaller value, 9 s, and send a KEEPALIVE every third of it, 3 s. Setting the timer on the leaf alone tightened both ends: spine1 reports negotiated-hold-time 9 with 90 still configured."
    send:
      - {from: leaf1, to: spine1, label: KEEPALIVE, time: "+25 ms"}
      - {from: spine1, to: leaf1, label: KEEPALIVE, time: "+37 ms"}
    mark: {leaf1: {text: "hold 9 s, every 3 s", tone: ok}, spine1: {text: "hold 9 s, every 3 s", tone: ok}}
  - caption: "Later, in a second run. Times from here count from the last KEEPALIVE spine1 hears from leaf1. 1.7 s after it, everything leaf1 sends toward spine1 starts to vanish, yet ethernet-1/1 still shows oper state up: no carrier loss, nothing tears the session down."
    send:
      - {from: leaf1, to: spine1, label: "KEEPALIVE (the last one heard)", time: "0 s"}
    mark: {leaf1: {text: "link up, sends lost", tone: warn}}
  - caption: "spine1 keeps sending KEEPALIVEs, and they arrive, but leaf1's TCP acknowledgments don't come back. spine1's TCP sends the same KEEPALIVE five more times, further apart each time."
    send:
      - {from: spine1, to: leaf1, label: "KEEPALIVE (unacknowledged)", time: "+3.04 s"}
      - {from: spine1, to: leaf1, label: "same KEEPALIVE, 5th TCP retry", time: "+6.39 s"}
  - caption: "No message from leaf1 for 9 s: spine1's hold timer expires. It sends a NOTIFICATION, Hold Timer Expired, and closes the connection. Both sides drop to connect, and every route through this link is withdrawn. With BFD at 300 ms x 3 this would have taken under a second."
    send:
      - {from: spine1, to: leaf1, label: "NOTIFICATION: Hold Timer Expired", time: "+8.66 s", pdu: {proto: BGP NOTIFICATION, Error: 4 Hold Timer Expired}, tag: [Error]}
    mark: {leaf1: {text: "connect (down)", tone: bad}, spine1: {text: "connect (down)", tone: bad}}
  - caption: "spine1 retries TCP every 1 to 8 s. Once the loss is removed, its next SYN is answered and fresh OPEN messages bring the session back up, 28 s after the last KEEPALIVE."
    send:
      - {from: spine1, to: leaf1, label: "TCP SYN, answered at last", time: "+27.96 s"}
      - {from: spine1, to: leaf1, label: "OPEN", time: "+27.96 s"}
    mark: {leaf1: {text: "established again", tone: ok}, spine1: {text: "established again", tone: ok}}
```

```quiz
question: "Why do fabrics pair BFD with 3 s / 9 s BGP timers rather than setting BGP itself to sub-second timers?"
choices:
  - text: "A brief CPU spike could delay a BGP KEEPALIVE and flap every session; BFD runs in a fast path that doesn't stall"
    correct: true
    why: "BGP keepalives are processed by the routing process; BFD runs in hardware or a dedicated process built for fast, steady hellos."
  - text: "BGP can't negotiate a hold time below 9 seconds"
    why: "BGP accepts hold times down to 3 seconds (or 0 for none); the problem is fragility, not a protocol limit."
  - text: "BFD replaces BGP's need for KEEPALIVEs entirely"
    why: "BGP still sends KEEPALIVEs; BFD only gives it a faster signal that the path is dead."
```

```quiz
question: "A cable is pulled on a direct leaf–spine link with default 30 s / 90 s timers and no BFD. How long until the session drops?"
choices:
  - text: "Milliseconds, because the interface loses carrier"
    correct: true
    why: "Losing carrier takes the interface down and the eBGP session over it with it; the hold timer only matters when carrier stays up."
  - text: "Up to 90 seconds, the hold time"
    why: "That's the soft-failure case, a one-way optic or wedged process, where the link still looks up."
  - text: "30 seconds, one keepalive interval"
    why: "Missing one keepalive never drops a session; and here the interface itself goes down first."
```

## Seen in a running lab

In `dc-leaf-spine-underlay-ecmp-multipath-relax`, the spines use different ASNs (`65001`,
`65002`), so `leaf1` needs both knobs from this lesson:

```text
A:leaf1# info network-instance default protocols bgp afi-safi ipv4-unicast
    admin-state enable
    multipath {
        allow-multiple-as true
        ebgp {
            maximum-paths 2
        }
    }
```

With them set, both paths to `leaf2`'s server subnet are used:

```text
A:leaf1# show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24
...
Network: 192.168.2.0/24
Received Paths: 2
  Path 1: <Best,Valid,Used,>
    Route source    : neighbor 10.0.1.1
    Route Preference: MED is -, No LocalPref
    BGP next-hop    : 10.0.1.1
    Path            :  i [65001, 65102]
    Communities     : None
  Path 2: <Best,Valid,Used,>
    Route source    : neighbor 10.0.2.1
    Route Preference: MED is -, No LocalPref
    BGP next-hop    : 10.0.2.1
    Path            :  i [65002, 65102]
    Communities     : None
...
A:leaf1# show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
...
| 192.168.2.0/24             | 0     | bgp        | bgp_mgr              | True     | default  | 0       | 170        | 10.0.1.0/31 (in | ethernet-1/1.0  |                 |                 |
|                            |       |            |                      |          |          |         |            | direct/local)   | ethernet-1/2.0  |                 |                 |
|                            |       |            |                      |          |          |         |            | 10.0.2.0/31 (in |                 |                 |                 |
|                            |       |            |                      |          |          |         |            | direct/local)   |                 |                 |                 |
...
```

The two AS paths have the same length but different first ASNs, exactly the worked example above;
`Used` on both means both joined the ECMP group. The route table confirms it: one BGP route with two next hops, resolved
over the two directly connected `/31` uplinks `ethernet-1/1.0` and `ethernet-1/2.0`. Its preference
is `170`; `info from state network-instance default protocols bgp preference` shows that as this
leaf's value for both eBGP and iBGP. The same lab's neighbor detail shows
the default timers this lesson warns about, `keepalive-interval 30` and `hold-time 90`, both
configured and negotiated.

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| eBGP session is `established`, but `received-routes` and `sent-routes` are both `0` | Missing import/export policy (RFC 8212 default deny) | BGP peer-group policy configuration and neighbor route counts |
| Both spine sessions are `established` and BGP holds 2 valid paths, but the FIB installs only 1 next hop | `maximum-paths` is still `1`, or `allow-multiple-as` is `false` with unique spine ASNs | BGP multipath state and IPv4 route-table next hops |
| A spine shows a 3-hop `AS_PATH` (`[leaf, spine, leaf]`) for another rack's prefix | Leaf export policy is too broad (`accept-all`) and spines use unique ASNs | Spine BGP table `AS_PATH` and leaf `sent-routes` count |
| A single flow uses only one spine even with ECMP active | Normal 5-tuple hashing (not a fault) | Test with multiple parallel flows (different TCP ports) and compare uplink counters |
| Soft link failure blackholes traffic for 90 seconds | Default BGP `30 s / 90 s` timers with no BFD | Negotiated BGP hold time and BFD session state |

## Check your understanding

1. A two-tier Clos fabric uses 64-port switches. Each leaf connects 16 ports to spines and 48 ports to servers. How many spines can the fabric hold, how many leaves at most, and what is the oversubscription ratio?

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
- `dc-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021): Using 31-Bit Prefixes on IPv4 Point-to-Point Links
- RFC 4271, A Border Gateway Protocol 4 (BGP-4): [§4.1](https://www.rfc-editor.org/rfc/rfc4271#section-4.1) message header format, [§4.2](https://www.rfc-editor.org/rfc/rfc4271#section-4.2) OPEN and KEEPALIVE, [§6.2](https://www.rfc-editor.org/rfc/rfc4271#section-6.2) OPEN message error handling, [§8.2.2](https://www.rfc-editor.org/rfc/rfc4271#section-8.2.2) the session state machine, [§9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2.2) best-path tie-breakers, [§9.2.1.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.2.1.1) MRAI, [§10](https://www.rfc-editor.org/rfc/rfc4271#section-10) BGP timers and suggested defaults
- [RFC 5880 §4.1](https://www.rfc-editor.org/rfc/rfc5880#section-4.1): Bidirectional Forwarding Detection (BFD)
- RFC 5881, BFD for IPv4 and IPv6 (Single Hop): [§4](https://www.rfc-editor.org/rfc/rfc5881#section-4) UDP port, [§5](https://www.rfc-editor.org/rfc/rfc5881#section-5) TTL 255
- [RFC 6996 §5](https://www.rfc-editor.org/rfc/rfc6996#section-5): Autonomous System (AS) Reservation for Private Use
- RFC 7938, Use of BGP for Routing in Large-Scale Data Centers: [§3.2.3](https://www.rfc-editor.org/rfc/rfc7938#section-3.2.3) five-stage Clos, [§4.3](https://www.rfc-editor.org/rfc/rfc7938#section-4.3) why eBGP, [§5.1](https://www.rfc-editor.org/rfc/rfc7938#section-5.1) valley routes, [§5.2.1](https://www.rfc-editor.org/rfc/rfc7938#section-5.2.1) ASN plan, [§5.2.2](https://www.rfc-editor.org/rfc/rfc7938#section-5.2.2) ASN reuse, [§6.2](https://www.rfc-editor.org/rfc/rfc7938#section-6.2) multipath, [§6.3](https://www.rfc-editor.org/rfc/rfc7938#section-6.3) and [§6.4](https://www.rfc-editor.org/rfc/rfc7938#section-6.4) weighted and consistent hashing, [§7.2](https://www.rfc-editor.org/rfc/rfc7938#section-7.2) path hunting and withdrawals
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212#section-3): Default External BGP (EBGP) Route Propagation Behavior without Policies
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950): Advertising IPv4 NLRI with an IPv6 Next Hop
- [ip-nexthop(8), iproute2](https://man7.org/linux/man-pages/man8/ip-nexthop.8.html): nexthop objects and `type resilient` groups
- [Linux kernel ip-sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy` and `fib_multipath_hash_fields`
