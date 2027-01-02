# Controlling Penultimate-Hop Popping: P and E flags

## Introduction

**The story so far.** `srmpls-primer` tells why segment routing exists, and the two labs before this
one built it: `srmpls-segment-routing-srgb-adj-sids` gave every router its label block, and
`srmpls-segment-routing-prefix-node-sids` gave every loopback a global Multiprotocol Label Switching
(MPLS) label. Traffic now crosses the core, and the router before the last one removes the label.

**The problem this lab solves.** That early pop, Penultimate Hop Popping (PHP), saves the last
router a lookup, but it also throws away what the label carried on the final link, including its
Traffic Class (TC) bits, the provider's own priority marking. Sometimes the provider needs that
marking to reach the last router.

**Where it came from.** The idea is in the MPLS architecture of 2001. Once the router before the last knows the next hop, the label has no work left to do. Routers of the day forwarded in a "fast path" with a fixed time budget per packet, and that code was simpler if one lookup was always enough. But some hardware couldn't pop labels, so popping early happens only when the last router asks for it ([Request for Comments (RFC) 3031 §3.16](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.16)). In segment routing, the flags in this lab do the asking.

**Where this lab fits.** This is the last of three labs in the segment routing series. You override
the default on both edges, with Explicit-Null and with Ultimate-Hop Popping (UHP), and compare them
on the wire. The fast reroute reading, `srmpls-reading-fast-reroute`, comes next.

## Before you start

- `srmpls-reading-sids-and-igp`: the Segment Routing reading lesson. It covers the Traffic Class bits in the Multiprotocol Label Switching (MPLS) header, the reserved labels (`0`, `2`, `3`), and the Prefix-SID `P` and `E` flags.
- `srmpls-segment-routing-prefix-node-sids`: the previous lab, with Node-SIDs `16001–16005` and global label switching across the core. It covers how a label comes from the Segment Routing Global Block (SRGB) and how each router stores it in its Label Forwarding Information Base (LFIB).

## Scenario

Site A (`h1`) and Site B (`h2`) can now talk. Their traffic rides Segment Routing over MPLS (SR-MPLS) Node Segment Identifiers (Node-SIDs) `16005` and `16001`. With the default Intermediate System to Intermediate System (IS-IS) flags, the penultimate routers (`r3` and `r2`) strip the MPLS header one hop early.

In this lab you override that on both edges. Toward `r5` you use Explicit-Null (`label 0`). Toward `r1` you use Ultimate-Hop Popping (UHP), where the last router pops the label itself. Then you watch both on the wire.

| Node | Role | Loopback | Node-SID | Target final-hop behavior |
|------|------|----------|----------|---------------------------|
| `r1` | Provider Edge (PE) | 10.255.0.1/32 | `16001` | `no-php-flag` (`P=1, E=0`): `r2` keeps `16001`, `r1` pops locally |
| `r2` | Core (P, penultimate for `r1`) | 10.255.0.2/32 | `16002` | Swaps `16001 → 16001` toward `r1` |
| `r3` | Core (P, penultimate for `r5`) | 10.255.0.3/32 | `16003` | Swaps `16005 → 0` (Explicit-Null) toward `r5` |
| `r5` | Provider Edge (PE) | 10.255.0.5/32 | `16005` | `explicit-null` (`P=1, E=1`): receives label `0` |

## Concepts for this lab

In the previous lab every router advertised its loopback with the default Prefix-SID flags (`P=0, E=0`). So the penultimate routers, `r3` and `r2`, popped the label (`implicit-null`) one hop before the egress router. This lab shows how the prefix's originator overrides that default, to keep an MPLS header on the final link. (`srmpls-reading-sids-and-igp` covers all the Prefix-SID flags in full.)

### Why PHP exists, and why popping early can hurt

**The idea.** Penultimate Hop Popping (PHP) saves the egress router a double lookup. If `r3` removes label `16005` before sending the packet to `r5`, then `r5` receives bare Internet Protocol (IP). It does only one IP Forwarding Information Base (FIB) lookup.

**The cost.** The 4-byte MPLS shim header is gone on the final link (`r3–r5`). With it goes the 3-bit **Traffic Class (TC)** field, shown as `Exp` in Wireshark.

How much that matters depends on the Differentiated Services (DiffServ) tunneling model the provider runs (RFC 3270 §2.6). There are three:

- **Pipe:** the egress router must queue the packet by the provider's own marking, the TC bits. It must not use the customer's IP Differentiated Services Code Point (DSCP). RFC 3270 §2.6.2 says plainly that the Pipe model "operates only without PHP".
- **Short Pipe:** the last hop is queued by the inner DSCP, so this model works with PHP.
- **Uniform:** the provider's marking must end up in the IP header's DSCP at the pop. So with PHP, the penultimate router must write it there (RFC 3270 §2.6.3).

The question behind all three is whose marking counts at the last router. If a customer marks its own traffic as urgent and the provider sold it an ordinary service, the provider wants its own marking to win. The label is where that marking lives, so popping it early hands the decision back to the customer's header.

In this lesson's own reasoning, early popping also removes per-label counters at the egress: the router can't count a label it never sees.

Step through what PHP costs a voice packet. The Traffic Class bits live in the label, so when the label goes, they go too.

```show
title: The TC bits die with the label
text: Step through a voice packet marked TC 5 in the core, with PHP and then with Explicit-Null.
simplifies: Drawn for routers that set and copy the TC bits. This lab's Linux routers write TC 0 into every label they push or swap. Only the forward direction is shown, and the core leaves the inner DSCP marking untouched.
tables:
  "Marking seen on each link":
    columns: [link, with PHP, with Explicit-Null]
    rows: []
simulate:
  - caption: On routers that set TC, r1 pushes 16005 and maps the voice packet's priority into TC 5. r2 queues by TC without looking inside.
    send: [{path: [h1, r1, r2, r3], label: "16005 TC 5", color: "#e8590c"}]
    tables: {"Marking seen on each link": {set: [["r1–r2, r2–r3", "TC 5", "TC 5"]]}}
  - caption: With PHP, r3 pops the label. The r3–r5 link carries bare IP, so r5 has no TC to queue on and the core's marking is lost on the last hop.
    send: [{path: [r3, r5], label: "IP (no TC)", color: "#e8590c"}]
    tables: {"Marking seen on each link": {set: [["r3–r5", "none", "?"]]}}
  - caption: With Explicit-Null, r3 swaps 16005 for label 0. A router that copies TC keeps the 5 (this lab's Linux kernel would write 0). r5 can queue by TC, then pops label 0 without any extra LFIB entry.
    send: [{path: [r3, r5], label: "label 0 TC 5", color: "#2b8a3e"}]
    tables: {"Marking seen on each link": {set: [["r3–r5", "none", "TC 5"]]}}
```

### Reserved labels and the `P` and `E` flags

RFC 3032 §2.1 reserves some special-purpose labels:

- `0`: IPv4 Explicit-Null.
- `2`: IPv6 Explicit-Null.
- `3`: Implicit-Null. This is a control-plane signal that means "pop". It never appears on the wire.

The prefix's originator tells every penultimate router which action to take (RFC 8667 §2.1.1.3, RFC 8402 §3.1.2). It uses two bits in Prefix-SID sub-Type-Length-Value (sub-TLV) 3:

```mermaid
flowchart TD
  CheckP{"Originator P flag<br/>(No-PHP)"}
  CheckP -->|"P = 0 (E ignored)"| PHP["Penultimate POP<br/>(implicit-null, bare IP on wire)"]
  CheckP -->|"P = 1"| CheckE{"Originator E flag<br/>(Explicit-Null)"}
  CheckE -->|"E = 1"| ExpNull["Penultimate SWAP -> Label 0<br/>(IPv4 Explicit-Null, TC field kept)"]
  CheckE -->|"E = 0"| UHP["Penultimate SWAP -> Node-SID<br/>(UHP: egress pops via lo)"]
```

The two bits sit in one flags byte inside the Prefix-SID sub-TLV. That sub-TLV rides inside the TLV 135 entry for `10.255.0.5/32`, in the Link State Protocol Data Unit (LSP) that `r5` floods (RFC 8667 §2.1). Here is the sub-TLV after Task 1, then its flags byte blown up:

```figure
type: header
title: Prefix-SID sub-TLV that r5 attaches to 10.255.0.5/32 after Task 1
note: "Layout from RFC 8667 §2.1."
fields:
  - {name: Type, bits: 8, value: 3}
  - {name: Length, bits: 8, value: 6, about: "6 with a 4-byte index, 5 with a 3-byte label"}
  - {name: Flags, bits: 8, value: "0x70", highlight: true, about: "R N P E V L and two unused bits"}
  - {name: Algorithm, bits: 8, value: 0, about: "0 is plain shortest path"}
  - {name: SID/Index, bits: 32, value: 5, about: "an index: each router adds its own SRGB base, 16000 + 5 = 16005"}
```

```figure
type: header
title: The Prefix-SID flags byte, as r5 sends it with explicit-null
note: "Flags from RFC 8667 §2.1."
width: 8
fields:
  - {name: R, bits: 1, value: 0, about: "Re-advertisement: set when the prefix was leaked between levels or redistributed"}
  - {name: N, bits: 1, value: 1, about: "Node-SID: this SID names the router itself"}
  - {name: P, bits: 1, value: 1, highlight: true, about: "No-PHP: the penultimate hop must not pop"}
  - {name: E, bits: 1, value: 1, highlight: true, about: "Explicit-Null: swap to label 0 (IPv4) or 2 (IPv6)"}
  - {name: V, bits: 1, value: 0, about: "Value: 1 if the field carries a label, 0 for an index"}
  - {name: L, bits: 1, value: 0, about: "Local: 1 if the value only means something on this router"}
  - {name: unused, bits: 2, value: 0}
```

Read the byte left to right: `0 1 1 1 0 0 0 0` is `0x70`. Before Task 1 only the N bit was set, `0x40`. With `no-php-flag` instead of `explicit-null` it would be `0x60`.

The flags are the *originator's* instruction to everyone else. `r5` never changes its own forwarding; it only tells its upstream neighbors what to put on the last link. That's a sensible split: only the last router knows whether it needs the label, and only the router before it can leave the label on.

That is also why a router that leaks the prefix into another level (and sets R) must set P and clear E on the copy it sends on (RFC 8667 §2.1.1.3). Packets then reach the leaking router still carrying the Prefix-SID. It can then stitch them into the path toward the real originator.

| `P` (No-PHP) | `E` (Explicit-Null) | FRRouting (FRR) keyword | Penultimate hop (`r3` / `r2`) action | Egress Label Forwarding Information Base (LFIB) |
|--------------|---------------------|----------------------------------|--------------------------------------|-------------------------------------------------|
| `0` | `0` (or `1`, ignored) | *(default)* | **Pop** (`implicit-null`, reserved label `3`, never sent on wire) | None needed — receives bare IP |
| `1` | `1` | `explicit-null` | **Swap** Node-SID → label **`0`** (IPv4 Explicit-Null, RFC 3032 §2.1; label `2` for IPv6) | None needed — kernel pops label `0` automatically |
| `1` | `0` | `no-php-flag` | **Swap** Node-SID → **Node-SID** (UHP) | Local **Pop** entry (`16001 → lo`) |

### Explicit-Null and No-PHP in `show` output

Two rules govern these flags. First, when `P=0` the `E` flag is **ignored** (RFC 8667 §2.1.1.3). So Explicit-Null always sets both `P=1` and `E=1`; `show isis database detail` shows `Flags: NODE NO-PHP EXPLICIT-NULL`.

Second, the two non-PHP modes trade egress state for label identity:

- **`explicit-null` (`r5`):** `r3`'s LFIB changes `16005` from `implicit-null` to `IPv4 Explicit Null`. Packets cross `r3–r5` carrying `Label: 0`, so there is a TC field on the last link again. `r5` needs no extra LFIB entry, because the Linux MPLS stack pops label `0` automatically.
  - **What the field is for.** On a router that copies the marking from label to label, the last router receives the provider's priority, which is what the flag is for ([RFC 8667 §2.1.1.3](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1.1.3)).
  - **What this lab shows.** The Linux kernel doesn't copy it: its v6.8 source writes TC 0 into every label it pushes or swaps ([the MPLS forwarding code](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c)). So you see the field, always at 0.
- **`no-php-flag` (`r1`):** `r2`'s LFIB changes `16001` from `implicit-null` to `16001`. The original Node-SID now travels all the way to `r1`. In return, `r1` installs a local pop entry (`Inbound Label: 16001`, `Nexthop: lo`, `Outbound Label: -`). It performs one extra MPLS lookup, so it can identify the exact SID that delivered the packet.

## Why keep a label on the final hop?

In this lab you test both non-PHP modes side by side:

- `explicit-null` on `r5`, so forward `h1 → h2` packets cross `r3–r5` carrying label `0`.
- `no-php-flag` on `r1`, so return `h2 → h1` packets arrive at `r1` still carrying `16001`.

Step through one round trip with both flags set: label 0 on the last link one way, the full Node-SID on the last link the other way.

```show
title: Explicit-Null (label 0) on r3–r5 and No-PHP (label 16001) on r2–r1
text: Step through an echo request and its reply after Tasks 1 and 2. Live captures MPLS frames on r3–r5 during Steady ping h1 → h2.
live: {link: "r3:eth2", filter: "mpls", match: "Echo", label: "MPLS 0 / 16001", color: "#2b8a3e"}
simulate:
  - caption: r1 pushes r5's Node-SID 16005 on the echo request for h2, and r2 swaps it unchanged toward r3, as before.
    send:
      - {from: r1, to: r2, label: "PUSH 16005", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "16005, S=1", TC: "0", destination: 192.168.2.10}, tag: [label]}
      - {from: r2, to: r3, label: "SWAP 16005→16005", color: "#e8590c", at: 0.7, pdu: {proto: MPLS + IPv4, label: "16005, S=1", TC: "0", destination: 192.168.2.10}, tag: [label]}
  - caption: r5 now advertises P=1 and E=1, so r3, the hop before r5, swaps 16005 for label 0 (IPv4 Explicit-Null) instead of popping. The r3–r5 link carries a label, so there is a TC field on the last hop (always 0 on this lab's Linux routers); r5 pops label 0 automatically.
    send:
      - {from: r3, to: r5, label: "SWAP 16005→0 (Exp-Null)", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, label: "0 (Explicit-Null), S=1", TC: "0", destination: 192.168.2.10}, new: [label], tag: [label]}
  - caption: The reply goes the other way on r1's Node-SID. r5 pushes 16001 and r3 swaps it unchanged toward r2.
    send:
      - {from: r5, to: r3, label: "PUSH 16001", color: "#c2255c", pdu: {proto: MPLS + IPv4, label: "16001, S=1", destination: 192.168.1.10}, tag: [label]}
      - {from: r3, to: r2, label: "SWAP 16001→16001", color: "#c2255c", at: 0.7, pdu: {proto: MPLS + IPv4, label: "16001, S=1", destination: 192.168.1.10}, tag: [label]}
  - caption: r1 advertises P=1 and E=0 (no-PHP), so r2 keeps 16001 instead of popping it. r1 receives its own Node-SID and pops it with its local entry (16001 → lo), so it knows exactly which SID delivered the packet.
    send:
      - {from: r2, to: r1, label: "KEEP 16001 (No-PHP)", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, label: "16001, S=1", destination: 192.168.1.10}, tag: [label]}
```

**Predict.** The concepts above say which LFIB entries change. Before both tasks, `h1`'s ping replies show a Time to Live (TTL) of `ttl=60`. After you add `explicit-null` on `r5` and `no-php-flag` on `r1`, will the replies still show `ttl=60`? If not, which router's new behavior changes it? Run `ping -c 3 192.168.2.10` on `h1` after Task 2 to check.

**Task 1.** On `r5`, add `explicit-null` to its Node-SID advertisement:

```on:r5
configure terminal
router isis core
 segment-routing prefix 10.255.0.5/32 index 5 explicit-null
exit
end
```

```vendors
ios-xr:
  cmd: |
    router isis core
     interface Loopback0
      address-family ipv4 unicast
       prefix-sid index 5 explicit-null
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
junos:
  cmd: |
    set protocols isis source-packet-routing explicit-null
  doc: https://apps.juniper.net/cli-explorer/info/source-packet-routing-edit-protocols-isis
```

**Task 2.** On `r1`, add `no-php-flag` to its Node-SID advertisement:

```on:r1
configure terminal
router isis core
 segment-routing prefix 10.255.0.1/32 index 1 no-php-flag
exit
end
```

Inspect the updated Prefix-SID flags in the Link-State Database (LSDB) and the resulting LFIB changes on `r3`, `r2`, and `r1`:

```on:r3
show isis database detail r5.00-00
show mpls table
```

```vendors
ios-xr:
  cmd: |
    show isis database verbose r5.00-00
    show mpls forwarding
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
```

```on:r2
show mpls table
```

```on:r1
show mpls table
```

On `r3`, `r5.00-00` now advertises `Flags: NODE NO-PHP EXPLICIT-NULL`, and `16005` swaps to `IPv4 Explicit Null` (label `0`):

```text
--- r3 ---
 Inbound Label  Type        Nexthop   Outbound Label
 ---------------------------------------------------------
 16005          SR (IS-IS)  10.0.4.1  IPv4 Explicit Null

--- r2 ---
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 16001          SR (IS-IS)  10.0.1.0  16001

--- r1 ---
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 16001          SR (IS-IS)  lo        -
```

Start **Steady ping h1 → h2 (30 s)** from **Tests**. Open **Capture** on `r3–r5` with the **MPLS** preset, and expand an echo request (`192.168.1.10 → 192.168.2.10`):

```text
MultiProtocol Label Switching Header, Label: 0 (IPv4 Explicit-Null), Exp: 0, S: 1, TTL: 61
    0000 0000 0000 0000 0000 .... .... .... = MPLS Label: IPv4 Explicit-Null (0)
```

On `r1–r2`, expand an echo reply (`192.168.2.10 → 192.168.1.10`) and confirm `MPLS Label: 16001` arrives intact at `r1` before `r1` pops it via `lo`.

### What happened

Setting `explicit-null` on `r5` flipped both `P` and `E` in `r5.00-00`'s Prefix-SID sub-TLV. So `r3`'s LFIB changed `16005` from `implicit-null` to `IPv4 Explicit Null` (label `0`). In the capture on `r3–r5`:

- `Label: 0` confirms the shim survived the last hop.
- `Exp: 0` carries the 3-bit TC field. It would read 0 here for marked traffic too, by the kernel source.
- `S: 1` marks Bottom of Stack: IPv4 follows immediately.
- `TTL: 61` shows three hops decremented it (`r1`, `r2`, `r3`).

Setting `no-php-flag` on `r1` flipped only `P` (`P=1, E=0`). So `r2` kept `16001` intact (`16001 → 16001`) on `r2–r1`. `r1` installed `16001` with **`Nexthop: lo`** and **`Outbound Label: -`**. That is local termination: pop the label and hand the inner IPv4 packet to `r1`'s routing table.

Step through both changes as the routers saw them: the flags flood in IS-IS, and each penultimate router rewrites one LFIB entry.

```show
title: Two flags, two LFIB changes
text: Step through Task 1 on r5 and Task 2 on r1, then one echo request and its reply.
simplifies: LSP flooding is drawn on one link each. Only the entries for 16005 and 16001 are shown.
tables:
  "LFIB entries that change":
    columns: [router, inbound, outbound]
    rows:
      - [r3, "16005", implicit-null]
      - [r2, "16001", implicit-null]
simulate:
  - caption: r5 re-advertises its Prefix-SID with P=1 and E=1. r3, its penultimate hop, changes 16005 to swap to label 0.
    send: [{from: r5, to: r3, label: "LSP r5: NO-PHP EXPL-NULL", color: "#1c7ed6"}]
    tables: {"LFIB entries that change": {set: [[r3, "16005", "IPv4 Explicit Null"]]}}
  - caption: r1 re-advertises with P=1 and E=0. r2 changes 16001 to keep the label, and r1 adds a local entry that pops 16001 via lo.
    send: [{from: r1, to: r2, label: "LSP r1: NO-PHP", color: "#1c7ed6"}]
    tables: {"LFIB entries that change": {set: [[r2, "16001", "16001"], [r1, "16001", "pop via lo"]]}}
  - caption: The echo request crosses r3–r5 with label 0, TTL 61.
    send: [{path: [h1, r1, r2, r3, r5, h2], label: "16005 … label 0", color: "#e8590c"}]
    ports: {r3:eth2: {text: label 0, tone: ok}}
  - caption: The reply crosses r2–r1 still carrying 16001. r1 pops it itself, costing one more TTL, and then routes the IPv4 packet to h1.
    send: [{path: [h2, r5, r3, r2, r1, h1], label: "16001 … 16001", color: "#c2255c"}]
    ports: {r2:eth1: {text: label 16001, tone: ok}}
```

The same two changes in the routers' own `show mpls table`:

```show
title: "The label tables after each flag"
text: Step through show mpls table on r3, r2 and r1 after Tasks 1 and 2.
simplifies: "Only the entries for 16005 and 16001, from one run (this README). The before values are the previous lab's default (pop one hop early)."
scene:
  - {type: terminal, host: "r3, r2, r1 (vtysh)", prompt: "#", from: "srmpls-segment-routing-php-flags, show mpls table after Tasks 1 and 2 (this README)"}
  - type: table
    from: "srmpls-segment-routing-php-flags, the LFIB changes in this README"
tables:
  "entries that change":
    columns: [router, in label, before, after]
    rows:
      - [r3, "16005", "implicit-null (pop)", "-"]
      - [r2, "16001", "implicit-null (pop)", "-"]
      - [r1, "16001", "(none)", "-"]
simulate:
  - caption: "Task 1: r5 asks to keep a label on the last hop and to make it label 0 (no-PHP and explicit-null flags). r3, the router before r5, now swaps 16005 to label 0 (IPv4 Explicit Null) instead of popping it."
    run:
      cmd: show mpls table
      out: |
        --- r3 ---
         Inbound Label  Type        Nexthop   Outbound Label
         ---------------------------------------------------------
         16005          SR (IS-IS)  10.0.4.1  IPv4 Explicit Null
      hl: {"IPv4 Explicit Null": ok}
    tables: {"entries that change": {set: [[r3, "16005", "implicit-null (pop)", "label 0 (Explicit Null)"]]}}
    mark: {"entries that change": {r3: {after: ok}}}
  - caption: "Task 2: r1 asks only to keep the label (no-PHP). r2, the router before r1, now keeps 16001 as it is (16001 → 16001)."
    run:
      cmd: show mpls table
      out: |
        --- r2 ---
         Inbound Label  Type        Nexthop   Outbound Label
         -----------------------------------------------------
         16001          SR (IS-IS)  10.0.1.0  16001
      hl: {"10.0.1.0  16001": ok}
    tables: {"entries that change": {set: [[r2, "16001", "implicit-null (pop)", "16001 (kept)"]]}}
    mark: {"entries that change": {r2: {after: ok}}}
  - caption: "So r1 gets a new entry of its own: 16001 arrives, r1 pops it itself (next hop lo, no outbound label) and routes the IPv4 packet inside."
    run:
      cmd: show mpls table
      out: |
        --- r1 ---
         Inbound Label  Type        Nexthop   Outbound Label
         -----------------------------------------------------
         16001          SR (IS-IS)  lo        -
      hl: {"16001          SR (IS-IS)  lo        -": info}
    tables: {"entries that change": {set: [[r1, "16001", "(none)", "pop here, via lo"]]}}
    mark: {"entries that change": {r1: {after: info}}}
```

<details class="deeper"><summary>Going deeper: what the egress router does with label 0, and where UHP is really needed</summary>

**Label 0 at the egress.** When `r5` receives a frame with EtherType `0x8847` and label `0` on
top, it doesn't search its LFIB for a prefix. Label 0 is defined to mean "pop, then route the
IPv4 packet underneath" (RFC 3032 §2.1), so the Linux kernel handles it as a built-in entry. If
`S=0`, another label follows and the router looks that one up instead; that is how a Virtual Private
Network (VPN) label can sit under label 0. Label 2 is the same for IPv6. A router must only accept label 0 at the bottom
of the stack in the original RFC; RFC 4182 relaxed that, so label 0 may appear anywhere. The reason was the Pipe model: a provider that wants its own marking honored
at the egress needs the null label *on top*, with the VPN label under it
([RFC 4182 §3](https://www.rfc-editor.org/rfc/rfc4182.html#section-3)).

**Where UHP is really needed.** RFC 8667 §2.1.1.3 names one case for `P=1, E=0`: a router that
*stitches* the packet onward. An IS-IS Level-1-2 router that propagates another router's prefix
from one level to the other must set `P` and clear `E` on that prefix's SID, so the SID reaches the
Level-1-2 router intact and it can look it up and swap it into the path in the other level.

</details>

<details class="deeper"><summary>Going deeper: egress TTL decrement and multi-algorithm visibility</summary>

Notice that `h1`'s ping replies drop from `ttl=60` to `ttl=59`. The extra local MPLS pop lookup on `r1` decrements the Time to Live (TTL) once more than PHP did.

That's how Linux does it, not a rule of MPLS. By its source, the kernel takes one off for the label, passes the packet to its own loopback, and then forwards it as IP, which takes off another. In the uniform model of RFC 3443, the total should be the same with PHP and without ([§3.1](https://www.rfc-editor.org/rfc/rfc3443.html#section-3.1)). So don't read a lower TTL after a change like this one as a longer path.

Keeping the actual Node-SID (`no-php-flag`) also matters when one router advertises several Prefix-SIDs, for example Algorithm 0 shortest path plus a low-latency Flexible Algorithm. `explicit-null` collapses both into label `0` on the last link. `no-php-flag` preserves which SID delivered the packet, for egress accounting.

</details>

```quiz
question: "After Task 1, why does r5 need no new LFIB entry to receive the echo requests?"
choices:
  - text: "The last link carries label 0, IPv4 Explicit-Null, which the router pops automatically"
    correct: true
    why: "Label 0 is a reserved label meaning 'pop me and look at IPv4'. No per-prefix state is needed at r5."
  - text: "Because r3 still pops 16005"
    why: "r3 no longer pops: after Task 1 it swaps 16005 for label 0, as the capture on r3–r5 shows."
  - text: "Because r5 ignores MPLS on its eth1"
    why: "r5 processes the label; it is just a reserved one with a built-in action."
```

```quiz
question: "After Task 2 r1 advertises P=1, E=0. Which router's LFIB changes for 16001, and how?"
choices:
  - text: "r2's: it swaps 16001 for 16001 instead of popping, and r1 adds a pop via lo"
    correct: true
    why: "r2 is the penultimate hop toward r1. With P=1 and E=0 it keeps the Node-SID (UHP), so r1 must pop its own label."
  - text: "r3's: it swaps 16001 for label 0"
    why: "Label 0 would need E=1; and r3 is not the penultimate hop toward r1."
  - text: "Only r1's: the other routers don't care"
    why: "The P flag is an instruction to the penultimate router, so r2's entry is the one that changes."
```

```quiz
question: "h1's ping replies drop from ttl=60 to ttl=59 after Task 2. Why?"
choices:
  - text: "r1 now pops 16001 itself, one more MPLS lookup that decrements TTL"
    correct: true
    why: "With UHP the egress router does a label lookup and an IP lookup, so the reply loses one more hop of TTL."
  - text: "The reply takes a longer path"
    why: "The path is the same r5–r3–r2–r1; only the last-hop label handling changed."
  - text: "Label 0 costs an extra hop"
    why: "Label 0 is on r3–r5 for the request; the reply's TTL change comes from r1's own pop of 16001."
```

## Summary

- PHP lets the egress router do one lookup instead of two. The router before it pops the label, but only because the egress asked for it.
- The cost is the last link: the label is gone, and so are its Traffic Class bits. The Pipe model works only without PHP.
- The router that originates the prefix decides, with two flags. P=0 asks for the pop, P=1 with E=1 for label 0, and P=1 with E=0 for the unchanged Node-SID.
- When P is 0, the E flag is ignored.
- With Explicit-Null, the egress needs no extra table entry, because label 0 has a built-in meaning. With No-PHP it needs a local pop entry, and it can see which SID delivered the packet.
- The Linux kernel in this lab writes 0 into the Traffic Class of every label it pushes or swaps, so the field is there but carries no marking.
- You set Explicit-Null on r5 and No-PHP on r1, and saw label 0 on r3–r5 and label 16001 on r2–r1. With No-PHP on r1, h1's replies showed a TTL of 59 instead of 60.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Penultimate Hop Popping (PHP) | The router before the egress pops the label, so the egress does only an IP lookup | Why PHP exists, and why popping early can hurt |
| Traffic Class (TC) | The 3-bit field in the label that carries the provider's priority marking | Why PHP exists, and why popping early can hurt |
| Pipe model | The egress queues the packet by the provider's marking; it needs a label on the last link | Why PHP exists, and why popping early can hurt |
| Short Pipe model | The last hop queues by the customer's inner marking, so PHP is fine | Why PHP exists, and why popping early can hurt |
| Uniform model | The provider's marking is written into the IP header at the pop | Why PHP exists, and why popping early can hurt |
| Implicit null (3) | A signal that means "pop"; it never appears on the wire | Reserved labels and the P and E flags |
| Explicit null (0 or 2) | A reserved label sent on the last link: 0 for IPv4, 2 for IPv6 | Reserved labels and the P and E flags |
| P flag (No-PHP) | Tells the hop before the originator not to pop the label | Reserved labels and the P and E flags |
| E flag (Explicit-Null) | With P set, asks for the reserved label 0 or 2 instead of the Node-SID | Reserved labels and the P and E flags |
| Ultimate-Hop Popping (UHP) | The last router receives its own Node-SID and pops it itself | Scenario |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-segment-routing-php-flags
```

## Security lens

- Under PHP, Quality of Service (QoS) and DiffServ markings carried in the MPLS TC bits disappear on the last hop. High-priority traffic can lose its protection, or untrusted IP DSCP markings can bleed into egress queues.
- Under `no-php-flag`, an egress router installs a local pop entry for its own Node-SID. If an untrusted interface accepts labeled MPLS frames, an attacker can send packets with label `16001` straight to `r1` to reach internal routes.
- Notice it: `show isis database detail` shows unexpected `NO-PHP` or `EXPLICIT-NULL` flags, and `show mpls table` on the egress router lists `lo` pop entries.
- Stop it: standardize on `explicit-null` or `no-php-flag` across the domain where Pipe-model QoS or egress accounting is required. Disable MPLS input on all edge and customer interfaces.

## Further consideration

1. **Multi-algorithm visibility:** Suppose `r5` advertises two different Prefix-SIDs (one for Algorithm 0 shortest path and another for a low-latency Flexible Algorithm). Why does `no-php-flag` preserve information on `r5` that `explicit-null` loses?
2. **Hardware cost of UHP vs PHP:** Why did early MPLS routers invent Penultimate-Hop Popping in the first place, and why might a carrier today turn on `explicit-null` or `no-php-flag` anyway?
3. **Explicit-Null for IPv6:** if `r5`'s Node-SID were for an IPv6 loopback, which reserved label would `r3` send on the last link, and what would `r5` do with it?

## Reference

- [RFC 8667 §2.1, §2.1.1.3](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1): Prefix-SID sub-TLV layout and flags byte; IS-IS Prefix-SID `P` (No-PHP) and `E` (Explicit-Null) flags, including P and E when propagating a prefix between levels (§2.1.1.3)
- [RFC 8402 §3.1.2](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1.2): the IGP signals whether the last hop's neighbor removes the segment (NEXT) or keeps it (CONTINUE)
- [RFC 8660 §2.10.2](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.10.2): the NEXT operation on Global SIDs: pop the label, then apply its instruction
- [RFC 3031 §3.16](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.16): why penultimate hop popping exists and why the egress must ask for it
- [RFC 3443 §3.1](https://www.rfc-editor.org/rfc/rfc3443.html#section-3.1): TTL in the uniform model, with and without PHP
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): reserved labels: `0` (IPv4 Explicit-Null), `2` (IPv6 Explicit-Null) and `3` (Implicit-Null)
- [RFC 3270 §2.6](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6): DiffServ tunneling models over MPLS; Pipe works only without PHP (§2.6.2), Short Pipe works with PHP (§2.6.2.1), Uniform (§2.6.3)
- [RFC 4182](https://www.rfc-editor.org/rfc/rfc4182.html): Explicit Null may appear anywhere in the label stack, and why ([§3](https://www.rfc-editor.org/rfc/rfc4182.html#section-3))
- [Linux net/mpls/af_mpls.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/mpls/af_mpls.c): built-in table entries for labels 0 and 2; Traffic Class 0 in pushed and swapped labels ([v6.8](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c), and [the push in mpls_iptunnel.c](https://github.com/torvalds/linux/blob/v6.8/net/mpls/mpls_iptunnel.c))
- [FRR IS-IS Segment Routing documentation](https://docs.frrouting.org/en/latest/isisd.html#segment-routing): `explicit-null` and `no-php-flag`
