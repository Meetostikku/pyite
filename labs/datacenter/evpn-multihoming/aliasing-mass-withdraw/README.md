# Aliasing and mass withdraw on the remote leaf

## Introduction

**Multihoming in brief.** A dual-homed server bundles one cable to each of two leaves. The leaves
share an Ethernet Segment, announce it in Ethernet Virtual Private Network (EVPN) routes, and elect one of them to forward broadcasts.
The first lab of this series, `dc-evpn-multihoming-mc-lag-no-peer-link`, tells where the idea came
from.

**The problem: one leaf knows, both can reach.** The server's bundle sends each frame on one cable,
so often only one leaf learns the server's address and advertises it. A remote leaf would then send
everything to that leaf alone. And when a cable to the server fails, every address behind it has to
move to the other leaf at once.

**Where it came from.** EVPN answered both in its first
specification. Aliasing lets a remote leaf use every leaf of the segment, and mass withdraw moves
every address on a failed link with one route
([Request for Comments (RFC) 7432 §8.4 and §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2)).
The requirement behind mass withdraw is older: recovery time must not grow with the number of
Media Access Control (MAC) addresses learned, because virtualization was driving that number up
([RFC 7209 §8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8)).

**Where this lab fits.** This is the last of four labs in the EVPN multihoming series of the data
center module. You look at how `leaf3` spreads traffic over both leaves, then pull a cable and
watch one route move the server. After it, the border leaf series, starting with
`dc-border-leaf-vrf-lite-handoff`, takes tenant traffic out of the fabric.

## Before you start

<!-- only: srl -->
- `dc-evpn-multihoming-df-election`: preference-based Designated Forwarder (DF) election on `es-h1`. You should know what the Designated Forwarder does, because this lab is about the traffic it does *not* control: unicast.
<!-- /only -->
<!-- only: frr -->
- `dc-evpn-multihoming-df-election-frr`: preference-based Designated Forwarder (DF) election on the segment. You should know what the Designated Forwarder does, because this lab is about the traffic it does *not* control: unicast.
<!-- /only -->
- From the lab before that one: the two kinds of Route Type 1, per segment (per-ES) and per tenant network (per-EVI).

## Scenario

<!-- only: srl -->
`leaf1` and `leaf2` now run All-Active Ethernet Virtual Private Network (EVPN) multihoming with preference-based DF election. `leaf3` has received Route Type 1 Ethernet Auto-Discovery (A-D) updates from both leaves. Yet `leaf3` still sends all `h2 → h1` traffic to a single leaf, because EVPN aliasing is off by default (`ecmp 1`). In this lab you enable aliasing on `leaf3`, then see how **mass withdraw** protects against an access-link failure.
<!-- /only -->
<!-- only: frr -->
`leaf1` and `leaf2` now run all-active Ethernet Virtual Private Network (EVPN) multihoming with preference-based DF election. `leaf3` has received Route Type 1 Ethernet Auto-Discovery (A-D) updates from both leaves. In this lab you look at how `leaf3` spreads `h2 → h1` traffic over both leaves (**aliasing**). Then you pull `leaf1`'s link to `h1` and watch **mass withdraw** move every Media Access Control (MAC) address on the segment to `leaf2` with one route.
<!-- /only -->

| Node | Role | VXLAN Tunnel Endpoint (VTEP) address | Forwarding target for `h1` |
|------|------|--------------|----------------------------|
<!-- only: srl -->
| `leaf3` | Remote Leaf (`h2`) | `10.255.0.13` | `esi:00:11:11:11:11:11:11:11:11:01` (`ecmp 2`) |
| `leaf1`, `leaf2` | Multihomed Leaves (`h1`) | `10.255.0.11`, `.12` | Both advertise Type 1 A-D for `es-h1` |
<!-- /only -->
<!-- only: frr -->
| `leaf3` | Remote Leaf (`h2`) | `10.255.0.13` | The segment's kernel nexthop group: `10.255.0.11` and `10.255.0.12` |
| `leaf1`, `leaf2` | Multihomed Leaves (`h1`) | `10.255.0.11`, `.12` | Both advertise Type 1 A-D for Ethernet Segment Identifier (ESI) `...:01` |
<!-- /only -->

## Concepts for this lab

This lab completes the picture at the remote leaf, `leaf3`, with **aliasing** and **mass withdraw**. (`dc-reading-evpn-multihoming` covers the full architecture.)

<!-- only: srl -->
### How Aliasing load-balances toward an Ethernet Segment
<!-- /only -->
<!-- only: frr -->
### How aliasing load-balances toward an Ethernet Segment
<!-- /only -->

<!-- only: srl -->
**The problem.** When `h1` sends an Address Resolution Protocol (ARP) request, `bond0` hashes that single frame onto *one* link, say `eth1` to `leaf1`. `leaf1` learns `h1`'s Media Access Control (MAC) address and advertises a Route Type 2: `MAC = h1`, Ethernet Segment Identifier (`ESI`) `00:11:...01`, next hop `10.255.0.11`. `leaf2` may not have seen a single frame from `h1` yet. So only one leaf has told the fabric about `h1`, although both can reach it.
<!-- /only -->
<!-- only: frr -->
**The problem.** When `h1` sends an Address Resolution Protocol (ARP) request, `bond0` hashes that single frame onto *one* link, say `eth1` to `leaf1`. `leaf1` learns `h1`'s MAC address and advertises a Route Type 2: `MAC = h1`, ESI `00:11:...01`, next hop `10.255.0.11`. `leaf2` may not have seen a single frame from `h1`. So only one leaf has learned `h1`, although both can reach it.
<!-- /only -->

<!-- only: srl -->
`leaf2` is fine: it receives `leaf1`'s Route Type 2 too. The route's ESI matches `leaf2`'s own local `es-h1`, so `leaf2` points `h1`'s MAC locally out `lag1.0` rather than over Virtual Extensible LAN (VXLAN). Return traffic that arrives at `leaf2` goes straight down to `h1`.
<!-- /only -->
<!-- only: frr -->
`leaf2` is fine: it receives `leaf1`'s Route Type 2 too. The route's ESI matches `leaf2`'s own local segment, so `leaf2` programs `h1`'s MAC locally out of `bond1` rather than over Virtual Extensible LAN (VXLAN). Return traffic that arrives at `leaf2` goes straight down to `h1`.

**FRR goes one step further.** An FRR leaf also repeats what it hears from the other leaf on its segment. leaf2 advertises the MAC itself, marked as a proxy, although it hasn't seen the host. So on leaf3 you can see a Type 2 route from both leaves.

The FRR guide gives upgrades as the reason. If leaf1 goes away, leaf2 keeps advertising the host for a hold time, while it tries to reach the host itself ([FRR Border Gateway Protocol (BGP) guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming), [source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mac.c), read, not run). The standard doesn't depend on this, and aliasing has to work without it.
<!-- /only -->

**The fix on the remote leaf.** On `leaf3`, **aliasing** (Request for Comments (RFC) 7432 §8.4) resolves the MAC in two stages:

<!-- only: srl -->
1. `h1`'s Route Type 2 carries a non-zero ESI, `00:11:...01`. So `leaf3` points `h1`'s MAC at the ESI rather than at `10.255.0.11` alone.
2. `leaf3` resolves the ESI to every VTEP that advertises a valid **Route Type 1 A-D per-EVI** route for `tenant-a` (one per EVPN Instance (EVI)): `10.255.0.11` and `10.255.0.12`. That builds a two-VTEP Equal-Cost Multi-Path (ECMP) group, even though `leaf2` never advertised `h1`'s MAC.

On SR Linux, aliasing defaults to `ecmp 1` (off) and switches on when you set `ecmp 2`.
<!-- /only -->
<!-- only: frr -->
1. `h1`'s Route Type 2 carries a non-zero ESI. So `leaf3` points `h1`'s MAC at the *segment* rather than at `10.255.0.11` alone.
2. `leaf3` resolves the segment to every VTEP that advertises a valid **Route Type 1 A-D per-EVI** route for the VXLAN Network Identifier (VNI) (one per EVPN Instance (EVI)): `10.255.0.11` and `10.255.0.12`. That builds a two-VTEP Equal-Cost Multi-Path (ECMP) group, and it would do so even if `leaf2` had never advertised `h1`'s MAC.
<!-- /only -->

**Why let leaf2 speak for the segment?** The requirements for EVPN said that traffic toward a server must be able to use all its links, however many leaves they end on ([RFC 7209 §4.1](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.1)). A leaf can only advertise addresses it has learned, and which leaf learns them is up to the server's hash. Aliasing separates the two questions.

The Type 2 route says which segment a MAC is behind. The Type 1 routes say who can reach that segment, even a leaf that has learned nothing there ([RFC 7432 §8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4)).

**What it asks in return.** The remote leaf now sends traffic to a leaf that may never have seen the host. It has to trust the Type 1 routes, so a stale one would mean lost packets. That is why RFC 7432 wants two kinds of Type 1 route before a leaf may be used, as the fold below explains. The remote leaf also needs hardware or a kernel that can point one MAC at a group of leaves.

<!-- only: srl -->
```show
title: Aliasing resolves h1's MAC in two stages
text: Simulated. leaf3's view of h1 before and after ecmp 2.
tables:
  "leaf3: h1's MAC":
    columns: [stage, result]
    rows: []
simulate:
  - caption: h1's ARP hashed onto eth1, so only leaf1 advertised h1's MAC, Type 2 with ESI 00:11:...01, next hop 10.255.0.11.
    send: [{path: [leaf1, spine1, leaf3], label: "type 2 · h1 · ESI ...:01", color: "#1c7ed6"}]
  - caption: Stage one. The ESI is non-zero, so leaf3 points the MAC at the Ethernet Segment rather than at leaf1 alone.
    tables: {"leaf3: h1's MAC": {set: [[MAC, "esi:00:11:...01"]]}}
  - caption: Stage two. Both leaves sent Type 1 per-EVI routes for the ESI, so the segment resolves to 10.255.0.11 and 10.255.0.12. With ecmp 1 leaf3 would use only one; with ecmp 2 it installs both.
    tables: {"leaf3: h1's MAC": {set: [[ESI, "10.255.0.11 + 10.255.0.12"]]}}
  - caption: h2's flows toward h1 now hash across both VTEPs, and each one's outer UDP source port also spreads it across the spines.
    send:
      - {path: [h2, leaf3, spine1, leaf1, h1], label: "flow A", color: "#e8590c"}
      - {path: [h2, leaf3, spine2, leaf2, h1], label: "flow B", color: "#c2255c", at: 0.3}
```
<!-- /only -->
<!-- only: frr -->
### Aliasing in FRR: a kernel nexthop group
<!-- /only -->

<!-- only: srl -->
### How Mass Withdraw speeds up access-link failover
<!-- /only -->
<!-- only: frr -->
FRRouting (FRR) does aliasing by default; there is nothing to switch on (SR Linux needs `ecmp 2` on the remote leaf). It is made of Linux **nexthop objects**. Zebra creates the nexthops and the group:
<!-- /only -->

<!-- only: srl -->
**The problem.** Say `leaf1–h1` fails, and behind `h1` sit thousands of virtual machines. Withdrawing each Route Type 2 MAC one by one takes time that grows with the number of MACs. It also depends on the router's processor and on how many withdrawals fit in each Border Gateway Protocol (BGP) update. Until every withdrawal arrives, `leaf3` keeps sending some traffic to `leaf1` and blackholes it.
<!-- /only -->
<!-- only: frr -->
- one nexthop per remote VTEP (`id 268435458 via 10.255.0.11 ... fdb`),
- one **group** per Ethernet Segment holding the segment's VTEPs (`id 536870913 group 268435458/268435459 fdb`),
- and the VXLAN forwarding entry for each MAC behind the segment points at the group (`aa:c1:ab:eb:d4:8b nhid 536870913`), not at one VTEP.
<!-- /only -->

<!-- only: srl -->
**The fix.** With **mass withdraw** (RFC 7432 §8.2), when `lag1` goes down, `leaf1` withdraws its **Route Type 1 A-D per-ES** route (`Tag-ID = 0xFFFFFFFF`) for `es-h1`. In this lab that is a single route. As soon as `leaf3` receives that one BGP withdrawal, it removes `10.255.0.11` from the `es-h1` ECMP next-hop group.
<!-- /only -->
<!-- only: frr -->
The kernel hashes each flow onto one member of the group, so different flows from `h2` reach `h1` through different leaves. The last piece has a twist in this lab: the kernel refuses the forwarding entry in the form that zebra sends it, so the helper in PYITE's FRR image, which you met in lab 2, installs it.
<!-- /only -->

<!-- only: srl -->
That is one update to the Forwarding Information Base (FIB), the table that packets are forwarded by. It shifts every MAC behind `es-h1` onto `leaf2` at once, even before the individual Route Type 2 withdrawals finish arriving.
<!-- /only -->
<!-- only: frr -->
**Why a group, and not a list of leaves in every MAC entry?** Because the group is shared. A thousand MACs behind the segment are a thousand entries that all hold the same group number. When a leaf drops out, zebra changes the group and touches none of the entries. FRR's guide lists these groups among the features made for fast failover ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)). FRR 10.4 puts at most 10 leaves into one ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/lib/prefix.h), read, not run).
<!-- /only -->

<!-- only: srl -->
**Is it always one route?** One per segment is the simple case. The per-ES route carries the Route Targets of all the EVIs on the segment, and they may not all fit. So RFC 7432 lets a leaf send a set of per-ES routes, and a failure withdraws the whole set ([RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2)). SR Linux sends one per MAC-VRF, that is, one per tenant network ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). This lab has one tenant.
<!-- /only -->
<!-- only: frr -->
```show
title: h1's MAC points at a nexthop group, not a VTEP
text: Simulated. How zebra on leaf3 builds aliasing from Linux nexthop objects.
tables:
  "leaf3: kernel nexthops":
    columns: [id, what]
    rows: []
simulate:
  - caption: Only leaf1 has seen h1's frames. It advertises h1's MAC with the segment's ESI (leaf2 then repeats it as a proxy, not shown).
    send:
      - path: [leaf1, spine1, leaf3]
        label: "type 2 · h1"
        color: "#1c7ed6"
        pdu: {proto: EVPN Type 2 (MAC/IP), ESI: "00:11:...:01", MAC: h1, VNI: 10010, Next hop: 10.255.0.11}
        tag: [ESI, Next hop]
  - caption: Both leaves sent Type 1 per-EVI routes for the ESI. zebra makes one nexthop per VTEP and one group for the segment.
    send:
      - path: [leaf2, spine2, leaf3]
        label: "type 1 per-EVI"
        color: "#2b8a3e"
        pdu: {proto: EVPN Type 1 (A-D per-EVI), ESI: "00:11:...:01", Eth tag: 0, VNI: 10010, Next hop: 10.255.0.12}
        tag: [ESI, Next hop]
    tables: {"leaf3: kernel nexthops": {set: [["268435458", via 10.255.0.11], ["268435459", via 10.255.0.12], ["536870913", "group 268435458/268435459"]]}}
  - caption: The VXLAN forwarding entry for h1's MAC names nhid 536870913, the group. The kernel hashes each of h2's flows onto one member.
    send:
      - {path: [h2, leaf3, spine1, leaf1, h1], label: "flow A", color: "#e8590c"}
      - {path: [h2, leaf3, spine2, leaf2, h1], label: "flow B", color: "#c2255c", at: 0.3}
```

### How mass withdraw achieves fast access-link failover

**The problem.** Say `leaf1–h1` fails, and behind `h1` sit thousands of virtual machines. Withdrawing each Route Type 2 MAC one by one takes time that grows with the number of MACs. It also depends on the router's processor and on how many withdrawals fit in each BGP update. Until every withdrawal arrives, `leaf3` keeps sending some traffic to `leaf1` and blackholes it.

**The fix.** With **mass withdraw** (RFC 7432 §8.2), when `bond1` on `leaf1` goes down, `leaf1` withdraws its **Route Type 1 A-D per-ES** route (Ethernet Tag `4294967295`) for the segment. In this lab that is a single route. As soon as `leaf3` receives that one BGP withdrawal, zebra removes `10.255.0.11` from the segment's nexthop group.

That one kernel update moves every MAC behind the segment onto `leaf2` at once, before any per-MAC Route Type 2 change arrives. In this lab the Type 2 route for `h1` does not change at all: it still names the segment, and the segment now has one member.

**Is it always one route?** One per segment is the simple case. The per-ES route carries the Route Targets of all the EVIs on the segment, and they may not all fit. So RFC 7432 lets a leaf send a set of per-ES routes, and a failure withdraws the whole set ([RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2)). FRR puts up to 128 EVIs into one route by default, and the limit can be changed ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming), [source](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn_mh.h), read, not run). This lab has one EVI.
<!-- /only -->

The number grows with the tenants on the link, not with the MAC addresses behind it, and that is the point: EVPN's requirements asked for a recovery time that doesn't depend on the number of MACs ([RFC 7209 §8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8)).

**What happens to the old Type 2 routes?** They can stay for a while. RFC 7432 has the remote leaf treat the failed leaf's MAC routes for that segment as withdrawn as soon as the Type 1 route goes. The failed leaf withdraws the real ones later, when the MAC entries age out ([RFC 7432 §17.3](https://www.rfc-editor.org/rfc/rfc7432.html#section-17.3)).

**What it can't speed up.** Mass withdraw needs a working leaf that sends the withdrawal. If the whole leaf dies, RFC 7432 describes a remote leaf finding out from the failure of that leaf's BGP session ([RFC 7432 §17.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-17.2)).

<!-- only: srl -->
```show
title: Mass withdraw, step by step
text: Simulated. The optional drill, leaf1:e1-3 taken down while h2 pings h1.
tables:
  "leaf3: es-h1 next hops":
    columns: [VTEP]
    rows:
      - [10.255.0.11]
      - [10.255.0.12]
simulate:
  - caption: leaf1's access port to h1 goes down, and lag1 with it.
    links: {leaf1:e1-3: down}
  - caption: leaf1 withdraws one route, its Type 1 A-D per-ES for es-h1, Tag-ID 0xFFFFFFFF.
    send: [{path: [leaf1, spine1, leaf3], label: "WITHDRAW type 1 per-ES", color: "#c92a2a"}]
  - caption: leaf3 removes 10.255.0.11 from the segment's group in one FIB update. Every MAC behind es-h1 now goes to leaf2, however many there are.
    tables: {"leaf3: es-h1 next hops": {del: [10.255.0.11]}}
    send: [{path: [h2, leaf3, spine2, leaf2, h1], label: "echo request", color: "#e8590c"}]
  - caption: The per-MAC Type 2 withdrawals from leaf1 arrive later. By then traffic has already moved.
    send: [{path: [leaf1, spine1, leaf3], label: "WITHDRAW type 2 · h1", color: "#c92a2a"}]
```

**Two levels of spreading.** In the data plane, aliasing works hand in hand with underlay ECMP. When `h2` sends four parallel flows toward `h1`, `leaf3` hashes each flow onto one VTEP of its two-VTEP aliasing group (`10.255.0.11` or `10.255.0.12`). Then each VXLAN packet's outer User Datagram Protocol (UDP) source port spreads the traffic across both spines. Whether the four flows really split depends on what differs between them. In this lab that turned out to matter (see "Four flows, one leaf" below).
<!-- /only -->
<!-- only: frr -->
**Two levels of spreading.** In the data plane, aliasing works with underlay ECMP. When `h2` opens eight parallel `iperf3` Transmission Control Protocol (TCP) streams toward `h1`, `leaf3` hashes each flow onto one of the two VTEPs in the group. Then each VXLAN packet's outer User Datagram Protocol (UDP) source port spreads the traffic across both spines too.
<!-- /only -->

**Why per flow?** The lesson's own reasoning: spreading single packets would balance better, but packets of one flow could then overtake each other. EVPN's requirements say the only demand on a server's choice of link is that the frames of a flow stay in order ([RFC 7209 §4.1](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.1)). The price is an uneven split when there are few flows, or when one of them is very large.

<details class="deeper"><summary>Going deeper: which routes build the aliasing set, and how flows are spread</summary>

The remote leaf needs two kinds of proof before it sends a leaf traffic for a segment: that the leaf is on the segment for this VXLAN Network Identifier (VNI), and that the leaf's link to the segment is up. The two Type 1 flavors give exactly those two proofs.

- **Per-EVI route.** "I reach this segment in this EVI, with this VNI." It builds the per-VNI list of VTEPs used for aliasing (RFC 7432 §8.4) and, in single-active mode, for the backup path.
- **Per-ES route.** "My link to this segment is up." RFC 7432 §8.4 lets the remote leaf use a per-EVI route for forwarding only once the matching per-ES route has arrived, and §8.2 has it update or drop the MACs on the segment when the per-ES route is withdrawn, so the VTEP leaves the list of every VNI that the withdrawn routes covered, however many MACs there are. That is mass withdraw.

So the aliasing set for `h1`'s MAC is: the VTEPs with a per-EVI route for this VNI and segment, minus any whose per-ES route has gone. The Type 2 route only says which segment the MAC is behind; it does not limit which VTEPs may be used.

<!-- only: srl -->
**Spreading flows.** The remote leaf picks a VTEP per flow, not per packet (in the FRR version you can see the kernel nexthop group doing this), so one Transmission Control Protocol (TCP) stream stays on one leaf and never arrives out of order.
<!-- /only -->
<!-- only: frr -->
**Spreading flows.** The remote leaf picks a VTEP per flow, not per packet (here you can see the kernel nexthop group doing this), so one TCP stream stays on one leaf and never arrives out of order.
<!-- /only -->

<!-- only: srl -->
It then builds the outer header. RFC 7348 §5 recommends that the outer UDP source port be a hash of the inner packet's headers, in the range 49152–65535, so each flow also gets its own path through the spines. Four `iperf3` streams are four flows: with two VTEPs and a good hash, about two go to each leaf, but with so few flows an uneven split such as 3:1 is normal, and 4:0 happens when the flows differ only in fields that hash alike, as "Four flows, one leaf" below shows.
<!-- /only -->
<!-- only: frr -->
It then builds the outer header. RFC 7348 §5 recommends that the outer UDP source port be a hash of the inner packet's headers, in the range 49152–65535, so each flow also gets its own path through the spines. Eight `iperf3` streams are eight flows: with two VTEPs and a good hash, about four go to each leaf, but with so few flows an uneven split such as 5:3 is normal.

**What FRR's kernel hashes.** The VXLAN driver picks the member of the nexthop group with the packet's flow hash, `skb_get_hash(skb)` (`vxlan_xmit_nh` in `drivers/net/vxlan/vxlan_core.c`). If the packet carries no hash yet, the kernel computes one from the inner addresses and ports, keyed with a secret chosen at random once per boot (`__skb_get_hash` and `hashrnd` in `net/core/flow_dissector.c`).

If it already carries one, that one is used, and a packet from a local socket carries the socket's own random number (`sk_set_txhash` in `include/net/sock.h`). In this lab `h2` is a container on the same kernel as `leaf3`, joined by a virtual Ethernet (veth) pair, so each stream's VTEP is decided by its socket's random number, not by its ports.
<!-- /only -->

**What still converges per MAC.** Mass withdraw fixes known unicast. When the last link to a segment fails on every leaf, or a MAC really moves, the per-MAC Type 2 routes still have to be withdrawn or updated one by one. Broadcast is handled separately by the DF election, which reruns when the failed leaf withdraws its Type 4 route.

</details>

<!-- only: srl -->
### Reading the `show` output in this lab
<!-- /only -->
<!-- only: frr -->
### Reading the output in this lab
<!-- /only -->

<!-- only: srl -->
In `show network-instance tenant-a bridge-table mac-table all` on `leaf3`:
<!-- /only -->
<!-- only: frr -->
`show evpn mac vni 10010` on `leaf3`:
<!-- /only -->

| Column | Single-homed MAC (`h2`) | Multihomed aliased MAC (`h1`) |
|---|---|---|
<!-- only: srl -->
| `Destination` | `ethernet-1/3.0` | `vxlan-interface:vxlan1.10 esi:00:11:11:11:11:11:11:11:11:01` |
| `Type` | `learnt` (local port) | `evpn` (resolves via ESI ECMP group across both `10.255.0.11` and `10.255.0.12`) |
| `Aging` | `240` (local timer) | `N/A` (BGP-controlled) |
<!-- /only -->
<!-- only: frr -->
| `Type` | `local` | `remote` |
| `Intf/Remote ES/VTEP` | `eth3` | `00:11:11:11:11:11:11:11:11:01`: the segment, not a VTEP |
<!-- /only -->

<!-- only: srl -->
Seeing `esi:00:11:...01` instead of a single `vtep:10.255.0.11` shows that `leaf3` points the MAC at the Ethernet Segment. It is not yet proof of aliasing: the MAC table shows the ESI with `ecmp 1` too. How many VTEPs stand behind the ESI is in the unicast destinations table, below.
<!-- /only -->
<!-- only: frr -->
`show evpn es detail` on `leaf3` lists the segment's `VTEPs` and its `Nexthop group`; `ip nexthop show` shows the same group in the kernel. Seeing the ESI instead of a single VTEP address shows that `leaf3` points the MAC at the segment. The proof of aliasing is the group: it has to list two VTEPs. After Task 1 the entry still shows the ESI, but the group has only one member left.
<!-- /only -->

## Why a remote leaf needs aliasing to use both VTEPs

<!-- only: srl -->
Once `ecmp 2` is enabled on `leaf3`, it spreads `h2 → h1` flows across both `leaf1` and `leaf2` at the same time:
<!-- /only -->
<!-- only: frr -->
`leaf3` already spreads `h2 → h1` flows across both `leaf1` and `leaf2`:
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart LR
  H2["h2"] --> L3["leaf3 (ecmp 2)"]
  L3 -->|"VXLAN to 10.255.0.11"| L1["leaf1 (es-h1)"]
  L3 -->|"VXLAN to 10.255.0.12"| L2["leaf2 (es-h1)"]
  L1 --> H1["h1 (bond0)"]
  L2 --> H1
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  H2["h2"] --> L3["leaf3 (ES nexthop group)"]
  L3 -->|"VXLAN to 10.255.0.11"| L1["leaf1 (ESI ...:01)"]
  L3 -->|"VXLAN to 10.255.0.12"| L2["leaf2 (ESI ...:01)"]
  L1 --> H1["h1 (bond0)"]
  L2 --> H1
```
<!-- /only -->

<!-- only: srl -->
**Predict.** Once you set `ecmp 2` on `leaf3`, what happens if you pull the `leaf1–h1` cable (`labctl link dc-evpn-multihoming leaf1:e1-3 down`)? Which single EVPN route does `leaf1` withdraw to shift all `es-h1` traffic to `leaf2`?
<!-- /only -->
<!-- only: frr -->
See it on `leaf3`, first in FRR:

```on:leaf3
show evpn mac vni 10010
show evpn es detail
```

```vendors
eos:
  cmd: |
    show bgp evpn route-type auto-discovery
    show mac address-table dynamic
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
sros:
  cmd: show router bgp routes evpn auto-disc
  doc: https://documentation.nokia.com/sr/26-7/7750-sr/books/services-configuration-reference/show-commands.html
```

```text
MAC               Type   Flags Intf/Remote ES/VTEP            VLAN  Seq #'s
aa:c1:ab:53:f3:4e local        eth3                                 0/0
aa:c1:ab:eb:d4:8b remote       00:11:11:11:11:11:11:11:11:01        5/4

ESI: 00:11:11:11:11:11:11:11:11:01
 Type: Remote
 Interface: -
 Ready for BGP: no
 VNI Count: 0
 MAC Count: 2
 DF preference: 0
 Nexthop group: 536870913
 VTEPs:
     10.255.0.11 nh: 268435458
     10.255.0.12 nh: 268435459
```

Then in the kernel:

```bash on:leaf3
bridge fdb show dev vxlan10010 | grep nhid
ip nexthop show
```

```text
aa:c1:ab:eb:d4:8b nhid 536870913 self extern_learn static
id 23 via 10.0.6.1 dev eth2 scope link proto zebra
id 25 via 10.0.5.1 dev eth1 scope link proto zebra
id 29 group 23/25 proto zebra
id 268435458 via 10.255.0.11 scope link fdb
id 268435459 via 10.255.0.12 scope link fdb
id 536870913 group 268435458/268435459 fdb
```

Ids `23`, `25` and `29` are the underlay: the two spines and their ECMP group for the routes to the other loopbacks. The `fdb` ones are the overlay: one per remote VTEP, and the segment's group of both. Run **Multi-flow aliasing test h2 → h1 (8 flows, 5 s)** from **Tests** to send eight flows through it. While it runs, watch which VTEP each flow is sent to:

```bash on:leaf3
tcpdump -ni any -c 20 "udp port 4789"
```

```text
18:01:42.343295 eth2  Out IP 10.255.0.13.57148 > 10.255.0.11.4789: VXLAN, flags [I] (0x08), vni 10010
IP 192.168.10.20.50510 > 192.168.10.10.5201: Flags [.], seq 4182148733:4182150181, ack 3055186896, win 444, options [nop,nop,TS val 3005702692 ecr 27265606], length 1448
```

Each packet prints twice: the outer header (`leaf3`'s loopback `10.255.0.13` to a VTEP, UDP port `4789`, VNI `10010`), then the inner TCP segment. The inner source port names the stream; the outer destination names the leaf it went to.

In one run, for example, ports `51624`, `51630`, `51644` and `51664` went to `10.255.0.11` and `51610`, `51648`, `51674` and `51682` to `10.255.0.12` (a ninth port, with a handful of packets, is `iperf3`'s control connection). Within a run every packet of a stream went to the same VTEP; between runs the pattern changed.

Counters tell the same story without a capture. Each stream is about 2,190 packets. So the packets that `leaf1`'s and `leaf2`'s links to `h1` (`eth3` on each) send during a run count the streams that went through each leaf. We ran the test twenty times:

| Streams via `leaf1` : `leaf2` | Runs (of 20) | Example counters |
|---|---|---|
| 4 : 4 | 3 | `+8775` / `+8762` |
| 5 : 3 or 3 : 5 | 11 | `+10966` / `+6573` |
| 6 : 2 or 2 : 6 | 4 | `+13139` / `+4400` |
| 7 : 1 or 1 : 7 | 2 | `+15352` / `+2195` |
| 8 : 0 or 0 : 8 | 0 | |

Both leaves carried traffic in every run. That is eight coin tosses: all eight streams pick the same leaf only 2 times in 256 (with four streams it was 2 times in 16, which is why this test runs eight). If a run ever shows one link at about zero, run the test again; the group itself, two members in `ip nexthop show`, is the proof that `leaf3` can use both.

**Not the SR Linux problem.** On the SR Linux version of this lab, the four TCP streams' ephemeral source ports were all even, and SR Linux's hash sent every one of them to the same VTEP, so its test now uses UDP on fixed ports. That fix doesn't apply here: the kernel doesn't look at the ports when the packet already carries its socket's hash. The source ports in the runs above were all even too, and they still split.

**Predict.** If `leaf1`'s link to `h1` goes down, which single EVPN route does `leaf1` withdraw? What happens to `h1`'s MAC entry on `leaf3`: is it withdrawn, re-advertised, or left alone? What changes in `ip nexthop show` on `leaf3`?
<!-- /only -->

Once you have your answer, step through aliasing and the failover.

<!-- only: srl -->
```show
title: Aliasing ECMP and mass withdraw failover
text: Step through leaf3 hashing h2-to-h1 flows across both leaf1 and leaf2, then shifting all of them to leaf2 on one Type 1 per-ES withdrawal.
simplifies: Which flow lands on which leaf, and which spine each VXLAN packet crosses, are examples of the hash results.
simulate:
  - caption: With ecmp 2, leaf3 resolves h1's MAC to ESI es-h1 and then to both VTEPs that advertised Type 1 routes for it. Flow A hashes to leaf1, 10.255.0.11.
    send:
      - {path: [h2, leaf3, spine1, leaf1, h1], label: "Flow A via leaf1", color: "#e8590c", pdu: {proto: VXLAN + IPv4, Outer dst: 10.255.0.11, VNI: "10010", Inner: "192.168.10.20 > 192.168.10.10"}, tag: [Outer dst]}
  - caption: Flow B hashes to leaf2, 10.255.0.12. Both leaves deliver into h1's bond, so both links to h1 carry traffic.
    send:
      - {path: [h2, leaf3, spine2, leaf2, h1], label: "Flow B via leaf2", color: "#2b8a3e", pdu: {proto: VXLAN + IPv4, Outer dst: 10.255.0.12, VNI: "10010", Inner: "192.168.10.20 > 192.168.10.10"}, tag: [Outer dst]}
  - caption: The leaf1–h1 cable fails. leaf1 withdraws one route, its Type 1 per-ES route for es-h1, instead of one Type 2 route per MAC behind the segment.
    links: {leaf1:e1-3: down}
    send:
      - {path: [leaf1, spine1, leaf3], label: "WITHDRAW Type 1 per-ES", color: "#c92a2a", pdu: {proto: BGP UPDATE (EVPN), Withdrawn: Type 1 A-D per-ES, ESI: "00:11:...:11:01", Ethernet Tag: "0xFFFFFFFF"}, tag: [Withdrawn]}
  - caption: leaf3 removes 10.255.0.11 from the ESI's next-hop list at once, for every MAC on es-h1, and all flows to h1 now go to leaf2.
    send:
      - {path: [h2, leaf3, spine2, leaf2, h1], label: "All flows via leaf2", color: "#2b8a3e", pdu: {proto: VXLAN + IPv4, Outer dst: 10.255.0.12, VNI: "10010", Inner: "192.168.10.20 > 192.168.10.10"}, tag: [Outer dst]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Aliasing ECMP and mass withdraw failover
text: Step through leaf3 hashing h2-to-h1 flows across both leaf1 and leaf2, then shifting all of them to leaf2 on one Type 1 per-ES withdrawal.
simplifies: Which flow lands on which leaf, and which spine each VXLAN packet crosses, are examples of the hash results.
simulate:
  - caption: leaf3's kernel points h1's MAC at a nexthop group holding both VTEPs that advertised Type 1 routes for the segment. Flow A hashes to leaf1, 10.255.0.11.
    send:
      - {path: [h2, leaf3, spine1, leaf1, h1], label: "Flow A via leaf1", color: "#e8590c", pdu: {proto: VXLAN + IPv4, Outer dst: 10.255.0.11, VNI: "10010", Inner: "192.168.10.20 > 192.168.10.10"}, tag: [Outer dst]}
  - caption: Flow B hashes to leaf2, 10.255.0.12. Both leaves deliver into h1's bond, so both links to h1 carry traffic.
    send:
      - {path: [h2, leaf3, spine2, leaf2, h1], label: "Flow B via leaf2", color: "#2b8a3e", pdu: {proto: VXLAN + IPv4, Outer dst: 10.255.0.12, VNI: "10010", Inner: "192.168.10.20 > 192.168.10.10"}, tag: [Outer dst]}
  - caption: leaf1's link to h1 (eth3) fails. leaf1 withdraws one route, its Type 1 per-ES route for the segment, instead of one Type 2 route per MAC behind it.
    links: {leaf1:eth3: down}
    send:
      - {path: [leaf1, spine1, leaf3], label: "WITHDRAW Type 1 per-ES", color: "#c92a2a", pdu: {proto: BGP UPDATE (EVPN), Withdrawn: Type 1 A-D per-ES, ESI: "00:11:...:11:01", Ethernet Tag: "4294967295"}, tag: [Withdrawn]}
  - caption: zebra on leaf3 removes 10.255.0.11 from the segment's nexthop group, for every MAC on the segment at once, and all flows to h1 now go to leaf2.
    send:
      - {path: [h2, leaf3, spine2, leaf2, h1], label: "All flows via leaf2", color: "#2b8a3e", pdu: {proto: VXLAN + IPv4, Outer dst: 10.255.0.12, VNI: "10010", Inner: "192.168.10.20 > 192.168.10.10"}, tag: [Outer dst]}
```
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `leaf3`, enable EVPN aliasing by setting `ecmp 2` under `network-instance tenant-a protocols bgp-evpn bgp-instance 1`.
<!-- /only -->
<!-- only: frr -->
**Task 1.** Fail `leaf1`'s link to `h1`: take `eth3` down on `leaf1`. Start a ping from `h2` to `h1` first if you want to watch traffic carry on.
<!-- /only -->

<!-- only: srl -->
```on:leaf3
enter candidate
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 ecmp 2
commit now
```
<!-- /only -->
<!-- only: frr -->
```bash on:h2
ping -c 20 -W 1 192.168.10.10
```
<!-- /only -->

<!-- only: srl -->
Inspect `leaf3`'s MAC table and VTEP interfaces, then run **Multi-flow aliasing test h2 → h1 (4 flows, 5 s)** from **Tests**:
<!-- /only -->
<!-- only: frr -->
```bash on:leaf1
ip link set eth3 down
```
<!-- /only -->

<!-- only: srl -->
```on:leaf3
show network-instance tenant-a bridge-table mac-table all
show tunnel-interface vxlan1 vxlan-interface brief
```
<!-- /only -->
<!-- only: frr -->
Watch the result on `leaf3`:
<!-- /only -->

<!-- only: srl -->
```vendors
eos:
  cmd: |
    show bgp evpn route-type auto-discovery
    show mac address-table dynamic
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
sros:
  cmd: show router bgp routes evpn auto-disc
  doc: https://documentation.nokia.com/sr/26-7/7750-sr/books/services-configuration-reference/show-commands.html
```
<!-- /only -->
<!-- only: frr -->
```on:leaf3
show evpn es detail
show evpn mac vni 10010
show bgp l2vpn evpn route type ead
```
<!-- /only -->

<!-- only: srl -->
Notice `h1`'s MAC on `leaf3` resolves to **`esi:00:11:11:11:11:11:11:11:11:01`** instead of a single VTEP address:
<!-- /only -->
<!-- only: frr -->
```text
ESI: 00:11:11:11:11:11:11:11:11:01
 Type: Remote
 ...
 Nexthop group: 536870913
 VTEPs:
     10.255.0.12 nh: 268435459

MAC               Type   Flags Intf/Remote ES/VTEP            VLAN  Seq #'s
aa:c1:ab:53:f3:4e local        eth3                                 0/0
aa:c1:ab:eb:d4:8b remote       00:11:11:11:11:11:11:11:11:01        5/4

Route Distinguisher: 10.255.0.11:2
 *>  [1]:[0]:[00:11:11:11:11:11:11:11:11:01]:[32]:[0.0.0.0]:[0]
                    10.255.0.11              0    100      0 i
                    RT:65500:10010 ET:8
Route Distinguisher: 10.255.0.12:2
 *>  [1]:[0]:[00:11:11:11:11:11:11:11:11:01]:[32]:[0.0.0.0]:[0]
                    10.255.0.12              0    100      0 i
                    RT:65500:10010 ET:8
Route Distinguisher: 10.255.0.12:3
 *>  [1]:[4294967295]:[00:11:11:11:11:11:11:11:11:01]:[32]:[0.0.0.0]:[0]
                    10.255.0.12              0    100      0 i
                    RT:65500:10010 ET:8 ESI-label-Rt:AA

Displayed 3 prefixes (6 paths) (of requested type)
```
<!-- /only -->

<!-- only: srl -->
```text
| Address           | Destination                                             | Type   | Aging |
| AA:C1:AB:39:AE:98 | ethernet-1/3.0                                          | learnt | 240   |
| AA:C1:AB:3F:6C:4A | vxlan-interface:vxlan1.10                               | evpn   | N/A   |
|                   | esi:00:11:11:11:11:11:11:11:11:01                       |        |       |
```
<!-- /only -->
<!-- only: frr -->
```bash on:leaf3
ip nexthop show | grep fdb
```
<!-- /only -->

<!-- only: srl -->
It looked exactly like that before Task 1 as well. The difference is one level down, in the table of what each ESI destination resolves to:
<!-- /only -->
<!-- only: frr -->
```text
id 268435459 via 10.255.0.12 scope link fdb
id 536870913 group 268435459 fdb
```
<!-- /only -->

<!-- only: srl -->
```on:leaf3
show tunnel-interface vxlan1 vxlan-interface 10 bridge-table unicast-destinations destination
```
<!-- /only -->
<!-- only: frr -->
And on `h1`, the bond carries on with one link:
<!-- /only -->

<!-- only: srl -->
Before Task 1, with `ecmp 1`:
<!-- /only -->
<!-- only: frr -->
```bash on:h1
grep -A1 "Slave Interface" /proc/net/bonding/bond0
```
<!-- /only -->

<!-- only: srl -->
```text
|              ESI              | Destination-index |  Next-Hop  | VTEP Address | Egress VNI | NextHop Oper-State | Number MACs (Active/Failed) |
| 00:11:11:11:11:11:11:11:11:01 | 4413038333        | 4413038333 | 10.255.0.11  | 10010      | up                 | 1(1/0)                      |
```

After Task 1, with `ecmp 2`, the same destination has a second next hop:

```text
| 00:11:11:11:11:11:11:11:11:01 | 4413038333        | 4413038333 | 10.255.0.11  | 10010      | up                 | 1(1/0)                      |
|                               |                   | 4413038331 | 10.255.0.12  | 10010      | up                 |                             |
```

The routes behind it come from `show network-instance default protocols bgp routes evpn route-type 1 summary` on `leaf3`. There are four Type 1 routes, each received twice, once from each spine. Each leaf, `10.255.0.11` and `10.255.0.12`, sends a per-EVI route with `Tag-ID 0` and label `10010`, and a per-ES route with `Tag-ID 4294967295` (`0xFFFFFFFF`) and no label.

In this run `leaf3` also had a Type 2 route for `h1`'s MAC from *both* leaves, because `h1`'s bond had sent frames on both links. The lab only *may* leave one leaf silent; aliasing is what covers the case when it does.

**Four flows, one leaf.** We ran the Tests panel's original command, four TCP streams with `iperf3 -P 4`, and counted packets received on `h1`'s two bond members. `eth1` (from `leaf1`) gained 7 and `eth2` (from `leaf2`) 8,778: all four flows went to `leaf2`. Their source ports were `48814`, `48828`, `48832` and `48838`, all even. The Linux kernel picks ephemeral ports of one parity first when it connects (`__inet_hash_connect` in `net/ipv4/inet_hashtables.c`), and here every stream hashed to the same VTEP.

With fixed consecutive ports (`--cport 50001`, ports 50001 to 50004, UDP) the split was 4,326 to 4,339; TCP on ports 40001 to 40004 gave 4,400 to 4,383. The Tests panel now runs the UDP version. The lesson for a real network: a test with few flows proves aliasing only if the flows differ in the fields the hash uses.

**Optional mass-withdraw drill.** Start a ping from `h2` to `h1`. Take `leaf1:e1-3` down (`labctl link dc-evpn-multihoming leaf1:e1-3 down`). Watch `leaf1` withdraw its Route Type 1 routes for the segment (the A-D per-ES route is the mass withdraw) while `h2 → h1` moves to `leaf2`. Expect a short gap in the ping first, while the withdrawals reach `leaf3`. Then bring `leaf1:e1-3` back up before checking your work.

**What we measured.** `labctl link … down` sets `h1`'s end of the cable down. `leaf1` saw its own port and `lag1` go down in the same instant (`last-change` 17:30:56.18, `oper-down-reason no-active-links`). With `ping -i 0.2` from `h2`, 29 replies in a row were missing, about 6 seconds (31 in a later run). Then everything came back through `leaf2`. Captures on `leaf1`'s and `leaf3`'s spine links on a second run showed where the time went, counted from the moment of the link-down:

| When | What |
|---|---|
| +0 s | `leaf1`'s port and `lag1` go down |
| +3.5 s | `leaf1` sends `spine1` one 109-byte `UPDATE` with a single `MP_UNREACH_NLRI` for the EVPN family |
| +4.7 s | `spine2` reflects it to `leaf3` |
| +7.2 s | `spine1` reflects it to `leaf3` |

Decoded by hand, that `MP_UNREACH_NLRI` withdraws exactly three routes: `leaf1`'s Type 4 Ethernet Segment route, its Type 1 per-ES route (Ethernet Tag `0xFFFFFFFF`) and its Type 1 per-EVI route (Ethernet Tag `0`), all for ESI `00:11:11:11:11:11:11:11:11:01`. No Type 2 route is in it: `h1`'s MAC didn't need withdrawing to move the traffic. The unicast destinations table on `leaf3` dropped from two VTEPs to one between +5 and +6 seconds (between +6 and +8 seconds in a later run).

**Why seconds, if it is one route?** BGP doesn't always send a change at once. By default SR Linux spaces out the updates on each session by 5 seconds, and that applies to withdrawals too unless you turn on its rapid-withdrawal option, which sends a withdrawal at once when it removes the only route for a prefix; EVPN routes also have a separate rapid-update switch ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang)). This lab changes neither setting, and the withdrawal crosses two sessions: leaf to spine, then spine to leaf.

That fits the times in the table, but we didn't test the timer on its own. Mass withdraw removes the part of the delay that grows with the number of MACs. It doesn't make BGP itself any faster.

Afterwards `leaf1`'s own MAC table showed `h1`'s MAC as `evpn`, behind the same ESI: `leaf1` now reaches `h1` through `leaf2`.

```show
title: The withdraw reaching leaf3
text: Live. Keep this card active while you take leaf1:e1-3 down; the UPDATE carrying the mass withdraw arrives here a few seconds later, from spine1. KEEPALIVEs show in between.
live:
  link: leaf3:e1-1
  filter: tcp port 179
  label: BGP
  color: "#c92a2a"
```
<!-- /only -->
<!-- only: frr -->
```text
Slave Interface: eth1
MII Status: down
--
Slave Interface: eth2
MII Status: up
```
<!-- /only -->

### What happened

<!-- only: srl -->
Setting `ecmp 2` on `leaf3` switched on RFC 7432 aliasing. `h1`'s MAC entry on `leaf3` now resolves to the Ethernet Segment destination, backed by both `10.255.0.11` (`leaf1`) and `10.255.0.12` (`leaf2`) through their Route Type 1 per-EVI routes. When `leaf1`'s access port drops, `leaf1` withdraws its single Route Type 1 per-ES route (**mass withdraw**, RFC 7432 §8.2). That lets `leaf3` move every MAC on `es-h1` onto `leaf2` in one update, instead of withdrawing MACs one by one.
<!-- /only -->
<!-- only: frr -->
Before the failure, `leaf3` already aliased. `h1`'s MAC pointed at the Ethernet Segment, and the segment's kernel nexthop group held both `10.255.0.11` and `10.255.0.12`. When `leaf1`'s `eth3` went down, `bond1` on `leaf1` lost its only member. `leaf1` withdrew its one Route Type 1 per-ES route (`[1]:[4294967295]:...`, Route Distinguisher (RD) `10.255.0.11:3`). That single withdrawal made zebra on `leaf3` drop `10.255.0.11` from the group (**mass withdraw**, RFC 7432 §8.2).

`h1`'s MAC entry did not change at all: it still names the segment, so every MAC on the segment moved in that one update. `h1`'s bond lost `eth1` and kept sending on `eth2`, and `h2`'s ping carried on through `leaf2`.

```show
title: One withdrawal empties leaf1 from the group
text: Simulated. Task 1 takes eth3 down on leaf1 while h2 pings h1.
tables:
  "leaf3: group 536870913":
    columns: [member]
    rows:
      - [10.255.0.11]
      - [10.255.0.12]
  "leaf3: h1's MAC":
    columns: [points at]
    rows:
      - [nhid 536870913 (segment)]
simulate:
  - caption: eth3 goes down on leaf1, so bond1 loses its only member. h1's bond drops eth1 and keeps eth2.
    links: {leaf1:eth3: down}
  - caption: leaf1 withdraws one route, its Type 1 per-ES for the segment.
    send:
      - path: [leaf1, spine1, leaf3]
        label: "WITHDRAW type 1 per-ES"
        color: "#c92a2a"
        pdu: {proto: EVPN Type 1 (A-D per-ES), RD: "10.255.0.11:3", ESI: "00:11:...:01", Eth tag: 4294967295, Action: withdraw}
        tag: [Eth tag, Action]
  - caption: zebra on leaf3 removes 10.255.0.11 from the group. h1's MAC entry doesn't change at all, it still names the segment, so every MAC on the segment moves in this one update.
    tables: {"leaf3: group 536870913": {del: [10.255.0.11]}}
    send: [{path: [h2, leaf3, spine2, leaf2, h1], label: "echo request", color: "#e8590c"}]
```

Notice that `leaf1`'s per-EVI route (`10.255.0.11:2`) is still there. FRR treats the per-ES route as the segment's liveness signal: without it, a VTEP's per-EVI route no longer counts for aliasing. RFC 7432 asks for the per-EVI route to be withdrawn when an Ethernet tag is decommissioned on the segment, such as when the tenant's network is removed from it ([RFC 7432 §17.3](https://www.rfc-editor.org/rfc/rfc7432.html#section-17.3)).

> **Restore it (optional).** `ip link set eth3 up` on `leaf1` brings the link back. Within a few seconds `bond1` and the Link Aggregation Control Protocol (LACP) recover, `leaf1` re-advertises its per-ES route, and `ip nexthop show` on `leaf3` lists both VTEPs in the group again. The **Checks** panel expects the failed state, so run it first.
<!-- /only -->

The route that does all this is small. Here is `leaf1`'s Type 1 per-ES route, the one whose withdrawal is the mass withdraw, as an EVPN Network Layer Reachability Information (NLRI) entry (RFC 7432 §7.1):

<!-- only: srl -->
```figure
type: header
title: leaf1's Ethernet A-D per-ES route (Route Type 1) for the segment to h1
note: "Layout from RFC 7432 §7 and §7.1; per-ES values from §8.2.1."
fields:
  - {name: Route Type, short: Type, bits: 8, value: 1, about: "Ethernet Auto-Discovery"}
  - {name: Length, bits: 8, value: 25, about: "bytes that follow: 8 + 10 + 4 + 3"}
  - {name: Route Distinguisher, short: RD, bytes: 8, about: "a Type 1 RD: leaf1's address and a number"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:11:11:11:11:11:11:11:11:01", highlight: true}
  - {name: Ethernet Tag ID, bits: 32, value: "0xFFFFFFFF", highlight: true, about: "MAX-ET: this route is per segment, not per EVI"}
  - {name: MPLS Label, bits: 24, value: 0, about: "must be 0 in a per-ES route"}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: leaf1's Ethernet A-D per-ES route (Route Type 1) for the segment to h1
note: "Layout from RFC 7432 §7 and §7.1; per-ES values from §8.2.1."
fields:
  - {name: Route Type, short: Type, bits: 8, value: 1, about: "Ethernet Auto-Discovery"}
  - {name: Length, bits: 8, value: 25, about: "bytes that follow: 8 + 10 + 4 + 3"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.11:3", about: "a Type 1 RD: leaf1's address and a number"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:11:11:11:11:11:11:11:11:01", highlight: true}
  - {name: Ethernet Tag ID, bits: 32, value: "0xFFFFFFFF", highlight: true, about: "MAX-ET: this route is per segment, not per EVI"}
  - {name: MPLS Label, bits: 24, value: 0, about: "must be 0 in a per-ES route"}
```
<!-- /only -->

<!-- only: srl -->
Only the ESI and the Ethernet Tag form the route's key (RFC 7432 §7.1); the Route Distinguisher (RD) keeps `leaf1`'s and `leaf2`'s copies apart in BGP. The Ethernet Tag `0xFFFFFFFF` (`4294967295`, called `MAX-ET`) is what marks this as the per-ES route rather than a per-EVI one, whose tag is `0` here. §8.2.1 also requires the route to carry the ESI Label extended community, whose Single-Active flag is `0` on an all-active segment like this one.
<!-- /only -->
<!-- only: frr -->
Only the ESI and the Ethernet Tag form the route's key (RFC 7432 §7.1); the RD keeps `leaf1`'s and `leaf2`'s copies apart in BGP. The Ethernet Tag `0xFFFFFFFF` (`4294967295`, called `MAX-ET`) is what marks this as the per-ES route rather than a per-EVI one, whose tag is `0` here. §8.2.1 also requires the route to carry the ESI Label extended community, whose Single-Active flag is `0` on an all-active segment like this one. In the output above it shows as `[1]:[4294967295]:[00:11:11:11:11:11:11:11:11:01]:...` under RD `10.255.0.11:3`.
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: SR Linux aliasing default</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: what FRR does on the failed leaf</summary>
<!-- /only -->

<!-- only: srl -->
In SR Linux, `bgp-evpn bgp-instance 1 ecmp` defaults to `1` (aliasing disabled). Raise `ecmp` to match the maximum number of leaves per Ethernet Segment, such as `2` or `4`. Remote leaves can then install multi-VTEP ECMP next hops from Route Type 1 per-EVI updates. For a tenant's Layer 2 network the setting goes up to 8 ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp-evpn.yang)).
<!-- /only -->
<!-- only: frr -->
On `leaf1`, `show evpn es` still lists the segment (`bond1` exists). But its bond is down, so it advertises no per-ES route and takes no part in DF election; `leaf2` is now the segment's only member and DF. If instead `leaf1` had lost both *uplinks* (`eth1` and `eth2`, marked `evpn mh uplink`), zebra would have put `bond1` into protodown itself. Then `h1` would stop sending to an isolated leaf.
<!-- /only -->

<!-- only: srl -->
Which header fields decide a flow's leaf is not part of this setting. SR Linux uses the same fields that the platform uses for its other ECMP and link aggregation hashing ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)).
<!-- /only -->
<!-- only: frr -->
**What about packets already on their way?** Until leaf3 has changed its group, some frames for h1 still arrive at leaf1, whose link is gone. FRR has an answer called ES redirect: leaf1 sends such frames on to the other leaves of the segment. It needs help from the forwarding layer, and the FRR guide says to turn it off where that is missing ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)).

On plain Linux, FRR 10.4 hands this setting to its kernel code, which accepts it and does nothing ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/kernel_netlink.c), read, not run). So don't count on it in this lab. Expect a short gap at most, which ends when the withdrawal reaches leaf3.
<!-- /only -->

</details>

<!-- only: srl -->
```quiz
question: "Before Task 1 (ecmp 1), how does leaf3 forward h2's flows toward h1?"
choices:
  - text: "All to one VTEP, even though both leaves advertised Type 1 routes for the segment"
    correct: true
    why: "With ecmp 1 aliasing is off, so leaf3 installs only one next hop for the ESI."
  - text: "Half to each leaf, because h1 is dual-homed"
    why: "That's what aliasing gives you, and it needs ecmp 2 on SR Linux."
  - text: "Flooded to both leaves, since h1's MAC is unknown"
    why: "h1's MAC is known from leaf1's Type 2; the question is only how many VTEPs leaf3 uses."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "On FRR, what must you configure on leaf3 to get aliasing?"
choices:
  - text: "Nothing; zebra builds the segment's nexthop group by default"
    correct: true
    why: "FRR does aliasing out of the box from Type 1 per-EVI routes; SR Linux is the one that needs `ecmp 2`."
  - text: "maximum-paths 2 under l2vpn evpn"
    why: "maximum-paths is about BGP multipath for IP routes; aliasing comes from zebra's nexthop groups."
  - text: "The same ESI as leaf1 and leaf2"
    why: "leaf3 isn't attached to the segment; it only needs to import the Type 1 routes."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "leaf1:e1-3 goes down. Which single route lets leaf3 move every es-h1 MAC to leaf2 at once?"
choices:
  - text: "leaf1's Type 1 A-D per-ES route being withdrawn"
    correct: true
    why: "Per-ES A-D stands for the whole segment, so its withdrawal removes leaf1 for every MAC tied to the ESI."
  - text: "leaf1's Type 2 route for h1 being withdrawn"
    why: "That moves one MAC; with thousands of MACs, per-MAC withdrawals are what mass withdraw avoids."
  - text: "leaf1's Type 3 route being withdrawn"
    why: "leaf1 still serves VNI 10010 for other ports, and Type 3 only affects flooding."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After leaf1's eth3 goes down, what happens to h1's MAC entry on leaf3?"
choices:
  - text: "It is left alone; it still points at the segment's group, which now holds only 10.255.0.12"
    correct: true
    why: "Mass withdraw changes the group, not the MACs, so one update moves every MAC behind the segment."
  - text: "It is withdrawn and relearned from leaf2"
    why: "No per-MAC change is needed; the MAC was tied to the segment all along."
  - text: "It is re-advertised by leaf2 with a higher sequence number"
    why: "That's MAC Mobility for a host that moved; h1 didn't move, it lost one of its two links."
```
<!-- /only -->

## Summary

- A server's bond may show its MAC address to only one leaf, although both leaves can reach the server.
- Aliasing closes that gap. The Type 2 route says which segment the address is behind, and the Type 1 routes say which leaves reach that segment.
<!-- only: srl -->
- On SR Linux aliasing is off by default. You raised the limit to two on leaf3, and the segment then had two next hops where it had one.
<!-- /only -->
<!-- only: frr -->
- FRR does aliasing by default. On the remote leaf you saw it as one kernel nexthop group that holds both leaves.
<!-- /only -->
- The remote leaf picks a leaf per flow, not per packet, so a flow stays in order and a test with few flows can split unevenly.
- When a leaf loses its link to the server, it withdraws its per-ES route. The remote leaf then moves every address on the segment to the other leaf in one update.
<!-- only: srl -->
- In the measured drill, the leaf's one withdrawal message held no Type 2 route, and the traffic still moved. The gap of about six seconds fits the default spacing of BGP updates.
<!-- /only -->
<!-- only: frr -->
- You took leaf1's link down. The server's MAC entry on leaf3 did not change at all; only the group behind it lost a member.
<!-- /only -->
- Mass withdraw needs a working leaf to send the withdrawal. If the whole leaf dies, the others find out when its BGP session fails.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
<!-- only: srl -->
| Aliasing | The remote leaf resolves an address to its segment, and sends to every leaf that advertises the segment | How Aliasing load-balances toward an Ethernet Segment |
| A-D per-EVI route | The Type 1 route by which a leaf says it reaches the segment in one tenant network; it builds the aliasing list | How Aliasing load-balances toward an Ethernet Segment |
| A-D per-ES route | The Type 1 route for the whole segment, withdrawn when the leaf's link to the server fails | How Mass Withdraw speeds up access-link failover |
| Mass withdraw | Withdrawing the per-ES route, which moves every address on the segment at once | How Mass Withdraw speeds up access-link failover |
| ECMP group | The set of leaves over which the remote leaf spreads flows toward the segment | How Aliasing load-balances toward an Ethernet Segment |
| Forwarding Information Base (FIB) | The table that packets are forwarded by | How Mass Withdraw speeds up access-link failover |
| Two levels of spreading | The remote leaf picks a leaf for each flow, and the outer source port then spreads the packets over the spines | How Mass Withdraw speeds up access-link failover |
<!-- /only -->
<!-- only: frr -->
| Aliasing | The remote leaf resolves an address to its segment, and sends to every leaf that advertises the segment | How aliasing load-balances toward an Ethernet Segment |
| A-D per-EVI route | The Type 1 route by which a leaf says it reaches the segment in one tenant network; it builds the aliasing list | How aliasing load-balances toward an Ethernet Segment |
| A-D per-ES route | The Type 1 route for the whole segment, withdrawn when the leaf's link to the server fails | How mass withdraw achieves fast access-link failover |
| Mass withdraw | Withdrawing the per-ES route, which moves every address on the segment at once | How mass withdraw achieves fast access-link failover |
| ECMP group | The set of leaves over which the remote leaf spreads flows toward the segment | How aliasing load-balances toward an Ethernet Segment |
| Nexthop group | The Linux kernel object, one per segment, that lists the segment's leaves; every MAC entry behind the segment points at it | Aliasing in FRR: a kernel nexthop group |
| Proxy advertisement | A Type 2 route that a leaf repeats for its segment peer, although it hasn't seen the host itself | How aliasing load-balances toward an Ethernet Segment |
| Per-flow spreading | All packets of one flow go to the same leaf; different flows may take different ones | Aliasing in FRR: a kernel nexthop group |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check dc-evpn-multihoming-aliasing-mass-withdraw
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check dc-evpn-multihoming-aliasing-mass-withdraw-frr
```
<!-- /only -->

## Security lens

<!-- only: srl -->
- If a remote leaf's `ecmp` setting is left at `1`, all return traffic for a dual-homed server hits one leaf while the second sits idle. That makes it easier to saturate one leaf uplink during a traffic spike or flood.
- A rogue peer that forges both kinds of Route Type 1 for `es-h1`, per-ES and per-EVI, could join `leaf3`'s aliasing ECMP group and silently siphon part of the traffic destined for `h1`. One kind alone isn't enough.
- Notice it: `show network-instance default protocols bgp routes evpn route-type 1 summary` on `leaf3` lists an unexpected next-hop VTEP for `es-h1`.
<!-- /only -->
<!-- only: frr -->
- A rogue peer advertising a forged Route Type 1 per-ES and per-EVI for the segment would join `leaf3`'s aliasing nexthop group and silently siphon part of the traffic destined for `h1`.
- Notice it: `show evpn es detail` on `leaf3` lists an unexpected VTEP for the ESI, or `ip nexthop show` has an extra member in the segment's group.
<!-- /only -->
- Stop it: authenticate overlay BGP sessions and restrict which VTEPs may originate Type 1 routes for tenant ESIs.
- The same trust works in reverse. A forged withdrawal takes a healthy leaf out of the group, and RFC 7432 names spoofed withdrawals as a denial-of-service risk. Authenticating the BGP sessions makes both harder ([RFC 7432 §19](https://www.rfc-editor.org/rfc/rfc7432.html#section-19)).

## Further consideration

<!-- only: srl -->
1. Why is Mass Withdraw (withdrawing one Route Type 1 per-ES) dramatically faster than withdrawing individual Route Type 2 MAC routes when an access switch with 2,000 virtual machines loses a link?
<!-- /only -->
<!-- only: frr -->
1. Why is mass withdraw (withdrawing one Route Type 1 per-ES) dramatically faster than withdrawing individual Route Type 2 MAC routes when an access switch with 2,000 virtual machines loses a link?
<!-- /only -->
2. What happens to `leaf3`'s forwarding table if `leaf1` withdraws its Route Type 1 per-ES, even before `leaf1` withdraws `h1`'s Route Type 2 MAC route?
3. Aliasing spreads traffic per flow, not per packet. If a few very large flows carry most of the traffic toward `h1`, how even is the load on `leaf1` and `leaf2`, and what could you do about it?

## Reference

<!-- only: srl -->
- [RFC 7432 §7, §7.1, §7.4, §8.2.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.1): EVPN NLRI Route Type and Length, the Ethernet A-D route layout and route key, per-ES values (MAX-ET, label 0, ESI Label extended community) (What happened); the Type 1 and Type 4 formats, used to decode the captured withdraw
<!-- /only -->
<!-- only: frr -->
- [RFC 7432 §7, §7.1, §8.2.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.1): EVPN NLRI Route Type and Length, the Ethernet A-D route layout and route key, per-ES values (MAX-ET, label 0, ESI Label extended community) (What happened)
- [Linux 6.8 drivers/net/vxlan/vxlan_core.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/vxlan/vxlan_core.c): `vxlan_xmit_nh` picks the fdb nexthop with `skb_get_hash(skb)`
- [Linux 6.8 net/core/flow_dissector.c](https://github.com/torvalds/linux/blob/v6.8/net/core/flow_dissector.c): `__skb_get_hash`, addresses and ports keyed with the random `hashrnd`
- [Linux 6.8 include/net/sock.h](https://github.com/torvalds/linux/blob/v6.8/include/net/sock.h): `sk_set_txhash` (random per socket) and `skb_set_hash_from_sk`
- Live output from this lab (FRR on Linux 6.8, iperf 3.17.1): `tcpdump` on `leaf3` during eight runs of the 4-stream test, and `leaf1`/`leaf2` `eth3` transmit counters; twenty runs of the 8-stream test, one with `tcpdump`
<!-- /only -->
- [RFC 7432 §8.2 & §8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2): EVPN Mass Withdraw (Route Type 1 per-ES) and Aliasing (Route Type 1 per-EVI)
- [RFC 7209 §4.1](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.1), [§8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8): Requirements for Ethernet VPN (A. Sajassi and others, May 2014): use every link of a server, keep flows in order, and recover in a time that doesn't depend on the number of MACs
- [RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2), [§8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4): the set of per-ES routes, and which routes a remote leaf needs before it may use a leaf
- [RFC 7432 §17.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-17.2), [§17.3](https://www.rfc-editor.org/rfc/rfc7432.html#section-17.3), [§19](https://www.rfc-editor.org/rfc/rfc7432.html#section-19): failure of a leaf, failure of its link to the server, and spoofed updates and withdrawals
<!-- only: srl -->
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html), section EVPN Layer 2 multihoming: per-ES routes per MAC-VRF, the aliasing hash
- [Nokia SR Linux data models, v25.10.1, BGP EVPN](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp-evpn.yang): `bgp-evpn ecmp`, its default and its limit; [BGP](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): the 5-second spacing of updates and rapid withdrawal
<!-- /only -->
<!-- only: frr -->
- [FRR 10.4 user guide: BGP, EVPN Multihoming](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming): Ethernet Segment nexthop groups, proxy advertisements, ES redirect, how many EVIs share a per-ES route, and uplink tracking
- FRR 10.4 source: [zebra_evpn_mac.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mac.c) (proxy advertisements), [prefix.h](https://github.com/FRRouting/frr/blob/stable/10.4/lib/prefix.h) (at most 10 leaves in a segment's group), [bgp_evpn_mh.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn_mh.h) (128 EVIs per route), [kernel_netlink.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/kernel_netlink.c) (no ES redirect on plain Linux)
- [Linux `ip-nexthop` manual](https://man7.org/linux/man-pages/man8/ip-nexthop.8.html): nexthop objects and groups, including `fdb` nexthops
<!-- /only -->
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): the outer UDP source port as a hash of the inner headers, range 49152–65535 (Concepts fold)
<!-- only: srl -->
- [Linux net/ipv4/inet_hashtables.c](https://github.com/torvalds/linux/blob/master/net/ipv4/inet_hashtables.c): `__inet_hash_connect`, ephemeral ports of one parity first
- Live output from this lab (SR Linux 25.10.1): unicast destinations before and after Task 1, the Type 1 routes, the per-leaf packet counts for TCP and UDP flows, the ping gap, and the captured withdraw with its timing
<!-- /only -->
