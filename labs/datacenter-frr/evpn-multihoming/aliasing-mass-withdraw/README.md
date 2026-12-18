# Aliasing and mass withdraw on the remote leaf

## Before you start

- `dc-evpn-multihoming-df-election-frr`: preference-based Designated Forwarder (DF) election on the segment.


## Scenario

`leaf1` and `leaf2` now run all-active Ethernet Virtual Private Network (EVPN) multihoming with preference-based DF election. `leaf3` has received Route Type 1 Ethernet Auto-Discovery (A-D) updates from both leaves. In this lab you look at how `leaf3` spreads `h2 → h1` traffic over both leaves (**aliasing**). Then you pull `leaf1`'s link to `h1` and watch **mass withdraw** move every Media Access Control (MAC) address on the segment to `leaf2` with one route.

| Node | Role | VXLAN Tunnel Endpoint (VTEP) address | Forwarding target for `h1` |
|------|------|--------------|----------------------------|
| `leaf3` | Remote Leaf (`h2`) | `10.255.0.13` | The segment's kernel nexthop group: `10.255.0.11` and `10.255.0.12` |
| `leaf1`, `leaf2` | Multihomed Leaves (`h1`) | `10.255.0.11`, `.12` | Both advertise Type 1 A-D for Ethernet Segment Identifier (ESI) `...:01` |

## Concepts for this lab

This lab completes the picture at the remote leaf, `leaf3`, with **aliasing** and **mass withdraw**. (`dc-reading-evpn-multihoming` covers the full architecture.)

### How aliasing load-balances toward an Ethernet Segment

**The problem.** When `h1` sends an Address Resolution Protocol (ARP) request, `bond0` hashes that single frame onto *one* link, say `eth1` to `leaf1`. `leaf1` learns `h1`'s MAC address and advertises a Route Type 2: `MAC = h1`, ESI `00:11:...01`, next hop `10.255.0.11`. `leaf2` may not have seen a single frame from `h1`. So only one leaf has told the fabric about `h1`, although both can reach it.

`leaf2` is fine: it receives `leaf1`'s Route Type 2 too. The route's ESI matches `leaf2`'s own local segment, so `leaf2` programs `h1`'s MAC locally out of `bond1` rather than over Virtual Extensible LAN (VXLAN). Return traffic that arrives at `leaf2` goes straight down to `h1`.

**The fix on the remote leaf.** On `leaf3`, **aliasing** (Request for Comments (RFC) 7432 §8.4) resolves the MAC in two stages:

1. `h1`'s Route Type 2 carries a non-zero ESI. So `leaf3` points `h1`'s MAC at the *segment* rather than at `10.255.0.11` alone.
2. `leaf3` resolves the segment to every VTEP that advertises a valid **Route Type 1 A-D per-EVI** route for the VXLAN Network Identifier (VNI) (one per EVPN Instance (EVI)): `10.255.0.11` and `10.255.0.12`. That builds a two-VTEP Equal-Cost Multi-Path (ECMP) group, even though `leaf2` never advertised `h1`'s MAC.

### Aliasing in FRR: a kernel nexthop group

FRRouting (FRR) does aliasing by default; there is nothing to switch on (SR Linux needs `ecmp 2` on the remote leaf). Zebra builds it from Linux **nexthop objects**:

- one nexthop per remote VTEP (`id 268435458 via 10.255.0.11 ... fdb`),
- one **group** per Ethernet Segment holding the segment's VTEPs (`id 536870913 group 268435458/268435459 fdb`),
- and the VXLAN forwarding entry for each MAC behind the segment points at the group (`aa:c1:ab:eb:d4:8b nhid 536870913`), not at one VTEP.

The kernel hashes each flow onto one member of the group, so different flows from `h2` reach `h1` through different leaves.

```show
title: h1's MAC points at a nexthop group, not a VTEP
text: Simulated. How zebra on leaf3 builds aliasing from Linux nexthop objects.
tables:
  "leaf3: kernel nexthops":
    columns: [id, what]
    rows: []
simulate:
  - caption: Only leaf1 has seen h1's frames, so only leaf1 advertises h1's MAC, with the segment's ESI.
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

**The problem.** Say `leaf1–h1` fails, and behind `h1` sit thousands of virtual machines. Withdrawing each Route Type 2 MAC one by one takes time that grows with the number of MACs. It also depends on the router's processor and on how many withdrawals fit in each Border Gateway Protocol (BGP) update. Until every withdrawal arrives, `leaf3` keeps sending some traffic to `leaf1` and blackholes it.

**The fix.** With **mass withdraw** (RFC 7432 §8.2), the moment `bond1` on `leaf1` goes down, `leaf1` withdraws its **single Route Type 1 A-D per-ES** route (Ethernet Tag `4294967295`) for the segment. As soon as `leaf3` receives that one BGP withdrawal, zebra removes `10.255.0.11` from the segment's nexthop group. That one kernel update moves every MAC behind the segment onto `leaf2` at once, before any per-MAC Route Type 2 change arrives. In this lab the Type 2 route for `h1` does not change at all: it still names the segment, and the segment now has one member.

**Two levels of spreading.** In the data plane, aliasing works with underlay ECMP. When `h2` opens eight parallel `iperf3` Transmission Control Protocol (TCP) streams toward `h1`, `leaf3` hashes each flow onto one of the two VTEPs in the group. Then each VXLAN packet's outer User Datagram Protocol (UDP) source port spreads the traffic across both spines too.

<details class="deeper"><summary>Going deeper: which routes build the aliasing set, and how flows are spread</summary>

The remote leaf needs two kinds of proof before it sends a leaf traffic for a segment: that the leaf is on the segment for this VXLAN Network Identifier (VNI), and that the leaf's link to the segment is up. The two Type 1 flavours give exactly those two proofs.

- **Per-EVI route.** "I reach this segment in this EVI, with this VNI." It builds the per-VNI list of VTEPs used for aliasing (RFC 7432 §8.4) and, in single-active mode, for the backup path.
- **Per-ES route.** "My link to this segment is up." RFC 7432 §8.4 lets the remote leaf use a per-EVI route for forwarding only once the matching per-ES route has arrived, and §8.2 has it update or drop the MACs on the segment when the per-ES route is withdrawn, so one withdrawal removes the VTEP from every VNI's list at once. That is mass withdraw.

So the aliasing set for `h1`'s MAC is: the VTEPs with a per-EVI route for this VNI and segment, minus any whose per-ES route has gone. The Type 2 route only says which segment the MAC is behind; it does not limit which VTEPs may be used.

**Spreading flows.** The remote leaf picks a VTEP per flow, not per packet (in the FRR version you can see the kernel nexthop group doing this), so one TCP stream stays on one leaf and never arrives out of order. It then builds the outer header. RFC 7348 §5 recommends that the outer UDP source port be a hash of the inner packet's headers, in the range 49152–65535, so each flow also gets its own path through the spines. Eight `iperf3` streams are eight flows: with two VTEPs and a good hash, about four go to each leaf, but with so few flows an uneven split such as 5:3 is normal.

**What FRR's kernel hashes.** The VXLAN driver picks the member of the nexthop group with the packet's flow hash, `skb_get_hash(skb)` (`vxlan_xmit_nh` in `drivers/net/vxlan/vxlan_core.c`). If the packet carries no hash yet, the kernel computes one from the inner addresses and ports, keyed with a secret chosen at random once per boot (`__skb_get_hash` and `hashrnd` in `net/core/flow_dissector.c`). If it already carries one, that one is used, and a packet from a local socket carries the socket's own random number (`sk_set_txhash` in `include/net/sock.h`). In this lab `h2` is a container on the same kernel as `leaf3`, joined by a virtual Ethernet (veth) pair, so each stream's VTEP is decided by its socket's random number, not by its ports.

**What still converges per MAC.** Mass withdraw fixes known unicast. When the last link to a segment fails on every leaf, or a MAC really moves, the per-MAC Type 2 routes still have to be withdrawn or updated one by one. Broadcast is handled separately by the DF election, which reruns when the failed leaf withdraws its Type 4 route.

</details>

### Reading the output in this lab

`show evpn mac vni 10010` on `leaf3`:

| Column | Single-homed MAC (`h2`) | Multihomed aliased MAC (`h1`) |
|---|---|---|
| `Type` | `local` | `remote` |
| `Intf/Remote ES/VTEP` | `eth3` | `00:11:11:11:11:11:11:11:11:01`: the segment, not a VTEP |

`show evpn es detail` on `leaf3` lists the segment's `VTEPs` and its `Nexthop group`; `ip nexthop show` shows the same group in the kernel. Seeing the ESI instead of a single VTEP address is the direct proof that `leaf3` forwards through the aliased segment.

## Why a remote leaf needs aliasing to use both VTEPs

`leaf3` already spreads `h2 → h1` flows across both `leaf1` and `leaf2`:

```mermaid
flowchart LR
  H2["h2"] --> L3["leaf3 (ES nexthop group)"]
  L3 -->|"VXLAN to 10.255.0.11"| L1["leaf1 (ESI ...:01)"]
  L3 -->|"VXLAN to 10.255.0.12"| L2["leaf2 (ESI ...:01)"]
  L1 --> H1["h1 (bond0)"]
  L2 --> H1
```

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

Each packet prints twice: the outer header (`leaf3`'s loopback `10.255.0.13` to a VTEP, UDP port `4789`, VNI `10010`), then the inner TCP segment. The inner source port names the stream; the outer destination names the leaf it went to. In one run, for example, ports `51624`, `51630`, `51644` and `51664` went to `10.255.0.11` and `51610`, `51648`, `51674` and `51682` to `10.255.0.12` (a ninth port, with a handful of packets, is `iperf3`'s control connection). Within a run every packet of a stream went to the same VTEP; between runs the pattern changed.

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

Once you have your answer, step through aliasing and the failover.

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

**Task 1.** Fail `leaf1`'s link to `h1`: take `eth3` down on `leaf1`. Start a ping from `h2` to `h1` first if you want to watch traffic carry on.

```bash on:h2
ping -c 20 -W 1 192.168.10.10
```

```bash on:leaf1
ip link set eth3 down
```

Watch the result on `leaf3`:

```on:leaf3
show evpn es detail
show evpn mac vni 10010
show bgp l2vpn evpn route type ead
```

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

```bash on:leaf3
ip nexthop show | grep fdb
```

```text
id 268435459 via 10.255.0.12 scope link fdb
id 536870913 group 268435459 fdb
```

And on `h1`, the bond carries on with one link:

```bash on:h1
grep -A1 "Slave Interface" /proc/net/bonding/bond0
```

```text
Slave Interface: eth1
MII Status: down
--
Slave Interface: eth2
MII Status: up
```

### What happened

Before the failure, `leaf3` already aliased. `h1`'s MAC pointed at the Ethernet Segment, and the segment's kernel nexthop group held both `10.255.0.11` and `10.255.0.12`. When `leaf1`'s `eth3` went down, `bond1` on `leaf1` lost its only member. `leaf1` withdrew its one Route Type 1 per-ES route (`[1]:[4294967295]:...`, Route Distinguisher (RD) `10.255.0.11:3`). That single withdrawal made zebra on `leaf3` drop `10.255.0.11` from the group (**mass withdraw**, RFC 7432 §8.2). `h1`'s MAC entry did not change at all: it still names the segment, so every MAC on the segment moved in that one update. `h1`'s bond lost `eth1` and kept sending on `eth2`, and `h2`'s ping carried on through `leaf2`.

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

Notice that `leaf1`'s per-EVI route (`10.255.0.11:2`) is still there. FRR treats the per-ES route as the segment's liveness signal: without it, a VTEP's per-EVI route no longer counts for aliasing.

> **Restore it (optional).** `ip link set eth3 up` on `leaf1` brings the link back. Within a few seconds `bond1` and the Link Aggregation Control Protocol (LACP) recover, `leaf1` re-advertises its per-ES route, and `ip nexthop show` on `leaf3` lists both VTEPs in the group again. The **Checks** panel expects the failed state, so run it first.

The route that does all this is small. Here is `leaf1`'s Type 1 per-ES route, the one whose withdrawal is the mass withdraw, as an EVPN Network Layer Reachability Information (NLRI) entry (RFC 7432 §7.1):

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

Only the ESI and the Ethernet Tag form the route's key (RFC 7432 §7.1); the RD keeps `leaf1`'s and `leaf2`'s copies apart in BGP. The Ethernet Tag `0xFFFFFFFF` (`4294967295`, called `MAX-ET`) is what marks this as the per-ES route rather than a per-EVI one, whose tag is `0` here. §8.2.1 also requires the route to carry the ESI Label extended community, whose Single-Active flag is `0` on an all-active segment like this one. In the output above it shows as `[1]:[4294967295]:[00:11:11:11:11:11:11:11:11:01]:...` under RD `10.255.0.11:3`.

<details class="deeper"><summary>Going deeper: what FRR does on the failed leaf</summary>

On `leaf1`, `show evpn es` still lists the segment (`bond1` exists). But its bond is down, so it advertises no per-ES route and takes no part in DF election; `leaf2` is now the segment's only member and DF. If instead `leaf1` had lost both *uplinks* (`eth1` and `eth2`, marked `evpn mh uplink`), zebra would have put `bond1` into protodown itself. Then `h1` would stop sending to an isolated leaf.

</details>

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-aliasing-mass-withdraw-frr
```

## Security lens

- A rogue peer advertising a forged Route Type 1 per-ES and per-EVI for the segment would join `leaf3`'s aliasing nexthop group and silently siphon part of the traffic destined for `h1`.
- Notice it: `show evpn es detail` on `leaf3` lists an unexpected VTEP for the ESI, or `ip nexthop show` has an extra member in the segment's group.
- Stop it: authenticate overlay BGP sessions and restrict which VTEPs may originate Type 1 routes for tenant ESIs.

## Further consideration

1. Why is mass withdraw (withdrawing one Route Type 1 per-ES) dramatically faster than withdrawing individual Route Type 2 MAC routes when an access switch with 2,000 virtual machines loses a link?
2. What happens to `leaf3`'s forwarding table if `leaf1` withdraws its Route Type 1 per-ES, even before `leaf1` withdraws `h1`'s Route Type 2 MAC route?
3. Aliasing spreads traffic per flow, not per packet. If a few very large flows carry most of the traffic toward `h1`, how even is the load on `leaf1` and `leaf2`, and what could you do about it?

## Reference

- [RFC 7432 §7, §7.1, §8.2.1](https://www.rfc-editor.org/rfc/rfc7432#section-7.1): EVPN NLRI Route Type and Length, the Ethernet A-D route layout and route key, per-ES values (MAX-ET, label 0, ESI Label extended community) (What happened)
- [Linux 6.8 drivers/net/vxlan/vxlan_core.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/vxlan/vxlan_core.c): `vxlan_xmit_nh` picks the fdb nexthop with `skb_get_hash(skb)`
- [Linux 6.8 net/core/flow_dissector.c](https://github.com/torvalds/linux/blob/v6.8/net/core/flow_dissector.c): `__skb_get_hash`, addresses and ports keyed with the random `hashrnd`
- [Linux 6.8 include/net/sock.h](https://github.com/torvalds/linux/blob/v6.8/include/net/sock.h): `sk_set_txhash` (random per socket) and `skb_set_hash_from_sk`
- Live output from this lab (FRR on Linux 6.8, iperf 3.17.1): `tcpdump` on `leaf3` during eight runs of the 4-stream test, and `leaf1`/`leaf2` `eth3` transmit counters; twenty runs of the 8-stream test, one with `tcpdump`
- [RFC 7432 §8.2 & §8.4](https://www.rfc-editor.org/rfc/rfc7432#section-8.2): EVPN Mass Withdraw (Route Type 1 per-ES) and Aliasing (Route Type 1 per-EVI)
- [FRR 10.4 user guide: EVPN multihoming](https://docs.frrouting.org/en/latest/evpn.html#evpn-multihoming): Ethernet Segment nexthop groups and uplink tracking
- [Linux `ip-nexthop` manual](https://man7.org/linux/man-pages/man8/ip-nexthop.8.html): nexthop objects and groups, including `fdb` nexthops
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): the outer UDP source port as a hash of the inner headers, range 49152–65535 (Concepts fold)
