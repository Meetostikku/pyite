# LDP label allocation and advertisement filtering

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

### Why `/32` loopbacks are enough for a Label Switched Path (LSP)

In a real service-provider backbone with 500 routers and 2,000 point-to-point `/31` links, default LDP allocates and floods thousands of labels for transit links that **never** serve as a Border Gateway Protocol (BGP) next hop. Every unneeded binding consumes Label Information Base (LIB) memory, Label Forwarding Information Base (LFIB) hardware entries, and control-plane Central Processing Unit (CPU) during topology churn.

A BGP-free core only needs a Label Switched Path (LSP) between Provider Edge (PE) `/32` loopbacks. When `pe1` learns a customer route whose BGP next hop is `10.255.0.4`, it recurses onto the LSP for `10.255.0.4/32` — it never needs a label for `10.0.3.0/31` or any transit subnet.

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
  - caption: The packet crosses the core on that one label. Labels for the /31 links and /24 LANs are never pushed by anything, yet every router allocates, stores and floods them.
    send:
      - {path: [pe1, p1, p2, pe2], label: "[label for 10.255.0.4/32]", color: "#e8590c", pdu: {proto: MPLS + IPv4, FEC: 10.255.0.4/32, label: "p1's label"}}
    tables: {"pe1: what a customer packet uses": {set: [[labels never used, "10.0.x.x/31, 192.168.x.0/24"]]}}
```

### Allocation filtering vs advertisement filtering

FRR provides two distinct filters under `mpls ldp` → `address-family ipv4` (Request for Comments (RFC) 5036 §3.5.7):

| Filter | FRR command | What it stops |
|---|---|---|
| **Local allocation filter** | `label local allocate host-routes` | Never allocates a local label for non-`/32` prefixes at all; shrinks both LIB and LFIB |
| **Outbound advertisement filter** | `label local advertise to <peer-acl> for <prefix-acl>` | Still allocates local labels, but advertises matching prefixes only to matching LDP peers |

```mermaid
flowchart LR
  igp["IS-IS RIB<br/>/31 links, /24 LANs, /32 loopbacks"] --> alloc{"label local allocate<br/>host-routes"}
  alloc -->|"/31, /24 dropped"| x["No local label"]
  alloc -->|"/32 loopbacks"| lib["LIB (4 loopbacks)"]
  lib --> adv{"label local advertise<br/>to LDP-PEERS for LOOPBACKS"}
  adv -->|"permitted"| peer["Advertised to p2"]
```

The two filters sit at different points of the same pipeline, so they have different side effects:

- **Allocation** happens first, per Forwarding Equivalence Class (FEC): per prefix. With `host-routes`, `p1` never gives `192.168.2.0/24` a local label, so it never sends a Label Mapping for it to *any* peer and never installs an incoming-label entry for it. Because peers only send what they allocate, the remote bindings for `/31`s and `/24`s disappear from every LIB once all four routers filter.
- **Advertisement** happens per FEC *and per peer*. The local label still exists in `pe2`'s LIB, and `pe2` still installs it in its own LFIB; it is simply not sent to peers the ACL doesn't permit. A peer that never hears the binding can't build an LSP through `pe2` for that FEC.

A worked example with this lab's prefixes, after Task 1:

| FEC on `p1` | Allocated? | Why | Packets from `h1` to it travel… |
|---|---|---|---|
| `10.255.0.4/32` | yes | a host route | labelled: push at `pe1`, swap at `p1`, `p2` swaps to explicit null |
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

Vendors start from opposite ends. Junos LDP by default advertises only the loopback address and needs an `egress-policy` to advertise more. Cisco Internetwork Operating System (IOS) allocates a local label for every non-BGP route learned from the IGP, like FRR, until you configure `mpls ldp label` with `allocate global host-routes` or `allocate global prefix-list`. In a mixed network this matters: a Junos egress PE will never advertise a label for its connected `/24`, so a Cisco or FRR ingress forwards that `/24` unlabelled whatever its own settings.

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
      - {from: pe2, to: p2, label: "Label Mapping", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, LDP ID: "10.255.0.4:0", FEC: 10.255.0.4/32, label: "imp-null (3)"}}
    tables: {"pe2: LIB entries": {set: [[10.255.0.4/32, "yes", "yes (in LOOPBACKS)"]]}}
```

## Before you start

- `mpls-ldp-ordered-control`: Ordered Control enabled across `pe1`, `p1`, `p2`, and `pe2`.

## LDP label allocation and advertisement filtering

Before changing anything, inspect `show mpls ldp ipv4 binding` on `p1`. Even in this tiny four-router lab, `p1` holds bindings for `/31` core links (`10.0.1.0/31`, `10.0.2.0/31`, `10.0.3.0/31`), `/24` LANs (`192.168.1.0/24`, `192.168.2.0/24`), and `/32` loopbacks. Restricting allocation to host routes strips the table down to the four `/32` loopbacks (`10.255.0.1/32`–`10.255.0.4/32`).

```show
title: Host-route allocation shrinks LDP bindings to PE/P loopbacks only
text: Step through what changes after Task 1. Only /32 loopbacks keep labels across the core; customer /24 LANs and /31 links are no longer labelled by LDP.
simulate:
  - caption: With label local allocate host-routes, pe2 frees the labels it had for the /31 core links and the /24 LANs, and withdraws them from p2.
    send:
      - {from: pe2, to: p2, label: "Withdraw /31 and /24 labels", color: "#c92a2a", pdu: {proto: LDP Label Withdraw, FEC: "/31 links and /24 LANs"}, tag: [FEC]}
  - caption: p2 does the same and withdraws its own bindings for those prefixes from p1.
    send:
      - {from: p2, to: p1, label: "Withdraw /31 and /24 labels", color: "#c92a2a", pdu: {proto: LDP Label Withdraw, FEC: "/31 links and /24 LANs"}, tag: [FEC]}
  - caption: p1 withdraws them from pe1 too. What is left in every LIB is the four loopbacks, 10.255.0.1/32 to 10.255.0.4/32, the only LSPs a BGP-free core needs.
    send:
      - {from: p1, to: pe1, label: "Keep only 10.255.0.x/32 LSPs", color: "#2b8a3e", pdu: {proto: LDP Label Withdraw, FEC: "/31 links and /24 LANs", Kept: "10.255.0.1–4/32"}, tag: [Kept]}
    ports: {pe1:eth1: {text: "4 × /32 only", tone: ok}}
```

**Predict:** After you enable `label local allocate host-routes` on all four routers, how many prefixes will remain in `p1`'s `show mpls ldp ipv4 binding` table, and will `pe1` still push an MPLS label for `10.255.0.4/32` versus `192.168.2.0/24`?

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
ipv4 10.255.0.1/32        10.255.0.1      16          imp-null         yes
ipv4 10.255.0.2/32        0.0.0.0         imp-null    -                 no
ipv4 10.255.0.3/32        10.255.0.3      19          imp-null         yes
ipv4 10.255.0.4/32        10.255.0.3      20          19               yes
```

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

### What happened

Enabling `label local allocate host-routes` withdrew every `/31` and `/24` label binding across all four routers, shrinking `p1`'s LIB to just the four `/32` loopbacks (`10.255.0.1/32`–`10.255.0.4/32`). On `pe1`, `ip route show 10.255.0.4/32` still carries `encap mpls` (so loopback-to-loopback LSPs remain intact for BGP next-hop recursion), while `192.168.2.0/24` is now plain Internet Protocol version 4 (IPv4) in Intermediate System to Intermediate System (IS-IS).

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
    why: "Only /32 loopbacks are labelled now; in a BGP-free core customer traffic would use the PE loopback LSPs instead."
  - text: "It can't reach it at all"
    why: "IS-IS still routes it; only the MPLS label is gone."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-ldp-label-filtering
```

## Security lens

- Without label allocation or advertisement filtering, an attacker who injects thousands of prefixes into the IGP can exhaust core LFIB hardware tables (a label-table exhaustion denial of service).
- Without peer-scoped advertisement filters, a misconfigured or untrusted LDP neighbor can receive labels for internal management or infrastructure prefixes it has no business reaching.
- Notice it: `show mpls ldp ipv4 binding` reveals unexpected non-`/32` prefixes in the LIB, and `show mpls table` shows LFIB growth.
- Stop it: deploy `label local allocate host-routes` across every LDP router and scope advertisements with `label local advertise to <peer-acl> for <prefix-acl>` on border LSRs.

## Further consideration

1. **Prefix-list vs `host-routes`:** What happens if a router has `/32` host routes injected into IS-IS that are *not* PE loopbacks (for example, anycast Domain Name System (DNS) Virtual IP (VIP) addresses)? How does `label local allocate for <acl>` give tighter control than `host-routes`?
2. **Impact on plain-IP transit:** Once `host-routes` is enabled, `192.168.2.0/24` no longer gets an LDP label in this lab. How does BGP next-hop recursion in `mpls-l3vpn-bgp-free-core` carry customer `/24`s over those `/32` loopback LSPs instead?

## Reference

- [RFC 5036 §3.5.7](https://www.rfc-editor.org/rfc/rfc5036#section-3.5.7): LDP Label Mapping advertisement and local policy
- [Junos: configuring the prefixes advertised into LDP](https://juniper.net/documentation/en_US/junos13.2/topics/usage-guidelines/mpls-configuring-the-prefixes-advertised-into-ldp-from-the-routing-table.html): by default only the loopback address is advertised
- [Cisco IOS: MPLS LDP Local Label Allocation Filtering](https://www.cisco.com/en/US/docs/ios/mpls/configuration/guide/mp_ldp_alloc_filter.html): default allocation for all IGP routes, `allocate global host-routes`
- [FRR 10.4 LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `label local allocate host-routes` and `label local advertise to <acl> for <acl>`
