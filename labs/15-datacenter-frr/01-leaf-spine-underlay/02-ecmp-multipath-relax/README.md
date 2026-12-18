# ECMP and multipath relax

## Before you start

- `dc-leaf-spine-underlay-ebgp-underlay-frr`: the two-tier Clos fabric and External Border Gateway Protocol (eBGP) underlay sessions.

## Scenario

Your eBGP underlay is up and `h1` can ping `h2`. But every packet flows through `spine1`, while `spine2` sits completely idle. Half of your fabric bandwidth is unused, because Border Gateway Protocol (BGP) installs a single best path for each prefix. In this lab you unlock Equal-Cost Multi-Path (ECMP) across both spines.

| Node | Role | Autonomous System Number (ASN) | Uplinks to spines | Server subnet |
|------|------|-----|-------------------|---------------|
| `spine1`, `spine2` | Spines | `65001`, `65002` | — | — |
| `leaf1` | Leaf | `65101` | `eth1` (`10.0.1.0/31` → `spine1`), `eth2` (`10.0.2.0/31` → `spine2`) | `192.168.1.0/24` (`h1` `.10`) |
| `leaf2` | Leaf | `65102` | `eth1` (`10.0.3.0/31` → `spine1`), `eth2` (`10.0.4.0/31` → `spine2`) | `192.168.2.0/24` (`h2` `.10`) |

## Concepts for this lab

In the previous lab you built a routed Clos underlay where each spine runs its own ASN (`65001` and `65002`). See `dc-reading-clos-underlay` for the full underlay design. Here we focus on two mechanisms: **BGP multipath relax** and **5-tuple ECMP hashing**.

### Strict BGP multipath vs multipath relax

BGP picks one best path per prefix. **Multipath** lets it also install other paths that are "as good as" the best one into the Forwarding Information Base (FIB), so traffic can use them all at once (ECMP). On FRRouting (FRR) the limit is `maximum-paths N` under `address-family ipv4 unicast`. It defaults to 64, so the limit isn't what stopped you in the last lab.

What stopped you is the definition of "as good as". Classic BGP multipath (the default on FRR, Cisco, and Juniper) adds a strict constraint. Two paths only join the ECMP group if their `AS_PATH` attributes match **ASN for ASN**, not just in length (Request for Comments (RFC) 7938 §6.2). On the public Internet that caution makes sense. Two routes through different transit ASNs usually have different latency, capacity, and policies. Inside a Clos fabric, however, every spine is the same distance away, with identical link speeds and hop count. Here `spine1` is `65001` and `spine2` is `65002`. So `leaf1`'s two paths, `65001 65102` and `65002 65102`, have equal length (`2`) but different first ASNs, and strict multipath rejects `spine2`.

**Multipath relax** (`bgp bestpath as-path multipath-relax` on FRR) relaxes that single check. Paths with the **same `AS_PATH` length** qualify for ECMP even when their ASN sequences differ. Every other best-path criterion up to that step must still tie before a path can join the ECMP next-hop group. Those are Local Preference, `AS_PATH` length, Origin code, Multi-Exit Discriminator (MED), and the Interior Gateway Protocol (IGP) metric to the next hop.

<details class="deeper"><summary>Going deeper: what "as good as the best" means, and how the FIB stores an ECMP group</summary>

A path joins the multipath set if it ties with the best path on every step of the decision process, down to and including the IGP cost to the next hop. With multipath relax, "AS_PATH" in that list means only its length. Two details of that length matter in bigger designs. An AS_SET (left by route aggregation) counts as one AS however many it lists. Confederation segments (RFC 5065) don't count at all. FRR has `maximum-paths` for eBGP and `maximum-paths ibgp` for iBGP, separate settings, because eBGP and iBGP paths are never mixed in one ECMP group.

The forwarding table doesn't store "two next hops" separately in every route. It stores a **next-hop group**, a small object listing the members, and every prefix with the same set of paths points at the same group. FRR's `zebra` daemon programs the group into the Linux kernel as a *nexthop object*, and each route points at the object by ID (`ip nexthop show` in the node's shell lists them). When `spine2`'s link fails, the router edits that one group. Every prefix using it changes at once, whether the fabric carries ten prefixes or ten thousand. That's the idea behind **prefix-independent convergence**: failover time doesn't grow with the size of the table.

</details>

An everyday picture: two toll roads to the same city, equally long and equally fast, run by different companies. Strict multipath says "only use roads run by the same company as the best one". Multipath relax says "any road that's just as long is fine".

### How 5-tuple hashing preserves packet order

Once both `spine1` and `spine2` are in the FIB, the leaf does not round-robin individual packets across them. That would deliver packets out of order whenever one spine's queue was slightly deeper than the other. Transmission Control Protocol (TCP) would see the gaps, fire fast retransmits, and its throughput would collapse.

Instead, the leaf computes a hash for each packet: a number that is the same for every packet of one flow. It uses the hash to pick one member of the group. The classic input is the packet's **5-tuple**: source Internet Protocol (IP) address, destination IP address, IP protocol, source port and destination port.

Linux doesn't take the hash "modulo the number of uplinks". It uses **hash-threshold**. The 31-bit hash space is cut into one region per next hop, sized by weight. A packet goes to the next hop whose region its hash falls in. With two next hops of `weight 1`, the lower half of the space is the first next hop and the upper half the second. (`fib_rebalance` in `net/ipv4/fib_semantics.c` sets each next hop's upper bound; `nexthop_select_path_hthr` in `net/ipv4/nexthop.c` walks them.) The benefit over modulo: when a next hop is removed, only the flows in its region move.

Consider two parallel `iperf3` flows from `h1` (`192.168.1.10`) to `h2` (`192.168.2.10`) on TCP port `5201`. They are identical except for the source port: Flow A uses `50001`, Flow B `50002`. Their hashes differ, so the leaf may send A via `eth1` (`spine1`) and B via `eth2` (`spine2`). Every packet of Flow A then arrives in order via its spine. Flow B runs at the same time via the other. "May" is the honest word: two different flows land on the same spine half the time.

In multi-stage fabrics, operators also give each switch its own **hash seed**, a number mixed into the calculation. Without it, switches in a row make identical choices. That is **hash polarization**: every switch maps the same flows onto the same subset of links. Linux mixes in a secret it picks at random once per boot (`hashrnd` in `net/core/flow_dissector.c`). Newer kernels let you set it with `net.ipv4.fib_multipath_hash_seed` (default `0`, random). The lab virtual machine's (VM's) kernel 6.8 has no such setting. Every container shares that one kernel, so all four FRR nodes here share one secret.

<details class="deeper"><summary>Going deeper: the corner cases of flow hashing</summary>

- **Fragments.** Only the first fragment of a fragmented packet carries the TCP or User Datagram Protocol (UDP) header. Later fragments have no ports, so a 5-tuple hash would put them somewhere else. Many implementations therefore hash fragments on the addresses only. A flow that sends both fragmented and whole packets can then be split across two paths.
- **Internet Control Message Protocol (ICMP).** A ping has no ports, so it hashes on addresses and protocol: one path per source and destination pair. That's why `ping` can never prove both uplinks work; to test a specific spine you ping its link address instead.
- **IPv6.** The IPv6 header has a 20-bit *flow label* set by the sender, meant exactly for this: a switch can hash on addresses plus flow label without parsing further headers.
- **Return traffic.** Each switch hashes on its own. `leaf2` hashing h2's replies has its own seed and its own next-hop order, so the reply often takes the other spine. Traffic between two hosts is routinely asymmetric in a Clos fabric. That matters for any stateful device, such as a firewall, placed on one path only.
- **Tunnels.** Once Virtual Extensible LAN (VXLAN) tunnels arrive in this module, every packet between two leaves shares the same outer addresses. The sending leaf puts a hash of the *inner* headers into the outer UDP source port (RFC 7348 §5), so the spines still see many different flows.

</details>

FRR installs the routes; the Linux kernel forwards the packets and does the hashing. Out of the box Linux hashes on the **addresses only** (`net.ipv4.fib_multipath_hash_policy = 0`, "Layer 3" in the kernel documentation). So every flow between the same two hosts would pick the same spine. This lab's leaves start with policy `1`, "Layer 4", set in `series.yaml` with `sysctl -w net.ipv4.fib_multipath_hash_policy=1`. `sysctl net.ipv4.fib_multipath_hash_policy` on `leaf1` prints `1`.

Policy `1` has a shortcut worth knowing. For a packet being forwarded, the kernel first asks whether the packet already carries a layer 4 hash. If it does, the kernel uses that instead of computing a 5-tuple hash ("short-circuit if we already have L4 hash present", `fib_multipath_hash` in `net/ipv4/route.c`). Packets from a local socket do carry one. The socket picks a random number when it is created (`sk_set_txhash`, `include/net/sock.h`) and stamps it on every packet it sends.

Here `h1` is a container joined to `leaf1` by a virtual Ethernet (veth) pair on the same kernel, and the stamp survives the crossing. So in this lab each flow's spine is decided by the coin `h1`'s socket tossed, not by its ports. The same flow always uses the same spine, but which one is random. The stamp is the kernel's own note on the packet, not a header field, so it never crosses a real cable. A leaf with a physical link to its host hashes what it can read in the headers.

```show
title: The kernel's hash policy decides how flows spread
text: Simulated. Two iperf3 flows from h1 to h2 port 5201, under hash policy 0 and then 1.
simulate:
  - caption: With fib_multipath_hash_policy 0, Linux hashes only the source and destination addresses. Flow A and flow B are both 192.168.1.10 to 192.168.2.10, so both land on spine1.
    send:
      - {path: [h1, leaf1, spine1, leaf2, h2], label: "A · addrs only", color: "#e8590c"}
      - {path: [h1, leaf1, spine1, leaf2, h2], label: "B · addrs only", color: "#c2255c", at: 0.4}
    ports: {leaf1:eth2: {text: idle, tone: warn}}
  - caption: With policy 1, the leaves in this lab, the protocol and ports are hashed too (or, for a packet that already carries a hash, that hash is used). Here, as an example, source port 50001 lands in the first half of the hash space, spine1.
    ports: {leaf1:eth2: null}
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "A · sport 50001 · b0", color: "#e8590c"}]
  - caption: Source port 50002 lands in the second half, spine2. Each flow stays on one path, in order, while the two flows use both spines.
    send: [{path: [h1, leaf1, spine2, leaf2, h2], label: "B · sport 50002 · b1", color: "#c2255c"}]
```

```mermaid
flowchart TD
  P["Packet 5-tuple<br/>src IP, dst IP, protocol,<br/>src port, dst port"] --> H["Hash function<br/>+ secret seed"]
  H --> B["Which half of the<br/>hash space?"]
  B -->|lower half| S1["spine1"]
  B -->|upper half| S2["spine2"]
```

### Reading the `show` output in this lab

In `show bgp ipv4 unicast 192.168.2.0/24`, each path line ends with its flags. `best` marks the winner, with the deciding step in brackets. `multipath` marks every path, the winner included, that is installed as an ECMP next hop. A path without `multipath` is a backup that BGP keeps but doesn't use. In the full table (`show bgp ipv4 unicast`) the same idea shows as `*>` (best) and `*=` (multipath) in the first column.

In `show ip route 192.168.2.0/24`:

| Field | Meaning |
|---|---|
| `Known via "bgp"` | Protocol that owns the active route |
| `distance 20` | Administrative distance (`20` for eBGP on FRR; lower is preferred when two protocols offer the same prefix) |
| `* 10.0.1.1, via eth1` | One next hop: the neighbor address and outgoing interface; `*` means installed in the FIB |
| `weight 1` | Share of the hash space this next hop gets; equal weights mean an even split of flows |

Two `*` lines confirm active ECMP.

## Part 1 — Why strict multipath refuses spine2

Look at the two paths `leaf1` currently holds for `192.168.2.0/24`:

```text
Path via spine1:  AS_PATH 65001 65102   length = 2   next-hop 10.0.1.1
Path via spine2:  AS_PATH 65002 65102   length = 2   next-hop 10.0.2.1
```

Both paths are two hops long, yet `65001 ≠ 65002`. Under strict BGP multipath, BGP refuses to install `spine2` as a second next hop. It waits for multipath relax.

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

```show
title: maximum-paths and multipath relax, one knob at a time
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

**Predict.** Once multipath relax lets `spine2`'s path in, both paths forward traffic. Will BGP still call one of them `best`? If so, which one, and what is a single best path still needed for?

**Task 1.** First set only `maximum-paths 2` on `leaf1` and watch `spine2` stay excluded. Then add `bgp bestpath as-path multipath-relax` on `leaf1`, and configure both on `leaf2`.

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

## Part 2 — Multipath relax and flow hashing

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

Now finish Task 1. Turn multipath relax on for `leaf1`, and configure both knobs on `leaf2`:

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

`spine1` is still the `best` path: it is the one `leaf1` advertises onward. But both paths are now `multipath`, and both reach the kernel. Run **Multi-flow ECMP test h1 → h2 (8 flows, 5 s)** from **Tests** (or below):

```bash on:h1
iperf3 -c 192.168.2.10 -b 5M -P 8 -t 5
```

```show
title: The test's packets on leaf1's uplink to spine2
text: Live. Start the test while this card is active. Only the streams whose hash picked spine2 appear here; the others leave by eth1.
live:
  link: leaf1:eth2
  filter: tcp port 5201
  label: iperf3 TCP
  color: "#2b8a3e"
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
       9510101    1059      0       0       0       0
eth2: ... mtu 9500 ...
    TX:  bytes packets errors dropped carrier collsns
      15849013    1753      0       0       0       0
```

Both uplinks carried `iperf3` data in this run: three streams' worth on `eth1`, five on `eth2`. Don't expect an even split every time. We ran the test twenty times and counted the packets each uplink sent (the `TX` `packets` counter, read before and after). Each stream is about 340 packets: the leaves use a 9500-byte maximum transmission unit (MTU), so the packets are large.

| Split `eth1` : `eth2` | Runs (of 20) | Example counters |
|---|---|---|
| 4 : 4 | 7 | `+1382` / `+1366` |
| 5 : 3 or 3 : 5 | 12 | `+1023` / `+1721` |
| 6 : 2 or 2 : 6 | 1 | `+2064` / `+684` |
| 7 : 1, 8 : 0 or the reverse | 0 | |

Each stream is a coin toss. So eight streams give an even split 70 times in 256, and all eight on one side only 2 times in 256. With four streams it was 2 times in 16, which is why this test runs eight. If a run ever shows one uplink at about zero, run the test again; it is not a fault. ECMP balances flows, not bytes, and it evens out only with many flows. (The traffic budget allows eight `iperf3` streams only in tests that demonstrate ECMP, like this one; four elsewhere.)

**Why not pick the ports?** On the SR Linux version of this lab, TCP's ephemeral source ports made every stream hash to one spine, because Linux hands them out all-even first. Fixed UDP ports cured it. Here neither matters, because of the policy `1` shortcut in Concepts: each stream's spine comes from its socket's random hash. Asking the kernel what it would do with a given 5-tuple shows the difference:

```bash on:leaf1
ip route get 192.168.2.10 from 192.168.1.10 iif eth3 ipproto udp sport 50001 dport 5201
```

`ip route get` asks about a made-up packet that carries no socket hash, so the kernel computes the 5-tuple hash. In our run it answered `dev eth2` for each of UDP ports `50001` to `50004`. Then we ran `iperf3 -u -c 192.168.2.10 -b 5M -P 4 -t 5 --cport 50001` on `h1`, four UDP streams on exactly those ports. It split `+664` / `+678` (2 : 2), and the same command straight after split `+332` / `+1010` (1 : 3). Same ports, different paths: the real packets carried their sockets' hashes. The answers from `ip route get` (and which spine wins) also change after a redeploy, because the order of next hops in the group can change.

### What happened

With only `maximum-paths 2`, `leaf1` stayed at one next hop (`eth1`), because `65001 65102` and `65002 65102` start with different ASNs. Enabling `bgp bestpath as-path multipath-relax` marked both paths `multipath` and installed `eth1` and `eth2` into the FIB. The 8-stream `iperf3` test then put each stream on one spine, some on each in every one of our runs, with each stream's spine chosen by its socket's random hash.

<details class="deeper"><summary>Going deeper: multipath-relax defaults across platforms</summary>

Defaults differ by platform. The SR Linux 25.10 data model sets `allow-multiple-as` to `true`. FRR leaves multipath relax off in both its `traditional` and `datacenter` profiles, so on FRR you always enable it explicitly. RFC 7938 §6.2 describes why a Clos fabric with several spine ASNs needs it. FRR also accepts `bgp bestpath as-path multipath-relax as-set`, which generates an `AS_SET` when it aggregates such multipath routes; you don't need that here.

</details>

```quiz
question: "Multipath relax is on, but every node used `fib_multipath_hash_policy = 0`. What would the 8-stream iperf3 test show?"
choices:
  - text: "All eight streams on one spine, because they share the same source and destination addresses"
    correct: true
    why: "Policy 0 hashes addresses only, and all eight streams run between h1 and h2."
  - text: "Four streams on each spine"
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

- Because ECMP hashes flows by 5-tuple, a host can craft source ports that deliberately collide onto a single spine uplink. One link saturates while the other stays empty. This is a hash-collision attack, not the same thing as hash polarization, which is an accident of design.
- With multipath relax enabled, a rogue peer advertising an equal-length `AS_PATH` from another ASN can join the ECMP group and siphon half the traffic silently without replacing the legitimate path.
- Notice it: `show ip route 192.168.2.0/24` shows an unexpected next hop, or `ip -s link show` shows severe imbalance between `eth1` and `eth2`.
- Stop it: use per-switch hash seeds on hardware switches, and restrict which peers and ASNs can advertise prefixes with strict import route-maps.

## Further consideration

1. Suppose you ran a single 10 Mbit/s `iperf3` stream (`-P 1`) instead of eight streams. Would its packets split 50/50 across `spine1` and `spine2`, or stick to one spine? Why?
2. Why does ECMP require Local Preference, Origin, and MED to tie even after multipath relax relaxes the `AS_PATH` comparison?
3. With `fib_multipath_hash_policy = 0` (addresses only), what would the eight `iperf3` streams have done, and why might an operator still prefer an address-only hash for some traffic?

## Reference

- [RFC 7938 §6.2](https://www.rfc-editor.org/rfc/rfc7938#section-6.2): BGP ECMP over multiple ASNs and multipath relax
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `maximum-paths` and `bgp bestpath as-path multipath-relax`
- [Linux IP sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy` (0 Layer 3, 1 Layer 4), `fib_multipath_hash_seed` (default 0, random)
- [Linux 6.8 net/ipv4/route.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/route.c): `fib_multipath_hash`, policy 1 uses a forwarded packet's existing L4 hash ("short-circuit if we already have L4 hash present")
- [Linux 6.8 include/net/sock.h](https://github.com/torvalds/linux/blob/v6.8/include/net/sock.h): `sk_set_txhash` (random per socket) and `skb_set_hash_from_sk`
- [Linux 6.8 net/ipv4/fib_semantics.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/fib_semantics.c) and [net/ipv4/nexthop.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/nexthop.c): `fib_rebalance` upper bounds and `nexthop_select_path_hthr`, hash-threshold selection
- [Linux 6.8 net/ipv4/inet_hashtables.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/inet_hashtables.c): `__inet_hash_connect` tries ephemeral ports of one parity first
- [Linux 6.8 net/core/flow_dissector.c](https://github.com/torvalds/linux/blob/v6.8/net/core/flow_dissector.c): `hashrnd`, the random flow-hash secret set once per boot
- Live output from this lab (FRR leaves on Linux 6.8, iperf 3.17.1): hash policy 1, nine runs of the 4-stream test and twenty of the 8-stream test, `ip route get` for UDP 50001-50004 and the two UDP runs on those ports
- [RFC 5065](https://www.rfc-editor.org/rfc/rfc5065): Autonomous System Confederations for BGP
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): Virtual eXtensible Local Area Network (VXLAN)
- [FRR 10.4 source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `FRR_CFG_DEFAULT_*` entries for the `datacenter` profile (timers, log-neighbor-changes, deterministic-med, ebgp-requires-policy off; no multipath-relax entry)
- [SR Linux 25.10.3 YANG, srl_nokia-bgp.yang](https://raw.githubusercontent.com/nokia/srlinux-yang-models/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): `multipath allow-multiple-as` default
