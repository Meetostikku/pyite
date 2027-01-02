# IS-IS SR-Capabilities, SRGB, and automatic Adjacency-SIDs

## Introduction

**What this lab does.** Segment Routing over Multiprotocol Label Switching (SR-MPLS) lets the
routing protocol, here Intermediate System to Intermediate System (IS-IS), hand out the labels
itself, inside its Link State Protocol Data Units (LSPs). In this lab you turn it on and read what
each router advertises.

**The problem.** Classic MPLS needs a second protocol next to the routing protocol. Your Interior Gateway Protocol (IGP), here IS-IS, finds the paths. The Label Distribution Protocol (LDP) then hands out the labels. Each router finds its LDP neighbors with User Datagram Protocol (UDP) hellos on port 646. It keeps a Transmission Control Protocol (TCP) session to each one, on the same port. Each router picks its own label for every prefix, so a prefix's label changes at every hop.

LDP also has to stay in step with IS-IS. When a link bounces, IS-IS can converge before LDP does. Traffic then moves onto a link that has no label yet, and is dropped (blackholed).

There's a workaround: IS-IS can advertise the link at its highest usable cost until LDP is ready, so that traffic stays away. But it's one more feature to run, it can only estimate when LDP has finished, and it helps only if there's another path with room for the traffic ([Request for Comments (RFC) 5443 §2–§3](https://www.rfc-editor.org/rfc/rfc5443.html#section-2)).

**The fix.** Segment Routing, defined in RFC 8402, removes LDP. The labels, called Segment Identifiers (SIDs), ride inside IS-IS's own LSPs. Topology and labels arrive in the same database update, so they converge together.

**Where it came from.** Running one protocol less was a stated goal of the design from its first draft. The people who proposed segment routing in 2013, at Cisco and several network operators, put it in just those terms: fewer protocols, and no more synchronization between LDP and the IGP ([the first draft, §2.1](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt)). The requirements that followed asked for provider edges to reach each other over the IGP's shortest path without any other signaling protocol ([RFC 7855 §3.1.1](https://www.rfc-editor.org/rfc/rfc7855.html#section-3.1.1)). The full story is in `srmpls-primer`.

**Where it's used today.** SR-MPLS in IS-IS is a published standard, RFC 8667 (December 2019).
Cisco, Juniper and Nokia document how to configure it, and the vendor notes in this lab
link to those guides. FRRouting (FRR), which these labs run, implements it too, and its
documentation still marks that support experimental. Networks that already run LDP can bring it in
one region at a time, next to LDP (RFC 8661).

**Where this lab fits.** This is the first hands-on lab of the segment routing module, and the
first of three in its series, after the readings `srmpls-primer` and `srmpls-reading-sids-and-igp`.
Here every router gets its global label block and its local link labels. The next labs,
`srmpls-segment-routing-prefix-node-sids` and `srmpls-segment-routing-php-flags`, give each router a
global label and then control what happens on the final hop.

## Before you start

- `srmpls-reading-sids-and-igp`: the Segment Routing reading lesson. It covers the Multiprotocol Label Switching (MPLS) label header, label-block arithmetic, Intermediate System to Intermediate System (IS-IS) encodings, and the flags on link labels.
- `mpls-ldp`: how MPLS routers push, swap and pop labels, and how the Label Forwarding Information Base (LFIB) forwards them.
- `isis-fundamentals-wide-metrics-steering`: IS-IS Level 2 and its Link State Protocol Data Units (LSPs).

## Scenario

Five FRRouting (FRR) routers form a service-provider backbone. It links Site A (`h1`, behind `r1`) to Site B (`h2`, behind `r5`). IS-IS Level 2 is up on all five routers. `r1` and `r5` exchange the two site Local Area Networks (LANs) over internal Border Gateway Protocol (iBGP) in Autonomous System (AS) 65000.

The core routers (`r2`, `r3`, `r4`) run no BGP and have no route to either LAN, so `h1` cannot reach `h2` yet. In this lab you turn on Segment Routing over MPLS (SR-MPLS) inside IS-IS. Then you watch every router advertise its global label block and its local link labels.

| Node | Role | Loopback | Network Entity Title (NET) | Interfaces |
|------|------|----------|----------------------------|------------|
| `h1` | Site A host | — | — | `eth1` 192.168.1.10/24 → `r1` |
| `r1` | Provider Edge (PE) | 10.255.0.1/32 | `49.0001.0000.0000.0001.00` | `eth1` 10.0.1.0/31 → `r2` (metric 10), `eth2` 10.0.2.0/31 → `r4` (metric 20), `eth3` 192.168.1.1/24 → `h1` |
| `r2` | Core (P) | 10.255.0.2/32 | `49.0001.0000.0000.0002.00` | `eth1` 10.0.1.1/31 → `r1` (metric 10), `eth2` 10.0.3.0/31 → `r3` (metric 10) |
| `r3` | Core (P) | 10.255.0.3/32 | `49.0001.0000.0000.0003.00` | `eth1` 10.0.3.1/31 → `r2` (metric 10), `eth2` 10.0.4.0/31 → `r5` (metric 10) |
| `r4` | Core (P) | 10.255.0.4/32 | `49.0001.0000.0000.0004.00` | `eth1` 10.0.2.1/31 → `r1` (metric 20), `eth2` 10.0.5.0/31 → `r5` (metric 20) |
| `r5` | Provider Edge (PE) | 10.255.0.5/32 | `49.0001.0000.0000.0005.00` | `eth1` 10.0.4.1/31 → `r3` (metric 10), `eth2` 10.0.5.1/31 → `r4` (metric 20), `eth3` 192.168.2.1/24 → `h2` |
| `h2` | Site B host | — | — | `eth1` 192.168.2.10/24 → `r5` |

## Concepts for this lab

### How IS-IS floods Segment Routing state

Turning SR-MPLS on starts no new neighbor handshake and no new session. Each router re-originates its existing Level 2 LSP (for example `r1.00-00`) with a higher sequence number. The new copy carries extra fields defined in RFC 8667.

Those fields are sub-TLVs. A Type-Length-Value (TLV) is a tagged field in an LSP, and a sub-TLV is a smaller one nested inside it. IS-IS floods the new LSP into every router's Link-State Database (LSDB). Every router holds the same LSDB, so every router learns every other router's label blocks and link labels straight from IS-IS. Nobody swaps per-prefix label mappings the way LDP does.

Using sub-TLVs has a practical benefit for this lab. An IS-IS router must skip a sub-TLV it doesn't know ([RFC 5305 §2](https://www.rfc-editor.org/rfc/rfc5305.html#section-2)). That is one reason you can turn SR-MPLS on one router at a time: neighbors that haven't got it yet skip the new sub-TLVs and keep routing Internet Protocol (IP) traffic as before.

### The MPLS shim header

Every SR-MPLS instruction is one MPLS label. A label lives in a 4-byte "shim" header, inserted between the Ethernet header and the IP header. A packet can carry several labels stacked on top of each other. A router only ever acts on the outermost one.

| Field | Bits | What it does |
|---|---|---|
| **Label** | 20 | The instruction itself, values `0–1048575` |
| **Traffic Class (TC)** | 3 | Quality of Service; Wireshark displays it as `Exp` |
| **Bottom of Stack (`S`)** | 1 | `1` on the deepest label, directly above IP; `0` when more labels sit underneath |
| **Time to Live (TTL)** | 8 | Decremented by one at each MPLS hop |

```figure
type: header
title: MPLS shim header, one label stack entry
note: "Layout from RFC 3032 §2.1. TC renamed by RFC 5462."
fields:
  - {name: Label, bits: 20, highlight: true, about: "The segment: 0-15 reserved, Prefix-SIDs from the SRGB"}
  - {name: Traffic Class, short: TC, bits: 3, about: "Queueing priority, formerly the EXP bits"}
  - {name: Bottom of Stack, short: S, bits: 1, about: "1 on the last label before the IP packet"}
  - {name: Time to Live, short: TTL, bits: 8, about: "Decremented at each MPLS hop"}
```

### Global and local label blocks: SRGB and SRLB

Some labels mean the same thing on every router. Others mean something only to the router that made them. SR-MPLS sets aside one block of labels for each kind (RFC 8402 §2, §3.1.2).

The **Segment Routing Global Block (SRGB)** is a contiguous range reserved for *global* Prefix-SIDs. IS-IS advertises it as a 3-byte `Range` plus a starting `Base` label. A base of `16000` with a range of `8000` covers `16000` through `16000 + 8000 - 1 = 23999`. Operators give every router the same SRGB. Then one global index turns into the same label on every hop, which makes captures and forwarding tables easy to read.

If everyone uses the same block, why does each router bother to advertise it? Because the block still belongs to the router. The first 2013 draft did demand the same labels everywhere and never advertised the range. Later that year the authors switched to an index, so that each router's own allocation process can decide which labels it uses, as in the rest of MPLS ([October 2013 draft, §2](https://www.ietf.org/archive/id/draft-filsfils-spring-segment-routing-mpls-00.txt)). Same block everywhere is now a strong recommendation, not a condition.

The **Segment Routing Local Block (SRLB)** is reserved for *local* SIDs, which only the advertising router interprets. FRR's default SRLB is `15000–15999`. Setting a block aside in advance is also what lets segment routing coexist with other label users on the router, such as LDP, because each one gets labels from its own range ([RFC 8661 §2](https://www.rfc-editor.org/rfc/rfc8661.html#section-2)).

### Adjacency-SIDs, step by step

An Adjacency SID (Adj-SID) means "send this out of that one link" (RFC 8402 §3.4). It names one direction of one link, toward one IS-IS neighbor. As soon as you enable SR-MPLS on `r1`, IS-IS gives each active adjacency one dynamic Adj-SID. It advertises each one in TLV 22, sub-TLV 31. On `r1` that could be `15000` toward `r2` (`10.0.1.1`) and `15001` toward `r4` (`10.0.2.1`); the order can differ between runs.

Here is what `r1` does with a packet whose top label is `15000`:

1. It looks up `15000` in its LFIB.
2. It **pops** the label. The LFIB shows this as `implicit-null`. The architecture calls a pop NEXT (RFC 8660 §2.10.2, §2.11.3).
3. It sends the packet straight out `eth1` to `r2`, without consulting Shortest Path First (SPF).

Why have such a label at all? A global SID always follows the shortest path. If you want a link that no shortest path uses, you have to be able to name it. The architecture calls this label the key to showing that any path can be written as a list of segments ([RFC 8402 §3.4](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.4)).

Popping is mandatory. The instruction "cross `r1–r2`" is complete once the packet leaves `r1`. What remains is the next label in the stack, or the inner IP header.

```mermaid
flowchart LR
  Pkt["Packet arrives at r1<br/>Top label: 15000"] --> LFIB["r1 LFIB lookup<br/>15000 -> 10.0.1.1<br/>action: POP (implicit-null)"]
  LFIB --> Out["Transmit out eth1 to r2<br/>(15000 removed)"]
```

Adj-SIDs have strictly local significance (the `L=1` flag). So `r1` and `r2` can both allocate label `15000` without conflict. On `r1` it points toward `r2`; on `r2` it points toward `r1`.

Local labels have a cost. The router that writes the label stack, called the headend, must first bring the packet to the label's owner before the label means anything, and that takes one more label. The standard allows global Adj-SIDs, which save that label, but then every router in the area must hold an entry for the link. Local is the recommended default.

Step through the same label, 15000, arriving at two different routers. Each one looks it up in its own LFIB, so it names a different link on each.

```show
title: Adj-SID 15000 means "this link" only on its owner
text: Step through a packet with 15000 on top arriving at r1, then one arriving at r2.
simplifies: The packets are drawn already labeled; in the labs a headend or a Topology-Independent Loop-Free Alternate (TI-LFA) repair pushes Adj-SIDs. Only the top label is shown.
tables:
  "r1 LFIB":
    columns: [inbound label, nexthop, outbound label]
    rows:
      - ["15000", "10.0.1.1 (r2)", implicit-null]
      - ["15001", "10.0.2.1 (r4)", implicit-null]
  "r2 LFIB":
    columns: [inbound label, nexthop, outbound label]
    rows:
      - ["15000", "10.0.1.0 (r1)", implicit-null]
      - ["15001", "10.0.3.1 (r3)", implicit-null]
simulate:
  - caption: A packet with 15000 on top is at r1. r1's LFIB says 15000 is its adjacency facing r2, so it pops the label and sends the packet out eth1, ignoring SPF.
    ports: {r1:eth1: {text: "15000 · pop", tone: info}}
    send: [{from: r1, to: r2, label: "inner packet", color: "#e8590c"}]
  - caption: A packet with 15000 on top is at r2. In r2's LFIB, 15000 is the adjacency facing r1, so r2 pops it and sends it out its eth1, the other way across the same link.
    ports: {r2:eth1: {text: "15000 · pop", tone: info}}
    send: [{from: r2, to: r1, label: "inner packet", color: "#e8590c"}]
  - caption: Same number, two meanings, no conflict. Nobody but the owner ever acts on an Adj-SID, so a headend must deliver the packet to the owner before the Adj-SID is on top.
```

### The new sub-TLVs, and where you see them

Enabling SR-MPLS adds four sub-TLVs (RFC 8667) to each router's LSP. FRR sums them up in two commands:

- `show isis segment-routing node` shows the SRGB, the SRLB, the algorithm and the Maximum SID Depth (MSD).
- `show mpls table` shows the LFIB.

| IS-IS TLV | Sub-TLV | RFC 8667 | Purpose and wire fields |
|-----------|---------|----------|-------------------------|
| TLV 242 (Router Capability) | Sub-TLV 2 (SR-Capabilities) | §3.1 | MPLS flags (`I`: IPv4, `V`: IPv6) and SRGB descriptors (on the wire: 3-byte `Range` followed by nested SID/Label `Base`) |
| TLV 242 (Router Capability) | Sub-TLV 19 (SR-Algorithm) | §3.2 | Supported SPF algorithms (`0` = standard IGP shortest path; `128–255` = Flexible Algorithm) |
| TLV 242 (Router Capability) | Sub-TLV 22 (SR Local Block) | §3.3 | SRLB (`Range` + `Base`) reserved for local SIDs |
| TLV 22 (Extended IS Reachability) | Sub-TLV 31 (Adj-SID) | §2.2.1 | Local link label with 6 flags: `F` (0=IPv4, 1=IPv6), `B` (Backup-eligible), `V` (1=absolute value), `L` (1=local), `S` (Set/bundle), `P` (1=persistent, 0=dynamic) |

In `show mpls table`, every Adj-SID appears with `Type: SR (IS-IS)`. Its `Nexthop` is the neighbor's interface IP, and its `Outbound Label` is `implicit-null`. For the arithmetic of non-uniform SRGBs and how they fail, see `srmpls-reading-sids-and-igp`.

## Carrying labels inside IS-IS

In Task 1 you turn on IS-IS Segment Routing on `r1` through `r5`. Each router re-originates its Level 2 LSP at once. The new LSP carries TLV 242 (SR-Capabilities, SR-Algorithm, SRLB). It also carries one dynamic Adj-SID per up IS-IS neighbor, inside TLV 22, with flags `F=0, B=0, V=1, L=1, S=0, P=0`.

The customer routes don't change. `r1` and `r5` carry them over iBGP, across a core that runs no BGP. So `r2`, `r3`, and `r4` still have no route to `192.168.1.0/24` or `192.168.2.0/24`.

Watch the re-originated LSPs flood around the ring. Each one carries the router's label blocks and its link labels in the same packet as its links.

```show
title: IS-IS LSPs carrying TLV 242 SRGB and TLV 22 Adj-SIDs
text: Step through the routers re-originating their L2 LSPs with SR-Capabilities and Adj-SIDs. After Task 1, Live animates real IS-IS CSNPs and LSPs on r1–r2.
live: {link: "r1:eth1", filter: "isis", match: "LSP|CSNP|PSNP", label: "IS-IS LSP/CSNP", color: "#2b8a3e"}
simulate:
  - caption: r1 turns SR on and re-originates r1.00-00 with a higher sequence number. TLV 242 now says "my SRGB starts at 16000 and spans 8000 labels", and TLV 22 carries one Adj-SID for each neighbor. r1 floods it out eth1 and eth2.
    send:
      - {from: r1, to: r2, label: "L2 LSP (SRGB 16000+8000)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, SRGB: "base 16000, range 8000", SRLB: "base 15000, range 1000", SR-Algorithm: "0 (SPF)", Adj-SIDs: "15000, 15001 (L=1, V=1)"}, tag: [LSP ID, SRGB]}
      - {from: r1, to: r4, label: "L2 LSP (SRGB 16000+8000)", color: "#2b8a3e", at: 0.1, pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, SRGB: "base 16000, range 8000", SRLB: "base 15000, range 1000", SR-Algorithm: "0 (SPF)", Adj-SIDs: "15000, 15001 (L=1, V=1)"}, tag: [LSP ID, SRGB]}
  - caption: r2 does the same with its own LSP. Its Adj-SIDs reuse the numbers 15000 and 15001, because they only mean something on r2 (the L flag says "local"). r3 receives it on its eth1.
    send:
      - {from: r2, to: r3, label: "L2 LSP (Adj-SID 15001)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, SRGB: "base 16000, range 8000", Adj-SIDs: "15000 (r1), 15001 (r3)"}, tag: [LSP ID, Adj-SIDs]}
  - caption: r3 floods on toward r5. Flooding is not a handshake; every router copies each newer LSP out its other links until all five LSDBs hold the same five LSPs.
    send:
      - {from: r3, to: r5, label: "L2 LSP (SRGB 16000+8000)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, SRGB: "base 16000, range 8000", Adj-SIDs: "15000, 15001 (L=1, V=1)"}, tag: [LSP ID, SRGB]}
  - caption: r5's LSP goes out its eth2 to r4, and r4's comes back to r1 on r1's eth2. r1 now knows every router's SRGB and Adj-SIDs, but no router has advertised a Prefix-SID, so there is still no label for h2's network.
    send:
      - {from: r5, to: r4, label: "L2 LSP (Adj-SID 15000)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r5.00-00, SRGB: "base 16000, range 8000", Adj-SIDs: "15000, 15001 (L=1, V=1)", Prefix-SID: none yet}, tag: [LSP ID, Prefix-SID]}
      - {from: r4, to: r1, label: "L2 LSP (SRGB 16000+8000)", color: "#2b8a3e", at: 0.9, pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, SRGB: "base 16000, range 8000", Adj-SIDs: "15000, 15001 (L=1, V=1)"}, tag: [LSP ID, SRGB]}
```
```show
title: "What is inside r5's LSP after Task 1"
text: "A real run of this lab after Task 1: show isis database detail r5.00-00 on r5, laid out as the nesting it describes. Step through what SR added."
scene:
  type: tree
  from: "srmpls-segment-routing-srgb-adj-sids after Task 1, show isis database detail r5.00-00"
  nodes:
    - {id: lsp, label: "r5's LSP (r5.00-00)"}
    - {id: cap, parent: lsp, label: "Router Capability (242)"}
    - {id: srgb, parent: cap, label: "SRGB 16000, range 8000", hidden: true}
    - {id: srlb, parent: cap, label: "SRLB 15000, range 1000", hidden: true}
    - {id: algo, parent: cap, label: "SR algorithm 0 (SPF)", hidden: true}
    - {id: n3, parent: lsp, label: "link to r3 (TLV 22)"}
    - {id: a3, parent: n3, label: "Adj-SID 15001, V L", hidden: true}
    - {id: n4, parent: lsp, label: "link to r4 (TLV 22)"}
    - {id: a4, parent: n4, label: "Adj-SID 15000, V L", hidden: true}
    - {id: pfx, parent: lsp, label: "10.255.0.5/32 (TLV 135)"}
simplifies: "Hostname, area, protocol and interface-address lines are left out; TLV numbers are the standard ones for each line (RFC 7981, RFC 5305, RFC 8667)."
simulate:
  - caption: "r5's LSP lists its two links (to r3, cost 10; to r4, cost 20) and its loopback, as before SR."
    mark: {n3: info, n4: info, pfx: info}
  - caption: "SR adds to the Router Capability: the label block every router uses for global SIDs (SRGB, 16000 and 8000 labels), the local block (SRLB, 15000) and the algorithms r5 runs."
    add: [srgb, srlb, algo]
    mark: {srgb: ok}
  - caption: "Each link gains an Adj-SID: 15001 towards r3 and 15000 towards r4. The flags V and L say: a label value, local to r5."
    add: [a3, a4]
    mark: {a3: ok, a4: ok}
  - caption: "The loopback entry has no Prefix-SID yet: Task 1 adds none. That is the next lab."
    mark: {pfx: warn}
```


**Predict.** `r1` already has an iBGP route to `192.168.2.0/24` via `10.255.0.5`. Before Task 1, which router drops `h1`'s ping to `h2`, and why? After Task 1, which you do without any Prefix-SIDs, will `r1`'s `show mpls table` hold a label that leads to `r5`?

Confirm the baseline from `h1`. `r1` has an iBGP route via `10.255.0.5`, yet plain IP packets die in the core:

```bash on:h1
ping -c 2 -W 1 192.168.2.10
```

**Task 1.** Enable IS-IS Segment Routing with the uniform SRGB `16000–23999` on `r1` through `r5`:

```on:r1
configure terminal
router isis core
 segment-routing on
 segment-routing global-block 16000 23999
exit
end
```

```vendors
ios-xr:
  cmd: |
    segment-routing
     global-block 16000 23999
    router isis core
     address-family ipv4 unicast
      metric-style wide
      segment-routing mpls
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
junos:
  cmd: |
    set protocols isis source-packet-routing srgb start-label 16000 index-range 8000
    set protocols isis level 2 wide-metrics-only
  doc: https://apps.juniper.net/cli-explorer/info/source-packet-routing-edit-protocols-isis
sros:
  cmd: |
    configure router segment-routing srgb start-label 16000 max-label 23999
    configure router isis 0 segment-routing prefix-sid-range global
  doc: https://documentation.nokia.com/acg/26-3-3/books/segment-routing-and-pce-classic/c086-acg-mpls-segment-routing-isis-control-plane.html
```

Apply the same `router isis core` block on `r2`, `r3`, `r4`, and `r5`:

```on:r2
configure terminal
router isis core
 segment-routing on
 segment-routing global-block 16000 23999
exit
end
```

```on:r3
configure terminal
router isis core
 segment-routing on
 segment-routing global-block 16000 23999
exit
end
```

```on:r4
configure terminal
router isis core
 segment-routing on
 segment-routing global-block 16000 23999
exit
end
```

```on:r5
configure terminal
router isis core
 segment-routing on
 segment-routing global-block 16000 23999
exit
end
```

Inspect the Segment Routing node table, `r1`'s LSP, and the MPLS LFIB on `r1` and `r2`:

```on:r1
show isis segment-routing node
show isis database detail r1.00-00
show mpls table
```

```vendors
ios-xr:
  cmd: |
    show isis database verbose r1.00-00
    show mpls forwarding
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
```

```on:r2
show mpls table
```

`show isis segment-routing node` on `r1` lists all five routers. Each advertises SRGB `16000 - 23999`, SRLB `15000 - 15999`, algorithm `SPF`, and an MSD:

```text
Area core:
 IS-IS L2 SR-Nodes:

 System ID       SRGB           SRLB           Algorithm  MSD
 --------------------------------------------------------------
 0000.0000.0001  16000 - 23999  15000 - 15999  SPF        0
 0000.0000.0002  16000 - 23999  15000 - 15999  SPF        0
 0000.0000.0003  16000 - 23999  15000 - 15999  SPF        0
 0000.0000.0004  16000 - 23999  15000 - 15999  SPF        0
 0000.0000.0005  16000 - 23999  15000 - 15999  SPF        0
```

Now compare `show mpls table` on `r1` and `r2`:

```text
--- r1 ---
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 15000          SR (IS-IS)  10.0.2.1  implicit-null
 15001          SR (IS-IS)  10.0.1.1  implicit-null

--- r2 ---
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 15000          SR (IS-IS)  10.0.1.0  implicit-null
 15001          SR (IS-IS)  10.0.3.1  implicit-null
```

Now step through what Task 1 changed, router by router. Notice what it does not give you yet.

```show
title: "SR on: label blocks and Adj-SIDs, but no Prefix-SIDs yet"
text: Step through Task 1's effect on the LSDB and the LFIBs, then h1's ping.
simplifies: The five routers are shown enabling SR together; LSP flooding is drawn on two links only. r1's iBGP route for 192.168.2.0/24 via 10.255.0.5 exists from the start.
tables:
  "r1: show isis segment-routing node":
    columns: [system ID, SRGB, SRLB]
    rows: []
  "r1: show mpls table":
    columns: [inbound label, nexthop, outbound]
    rows: []
simulate:
  - caption: Each router re-originates its Level 2 LSP with a higher sequence number. TLV 242 now carries its SRGB and SRLB. No new neighbor handshake happens.
    send:
      - {from: r1, to: r2, label: "LSP r1 (SR-Cap)", color: "#1c7ed6"}
      - {from: r5, to: r3, label: "LSP r5 (SR-Cap)", color: "#1c7ed6"}
    tables: {"r1: show isis segment-routing node": {set: [["0000.0000.0001", "16000 - 23999", "15000 - 15999"], ["0000.0000.0005", "16000 - 23999", "15000 - 15999"]]}}
  - caption: The flood reaches every router, so every LSDB lists all five SR nodes with the same SRGB.
    tables: {"r1: show isis segment-routing node": {set: [["0000.0000.0002", "16000 - 23999", "15000 - 15999"], ["0000.0000.0003", "16000 - 23999", "15000 - 15999"], ["0000.0000.0004", "16000 - 23999", "15000 - 15999"]]}}
  - caption: Each router also allocates one Adj-SID per up adjacency, starting at 15000, and advertises it in TLV 22. r1's LFIB gains two pop entries, one per link (which link gets 15000 can differ in your run).
    ports: {r1:eth1: {text: Adj 15000, tone: info}, r1:eth2: {text: Adj 15001, tone: info}}
    tables: {"r1: show mpls table": {set: [["15000", "10.0.1.1", implicit-null], ["15001", "10.0.2.1", implicit-null]]}}
  - caption: h1 pings h2. r1 resolves BGP next hop 10.255.0.5 but has no global label for it, so the packet enters the core as plain IP and r2, with no route for 192.168.2.0/24, drops it.
    send: [{path: [h1, r1, r2], label: "IP 192.168.2.10", color: "#e8590c", drop: "no route at r2"}]
```

### What happened

Read `show isis segment-routing node` column by column. It confirms every router's SR-Capabilities:

- **`System ID`:** the router's 6-byte IS-IS identifier (`0000.0000.0001` = `r1` through `0000.0000.0005` = `r5`).
- **`SRGB`:** the advertised global label block (`16000 - 23999`, matching across all five routers).
- **`SRLB`:** the local label block (`15000 - 15999`, FRR's default).
- **`Algorithm`:** supported path-computation algorithms (`SPF` = Algorithm 0).
- **`MSD`:** how many labels the router says it can push in one go (RFC 8491). FRR shows `0` here because no `segment-routing node-msd` is configured, so no MSD is advertised. Don't read it as "no limit". In a real advertisement, RFC 8491 §2 defines `0` as "cannot push any label".

In `show mpls table`, each row is one LFIB entry:

- **`Inbound Label`:** the top label expected on arrival.
- **`Type`:** the daemon that owns the entry, here `SR (IS-IS)`.
- **`Nexthop`:** the neighbor's IP the packet goes out to.
- **`Outbound Label`:** `implicit-null` means pop the label before sending.

Notice that **both `r1` and `r2` use label `15000`**, yet each one names a link of its own. In the run above, `r1`'s `15000` pops toward `r4` (`10.0.2.1`). `r2`'s `15000` pops toward `r1` (`10.0.1.0`). That is local significance (`L=1`) in action.

Which adjacency gets `15000` and which gets `15001` depends on the order the router processes its adjacencies. Your numbers may be swapped on any router, so read the `Nexthop` column, not the number.

Meanwhile, `h1` still cannot ping `h2`. No router has advertised a global Prefix-SID yet. So `r1` has no MPLS label to push for BGP next hop `10.255.0.5`.

> **Think about it:** Why does an Adjacency-SID LFIB entry always carry `implicit-null` (pop) as its outbound action instead of swapping to a downstream label?

<details class="deeper"><summary>Going deeper: where FRR gets Adj-SIDs, and why the SRLB is advertised at all</summary>

The SRLB exists so that something outside the router can pick a local label safely. RFC 8667 §3.3
explains the case: a controller or application may ask the router to allocate a specific local
SID, so it needs to know which labels the router has set aside. Local SIDs from the SRLB are used
"e.g., for Adj-SIDs", but the RFC also allows a router to allocate Adj-SIDs from other local
labels that it doesn't advertise.

Implementations may differ here. FRR 10.4 reserves a default SRLB of `15000–15999`. It allocates its dynamic
Adj-SIDs (`P=0`) from it, starting at `15000` (`sr_adj_sid_add_single()` in `isisd/isis_sr.c`). That is why both r1 and r2 show `15000` and
`15001`. Another implementation may, as RFC 8667 §3.3 allows, take dynamic Adj-SIDs from local labels
outside the SRLB. Either way, nothing outside the router ever does
arithmetic on an Adj-SID: it learns the exact label from sub-TLV 31.

A dynamic Adj-SID is not persistent (`P=0`): if r1 restarts or the adjacency flaps, it may come
back with a different number. Worse, its old number may now name another link, so a stored stack
sends traffic the wrong way without any error
([RFC 8402 §3.4](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.4) gives this as the reason to have persistent ones). That matters to anything that stores the label, such as a
hand-built SR Policy segment list. Prefix-SIDs don't have this problem, because the operator
assigns the index.

</details>

<details class="deeper"><summary>Going deeper: Maximum SID Depth, and why a headend cares</summary>

The plain idea: a router can push only so many labels onto one packet, and the limit differs from
router to router. This is the bill for keeping no state in the core: the path has to fit in
the packet. A headend computing a Topology-Independent Loop-Free Alternate (TI-LFA) repair or an SR Policy must not build a stack longer than
that limit. If a controller doesn't know the limit, it may hand a router a path that the router can't
write ([RFC 8491 §1](https://www.rfc-editor.org/rfc/rfc8491.html#section-1)).

RFC 8491 lets IS-IS advertise the limit as **Node MSD** (in TLV 242, sub-TLV 23) and per-link
**Link MSD** (in TLV 22, sub-TLV 15). Each entry is a type and a value; type 1, Base MPLS
Imposition MSD, is "how many labels can I push". A controller computing paths with the Path
Computation Element Communication Protocol (PCEP) learns a similar limit in its own capability
message (RFC 8664). The real number depends on the platform and software release, so read it from
the advertisement. Linux software forwarding has a fixed limit too (`MAX_NEW_LABELS` in
`net/mpls/internal.h`, 30 in current kernels).

</details>

```quiz
question: "After Task 1, r1's LFIB holds only 15000 and 15001. Why can't r1 carry h1's traffic for h2 yet?"
choices:
  - text: "No router advertises a Prefix-SID yet, so r1 has no global label for next hop 10.255.0.5"
    correct: true
    why: "The SRGB only reserves the block. A label for r5 appears when r5 advertises an index for its loopback, the next lab's task."
  - text: "The Adj-SIDs are wrong and must be fixed"
    why: "The Adj-SIDs are fine; they only describe r1's own links and can't get a packet across the core."
  - text: "IS-IS adjacencies went down while SR was enabled"
    why: "Enabling SR only re-originates LSPs with new sub-TLVs; adjacencies stay up."
```

```quiz
question: "Both r1 and r2 show label 15000 in their LFIBs. What decides which link 15000 names on r2?"
choices:
  - text: "Only r2's own LFIB: r2 gave 15000 to one of its own adjacencies, and the Nexthop column shows which"
    correct: true
    why: "Adj-SIDs are local (L=1). r2 allocated its own 15000 to one of its two adjacencies (in the run above, the one facing r1, nexthop 10.0.1.0); r1's 15000 is irrelevant to r2."
  - text: "r1's choice: 15000 names the r1–r2 link on both routers"
    why: "Each router allocates Adj-SIDs from its own local labels (FRR uses its SRLB) for its own links; r1's 15000 means nothing to r2."
  - text: "Nothing yet: r2 must pick a number different from r1's"
    why: "There is no rule that neighbors pick different local labels; both routers start at 15000."
```

```quiz
question: "Why does an Adj-SID's LFIB entry always pop the label instead of swapping it?"
choices:
  - text: "The instruction \"cross this link\" is complete once the packet leaves, so the next label or the IP header must be exposed"
    correct: true
    why: "An Adj-SID's job ends at the far end of its link. Popping hands the neighbor whatever instruction comes next."
  - text: "Because Adj-SIDs are outside the SRGB"
    why: "Where the label comes from doesn't decide the action; finishing the segment does."
  - text: "Because the neighbor would reject a swapped label"
    why: "The neighbor has no matching entry for r1's local label, but the reason to pop is that the segment is done."
```

## Summary

- Classic MPLS runs LDP next to IS-IS, and the two can fall out of step. Segment Routing carries the labels inside IS-IS, so topology and labels arrive in the same database update.
- Enabling SR-MPLS opens no new session. Each router floods a newer copy of its Level 2 LSP with extra sub-TLVs, and a neighbor that doesn't know them skips them.
- The SRGB is the block for global labels. Using the same SRGB everywhere is strongly recommended, because one index then gives the same label on every hop.
- The SRLB is the block for local labels. FRR's default is 15000 to 15999.
- An Adj-SID names one direction of one link and means something only on the router that advertised it. The owner pops the label and sends the packet out of that link.
- Two routers can both use label 15000 for different links, so read the next hop, not the number.
- You enabled SR-MPLS on five routers and saw every SRGB, SRLB and Adj-SID appear. The ping from h1 to h2 still fails, because no router has advertised a Prefix-SID yet.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Segment Identifier (SID) | A segment routing label, carried inside IS-IS's own LSPs | Why Segment Routing replaces LDP |
| Sub-TLV | A smaller tagged field nested inside a Type-Length-Value field of an LSP | How IS-IS floods Segment Routing state |
| Shim header | The 4-byte MPLS header between the Ethernet header and the IP header | The MPLS shim header |
| Segment Routing Global Block (SRGB) | The label range a router reserves for global Prefix-SIDs, advertised as a base and a range | Global and local label blocks: SRGB and SRLB |
| Segment Routing Local Block (SRLB) | The label range a router reserves for SIDs that only it interprets | Global and local label blocks: SRGB and SRLB |
| Adjacency SID (Adj-SID) | A label that means "send this out of that one link" | Adjacency-SIDs, step by step |
| Headend | The router that writes the label stack onto a packet | Adjacency-SIDs, step by step |
| Implicit null | How the label table shows a pop: the label is removed before sending | Adjacency-SIDs, step by step |
| Router Capability TLV (242) | The IS-IS field that carries the SRGB, the SRLB and the supported algorithms | The new sub-TLVs, and where you see them |
| Maximum SID Depth (MSD) | How many labels a router says it can push in one go | What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-segment-routing-srgb-adj-sids
```

## Security lens

- Anyone who can inject an IS-IS adjacency or forge LSPs can advertise a bogus SRGB or false Adj-SIDs. That can steer or blackhole MPLS traffic across the backbone.
- An attacker on an edge link who can send labeled MPLS packets straight to a router can use its local Adj-SIDs (`15000`, `15001`). That forces traffic onto chosen core links, bypassing normal IP routing policy.
- Notice it: `show isis segment-routing node` shows an unexpected System ID or a mismatched SRGB range, or `show mpls table` lists unexpected `SR (IS-IS)` entries.
- Stop it: authenticate IS-IS adjacencies and LSPs (Hash-based Message Authentication Code (HMAC) with SHA-256, in the IS-IS security labs). Also refuse labeled packets on untrusted edge or host-facing interfaces (`eth3` on `r1` and `r5`).

## Further consideration

1. **Non-uniform SRGB in multi-vendor migrations:** RFC 8402 §3.1.2 allows routers to have different SRGBs (say `16000–23999` on one vendor and `400000–465535` on another). Why does a non-uniform SRGB not break forwarding in theory, yet become an operational priority in multi-vendor networks?
2. **Migrating a live LDP network to SR-MPLS (RFC 8661):** In a brownfield carrier core running LDP, you cannot cut over every router at once. How does the Segment Routing Mapping Server (SRMS) let SR-capable islands work with legacy LDP-only routers?
3. **Building a path from Adj-SIDs:** the Adj-SIDs in this lab are dynamic (`P=0`) and can change after a restart or a flap. If you wanted to hand-build a path from them, what would you need from the router, and what would you give up?

## Reference

- [RFC 5443 §2–§3](https://www.rfc-editor.org/rfc/rfc5443.html#section-2): LDP-IGP synchronization, how it works and its limits
- [draft-previdi-filsfils-isis-segment-routing-00](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt): March 2013: the first draft's case for removing LDP (§2.1, Introduction), one block on every router (§1), not advertised (§5.1)
- [draft-filsfils-spring-segment-routing-mpls-00 §2](https://www.ietf.org/archive/id/draft-filsfils-spring-segment-routing-mpls-00.txt): October 2013: why an indexed segment fits MPLS
- [RFC 7855 §3.1.1](https://www.rfc-editor.org/rfc/rfc7855.html#section-3.1.1): connecting provider edges over the IGP with no other signaling protocol
- [RFC 5305 §2](https://www.rfc-editor.org/rfc/rfc5305.html#section-2): IS-IS sub-TLVs, unknown ones ignored
- [RFC 8402 §3.4](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.4): Adj-SID purpose, local and global scope, persistence
- [RFC 8661 §2](https://www.rfc-editor.org/rfc/rfc8661.html#section-2): segment routing and LDP side by side, with label blocks from the label manager; the rest covers interworking and migration
- [RFC 8491 §1](https://www.rfc-editor.org/rfc/rfc8491.html#section-1): why a router advertises its Maximum SID Depth
- [RFC 8402 §2–§3](https://www.rfc-editor.org/rfc/rfc8402.html#section-3): Segment Routing architecture — SRGB/SRLB terminology (§2), identical SRGBs recommended (§3.1.2), Adj-SID (§3.4)
- [RFC 5036 §2.4–§2.5, §3.10.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.10.1): LDP discovery (UDP Hellos) and session (TCP), both on port 646
- [FRR isisd/isis_sr.c](https://github.com/FRRouting/frr/blob/master/isisd/isis_sr.c): `sr_adj_sid_add_single()` requests Adj-SID labels from the SRLB
- [RFC 8664](https://www.rfc-editor.org/rfc/rfc8664.html): PCEP for Segment Routing, including the MSD field in its SR capability
- [Linux net/mpls/internal.h](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/mpls/internal.h): `MAX_NEW_LABELS` 30
- [RFC 8491 §2–§4](https://www.rfc-editor.org/rfc/rfc8491.html#section-2): Node and Link MSD in IS-IS
- [RFC 8660 §2.11](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.11): local Adj-SID forwarding (`POP`)
- [RFC 8667 §2.2, §3.1–§3.3](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.2): IS-IS Adj-SID sub-TLV 31 (§2.2.1), SR-Capabilities sub-TLV 2 (§3.1), SR-Algorithm (§3.2), and the SRLB, including Adj-SIDs from local labels outside it (§3.3)
- [FRR IS-IS Segment Routing documentation](https://docs.frrouting.org/en/latest/isisd.html#segment-routing): `segment-routing on`, `global-block`, and `show isis segment-routing node`; support marked experimental (Introduction)
- [RFC 8667](https://www.rfc-editor.org/rfc/rfc8667.html): IS-IS extensions for segment routing, December 2019 (Introduction)
- [RFC 8661 §4](https://www.rfc-editor.org/rfc/rfc8661.html#section-4): segment routing deployed only in the region where its benefits are wanted (Introduction)
- Vendor configuration guides for segment routing in IS-IS: [Cisco IOS XR](https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html), [Juniper Junos](https://apps.juniper.net/cli-explorer/info/source-packet-routing-edit-protocols-isis), [Nokia](https://documentation.nokia.com/acg/26-3-3/books/segment-routing-and-pce-classic/c086-acg-mpls-segment-routing-isis-control-plane.html) (Introduction)
