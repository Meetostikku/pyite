# ECMP and multipath relax

## Scenario

Your External Border Gateway Protocol (eBGP) underlay is up and `h1` can ping `h2`, but every packet flows through `spine1` while `spine2` sits completely idle. Half of your fabric bandwidth is unused because Border Gateway Protocol (BGP) installs a single best path by default. In this lab you unlock Equal-Cost Multi-Path (ECMP) across both spines.

| Node | Role | Autonomous System Number (ASN) | Uplinks to spines | Server subnet |
|------|------|-----|-------------------|---------------|
| `spine1`, `spine2` | Spines | `65001`, `65002` | — | — |
| `leaf1` | Leaf | `65101` | `e1-1` (`10.0.1.0/31` → `spine1`), `e1-2` (`10.0.2.0/31` → `spine2`) | `192.168.1.0/24` (`h1` `.10`) |
| `leaf2` | Leaf | `65102` | `e1-1` (`10.0.3.0/31` → `spine1`), `e1-2` (`10.0.4.0/31` → `spine2`) | `192.168.2.0/24` (`h2` `.10`) |

## Concepts for this lab

In the previous lab you built a routed Clos underlay where each spine runs its own ASN (`65001` and `65002`); see `dc-reading-clos-underlay` for the full underlay design. Here we focus on two mechanisms: **BGP multipath relax** and **5-tuple ECMP hashing**.

### Strict BGP multipath vs multipath relax

By default, BGP installs only one best path (`ebgp maximum-paths 1`) into the Forwarding Information Base (FIB). Raising `maximum-paths` enables ECMP, allowing BGP to install multiple equal-cost next hops simultaneously.

Classic BGP multipath (still the default on FRRouting, Cisco, and Juniper) adds a strict constraint: two paths only join the ECMP group if their `AS_PATH` attributes match **ASN for ASN**, not just in length (Request for Comments (RFC) 7938 §6.2). On the public Internet that caution makes sense, because two routes through different transit ASNs usually have different latency, capacity, and policies. Inside a Clos fabric, however, every spine is equidistant with identical link speeds and hop count. Because `spine1` is `65001` and `spine2` is `65002`, `leaf1`'s two paths (`[65001, 65102]` and `[65002, 65102]`) have equal length (`2`) yet different first ASNs, so strict multipath rejects `spine2`.

**Multipath relax** (`allow-multiple-as true` on SR Linux) relaxes that single check: paths with the **same `AS_PATH` length** qualify for ECMP even when their ASN sequences differ. Every other best-path criterion up to that step—Local Preference, `AS_PATH` length, Origin code, Multi-Exit Discriminator (MED), and Interior Gateway Protocol (IGP) metric to the next hop—must still tie identically before a candidate path can join the ECMP next-hop group.

<details class="deeper"><summary>Going deeper: what "as good as the best" means, and how the FIB stores an ECMP group</summary>

A path joins the multipath set if it ties with the best path on every step of the decision process down to and including the IGP cost to the next hop. With multipath relax, "AS_PATH" in that list means only its length. Two details of that length matter in bigger designs: an AS_SET (left by route aggregation) counts as one AS however many it lists, and confederation segments (RFC 5065) don't count at all. `ebgp maximum-paths` and `ibgp maximum-paths` are separate settings on SR Linux, because eBGP and iBGP paths are never mixed in one ECMP group.

The forwarding table doesn't store "two next hops" separately in every route. It stores a **next-hop group**, a small object listing the members, and every prefix with the same set of paths points at the same group. SR Linux programs the group as a next-hop group in its FIB; `show network-instance default route-table` lists one row per member. When `spine2`'s link fails, the router edits that one group, and every prefix using it changes at once, whether the fabric carries ten prefixes or ten thousand. That's the idea behind **prefix-independent convergence**: failover time doesn't grow with the size of the table.

</details>

```show
title: maximum-paths and allow-multiple-as, one knob at a time
text: Simulated. leaf1's FIB entries for 192.168.2.0/24 as Task 1 turns each knob.
tables:
  "leaf1: FIB, 192.168.2.0/24":
    columns: [interface, next hop, via]
    rows:
      - [ethernet-1/1.0, 10.0.1.1, spine1]
start:
  ports: {leaf1:e1-1: {text: in FIB, tone: ok}, leaf1:e1-2: {text: idle, tone: muted}}
simulate:
  - caption: With maximum-paths 1, BGP installs exactly one best path, spine1's, chosen on the lower router ID.
  - caption: maximum-paths 2 with allow-multiple-as false. spine2's path, [65002, 65102], is the same length but not the same ASNs as [65001, 65102], so strict multipath still refuses it.
    ports: {leaf1:e1-2: {text: "refused · AS diff", tone: warn}}
  - caption: allow-multiple-as true. Equal length is enough, every other attribute ties, and spine2 joins the ECMP group.
    ports: {leaf1:e1-2: {text: in FIB, tone: ok}}
    tables: {"leaf1: FIB, 192.168.2.0/24": {set: [[ethernet-1/2.0, 10.0.2.1, spine2]]}}
```

### How 5-tuple hashing preserves packet order

Once both `spine1` and `spine2` enter the FIB, the leaf does not round-robin individual packets across them—that would deliver packets out of order whenever one spine's queue was slightly deeper than the other, triggering Transmission Control Protocol (TCP) fast retransmits and collapsing throughput. Instead, the leaf hashes each packet's **5-tuple** (source Internet Protocol (IP), destination IP, IP protocol, source port, destination port) modulo the number of active uplinks.

Consider two parallel `iperf3` flows from `h1` (`192.168.1.10`) to `h2` (`192.168.2.10`) on TCP port `5201`. Flow A uses ephemeral source port `50001` and hashes to bucket `0` (`ethernet-1/1.0` → `spine1`); Flow B uses source port `50002` and hashes to bucket `1` (`ethernet-1/2.0` → `spine2`). Every packet of Flow A arrives in order via `spine1`, while Flow B runs concurrently via `spine2`. In multi-stage fabrics, each switch also mixes a unique local **hash seed** into the calculation so downstream switches do not suffer **hash polarization**, where identical hash functions map every flow onto the same subset of links.

<details class="deeper"><summary>Going deeper: the corner cases of flow hashing</summary>

- **Fragments.** Only the first fragment of a fragmented packet carries the TCP or User Datagram Protocol (UDP) header. Later fragments have no ports, so a 5-tuple hash would put them somewhere else. Many implementations therefore hash fragments on the addresses only, and a flow that sends both fragmented and whole packets can be split across two paths.
- **Internet Control Message Protocol (ICMP).** A ping has no ports, so it hashes on addresses and protocol: one path per source and destination pair. That's why `ping` can never prove both uplinks work; to test a specific spine you ping its link address instead.
- **IPv6.** The IPv6 header has a 20-bit *flow label* set by the sender, meant exactly for this: a switch can hash on addresses plus flow label without parsing further headers.
- **Return traffic.** Each switch hashes on its own. `leaf2` hashing h2's replies has its own seed and its own next-hop order, so the reply often takes the other spine. Traffic between two hosts is routinely asymmetric in a Clos fabric, which matters for any stateful device, such as a firewall, placed on one path only.
- **Tunnels.** Once Virtual Extensible LAN (VXLAN) tunnels arrive in this module, every packet between two leaves shares the same outer addresses. The sending leaf puts a hash of the *inner* headers into the outer UDP source port (RFC 7348 §5), so the spines still see many different flows.

</details>

```show
title: Two flows, two buckets, one ping that never moves
text: Simulated. leaf1 hashes each packet's 5-tuple modulo 2 to pick an uplink.
simulate:
  - caption: Flow A, source address 192.168.1.10 port 50001, destination 192.168.2.10 port 5201, hashes to bucket 0, so leaf1 sends it out ethernet-1/1 to spine1.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "A · sport 50001 · b0", color: "#e8590c"}]
  - caption: Flow B differs only in source port, 50002. That changes the hash to bucket 1, ethernet-1/2 and spine2.
    send: [{path: [h1, leaf1, spine2, leaf2, h2], label: "B · sport 50002 · b1", color: "#c2255c"}]
  - caption: Every later packet of Flow A carries the same 5-tuple, so it hashes the same way and arrives in order behind the others.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "A · next · b0", color: "#e8590c"}]
  - caption: A ping has no ports, so all its packets share one hash and one spine. To see both uplinks busy, the test runs several TCP flows.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "ICMP echo · b0", color: "#2b8a3e"}]
```

```mermaid
flowchart TD
  P["Packet 5-tuple<br/>src IP, dst IP, protocol,<br/>src port, dst port"] --> H["Hash function<br/>+ per-switch seed"]
  H --> B["Hash mod 2"]
  B -->|bucket 0| S1["spine1"]
  B -->|bucket 1| S2["spine2"]
```

### Reading the `show` output in this lab

In `show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24`:

| Column | Meaning |
|---|---|
| `Route Type` | Protocol that owns the active route (`bgp`) |
| `Active` | `True` means programmed into the FIB for hardware/kernel forwarding |
| `Pref` | Administrative preference (`170` for BGP on SR Linux; lower is preferred) |
| `Next-hop (Type)` | Recursive BGP next hop (`10.0.1.0/31` and `10.0.2.0/31`, `indirect` because resolved via the connected `/31`) |
| `Next-hop Interface` | Outgoing physical subinterfaces (`ethernet-1/1.0` = `spine1`, `ethernet-1/2.0` = `spine2`); two rows confirm active ECMP |

## Before you start

- `dc-leaf-spine-underlay-ebgp-underlay`: the two-tier Clos fabric and eBGP underlay sessions.

## Why standard BGP ECMP refuses different spine ASNs

Look at the two paths `leaf1` currently holds for `192.168.2.0/24`:

```text
Path via spine1:  AS_PATH [65001, 65102]   length = 2   next-hop 10.0.1.1
Path via spine2:  AS_PATH [65002, 65102]   length = 2   next-hop 10.0.2.1
```

Both paths are two hops long, yet `65001 ≠ 65002`. Under strict BGP multipath (`allow-multiple-as false`), BGP refuses to install `spine2` as a second next hop until multipath relax is enabled.

```mermaid
flowchart TD
  P["Two valid eBGP paths to 192.168.2.0/24"]
  L{"Same Local-Pref &<br/>AS_PATH length (2)?"}
  A{"Exact same ASNs?<br/>65001 == 65002"}
  R{"allow-multiple-as<br/>enabled?"}
  ONE["Install 1 path (spine1 only)"]
  TWO["Install 2 ECMP paths (spine1 + spine2)"]
  P --> L
  L -->|No| ONE
  L -->|Yes| A
  A -->|Yes| TWO
  A -->|No| R
  R -->|No| ONE
  R -->|Yes| TWO
```

Once both next hops enter the FIB, a single Internet Control Message Protocol (ICMP) ping sticks to one spine, while multiple TCP flows with different source ports spread across both spines.

```show
title: Active-active ECMP across both spines
text: Step through two TCP flows from h1 to h2 hashing onto different spines, and their replies.
simplifies: The bucket each flow lands in is an example; the real result depends on the hash function. TCP handshakes are not shown.
simulate:
  - caption: Flow A leaves h1 with source port 50001. leaf1 hashes the 5-tuple, modulo its two equal next hops, and the result picks spine1. Every packet of Flow A gets the same answer, so it stays in order.
    send:
      - {path: [h1, leaf1, spine1, leaf2, h2], label: "Flow A (port 50001)", color: "#e8590c", pdu: {proto: TCP, source address: 192.168.1.10, destination: 192.168.2.10, source port: "50001", ECMP bucket: "0 (spine1)"}, tag: [source port, ECMP bucket]}
  - caption: Flow B differs only in its source port, 50002. That changes the hash, and leaf1 sends it via spine2, so both uplinks carry traffic at once.
    send:
      - {path: [h1, leaf1, spine2, leaf2, h2], label: "Flow B (port 50002)", color: "#2b8a3e", pdu: {proto: TCP, source address: 192.168.1.10, destination: 192.168.2.10, source port: "50002", ECMP bucket: "1 (spine2)"}, tag: [source port, ECMP bucket]}
  - caption: The replies are hashed again by leaf2, with the addresses and ports swapped, so a reply may take the other spine. That is normal; each direction is hashed on its own.
    send:
      - {path: [h2, leaf2, spine2, leaf1, h1], label: "Reply A", color: "#c2255c", pdu: {proto: TCP, source address: 192.168.2.10, destination: 192.168.1.10, dest port: "50001"}, tag: [dest port]}
      - {path: [h2, leaf2, spine1, leaf1, h1], label: "Reply B", color: "#1c7ed6", at: 0.3, pdu: {proto: TCP, source address: 192.168.2.10, destination: 192.168.1.10, dest port: "50002"}, tag: [dest port]}
```

**Predict.** If you set `ebgp maximum-paths 2` and `allow-multiple-as false` on `leaf1`, how many next hops will `leaf1` install for `192.168.2.0/24`? What changes when you flip `allow-multiple-as` to `true`?

**Task 1.** First test strict BGP behavior (`allow-multiple-as false` with `ebgp maximum-paths 2`) on `leaf1` to watch `spine2` get excluded, then enable `allow-multiple-as true` and `ebgp maximum-paths 2` on both `leaf1` and `leaf2`.

```on:leaf1
info from state network-instance default protocols bgp afi-safi ipv4-unicast multipath
enter candidate
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath allow-multiple-as false
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath ebgp maximum-paths 2
commit now
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

Only `ethernet-1/1.0` (`spine1`) appears. Now turn `allow-multiple-as true` back on for `leaf1`, and configure both knobs on `leaf2`:

```on:leaf1
enter candidate
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath allow-multiple-as true
commit now
```

```vendors
eos:
  cmd: |
    router bgp 65101
     bgp bestpath as-path multipath-relax
     maximum-paths 2
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

```on:leaf2
enter candidate
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath allow-multiple-as true
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath ebgp maximum-paths 2
commit now
```

Verify both next hops (`ethernet-1/1.0` and `ethernet-1/2.0`) in `leaf1`'s route table and run **Multi-flow ECMP test h1 → h2 (4 flows, 5 s)** from **Tests** (or below):

```on:leaf1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

```text
| Prefix         | Route Type | Active | Pref | Next-hop (Type)        | Next-hop Interface |
| 192.168.2.0/24 | bgp        | True   | 170  | 10.0.1.0/31 (indirect) | ethernet-1/1.0     |
|                |            |        |      | 10.0.2.0/31 (indirect) | ethernet-1/2.0     |
```

```bash on:h1
iperf3 -c 192.168.2.10 -b 5M -P 4 -t 5
```

Check `leaf1`'s uplink counters (the **Traffic statistics** table) to confirm both `ethernet-1/1` (`spine1`) and `ethernet-1/2` (`spine2`) forwarded packets:

```on:leaf1
show interface ethernet-1/1 detail
show interface ethernet-1/2 detail
```

### What happened

With `allow-multiple-as false`, `leaf1` stayed at one next hop (`ethernet-1/1.0`) even with `ebgp maximum-paths 2`, because `[65001, 65102]` and `[65002, 65102]` start with different ASNs. Enabling `allow-multiple-as true` installed both `ethernet-1/1.0` and `ethernet-1/2.0` into the FIB, and the 4-stream `iperf3` test hashed flows across both spines.

<details class="deeper"><summary>Going deeper: SR Linux vs classic BGP multipath-relax defaults</summary>

The SR Linux 25.10 data model defaults `allow-multiple-as` to `true`, so only `ebgp maximum-paths 1` blocks ECMP out of the box. FRRouting defaults multipath relax to off in both its profiles, so there both `maximum-paths` and multipath relax must be enabled explicitly; check your own platform's default rather than assuming.

</details>

```quiz
question: "On leaf1 you set `ebgp maximum-paths 2` but leave `allow-multiple-as false`. How many next hops does 192.168.2.0/24 get?"
choices:
  - text: "One, ethernet-1/1.0 via spine1"
    correct: true
    why: "Strict multipath needs identical ASN lists; `[65002, 65102]` differs from `[65001, 65102]`, so spine2 can't join."
  - text: "Two, because maximum-paths is 2"
    why: "maximum-paths only sets the ceiling; spine2's path still fails the same-ASNs check."
  - text: "Zero, the route is withdrawn until the conflict is resolved"
    why: "Nothing conflicts: BGP keeps its single best path and just doesn't add a second one."
```

```quiz
question: "Multipath relax is on and both spines are in the FIB. You ping h2 from h1 a hundred times. Which uplinks carry the echoes?"
choices:
  - text: "Only one, because every echo has the same addresses and protocol and so the same hash"
    correct: true
    why: "ECMP hashes per flow; one ping session is one flow, so it sticks to one bucket."
  - text: "Both, alternating packet by packet"
    why: "Per-packet spraying would reorder TCP streams, so leaves hash flows rather than round-robin."
  - text: "Both, because ICMP is always sprayed across ECMP members"
    why: "ICMP is hashed like anything else; without ports, all its packets give the same result."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-ecmp-multipath-relax
```

## Security lens

- Because ECMP hashes flows by 5-tuple, a host can craft source ports that intentionally collide onto a single spine uplink, saturating one link while the other stays empty (a hash-collision attack; not the same thing as hash polarization, which is an accident of design).
- With `allow-multiple-as` enabled, a rogue peer advertising a shorter or equal-length `AS_PATH` from another ASN can join the ECMP group and siphon half the traffic silently without replacing the legitimate path.
- Notice it: `show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24` shows an unexpected next-hop interface, or `show interface ethernet-1/1 statistics` shows severe imbalance against `ethernet-1/2`.
- Stop it: use per-switch hash seeds on hardware switches, and restrict which peers and ASNs can advertise prefixes with strict import policies.

## Further consideration

1. Suppose you ran a single 10 Mbit/s `iperf3` stream (`-P 1`) instead of four streams. Would its packets split 50/50 across `spine1` and `spine2`, or stick to one spine? Why?
2. Why does ECMP require Local Preference, Origin, and MED to tie even after `allow-multiple-as` relaxes the `AS_PATH` comparison?

## Reference

- [RFC 7938 §6.2](https://www.rfc-editor.org/rfc/rfc7938#section-6.2): BGP ECMP over multiple ASNs and multipath relax
- [Nokia SR Linux 25.10 BGP Configuration Guide](https://documentation.nokia.com/srlinux/): `allow-multiple-as` and `ebgp maximum-paths` syntax
- [RFC 5065](https://www.rfc-editor.org/rfc/rfc5065): Autonomous System Confederations for BGP
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): Virtual eXtensible Local Area Network (VXLAN)
- [SR Linux 25.10.3 YANG, srl_nokia-bgp.yang](https://raw.githubusercontent.com/nokia/srlinux-yang-models/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): `multipath allow-multiple-as` default
- [FRR 10.4 source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `datacenter` profile defaults (no multipath-relax entry)
