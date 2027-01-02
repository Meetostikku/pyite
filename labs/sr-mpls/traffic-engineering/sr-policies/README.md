# SR Policies, segment lists, and Binding SIDs

## Introduction

**The story so far.** `srmpls-primer` tells why segment routing exists, and
`srmpls-reading-policies-and-flex-algo` tells the story of traffic engineering: how shortest paths
fill up, how Resource Reservation Protocol - Traffic Engineering (RSVP-TE) answered with tunnels
that every router on the path remembers, and how segment routing moved that state to the ingress.

**The problem this lab solves.** Plain routing sends all traffic along the lowest-metric path, so a
longer path next to it stays empty. To use it, someone has to pick a path for some of the traffic
and make packets follow it, without asking every router in between to remember that choice.

**Where it came from.** The answer in this series is the Segment Routing (SR) Policy, defined in
the SR Policy Architecture, Request for Comments (RFC) 9256, published in July 2022. Its
requirement, that a new path needs to be set up only at the headend, goes back to segment routing's
problem statement, RFC 7855 (May 2016). The Concepts section compares the two approaches on this
lab's network.

**Where this lab fits.** This is the first of three labs in the SR traffic engineering series,
after the fast reroute labs that end with `srmpls-ti-lfa-bfd-failover`. Here you build one policy with an
explicit path and a Binding Segment Identifier (BSID), a label that stands for the whole policy. The
next labs, `srmpls-traffic-engineering-candidate-paths` and
`srmpls-traffic-engineering-color-steering`, add a backup path and steer Border Gateway Protocol
(BGP) routes into the policy.

## Before you start

- `srmpls-reading-policies-and-flex-algo`: the Segment Routing (SR) Policy architecture, candidate paths, Binding Segment Identifiers (SIDs), and first-segment Penultimate Hop Popping (PHP) reduction.
- `srmpls-ti-lfa-bfd-failover`: SR-MPLS Node-SID stacks and Multiprotocol Label Switching (MPLS) Label Forwarding Information Base (LFIB) tables.
- `bgp-policy-communities-communities-localpref`: Border Gateway Protocol (BGP) route-maps and extended communities.

## Scenario

Six FRRouting (FRR) routers form a Segment Routing over MPLS (SR-MPLS) core with two planes, north and south. The headend, `r1`, is the router that writes the labels; it serves `h1`. The tailend, `r5`, is where the path ends. It hosts two services: Bulk (`h2`, `192.168.2.0/24`) and Gold (`h3`, `192.168.3.0/24`). Both sit behind the same BGP next hop, `10.255.0.5`.

Three things already run: Intermediate System to Intermediate System (IS-IS) Level 2, SR-MPLS, and internal BGP (iBGP). SR-MPLS uses the Segment Routing Global Block (SRGB) `16000–23999` and Node Segment Identifiers (Node-SIDs) `1–6`.

Right now all traffic takes the cheaper north plane (`r1–r2–r3–r5`, cost `30`). The south plane (`r1–r4–r6–r5`, cost `60`) sits idle. In this lab you build your first Segment Routing Traffic Engineering (SR-TE) Policy on `r1`. It gets a Binding SID (BSID), and the core routers hold no state for it at all.

| Node | Role | Loopback | Node-SID | Plane (metric/link) |
|------|------|----------|----------|---------------------|
| `r1` | Headend (Provider Edge) | 10.255.0.1/32 | `1` (`16001`) | `eth1` → `r2` (10), `eth2` → `r4` (20) |
| `r2`, `r3` | North transit | `.2`, `.3` | `16002`, `16003` | North plane (total cost 30) |
| `r4`, `r6` | South transit | `.4`, `.6` | `16004`, `16006` | South plane (total cost 60) |
| `r5` | Tailend (Provider Edge) | 10.255.0.5/32 | `5` (`16005`) | Serves Bulk (`h2`) and Gold (`h3`) |

## Concepts for this lab

**What SR-TE changes compared with Resource Reservation Protocol Traffic Engineering (RSVP-TE).** Plain Interior Gateway Protocol (IGP) routing always forwards along the lowest-metric path. Here that is the north plane (`r1–r2–r3–r5`, total cost `30`), so the south plane (`r1–r4–r6–r5`, cost `60`) goes unused.

Traditional MPLS Traffic Engineering moved traffic off that path with RSVP-TE (Request for Comments (RFC) 3209). It signaled soft-state `Path` and `Resv` messages hop by hop across every transit router.

Picture a full mesh of `100` Provider Edge (PE) routers. That is nearly `10,000` Label Switched Paths (LSPs) across the network. Each midpoint holds, and periodically refreshes, state for every LSP that happens to cross it, and the total grows with the square of the number of edge routers (`O(N²)`). A published scaling study found that this concentrates state in the core, where memory use rises in direct proportion to the LSPs ([RFC 5439 §1.1, §2.1](https://www.rfc-editor.org/rfc/rfc5439.html#section-2.1)).

**The Segment Routing Policy Architecture (RFC 9256) removes midpoint tunnel state completely.** The core routers (`r2`, `r3`, `r4`, `r6`) run only plain IS-IS SR-MPLS. They know nothing about individual engineered tunnels. Instead, **headend `r1`** writes the whole engineered path as an ordered MPLS label stack, the **segment list**, and pushes it onto each packet at ingress. Every transit router just does its normal SR-MPLS swap or pop on the top label.

It's like the difference between booking a table at every stop of a road trip and carrying written directions. With directions, nobody along the way has to know you're coming. But nobody has kept a table for you either:

- **You gain** a change that happens in one place. The requirements for segment routing say that a new policy needs to be applied only at the headend, with no delay for programming the routers along the path ([RFC 7855 §3.3.1.2.2](https://www.rfc-editor.org/rfc/rfc7855.html#section-3.3.1.2.2)).
- **You lose** the check at each hop. An RSVP-TE router compares the bandwidth a tunnel asks for with what it has left, and can refuse it ([RFC 3209 §4.7.3](https://www.rfc-editor.org/rfc/rfc3209.html#section-4.7.3)). In this lab the south transit routers can't refuse, because nothing ever asks it.
- **You pay** in header bytes: 4 for every label the headend pushes, on every packet.

So SR-TE didn't simply replace RSVP-TE. RFC 7855 §1 says segment routing is meant to complement existing traffic engineering, where an operator needs signaling and path state out of the core.

Step through the difference on this lab's two planes: the IGP sends everything north, and only the headend can send a packet south.

```show
title: The IGP path, and an engineered path with no core state
text: Step through h1's traffic on the IGP shortest path, then on a segment list pushed by r1.
simplifies: The segment list here pins the south plane for illustration; this lab's own policy uses the north plane first. SRGB base 16000.
tables:
  "SR-TE state per router":
    columns: [router, policies held]
    rows:
      - [r1, "0"]
      - ["r2, r3, r4, r6", "0"]
simulate:
  - caption: The IGP picks the lowest metric, the north plane (cost 30), for everything sent to r5. The south plane (cost 60) sits idle.
    send: [{path: [h1, r1, r2, r3, r5], label: "16005", color: "#e8590c"}]
  - caption: To use the south plane, r1 alone gets a policy and pushes 16006 · 16005. r4 pops 16006 as the hop before r6, and r6 pops 16005 as the hop before r5.
    tables: {"SR-TE state per router": {set: [[r1, "1"]]}}
    send: [{path: [h1, r1, r4, r6, r5], label: "16006 · 16005", color: "#2b8a3e"}]
  - caption: The core routers still hold zero policies. They only ran their ordinary IS-IS label operations.
```

**The SR Policy hierarchy (RFC 9256 §2.1–§2.5).** An SR Policy works in one direction only (it is **unidirectional**). Its headend knows it by three values, **`<Headend, Color, Endpoint>`**:

- **Headend:** the router that holds the policy and pushes the stack (`r1`, `10.255.0.1`).
- **Color:** a 32-bit number that stands for an intent, such as "Gold" (`100`).
- **Endpoint:** the tailend's Internet Protocol (IP) address (`r5`, `10.255.0.5`).

Why a color, when a name would be easier to read? Because a BGP route can carry the same number and so ask for the policy by itself. That is how a later lab steers Gold. RFC 9256 allows a symbolic name as a user-friendly attribute for debugging. A policy name may identify the policy only when the naming scheme ensures uniqueness, and a candidate path's name must never be used as its identifier ([RFC 9256 §2.1, §2.6](https://www.rfc-editor.org/rfc/rfc9256.html#section-2.1)). The number has no built-in meaning. "100 is Gold" is an agreement that you have to write down and keep.

A policy holds one or more **candidate paths**: different ways it could reach the endpoint. Each one is named by `<Protocol-Origin, Originator, Discriminator>` and has a 32-bit **preference** (default `100`). Each candidate path points to one or more **segment lists**. A segment list is an ordered list of SIDs, numbered by `index`: `index 10` is the top label and `index 20` sits beneath it.

Not every candidate path is usable. Before using one, the headend runs a **validity check (RFC 9256 §5.1)**. For a list of plain labels like this lab's, the test that matters is whether the **first segment** resolves in the headend's own LFIB. (An empty list or a weight of 0 fails too.)

It makes sense: the first segment decides which interface the packet leaves on, so without it the headend can't send anything. The later labels are not checked. They belong to other routers' instructions, and the headend has to trust them.

Among all valid candidate paths, the one with the highest preference becomes active.

```mermaid
flowchart TD
  P["SR Policy: &lt;r1, color 100, 10.255.0.5&gt;"] --> CP["Candidate Path: BACKUP (pref 100)"]
  CP --> SL["Segment List VIA-NORTH: [16002, 16005]"]
  SL --> LFIB["LFIB BSID 24001 → 10.0.1.1, label 16005"]
```

Step through the validity check behind the status that `pathd`, FRR's SR-TE daemon, shows for a candidate path.

```show
title: A candidate path is valid if its first segment resolves
text: Step through VIA-NORTH being checked, then a list whose first label doesn't exist.
simplifies: Only the first-segment check is shown, as FRR does it. The second list is hypothetical, for comparison.
tables:
  "r1: policy (100, 10.255.0.5)":
    columns: [candidate path, first segment, "in r1's LFIB?", status]
    rows: []
simulate:
  - caption: BACKUP uses VIA-NORTH, 16002 then 16005. r1 looks up 16002 in its LFIB and finds r2's Node-SID via 10.0.1.1.
    tables: {"r1: policy (100, 10.255.0.5)": {set: [[BACKUP, "16002", "yes, via eth1", Active]]}}
    send: [{path: [r1, r2, r3, r5], label: "VIA-NORTH", color: "#2b8a3e"}]
  - caption: If the first label were 16099, which no router advertises, r1 couldn't resolve it. The candidate path would be invalid, and with no other valid path the policy would go down.
    tables: {"r1: policy (100, 10.255.0.5)": {set: [[BACKUP, "16099", "no", "Inactive"]]}}
```
```show
title: "A higher-preference path that doesn't resolve, tried on FRR"
text: "A throwaway run of this lab after Task 1: a second candidate path, TRY-BAD at preference 200, was added with first segment 16099, a label no router advertises."
scene:
  type: table
  from: "throwaway run of srmpls-traffic-engineering-sr-policies: sr-te policy, mpls table on r1"
simplifies: "The segment list BAD-FIRST (16099, then 16005) was made up for this test; only its first label matters."
tables:
  "r1: policy (100, 10.255.0.5), BSID 24001":
    columns: [candidate path, preference, first segment, in LFIB, selected]
    rows:
      - [BACKUP, "100", "16002", "yes, via 10.0.1.1", "yes"]
simulate:
  - caption: "After Task 1 there is one candidate path. Its first label, 16002, is in r1's label table (via 10.0.1.1 on eth1), so it is valid and selected. The policy is Active."
    mark: {"r1: policy (100, 10.255.0.5), BSID 24001": {BACKUP: ok}}
  - caption: "Add TRY-BAD at preference 200. r1 has no entry at all for 16099: show mpls table 16099 prints nothing."
    tables: {"r1: policy (100, 10.255.0.5), BSID 24001": {set: [[TRY-BAD, "200", "16099", "no", "?"]]}}
    mark: {"r1: policy (100, 10.255.0.5), BSID 24001": {TRY-BAD: {in LFIB: bad}}}
  - caption: "RFC 9256 §2.9 selects the best valid path, which would be BACKUP. FRR 10.4 instead marked TRY-BAD as selected and set the whole policy Inactive: BSID 24001 left r1's label table, though BACKUP was still valid."
    tables: {"r1: policy (100, 10.255.0.5), BSID 24001": {set: [[BACKUP, "100", "16002", "yes, via 10.0.1.1", "no"], [TRY-BAD, "200", "16099", "no", "yes: policy Inactive"]]}}
    mark: {"r1: policy (100, 10.255.0.5), BSID 24001": {TRY-BAD: {selected: bad}, BACKUP: {selected: warn}}}
```


The second card surprises people who know the RFC, and the FRR 10.4.1 source explains it. We read the code for this; the run above shows only the result. FRR splits the work between two daemons. One, `pathd`, ranks the candidate paths by preference and passes on a single segment list, without looking up any label. The other, Zebra, owns the label table, tries the first label, and reports "up" or "down". A "down" doesn't start a new ranking ([pathd.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pathd/pathd.c), [zebra_srte.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_srte.c)). So on this version, check that a new path resolves before you give it the highest preference.

**The Binding SID: one label for the whole policy (RFC 9256 §6; RFC 8402 §5).** Every active SR Policy is bound to a local **BSID**. It is an MPLS label in the headend's LFIB that stands for the entire policy. A packet steered into `<color 100, endpoint 10.255.0.5>`, or one that arrives on the wire with top label `24001`, is forwarded on the active candidate path's segment list. `24001` stays the same when the active candidate path changes later, as long as every candidate path names that same BSID (RFC 9256 §6.2 says the BSID may change when a different path becomes active).

Think of a company's main phone number. Callers keep one number, and the company decides who answers. If callers had each employee's direct number, every staff change would break something. In the same way, whoever uses the BSID isn't affected when the path behind it changes; only the router that holds the policy is updated ([RFC 8402 §5](https://www.rfc-editor.org/rfc/rfc8402.html#section-5)). The cost is one more label on the headend that must stay unique, and that callers can't see where they end up.

The BSID must be a label nothing else on `r1` uses. So a local label like this one stays out of the SRGB (`16000–23999`), where the global Node-SIDs live. It also can't be one of the Segment Routing Local Block (SRLB, `15000–15999`) labels that FRR has already handed to Adjacency SIDs (Adj-SIDs).

That second rule is about avoiding a clash, not about the block itself. The RFCs actually point the other way: RFC 8402 §5 says a local BSID should come from the SRLB. RFC 9256 §6.2 lets a headend check that an operator-specified BSID lies there, and says only dynamically bound ones should come from outside it. Here you assign **`24001`**, a free label above both blocks.

## Stateless core traffic engineering

Time to build it. You create policy `<color 100, endpoint 10.255.0.5>` on `r1`, with BSID `24001`. It gets one candidate path, `BACKUP` (`preference 100`), which uses the explicit segment list `VIA-NORTH` (`16002, 16005`).

Step through a packet in the policy. Only r1 knows the policy exists; every other router just follows its normal labels.

```show
title: Stateless core forwarding with an explicit SR-TE segment list
text: Step through BSID 24001 on r1 and the ordinary swap and PHP operations in the core.
simulate:
  - caption: r1 steers the packet into policy (color 100, endpoint 10.255.0.5) through BSID 24001. VIA-NORTH lists 16002 then 16005, but r2 is r1's direct neighbor and would pop 16002 at once, so r1 pushes only 16005 out eth1.
    send:
      - {from: r1, to: r2, label: "BSID 24001 → [16005] (pref 100)", color: "#1c7ed6", pdu: {proto: MPLS + IPv4, label: "16005, S=1", policy: "color 100, BSID 24001"}, tag: [label]}
  - caption: r2 holds no policy state. It looks up 16005 in its IS-IS LFIB, the same entry any packet for r5 uses, and swaps it unchanged toward r3.
    send:
      - {from: r2, to: r3, label: "SWAP 16005→16005", color: "#1c7ed6", pdu: {proto: MPLS + IPv4, label: "16005, S=1"}, tag: [label]}
  - caption: r3 is the hop before r5, so it pops the label (PHP) and r5 receives plain IPv4. No core router stored anything for this policy.
    send:
      - {from: r3, to: r5, label: "PHP POP → IPv4", color: "#1c7ed6", pdu: {proto: IPv4, label: none}}
```

**Predict.** `VIA-NORTH` lists two labels: `16002` for `r2`, then `16005` for `r5`. Yet the card above shows `r1` pushing only `16005`. Before you read on, why do you think `r1` can leave `16002` off without changing the path? Hint: `r2` is `r1`'s direct neighbor. What would change if the list started with `r3`'s label, `16003`, instead?

**Task 1.** On `r1`, configure FRR's SR-TE daemon, `pathd`, under `segment-routing` → `traffic-eng`. You add three things: the explicit segment list `VIA-NORTH` (`16002`, `16005`), the policy `color 100 endpoint 10.255.0.5` with `binding-sid 24001`, and the `BACKUP` candidate path at `preference 100`:

```on:r1
configure terminal
segment-routing
 traffic-eng
  segment-list VIA-NORTH
   index 10 mpls label 16002
   index 20 mpls label 16005
  exit
  policy color 100 endpoint 10.255.0.5
   binding-sid 24001
   candidate-path preference 100 name BACKUP explicit segment-list VIA-NORTH
  exit
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    segment-routing
     traffic-eng
      segment-list VIA-NORTH
       index 10 mpls label 16002
       index 20 mpls label 16005
      policy GOLD-TO-R5
       color 100 end-point ipv4 10.255.0.5
       binding-sid mpls 24001
       candidate-paths
        preference 100
         explicit segment-list VIA-NORTH
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
junos:
  cmd: |
    set protocols source-packet-routing segment-list VIA-NORTH hop1 label 16002
    set protocols source-packet-routing segment-list VIA-NORTH hop2 label 16005
    set protocols source-packet-routing source-routing-path GOLD-TO-R5 to 10.255.0.5
    set protocols source-packet-routing source-routing-path GOLD-TO-R5 color 100
    set protocols source-packet-routing source-routing-path GOLD-TO-R5 binding-sid 24001
    set protocols source-packet-routing source-routing-path GOLD-TO-R5 primary VIA-NORTH
  doc: https://apps.juniper.net/feature-explorer/feature/4152
sros:
  cmd: |
    configure router segment-routing sr-policies static-policy "GOLD-TO-R5"
     color 100
     endpoint 10.255.0.5
     preference 100
     segment-list 1
  doc: https://documentation.nokia.com/sr/22-10/books/Segment%20Routing%20and%20PCE%20User%20Guide/segment-rout-with-mpls-data-plane-sr-mpls.html
```

Now look at the policy, and at the BSID's entry in `r1`'s LFIB:

```on:r1
show sr-te policy
show sr-te policy detail
show mpls table
```

```vendors
ios-xr:
  cmd: |
    show segment-routing traffic-eng policy detail
    show mpls forwarding
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
```

Policy `<color 100, endpoint 10.255.0.5>` is `Active`. `24001` appears in `show mpls table` as type `SR-TE`, via `10.0.1.1` (`r2`), with outbound label `16005`:

```text
 Endpoint    Color  Name  BSID   Status
 ----------------------------------------
 10.255.0.5  100          24001  Active

 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 24001          SR-TE       10.0.1.1  16005
```

### What happened

Two FRR daemons worked together. `pathd` owns the SR-TE policy state. It hands the Binding SID and the chosen segment list to `zebra`, which resolves the first label, programs the Linux kernel's MPLS forwarding table, and reports back whether it worked. Each command shows one side of that:

- **`show sr-te policy`** shows the policy key (**`Endpoint: 10.255.0.5`**, **`Color: 100`**), its **`BSID`** (`24001`), and **`Status: Active`**. Active means the first segment of the selected candidate path resolved.
- **`show sr-te policy detail`** marks the active candidate path with `*`, next to its **`Preference`**. **`Type: explicit`** means a static segment list. **`Protocol-Origin: Local`** means it came from local Command-Line Interface (CLI) configuration.
- **`show mpls table`** lists `24001` with **`Type: SR-TE`**, **`Nexthop: 10.0.1.1`** (`r2`), and **`Outbound Label: 16005`**.

See `srmpls-reading-policies-and-flex-algo` for the full architecture.

**Why only one label: first-segment PHP reduction (RFC 9256 §8.3).** When `pathd` handed over `VIA-NORTH` (`[16002, 16005]`), Zebra looked up the first segment, `16002` (`r2`'s Node-SID), in its LFIB. `r2` is directly connected to `r1` on `eth1`. So `16002` resolves to nexthop `10.0.1.1` with PHP (`implicit-null`, label `3`): `r1` is already the hop before `r2`. Pushing `16002` only to pop it before sending on `eth1` would waste 4 bytes of MPLS header.

So Zebra leaves `16002` off and installs `24001 → 10.0.1.1 outLabel 16005` in the kernel MPLS table. The path stays exactly the same.

If the first segment were a router that is not adjacent, such as `r3` (`16003`), `r1` would keep `16003` on top of the stack. RFC 9256 §8.3 describes the same two cases: the first segment is left off when it is an adjacency or a neighbor's Prefix-SID that allows PHP, and is kept otherwise.

Step through what becomes of the list `pathd` hands over for BSID 24001, then a packet using it.

```show
title: VIA-NORTH becomes 24001 → 10.0.1.1, push 16005
text: Step through first-segment PHP reduction on r1 and the packet's labels at each hop.
simplifies: Only the forward direction is shown. The packet is drawn entering the policy at r1.
tables:
  "r1 LFIB":
    columns: [inbound, type, nexthop, outbound]
    rows:
      - ["16002", SR (IS-IS), "10.0.1.1", implicit-null]
simulate:
  - caption: 16002 resolves to r2, a direct neighbor, with implicit-null. Pushing 16002 just to pop it would waste 4 bytes, so Zebra leaves it off when it installs 24001.
    tables: {"r1 LFIB": {set: [["24001", SR-TE, "10.0.1.1", "16005"]]}}
  - caption: Traffic in the policy leaves eth1 with one label, 16005. r2 swaps it as usual.
    send: [{path: [r1, r2, r3], label: "16005", color: "#2b8a3e"}]
  - caption: r3 is the hop before r5, so it pops 16005 and r5 receives plain IPv4.
    send: [{path: [r3, r5], label: "IP", color: "#2b8a3e"}]
```

The same packet, header by header. Each label is one 4-byte label stack entry between the Ethernet header and the IPv4 header (RFC 3032 §2.1). It holds a 20-bit label, 3 Traffic Class bits, the Bottom-of-Stack bit (S) and an 8-bit Time to Live (TTL). With the shortcut, `r1` pushes one entry, not two:

```figure
type: stack
title: A packet steered into BSID 24001, hop by hop on the north plane
note: "Encapsulation from RFC 3032; leaving off the first segment from RFC 9256 §8.3."
layers:
  - {name: Ethernet, bytes: 14}
  - {name: MPLS label, bytes: 4}
  - {name: IPv4, bytes: 20}
hops:
  - {at: "r1 → r2", values: {MPLS label: "16005, S=1", IPv4: "dst 10.255.0.5"}}
  - {at: "r2 → r3", values: {MPLS label: "16005, S=1", IPv4: "dst 10.255.0.5"}}
  - {at: "r3 → r5", values: {IPv4: "dst 10.255.0.5"}, drop: [MPLS label]}
```

`r2` swaps `16005` for `16005`. Why the same value? Each router computes a Node-SID's label as its own SRGB base plus the SID's index (RFC 8660 §2.4). Every router here uses the same SRGB, as RFC 8402 §2 strongly recommends, so the label stays the same from hop to hop. `r3` is the penultimate hop for `16005` and pops it, so `r5` receives plain IPv4.

Had `r1` kept `16002` on top, the first hop would carry two entries, 8 bytes, only for `r2` to pop the outer one. The difference matters more than the bytes suggest. Every router has a **Maximum SID Depth** (MSD): the most labels it can push onto a packet, service labels included. IS-IS can advertise it to a headend that computes paths (Base MPLS Imposition MSD, RFC 8491 §5). A long explicit path can hit that limit. Dropping a segment the first hop would pop anyway makes room for one more useful one.

This is also a reason to write short lists. Each label pins one more point of the path and spends one more slot of that limit. RFC 7855 §3.3 says a long strict path is possible only if the headend supports it, and suggests joining shorter paths together otherwise ([RFC 7855 §3.3](https://www.rfc-editor.org/rfc/rfc7855.html#section-3.3)).

> **Think about it:** Suppose the `r1–r2` link failed. `16002` would no longer be a direct neighbor's label. Would `VIA-NORTH` still be valid, and would the first-segment shortcut still apply?

<details class="deeper"><summary>Going deeper: segment types, and what a BSID is for</summary>

**Segment types.** RFC 9256 §4 names eleven ways to write a segment in a list, Types A to K. This
lab uses **Type A**, a raw SR-MPLS label (`mpls label 16002`). The others describe a segment by
what it points at and let the headend look up the label: Type C is "the Prefix-SID of IPv4 prefix
10.255.0.2/32, algorithm 0", Type E and F name an adjacency by its local interface or by its two
link addresses. Raw labels are simple but fragile: if `r2`'s index changed, `VIA-NORTH` would
silently point somewhere else. Symbolic types survive renumbering, and they let the headend verify
each SID against its SR database (§5.1).

**Why a BSID.** The plain idea: a BSID turns a whole path into one label, so somebody else can use
the path without knowing it. RFC 8402 §5 names scalability, opacity and service independence, RFC 7855 §3.3 describes stitching sub-paths under single identifiers to shorten lists, and RFC 9256 §8.3 describes the expansion at the headend:

- **Opacity.** An upstream router or a customer's router pushes `24001` and never learns the
  segment list behind it, so the provider can change the path freely.
- **Stack depth.** A headend with a small Maximum SID Depth can push `[24001, VPN label]` and let
  `r1` expand `24001` into a longer list (stitching).
- **Stability.** When the active candidate path changes and all candidate paths name the same BSID
  (RFC 9256 §6.2.2), only the entry behind `24001` changes; anything pointing at `24001` is untouched.

When a packet arrives with `24001` on top, `r1` pops it and pushes the active segment list, with
the same first-segment PHP shortcut you see in this lab (§8.3).

**The other side of opacity.** A labeled packet has no second choice. If the policy behind a BSID
becomes invalid, the BSID normally leaves the forwarding table, and packets that arrive with it are
dropped (§8.3). A BGP route that was steered into the same policy can be resolved over the IGP
instead. So a router that pushes somebody else's BSID also needs a way to learn that the policy is
down.

</details>

<details class="deeper"><summary>Going deeper: how RSVP-TE state behaves, and what happens when both run together</summary>

**Soft state.** RSVP-TE state isn't stored once and kept. Neighbors repeat their signaling
messages, and state that isn't refreshed is removed. RFC 5439 §2.3 describes a refresh for each LSP,
commonly every 30 seconds in each direction. It adds that later extensions remove nearly all of that
load in a stable network. So the count of LSPs is the lasting cost, more than the refreshes
([RFC 5439 §2.3](https://www.rfc-editor.org/rfc/rfc5439.html#section-2.3)).

**Living together.** An operator can move to SR-TE step by step and run both in one core. The catch is
bandwidth. RSVP-TE counts only its own reservations, and SR reserves nothing, so RSVP-TE may place a
tunnel on a link that SR traffic has already filled. RFC 8426 (July 2018) lists ways out: give each a
fixed share of the links, let one controller place both, or have each router measure the SR traffic and
lower the bandwidth it offers to RSVP-TE
([RFC 8426 §1, §3](https://www.rfc-editor.org/rfc/rfc8426.html#section-3)).

</details>

<details class="deeper"><summary>Going deeper: FRR 10.4 pathd policy name caveat</summary>

Interactive `vtysh` accepts an optional `name <WORD>` line directly under `policy color ... endpoint ...`. But in our runs with FRR 10.4.1, loading a policy `name` through `vtysh -f` crashed `pathd`; we did not trace the cause. That is the path `frr.conf` startup and `labctl solve` use. Candidate-path names (`name BACKUP` / `name PRIMARY`) work cleanly both interactively and in batch mode.

</details>

```quiz
question: "Why does r1's LFIB show 24001 with only one outbound label, 16005, although VIA-NORTH lists 16002 and 16005?"
choices:
  - text: "r2 is directly connected with implicit-null for 16002, so Zebra sends out eth1 and skips pushing a label r1 would pop anyway"
    correct: true
    why: "First-segment PHP reduction: the first segment just means 'out this interface', so it costs no header bytes."
  - text: "FRR can push only one label for SR-TE"
    why: "The next lab pushes two labels, 16006/16005, for VIA-SOUTH."
  - text: "16002 failed validation and was dropped"
    why: "If the first segment failed validation the whole candidate path would be invalid, not trimmed."
```

```quiz
question: "Why does this lab pick BSID 24001, a label outside both the SRGB (16000–23999) and the SRLB (15000–15999)?"
choices:
  - text: "It can't clash there with a Node-SID, or with an Adj-SID that FRR has already taken from the SRLB"
    correct: true
    why: "24001 must mean only 'this policy' on r1. Staying above both blocks is the lab's simple way to be sure. It isn't a rule: RFC 8402 §5 says a local BSID should come from the SRLB, as long as the label is free."
  - text: "Because BSIDs must be advertised globally like Node-SIDs"
    why: "A BSID is local to the headend; it just must not clash with a label already in use."
  - text: "Because labels above 24000 are faster"
    why: "Label values don't affect forwarding speed."
```

```quiz
question: "Which routers needed SR-TE configuration for this policy to work?"
choices:
  - text: "Only r1, the headend"
    correct: true
    why: "r2 and r3 forward on 16005 with the entries IS-IS already built; they never learn the policy exists."
  - text: "r1 and r5, both ends of the policy"
    why: "A policy is identified by its headend, color and endpoint, so it lives on the headend only; r5 needs nothing for r1's policy."
  - text: "Every router on the path"
    why: "That would be RSVP-TE's midpoint state, which SR-TE removes."
```

## Summary

- RSVP-TE keeps state for every tunnel on every router it crosses. SR-TE writes the path into the packet at the headend, so the core holds no policy state.
- The price is that no router checks bandwidth along the way, and that each pushed label costs 4 bytes in every packet.
- An SR Policy is identified by its headend, color and endpoint. The color is a number that you give a meaning to.
- A policy holds candidate paths, each with a preference and at least one segment list. The highest-preference valid path should be active.
- For plain labels, validity means that the headend can resolve the first segment. The later labels are not checked.
- FRR 10.4.1 ranks paths before anything looks up a label, so a high-preference path that doesn't resolve took the whole policy down in our run.
- The Binding SID is one local label that stands for the whole policy. Whoever uses it isn't affected when the path behind it changes.
- You built a policy with Binding SID 24001 and a two-label list. Only 16005 is pushed, because the first label names a direct neighbor and is left off.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Headend | The router that holds the policy and pushes the label stack | Scenario |
| Endpoint | The address of the router where the policy ends, the tailend | Concepts for this lab |
| Color | A 32-bit number that stands for an intent, such as "Gold" | Concepts for this lab |
| Segment list | An ordered list of SIDs that describes the path; the lowest index is the top label | Concepts for this lab |
| Candidate path | One way the policy could reach its endpoint, with its own preference | Concepts for this lab |
| Preference | The 32-bit number that ranks valid candidate paths; the default is 100 | Concepts for this lab |
| Validity check | The headend's test before it uses a path; here, whether the first segment resolves | Concepts for this lab |
| Binding SID (BSID) | A local label in the headend's table that stands for the whole policy | Concepts for this lab |
| First-segment PHP reduction | Leaving off a first label that names a direct neighbor and would be popped at once | What happened |
| Maximum SID Depth (MSD) | The most labels a router can push onto a packet | What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-traffic-engineering-sr-policies
```

## Security lens

- A BSID (`24001`) is a live MPLS label in `r1`'s LFIB. If an untrusted edge link accepts labeled MPLS frames, an attacker can send packets with label `24001` straight into the premium Gold SR-TE tunnel.
- A compromised Path Computation Element (PCE), or operator, could push a bogus segment list. Traffic steered into `<color 100, endpoint 10.255.0.5>` would then be silently diverted through an eavesdropping midpoint, without any IP route changing.
- Notice it: `show sr-te policy detail` shows an unexpected `Protocol-Origin` or segment list, and `show mpls table` lists unexpected `SR-TE` BSID entries.
- Stop it: drop labeled MPLS frames on all customer-facing interfaces, authenticate Path Computation Element Communication Protocol (PCEP) sessions with Transport Layer Security (TLS), and audit `show sr-te policy` against intended configuration.

## Further consideration

1. **SR-TE vs RSVP-TE scaling and admission control:** Removing `O(N²)` midpoint state is a main reason to choose SR-TE over RSVP-TE. Yet that state is also what gave RSVP-TE per-hop bandwidth reservations on every transit router. Without it, how does a large SR-TE carrier stop ten independent headends from saturating the same link? (Consider a stateful PCE using PCEP, RFC 8664.)
2. **Hierarchical BSIDs and MSD:** Picture a 10-hop Wide Area Network (WAN) where every hop must be pinned. The explicit label stack can exceed the headend's advertised MSD. How do Binding SIDs (RFC 9256 §6, §8.3) let you stitch two shorter SR Policies together to stay under the MSD?

## Reference

- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): the 4-byte label stack entry
- [RFC 8660 §2.4](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.4), [§2.7, §2.10](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.7): label = SRGB base + index; SR-MPLS label stack operations
- [RFC 8402 §2, §5](https://www.rfc-editor.org/rfc/rfc8402.html#section-2): identical SRGBs strongly recommended (§2); Binding SID (§5)
- [RFC 8491 §5](https://www.rfc-editor.org/rfc/rfc8491.html#section-5): Base MPLS Imposition MSD advertised in IS-IS
- [RFC 9256 §2, §4–§6, §8.3](https://www.rfc-editor.org/rfc/rfc9256.html#section-2): Segment Routing Policy Architecture, July 2022 (Introduction) — `<headend, color, endpoint>` (§2.1), default preference 100 (§2.7), segment types (§4), validity (§5.1), Binding SID (§6), and a packet arriving on a BSID, including the first-segment PHP case (§8.3)
- [RFC 9256 §2.1, §2.6](https://www.rfc-editor.org/rfc/rfc9256.html#section-2.6): what identifies a policy and a candidate path, and when a name may or may not serve as the identifier
- [RFC 8402 §5](https://www.rfc-editor.org/rfc/rfc8402.html#section-5): what a Binding SID is for, and which block it should come from
- [RFC 3209](https://www.rfc-editor.org/rfc/rfc3209.html): RSVP-TE extensions for MPLS tunnels; [§4.7.3](https://www.rfc-editor.org/rfc/rfc3209.html#section-4.7.3): the bandwidth check at each router
- [RFC 5439 §1.1, §2.1, §2.3](https://www.rfc-editor.org/rfc/rfc5439.html#section-2.1): how RSVP-TE state scales in a core network, February 2009
- [RFC 7855 §1, §3.3, §3.3.1.2.2](https://www.rfc-editor.org/rfc/rfc7855.html#section-3.3): the requirements behind segment routing, May 2016
- [RFC 8664](https://www.rfc-editor.org/rfc/rfc8664.html): PCEP extensions for segment routing
- [RFC 8426 §1, §3](https://www.rfc-editor.org/rfc/rfc8426.html#section-3): running RSVP-TE and SR in one network, July 2018
- FRR 10.4.1 source, read but not run for these points: [pathd/pathd.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pathd/pathd.c) (ranking candidate paths) and [zebra/zebra_srte.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_srte.c) (first-label lookup, PHP and status)
- [FRR `pathd` SR-TE documentation](https://docs.frrouting.org/en/latest/pathd.html): `segment-routing traffic-eng`, `segment-list`, `policy color endpoint`, `binding-sid`, and `show sr-te policy`
