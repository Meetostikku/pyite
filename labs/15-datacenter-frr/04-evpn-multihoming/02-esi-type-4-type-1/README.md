# Ethernet Segment Identifier, Route Type 4, and Route Type 1

## Scenario

`h1`'s Link Aggregation Control Protocol (LACP) bond `bond0` now has both uplinks active across `leaf1` and `leaf2`, yet neither leaf knows it shares `h1` with the other. In this lab you give `bond1` on both leaves a shared **Ethernet Segment Identifier (ESI)** and watch Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN) advertise Route Type 4 and Route Type 1 across the fabric.

| Node | Role | Ethernet Segment interface | ESI |
|------|------|------------------|-----|
| `leaf1` (`10.255.0.11`) | Multihomed Leaf 1 | `bond1` | `00:11:11:11:11:11:11:11:11:01` |
| `leaf2` (`10.255.0.12`) | Multihomed Leaf 2 | `bond1` | `00:11:11:11:11:11:11:11:11:01` |
| `leaf3` (`10.255.0.13`) | Remote Leaf (`h2`) | — | Imports Type 1 A-D routes |

## Concepts for this lab

In lab 1 you brought up LACP `bond1` across `leaf1` and `leaf2` (`dc-reading-evpn-multihoming` covers the full EVPN multihoming architecture). Here you make `bond1` an **Ethernet Segment (ES)** so BGP EVPN can coordinate `leaf1`, `leaf2`, and remote leaf `leaf3`.

### The 10-byte ESI and EVPN Route Types 4 and 1

Every multihomed access link gets a globally unique 10-byte **ESI** (Request for Comments (RFC) 7432 §5): a 1-byte ESI Type followed by 9 identifier bytes. Here we configure a manual Type `0` ESI (`00:11:11:11:11:11:11:11:11:01`, where the leading `00` means operator-assigned). Type `1` derives it from the LACP system Media Access Control (MAC) address and key, Type `3` from a system MAC plus a number (FRR's `evpn mh es-sys-mac` with a numeric `es-id`), and all zeros means a single-homed port. FRR runs every Ethernet Segment all-active. Configuring the ES triggers two EVPN route types that coordinate the multihomed pair and all remote leaves (RFC 7432 §8).

**EVPN Route Type 4, the Ethernet Segment (ES) Route** (RFC 7432 §8.1), is tagged with an **ES-Import Route Target (RT)** taken from bytes 1–6 of the ESI (`11:11:11:11:11:11`). Because **only** leaves attached to that ESI import that ES-Import RT, `leaf1` and `leaf2` discover each other for Designated Forwarder (DF) election and **Local Bias** split horizon (RFC 8365 §8.3.1: `leaf2` must not send a Broadcast, Unknown Unicast, and Multicast (BUM) frame that arrived over Virtual Extensible LAN (VXLAN) from peer VXLAN Tunnel Endpoint (VTEP) `10.255.0.11` back down `bond1`, because `leaf1` already delivered it locally). `leaf3` ignores Type 4.

**EVPN Route Type 1, the Ethernet Auto-Discovery (A-D) Route** (RFC 7432 §8.2, §8.4), is imported by remote leaves like `leaf3` in two flavors. **A-D per-ES** (Ethernet Tag `4294967295`, all ones) carries the ESI Label extended community with the Single-Active bit clear (all-active) and enables **Mass Withdraw**: withdrawing this one route invalidates every MAC behind the segment at once. **A-D per-EVI** (Ethernet Tag `0`, sent per VXLAN Network Identifier (VNI), here `10010`) tells `leaf3` that both `leaf1` and `leaf2` can reach the segment in MAC-VRF `tenant-a`, which enables **Aliasing** (lab 4).

The ESI also ties Route Type 2 MAC learning into multihoming. Once the ES is up, any MAC learned on `bond1` (such as `h1`'s) is advertised in Route Type 2 with the ESI instead of all zeros. When `leaf2` receives that Route Type 2 and sees its own local ESI, it programs `h1` locally out of `bond1` instead of over VXLAN; `leaf3` points the MAC at the segment rather than at one VTEP.

```figure
type: header
title: EVPN Route Type 1, Ethernet Auto-discovery (RFC 7432 §7.1)
fields:
  - {name: Route Type, bits: 8, value: 1, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 25, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:11:11:11:11:11:11:11:11:01", highlight: true, about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, about: "A VLAN tag, or all ones (the maximum value) for a per-segment route (RFC 7432 §8.2)"}
  - {name: MPLS Label, bytes: 3, about: "Label used for aliasing; zero for a per-segment route (RFC 7432 §8.2)"}
```

### How FRR turns a bond into an Ethernet Segment

FRR configures multihoming on the interface, in zebra:

```text
interface bond1
 evpn mh es-id 00:11:11:11:11:11:11:11:11:01
interface eth1
 evpn mh uplink
interface eth2
 evpn mh uplink
```

`evpn mh es-id` names the segment. `evpn mh uplink` marks the spine-facing interfaces for **uplink tracking**: if all of them go down, zebra puts `bond1` into protodown so `h1` stops using this leaf. The leaves also carry `evpn mh startup-delay 10` from the start: after zebra starts, it holds every Ethernet Segment port in protodown for that long (the default is 180 seconds) so that BGP can converge before the host sends traffic. Ten seconds keeps the lab quick.

The Linux kernel does not implement EVPN multihoming's data plane on its own: DF filtering, split horizon and MACs behind a remote segment need help. PYITE's FRR image runs a small helper (`pyite-evpn-mh.sh`) that reads FRR's segment state and installs the matching `tc` filters and forwarding entries. On a hardware switch the switching chip does this; you will see the filters in the next lab.

### Reading the output in this lab

`show bgp l2vpn evpn route type es` on `spine1` lists **two** Type 4 routes with the same ESI and different originator addresses:

```text
 *>  [4]:[00:11:11:11:11:11:11:11:11:01]:[32]:[10.255.0.11]
                    ET:8 ES-Import-Rt:11:11:11:11:11:11 DF: (alg: 2, pref: 32767)
```

`[4]:[ESI]:[32]:[originator IP]` is the route; `ES-Import-Rt` is the import route target; `DF: (alg: 2, pref: 32767)` advertises the leaf's DF election algorithm and preference (next lab).

`show bgp l2vpn evpn route type ead` on `leaf3`, route keys `[1]:[Ethernet Tag]:[ESI]:[32]:[0.0.0.0]:[0]`:

| Ethernet Tag | Flavor | What it carries |
|---|---|---|
| `4294967295` | A-D per-ES | `ESI-label-Rt:AA` (all-active); withdrawing it is the mass withdraw |
| `0` | A-D per-EVI | Route target `65500:10010` of the VNI; enables aliasing |

`show evpn es` on a leaf: `Type` `L` local, `R` remote (a peer also has it), `N` non-DF; `VTEPs` lists the other leaves on the segment.

## Before you start

- `dc-evpn-multihoming-mc-lag-no-peer-link-frr`: multi-chassis LACP `bond1` across `leaf1` and `leaf2`.

See the problem first: `leaf3` has `h1`'s MAC against one VTEP, and its sequence number (`Seq #'s`) has already counted moves between the two leaves.

```on:leaf3
show evpn mac vni 10010
```

```text
MAC               Type   Flags Intf/Remote ES/VTEP            VLAN  Seq #'s
aa:c1:ab:53:f3:4e local        eth3                                 0/0
aa:c1:ab:eb:d4:8b remote       10.255.0.11                          0/2
```

`aa:c1:ab:eb:d4:8b` is `h1`'s bond MAC; `aa:c1:ab:53:f3:4e`, learned locally on `eth3`, is `h2`. Your MACs will differ.

## How EVPN coordinates two independent leaves

Watch how Route Type 4 stays scoped between `leaf1` and `leaf2` while Route Type 1 propagates to `leaf3`:

```show
title: EVPN Route Type 4 and Type 1 signaling for the h1 segment
text: Simulate shows leaf1 and leaf2 auto-discovering each other via Type 4 and advertising Type 1 A-D routes to leaf3.
simulate:
  - {path: [leaf1, spine1, leaf2], label: "Type 4 ES (ESI ...:01)", at: 0, color: "#1c7ed6"}
  - {path: [leaf2, spine1, leaf1], label: "Type 4 ES (ESI ...:01)", at: 0.5, color: "#1c7ed6"}
  - {path: [leaf1, spine1, leaf3], label: "Type 1 A-D (per-ES + per-EVI)", at: 1.6, color: "#2b8a3e"}
  - {path: [leaf2, spine1, leaf3], label: "Type 1 A-D (per-ES + per-EVI)", at: 2.1, color: "#2b8a3e"}
```

**Predict.** Once the segment is configured on `leaf1` and `leaf2`, which nodes will import the Route Type 4 (ES) routes: `leaf1` and `leaf2` only, or `leaf3` as well? What about Route Type 1 (A-D)?

**Task 1.** On both `leaf1` and `leaf2`, make `bond1` Ethernet Segment `00:11:11:11:11:11:11:11:11:01`, and mark `eth1` and `eth2` as multihoming uplinks.

```on:leaf1
configure terminal
interface bond1
 evpn mh es-id 00:11:11:11:11:11:11:11:11:01
exit
interface eth1
 evpn mh uplink
exit
interface eth2
 evpn mh uplink
exit
end
```

```on:leaf2
configure terminal
interface bond1
 evpn mh es-id 00:11:11:11:11:11:11:11:11:01
exit
interface eth1
 evpn mh uplink
exit
interface eth2
 evpn mh uplink
exit
end
```

Check the segment on `leaf1`:

```on:leaf1
show evpn es
show evpn es detail
```

```text
Type: B bypass, L local, R remote, N non-DF
ESI                            Type ES-IF                 VTEPs
00:11:11:11:11:11:11:11:11:01  LR   bond1                 10.255.0.12

ESI: 00:11:11:11:11:11:11:11:11:01
 Type: Local,Remote
 Interface: bond1
 State: up
 Bridge port: yes
 Ready for BGP: yes
 VNI Count: 1
 MAC Count: 1
 DF status: df
 DF preference: 32767
 Nexthop group: 536870913
 VTEPs:
     10.255.0.12 df_alg: preference df_pref: 32767 nh: 268435458
```

Inspect Route Type 4 on `spine1` and Route Type 1 on `leaf3`:

```on:spine1
show bgp l2vpn evpn route type es
```

```text
Route Distinguisher: 10.255.0.11:3
 *>  [4]:[00:11:11:11:11:11:11:11:11:01]:[32]:[10.255.0.11]
                    10.255.0.11                   100      0 i
                    ET:8 ES-Import-Rt:11:11:11:11:11:11 DF: (alg: 2, pref: 32767)
Route Distinguisher: 10.255.0.12:3
 *>  [4]:[00:11:11:11:11:11:11:11:11:01]:[32]:[10.255.0.12]
                    10.255.0.12                   100      0 i
                    ET:8 ES-Import-Rt:11:11:11:11:11:11 DF: (alg: 2, pref: 32767)
```

```on:leaf3
show bgp l2vpn evpn route type ead
```

```vendors
eos:
  cmd: |
    show bgp evpn route-type ethernet-segment
    show bgp evpn route-type auto-discovery
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```text
Route Distinguisher: 10.255.0.11:2
 *>  [1]:[0]:[00:11:11:11:11:11:11:11:11:01]:[32]:[0.0.0.0]:[0]
                    10.255.0.11              0    100      0 i
                    RT:65500:10010 ET:8
Route Distinguisher: 10.255.0.11:3
 *>  [1]:[4294967295]:[00:11:11:11:11:11:11:11:11:01]:[32]:[0.0.0.0]:[0]
                    10.255.0.11              0    100      0 i
                    RT:65500:10010 ET:8 ESI-label-Rt:AA
...
Displayed 4 prefixes (8 paths) (of requested type)
```

Four routes (two per leaf, each reflected by both spines, so 8 paths). Now `leaf3`'s view of the segment and of `h1`'s MAC:

```on:leaf3
show evpn es detail
show evpn mac vni 10010
```

```text
ESI: 00:11:11:11:11:11:11:11:11:01
 Type: Remote
 Interface: -
 Ready for BGP: no
 VNI Count: 0
 MAC Count: 1
 DF preference: 0
 Nexthop group: 536870913
 VTEPs:
     10.255.0.11 nh: 268435458
     10.255.0.12 nh: 268435459

MAC               Type   Flags Intf/Remote ES/VTEP            VLAN  Seq #'s
aa:c1:ab:53:f3:4e local        eth3                                 0/0
aa:c1:ab:eb:d4:8b remote       00:11:11:11:11:11:11:11:11:01        5/4
```

Finally, ping `h2` from `h1`:

```bash on:h1
ping -c 4 -W 1 192.168.10.20
```

### What happened

Both `leaf1` and `leaf2` originated Route Type 4 (ES) and Route Type 1 (A-D) for `00:11:11:11:11:11:11:11:11:01`. Only `leaf1` and `leaf2` imported each other's Type 4 routes (matching the ES-Import RT; `leaf1` lists `leaf2` as the segment's other VTEP), while `leaf3` imported both leaves' Type 1 routes and built a remote segment with both VTEPs. `h1`'s Type 2 MAC route now carries the ESI instead of all zeros, so `leaf3` lists `h1` against the segment rather than one leaf: the MAC no longer moves when `h1` hashes a flow to the other link.

<details class="deeper"><summary>Going deeper: VXLAN split horizon and FRR's nexthop groups</summary>

For split horizon, VXLAN EVPN uses **Local Bias** (RFC 8365 §8.3.1): when a BUM VXLAN packet arrives from a peer VTEP (`10.255.0.11`) sharing the same ESI, `leaf2` never forwards it back out `bond1`. Multiprotocol Label Switching (MPLS)-based EVPN uses the ESI label for this instead (RFC 7432 §8.3); VXLAN has no label stack to carry it, so the outer source address does the job.

The `Nexthop group: 536870913` in `show evpn es detail` is a Linux kernel nexthop group (see `ip nexthop show`), one per segment. Zebra points every MAC behind the segment at it, so changing the group's members moves all those MACs at once. Lab 4 uses that.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-esi-type-4-type-1-frr
```

## Security lens

- Assigning the same ESI accidentally to two *different* servers on different racks causes EVPN to treat them as one multihomed host, misdirecting traffic between unrelated servers.
- Notice it: `show bgp l2vpn evpn route type es` on a spine shows an unexpected leaf VTEP originating the same ESI.
- Stop it: derive ESIs deterministically (Type 1 from the LACP system MAC, or Type 3 from `es-sys-mac` and a number) or generate unique Type 0 ESIs from your inventory source of truth.

## Further consideration

1. If `h1` hashes all its outbound traffic up `leaf1` (`eth1`), how does `leaf2` learn `h1`'s MAC address so it can forward return traffic locally out `bond1` without tromboning back across the spines?
2. Why does VXLAN EVPN use Local Bias (outer source VTEP address) for split horizon instead of the Multiprotocol Label Switching (MPLS) ESI label defined in RFC 7432 §8.3?

## Reference

- [RFC 7432 §8.1–§8.4](https://www.rfc-editor.org/rfc/rfc7432#section-8.1): EVPN Route Type 4 (ES), Route Type 1 (Ethernet A-D per-ES and per-EVI), and split horizon
- [RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365#section-8.3.1): Local Bias split-horizon filtering for VXLAN EVPN multihoming
- [FRR 10.4 user guide: EVPN multihoming](https://docs.frrouting.org/en/latest/evpn.html#evpn-multihoming): `evpn mh es-id`, `evpn mh uplink`, `evpn mh startup-delay`
