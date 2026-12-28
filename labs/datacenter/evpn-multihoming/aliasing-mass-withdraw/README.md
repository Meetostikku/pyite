# Aliasing and mass withdraw on the remote leaf

## Before you start

- `dc-evpn-multihoming-df-election`: preference-based Designated Forwarder (DF) election on `es-h1`. You should know what the Designated Forwarder does, because this lab is about the traffic it does *not* control: unicast.
- From the lab before that one: the two kinds of Route Type 1, per segment (per-ES) and per tenant network (per-EVI).

## Scenario

`leaf1` and `leaf2` now run All-Active Ethernet Virtual Private Network (EVPN) multihoming with preference-based DF election. `leaf3` has received Route Type 1 Ethernet Auto-Discovery (A-D) updates from both leaves. Yet `leaf3` still sends all `h2 → h1` traffic to a single leaf, because EVPN aliasing is off by default (`ecmp 1`). In this lab you enable aliasing on `leaf3`, then see how **mass withdraw** protects against an access-link failure.

| Node | Role | VXLAN Tunnel Endpoint (VTEP) address | Forwarding target for `h1` |
|------|------|--------------|----------------------------|
| `leaf3` | Remote Leaf (`h2`) | `10.255.0.13` | `esi:00:11:11:11:11:11:11:11:11:01` (`ecmp 2`) |
| `leaf1`, `leaf2` | Multihomed Leaves (`h1`) | `10.255.0.11`, `.12` | Both advertise Type 1 A-D for `es-h1` |

## Concepts for this lab

This lab completes the picture at the remote leaf, `leaf3`, with **aliasing** and **mass withdraw**. (`dc-reading-evpn-multihoming` covers the full architecture.)

### How Aliasing load-balances toward an Ethernet Segment

**The problem.** When `h1` sends an Address Resolution Protocol (ARP) request, `bond0` hashes that single frame onto *one* link, say `eth1` to `leaf1`. `leaf1` learns `h1`'s Media Access Control (MAC) address and advertises a Route Type 2: `MAC = h1`, Ethernet Segment Identifier (`ESI`) `00:11:...01`, next hop `10.255.0.11`. `leaf2` may not have seen a single frame from `h1` yet. So only one leaf has told the fabric about `h1`, although both can reach it.

`leaf2` is fine: it receives `leaf1`'s Route Type 2 too. The route's ESI matches `leaf2`'s own local `es-h1`, so `leaf2` points `h1`'s MAC locally out `lag1.0` rather than over Virtual Extensible LAN (VXLAN). Return traffic that arrives at `leaf2` goes straight down to `h1`.

**The fix on the remote leaf.** On `leaf3`, **aliasing** (Request for Comments (RFC) 7432 §8.4) resolves the MAC in two stages:

1. `h1`'s Route Type 2 carries a non-zero ESI, `00:11:...01`. So `leaf3` points `h1`'s MAC at the ESI rather than at `10.255.0.11` alone.
2. `leaf3` resolves the ESI to every VTEP that advertises a valid **Route Type 1 A-D per-EVI** route for `tenant-a` (one per EVPN Instance (EVI)): `10.255.0.11` and `10.255.0.12`. That builds a two-VTEP Equal-Cost Multi-Path (ECMP) group, even though `leaf2` never advertised `h1`'s MAC.

On SR Linux, aliasing defaults to `ecmp 1` (off) and switches on when you set `ecmp 2`.

**Why let leaf2 speak for the segment?** The requirements for EVPN said that traffic toward a server must be able to use all its links, however many leaves they end on ([RFC 7209 §4.1](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.1)). A leaf can only advertise addresses it has learned, and which leaf learns them is up to the server's hash. Aliasing separates the two questions.

The Type 2 route says which segment a MAC is behind. The Type 1 routes say who can reach that segment, even a leaf that has learned nothing there ([RFC 7432 §8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4)).

**What it asks in return.** The remote leaf now sends traffic to a leaf that may never have seen the host. It has to trust the Type 1 routes, so a stale one would mean lost packets. That is why RFC 7432 wants two kinds of Type 1 route before a leaf may be used, as the fold below explains. The remote leaf also needs hardware or a kernel that can point one MAC at a group of leaves.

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

### How Mass Withdraw speeds up access-link failover

**The problem.** Say `leaf1–h1` fails, and behind `h1` sit thousands of virtual machines. Withdrawing each Route Type 2 MAC one by one takes time that grows with the number of MACs. It also depends on the router's processor and on how many withdrawals fit in each Border Gateway Protocol (BGP) update. Until every withdrawal arrives, `leaf3` keeps sending some traffic to `leaf1` and blackholes it.

**The fix.** With **mass withdraw** (RFC 7432 §8.2), when `lag1` goes down, `leaf1` withdraws its **Route Type 1 A-D per-ES** route (`Tag-ID = 0xFFFFFFFF`) for `es-h1`. In this lab that is a single route. As soon as `leaf3` receives that one BGP withdrawal, it removes `10.255.0.11` from the `es-h1` ECMP next-hop group.

That is one update to the Forwarding Information Base (FIB), the table that packets are forwarded by. It shifts every MAC behind `es-h1` onto `leaf2` at once, even before the individual Route Type 2 withdrawals finish arriving.

**Is it always one route?** One per segment is the simple case. The per-ES route carries the Route Targets of all the EVIs on the segment, and they may not all fit. So RFC 7432 lets a leaf send a set of per-ES routes, and a failure withdraws the whole set ([RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2)). SR Linux sends one per MAC-VRF, that is, one per tenant network ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). This lab has one tenant.

The number grows with the tenants on the link, not with the MAC addresses behind it, and that is the point: EVPN's requirements asked for a recovery time that doesn't depend on the number of MACs ([RFC 7209 §8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8)).

**What happens to the old Type 2 routes?** They can stay for a while. RFC 7432 has the remote leaf treat the failed leaf's MAC routes for that segment as withdrawn as soon as the Type 1 route goes. The failed leaf withdraws the real ones later, when the MAC entries age out ([RFC 7432 §17.3](https://www.rfc-editor.org/rfc/rfc7432.html#section-17.3)).

**What it can't speed up.** Mass withdraw needs a working leaf that sends the withdrawal. If the whole leaf dies, RFC 7432 describes a remote leaf finding out from the failure of that leaf's BGP session ([RFC 7432 §17.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-17.2)).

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

**Why per flow?** The lesson's own reasoning: spreading single packets would balance better, but packets of one flow could then overtake each other. EVPN's requirements say the only demand on a server's choice of link is that the frames of a flow stay in order ([RFC 7209 §4.1](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.1)). The price is an uneven split when there are few flows, or when one of them is very large.

<details class="deeper"><summary>Going deeper: which routes build the aliasing set, and how flows are spread</summary>

The remote leaf needs two kinds of proof before it sends a leaf traffic for a segment: that the leaf is on the segment for this VXLAN Network Identifier (VNI), and that the leaf's link to the segment is up. The two Type 1 flavors give exactly those two proofs.

- **Per-EVI route.** "I reach this segment in this EVI, with this VNI." It builds the per-VNI list of VTEPs used for aliasing (RFC 7432 §8.4) and, in single-active mode, for the backup path.
- **Per-ES route.** "My link to this segment is up." RFC 7432 §8.4 lets the remote leaf use a per-EVI route for forwarding only once the matching per-ES route has arrived, and §8.2 has it update or drop the MACs on the segment when the per-ES route is withdrawn, so the VTEP leaves the list of every VNI that the withdrawn routes covered, however many MACs there are. That is mass withdraw.

So the aliasing set for `h1`'s MAC is: the VTEPs with a per-EVI route for this VNI and segment, minus any whose per-ES route has gone. The Type 2 route only says which segment the MAC is behind; it does not limit which VTEPs may be used.

**Spreading flows.** The remote leaf picks a VTEP per flow, not per packet (in the FRR version you can see the kernel nexthop group doing this), so one Transmission Control Protocol (TCP) stream stays on one leaf and never arrives out of order.

It then builds the outer header. RFC 7348 §5 recommends that the outer UDP source port be a hash of the inner packet's headers, in the range 49152–65535, so each flow also gets its own path through the spines. Four `iperf3` streams are four flows: with two VTEPs and a good hash, about two go to each leaf, but with so few flows an uneven split such as 3:1 is normal, and 4:0 happens when the flows differ only in fields that hash alike, as "Four flows, one leaf" below shows.

**What still converges per MAC.** Mass withdraw fixes known unicast. When the last link to a segment fails on every leaf, or a MAC really moves, the per-MAC Type 2 routes still have to be withdrawn or updated one by one. Broadcast is handled separately by the DF election, which reruns when the failed leaf withdraws its Type 4 route.

</details>

### Reading the `show` output in this lab

In `show network-instance tenant-a bridge-table mac-table all` on `leaf3`:

| Column | Single-homed MAC (`h2`) | Multihomed aliased MAC (`h1`) |
|---|---|---|
| `Destination` | `ethernet-1/3.0` | `vxlan-interface:vxlan1.10 esi:00:11:11:11:11:11:11:11:11:01` |
| `Type` | `learnt` (local port) | `evpn` (resolves via ESI ECMP group across both `10.255.0.11` and `10.255.0.12`) |
| `Aging` | `240` (local timer) | `N/A` (BGP-controlled) |

Seeing `esi:00:11:...01` instead of a single `vtep:10.255.0.11` shows that `leaf3` points the MAC at the Ethernet Segment. It is not yet proof of aliasing: the MAC table shows the ESI with `ecmp 1` too. How many VTEPs stand behind the ESI is in the unicast destinations table, below.

## Why a remote leaf needs aliasing to use both VTEPs

Once `ecmp 2` is enabled on `leaf3`, it spreads `h2 → h1` flows across both `leaf1` and `leaf2` at the same time:

```mermaid
flowchart LR
  H2["h2"] --> L3["leaf3 (ecmp 2)"]
  L3 -->|"VXLAN to 10.255.0.11"| L1["leaf1 (es-h1)"]
  L3 -->|"VXLAN to 10.255.0.12"| L2["leaf2 (es-h1)"]
  L1 --> H1["h1 (bond0)"]
  L2 --> H1
```

**Predict.** Once you set `ecmp 2` on `leaf3`, what happens if you pull the `leaf1–h1` cable (`labctl link dc-evpn-multihoming leaf1:e1-3 down`)? Which single EVPN route does `leaf1` withdraw to shift all `es-h1` traffic to `leaf2`?

Once you have your answer, step through aliasing and the failover.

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

**Task 1.** On `leaf3`, enable EVPN aliasing by setting `ecmp 2` under `network-instance tenant-a protocols bgp-evpn bgp-instance 1`.

```on:leaf3
enter candidate
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 ecmp 2
commit now
```

Inspect `leaf3`'s MAC table and VTEP interfaces, then run **Multi-flow aliasing test h2 → h1 (4 flows, 5 s)** from **Tests**:

```on:leaf3
show network-instance tenant-a bridge-table mac-table all
show tunnel-interface vxlan1 vxlan-interface brief
```

```vendors
eos:
  cmd: |
    show bgp evpn route-type auto-discovery
    show mac address-table dynamic
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

Notice `h1`'s MAC on `leaf3` resolves to **`esi:00:11:11:11:11:11:11:11:11:01`** instead of a single VTEP address:

```text
| Address           | Destination                                             | Type   | Aging |
| AA:C1:AB:39:AE:98 | ethernet-1/3.0                                          | learnt | 240   |
| AA:C1:AB:3F:6C:4A | vxlan-interface:vxlan1.10                               | evpn   | N/A   |
|                   | esi:00:11:11:11:11:11:11:11:11:01                       |        |       |
```

It looked exactly like that before Task 1 as well. The difference is one level down, in the table of what each ESI destination resolves to:

```on:leaf3
show tunnel-interface vxlan1 vxlan-interface 10 bridge-table unicast-destinations destination
```

Before Task 1, with `ecmp 1`:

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

### What happened

Setting `ecmp 2` on `leaf3` switched on RFC 7432 aliasing. `h1`'s MAC entry on `leaf3` now resolves to the Ethernet Segment destination, backed by both `10.255.0.11` (`leaf1`) and `10.255.0.12` (`leaf2`) through their Route Type 1 per-EVI routes. When `leaf1`'s access port drops, `leaf1` withdraws its single Route Type 1 per-ES route (**mass withdraw**, RFC 7432 §8.2). That lets `leaf3` move every MAC on `es-h1` onto `leaf2` in one update, instead of withdrawing MACs one by one.

The route that does all this is small. Here is `leaf1`'s Type 1 per-ES route, the one whose withdrawal is the mass withdraw, as an EVPN Network Layer Reachability Information (NLRI) entry (RFC 7432 §7.1):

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

Only the ESI and the Ethernet Tag form the route's key (RFC 7432 §7.1); the Route Distinguisher (RD) keeps `leaf1`'s and `leaf2`'s copies apart in BGP. The Ethernet Tag `0xFFFFFFFF` (`4294967295`, called `MAX-ET`) is what marks this as the per-ES route rather than a per-EVI one, whose tag is `0` here. §8.2.1 also requires the route to carry the ESI Label extended community, whose Single-Active flag is `0` on an all-active segment like this one.

<details class="deeper"><summary>Going deeper: SR Linux aliasing default</summary>

In SR Linux, `bgp-evpn bgp-instance 1 ecmp` defaults to `1` (aliasing disabled). Raise `ecmp` to match the maximum number of leaves per Ethernet Segment, such as `2` or `4`. Remote leaves can then install multi-VTEP ECMP next hops from Route Type 1 per-EVI updates. For a tenant's Layer 2 network the setting goes up to 8 ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp-evpn.yang)).

Which header fields decide a flow's leaf is not part of this setting. SR Linux uses the same fields that the platform uses for its other ECMP and link aggregation hashing ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)).

</details>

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

## Summary

- A server's bond may show its MAC address to only one leaf, although both leaves can reach the server.
- Aliasing closes that gap. The Type 2 route says which segment the address is behind, and the Type 1 routes say which leaves reach that segment.
- On SR Linux aliasing is off by default. You raised the limit to two on leaf3, and the segment then had two next hops where it had one.
- The remote leaf picks a leaf per flow, not per packet, so a flow stays in order and a test with few flows can split unevenly.
- When a leaf loses its link to the server, it withdraws its per-ES route. The remote leaf then moves every address on the segment to the other leaf in one update.
- In the measured drill, the leaf's one withdrawal message held no Type 2 route, and the traffic still moved. The gap of about six seconds fits the default spacing of BGP updates.
- Mass withdraw needs a working leaf to send the withdrawal. If the whole leaf dies, the others find out when its BGP session fails.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Aliasing | The remote leaf resolves an address to its segment, and sends to every leaf that advertises the segment | How Aliasing load-balances toward an Ethernet Segment |
| A-D per-EVI route | The Type 1 route by which a leaf says it reaches the segment in one tenant network; it builds the aliasing list | How Aliasing load-balances toward an Ethernet Segment |
| A-D per-ES route | The Type 1 route for the whole segment, withdrawn when the leaf's link to the server fails | How Mass Withdraw speeds up access-link failover |
| Mass withdraw | Withdrawing the per-ES route, which moves every address on the segment at once | How Mass Withdraw speeds up access-link failover |
| ECMP group | The set of leaves over which the remote leaf spreads flows toward the segment | How Aliasing load-balances toward an Ethernet Segment |
| Forwarding Information Base (FIB) | The table that packets are forwarded by | How Mass Withdraw speeds up access-link failover |
| Two levels of spreading | The remote leaf picks a leaf for each flow, and the outer source port then spreads the packets over the spines | How Mass Withdraw speeds up access-link failover |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-aliasing-mass-withdraw
```

## Security lens

- If a remote leaf's `ecmp` setting is left at `1`, all return traffic for a dual-homed server hits one leaf while the second sits idle. That makes it easier to saturate one leaf uplink during a traffic spike or flood.
- A rogue peer that forges both kinds of Route Type 1 for `es-h1`, per-ES and per-EVI, could join `leaf3`'s aliasing ECMP group and silently siphon part of the traffic destined for `h1`. One kind alone isn't enough.
- Notice it: `show network-instance default protocols bgp routes evpn route-type 1 summary` on `leaf3` lists an unexpected next-hop VTEP for `es-h1`.
- Stop it: authenticate overlay BGP sessions and restrict which VTEPs may originate Type 1 routes for tenant ESIs.
- The same trust works in reverse. A forged withdrawal takes a healthy leaf out of the group, and RFC 7432 names spoofed withdrawals as a denial-of-service risk. Authenticating the BGP sessions makes both harder ([RFC 7432 §19](https://www.rfc-editor.org/rfc/rfc7432.html#section-19)).

## Further consideration

1. Why is Mass Withdraw (withdrawing one Route Type 1 per-ES) dramatically faster than withdrawing individual Route Type 2 MAC routes when an access switch with 2,000 virtual machines loses a link?
2. What happens to `leaf3`'s forwarding table if `leaf1` withdraws its Route Type 1 per-ES, even before `leaf1` withdraws `h1`'s Route Type 2 MAC route?
3. Aliasing spreads traffic per flow, not per packet. If a few very large flows carry most of the traffic toward `h1`, how even is the load on `leaf1` and `leaf2`, and what could you do about it?

## Reference

- [RFC 7432 §7, §7.1, §7.4, §8.2.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.1): EVPN NLRI Route Type and Length, the Ethernet A-D route layout and route key, per-ES values (MAX-ET, label 0, ESI Label extended community) (What happened); the Type 1 and Type 4 formats, used to decode the captured withdraw
- [RFC 7432 §8.2 & §8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2): EVPN Mass Withdraw (Route Type 1 per-ES) and Aliasing (Route Type 1 per-EVI)
- [RFC 7209 §4.1](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.1), [§8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8): Requirements for Ethernet VPN (A. Sajassi and others, May 2014): use every link of a server, keep flows in order, and recover in a time that doesn't depend on the number of MACs
- [RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2), [§8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4): the set of per-ES routes, and which routes a remote leaf needs before it may use a leaf
- [RFC 7432 §17.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-17.2), [§17.3](https://www.rfc-editor.org/rfc/rfc7432.html#section-17.3), [§19](https://www.rfc-editor.org/rfc/rfc7432.html#section-19): failure of a leaf, failure of its link to the server, and spoofed updates and withdrawals
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html), section EVPN Layer 2 multihoming: per-ES routes per MAC-VRF, the aliasing hash
- [Nokia SR Linux data models, v25.10.1, BGP EVPN](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp-evpn.yang): `bgp-evpn ecmp`, its default and its limit; [BGP](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): the 5-second spacing of updates and rapid withdrawal
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): the outer UDP source port as a hash of the inner headers, range 49152–65535 (Concepts fold)
- [Linux net/ipv4/inet_hashtables.c](https://github.com/torvalds/linux/blob/master/net/ipv4/inet_hashtables.c): `__inet_hash_connect`, ephemeral ports of one parity first
- Live output from this lab (SR Linux 25.10.1): unicast destinations before and after Task 1, the Type 1 routes, the per-leaf packet counts for TCP and UDP flows, the ping gap, and the captured withdraw with its timing
