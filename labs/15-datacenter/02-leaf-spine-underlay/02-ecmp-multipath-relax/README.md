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

Classic BGP multipath (still the default on FRRouting, Cisco, and Juniper) adds a strict constraint: two paths only join the ECMP group if their `AS_PATH` attributes match **ASN for ASN**, not just in length (Request for Comments (RFC) 7938 §5.3). On the public Internet that caution makes sense, because two routes through different transit ASNs usually have different latency, capacity, and policies. Inside a Clos fabric, however, every spine is equidistant with identical link speeds and hop count. Because `spine1` is `65001` and `spine2` is `65002`, `leaf1`'s two paths (`[65001, 65102]` and `[65002, 65102]`) have equal length (`2`) yet different first ASNs, so strict multipath rejects `spine2`.

**Multipath relax** (`allow-multiple-as true` on SR Linux) relaxes that single check: paths with the **same `AS_PATH` length** qualify for ECMP even when their ASN sequences differ. Every other best-path criterion up to that step—Local Preference, `AS_PATH` length, Origin code, Multi-Exit Discriminator (MED), and Interior Gateway Protocol (IGP) metric to the next hop—must still tie identically before a candidate path can join the ECMP next-hop group.

### How 5-tuple hashing preserves packet order

Once both `spine1` and `spine2` enter the FIB, the leaf does not round-robin individual packets across them—that would deliver packets out of order whenever one spine's queue was slightly deeper than the other, triggering Transmission Control Protocol (TCP) fast retransmits and collapsing throughput. Instead, the leaf hashes each packet's **5-tuple** (source Internet Protocol (IP), destination IP, IP protocol, source port, destination port) modulo the number of active uplinks.

Consider two parallel `iperf3` flows from `h1` (`192.168.1.10`) to `h2` (`192.168.2.10`) on TCP port `5201`. Flow A uses ephemeral source port `50001` and hashes to bucket `0` (`ethernet-1/1.0` → `spine1`); Flow B uses source port `50002` and hashes to bucket `1` (`ethernet-1/2.0` → `spine2`). Every packet of Flow A arrives in order via `spine1`, while Flow B runs concurrently via `spine2`. In multi-stage fabrics, each switch also mixes a unique local **hash seed** into the calculation so downstream switches do not suffer **hash polarization**, where identical hash functions map every flow onto the same subset of links.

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

- `dc-leaf-spine-underlay-ebgp-underlay`: the two-stage Clos fabric and eBGP underlay sessions.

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
text: Simulate shows two distinct TCP flows from h1 to h2 hashing across spine1 and spine2 in parallel.
simulate:
  - {path: [h1, leaf1, spine1, leaf2, h2], label: "Flow A (port 50001)", at: 0, color: "#e8590c"}
  - {path: [h1, leaf1, spine2, leaf2, h2], label: "Flow B (port 50002)", at: 0.3, color: "#2b8a3e"}
  - {path: [h2, leaf2, spine2, leaf1, h1], label: "Reply A", at: 2.4, color: "#c2255c"}
  - {path: [h2, leaf2, spine1, leaf1, h1], label: "Reply B", at: 2.7, color: "#1c7ed6"}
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

Check `leaf1`'s uplink counters to confirm both `ethernet-1/1` (`spine1`) and `ethernet-1/2` (`spine2`) forwarded packets:

```on:leaf1
show interface ethernet-1/1 statistics
show interface ethernet-1/2 statistics
```

### What happened

With `allow-multiple-as false`, `leaf1` stayed at one next hop (`ethernet-1/1.0`) even with `ebgp maximum-paths 2`, because `[65001, 65102]` and `[65002, 65102]` start with different ASNs. Enabling `allow-multiple-as true` installed both `ethernet-1/1.0` and `ethernet-1/2.0` into the FIB, and the 4-stream `iperf3` test hashed flows across both spines.

<details class="deeper"><summary>Going deeper: SR Linux vs classic BGP multipath-relax defaults</summary>

SR Linux 25.10 (like Arista switches) defaults `allow-multiple-as` to `true` because it targets RFC 7938 Clos fabrics, so only `ebgp maximum-paths 1` blocks ECMP out of the box. Classic BGP implementations such as FRRouting, Cisco, and Juniper default multipath relax to `false`, requiring both `maximum-paths` and multipath-relax to be enabled explicitly.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-ecmp-multipath-relax
```

## Security lens

- Because ECMP hashes flows by 5-tuple, a host can craft source ports that intentionally collide onto a single spine uplink, saturating one link while the other stays empty (hash-polarization denial of service).
- With `allow-multiple-as` enabled, a rogue peer advertising a shorter or equal-length `AS_PATH` from another ASN can join the ECMP group and siphon half the traffic silently without replacing the legitimate path.
- Notice it: `show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24` shows an unexpected next-hop interface, or `show interface ethernet-1/1 statistics` shows severe imbalance against `ethernet-1/2`.
- Stop it: use per-switch hash seeds on hardware switches, and restrict which peers and ASNs can advertise prefixes with strict import policies.

## Further consideration

1. Suppose you ran a single 10 Mbit/s `iperf3` stream (`-P 1`) instead of four streams. Would its packets split 50/50 across `spine1` and `spine2`, or stick to one spine? Why?
2. Why does ECMP require Local Preference, Origin, and MED to tie even after `allow-multiple-as` relaxes the `AS_PATH` comparison?

## Reference

- [RFC 7938 §5.3](https://www.rfc-editor.org/rfc/rfc7938#section-5.3): BGP ECMP over multiple ASNs and multipath relax
- [Nokia SR Linux 25.10 BGP Configuration Guide](https://documentation.nokia.com/srlinux/): `allow-multiple-as` and `ebgp maximum-paths` syntax
