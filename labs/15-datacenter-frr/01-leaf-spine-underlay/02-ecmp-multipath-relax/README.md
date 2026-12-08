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

What stopped you is the definition of "as good as". Classic BGP multipath (the default on FRRouting, Cisco, and Juniper) adds a strict constraint: two paths only join the ECMP group if their `AS_PATH` attributes match **ASN for ASN**, not just in length (Request for Comments (RFC) 7938 §6.2). On the public Internet that caution makes sense, because two routes through different transit ASNs usually have different latency, capacity, and policies. Inside a Clos fabric, however, every spine is equidistant with identical link speeds and hop count. Because `spine1` is `65001` and `spine2` is `65002`, `leaf1`'s two paths (`65001 65102` and `65002 65102`) have equal length (`2`) yet different first ASNs, so strict multipath rejects `spine2`.

**Multipath relax** (`bgp bestpath as-path multipath-relax` on FRR) relaxes that single check: paths with the **same `AS_PATH` length** qualify for ECMP even when their ASN sequences differ. Every other best-path criterion up to that step—Local Preference, `AS_PATH` length, Origin code, Multi-Exit Discriminator (MED), and Interior Gateway Protocol (IGP) metric to the next hop—must still tie identically before a candidate path can join the ECMP next-hop group.

<details class="deeper"><summary>Going deeper: what "as good as the best" means, and how the FIB stores an ECMP group</summary>

A path joins the multipath set if it ties with the best path on every step of the decision process down to and including the IGP cost to the next hop. With multipath relax, "AS_PATH" in that list means only its length. Two details of that length matter in bigger designs: an AS_SET (left by route aggregation) counts as one AS however many it lists, and confederation segments (RFC 5065) don't count at all. FRR has `maximum-paths` for eBGP and `maximum-paths ibgp` for iBGP, separate settings, because eBGP and iBGP paths are never mixed in one ECMP group.

The forwarding table doesn't store "two next hops" separately in every route. It stores a **next-hop group**, a small object listing the members, and every prefix with the same set of paths points at the same group. FRR's `zebra` daemon programs the group into the Linux kernel as a *nexthop object* (`ip nexthop show` in the node's shell lists them), and each route points at the object by ID. When `spine2`'s link fails, the router edits that one group, and every prefix using it changes at once, whether the fabric carries ten prefixes or ten thousand. That's the idea behind **prefix-independent convergence**: failover time doesn't grow with the size of the table.

</details>

An everyday picture: two toll roads to the same city, equally long and equally fast, run by different companies. Strict multipath says "only use roads run by the same company as the best one". Multipath relax says "any road that's just as long is fine".

```show
title: maximum-paths was never the problem
text: Simulated. leaf1's FIB entries for 192.168.2.0/24 as Task 1 adds each knob.
tables:
  "leaf1: FIB, 192.168.2.0/24":
    columns: [interface, next hop, via]
    rows:
      - [eth1, 10.0.1.1, spine1]
start:
  ports: {leaf1:eth1: {text: in FIB, tone: ok}, leaf1:eth2: {text: idle, tone: muted}}
simulate:
  - caption: FRR's maximum-paths already defaults to 64, yet only spine1's path is installed. The limit isn't what's blocking spine2.
  - caption: Setting maximum-paths 2 changes nothing. spine2's path, 65002 65102, is as long as 65001 65102 but not the same ASN for ASN, so strict multipath refuses it.
    ports: {leaf1:eth2: {text: "refused · AS diff", tone: warn}}
  - caption: bgp bestpath as-path multipath-relax accepts equal length. Both paths are marked multipath and eth2 joins the FIB.
    ports: {leaf1:eth2: {text: in FIB, tone: ok}}
    tables: {"leaf1: FIB, 192.168.2.0/24": {set: [[eth2, 10.0.2.1, spine2]]}}
```

### How 5-tuple hashing preserves packet order

Once both `spine1` and `spine2` enter the FIB, the leaf does not round-robin individual packets across them—that would deliver packets out of order whenever one spine's queue was slightly deeper than the other, triggering Transmission Control Protocol (TCP) fast retransmits and collapsing throughput. Instead, the leaf hashes each packet's **5-tuple** (source Internet Protocol (IP), destination IP, IP protocol, source port, destination port) modulo the number of active uplinks.

Consider two parallel `iperf3` flows from `h1` (`192.168.1.10`) to `h2` (`192.168.2.10`) on TCP port `5201`. Flow A uses ephemeral source port `50001` and hashes to bucket `0` (`eth1` → `spine1`); Flow B uses source port `50002` and hashes to bucket `1` (`eth2` → `spine2`). Every packet of Flow A arrives in order via `spine1`, while Flow B runs concurrently via `spine2`. In multi-stage fabrics, each switch also mixes a unique local **hash seed** into the calculation so downstream switches do not suffer **hash polarization**, where identical hash functions map every flow onto the same subset of links.

<details class="deeper"><summary>Going deeper: the corner cases of flow hashing</summary>

- **Fragments.** Only the first fragment of a fragmented packet carries the TCP or User Datagram Protocol (UDP) header. Later fragments have no ports, so a 5-tuple hash would put them somewhere else. Many implementations therefore hash fragments on the addresses only, and a flow that sends both fragmented and whole packets can be split across two paths.
- **Internet Control Message Protocol (ICMP).** A ping has no ports, so it hashes on addresses and protocol: one path per source and destination pair. That's why `ping` can never prove both uplinks work; to test a specific spine you ping its link address instead.
- **IPv6.** The IPv6 header has a 20-bit *flow label* set by the sender, meant exactly for this: a switch can hash on addresses plus flow label without parsing further headers.
- **Return traffic.** Each switch hashes on its own. `leaf2` hashing h2's replies has its own seed and its own next-hop order, so the reply often takes the other spine. Traffic between two hosts is routinely asymmetric in a Clos fabric, which matters for any stateful device, such as a firewall, placed on one path only.
- **Tunnels.** Once Virtual Extensible LAN (VXLAN) tunnels arrive in this module, every packet between two leaves shares the same outer addresses. The sending leaf puts a hash of the *inner* headers into the outer UDP source port (RFC 7348 §5), so the spines still see many different flows.

</details>

FRR installs the routes; the Linux kernel forwards the packets and does the hashing. Out of the box Linux hashes on the **addresses only** (`net.ipv4.fib_multipath_hash_policy = 0`), so every flow between the same two hosts would pick the same spine. This lab's leaves start with policy `1`, which adds the protocol and ports: the 5-tuple hash described above.

```show
title: The kernel's hash policy decides how flows spread
text: Simulated. Two iperf3 flows from h1 to h2 port 5201, under hash policy 0 and then 1.
simulate:
  - caption: With fib_multipath_hash_policy 0, Linux hashes only the source and destination addresses. Flow A and flow B are both 192.168.1.10 to 192.168.2.10, so both land on spine1.
    send:
      - {path: [h1, leaf1, spine1, leaf2, h2], label: "A · addrs only", color: "#e8590c"}
      - {path: [h1, leaf1, spine1, leaf2, h2], label: "B · addrs only", color: "#c2255c", at: 0.4}
    ports: {leaf1:eth2: {text: idle, tone: warn}}
  - caption: With policy 1, the leaves in this lab, the protocol and ports are hashed too. Source port 50001 lands in bucket 0, spine1.
    ports: {leaf1:eth2: null}
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "A · sport 50001 · b0", color: "#e8590c"}]
  - caption: Source port 50002 lands in bucket 1, spine2. Each flow stays on one path, in order, while the two flows use both spines.
    send: [{path: [h1, leaf1, spine2, leaf2, h2], label: "B · sport 50002 · b1", color: "#c2255c"}]
```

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

- `dc-leaf-spine-underlay-ebgp-underlay-frr`: the two-tier Clos fabric and eBGP underlay sessions.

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
text: Step through two TCP flows from h1 to h2 hashing onto different spines, and their replies.
simplifies: The bucket each flow lands in is an example; it depends on the kernel's hash policy and function. TCP handshakes are not shown.
simulate:
  - caption: Flow A leaves h1 with source port 50001. With layer 4 hashing, leaf1's kernel hashes the 5-tuple onto one of its two equal next hops, here spine1. Every packet of Flow A gets the same answer, so it stays in order.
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

Defaults differ by platform: the SR Linux 25.10 data model sets `allow-multiple-as` to `true`, while FRR leaves multipath relax off in both its `traditional` and `datacenter` profiles, so on FRR you always enable it explicitly. RFC 7938 §6.2 describes why a Clos fabric with several spine ASNs needs it. FRR also accepts `bgp bestpath as-path multipath-relax as-set`, which generates an `AS_SET` when it aggregates such multipath routes; you don't need that here.

</details>

```quiz
question: "On leaf1 you set `maximum-paths 2` without multipath relax. How many next hops does 192.168.2.0/24 get?"
choices:
  - text: "One, eth1 via spine1"
    correct: true
    why: "Strict multipath needs identical ASN lists; `65002 65102` differs from `65001 65102`, so spine2's path can't join."
  - text: "Two, because maximum-paths is 2"
    why: "maximum-paths is only the ceiling (and FRR's default was already 64); each path must still qualify."
  - text: "None, until both leaves match"
    why: "leaf1 keeps its single best path whatever leaf2 is configured with."
```

```quiz
question: "Multipath relax is on, but every node used `fib_multipath_hash_policy = 0`. What would the 4-stream iperf3 test show?"
choices:
  - text: "All four streams on one spine, because they share the same source and destination addresses"
    correct: true
    why: "Policy 0 hashes addresses only, and all four streams run between h1 and h2."
  - text: "Two streams on each spine"
    why: "That needs ports in the hash, which is what policy 1 adds."
  - text: "Packets alternating between spines"
    why: "Linux never sprays one flow's packets; it hashes, whatever the policy."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-ecmp-multipath-relax-frr
```

## Security lens

- Because ECMP hashes flows by 5-tuple, a host can craft source ports that intentionally collide onto a single spine uplink, saturating one link while the other stays empty (a hash-collision attack; not the same thing as hash polarization, which is an accident of design).
- With multipath relax enabled, a rogue peer advertising an equal-length `AS_PATH` from another ASN can join the ECMP group and siphon half the traffic silently without replacing the legitimate path.
- Notice it: `show ip route 192.168.2.0/24` shows an unexpected next hop, or `ip -s link show` shows severe imbalance between `eth1` and `eth2`.
- Stop it: use per-switch hash seeds on hardware switches, and restrict which peers and ASNs can advertise prefixes with strict import route-maps.

## Further consideration

1. Suppose you ran a single 10 Mbit/s `iperf3` stream (`-P 1`) instead of four streams. Would its packets split 50/50 across `spine1` and `spine2`, or stick to one spine? Why?
2. Why does ECMP require Local Preference, Origin, and MED to tie even after multipath relax relaxes the `AS_PATH` comparison?
3. With `fib_multipath_hash_policy = 0` (addresses only), what would the four `iperf3` streams have done, and why might an operator still prefer an address-only hash for some traffic?

## Reference

- [RFC 7938 §6.2](https://www.rfc-editor.org/rfc/rfc7938#section-6.2): BGP ECMP over multiple ASNs and multipath relax
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `maximum-paths` and `bgp bestpath as-path multipath-relax`
- [Linux IP sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy`
- [RFC 5065](https://www.rfc-editor.org/rfc/rfc5065): Autonomous System Confederations for BGP
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): Virtual eXtensible Local Area Network (VXLAN)
- [FRR 10.4 source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `FRR_CFG_DEFAULT_*` entries for the `datacenter` profile (timers, log-neighbor-changes, deterministic-med, ebgp-requires-policy off; no multipath-relax entry)
- [SR Linux 25.10.3 YANG, srl_nokia-bgp.yang](https://raw.githubusercontent.com/nokia/srlinux-yang-models/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): `multipath allow-multiple-as` default
