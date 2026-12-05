# ECMP and multipath relax

## Scenario

Your External Border Gateway Protocol (eBGP) underlay is up and `h1` can ping `h2`, but every packet flows through `spine1` while `spine2` sits completely idle. Half of your fabric bandwidth is unused because Border Gateway Protocol (BGP) installs a single best path for each prefix. In this lab you unlock Equal-Cost Multi-Path (ECMP) across both spines.

| Node | Role | Autonomous System Number (ASN) | Uplinks to spines | Server subnet |
|------|------|-----|-------------------|---------------|
| `spine1`, `spine2` | Spines | `65001`, `65002` | — | — |
| `leaf1` | Leaf | `65101` | `eth1` (`10.0.1.0/31` → `spine1`), `eth2` (`10.0.2.0/31` → `spine2`) | `192.168.1.0/24` (`h1` `.10`) |
| `leaf2` | Leaf | `65102` | `eth1` (`10.0.3.0/31` → `spine1`), `eth2` (`10.0.4.0/31` → `spine2`) | `192.168.2.0/24` (`h2` `.10`) |

## Concepts for this lab

In the previous lab you built a routed Clos underlay where each spine runs its own ASN (`65001` and `65002`); see `dc-reading-clos-underlay` for the full underlay design. Here we focus on two mechanisms: **BGP multipath relax** and **5-tuple ECMP hashing**.

### Strict BGP multipath vs multipath relax

BGP picks one best path per prefix. **Multipath** lets it also install other paths that are "as good as" the best one into the Forwarding Information Base (FIB), so traffic can use them all at once (ECMP). On FRR the limit is `maximum-paths N` under `address-family ipv4 unicast`, and it defaults to 64, so the limit isn't what stopped you in the last lab.

What stopped you is the definition of "as good as". Classic BGP multipath (the default on FRRouting, Cisco, and Juniper) adds a strict constraint: two paths only join the ECMP group if their `AS_PATH` attributes match **ASN for ASN**, not just in length (Request for Comments (RFC) 7938 §5.3). On the public Internet that caution makes sense, because two routes through different transit ASNs usually have different latency, capacity, and policies. Inside a Clos fabric, however, every spine is equidistant with identical link speeds and hop count. Because `spine1` is `65001` and `spine2` is `65002`, `leaf1`'s two paths (`65001 65102` and `65002 65102`) have equal length (`2`) yet different first ASNs, so strict multipath rejects `spine2`.

**Multipath relax** (`bgp bestpath as-path multipath-relax` on FRR) relaxes that single check: paths with the **same `AS_PATH` length** qualify for ECMP even when their ASN sequences differ. Every other best-path criterion up to that step—Local Preference, `AS_PATH` length, Origin code, Multi-Exit Discriminator (MED), and Interior Gateway Protocol (IGP) metric to the next hop—must still tie identically before a candidate path can join the ECMP next-hop group.

An everyday picture: two toll roads to the same city, equally long and equally fast, run by different companies. Strict multipath says "only use roads run by the same company as the best one". Multipath relax says "any road that's just as long is fine".

### How 5-tuple hashing preserves packet order

Once both `spine1` and `spine2` enter the FIB, the leaf does not round-robin individual packets across them—that would deliver packets out of order whenever one spine's queue was slightly deeper than the other, triggering Transmission Control Protocol (TCP) fast retransmits and collapsing throughput. Instead, the leaf hashes each packet's **5-tuple** (source Internet Protocol (IP), destination IP, IP protocol, source port, destination port) modulo the number of active uplinks.

Consider two parallel `iperf3` flows from `h1` (`192.168.1.10`) to `h2` (`192.168.2.10`) on TCP port `5201`. Flow A uses ephemeral source port `50001` and hashes to bucket `0` (`eth1` → `spine1`); Flow B uses source port `50002` and hashes to bucket `1` (`eth2` → `spine2`). Every packet of Flow A arrives in order via `spine1`, while Flow B runs concurrently via `spine2`. In multi-stage fabrics, each switch also mixes a unique local **hash seed** into the calculation so downstream switches do not suffer **hash polarization**, where identical hash functions map every flow onto the same subset of links.

FRR installs the routes; the Linux kernel forwards the packets and does the hashing. Out of the box Linux hashes on the **addresses only** (`net.ipv4.fib_multipath_hash_policy = 0`), so every flow between the same two hosts would pick the same spine. This lab's leaves start with policy `1`, which adds the protocol and ports: the 5-tuple hash described above.

```mermaid
flowchart TD
  P["Packet 5-tuple<br/>src IP, dst IP, protocol,<br/>src port, dst port"] --> H["Hash function<br/>+ per-switch seed"]
  H --> B["Hash mod 2"]
  B -->|bucket 0| S1["spine1"]
  B -->|bucket 1| S2["spine2"]
```

### Reading the `show` output in this lab

In `show bgp ipv4 unicast 192.168.2.0/24`, each path line ends with its flags. `best` marks the winner (with the deciding step in brackets); `multipath` marks every path, the winner included, that is installed as an ECMP next hop. A path without `multipath` is a backup that BGP keeps but doesn't use. In the full table (`show bgp ipv4 unicast`) the same idea shows as `*>` (best) and `*=` (multipath) in the first column.

In `show ip route 192.168.2.0/24`:

| Field | Meaning |
|---|---|
| `Known via "bgp"` | Protocol that owns the active route |
| `distance 20` | Administrative distance (`20` for eBGP on FRR; lower is preferred when two protocols offer the same prefix) |
| `* 10.0.1.1, via eth1` | One next hop: the neighbor address and outgoing interface; `*` means installed in the FIB |
| `weight 1` | Share of the hash buckets this next hop gets; equal weights mean an even split |

Two `*` lines confirm active ECMP.

## Before you start

- `dc-leaf-spine-underlay-ebgp-underlay-frr`: the two-stage Clos fabric and eBGP underlay sessions.

## Why standard BGP ECMP refuses different spine ASNs

Look at the two paths `leaf1` currently holds for `192.168.2.0/24`:

```text
Path via spine1:  AS_PATH 65001 65102   length = 2   next-hop 10.0.1.1
Path via spine2:  AS_PATH 65002 65102   length = 2   next-hop 10.0.2.1
```

Both paths are two hops long, yet `65001 ≠ 65002`. Under strict BGP multipath, BGP refuses to install `spine2` as a second next hop until multipath relax is enabled.

```mermaid
flowchart TD
  P["Two valid eBGP paths to 192.168.2.0/24"]
  L{"Same Local-Pref &<br/>AS_PATH length (2)?"}
  A{"Exact same ASNs?<br/>65001 == 65002"}
  R{"as-path multipath-relax<br/>enabled?"}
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

**Predict.** If you set only `maximum-paths 2` on `leaf1`, how many next hops will `leaf1` install for `192.168.2.0/24`? What changes when you add `bgp bestpath as-path multipath-relax`?

**Task 1.** First set only `maximum-paths 2` on `leaf1` and watch `spine2` stay excluded, then add `bgp bestpath as-path multipath-relax` on `leaf1`, and configure both on `leaf2`.

```on:leaf1
configure terminal
router bgp 65101
 address-family ipv4 unicast
  maximum-paths 2
 exit-address-family
end
show ip route 192.168.2.0/24
```

Only `eth1` (`spine1`) appears:

```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.0.1.1, via eth1, weight 1
```

Now turn multipath relax on for `leaf1`, and configure both knobs on `leaf2`:

```on:leaf1
configure terminal
router bgp 65101
 bgp bestpath as-path multipath-relax
end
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
configure terminal
router bgp 65102
 bgp bestpath as-path multipath-relax
 address-family ipv4 unicast
  maximum-paths 2
 exit-address-family
end
```

Verify both next hops (`eth1` and `eth2`) in `leaf1`'s BGP and route tables:

```on:leaf1
show bgp ipv4 unicast 192.168.2.0/24
show ip route 192.168.2.0/24
```

```text
Paths: (2 available, best #1, table default)
  65001 65102
    10.0.1.1 from 10.0.1.1 (10.255.0.1)
      Origin IGP, valid, external, multipath, best (Router ID)
  65002 65102
    10.0.2.1 from 10.0.2.1 (10.255.0.2)
      Origin IGP, valid, external, multipath

Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1
```

`spine1` is still the `best` path (it is the one `leaf1` advertises onward), but both paths are now `multipath` and both reach the kernel. Run **Multi-flow ECMP test h1 → h2 (4 flows, 5 s)** from **Tests** (or below):

```bash on:h1
iperf3 -c 192.168.2.10 -b 5M -P 4 -t 5
```

Check `leaf1`'s uplink counters to confirm both `eth1` (`spine1`) and `eth2` (`spine2`) forwarded packets:

```bash on:leaf1
ip -s link show eth1
ip -s link show eth2
```

After the five-second test (trimmed to the transmit counters):

```text
eth1: ... mtu 9500 ...
    TX:  bytes packets errors dropped carrier collsns
       9510179    1057      0       0       0       0
eth2: ... mtu 9500 ...
    TX:  bytes packets errors dropped carrier collsns
       3175448     388      0       0       0       0
```

Before the test both counters stood under 5,000 bytes, so both uplinks carried `iperf3` data. The split is rarely even: four flows into two hash buckets landed three on `spine1` and one on `spine2` in this run. ECMP balances flows, not bytes, so it evens out only with many flows.

### What happened

With only `maximum-paths 2`, `leaf1` stayed at one next hop (`eth1`), because `65001 65102` and `65002 65102` start with different ASNs. Enabling `bgp bestpath as-path multipath-relax` marked both paths `multipath` and installed `eth1` and `eth2` into the FIB, and the 4-stream `iperf3` test hashed flows across both spines.

<details class="deeper"><summary>Going deeper: multipath-relax defaults across platforms</summary>

Fabric-oriented network operating systems such as Nokia SR Linux and Arista switches treat multipath relax as normal, because RFC 7938 Clos fabrics give every spine its own ASN. Classic BGP implementations such as FRRouting (with `frr defaults traditional`), Cisco, and Juniper default it to off, so you enable it explicitly. FRR's `frr defaults datacenter` profile turns it on for you, which is why Clos configurations written for FRR often don't show the line at all. FRR also accepts `bgp bestpath as-path multipath-relax as-set`, which generates an `AS_SET` when it aggregates such multipath routes; you don't need that here.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-ecmp-multipath-relax-frr
```

## Security lens

- Because ECMP hashes flows by 5-tuple, a host can craft source ports that intentionally collide onto a single spine uplink, saturating one link while the other stays empty (hash-polarization denial of service).
- With multipath relax enabled, a rogue peer advertising an equal-length `AS_PATH` from another ASN can join the ECMP group and siphon half the traffic silently without replacing the legitimate path.
- Notice it: `show ip route 192.168.2.0/24` shows an unexpected next hop, or `ip -s link show` shows severe imbalance between `eth1` and `eth2`.
- Stop it: use per-switch hash seeds on hardware switches, and restrict which peers and ASNs can advertise prefixes with strict import route-maps.

## Further consideration

1. Suppose you ran a single 10 Mbit/s `iperf3` stream (`-P 1`) instead of four streams. Would its packets split 50/50 across `spine1` and `spine2`, or stick to one spine? Why?
2. Why does ECMP require Local Preference, Origin, and MED to tie even after multipath relax relaxes the `AS_PATH` comparison?
3. With `fib_multipath_hash_policy = 0` (addresses only), what would the four `iperf3` streams have done, and why might an operator still prefer an address-only hash for some traffic?

## Reference

- [RFC 7938 §5.3](https://www.rfc-editor.org/rfc/rfc7938#section-5.3): BGP ECMP over multiple ASNs and multipath relax
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `maximum-paths` and `bgp bestpath as-path multipath-relax`
- [Linux IP sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy`
