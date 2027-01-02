# LDP label allocation and advertisement filtering

## Introduction

**The problem.** By default, the Label Distribution Protocol (LDP) hands out a label for every
prefix the Interior Gateway Protocol (IGP) knows, including every link between routers. A provider's
core only ever sends labeled traffic to the loopbacks of its edge routers, so most of those labels
are never used, yet every router still stores and exchanges them. This lab trims them to the
loopbacks, and then filters what one router tells its neighbors.

**Where it came from.** `mpls-primer` and `mpls-reading-mpls-and-ldp` tell the Multiprotocol Label
Switching (MPLS) and LDP stories. Labeling only what matters was already common. Request for Comments (RFC) 5037 reports a 2004 survey of LDP operators: of the 8 who answered this question, 6 had about as many labeled prefixes as routers, and only 2 about as many as IGP routes ([RFC 5037 §2.3](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.3)).

**Where this lab fits.** This is the fifth lab of the `mpls-ldp` series, after
`mpls-ldp-ordered-control`. The host-route-only labels you set here are the ones the `mpls-l3vpn`
series relies on. The next lab, `mpls-ldp-ttl-traceroute`, looks at what a traceroute sees of this core.

## Before you start

- `mpls-ldp-ordered-control`: Ordered Control, where a router advertises a label only after its next hop has sent one, and the Label Withdraw message that takes a label back. That lab leaves Ordered Control enabled across `pe1`, `p1`, `p2`, and `pe2`.
- From the earlier labs in this series: the difference between the table of all labels heard and the table of labels used, and what implicit null and explicit null ask a neighbor to do.
- Border Gateway Protocol (BGP) in outline: a BGP route names a next hop, which the router must itself look up.

## Scenario

All four routers (`pe1`, `p1`, `p2`, `pe2`) now run Label Distribution Protocol (LDP) with Ordered Control, but FRRouting (FRR) still allocates and advertises a Multiprotocol Label Switching (MPLS) label for **every** Interior Gateway Protocol (IGP) prefix — including every `/31` transit link and every `/24` Local Area Network (LAN). In this lab you restrict local label allocation to `/32` host routes and add an outbound advertisement Access Control List (ACL) on `pe2`.

| Node | Role | Loopback (`lo`) | Core Interfaces |
|------|------|-----------------|-----------------|
| `pe1` | Label Edge Router (LER) | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → `p1` |
| `p1` | Core Label Switching Router (LSR) | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `pe1`, `eth2` `10.0.2.0/31` → `p2` |
| `p2` | Core LSR | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `p1`, `eth2` `10.0.3.0/31` → `pe2` |
| `pe2` | Egress LER | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → `p2` |

## Concepts for this lab

For the full background on LDP label distribution, read `mpls-reading-mpls-and-ldp`. Everything you need for this lab is taught here.

### Why `/32` loopbacks are enough

Picture a real service-provider backbone with 500 routers and 2,000 point-to-point `/31` links (made-up numbers, the lesson's own illustration). By default, LDP allocates and advertises thousands of labels for transit links that **never** serve as a Border Gateway Protocol (BGP) next hop. Cisco says such labels use more memory and add LDP processing in the core, and that allocating fewer reduces the messages exchanged with peers ([Cisco](https://www.cisco.com/en/US/docs/ios/mpls/configuration/guide/mp_ldp_alloc_filter.html)). Each binding also lands in the Label Information Base (LIB) and, as the lab shows later, can leave a Label Forwarding Information Base (LFIB) entry.

The surplus comes from LDP's own habits. In FRR and Cisco Internetwork Operating System (IOS) it labels every IGP prefix without being asked, and each neighbor keeps what it hears. Cisco presents its own filter as a way to make LDP scale and converge better ([Cisco](https://www.cisco.com/en/US/docs/ios/mpls/configuration/guide/mp_ldp_alloc_filter.html)).

A BGP-free core, whose inner routers carry no BGP routes, only needs a Label Switched Path (LSP) between the `/32` loopbacks of the Provider Edge (PE) routers. Say `pe1` learns a customer route whose BGP next hop is `10.255.0.4`. It looks that next hop up in turn (this is called recursion), which leads it onto the LSP for `10.255.0.4/32`. It never needs a label for `10.0.3.0/31` or any other transit subnet.

This is how the MPLS architects described it: the IGP keeps a host route for each border router, and the interior routers hand out labels for those host routes ([Request for Comments (RFC) 3031 §4.6](https://www.rfc-editor.org/rfc/rfc3031.html#section-4.6)). The host route itself must survive all the way across. A router should use a received label only when its routing table has exactly that prefix ([RFC 5036 §3.5.7.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.5.7.1)), so summarizing the loopbacks in the IGP breaks the very LSPs you kept.

The trade-off is that anything you filter out travels as plain Internet Protocol (IP). That is harmless while the core has a route to it. It is a problem for a packet that depended on a label to get across.

```show
title: "Why pe1 only ever needs the loopback label"
text: Simulated. A BGP route recurses onto the LSP for its next hop, a /32 loopback.
tables:
  "pe1: what a customer packet uses":
    columns: [step, result]
    rows: []
simulate:
  - caption: pe1 has a BGP route whose next hop is pe2's loopback, 10.255.0.4. It recurses onto the LDP route for 10.255.0.4/32 and its label.
    tables: {"pe1: what a customer packet uses": {set: [[BGP next hop, 10.255.0.4], [LSP used, "LDP label for 10.255.0.4/32"]]}}
  - caption: The packet crosses the core on that one label. Labels for the /31 links and /24 LANs are never pushed by anything, yet every router allocates, stores and advertises them.
    send:
      - {path: [pe1, p1, p2, pe2], label: "[label for 10.255.0.4/32]", color: "#e8590c", pdu: {proto: MPLS + IPv4, FEC: 10.255.0.4/32, label: "p1's label"}}
    tables: {"pe1: what a customer packet uses": {set: [[labels never used, "10.0.x.x/31, 192.168.x.0/24"]]}}
```

### Allocation filtering vs advertisement filtering

FRR provides two distinct filters under `mpls ldp` → `address-family ipv4`. They are a feature of the router's software; the LDP standard, RFC 5036, doesn't define them:

| Filter | FRR command | What it stops |
|---|---|---|
| **Local allocation filter** | `label local allocate host-routes` | Never allocates a local label for non-`/32` prefixes at all; shrinks the LIB, and no new LFIB entries are made for them |
| **Outbound advertisement filter** | `label local advertise to <peer-acl> for <prefix-acl>` | Still allocates local labels, but advertises matching prefixes only to matching LDP peers |

```mermaid
flowchart LR
  igp["IS-IS RIB<br/>/31 links, /24 LANs, /32 loopbacks"] --> alloc{"label local allocate<br/>host-routes"}
  alloc -->|"/31, /24 dropped"| x["No local label"]
  alloc -->|"/32 loopbacks"| lib["LIB (4 loopbacks)"]
  lib --> adv{"label local advertise<br/>to LDP-PEERS for LOOPBACKS"}
  adv -->|"permitted"| peer["Advertised to p2"]
```

The RFC doesn't define these commands. It leaves the decision of when to advertise a label to each router ([RFC 5036 §1.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-1.2)), so filters and their names differ from vendor to vendor. The two filters sit at different points of the same pipeline, so they have different side effects:

- **Allocation** happens first, per Forwarding Equivalence Class (FEC): per prefix. With `host-routes`, `p1` never gives `192.168.2.0/24` a local label, so it never sends a Label Mapping for it to *any* peer and never installs an incoming-label entry for it. Because peers only send what they allocate, the remote bindings for `/31`s and `/24`s disappear from every LIB once all four routers filter.
- **Advertisement** happens per FEC *and per peer*. The local label still exists in `pe2`'s LIB, and `pe2` still installs it in its own LFIB; it is simply not sent to peers the ACL doesn't permit. A peer that never hears the binding can't build an LSP through `pe2` for that FEC.

A worked example with this lab's prefixes, after Task 1. "Plain IPv4" means plain Internet Protocol version 4 (IPv4), with no label:

| FEC on `p1` | Allocated? | Why | Packets from `h1` to it travel… |
|---|---|---|---|
| `10.255.0.4/32` | yes | a host route | labeled: push at `pe1`, swap at `p1`, `p2` swaps to explicit null |
| `10.0.3.0/31` | no | not `/32` | as plain IPv4 |
| `192.168.2.0/24` | no | not `/32` | as plain IPv4 |

That last row is fine in a real core: customer prefixes live in Virtual Routing and Forwarding (VRF) tables and ride the loopback LSPs behind a Virtual Private Network (VPN) label, and Internet prefixes ride them through BGP next-hop recursion. Only the PE loopbacks need transport labels.

<details class="deeper"><summary>Going deeper: the other FRR filters, and how other vendors default</summary>

FRR's `ldpd` has four filter hooks under `address-family ipv4`, all taking access lists:

| Command | Direction | Effect |
|---|---|---|
| `label local allocate host-routes` / `label local allocate for ACL` | local | which FECs get a local label at all |
| `label local advertise [to PEER-ACL] for PREFIX-ACL` | outbound | which bindings go to which peers |
| `label local advertise explicit-null [for ACL]` | outbound | label 0 instead of implicit null for the router's own FECs (`mpls-ldp-php-explicit-null`) |
| `label remote accept [from PEER-ACL] for PREFIX-ACL` | inbound | which received bindings are kept in the LIB |

`for ACL` is tighter than `host-routes` when the IGP carries `/32`s that aren't PE loopbacks, such as anycast service addresses: you list exactly the loopback block.

Vendors start from opposite ends. Junos LDP by default advertises only the loopback address and needs an `egress-policy` to advertise more. Cisco Internetwork Operating System (IOS) allocates a local label for every non-BGP route learned from the IGP, like FRR, until you configure `mpls ldp label` with `allocate global host-routes` or `allocate global prefix-list`.

In a mixed network this matters: by default a Junos egress PE doesn't advertise a label for its connected `/24`, so a directly attached Cisco or FRR router forwards that `/24` unlabeled whatever its own settings.

Farther away it depends on the routers between. One that runs independent control may advertise its own label before it has one from downstream ([RFC 5036 §2.6.1.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.1.1)), so a distant ingress can still push a label for an LSP that ends early. Operators in the 2004 survey named this difference in what gets labeled first among the challenges of mixing vendors ([RFC 5037 §2.5](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.5)).

</details>

```show
title: "Two filters: do not allocate, or do not tell"
text: Simulated, Task 1 then Task 2.
tables:
  "pe2: LIB entries":
    columns: [FEC, local label, advertised to p2]
    rows:
      - [10.255.0.4/32, "yes", "yes"]
      - [10.0.3.0/31, "yes", "yes"]
      - [192.168.2.0/24, "yes", "yes"]
simulate:
  - caption: "Task 1, allocation filter: `label local allocate host-routes` stops pe2 allocating local labels for non-/32 prefixes. Its labels for the /31 and /24 are withdrawn."
    send:
      - {from: pe2, to: p2, label: "Label Withdraw", color: "#c92a2a", pdu: {proto: LDP Label Withdraw, LDP ID: "10.255.0.4:0", FEC: "10.0.3.0/31, 192.168.2.0/24"}}
    tables: {"pe2: LIB entries": {set: [[10.0.3.0/31, "no", "no"], [192.168.2.0/24, "no", "no"]]}}
  - caption: "Task 2, advertisement filter: pe2 still allocates labels for what is left, but only sends the ones in LOOPBACKS, and only to peers in LDP-PEERS (p2, 10.255.0.3)."
    send:
      - {from: pe2, to: p2, label: "Label Mapping", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, LDP ID: "10.255.0.4:0", FEC: 10.255.0.4/32, label: "exp-null (0)"}}
    tables: {"pe2: LIB entries": {set: [[10.255.0.4/32, "yes", "yes (in LOOPBACKS)"]]}}
```

## Shrink the LIB, then filter what pe2 tells

Before changing anything, inspect the LIB on `p1`:

```on:p1
show mpls ldp ipv4 binding
```

```text
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 10.0.1.0/31          10.255.0.1      imp-null    imp-null          no
ipv4 10.0.2.0/31          10.255.0.3      imp-null    imp-null          no
ipv4 10.0.3.0/31          10.255.0.3      16          imp-null         yes
ipv4 10.255.0.1/32        10.255.0.1      17          imp-null         yes
ipv4 10.255.0.2/32        0.0.0.0         imp-null    -                 no
ipv4 10.255.0.3/32        10.255.0.3      18          imp-null         yes
ipv4 10.255.0.4/32        10.255.0.3      19          19               yes
ipv4 172.20.20.0/24       10.255.0.1      imp-null    imp-null          no
ipv4 172.20.20.0/24       10.255.0.3      imp-null    imp-null          no
ipv4 192.168.1.0/24       10.255.0.1      20          imp-null         yes
ipv4 192.168.2.0/24       10.255.0.3      21          21               yes
```

Even in this tiny four-router lab, `p1` holds bindings for `/31` core links, `/24` LANs, and `/32` loopbacks. Read the columns like this:

- `Local Label` is the label `p1` gave the FEC and told its peers.
- `Remote Label` is what the peer in `Nexthop` (shown by its LDP router ID) gave it.
- `In Use` says whether the binding came from the IGP next hop and is programmed.

One row is a surprise: `172.20.20.0/24` is the lab's management network on every node's `eth0`. It is a connected route on every router, so each one gives it implicit null and advertises it. Nothing in LDP knows it isn't part of the core. That is exactly the kind of prefix an allocation filter is for. Restricting allocation to host routes strips the table down to the four `/32` loopbacks (`10.255.0.1/32`–`10.255.0.4/32`).

```show
title: Host-route allocation shrinks LDP bindings to PE/P loopbacks only
text: Step through what changes after Task 1. Only /32 loopbacks keep labels across the core; customer /24 LANs and /31 links are no longer labeled by LDP.
simulate:
  - caption: With label local allocate host-routes, pe2 frees the labels it had for the /31 core links and the /24 LANs, and withdraws them from p2.
    send:
      - {from: pe2, to: p2, label: "Withdraw /31 and /24 labels", color: "#c92a2a", pdu: {proto: LDP Label Withdraw, FEC: "/31 links and /24 LANs"}, tag: [FEC]}
  - caption: p2 has the same filter, so it withdraws the labels it allocated itself for those prefixes, here from p1.
    send:
      - {from: p2, to: p1, label: "Withdraw /31 and /24 labels", color: "#c92a2a", pdu: {proto: LDP Label Withdraw, FEC: "/31 links and /24 LANs"}, tag: [FEC]}
  - caption: p1 withdraws its own labels too, here from pe1. What is left in every LIB is the four loopbacks, 10.255.0.1/32 to 10.255.0.4/32, the only LSPs a BGP-free core needs.
    send:
      - {from: p1, to: pe1, label: "Keep only 10.255.0.x/32 LSPs", color: "#2b8a3e", pdu: {proto: LDP Label Withdraw, FEC: "/31 links and /24 LANs", Kept: "10.255.0.1–4/32"}, tag: [Kept]}
    ports: {pe1:eth1: {text: "4 × /32 only", tone: ok}}
```

**Predict:** When `pe2` commits Task 1, it must tell `p2` that its labels for the `/31` and `/24` prefixes are gone. Will it send one message per prefix or a single message for all of them? And will `p1`'s LFIB (`show mpls table`) shrink in step with its LIB?

**Task 1.** Configure `label local allocate host-routes` under `mpls ldp` `address-family ipv4` on `pe1`, `p1`, `p2`, and `pe2`:

```on:pe1
configure terminal
mpls ldp
 address-family ipv4
  label local allocate host-routes
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    mpls ldp label
     allocate global host-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mpls/command/mp-cr-book/mp-m2.html
```

```on:p1
configure terminal
mpls ldp
 address-family ipv4
  label local allocate host-routes
 exit-address-family
exit
end
```

```on:p2
configure terminal
mpls ldp
 address-family ipv4
  label local allocate host-routes
 exit-address-family
exit
end
```

```on:pe2
configure terminal
mpls ldp
 address-family ipv4
  label local allocate host-routes
 exit-address-family
exit
end
```

Verify `p1`'s LIB now holds only the four `/32` loopbacks:

```on:p1
show mpls ldp ipv4 binding
```

> **Your label numbers may differ.** The labels shown here come from one run of the lab. FRR's `zebra` hands out label blocks in the order the daemons ask for them, and each daemon picks labels from its block in the order it learns prefixes, so the numbers can change between starts (`show debugging label-table` shows which blocks each daemon got). What each label does, push, swap or pop, does not change.

```text
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 10.255.0.1/32        10.255.0.1      17          imp-null         yes
ipv4 10.255.0.2/32        0.0.0.0         imp-null    -                 no
ipv4 10.255.0.3/32        10.255.0.3      18          imp-null         yes
ipv4 10.255.0.4/32        10.255.0.3      19          19               yes
```

Four loopbacks, and their labels kept their numbers. Your table may have an extra row or two: in
another of our runs, played in series order, `p2` had also advertised its own labels for
`10.255.0.1/32` and `10.255.0.2/32` back to `p1`, so those FECs showed a second row from
`10.255.0.3` with `In Use` `no`. Only the row from the IGP next hop is programmed. The same run's
LIB before Task 1 had such second rows for `10.0.1.0/31` and `192.168.1.0/24` too.

A capture of LDP on `pe2`'s `eth1` (filter `tcp port 646`) showed what `pe2`'s commit sent: one Transmission Control Protocol (TCP) segment carrying six Label Withdraw messages, for `10.0.1.0/31`, `10.0.2.0/31`, `10.0.3.0/31`, `172.20.20.0/24`, `192.168.1.0/24` and `192.168.2.0/24`, each naming the label being withdrawn. Decoded by `tcpdump -v`, one of them reads:

```text
LDP, Label-Space-ID: 10.255.0.4:0, pdu-length: 34
  Label Withdraw Message (0x0402), length: 24, Message ID: 0x00000019
    FEC TLV (0x0100), length: 8
      Prefix FEC (0x02): IPv4 prefix 10.0.1.0/31
    Generic Label TLV (0x0200), length: 4
      Label: 18
```

```figure
type: header
title: LDP Label Withdraw from pe2 for 10.0.1.0/31
note: "Layout from RFC 5036 §3.5.10, §3.4.1, §3.4.2.1."
fields:
  - {name: U, bits: 1, value: 0, about: "Unknown-message bit: 0 means a receiver that doesn't know the type returns an error"}
  - {name: Message Type, bits: 15, value: "0x0402", highlight: true, about: "Label Withdraw"}
  - {name: Message Length, bits: 16, value: 24, about: "Bytes after this field"}
  - {name: Message ID, bits: 32, value: "0x00000019", about: "Sender's number for this message"}
  - {name: U F, short: UF, bits: 2, value: "0 0", about: "Unknown and forward bits of the TLV"}
  - {name: FEC TLV type, bits: 14, value: "0x0100", about: "Forwarding Equivalence Class TLV"}
  - {name: FEC TLV length, bits: 16, value: 8}
  - {name: Element type, bits: 8, value: "2 (Prefix)"}
  - {name: Address family, bits: 16, value: "1 (IPv4)"}
  - {name: PreLen, bits: 8, value: 31, about: "Prefix length in bits"}
  - {name: Prefix, bits: 32, value: 10.0.1.0, highlight: true}
  - {name: U F, short: UF, bits: 2, value: "0 0"}
  - {name: Label TLV type, bits: 14, value: "0x0200", about: "Generic Label TLV"}
  - {name: Label TLV length, bits: 16, value: 4}
  - {name: Label, bits: 32, value: 18, about: "The 20-bit label in the low bits; optional in a withdraw, here pe2 names the one it gave"}
```

`pe2`'s labels for these FECs ranged from `0` (its explicit null for its own connected prefixes) to `21`.

```show
title: pe2's LDP messages to p2
text: Live. Keep this card active while you commit Task 1 on pe2; the Label Withdraw segment crosses here. KEEPALIVEs show in between.
live:
  link: pe2:eth1
  filter: tcp port 646
  label: LDP
  color: "#c92a2a"
```

**The LFIB didn't follow.** `show mpls table` on `p1` after all four commits, and again 20 seconds later:

```text
 Inbound Label  Type  Nexthop   Outbound Label
 16             LDP   10.0.2.1  implicit-null
 17             LDP   10.0.1.0  implicit-null
 18             LDP   10.0.2.1  implicit-null
 19             LDP   10.0.2.1  19
 21             LDP   10.0.2.1  21
```

Labels `16` and `21` were `10.0.3.0/31` and `192.168.2.0/24`; the LIB no longer has them, yet FRR 10.4's forwarding table kept them, and `clear mpls ldp neighbor` didn't remove them. Other routers can keep stale entries too, and which ones varies by run: in one run `pe1` and `pe2` kept some and `p2` didn't; in another, `p2` kept label `21` (`192.168.2.0/24`) and `pe2` kept none.

They are harmless, since no neighbor was told those labels any more, but they show that the LIB and the LFIB are separate tables, and that "shrinks the LFIB" is a claim to check, not assume.

**Task 2.** On `pe2`, add an outbound LDP advertisement filter using two standard ACLs — `LOOPBACKS` (`10.255.0.0/24`) and `LDP-PEERS` (`10.255.0.3/32`, matching `p2`) — so `pe2` advertises loopback labels only to `p2`:

```on:pe2
configure terminal
access-list LOOPBACKS seq 10 permit 10.255.0.0/24
access-list LDP-PEERS seq 10 permit 10.255.0.3/32
mpls ldp
 address-family ipv4
  label local advertise to LDP-PEERS for LOOPBACKS
 exit-address-family
exit
end
```

Confirm `pe2`'s running LDP config and verify `p2` still holds `exp-null` for `10.255.0.4/32`:

```on:pe2
show running-config ldpd
```

```on:p2
show mpls ldp ipv4 binding 10.255.0.4/32
```

```text
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 10.255.0.4/32        10.255.0.4      19          exp-null         yes
```

`pe2` still tells `p2` its explicit null for its own loopback: `p2` is in `LDP-PEERS` and `10.255.0.4/32` is inside `LOOPBACKS`.

The three binding lists from these steps, one after the other:

```show
title: "The LIB shrinking, filter by filter"
text: Step through the label bindings before Task 1, after Task 1 on p1, and after Task 2 on p2.
simplifies: "Output from one run, as printed above. Label numbers can differ between starts; which rows go does not."
scene: {type: terminal, host: "p1, then p2 (vtysh)", prompt: "#", from: "mpls-ldp-label-filtering, show mpls ldp ipv4 binding on p1 and p2 (this README)"}
simulate:
  - caption: "Before the filters, p1 holds a label binding for every prefix in IS-IS: links (/31), LANs (/24) and loopbacks (/32), from both neighbors."
    run:
      cmd: show mpls ldp ipv4 binding
      out: |
        AF   Destination          Nexthop         Local Label Remote Label  In Use
        ipv4 10.0.1.0/31          10.255.0.1      imp-null    imp-null          no
        ipv4 10.0.2.0/31          10.255.0.3      imp-null    imp-null          no
        ipv4 10.0.3.0/31          10.255.0.3      16          imp-null         yes
        ipv4 10.255.0.1/32        10.255.0.1      17          imp-null         yes
        ipv4 10.255.0.2/32        0.0.0.0         imp-null    -                 no
        ipv4 10.255.0.3/32        10.255.0.3      18          imp-null         yes
        ipv4 10.255.0.4/32        10.255.0.3      19          19               yes
        ipv4 172.20.20.0/24       10.255.0.1      imp-null    imp-null          no
        ipv4 172.20.20.0/24       10.255.0.3      imp-null    imp-null          no
        ipv4 192.168.1.0/24       10.255.0.1      20          imp-null         yes
        ipv4 192.168.2.0/24       10.255.0.3      21          21               yes
      hl: {"192.168.2.0/24       10.255.0.3      21": info}
  - caption: "Task 1, the first filter: don't make labels (label local allocate host-routes). Every router now makes labels only for /32 host routes, so the links and LANs are withdrawn and p1 keeps four loopbacks."
    run:
      cmd: show mpls ldp ipv4 binding
      out: |
        AF   Destination          Nexthop         Local Label Remote Label  In Use
        ipv4 10.255.0.1/32        10.255.0.1      17          imp-null         yes
        ipv4 10.255.0.2/32        0.0.0.0         imp-null    -                 no
        ipv4 10.255.0.3/32        10.255.0.3      18          imp-null         yes
        ipv4 10.255.0.4/32        10.255.0.3      19          19               yes
      hl: {"10.255.0.4/32": ok}
  - caption: "Task 2, the second filter: don't tell (label local advertise to LDP-PEERS for LOOPBACKS). pe2 still makes its labels but sends them only to p2. On p2, pe2's loopback still has its label: explicit null (exp-null)."
    run:
      cmd: show mpls ldp ipv4 binding 10.255.0.4/32
      out: |
        AF   Destination          Nexthop         Local Label Remote Label  In Use
        ipv4 10.255.0.4/32        10.255.0.4      19          exp-null         yes
      hl: {"exp-null": ok}
```

**What if the peer ACL is wrong?** We changed `LDP-PEERS` on `pe2` to permit `10.255.0.99/32`, an address no peer has, and looked again a few seconds later. On `p2`, `10.255.0.4/32` now showed `Remote Label -` and `In Use no`, and label `19` was gone from `p2`'s `show mpls table`. Upstream, nothing changed: `p1` still held `19` from `p2` and still swapped `19` to `19`, and `pe1` still pushed `19` (`ip route show 10.255.0.4/32` on `pe1`: `encap mpls 19`).

With ordered control `p2` was not allowed to *start* advertising without a downstream label (RFC 5036 §2.6.1.2), but it had advertised long before and, in FRR 10.4, didn't withdraw. As we read the source, this is why: when a withdraw arrives, FRR passes it on only to neighbors that are themselves a next hop for the prefix, and the upstream router isn't one ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/lde_lib.c)).

The result was a black hole: `ping -c3 -W1 -I 10.255.0.1 10.255.0.4` on `pe1` lost all three, while Intermediate System to Intermediate System (IS-IS) still showed a perfect route and `h1` could still ping `h2` over plain IPv4. Putting `10.255.0.3/32` back restored it.

An advertisement filter is a sharp tool: a typo in it breaks label switching without touching routing.

### What happened

Enabling `label local allocate host-routes` withdrew every `/31` and `/24` label binding across all four routers, shrinking `p1`'s LIB to just the four `/32` loopbacks (`10.255.0.1/32`–`10.255.0.4/32`). On `pe1`, the kernel routes show the difference:

```text
10.255.0.4 nhid 25  encap mpls  19 via 10.0.1.1 dev eth1 proto isis metric 20
192.168.2.0/24 nhid 21 via 10.0.1.1 dev eth1 proto isis metric 20
```

Before Task 1 the second line read `encap mpls  21`. Loopback-to-loopback LSPs remain intact for BGP next-hop recursion, while `192.168.2.0/24` is now plain IPv4 in IS-IS.

On `pe2`, `label local advertise to LDP-PEERS for LOOPBACKS` ensured that only prefixes matching `10.255.0.0/24` are advertised, and only to peer `10.255.0.3` (`p2`).

> **Think about it:** If you had configured `label local advertise to LDP-PEERS for LOOPBACKS` *without* `label local allocate host-routes`, would `pe2` still have allocated local labels in its LIB for `10.0.3.0/31` and `192.168.2.0/24`?

```quiz
question: "What does `label local allocate host-routes` save that an advertisement filter alone would not?"
choices:
  - text: "Nothing; both stop the labels from being created"
    why: "An advertisement filter only stops sending them; the router still allocates local labels."
  - text: "The local labels themselves, and their LIB and LFIB entries, for every non-/32 prefix"
    correct: true
    why: "The allocation filter acts first: no local label is ever created, so there is nothing to store or advertise."
  - text: "The IS-IS routes for the /31 links"
    why: "IS-IS keeps all its routes; only LDP's labels change."
```

```quiz
question: "After Task 1, how does pe1 reach h2's LAN 192.168.2.0/24?"
choices:
  - text: "Through the LSP for 192.168.2.0/24"
    why: "That label was withdrawn by the allocation filter."
  - text: "As plain IPv4 over IS-IS, because the /24 has no label any more"
    correct: true
    why: "Only /32 loopbacks are labeled now; in a BGP-free core customer traffic would use the PE loopback LSPs instead."
  - text: "It can't reach it at all"
    why: "IS-IS still routes it; only the MPLS label is gone."
```

## Summary

- By default FRR gives every IGP prefix a label, including links and LANs that no labeled packet ever needs.
- In a BGP-free core, only the loopbacks of the PE routers need labels, because BGP next hops are those loopbacks.
- A router should use a received label only if its routing table holds exactly that prefix, so the loopbacks must cross the IGP without being summarized.
- The allocation filter works first and per prefix: no local label is made, so there is nothing to store or to advertise.
- The advertisement filter works per prefix and per peer: the label still exists on the router, but only the permitted peers hear about it.
- You limited allocation to host routes on all four routers, and p1's label table shrank to the four loopbacks. Its forwarding table kept some stale entries, so the two have to be checked separately.
- A wrong peer list in an advertisement filter breaks label switching while routing still looks perfect.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Allocation filter | A filter that stops a router from making local labels for some prefixes | Allocation filtering vs advertisement filtering |
| Advertisement filter | A filter that decides which labels are sent to which peers; the labels still exist locally | Allocation filtering vs advertisement filtering |
| Host route | A /32 route to a single address, such as a router's loopback | Why /32 loopbacks are enough |
| BGP-free core | A core whose inner routers carry no BGP routes and forward on labels to the PE loopbacks | Why /32 loopbacks are enough |
| Recursion | Looking up a BGP next hop in turn, which leads to the LSP for that loopback | Why /32 loopbacks are enough |
| Exact-match rule | A received label is used only if the routing table holds exactly that prefix | Why /32 loopbacks are enough |
| Label Information Base (LIB) | The table of label bindings; this is what the allocation filter shrinks | Why /32 loopbacks are enough |
| Label Forwarding Information Base (LFIB) | The table packets are forwarded with; it can keep stale entries after the LIB has shrunk | Why /32 loopbacks are enough |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-ldp-label-filtering
```

## Security lens

- Without label allocation or advertisement filtering, every prefix in the IGP gets a label, so a flood of IGP prefixes could fill label tables on the core routers (the lesson's own threat model: a label-table exhaustion denial of service; no source measures it).
- Without peer-scoped advertisement filters, a misconfigured or untrusted LDP neighbor can receive labels for internal management or infrastructure prefixes it has no business reaching.
- Notice it: `show mpls ldp ipv4 binding` reveals unexpected non-`/32` prefixes in the LIB, and `show mpls table` shows LFIB growth.
- Stop it: deploy `label local allocate host-routes` across every LDP router and scope advertisements with `label local advertise to <peer-acl> for <prefix-acl>` on border LSRs.

## Further consideration

1. **Prefix-list vs `host-routes`:** What happens if a router has `/32` host routes injected into IS-IS that are *not* PE loopbacks (for example, anycast Domain Name System (DNS) Virtual IP (VIP) addresses)? How does `label local allocate for <acl>` give tighter control than `host-routes`?
2. **Impact on plain-IP transit:** Once `host-routes` is enabled, `192.168.2.0/24` no longer gets an LDP label in this lab. How does BGP next-hop recursion in `mpls-l3vpn-bgp-free-core` carry customer `/24`s over those `/32` loopback LSPs instead?

## Reference

- [RFC 5036 §3.5.7](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.5.7): the Label Mapping message, which advertises a label for a prefix
- [Junos: configuring the prefixes advertised into LDP](https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/usage-guidelines/mpls-configuring-the-prefixes-advertised-into-ldp-from-the-routing-table.html): by default only the loopback address is advertised
- [Cisco IOS: MPLS LDP Local Label Allocation Filtering](https://www.cisco.com/en/US/docs/ios/mpls/configuration/guide/mp_ldp_alloc_filter.html): default allocation for all IGP routes, `allocate global host-routes`
- [RFC 5036 §1.2, §2.6.1.1, §3.5.7.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-1.2): advertising is a local decision, independent control, and the exact-match rule for received labels
- [RFC 3031 §4.6](https://www.rfc-editor.org/rfc/rfc3031.html#section-4.6): labels for the host routes of BGP border routers
- [RFC 5037 §2.3, §2.5](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.3): the October 2004 operator survey: how many prefixes were labeled, and mixing vendors
- [FRR source ldpd/lde_lib.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/lde_lib.c): which neighbors a received withdraw is passed on to
- [FRR source ldpd/ldp_vty_cmds.c (10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/ldp_vty_cmds.c): the command definitions for `label local allocate host-routes` and `label local advertise to <acl> for <acl>`, plus the explicit-null and remote accept variants; the FRR user guide page does not describe them
- [RFC 5036 §2.6.1.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.1.2): ordered control, when an LSR may initiate a mapping; §3.4.1, §3.4.2.1, §3.5.10: FEC TLV, Generic Label TLV, Label Withdraw (the figure)
- Live output from this lab (FRR 10.4): p1's LIB before and after (including 172.20.20.0/24), the six Label Withdraws in one segment, stale LFIB entries, pe1's kernel routes, p2's binding after Task 2, and the wrong-ACL black hole
