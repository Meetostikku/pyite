# ECMP and multipath relax

## Introduction

**The underlay in brief.** In a Clos fabric every leaf connects to every spine, and External Border
Gateway Protocol (eBGP) runs on each of those links. The first lab of this series,
`dc-leaf-spine-underlay-ebgp-underlay`, tells where the design came from and builds it. It ends
with each leaf holding two valid paths to the other rack, and using one.

**The problem: one path of two.** BGP's decision process removes candidates until a single route
is left ([Request for Comments (RFC) 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2)).
A Clos fabric can't live with that: its bandwidth is spread over many links, and RFC 7938 says the
fabric needs Equal-Cost Multi-Path (ECMP) routing across as many next hops as a device has
neighbors in the tier above or below ([RFC 7938 §6.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.1)).

**Where it came from.** Multipath was never part of the decision process itself, so each
implementation added it with its own rules. The classic rule only accepts paths through the same
neighboring network. RFC 7938 asks for a relaxed one, under the names "multipath relax" or
"multipath multiple-AS" ([RFC 7938 §6.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.2)).
How a router then spreads traffic over the equal paths was studied in 2000, and the section on
5-tuple hashing uses that work.

**Where this lab fits.** This is the second of four labs in the leaf-spine underlay series of the
data center module. You switch on multipath relax and watch flows spread over both spines. Next,
`dc-leaf-spine-underlay-valley-routes` closes a hazard in the export policy you added in the first
lab, and `dc-leaf-spine-underlay-fast-failover` makes a failed spine quick to notice.

## Before you start

- `dc-leaf-spine-underlay-ebgp-underlay-frr`: the two-tier Clos fabric and External Border Gateway Protocol (eBGP) underlay sessions. That lab leaves leaf1 with two valid paths to the other rack and one of them in use.
- From the same lab: how a router compares two paths step by step, and that every route carries a list of the networks it has crossed.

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

BGP picks one best path per prefix. **Multipath** lets it also install other paths that are "as good as" the best one into the Forwarding Information Base (FIB), so traffic can use them all at once (ECMP). On FRRouting (FRR) the limit is `maximum-paths N` under `address-family ipv4 unicast`. The default is the limit FRR was compiled with, 64 in this lab's image, so the limit isn't what stopped you in the last lab.

Why only one? Request for Comments (RFC) 4271's decision process works by elimination: it removes candidates until a single route is left ([RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2)). It has no step for keeping two, so multipath is something each implementation adds, with its own rules and defaults. A Clos fabric can't live with a single path. RFC 7938 says the fabric needs ECMP across as many next hops as a device has neighbors in the tier above or below, normally no more than half its ports: 32 next hops when the devices have 64 ports ([RFC 7938 §6.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.1)).

What stopped you is the definition of "as good as". FRR's default adds a strict constraint. Under this rule, **strict multipath**, two eBGP paths only join the ECMP group if they came from **neighbors in the same AS**; an equal `AS_PATH` length isn't enough ([FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html), "Route Selection"). Only the neighbor's ASN counts for eBGP, and the rest of the path may differ. Paths from Internal BGP (iBGP) peers must match ASN for ASN.

That caution is a sensible default for the public Internet, where routes through different transit ASNs can differ in latency, capacity, and policy (this lesson's own reasoning, not a quote from a standard). Inside this lab's Clos fabric, however, every spine is the same distance away, with identical link speeds and hop count. Here `spine1` is `65001` and `spine2` is `65002`. So `leaf1`'s two paths, `65001 65102` and `65002 65102`, have equal length (`2`) but different first ASNs, and strict multipath rejects `spine2`.

**Multipath relax** (`bgp bestpath as-path multipath-relax` on FRR) relaxes that single check. Paths with the **same `AS_PATH` length** qualify for ECMP even when their ASN sequences differ. Every other best-path criterion up to that step must still tie before a path can join the ECMP next-hop group. Those include Local Preference, `AS_PATH` length, Origin code, Multi-Exit Discriminator (MED), and the Interior Gateway Protocol (IGP) metric to the next hop.

RFC 7938's own reason for relaxing the check isn't the spines. It wants the same prefix advertised from several Tier 3 (rack-level) devices for application load balancing, which gives paths of equal length but different ASNs ([RFC 7938 §6.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.2)). Its example numbering gives one ASN to all Tier 1 devices and one to each cluster's Tier 2 devices ([RFC 7938 §5.2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1)), so a leaf's uplinks to the tier above would pass even the strict check. This lab numbers its spines separately, and so needs the relaxed check from the start.

The price is a little trust. With the check relaxed, BGP asks how long the path is and no longer who sent it. Any neighbor that can present a path of equal length gets a share of the traffic.

<details class="deeper"><summary>Going deeper: what "as good as the best" means, and how the FIB stores an ECMP group</summary>

A path joins the multipath set if it ties with the best path on every step of the decision process, down to and including the IGP cost to the next hop. With multipath relax, "AS_PATH" in that list means only its length. Two details of that length matter in bigger designs. An AS_SET (left by route aggregation) counts as one AS however many it lists. Confederation segments should not be counted (RFC 5065 §5.3). FRR has `maximum-paths` for eBGP and `maximum-paths ibgp` for iBGP, separate settings. By default eBGP and iBGP paths aren't mixed in one ECMP group; a further option, peer-type multipath-relax, allows the mix ([FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html)).

The forwarding table doesn't store "two next hops" separately in every route. It stores a **next-hop group**, a small object listing the members, and every prefix with the same set of paths points at the same group. FRR's `zebra` daemon programs the group into the Linux kernel as a *nexthop object*, and each route points at the object by ID (`ip nexthop show` in the node's shell lists them). When `spine2`'s link fails, the router edits that one group. Every prefix using it changes at once, whether the fabric carries ten prefixes or ten thousand. That's the idea behind **prefix-independent convergence**: failover time doesn't grow with the size of the table. RFC 7938 calls the arrangement a hierarchical FIB and points out how well it suits a Clos fabric, where many prefixes share one ECMP group ([RFC 7938 §7.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.4)).

</details>

An everyday picture: two toll roads to the same city, equally long and equally fast, run by different companies. Strict multipath says "only use roads run by the same company as the best one". Multipath relax says "any road that's just as long is fine".

### How 5-tuple hashing preserves packet order

Once both `spine1` and `spine2` are in the FIB, the leaf does not round-robin individual packets across them. That would deliver packets out of order whenever the two paths differ in latency, for example when one spine's queue is deeper than the other's. Transmission Control Protocol (TCP) would take the gaps for loss and resend data that was never lost, which wastes bandwidth and can lower throughput. RFC 2991 describes this, along with two more problems: the largest packet a path can carry may change from one packet to the next, and ping and traceroute give misleading answers ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)).

Instead, the leaf computes a hash for each packet: a number that is the same for every packet of one flow. It uses the hash to pick one member of the group. The classic input is the packet's **5-tuple**: source Internet Protocol (IP) address, destination IP address, IP protocol, source port and destination port.

Linux doesn't take the hash "modulo the number of uplinks". It uses **hash-threshold**. The 31-bit hash space is cut into one region per next hop, sized by weight. A packet goes to the next hop whose region its hash falls in. With two next hops of `weight 1`, the lower half of the space is the first next hop and the upper half the second. (In Linux 6.8, `fib_rebalance` in `net/ipv4/fib_semantics.c` sets each next hop's upper bound for classic multipath routes, and the same arithmetic appears in `net/ipv4/nexthop.c` for the nexthop groups FRR uses there; `nexthop_select_path_hthr` in that file walks them.)

The benefit over modulo is stability in larger groups. When a next hop is removed, the remaining regions grow to fill the space, and between a quarter and a half of all flows move. Modulo moves (N-1)/N of them ([RFC 2992 §3](https://www.rfc-editor.org/rfc/rfc2992.html#section-3)).

Consider two parallel `iperf3` flows from `h1` (`192.168.1.10`) to `h2` (`192.168.2.10`) on TCP port `5201`. They are identical except for the source port: Flow A uses `50001`, Flow B `50002`. Their hashes differ, so the leaf may send A via `eth1` (`spine1`) and B via `eth2` (`spine2`). Every packet of Flow A then arrives in order via its spine. Flow B runs at the same time via the other. "May" is the honest word: two different flows land on the same spine half the time.

Keeping flows whole has a price too. The hash knows nothing about a flow's size. One large copy job stays on one uplink, even while the other uplink is idle. ECMP shares the load well only when there are many flows.

Why include the ports at all? Hashing the two addresses is enough to keep packets in order. RFC 6438 says many implementations add the protocol and ports to maximize the chance of sharing traffic evenly, since ephemeral ports are well distributed ([RFC 6438 §1.1](https://www.rfc-editor.org/rfc/rfc6438.html#section-1.1)). The cost is that a device must be able to find the ports, and the fold below shows where that fails.

In multi-stage fabrics, operators also give each switch its own **hash seed**, a number mixed into the calculation. Without it, switches in a row make identical choices. That is **hash polarization**: every switch maps the same flows onto the same subset of links. Linux mixes in a secret it picks at random once per boot (`hashrnd` in `net/core/flow_dissector.c`). Newer kernels let you set it with `net.ipv4.fib_multipath_hash_seed` (default `0`, random). The lab virtual machine's (VM's) kernel 6.8 has no such setting. Every container shares that one kernel, so all four FRR nodes here share one secret.

You can't see polarization in this lab. Each spine has only one path to each server ([RFC 7938 §3.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-3.2.2)), so a packet between racks meets just one ECMP choice on its way, at the first leaf. It becomes a concern when a fabric adds tiers, and a packet is hashed two or more times.

<details class="deeper"><summary>Going deeper: the corner cases of flow hashing</summary>

- **Fragments.** Only the first fragment of a fragmented packet carries the TCP or User Datagram Protocol (UDP) header. Later fragments have no ports, so a 5-tuple hash would put them somewhere else. Linux's flow dissector (the code that reads ports for the hash) stops before the ports in any fragment, so fragments are hashed on addresses only. A flow that sends both fragmented and whole packets can then be split across two paths.
- **Internet Control Message Protocol (ICMP).** A ping has no ports, so a router hashes it on addresses and protocol: one path per source and destination pair (a ping run from the host also stays on one spine, whichever hash its socket supplies). That's why `ping` can never prove both uplinks work; to test a specific spine you ping its link address instead.
- **IPv6.** The IPv6 header has a 20-bit *flow label* set by the sender. RFC 6437 aims to encourage its use for this kind of load sharing: a switch can hash on addresses plus flow label without parsing further headers ([RFC 6437 §1](https://www.rfc-editor.org/rfc/rfc6437.html#section-1)).
- **Return traffic.** Each switch hashes on its own. When `leaf2` hashes h2's replies, the addresses and ports are swapped and its next-hop order is its own, so a reply can take the other spine. Expect traffic between two hosts to be asymmetric in a Clos fabric. That matters for any stateful device, such as a firewall, placed on one path only.
- **Tunnels.** Once Virtual Extensible LAN (VXLAN) tunnels arrive in this module, every packet between two leaves shares the same outer addresses. The VXLAN specification recommends that the sending leaf put a hash of the *inner* headers into the outer UDP source port (RFC 7348 §5), so the spines still see many different flows.

**Per-packet spreading.** D. Thaler and C. Hopps described its problems in November 2000 ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)). In the same month, C. Hopps published the comparison of hashing methods used in this lesson ([RFC 2992 §3](https://www.rfc-editor.org/rfc/rfc2992.html#section-3)).

</details>

<details class="deeper"><summary>Going deeper: which flows move when a spine fails</summary>

When a member leaves the group, its flows must go somewhere else. Depending on the method, some flows on healthy links move as well, and a flow that moves can arrive out of order for a moment. C. Hopps of NextHop Technologies compared three methods in November 2000, for a group of N members ([RFC 2992 §3](https://www.rfc-editor.org/rfc/rfc2992.html#section-3)):

- **Modulo-N** divides the hash by the number of members and uses the remainder. It is fast, but (N-1)/N of all flows move.
- **Hash-threshold** gives each member one region of the hash space. When a member leaves, the other regions grow and shift to fill the gap. Between a quarter and a half of all flows move.
- **Highest random weight** gives every member a score for each flow, and the top score wins. Only the lost member's flows move, 1/N of them. The price is a lookup that takes longer as the group grows.

With two spines the methods come out the same: half the flows were on the failed spine, and that half moves. With more spines they differ. Lose one of four, and modulo-N moves three quarters of the flows where highest random weight moves one quarter.

The Linux kernel in this lab uses hash-threshold. It also offers **resilient** next-hop groups, which put a table of buckets between the hash and the next hops. When a next hop goes away, only its buckets are handed to others, and the rest stay where they were ([Linux kernel documentation, Resilient Next-hop Groups](https://docs.kernel.org/networking/nexthop-group-resilient.html)).

</details>

FRR installs the routes; the Linux kernel forwards the packets and does the hashing. Out of the box Linux hashes on the **addresses only** (`net.ipv4.fib_multipath_hash_policy = 0`, "Layer 3" in the kernel documentation). So every flow between the same two hosts would pick the same spine. This lab's leaves start with policy `1`, "Layer 4", set in `series.yaml` with `sysctl -w net.ipv4.fib_multipath_hash_policy=1`. `sysctl net.ipv4.fib_multipath_hash_policy` on `leaf1` prints `1`.

Policy `1` has a shortcut worth knowing. For a packet being forwarded, the kernel first asks whether the packet already carries a layer 4 hash. If it does, the kernel uses that instead of computing a 5-tuple hash ("short-circuit if we already have L4 hash present", `fib_multipath_hash` in `net/ipv4/route.c`). Packets from a local socket do carry one. The socket holds a random number (`sk_set_txhash`, `include/net/sock.h`) and stamps it on the packets it sends.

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
  A{"Same neighboring AS?<br/>65001 == 65002"}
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
  - caption: FRR's maximum-paths already defaults to 64 in this image, yet only spine1's path is installed. The limit isn't what's blocking spine2.
  - caption: Setting maximum-paths 2 changes nothing. spine2's path, 65002 65102, is as long as 65001 65102 but comes from a different neighboring AS, so strict multipath refuses it.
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
    why: "Strict eBGP multipath needs the same neighboring AS; `65002 65102` comes from AS 65002 and `65001 65102` from AS 65001, so spine2's path can't join."
  - text: "Two, because maximum-paths is 2"
    why: "maximum-paths is only the ceiling (and the default in this image was already 64); each path must still qualify."
  - text: "None, until both leaves match"
    why: "leaf1 keeps its single best path whatever leaf2 is configured with."
```

## Part 2 — Multipath relax and flow hashing

Once both next hops enter the FIB, a single Internet Control Message Protocol (ICMP) ping sticks to one spine, while multiple TCP flows with different source ports spread across both spines.

```show
title: Active-active ECMP across both spines
text: Step through two TCP flows from h1 to h2 hashing onto different spines, and their replies.
simplifies: The bucket each flow lands in is an example, as on a leaf with a real cable to its host. In this lab the hash that h1's socket put on the packet decides, not the ports. TCP handshakes are not shown.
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
junos:
  cmd: |
    # under protocols bgp group
    multipath {
        multiple-as;
    }
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/nce/evpn-vxlan-interoperability-arista-eos-junos-os/evpn-vxlan-interoperability-arista-eos-junos-os.pdf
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

Defaults differ by platform. The SR Linux 25.10 data model sets `allow-multiple-as` to `true`. FRR leaves multipath relax off in both its `traditional` and `datacenter` profiles, so on FRR you always enable it explicitly. With several spine ASNs, as here, a leaf can't use both uplinks without it. FRR also accepts `bgp bestpath as-path multipath-relax as-set`, which generates an `AS_SET` when it aggregates such multipath routes; you don't need that here.

</details>

```quiz
question: "Multipath relax is on, but every node used `fib_multipath_hash_policy = 0`. What would the 8-stream iperf3 test show?"
choices:
  - text: "All eight streams on one spine, because they share the same source and destination addresses"
    correct: true
    why: "Policy 0 hashes addresses only, and all eight streams run between h1 and h2."
  - text: "Four streams on each spine"
    why: "Addresses alone can't separate the streams. Even with policy 1 an exact four and four is only one possible outcome."
  - text: "Packets alternating between spines"
    why: "Linux never sprays one flow's packets; it hashes, whatever the policy."
```

## Summary

- BGP's decision process ends with one route, so using several paths is an addition with its own rules. A Clos fabric needs it, or most of its uplinks stay idle.
- Two paths are equal for ECMP only if they tie on every step down to the cost of reaching the next hop. Strict multipath also wants both to come from the same neighboring AS.
- Multipath relax drops that last condition: the same AS path length is enough. On FRR it is off by default, and the path limit, 64 in this lab's image, isn't what blocks ECMP.
- The price of the relaxed rule is trust. Any neighbor that presents a path of equal length gets a share of the traffic.
- A leaf hashes each packet to pick an uplink, so a flow stays on one spine and in order. The hash doesn't know how big a flow is.
- FRR installs the routes and the Linux kernel does the hashing. Linux hashes only the addresses by default; this lab's leaves use policy 1, which adds the ports. For traffic from h1, the random hash stored in its socket decides instead.
- You saw strict multipath refuse spine2 with the limit set to 2, then turned the relaxed rule on. Both next hops entered the forwarding table, and eight streams spread over both spines.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Multipath | Installing several equally good BGP paths in the forwarding table at once | Strict BGP multipath vs multipath relax |
| Strict multipath | The rule that eBGP paths share traffic only if they come from the same neighboring AS | Strict BGP multipath vs multipath relax |
| Multipath relax | The rule that paths of the same AS path length may share traffic, whatever their ASNs | Strict BGP multipath vs multipath relax |
| Next-hop group | One small object that lists the members; every prefix with the same paths points at it | Strict BGP multipath vs multipath relax |
| 5-tuple | Source and destination address, protocol, source port and destination port | How 5-tuple hashing preserves packet order |
| Hash-threshold | The hash space is cut into one region per next hop, and a packet follows its region | How 5-tuple hashing preserves packet order |
| Hash policy | The Linux setting that chooses which fields are hashed: addresses only, or the 5-tuple | How 5-tuple hashing preserves packet order |
| Hash seed | A number mixed into the hash calculation; Linux picks a random secret at boot | How 5-tuple hashing preserves packet order |
| Hash polarization | Switches in a row make identical choices, so the same flows crowd onto the same links | How 5-tuple hashing preserves packet order |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-ecmp-multipath-relax-frr
```

## Security lens

- Because ECMP hashes flows by 5-tuple, a host that can learn or probe the hash may choose source ports that deliberately collide onto a single spine uplink. One link saturates while the other stays empty. This is a hash-collision attack, not the same thing as hash polarization, which is an accident of design.
- With multipath relax enabled, a rogue peer advertising an equal-length `AS_PATH` from another ASN can join the ECMP group and siphon half the traffic silently without replacing the legitimate path.
- Notice it: `show ip route 192.168.2.0/24` shows an unexpected next hop, or `ip -s link show` shows severe imbalance between `eth1` and `eth2`.
- Stop it: use per-switch hash seeds on hardware switches, and restrict which peers and ASNs can advertise prefixes with strict import route-maps.

## Further consideration

1. Suppose you ran a single 10 Mbit/s `iperf3` stream (`-P 1`) instead of eight streams. Would its packets split 50/50 across `spine1` and `spine2`, or stick to one spine? Why?
2. Why does ECMP require Local Preference, Origin, and MED to tie even after multipath relax relaxes the `AS_PATH` comparison?
3. With `fib_multipath_hash_policy = 0` (addresses only), what would the eight `iperf3` streams have done, and why might an operator still prefer an address-only hash for some traffic?

## Reference

- [RFC 7938 §6.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.2): BGP ECMP over multiple ASNs and multipath relax. Also [§6.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.1) the fan-out ECMP needs; [§3.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-3.2.2) one path from each spine to each server; [§5.2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1) example ASN scheme; [§7.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.4) hierarchical FIB and shared ECMP groups
- [RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2): BGP's tie-breaking removes routes until one is left
- [RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2): Multipath Issues in Unicast and Multicast Next-Hop Selection, why per-packet spreading causes trouble
- [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992.html), Analysis of an Equal-Cost Multi-Path Algorithm: [§2.2](https://www.rfc-editor.org/rfc/rfc2992.html#section-2.2) disruption, [§3](https://www.rfc-editor.org/rfc/rfc2992.html#section-3) modulo-N, hash-threshold and highest random weight compared
- [RFC 6437 §1](https://www.rfc-editor.org/rfc/rfc6437.html#section-1): IPv6 Flow Label Specification, load sharing as a goal of the flow label
- [RFC 6438 §1.1](https://www.rfc-editor.org/rfc/rfc6438.html#section-1.1): which header fields to hash on, and why ports are added
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `maximum-paths` and `bgp bestpath as-path multipath-relax`; Route Selection, the multi-path check; peer-type multipath-relax
- [FRR zebra documentation](https://docs.frrouting.org/en/latest/zebra.html): the zebra nexthop-group keep setting, zebra creates and installs nexthop groups
- [ip-nexthop(8)](https://man7.org/linux/man-pages/man8/ip-nexthop.8.html): the ip nexthop show command lists nexthop objects
- [FRR 10.4 source, bgpd/bgp_route.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_route.c): the multipath comparison, same neighbor AS for eBGP and matching paths for iBGP
- [FRR 10.4 source, alpine/APKBUILD.in](https://github.com/FRRouting/frr/blob/stable/10.4/alpine/APKBUILD.in): the package is built with a multipath limit of 64
- [Linux kernel documentation, Resilient Next-hop Groups](https://docs.kernel.org/networking/nexthop-group-resilient.html): hash-threshold's reassignment of flows, and the bucket table that avoids it
- [Linux IP sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy` (0 Layer 3, 1 Layer 4), `fib_multipath_hash_seed` (default 0, random)
- [Linux 6.8 net/ipv4/route.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/route.c): `fib_multipath_hash`, policy 1 uses a forwarded packet's existing L4 hash ("short-circuit if we already have L4 hash present")
- [Linux 6.8 include/net/sock.h](https://github.com/torvalds/linux/blob/v6.8/include/net/sock.h): `sk_set_txhash` (random per socket) and `skb_set_hash_from_sk`
- [Linux 6.8 net/ipv4/fib_semantics.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/fib_semantics.c) and [net/ipv4/nexthop.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/nexthop.c): `fib_rebalance` upper bounds and `nexthop_select_path_hthr`, hash-threshold selection
- [Linux 6.8 net/ipv4/inet_hashtables.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/inet_hashtables.c): `__inet_hash_connect` tries ephemeral ports of one parity first
- [Linux 6.8 net/core/flow_dissector.c](https://github.com/torvalds/linux/blob/v6.8/net/core/flow_dissector.c): `hashrnd`, the random flow-hash secret set once per boot; the dissector stops before the ports in a fragment
- Live output from this lab (FRR leaves on Linux 6.8, iperf 3.17.1): hash policy 1, nine runs of the 4-stream test and twenty of the 8-stream test, `ip route get` for UDP 50001-50004 and the two UDP runs on those ports
- [RFC 5065 §5.3](https://www.rfc-editor.org/rfc/rfc5065.html#section-5.3): Autonomous System Confederations for BGP, confederation segments should not be counted in AS_PATH length
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): Virtual eXtensible Local Area Network (VXLAN)
- [FRR 10.4 source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `FRR_CFG_DEFAULT_*` entries for the `datacenter` profile (timers, log-neighbor-changes, deterministic-med, ebgp-requires-policy off; no multipath-relax entry); the as-set option of the multipath-relax command
- [SR Linux 25.10.3 Yet Another Next Generation (YANG) model, srl_nokia-bgp.yang](https://raw.githubusercontent.com/nokia/srlinux-yang-models/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): `multipath allow-multiple-as` default
