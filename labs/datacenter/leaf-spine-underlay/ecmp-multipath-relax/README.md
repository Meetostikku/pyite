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

<!-- only: srl -->
- `dc-leaf-spine-underlay-ebgp-underlay`: the two-tier Clos fabric and External Border Gateway Protocol (eBGP) underlay sessions. That lab leaves leaf1 with two valid paths to the other rack and one of them in use.
<!-- /only -->
<!-- only: frr -->
- `dc-leaf-spine-underlay-ebgp-underlay-frr`: the two-tier Clos fabric and External Border Gateway Protocol (eBGP) underlay sessions. That lab leaves leaf1 with two valid paths to the other rack and one of them in use.
<!-- /only -->
- From the same lab: how a router compares two paths step by step, and that every route carries a list of the networks it has crossed.

## Scenario

<!-- only: srl -->
Your eBGP underlay is up and `h1` can ping `h2`. But every packet flows through `spine1`, while `spine2` sits completely idle. Half of your fabric bandwidth is unused, because Border Gateway Protocol (BGP) installs a single best path by default. In this lab you unlock Equal-Cost Multi-Path (ECMP) across both spines.
<!-- /only -->
<!-- only: frr -->
Your eBGP underlay is up and `h1` can ping `h2`. But every packet flows through `spine1`, while `spine2` sits completely idle. Half of your fabric bandwidth is unused, because Border Gateway Protocol (BGP) installs a single best path for each prefix. In this lab you unlock Equal-Cost Multi-Path (ECMP) across both spines.
<!-- /only -->

| Node | Role | Autonomous System Number (ASN) | Uplinks to spines | Server subnet |
|------|------|-----|-------------------|---------------|
| `spine1`, `spine2` | Spines | `65001`, `65002` | — | — |
<!-- only: srl -->
| `leaf1` | Leaf | `65101` | `e1-1` (`10.0.1.0/31` → `spine1`), `e1-2` (`10.0.2.0/31` → `spine2`) | `192.168.1.0/24` (`h1` `.10`) |
| `leaf2` | Leaf | `65102` | `e1-1` (`10.0.3.0/31` → `spine1`), `e1-2` (`10.0.4.0/31` → `spine2`) | `192.168.2.0/24` (`h2` `.10`) |
<!-- /only -->
<!-- only: frr -->
| `leaf1` | Leaf | `65101` | `eth1` (`10.0.1.0/31` → `spine1`), `eth2` (`10.0.2.0/31` → `spine2`) | `192.168.1.0/24` (`h1` `.10`) |
| `leaf2` | Leaf | `65102` | `eth1` (`10.0.3.0/31` → `spine1`), `eth2` (`10.0.4.0/31` → `spine2`) | `192.168.2.0/24` (`h2` `.10`) |
<!-- /only -->

## Concepts for this lab

In the previous lab you built a routed Clos underlay where each spine runs its own ASN (`65001` and `65002`). See `dc-reading-clos-underlay` for the full underlay design. Here we focus on two mechanisms: **BGP multipath relax** and **5-tuple ECMP hashing**.

### Strict BGP multipath vs multipath relax

<!-- only: srl -->
BGP picks one best path per prefix, and by default it installs only that one in the Forwarding Information Base (FIB). On SR Linux 25.10 the setting is `ebgp maximum-paths 1`. On a fresh `leaf1`, `info from state network-instance default protocols bgp afi-safi ipv4-unicast multipath` prints `maximum-paths 1` for both `ebgp` and `ibgp`. Raising `maximum-paths` lets BGP install several equal paths at once: that is ECMP.
<!-- /only -->
<!-- only: frr -->
BGP picks one best path per prefix. **Multipath** lets it also install other paths that are "as good as" the best one into the Forwarding Information Base (FIB), so traffic can use them all at once (ECMP). On FRRouting (FRR) the limit is `maximum-paths N` under `address-family ipv4 unicast`. The default is the limit FRR was compiled with, 64 in this lab's image, so the limit isn't what stopped you in the last lab.
<!-- /only -->

Why only one? Request for Comments (RFC) 4271's decision process works by elimination: it removes candidates until a single route is left ([RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2)). It has no step for keeping two, so multipath is something each implementation adds, with its own rules and defaults. A Clos fabric can't live with a single path. RFC 7938 says the fabric needs ECMP across as many next hops as a device has neighbors in the tier above or below, normally no more than half its ports: 32 next hops when the devices have 64 ports ([RFC 7938 §6.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.1)).

<!-- only: srl -->
What counts as "equal"? RFC 7938 §6.1 gives the usual answer. Two paths are equal for ECMP if they tie on every step of the BGP decision process (RFC 4271 §9.1.2.2), up to and including step (e), the cost to reach the next hop.
<!-- /only -->
<!-- only: frr -->
What stopped you is the definition of "as good as". FRR's default adds a strict constraint. Under this rule, **strict multipath**, two eBGP paths only join the ECMP group if they came from **neighbors in the same AS**; an equal `AS_PATH` length isn't enough ([FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html), "Route Selection"). Only the neighbor's ASN counts for eBGP, and the rest of the path may differ. Paths from Internal BGP (iBGP) peers must match ASN for ASN.
<!-- /only -->

<!-- only: srl -->
**Strict multipath**, the classic rule, adds one more condition: the paths must come through the same neighboring Autonomous System (AS). FRRouting (FRR) documents the same rule: without multipath relax, routes received from eBGP neighbors in the same AS are considered equal ([FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html)). SR Linux applies the same rule when you turn the relaxed check off ([SR Linux BGP data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang)). Only the nearest ASN counts; the rest of the path may differ.
<!-- /only -->
<!-- only: frr -->
That caution is a sensible default for the public Internet, where routes through different transit ASNs can differ in latency, capacity, and policy (this lesson's own reasoning, not a quote from a standard). Inside this lab's Clos fabric, however, every spine is the same distance away, with identical link speeds and hop count. Here `spine1` is `65001` and `spine2` is `65002`. So `leaf1`'s two paths, `65001 65102` and `65002 65102`, have equal length (`2`) but different first ASNs, and strict multipath rejects `spine2`.
<!-- /only -->

<!-- only: srl -->
That caution is a sensible default for the public Internet, where routes through different transit ASNs can differ in latency, capacity, and policy (this lesson's own reasoning, not a quote from a standard). Inside this lab's Clos fabric, however, every spine is the same distance away, with identical link speeds and hop count. Here `spine1` is `65001` and `spine2` is `65002`. So `leaf1`'s two paths, `[65001, 65102]` and `[65002, 65102]`, have equal length (`2`) but different first ASNs, and strict multipath rejects `spine2`.

**Multipath relax** (`allow-multiple-as true` on SR Linux) relaxes that single check. Paths with the **same `AS_PATH` length** qualify for ECMP even when their ASN sequences differ. RFC 7938 §6.2 asks for exactly this, under the names "multipath relax" or "multipath multiple-AS". Every other criterion up to step (e) must still tie, including Local Preference, `AS_PATH` length, Origin code, Multi-Exit Discriminator (MED), and the Interior Gateway Protocol (IGP) cost to the next hop. Here there is no IGP, so that cost is the same for every path, as RFC 7938 §6.1 notes.
<!-- /only -->
<!-- only: frr -->
**Multipath relax** (`bgp bestpath as-path multipath-relax` on FRR) relaxes that single check. Paths with the **same `AS_PATH` length** qualify for ECMP even when their ASN sequences differ. Every other best-path criterion up to that step must still tie before a path can join the ECMP next-hop group. Those include Local Preference, `AS_PATH` length, Origin code, Multi-Exit Discriminator (MED), and the Interior Gateway Protocol (IGP) metric to the next hop.
<!-- /only -->

RFC 7938's own reason for relaxing the check isn't the spines. It wants the same prefix advertised from several Tier 3 (rack-level) devices for application load balancing, which gives paths of equal length but different ASNs ([RFC 7938 §6.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.2)). Its example numbering gives one ASN to all Tier 1 devices and one to each cluster's Tier 2 devices ([RFC 7938 §5.2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1)), so a leaf's uplinks to the tier above would pass even the strict check. This lab numbers its spines separately, and so needs the relaxed check from the start.

The price is a little trust. With the check relaxed, BGP asks how long the path is and no longer who sent it. Any neighbor that can present a path of equal length gets a share of the traffic.

<details class="deeper"><summary>Going deeper: what "as good as the best" means, and how the FIB stores an ECMP group</summary>

<!-- only: srl -->
A path joins the multipath set if it ties with the best path on every step of the decision process, down to and including the IGP cost to the next hop. With multipath relax, "AS_PATH" in that list means only its length. Two details of that length matter in bigger designs. An AS_SET (left by route aggregation) "counts as 1, no matter how many ASes are in the set" (RFC 4271 §9.1.2.2). Confederation segments "SHOULD NOT be counted" (RFC 5065 §5.3). `ebgp maximum-paths` and `ibgp maximum-paths` are separate settings on SR Linux, and which one applies depends on whether the best path came from an eBGP or an iBGP peer.
<!-- /only -->
<!-- only: frr -->
A path joins the multipath set if it ties with the best path on every step of the decision process, down to and including the IGP cost to the next hop. With multipath relax, "AS_PATH" in that list means only its length. Two details of that length matter in bigger designs. An AS_SET (left by route aggregation) counts as one AS however many it lists. Confederation segments should not be counted (RFC 5065 §5.3). FRR has `maximum-paths` for eBGP and `maximum-paths ibgp` for iBGP, separate settings. By default eBGP and iBGP paths aren't mixed in one ECMP group; a further option, peer-type multipath-relax, allows the mix ([FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html)).
<!-- /only -->

<!-- only: srl -->
The forwarding table doesn't store "two next hops" separately in every route. It stores a **next-hop group**, a small object listing the members, and every prefix with the same set of paths points at the same group. On SR Linux you can see it. On `leaf1`, `info from state network-instance default route-table ipv4-unicast route 192.168.2.0/24 id 0 route-type bgp route-owner bgp_mgr origin-network-instance default` shows `next-hop-group 4069987459` (the number differs per deploy). `show network-instance default route-table` lists one row per member.

When `spine2`'s link fails, the router edits that one group. Every prefix using it changes at once, whether the fabric carries ten prefixes or ten thousand. That's the idea behind **prefix-independent convergence**: failover time doesn't grow with the size of the table. RFC 7938 calls the arrangement a hierarchical FIB and points out how well it suits a Clos fabric, where many prefixes share one ECMP group ([RFC 7938 §7.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.4)).
<!-- /only -->
<!-- only: frr -->
The forwarding table doesn't store "two next hops" separately in every route. It stores a **next-hop group**, a small object listing the members, and every prefix with the same set of paths points at the same group. FRR's `zebra` daemon programs the group into the Linux kernel as a *nexthop object*, and each route points at the object by ID (`ip nexthop show` in the node's shell lists them). When `spine2`'s link fails, the router edits that one group. Every prefix using it changes at once, whether the fabric carries ten prefixes or ten thousand. That's the idea behind **prefix-independent convergence**: failover time doesn't grow with the size of the table. RFC 7938 calls the arrangement a hierarchical FIB and points out how well it suits a Clos fabric, where many prefixes share one ECMP group ([RFC 7938 §7.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.4)).
<!-- /only -->

</details>

<!-- only: frr -->
An everyday picture: two toll roads to the same city, equally long and equally fast, run by different companies. Strict multipath says "only use roads run by the same company as the best one". Multipath relax says "any road that's just as long is fine".

<!-- /only -->
### How 5-tuple hashing preserves packet order

<!-- only: srl -->
Once both `spine1` and `spine2` are in the FIB, the leaf by default does not round-robin individual packets across them. That would deliver packets out of order whenever the two paths differ in latency, for example when one spine's queue is deeper than the other's. Transmission Control Protocol (TCP) would take the gaps for loss and resend data that was never lost, which wastes bandwidth and can lower throughput. RFC 2991 describes this, along with two more problems: the largest packet a path can carry may change from one packet to the next, and ping and traceroute give misleading answers ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)).
<!-- /only -->
<!-- only: frr -->
Once both `spine1` and `spine2` are in the FIB, the leaf does not round-robin individual packets across them. That would deliver packets out of order whenever the two paths differ in latency, for example when one spine's queue is deeper than the other's. Transmission Control Protocol (TCP) would take the gaps for loss and resend data that was never lost, which wastes bandwidth and can lower throughput. RFC 2991 describes this, along with two more problems: the largest packet a path can carry may change from one packet to the next, and ping and traceroute give misleading answers ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)).
<!-- /only -->

<!-- only: srl -->
Instead, the leaf computes a hash of each packet's **5-tuple**: source Internet Protocol (IP) address, destination IP address, IP protocol, source port and destination port. It uses the hash to pick one member of the group, so every packet of a flow picks the same one. SR Linux lists the fields it hashes on. On `leaf1`, `info from state system load-balancing` shows `source-address`, `destination-address`, `protocol`, `source-port` and `destination-port` all `true` (plus `vlan` and `mpls-label-stack`; `ipv6-flow-label` is `false`).
<!-- /only -->
<!-- only: frr -->
Instead, the leaf computes a hash for each packet: a number that is the same for every packet of one flow. It uses the hash to pick one member of the group. The classic input is the packet's **5-tuple**: source Internet Protocol (IP) address, destination IP address, IP protocol, source port and destination port.
<!-- /only -->

<!-- only: srl -->
Consider two parallel `iperf3` flows from `h1` (`192.168.1.10`) to `h2` (`192.168.2.10`) port `5201`. They are identical except for the source port: Flow A uses `50001`, Flow B `50002`. The two hashes differ, so the leaf may send A to one spine and B to the other (call them bucket `0` and bucket `1`). Every packet of Flow A then arrives in order via its spine. Flow B runs at the same time via the other. "May" is the honest word. Two different inputs can still hash to the same bucket, as the TCP test later in this lab shows.
<!-- /only -->
<!-- only: frr -->
Linux doesn't take the hash "modulo the number of uplinks". It uses **hash-threshold**. The 31-bit hash space is cut into one region per next hop, sized by weight. A packet goes to the next hop whose region its hash falls in. With two next hops of `weight 1`, the lower half of the space is the first next hop and the upper half the second. (In Linux 6.8, `fib_rebalance` in `net/ipv4/fib_semantics.c` sets each next hop's upper bound for classic multipath routes, and the same arithmetic appears in `net/ipv4/nexthop.c` for the nexthop groups FRR uses there; `nexthop_select_path_hthr` in that file walks them.)

The benefit over modulo is stability in larger groups. When a next hop is removed, the remaining regions grow to fill the space, and between a quarter and a half of all flows move. Modulo moves (N-1)/N of them ([RFC 2992 §3](https://www.rfc-editor.org/rfc/rfc2992.html#section-3)).

Consider two parallel `iperf3` flows from `h1` (`192.168.1.10`) to `h2` (`192.168.2.10`) on TCP port `5201`. They are identical except for the source port: Flow A uses `50001`, Flow B `50002`. Their hashes differ, so the leaf may send A via `eth1` (`spine1`) and B via `eth2` (`spine2`). Every packet of Flow A then arrives in order via its spine. Flow B runs at the same time via the other. "May" is the honest word: two different flows land on the same spine half the time.
<!-- /only -->

Keeping flows whole has a price too. The hash knows nothing about a flow's size. One large copy job stays on one uplink, even while the other uplink is idle. ECMP shares the load well only when there are many flows.

Why include the ports at all? Hashing the two addresses is enough to keep packets in order. RFC 6438 says many implementations add the protocol and ports to maximize the chance of sharing traffic evenly, since ephemeral ports are well distributed ([RFC 6438 §1.1](https://www.rfc-editor.org/rfc/rfc6438.html#section-1.1)). The cost is that a device must be able to find the ports, and the fold below shows where that fails.

<!-- only: srl -->
In multi-stage fabrics, operators also give each switch its own **hash seed**, a number mixed into the calculation. Without it, switches in a row make identical choices. That is **hash polarization**: every switch maps the same flows onto the same subset of links. SR Linux has the knob. On this lab's containers it reads `hash-seed 0` on every leaf until you set it (same `info from state system load-balancing`). The data model's default is different: a seed generated from the switch's hardware address. Nokia advises checking that directly connected switches really ended up with different seeds ([SR Linux load-balancing data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-load-balancing.yang)).
<!-- /only -->
<!-- only: frr -->
In multi-stage fabrics, operators also give each switch its own **hash seed**, a number mixed into the calculation. Without it, switches in a row make identical choices. That is **hash polarization**: every switch maps the same flows onto the same subset of links. Linux mixes in a secret it picks at random once per boot (`hashrnd` in `net/core/flow_dissector.c`). Newer kernels let you set it with `net.ipv4.fib_multipath_hash_seed` (default `0`, random). The lab virtual machine's (VM's) kernel 6.8 has no such setting. Every container shares that one kernel, so all four FRR nodes here share one secret.
<!-- /only -->

You can't see polarization in this lab. Each spine has only one path to each server ([RFC 7938 §3.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-3.2.2)), so a packet between racks meets just one ECMP choice on its way, at the first leaf. It becomes a concern when a fabric adds tiers, and a packet is hashed two or more times.

<details class="deeper"><summary>Going deeper: the corner cases of flow hashing</summary>

<!-- only: srl -->
- **Fragments.** Only the first fragment of a fragmented packet carries the TCP or User Datagram Protocol (UDP) header. Later fragments have no ports, so a 5-tuple hash would put them somewhere else. SR Linux includes the ports only for packets that aren't fragmented, according to its data model. A flow that sends both fragmented and whole packets can then be split across two paths.
- **Internet Control Message Protocol (ICMP).** A ping has no ports, so the port fields can't spread it: in this lab's run all 100 echoes of one ping left by the same uplink. That's why `ping` can't prove both uplinks work; to test a specific spine you ping its link address instead.
<!-- /only -->
<!-- only: frr -->
- **Fragments.** Only the first fragment of a fragmented packet carries the TCP or User Datagram Protocol (UDP) header. Later fragments have no ports, so a 5-tuple hash would put them somewhere else. Linux's flow dissector (the code that reads ports for the hash) stops before the ports in any fragment, so fragments are hashed on addresses only. A flow that sends both fragmented and whole packets can then be split across two paths.
- **Internet Control Message Protocol (ICMP).** A ping has no ports, so a router hashes it on addresses and protocol: one path per source and destination pair (a ping run from the host also stays on one spine, whichever hash its socket supplies). That's why `ping` can never prove both uplinks work; to test a specific spine you ping its link address instead.
<!-- /only -->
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

<!-- only: srl -->
The cards in this lab draw the choice as a modulo because it is the easiest to picture. The SR Linux BGP guide doesn't say which method an ordinary group uses. It does mention resilient hashing, an option you turn on for chosen prefixes ([SR Linux 25.10 BGP guide](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html)).
<!-- /only -->
<!-- only: frr -->
The Linux kernel in this lab uses hash-threshold. It also offers **resilient** next-hop groups, which put a table of buckets between the hash and the next hops. When a next hop goes away, only its buckets are handed to others, and the rest stay where they were ([Linux kernel documentation, Resilient Next-hop Groups](https://docs.kernel.org/networking/nexthop-group-resilient.html)).
<!-- /only -->

</details>

<!-- only: srl -->
```show
title: Two flows, two buckets, one ping that never moves
text: Simulated. leaf1 hashes each packet's 5-tuple modulo 2 to pick an uplink.
simplifies: The modulo is the easiest method to picture. Nokia's BGP guide doesn't say which one an ordinary group uses, and the bucket each flow lands in is an example.
simulate:
  - caption: Flow A, source address 192.168.1.10 port 50001, destination 192.168.2.10 port 5201, hashes to bucket 0, so leaf1 sends it out ethernet-1/1 to spine1.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "A · sport 50001 · b0", color: "#e8590c"}]
  - caption: Flow B differs only in source port, 50002. That changes the hash to bucket 1, ethernet-1/2 and spine2.
    send: [{path: [h1, leaf1, spine2, leaf2, h2], label: "B · sport 50002 · b1", color: "#c2255c"}]
  - caption: Every later packet of Flow A carries the same 5-tuple, so it hashes the same way and arrives in order behind the others.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "A · next · b0", color: "#e8590c"}]
  - caption: A ping has no ports, so all its packets share one hash and one spine. To see both uplinks busy, the test runs several UDP flows on fixed source ports.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "ICMP echo · b0", color: "#2b8a3e"}]
```
<!-- /only -->
<!-- only: frr -->
FRR installs the routes; the Linux kernel forwards the packets and does the hashing. Out of the box Linux hashes on the **addresses only** (`net.ipv4.fib_multipath_hash_policy = 0`, "Layer 3" in the kernel documentation). So every flow between the same two hosts would pick the same spine. This lab's leaves start with policy `1`, "Layer 4", set in `series.yaml` with `sysctl -w net.ipv4.fib_multipath_hash_policy=1`. `sysctl net.ipv4.fib_multipath_hash_policy` on `leaf1` prints `1`.
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart TD
  P["Packet 5-tuple<br/>src IP, dst IP, protocol,<br/>src port, dst port"] --> H["Hash function<br/>+ per-switch seed"]
  H --> B["Pick one of 2 members<br/>(drawn here as hash mod 2)"]
  B -->|bucket 0| S1["spine1"]
  B -->|bucket 1| S2["spine2"]
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

### Reading the `show` output in this lab

<!-- only: srl -->
In `show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24`:
<!-- /only -->
<!-- only: frr -->
In `show bgp ipv4 unicast 192.168.2.0/24`, each path line ends with its flags. `best` marks the winner, with the deciding step in brackets. `multipath` marks every path, the winner included, that is installed as an ECMP next hop. A path without `multipath` is a backup that BGP keeps but doesn't use. In the full table (`show bgp ipv4 unicast`) the same idea shows as `*>` (best) and `*=` (multipath) in the first column.
<!-- /only -->

<!-- only: srl -->
| Column | Meaning |
<!-- /only -->
<!-- only: frr -->
In `show ip route 192.168.2.0/24`:

| Field | Meaning |
<!-- /only -->
|---|---|
<!-- only: srl -->
| `Route Type` | Protocol that owns the active route (`bgp`) |
| `Active` | `True` means programmed into the FIB for hardware/kernel forwarding |
| `Pref` | Administrative preference (`170` for BGP on SR Linux; lower is preferred) |
| `Next-hop (Type)` | The route that resolves each BGP next hop and how. `10.0.1.0/31 (indirect/local)`: the BGP next hop `10.0.1.1` is not on a directly attached host route, so it is resolved (`indirect`) through the local connected `/31` |
| `Next-hop Interface` | Outgoing physical subinterfaces (`ethernet-1/1.0` = `spine1`, `ethernet-1/2.0` = `spine2`); two rows confirm active ECMP |
<!-- /only -->
<!-- only: frr -->
| `Known via "bgp"` | Protocol that owns the active route |
| `distance 20` | Administrative distance (`20` for eBGP on FRR; lower is preferred when two protocols offer the same prefix) |
| `* 10.0.1.1, via eth1` | One next hop: the neighbor address and outgoing interface; `*` means installed in the FIB |
| `weight 1` | Share of the hash space this next hop gets; equal weights mean an even split of flows |

Two `*` lines confirm active ECMP.
<!-- /only -->

## Part 1 — Why strict multipath refuses spine2

Look at the two paths `leaf1` currently holds for `192.168.2.0/24`:

<!-- only: srl -->
```text
Path via spine1:  AS_PATH [65001, 65102]   length = 2   next-hop 10.0.1.1
Path via spine2:  AS_PATH [65002, 65102]   length = 2   next-hop 10.0.2.1
```
<!-- /only -->
<!-- only: frr -->
```text
Path via spine1:  AS_PATH 65001 65102   length = 2   next-hop 10.0.1.1
Path via spine2:  AS_PATH 65002 65102   length = 2   next-hop 10.0.2.1
```
<!-- /only -->

<!-- only: srl -->
Both paths are two hops long, yet `65001 ≠ 65002`. Under strict BGP multipath (`allow-multiple-as false`), BGP refuses to install `spine2` as a second next hop. It waits for multipath relax.
<!-- /only -->
<!-- only: frr -->
Both paths are two hops long, yet `65001 ≠ 65002`. Under strict BGP multipath, BGP refuses to install `spine2` as a second next hop. It waits for multipath relax.
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart TD
  P["Two valid eBGP paths to 192.168.2.0/24"]
  L{"Same Local-Pref &<br/>AS_PATH length (2)?"}
  A{"Same neighboring AS?<br/>65001 == 65002"}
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
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
```show
title: maximum-paths and multipath relax, one knob at a time
text: Simulated. leaf1's FIB entries for 192.168.2.0/24 as Task 1 turns each knob.
tables:
  "leaf1: FIB, 192.168.2.0/24":
    columns: [interface, next hop, via]
    rows:
      - [ethernet-1/1.0, 10.0.1.1, spine1]
start:
  ports: {leaf1:e1-1: {text: in FIB, tone: ok}, leaf1:e1-2: {text: idle, tone: muted}}
simulate:
  - caption: "With maximum-paths 1, BGP installs exactly one best path. The two paths tie down to the final tie-breakers, and spine1 wins those: lower router ID (10.255.0.1) and lower peer address (10.0.1.1), RFC 4271 9.1.2.2 (f) and (g)."
  - caption: maximum-paths 2 with allow-multiple-as false. spine2's path, [65002, 65102], is the same length but comes from a different neighboring AS, so strict multipath still refuses it.
    ports: {leaf1:e1-2: {text: "refused · AS diff", tone: warn}}
  - caption: allow-multiple-as true. Equal length is enough, every other attribute ties, and spine2 joins the ECMP group.
    ports: {leaf1:e1-2: {text: in FIB, tone: ok}}
    tables: {"leaf1: FIB, 192.168.2.0/24": {set: [[ethernet-1/2.0, 10.0.2.1, spine2]]}}
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
**Predict.** With `ebgp maximum-paths 2` and `allow-multiple-as false`, `leaf1` still uses only `spine1`. But how will BGP's own summary mark `spine2`'s path: valid only, best, or used? Which flag would you trust to tell you what forwards?
<!-- /only -->
<!-- only: frr -->
**Predict.** Once multipath relax lets `spine2`'s path in, both paths forward traffic. Will BGP still call one of them `best`? If so, which one, and what is a single best path still needed for?
<!-- /only -->

<!-- only: srl -->
**Task 1.** First test strict BGP behavior on `leaf1` (`allow-multiple-as false` with `ebgp maximum-paths 2`) and watch `spine2` get excluded. Then enable `allow-multiple-as true` and `ebgp maximum-paths 2` on both `leaf1` and `leaf2`.
<!-- /only -->
<!-- only: frr -->
**Task 1.** First set only `maximum-paths 2` on `leaf1` and watch `spine2` stay excluded. Then add `bgp bestpath as-path multipath-relax` on `leaf1`, and configure both on `leaf2`.
<!-- /only -->

<!-- only: srl -->
```on:leaf1
info from state network-instance default protocols bgp afi-safi ipv4-unicast multipath
enter candidate
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath allow-multiple-as false
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath ebgp maximum-paths 2
commit now
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:leaf1
configure terminal
router bgp 65101
 address-family ipv4 unicast
  maximum-paths 2
 exit-address-family
end
show ip route 192.168.2.0/24
```
<!-- /only -->

<!-- only: srl -->
```text
| Prefix         | ID | Route Type | Route Owner | Active | Origin Network Instance | Metric | Pref | Next-hop (Type)            | Next-hop Interface |
| 192.168.2.0/24 | 0  | bgp        | bgp_mgr     | True   | default                 | 0      | 170  | 10.0.1.0/31 (indirect/local) | ethernet-1/1.0   |
```
<!-- /only -->
<!-- only: frr -->
Only `eth1` (`spine1`) appears:
<!-- /only -->

<!-- only: srl -->
(Columns narrowed, backup columns cut.) Only `ethernet-1/1.0` (`spine1`) appears. The first command showed the defaults you started from: `allow-multiple-as true` and `maximum-paths 1`. You just turned the first off and the second up. BGP's own view is worth a look too:
<!-- /only -->
<!-- only: frr -->
```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.0.1.1, via eth1, weight 1
```
<!-- /only -->

<!-- only: srl -->
```on:leaf1
show network-instance default protocols bgp routes ipv4 summary
```

```text
Status codes: u=used, *=valid, >=best, x=stale, b=backup, w=unused-weight-only
| u*>  | 192.168.2.0/24  | 10.0.1.1  |  |  |  i[65001, 65102] |
| *>   | 192.168.2.0/24  | 10.0.2.1  |  |  |  i[65002, 65102] |
```

(Other prefixes cut.) Both paths carry `>`, but only `spine1`'s has `u` for used. In our run SR Linux 25.10 flagged both paths `Best` while multipath was strict. Only the used flag told them apart, so read the `u` column, not the `>`.

Step through the three states in one run of this lab, as leaf1 itself printed them:

```show
title: leaf1's two paths as each knob turns
text: Task 1 on leaf1, one commit at a time, read with show bgp routes ipv4 summary and show route-table after each.
simplifies: The BGP summary is cut to the two paths for 192.168.2.0/24; the route table to its next-hop interfaces.
scene:
  type: table
  from: "dc-leaf-spine-underlay-ecmp-multipath-relax, show bgp routes and route-table on leaf1"
tables:
  "leaf1: multipath settings":
    columns: [setting, value]
    rows:
      - [allow-multiple-as, "true"]
      - [ebgp maximum-paths, "1"]
  "leaf1: BGP paths to 192.168.2.0/24":
    columns: [next hop, AS path, status]
    rows:
      - [10.0.1.1 (spine1), "i[65001, 65102]", "u*> used, valid, best"]
      - [10.0.2.1 (spine2), "i[65002, 65102]", "* valid only"]
  "leaf1: route table, 192.168.2.0/24":
    columns: [next-hop interface, type]
    rows:
      - [ethernet-1/1.0, "bgp, pref 170"]
simulate:
  - caption: "The starting point. Multipath is relaxed already (allow-multiple-as true), but maximum-paths 1 lets only one path in. spine2's path is just valid (*), and one interface forwards."
    mark: {"leaf1: multipath settings": {ebgp maximum-paths: warn}, "leaf1: BGP paths to 192.168.2.0/24": {10.0.2.1 (spine2): muted}}
  - caption: "First commit: strict multipath (allow-multiple-as false) with room for 2 paths. spine2's path is now marked best (>) too, yet still not used (no u): its neighboring AS, 65002, differs from 65001, and strict multipath wants the same one. The route table doesn't change."
    tables:
      "leaf1: multipath settings": {set: [[allow-multiple-as, "false"], [ebgp maximum-paths, "2"]]}
      "leaf1: BGP paths to 192.168.2.0/24": {set: [[10.0.2.1 (spine2), "i[65002, 65102]", "*> valid, best, not used"]]}
    mark: {"leaf1: BGP paths to 192.168.2.0/24": {10.0.2.1 (spine2): {status: warn}}}
  - caption: "Second commit: allow-multiple-as true. Equal length is enough now, so spine2's path gets its u. Both paths are used, and leaf1's route table holds two next hops for 192.168.2.0/24."
    tables:
      "leaf1: multipath settings": {set: [[allow-multiple-as, "true"]]}
      "leaf1: BGP paths to 192.168.2.0/24": {set: [[10.0.2.1 (spine2), "i[65002, 65102]", "u*> used, valid, best"]]}
      "leaf1: route table, 192.168.2.0/24": {set: [[ethernet-1/2.0, "bgp, pref 170"]]}
    mark: {"leaf1: BGP paths to 192.168.2.0/24": {10.0.2.1 (spine2): ok}, "leaf1: route table, 192.168.2.0/24": {ethernet-1/2.0: ok}}
```

```quiz
question: "On leaf1 you set `ebgp maximum-paths 2` but leave `allow-multiple-as false`. How many next hops does 192.168.2.0/24 get?"
choices:
  - text: "One, ethernet-1/1.0 via spine1"
    correct: true
    why: "Strict multipath needs the same neighboring AS; 65002 differs from 65001, so spine2 can't join."
  - text: "Two, because maximum-paths is 2"
    why: "maximum-paths only sets the ceiling; spine2's path still fails the same-neighboring-AS check."
  - text: "Zero, the route is withdrawn until the conflict is resolved"
    why: "Nothing conflicts: BGP keeps its single best path and just doesn't add a second one."
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

## Part 2 — Multipath relax and flow hashing

<!-- only: srl -->
Once both next hops enter the FIB, a single Internet Control Message Protocol (ICMP) ping sticks to one spine, while flows with different source ports can spread across both spines.
<!-- /only -->
<!-- only: frr -->
Once both next hops enter the FIB, a single Internet Control Message Protocol (ICMP) ping sticks to one spine, while multiple TCP flows with different source ports spread across both spines.
<!-- /only -->

<!-- only: srl -->
```show
title: Active-active ECMP across both spines
text: Step through two TCP flows from h1 to h2 hashing onto different spines, and their replies.
simplifies: The bucket each flow lands in is an example; the real result depends on the hash function. TCP handshakes are not shown.
simulate:
  - caption: Flow A leaves h1 with source port 50001. leaf1 hashes the 5-tuple, and the result picks one of its two equal next hops, here spine1. Every packet of Flow A gets the same answer, so it stays in order.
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
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
Now finish Task 1. Turn `allow-multiple-as true` back on for `leaf1`, and configure both knobs on `leaf2`:
<!-- /only -->
<!-- only: frr -->
Now finish Task 1. Turn multipath relax on for `leaf1`, and configure both knobs on `leaf2`:
<!-- /only -->

<!-- only: srl -->
```on:leaf1
enter candidate
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath allow-multiple-as true
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:leaf1
configure terminal
router bgp 65101
 bgp bestpath as-path multipath-relax
end
```
<!-- /only -->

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

<!-- only: srl -->
```on:leaf2
enter candidate
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath allow-multiple-as true
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath ebgp maximum-paths 2
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:leaf2
configure terminal
router bgp 65102
 bgp bestpath as-path multipath-relax
 address-family ipv4 unicast
  maximum-paths 2
 exit-address-family
end
```
<!-- /only -->

<!-- only: srl -->
Verify both next hops (`ethernet-1/1.0` and `ethernet-1/2.0`) in `leaf1`'s route table. Then run **Multi-flow ECMP test h1 → h2 (4 flows, 5 s)** from **Tests** (or below):
<!-- /only -->
<!-- only: frr -->
Verify both next hops (`eth1` and `eth2`) in `leaf1`'s BGP and route tables:
<!-- /only -->

<!-- only: srl -->
```on:leaf1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:leaf1
show bgp ipv4 unicast 192.168.2.0/24
show ip route 192.168.2.0/24
```
<!-- /only -->

<!-- only: srl -->
```text
| Prefix         | ID | Route Type | Route Owner | Active | Origin Network Instance | Metric | Pref | Next-hop (Type)              | Next-hop Interface |
| 192.168.2.0/24 | 0  | bgp        | bgp_mgr     | True   | default                 | 0      | 170  | 10.0.1.0/31 (indirect/local) | ethernet-1/1.0     |
|                |    |            |             |        |                         |        |      | 10.0.2.0/31 (indirect/local) | ethernet-1/2.0     |
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
(Columns narrowed.) Two members now. Run the test, four User Datagram Protocol (UDP) streams on source ports `50001` to `50004`:
<!-- /only -->
<!-- only: frr -->
`spine1` is still the `best` path: it is the one `leaf1` advertises onward. But both paths are now `multipath`, and both reach the kernel. Run **Multi-flow ECMP test h1 → h2 (8 flows, 5 s)** from **Tests** (or below):
<!-- /only -->

<!-- only: srl -->
```bash on:h1
iperf3 -u -c 192.168.2.10 -b 5M -P 4 -t 5 --cport 50001
```
<!-- /only -->
<!-- only: frr -->
```bash on:h1
iperf3 -c 192.168.2.10 -b 5M -P 8 -t 5
```
<!-- /only -->

<!-- only: srl -->
```show
title: The test's packets on leaf1's uplink to spine2
text: Live. Start the test while this card is active. Only the streams whose hash picked spine2 appear here; the others leave by ethernet-1/1.
live:
  link: leaf1:e1-2
  filter: udp port 5201
  label: iperf3 UDP
  color: "#2b8a3e"
```
<!-- /only -->
<!-- only: frr -->
```show
title: The test's packets on leaf1's uplink to spine2
text: Live. Start the test while this card is active. Only the streams whose hash picked spine2 appear here; the others leave by eth1.
live:
  link: leaf1:eth2
  filter: tcp port 5201
  label: iperf3 TCP
  color: "#2b8a3e"
```
<!-- /only -->

<!-- only: srl -->
Read `leaf1`'s two uplink counters before and after it. `out-unicast-packets` counts what left each uplink:
<!-- /only -->
<!-- only: frr -->
Check `leaf1`'s uplink counters to confirm both `eth1` (`spine1`) and `eth2` (`spine2`) forwarded packets:
<!-- /only -->

<!-- only: srl -->
```on:leaf1
info from state interface ethernet-1/1 statistics out-unicast-packets
info from state interface ethernet-1/2 statistics out-unicast-packets
```
<!-- /only -->
<!-- only: frr -->
```bash on:leaf1
ip -s link show eth1
ip -s link show eth2
```
<!-- /only -->

<!-- only: srl -->
In our run the test sent `8632` datagrams. `ethernet-1/1` went up by `4224` and `ethernet-1/2` by `4333`; a second run gave `4428` and `4318`. That is two streams per spine, each stream on one spine only. (`show interface ethernet-1/1 detail` shows the same counter as `Unicast packets` `Tx` in its **Traffic statistics** table.)
<!-- /only -->
<!-- only: frr -->
After the five-second test (trimmed to the transmit counters):
<!-- /only -->

<!-- only: srl -->
**What if you use TCP and let Linux pick the ports?** That is what most people try first: `iperf3 -c 192.168.2.10 -b 5M -P 4 -t 5`. In our run all of it left by one uplink: `ethernet-1/1` went from `19` to `8851`, `ethernet-1/2` stayed at `18`. Eight streams did the same. (A later deploy sent all of it by `ethernet-1/2` instead. Which member wins is a hash result, but every stream picked the same one.) `ss -tn` on `h1` during the test shows why:
<!-- /only -->
<!-- only: frr -->
```text
eth1: ... mtu 9500 ...
    TX:  bytes packets errors dropped carrier collsns
       9510101    1059      0       0       0       0
eth2: ... mtu 9500 ...
    TX:  bytes packets errors dropped carrier collsns
      15849013    1753      0       0       0       0
```
<!-- /only -->

<!-- only: srl -->
```text
ESTAB 0  0  192.168.1.10:44292 192.168.2.10:5201
ESTAB 0  0  192.168.1.10:44330 192.168.2.10:5201
ESTAB 0  0  192.168.1.10:44316 192.168.2.10:5201
ESTAB 0  0  192.168.1.10:44300 192.168.2.10:5201
ESTAB 0  0  192.168.1.10:44312 192.168.2.10:5201
```
<!-- /only -->
<!-- only: frr -->
Both uplinks carried `iperf3` data in this run: three streams' worth on `eth1`, five on `eth2`. Don't expect an even split every time. We ran the test twenty times and counted the packets each uplink sent (the `TX` `packets` counter, read before and after). Each stream is about 340 packets: the leaves use a 9500-byte maximum transmission unit (MTU), so the packets are large.
<!-- /only -->

<!-- only: srl -->
Every source port is even. When a program calls `connect()` without choosing a port, Linux first tries ports of one parity, stepping by two. It leaves the other parity for programs that `bind()` a port (`__inet_hash_connect` in the kernel's `net/ipv4/inet_hashtables.c`: "In first pass we try ports of @low parity"). Only the source port differs between the streams, and on this leaf the hash put all the even ones on the same member. With fixed ports `40001` to `40004`, the odd ports left by `ethernet-1/2` and the even ones by `ethernet-1/1`. Your 5-tuples are not as random as they look.
<!-- /only -->
<!-- only: frr -->
| Split `eth1` : `eth2` | Runs (of 20) | Example counters |
|---|---|---|
| 4 : 4 | 7 | `+1382` / `+1366` |
| 5 : 3 or 3 : 5 | 12 | `+1023` / `+1721` |
| 6 : 2 or 2 : 6 | 1 | `+2064` / `+684` |
| 7 : 1, 8 : 0 or the reverse | 0 | |
<!-- /only -->

<!-- only: srl -->
The test above therefore uses UDP with fixed ports of both parities (`--cport`). With TCP, `--cport` works once, but a re-run straight after failed with `Address in use`: the previous connections on those ports were still in TIME_WAIT on `h1`.
<!-- /only -->
<!-- only: frr -->
Each stream is a coin toss. So eight streams give an even split 70 times in 256, and all eight on one side only 2 times in 256. With four streams it was 2 times in 16, which is why this test runs eight. If a run ever shows one uplink at about zero, run the test again; it is not a fault. ECMP balances flows, not bytes, and it evens out only with many flows. (The traffic budget allows eight `iperf3` streams only in tests that demonstrate ECMP, like this one; four elsewhere.)
<!-- /only -->

<!-- only: srl -->
**And a ping?** `ping -i0.2 -c100 192.168.2.10` from `h1` moved `ethernet-1/1` by `116` (the 100 echoes plus BGP traffic) and `ethernet-1/2` by `1`. A ping has no ports, so all its echoes hash alike and use one spine.
<!-- /only -->
<!-- only: frr -->
**Why not pick the ports?** On the SR Linux version of this lab, TCP's ephemeral source ports made every stream hash to one spine, because Linux hands them out all-even first. Fixed UDP ports cured it. Here neither matters, because of the policy `1` shortcut in Concepts: each stream's spine comes from its socket's random hash. Asking the kernel what it would do with a given 5-tuple shows the difference:

```bash on:leaf1
ip route get 192.168.2.10 from 192.168.1.10 iif eth3 ipproto udp sport 50001 dport 5201
```

`ip route get` asks about a made-up packet that carries no socket hash, so the kernel computes the 5-tuple hash. In our run it answered `dev eth2` for each of UDP ports `50001` to `50004`. Then we ran `iperf3 -u -c 192.168.2.10 -b 5M -P 4 -t 5 --cport 50001` on `h1`, four UDP streams on exactly those ports. It split `+664` / `+678` (2 : 2), and the same command straight after split `+332` / `+1010` (1 : 3). Same ports, different paths: the real packets carried their sockets' hashes. The answers from `ip route get` (and which spine wins) also change after a redeploy, because the order of next hops in the group can change.
<!-- /only -->

### What happened

<!-- only: srl -->
With `allow-multiple-as false`, `leaf1` stayed at one next hop (`ethernet-1/1.0`) even with `ebgp maximum-paths 2`. The reason: `[65001, 65102]` and `[65002, 65102]` start with different ASNs. Enabling `allow-multiple-as true` installed both `ethernet-1/1.0` and `ethernet-1/2.0` into the FIB. Four flows with different 5-tuples then split two and two across the spines, each flow staying on one spine. Flows whose 5-tuples differed only in an even source port all landed on the same spine.
<!-- /only -->
<!-- only: frr -->
With only `maximum-paths 2`, `leaf1` stayed at one next hop (`eth1`), because `65001 65102` and `65002 65102` start with different ASNs. Enabling `bgp bestpath as-path multipath-relax` marked both paths `multipath` and installed `eth1` and `eth2` into the FIB. The 8-stream `iperf3` test then put each stream on one spine, some on each in every one of our runs, with each stream's spine chosen by its socket's random hash.
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: SR Linux vs classic BGP multipath-relax defaults</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: multipath-relax defaults across platforms</summary>
<!-- /only -->

<!-- only: srl -->
The SR Linux 25.10 data model defaults `allow-multiple-as` to `true`, so only `ebgp maximum-paths 1` blocks ECMP out of the box. FRR defaults multipath relax to off in both its profiles, so there both `maximum-paths` and multipath relax must be enabled explicitly. Documentation can disagree with itself here: Nokia's 25.10 BGP guide calls false the default ([SR Linux 25.10 BGP guide](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html)), while the data model says true and this lab's leaf printed true. Check your own platform's state rather than assuming.
<!-- /only -->
<!-- only: frr -->
Defaults differ by platform. The SR Linux 25.10 data model sets `allow-multiple-as` to `true`. FRR leaves multipath relax off in both its `traditional` and `datacenter` profiles, so on FRR you always enable it explicitly. With several spine ASNs, as here, a leaf can't use both uplinks without it. FRR also accepts `bgp bestpath as-path multipath-relax as-set`, which generates an `AS_SET` when it aggregates such multipath routes; you don't need that here.
<!-- /only -->

</details>

<!-- only: srl -->
```quiz
question: "Multipath relax is on and both spines are in the FIB. You ping h2 from h1 a hundred times. Which uplinks carry the echoes?"
choices:
  - text: "Only one, because every echo has the same addresses and protocol and so the same hash"
    correct: true
    why: "ECMP hashes per flow; one ping session is one flow, so it sticks to one bucket."
  - text: "Both, alternating packet by packet"
    why: "Per-packet spraying would reorder TCP streams, so by default leaves hash flows rather than round-robin."
  - text: "Both, because ICMP is always sprayed across ECMP members"
    why: "ICMP is hashed like anything else; without ports, all its packets give the same result."
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

## Summary

- BGP's decision process ends with one route, so using several paths is an addition with its own rules. A Clos fabric needs it, or most of its uplinks stay idle.
- Two paths are equal for ECMP only if they tie on every step down to the cost of reaching the next hop. Strict multipath also wants both to come from the same neighboring AS.
<!-- only: srl -->
- Multipath relax drops that last condition: the same AS path length is enough. On SR Linux 25.10 it is already on, and what blocks ECMP out of the box is the limit of one path.
<!-- /only -->
<!-- only: frr -->
- Multipath relax drops that last condition: the same AS path length is enough. On FRR it is off by default, and the path limit, 64 in this lab's image, isn't what blocks ECMP.
<!-- /only -->
- The price of the relaxed rule is trust. Any neighbor that presents a path of equal length gets a share of the traffic.
- A leaf hashes each packet to pick an uplink, so a flow stays on one spine and in order. The hash doesn't know how big a flow is.
<!-- only: srl -->
- A ping is one flow and can't prove that both uplinks work. Flows that differ only in an even source port also landed on one uplink here, so the test uses fixed ports of both parities.
- You saw strict multipath refuse spine2, then turned the relaxed rule on. Both next hops entered the forwarding table, and four UDP streams split two and two in our run.
<!-- /only -->
<!-- only: frr -->
- FRR installs the routes and the Linux kernel does the hashing. Linux hashes only the addresses by default; this lab's leaves use policy 1, which adds the ports. For traffic from h1, the random hash stored in its socket decides instead.
- You saw strict multipath refuse spine2 with the limit set to 2, then turned the relaxed rule on. Both next hops entered the forwarding table, and eight streams spread over both spines.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Multipath | Installing several equally good BGP paths in the forwarding table at once | Strict BGP multipath vs multipath relax |
| Strict multipath | The rule that eBGP paths share traffic only if they come from the same neighboring AS | Strict BGP multipath vs multipath relax |
| Multipath relax | The rule that paths of the same AS path length may share traffic, whatever their ASNs | Strict BGP multipath vs multipath relax |
| Next-hop group | One small object that lists the members; every prefix with the same paths points at it | Strict BGP multipath vs multipath relax |
| 5-tuple | Source and destination address, protocol, source port and destination port | How 5-tuple hashing preserves packet order |
<!-- only: srl -->
| Hash seed | A number that each switch mixes into its hash calculation | How 5-tuple hashing preserves packet order |
<!-- /only -->
<!-- only: frr -->
| Hash-threshold | The hash space is cut into one region per next hop, and a packet follows its region | How 5-tuple hashing preserves packet order |
| Hash policy | The Linux setting that chooses which fields are hashed: addresses only, or the 5-tuple | How 5-tuple hashing preserves packet order |
| Hash seed | A number mixed into the hash calculation; Linux picks a random secret at boot | How 5-tuple hashing preserves packet order |
<!-- /only -->
| Hash polarization | Switches in a row make identical choices, so the same flows crowd onto the same links | How 5-tuple hashing preserves packet order |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check dc-leaf-spine-underlay-ecmp-multipath-relax
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check dc-leaf-spine-underlay-ecmp-multipath-relax-frr
```
<!-- /only -->

## Security lens

- Because ECMP hashes flows by 5-tuple, a host that can learn or probe the hash may choose source ports that deliberately collide onto a single spine uplink. One link saturates while the other stays empty. This is a hash-collision attack, not the same thing as hash polarization, which is an accident of design.
<!-- only: srl -->
- With `allow-multiple-as` enabled, a rogue peer advertising an equal-length `AS_PATH` from another ASN can join the ECMP group and siphon half the traffic silently without replacing the legitimate path. A shorter path is worse but louder: it wins outright and takes all the traffic ([RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2)).
- Notice it: `show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24` shows an unexpected next-hop interface, or `info from state interface ethernet-1/1 statistics out-unicast-packets` grows far faster than the same counter on `ethernet-1/2`.
- Stop it: set a different `hash-seed` on each switch (it reads `0` on every leaf in this lab), and restrict which peers and ASNs can advertise prefixes with strict import policies.
<!-- /only -->
<!-- only: frr -->
- With multipath relax enabled, a rogue peer advertising an equal-length `AS_PATH` from another ASN can join the ECMP group and siphon half the traffic silently without replacing the legitimate path.
- Notice it: `show ip route 192.168.2.0/24` shows an unexpected next hop, or `ip -s link show` shows severe imbalance between `eth1` and `eth2`.
- Stop it: use per-switch hash seeds on hardware switches, and restrict which peers and ASNs can advertise prefixes with strict import route-maps.
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. Suppose you ran a single 10 Mbit/s `iperf3` stream (`-P 1`) instead of four streams. Would its packets split 50/50 across `spine1` and `spine2`, or stick to one spine? Why?
2. Why does ECMP require Local Preference, Origin, and MED to tie even after `allow-multiple-as` relaxes the `AS_PATH` comparison?
3. `leaf2` hashes `h2`'s replies on its own, so a flow and its reply can cross different spines. Where in a real fabric would that asymmetry break something, and how would you design around it?
<!-- /only -->
<!-- only: frr -->
1. Suppose you ran a single 10 Mbit/s `iperf3` stream (`-P 1`) instead of eight streams. Would its packets split 50/50 across `spine1` and `spine2`, or stick to one spine? Why?
2. Why does ECMP require Local Preference, Origin, and MED to tie even after multipath relax relaxes the `AS_PATH` comparison?
3. With `fib_multipath_hash_policy = 0` (addresses only), what would the eight `iperf3` streams have done, and why might an operator still prefer an address-only hash for some traffic?
<!-- /only -->

## Reference

<!-- only: srl -->
- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938.html): [§6.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.1) paths are equal for ECMP if they tie up to step (e) of RFC 4271 §9.1.2.2, and with no IGP the next-hop cost is equal; [§6.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.2) BGP ECMP over multiple ASNs and multipath relax; [§3.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-3.2.2) one path from each spine to each server; [§5.2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1) example ASN scheme; [§7.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.4) hierarchical FIB and shared ECMP groups
- [RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2): decision steps (a)-(g), AS_SET counts as 1, router ID and peer address tie-breakers
- [RFC 5065](https://www.rfc-editor.org/rfc/rfc5065.html), Autonomous System Confederations for BGP: [§5.3](https://www.rfc-editor.org/rfc/rfc5065.html#section-5.3) confederation segments not counted in AS_PATH length
<!-- /only -->
<!-- only: frr -->
- [RFC 7938 §6.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.2): BGP ECMP over multiple ASNs and multipath relax. Also [§6.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.1) the fan-out ECMP needs; [§3.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-3.2.2) one path from each spine to each server; [§5.2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1) example ASN scheme; [§7.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.4) hierarchical FIB and shared ECMP groups
- [RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2): BGP's tie-breaking removes routes until one is left
<!-- /only -->
- [RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2): Multipath Issues in Unicast and Multicast Next-Hop Selection, why per-packet spreading causes trouble
- [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992.html), Analysis of an Equal-Cost Multi-Path Algorithm: [§2.2](https://www.rfc-editor.org/rfc/rfc2992.html#section-2.2) disruption, [§3](https://www.rfc-editor.org/rfc/rfc2992.html#section-3) modulo-N, hash-threshold and highest random weight compared
- [RFC 6437 §1](https://www.rfc-editor.org/rfc/rfc6437.html#section-1): IPv6 Flow Label Specification, load sharing as a goal of the flow label
- [RFC 6438 §1.1](https://www.rfc-editor.org/rfc/rfc6438.html#section-1.1): which header fields to hash on, and why ports are added
<!-- only: srl -->
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): VXLAN puts a hash of the inner headers into the outer UDP source port
- [Nokia SR Linux 25.10, Routing Protocols Guide, "BGP"](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html): `allow-multiple-as` and `ebgp maximum-paths` syntax, and in the multipath section the same-neighbor-AS rule and resilient hashing
- [SR Linux 25.10.1 data model, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): the same-neighbor-AS rule, separate eBGP and iBGP path limits, default route-table preference 170 for eBGP and iBGP routes
- [SR Linux 25.10.1 data model, srl_nokia-load-balancing.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-load-balancing.yang): hash fields, fragments, and the seed's default
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->
- [SR Linux 25.10.3 Yet Another Next Generation (YANG) model, srl_nokia-bgp.yang](https://raw.githubusercontent.com/nokia/srlinux-yang-models/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): `multipath allow-multiple-as` default
<!-- only: srl -->
- [FRR documentation, BGP route selection](https://docs.frrouting.org/en/latest/bgp.html): the multi-path check, same-neighbor-AS rule without `bgp bestpath as-path multipath-relax`
- [FRR 10.4 source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `datacenter` profile defaults (no multipath-relax entry)
- [Linux 6.8 net/ipv4/inet_hashtables.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/inet_hashtables.c): `__inet_hash_connect` tries ephemeral ports of one parity first
- Live output from this lab (SR Linux 25.10, h1 Linux 6.8, iperf 3.17.1): multipath and load-balancing defaults, the strict-mode route table and `u*>`/`*>` summary, the next-hop-group, uplink counters for the UDP test, TCP's even ports, and the ping
<!-- /only -->
