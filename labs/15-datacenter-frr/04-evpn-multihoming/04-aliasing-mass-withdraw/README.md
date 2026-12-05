# Aliasing and mass withdraw on the remote leaf

## Scenario

`leaf1` and `leaf2` now run all-active Ethernet Virtual Private Network (EVPN) multihoming with preference-based Designated Forwarder (DF) election, and `leaf3` has received Route Type 1 Ethernet Auto-Discovery (A-D) updates from both leaves. In this lab you look at how `leaf3` spreads `h2 → h1` traffic over both leaves (**aliasing**), then pull `leaf1`'s link to `h1` and watch **mass withdraw** move every Media Access Control (MAC) address on the segment to `leaf2` with one route.

| Node | Role | VXLAN Tunnel Endpoint (VTEP) address | Forwarding target for `h1` |
|------|------|--------------|----------------------------|
| `leaf3` | Remote Leaf (`h2`) | `10.255.0.13` | The segment's kernel nexthop group: `10.255.0.11` and `10.255.0.12` |
| `leaf1`, `leaf2` | Multihomed Leaves (`h1`) | `10.255.0.11`, `.12` | Both advertise Type 1 A-D for Ethernet Segment Identifier (ESI) `...:01` |

## Concepts for this lab

`leaf1` and `leaf2` are running all-active multihoming with preference-based DF election (`dc-reading-evpn-multihoming` covers the full architecture). This lab completes the picture at the remote leaf (`leaf3`) with **aliasing** and **mass withdraw**.

### How aliasing load-balances toward an Ethernet Segment

When `h1` sends an Address Resolution Protocol (ARP) request, `bond0` hashes that single frame onto *one* link, say `eth1` to `leaf1`. `leaf1` learns `h1`'s Media Access Control (MAC) address and advertises a Route Type 2 (`MAC = h1`, Ethernet Segment Identifier (ESI) `00:11:...01`, next hop `10.255.0.11`), while `leaf2` may not have seen a single frame from `h1`. `leaf2` also receives `leaf1`'s Route Type 2: because the route's ESI matches `leaf2`'s own local segment, `leaf2` programs `h1`'s MAC locally out of `bond1` rather than over Virtual Extensible LAN (VXLAN), so return traffic arriving at `leaf2` goes straight down to `h1`.

On remote leaf `leaf3`, **aliasing** (Request for Comments (RFC) 7432 §8.4) splits MAC resolution into two stages. First, `leaf3` sees that `h1`'s Route Type 2 carries a non-zero ESI, so it points `h1`'s MAC at the *segment* rather than at `10.255.0.11` alone. Second, it resolves the segment to every VTEP advertising a valid **Route Type 1 (A-D per-EVI)** for the VXLAN Network Identifier (VNI) (`10.255.0.11` and `10.255.0.12`), building a two-VTEP Equal-Cost Multi-Path (ECMP) group even though `leaf2` never advertised `h1`'s MAC.

### Aliasing in FRR: a kernel nexthop group

FRR does aliasing by default; there is nothing to switch on (SR Linux needs `ecmp 2` on the remote leaf). Zebra builds it from Linux **nexthop objects**:

- one nexthop per remote VTEP (`id 268435458 via 10.255.0.11 ... fdb`),
- one **group** per Ethernet Segment holding the segment's VTEPs (`id 536870913 group 268435458/268435459 fdb`),
- and the VXLAN forwarding entry for each MAC behind the segment points at the group (`aa:c1:ab:eb:d4:8b nhid 536870913`), not at one VTEP.

The kernel hashes each flow onto one member of the group, so different flows from `h2` reach `h1` through different leaves.

### How mass withdraw achieves fast access-link failover

If `leaf1–h1` fails on a switch hosting thousands of virtual machines, withdrawing each Route Type 2 MAC one by one takes seconds and leaves `leaf3` blackholing traffic until every withdrawal arrives. With **mass withdraw** (RFC 7432 §8.2), the moment `bond1` on `leaf1` goes down, `leaf1` withdraws its **single Route Type 1 (A-D per-ES)** (Ethernet Tag `4294967295`) for the segment. As soon as `leaf3` receives that one Border Gateway Protocol (BGP) withdrawal, zebra removes `10.255.0.11` from the segment's nexthop group: one kernel update that moves every MAC behind the segment onto `leaf2` at once, before any per-MAC Route Type 2 change arrives. In this lab the Type 2 route for `h1` does not change at all: it still names the segment, and the segment now has one member.

In the data plane, aliasing works with underlay ECMP. When `h2` opens four parallel `iperf3` Transmission Control Protocol (TCP) streams toward `h1`, `leaf3` hashes each flow onto one of the two VTEPs in the group, and each VXLAN packet's outer User Datagram Protocol (UDP) source port spreads traffic across both spines too.

### Reading the output in this lab

`show evpn mac vni 10010` on `leaf3`:

| Column | Single-homed MAC (`h2`) | Multihomed aliased MAC (`h1`) |
|---|---|---|
| `Type` | `local` | `remote` |
| `Intf/Remote ES/VTEP` | `eth3` | `00:11:11:11:11:11:11:11:11:01`: the segment, not a VTEP |

`show evpn es detail` on `leaf3` lists the segment's `VTEPs` and its `Nexthop group`; `ip nexthop show` shows the same group in the kernel. Seeing the ESI instead of a single VTEP address is the direct proof that `leaf3` forwards through the aliased segment.

## Before you start

- `dc-evpn-multihoming-df-election-frr`: preference-based DF election on the segment.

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

Ids `23`, `25` and `29` are the underlay: the two spines and their ECMP group for the routes to the other loopbacks. The `fdb` ones are the overlay: one per remote VTEP and the segment's group of both. Run **Multi-flow aliasing test h2 → h1 (4 flows, 5 s)** from **Tests** to send four flows through it.

```show
title: Aliasing ECMP and mass withdraw failover
text: Simulate shows leaf3 hashing h2 → h1 flows across both leaf1 and leaf2, then shifting all traffic to leaf2 on a single Type 1 per-ES withdrawal.
simulate:
  - {path: [h2, leaf3, spine1, leaf1, h1], label: "Flow A → leaf1", at: 0, color: "#e8590c"}
  - {path: [h2, leaf3, spine2, leaf2, h1], label: "Flow B → leaf2", at: 0.4, color: "#2b8a3e"}
  - {path: [leaf1, spine1, leaf3], label: "WITHDRAW Type 1 per-ES", at: 2.2, color: "#c92a2a"}
  - {path: [h2, leaf3, spine2, leaf2, h1], label: "All flows → leaf2", at: 3.4, color: "#2b8a3e"}
```

**Predict.** If `leaf1`'s link to `h1` goes down, which single EVPN route does `leaf1` withdraw? What happens to `h1`'s MAC entry on `leaf3`: is it withdrawn, re-advertised, or left alone? What changes in `ip nexthop show` on `leaf3`?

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

Before the failure, `leaf3` already aliased: `h1`'s MAC pointed at the Ethernet Segment, and the segment's kernel nexthop group held both `10.255.0.11` and `10.255.0.12`. When `leaf1`'s `eth3` went down, `bond1` on `leaf1` lost its only member and `leaf1` withdrew its one Route Type 1 per-ES (`[1]:[4294967295]:...`, Route Distinguisher (RD) `10.255.0.11:3`). That single withdrawal made zebra on `leaf3` drop `10.255.0.11` from the group (**mass withdraw**, RFC 7432 §8.2). `h1`'s MAC entry did not change at all: it still names the segment, so every MAC on the segment moved in that one update. `h1`'s bond lost `eth1` and kept sending on `eth2`, and `h2`'s ping carried on through `leaf2`.

Notice that `leaf1`'s per-EVI route (`10.255.0.11:2`) is still there. FRR treats the per-ES route as the segment's liveness signal: without it, a VTEP's per-EVI route no longer counts for aliasing.

> **Restore it (optional).** `ip link set eth3 up` on `leaf1` brings the link back. Within a few seconds `bond1` and the Link Aggregation Control Protocol (LACP) recover, `leaf1` re-advertises its per-ES route, and `ip nexthop show` on `leaf3` lists both VTEPs in the group again. The **Checks** panel expects the failed state, so run it first.

<details class="deeper"><summary>Going deeper: what FRR does on the failed leaf</summary>

On `leaf1`, `show evpn es` still lists the segment (`bond1` exists), but its bond is down, so it advertises no per-ES route and takes no part in DF election; `leaf2` is now the segment's only member and DF. If instead `leaf1` had lost both *uplinks* (`eth1` and `eth2`, marked `evpn mh uplink`), zebra would have put `bond1` into protodown itself, so `h1` would stop sending to an isolated leaf.

</details>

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

## Reference

- [RFC 7432 §8.2 & §8.4](https://www.rfc-editor.org/rfc/rfc7432#section-8.2): EVPN Mass Withdraw (Route Type 1 per-ES) and Aliasing (Route Type 1 per-EVI)
- [FRR 10.4 user guide: EVPN multihoming](https://docs.frrouting.org/en/latest/evpn.html#evpn-multihoming): Ethernet Segment nexthop groups and uplink tracking
- [Linux `ip-nexthop` manual](https://man7.org/linux/man-pages/man8/ip-nexthop.8.html): nexthop objects and groups, including `fdb` nexthops
