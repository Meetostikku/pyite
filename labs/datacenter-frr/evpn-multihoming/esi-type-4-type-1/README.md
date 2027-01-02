# Ethernet Segment Identifier, Route Type 4, and Route Type 1

## Introduction

**Multihoming in brief.** A dual-homed server bundles one cable to each of two leaves, and the two
leaves answer it as one switch. The first lab of this series,
`dc-evpn-multihoming-mc-lag-no-peer-link`, tells where the idea came from and builds the bundle.

**The problem: two leaves that don't know each other.** The bundle fools the server, but it tells
the leaves nothing about each other. A remote leaf sees the server claimed by one leaf and then by
the other, as if it kept moving, and a broadcast can reach the server twice. The leaves need a
shared name for the link, the Ethernet Segment Identifier (ESI), and Ethernet Virtual Private
Network (EVPN) routes that announce it
([Request for Comments (RFC) 7432 §5](https://www.rfc-editor.org/rfc/rfc7432.html#section-5)).

**Where it came from.** The requirements for EVPN came out in May 2014 as RFC 7209, from authors at Cisco, Arktan, AT&T, Verizon, Alcatel-Lucent and Bloomberg. Two of them shaped this lab: a shared server without a dedicated link between the leaves, and a recovery time that doesn't grow with the number of Media Access Control (MAC) addresses. The second was there because virtual machines were driving that number up ([RFC 7209 §8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8)).

**Where this lab fits.** This is the second of four labs in the EVPN multihoming series of the data
center module. You give both leaves' links the same ESI and watch EVPN Route Types 4 and 1 cross the
fabric. Next, `dc-evpn-multihoming-df-election` uses Route Type 4 to pick one forwarder, and
`dc-evpn-multihoming-aliasing-mass-withdraw` uses Route Type 1.

## Before you start

- `dc-evpn-multihoming-mc-lag-no-peer-link-frr`: multi-chassis Link Aggregation Control Protocol (LACP) `bond1` across `leaf1` and `leaf2`. You should know how a server's bond treats two leaves as one LACP partner, and why its Media Access Control (MAC) address still moves between them.
- From the lessons on the Layer 2 overlay: a leaf advertises a server's MAC address in Route Type 2, and a route target decides which leaves import a route.

## Scenario

`h1`'s LACP bond `bond0` now has both uplinks active, one to `leaf1` and one to `leaf2`. Yet neither leaf knows it shares `h1` with the other. In this lab you give `bond1` on both leaves a shared **Ethernet Segment Identifier (ESI)** and watch Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN) advertise Route Type 4 and Route Type 1 across the fabric.

| Node | Role | Ethernet Segment interface | ESI |
|------|------|------------------|-----|
| `leaf1` (`10.255.0.11`) | Multihomed Leaf 1 | `bond1` | `00:11:11:11:11:11:11:11:11:01` |
| `leaf2` (`10.255.0.12`) | Multihomed Leaf 2 | `bond1` | `00:11:11:11:11:11:11:11:11:01` |
| `leaf3` (`10.255.0.13`) | Remote Leaf (`h2`) | — | Imports Type 1 Ethernet Auto-Discovery (A-D) routes |

## Concepts for this lab

In lab 1 you brought up LACP `bond1` on `leaf1` and `leaf2`. Here you make `bond1` an **Ethernet Segment (ES)**, so BGP EVPN can coordinate `leaf1`, `leaf2` and remote leaf `leaf3`. (`dc-reading-evpn-multihoming` covers the full EVPN multihoming architecture.)

### The 10-byte ESI and EVPN Route Types 4 and 1

**The plain idea.** Each leaf needs a name for "my link to `h1`" that the other leaf recognizes as the same link. That name is the **ESI** (Request for Comments (RFC) 7432 §5). Configure the same ESI on both leaves, and BGP EVPN can tell every leaf which leaves share the link.

**What goes wrong without it.** The bond makes the server see one switch, but it tells the leaves nothing about each other. When h1's traffic lands first on leaf1 and then on leaf2, leaf3 sees one host claimed by one leaf and then by the other, as if it kept moving. A broadcast from h2 reaches both leaves, both pass it on, and h1 gets it twice. The shared name lets the rest of the fabric treat the two links as one.

**Why a name and some BGP routes, and no cable between the leaves?** The written requirements for EVPN say that sharing a server must work without a dedicated link between the leaves. Leaves of one group may stand in different places, and there such a link costs too much to be attractive ([RFC 7209 §4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3)).

The trade is that the leaves have no private line. All they know about each other arrives through the spines, in BGP.

**The value.** Each multihomed access link gets its own 10-byte ESI, unique across the network: a 1-byte ESI Type, then 9 identifier bytes. This lab uses a manual Type `0` ESI, `00:11:11:11:11:11:11:11:11:01`; the leading `00` means operator-assigned. Type `1` is derived from the LACP system Media Access Control (MAC) address and key. Type `3` comes from a system MAC plus a number; FRRouting (FRR) builds it from `evpn mh es-sys-mac` and a numeric `es-id`. All zeros means a single-homed port.

FRR runs every Ethernet Segment all-active. Configuring the ES makes the leaves advertise two route types that coordinate the pair and every remote leaf (RFC 7432 §8).

**Why let the operator choose the value?** An automatic value needs something that both leaves can see and no other segment shares, such as the server's LACP identity. RFC 7432 allows each automatic type only where the result is unique. For a server the operator doesn't manage, it requires a configured value that is unique across the network ([RFC 7432 §5](https://www.rfc-editor.org/rfc/rfc7432.html#section-5)).

The price of a hand-set value is that nobody checks it for you. With a system MAC and a number, FRR builds the value for you, but you still have to give both leaves the same pair ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)).

**Route Type 4, the Ethernet Segment (ES) route** (RFC 7432 §8.1), finds the peer. It is tagged with an **ES-Import Route Target (RT)** taken from bytes 1–6 of the ESI: `11:11:11:11:11:11`. The RT says who the route is for: **only** the leaves attached to that ESI.

FRR sends it, but on receipt it compares the full 10-byte ESI in the route instead, so that a route for one segment is never taken in for another ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn.c), read, not run). Either way `leaf1` and `leaf2` discover each other, and `leaf3` ignores Type 4.

**Why a Route Target of its own?** RFC 7432 requires that only the leaves attached to the segment import this route, so each builds its import filter from the ESI and nobody has to configure it ([RFC 7432 §8.1.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.1.1)).

The lesson's own reasoning: the tenant's normal Route Target would bring the route to every leaf that serves the tenant, though only the leaves on the segment can use it. A Route Target has room for six bytes of value, and the automatic ESI types place a MAC address there ([RFC 7432 §7.6](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.6)).

The two leaves need each other for two jobs. One is Designated Forwarder (DF) election, the next lab. The other is **Local Bias** split horizon (RFC 8365 §8.3.1). Say a Broadcast, Unknown Unicast, and Multicast (BUM) frame reaches `leaf2` over Virtual Extensible LAN (VXLAN) from its peer VXLAN Tunnel Endpoint (VTEP) `10.255.0.11`. `leaf2` must not send it back down `bond1`, because `leaf1` already delivered it locally.

**Why judge a frame by who sent it?** EVPN was first written for Multiprotocol Label Switching (MPLS). There, the sending leaf adds a label that names the segment a broadcast came from. The VXLAN header carries no such label, so the receiving leaf looks at the outer source address instead.

One address per leaf is then enough, rather than one per segment on every leaf. The cost falls on the first leaf. It must deliver a host's broadcast to all its own local segments itself, whether or not it is their DF ([RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1)).

**Route Type 1, the Ethernet Auto-Discovery (A-D) route** (RFC 7432 §8.2, §8.4), tells the remote leaves. `leaf3` imports it in two flavors:

- **A-D per-ES** (Ethernet Tag `4294967295`, all ones). It carries the ESI Label extended community with the Single-Active bit clear (all-active). It enables **mass withdraw**: with one tenant, as here, withdrawing this one route tells every remote leaf to stop using the sender for all the MACs behind the segment at once.
- **A-D per-EVI**, one per EVPN Instance (EVI) (Ethernet Tag `0`, sent per VXLAN Network Identifier (VNI), here `10010`). It tells `leaf3` that both `leaf1` and `leaf2` can reach the segment in MAC-VRF `tenant-a`. That enables **aliasing** in lab 4.

**Why two flavors?** ES stands for Ethernet Segment and EVI for one tenant's network. The two routes answer different questions.

- **Per-ES: what if the link fails?** Without this route, a leaf that lost its link would have to withdraw its Type 2 routes one by one, and recovery would take longer the more hosts there were. With it, one message is enough.

  leaf3 drops leaf1 from the segment and carries on through leaf2. The MAC entries become invalid only if no other leaf advertises the segment ([RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2)). The requirements for EVPN had asked for a recovery time that doesn't depend on the number of MAC addresses ([RFC 7209 §8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8)).
- **Per-EVI: who else can reach it?** A bond picks a link by hashing, so one leaf alone may learn h1's MAC address. leaf3 would then send everything there. With this route the other leaf says "I reach that segment too", even if it has learned nothing there ([RFC 7432 §8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4)).

The two can arrive in either order. A remote leaf must not forward on the per-EVI route until it also has the per-ES routes. RFC 7432 requires the per-ES route and leaves the per-EVI one optional ([RFC 7432 §8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4) for the forwarding rule, [§8.2.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2.1) for the required route, [§8.4.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4.1) for the optional one). Some vendors don't send it, so FRR has a setting to work without it ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)).

**Route Type 2 carries the ESI too.** Once the ES is up, any MAC learned on `bond1`, such as `h1`'s, is advertised in Route Type 2 with the ESI instead of all zeros. When `leaf2` receives that route, it sees its own local ESI. So it programs `h1` locally out of `bond1` instead of over VXLAN. `leaf3` points the MAC at the segment rather than at one VTEP.

```show
title: Type 4 finds the peer, Type 1 tells leaf3
text: Simulated. bond1 on leaf1 and leaf2 becomes ES 00:11:11:11:11:11:11:11:11:01.
tables:
  "leaf3: VTEPs for ESI ...:01":
    columns: [VTEP, from]
    rows: []
simulate:
  - caption: leaf1 sends a Type 4 route with an ES-Import RT built from 11:11:11:11:11:11. The spines reflect it to both other leaves.
    send:
      - {path: [leaf1, spine1, leaf2], label: "type 4 · ES-Import RT", color: "#1c7ed6"}
      - {path: [leaf1, spine1, leaf3], label: "type 4 · ES-Import RT", color: "#1c7ed6", at: 0.2}
  - caption: Only leaves with that ESI keep the route. leaf2 learns leaf1 shares the segment; leaf3 ignores the route. leaf2's Type 4 does the same the other way.
    ports: {leaf2:eth1: {text: peer found, tone: ok}, leaf3:eth1: {text: ignored, tone: muted}}
    send: [{path: [leaf2, spine2, leaf1], label: "type 4 · ES-Import RT", color: "#1c7ed6"}]
  - caption: Both leaves send Type 1 A-D routes, per ES (tag 4294967295) and per EVI (VNI 10010). These carry the VNI's RT 65500:10010, so leaf3 imports them.
    send:
      - {path: [leaf1, spine1, leaf3], label: "type 1 A-D · ESI ...:01", color: "#2b8a3e"}
      - {path: [leaf2, spine2, leaf3], label: "type 1 A-D · ESI ...:01", color: "#2b8a3e", at: 0.3}
    tables: {"leaf3: VTEPs for ESI ...:01": {set: [[10.255.0.11, type 1], [10.255.0.12, type 1]]}}
  - caption: Now h1's MAC is advertised in Type 2 with the ESI. leaf2 sees its own ESI and programs h1 out bond1 locally; leaf3 points h1 at the segment, not at one VTEP.
    send: [{path: [leaf1, spine1, leaf3], label: "type 2 · h1 · ESI ...:01", color: "#1c7ed6"}]
```

```figure
type: header
title: EVPN Route Type 1, Ethernet Auto-discovery
note: "Layout from RFC 7432 §7.1."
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

- `evpn mh es-id` names the segment.
- `evpn mh uplink` marks the spine-facing interfaces for **uplink tracking**. If all of them go down, zebra puts `bond1` into protodown, so `h1` stops using this leaf.
- `evpn mh startup-delay 10` is on the leaves from the start. After zebra starts, it holds every Ethernet Segment port in protodown for that long, so that BGP can converge before the host sends traffic. The default is 180 seconds; ten keeps the lab quick.

Both settings guard against the same trap: a leaf whose link to the server is up while it can't reach the fabric. The server can't see that, so it would keep sending traffic into a dead end ([FRR BGP guide](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming)).

The startup delay also runs again when the first uplink returns after all of them were down, and its default is set in the code ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c), read, not run). The cost is time: while the port is held down, h1 has only its other link.

```show
title: Uplink tracking and the startup delay, both via protodown
text: Simulated. leaf1's bond1 with evpn mh uplink on eth1 and eth2.
start:
  ports: {leaf1:eth3: {text: "protodown · startup", tone: warn}}
simulate:
  - caption: After zebra starts, bond1 is held in protodown for the startup delay, 10 seconds here, so BGP can converge before h1 sends traffic to leaf1.
  - caption: The delay passes and bond1 comes up. h1 bundles both links.
    ports: {leaf1:eth3: {text: ES active, tone: ok}}
    send: [{from: h1, to: leaf1, label: "flow A", color: "#e8590c"}]
  - caption: Later both uplinks, eth1 and eth2, fail. leaf1 can't reach the fabric, so zebra puts bond1 into protodown and h1's link to leaf1 goes down.
    links: {leaf1:eth1: down, leaf1:eth2: down, leaf1:eth3: down}
    ports: {leaf1:eth3: {text: protodown, tone: bad}}
  - caption: h1 sends everything via leaf2 instead of into an isolated leaf.
    send: [{path: [h1, leaf2, spine1, leaf3, h2], label: "flow A · via leaf2", color: "#e8590c"}]
```

FRR's Linux netlink provider ignores the bridge-port update that carries the DF decision ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/kernel_netlink.c), read, not run), so DF filtering and split horizon need help. So do MACs behind a remote segment, because the kernel rejects the dynamic entries zebra installs for them (the helper's own header comments say so).

PYITE's FRR image runs a small helper (`pyite-evpn-mh.sh`) that reads FRR's segment state and installs the matching `tc` filters and forwarding entries. On a hardware switch the switching chip does this; you will see the filters in the next lab.

<details class="deeper"><summary>Going deeper: the six ESI types, the Type 4 route and the ESI Label community</summary>

The ESI only has to be the same on every leaf of one segment and different from every other segment; the type byte just says how the 9-byte value was made. RFC 7432 §5 defines six types:

| Type | Value built from | Notes |
|---|---|---|
| 0 | 9 bytes the operator chooses | Used in this lab; uniqueness is your job |
| 1 | The server's LACP system MAC (6) + port key (2) + `00` | Auto-derived; both leaves see the same LACP partner, so they agree |
| 2 | Root bridge MAC (6) + priority (2) + `00`, when the segment is a Spanning Tree network | |
| 3 | A system MAC (6) + a 3-byte local number | FRR's `es-sys-mac` plus `es-id` |
| 4 | Router ID (4) + a 4-byte local number | |
| 5 | Autonomous System (AS) number (4) + a 4-byte local number | |

All zeros means single-homed and all `FF` is reserved.

**The Type 4 route** (RFC 7432 §7.4) is 23 bytes for IPv4: Route Distinguisher (8), ESI (10), Internet Protocol (IP) Address Length (1, value 32) and the Originating Router's IP Address (4), the leaf's VTEP address. That address is the value DF election later sorts.

The **ES-Import Route Target** on it (RFC 7432 §7.6) holds 6 bytes. For ESI types 1, 2 and 3 the RFC derives it automatically from the high-order 6 bytes of the ESI value; for a type 0 ESI like this lab's, the implementation chooses it. Because only 6 bytes are used, two segments can share an ES-Import RT, so a leaf may receive Type 4 routes for segments it does not have. FRR's check of the full ESI sorts those out.

**The ESI Label extended community** (RFC 7432 §7.5) rides on the per-ES Type 1 route: one flags byte whose lowest bit is Single-Active, two reserved bytes, and a 3-byte label. In Multiprotocol Label Switching (MPLS) EVPN the label is the split-horizon label; VXLAN uses local bias instead, so only the flag matters here. A remote leaf that sees Single-Active keeps the second leaf as a backup path instead of load-balancing (RFC 7432 §8.4, §14.1.1).

**Per-ES versus per-EVI Type 1.** Both use the same 25-byte layout in the figure above. The per-ES route has Ethernet Tag all ones and label 0, and it carries the route targets of every EVI on the segment so one withdrawal reaches them all; an implementation with many EVIs may split it into several per-ES routes, each carrying a subset of the targets (RFC 7432 §8.2).

The per-EVI route has Ethernet Tag 0 in a VLAN-based service and carries the VNI in its label field (RFC 8365 §5.1.3).

</details>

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

## How EVPN coordinates two independent leaves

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

Two EVPN route types let `leaf1` and `leaf2` act as one for `h1`: Route Type 4 (Ethernet Segment) and Route Type 1 (A-D).

**Predict.** Once the segment is configured on `leaf1` and `leaf2`, which nodes will import the Route Type 4 (ES) routes: `leaf1` and `leaf2` only, or `leaf3` as well? What about Route Type 1 (A-D)?

Once you have your answer, watch how Route Type 4 stays scoped between `leaf1` and `leaf2` while Route Type 1 reaches `leaf3`.

```show
title: EVPN Route Type 4 and Type 1 signaling for h1's segment
text: Step through leaf1 and leaf2 discovering each other via Type 4 and advertising Type 1 A-D routes to leaf3.
simplifies: Routes are drawn through spine1 only. The spines reflect Type 4 to every leaf too, but leaf3 doesn't have that ESI and ignores it, so those copies are not drawn.
simulate:
  - caption: leaf1 advertises a Type 4 route for ESI 00:11:11:11:11:11:11:11:11:01 on bond1. Only a leaf with the same ESI imports it, here leaf2.
    send:
      - {path: [leaf1, spine1, leaf2], label: "Type 4 ES (ESI ...:01)", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 4 (Ethernet Segment), ESI: "00:11:...:11:01", ES-Import RT: "11:11:11:11:11:11", Originator IP: 10.255.0.11}, tag: [Route type, ES-Import RT]}
  - caption: leaf2 sends its own Type 4 for the same ESI. Each now knows the other shares the segment, which they need for the Designated Forwarder election.
    send:
      - {path: [leaf2, spine1, leaf1], label: "Type 4 ES (ESI ...:01)", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 4 (Ethernet Segment), ESI: "00:11:...:11:01", ES-Import RT: "11:11:11:11:11:11", Originator IP: 10.255.0.12}, tag: [Route type, ES-Import RT]}
  - caption: leaf1 advertises Type 1 A-D routes, one per ES (Ethernet Tag 4294967295) and one per EVI (VNI 10010), carrying the VNI's Route Target 65500:10010. leaf3 imports them and learns that 10.255.0.11 reaches the segment.
    send:
      - {path: [leaf1, spine1, leaf3], label: "Type 1 A-D (per-ES + per-EVI)", color: "#2b8a3e", pdu: {proto: BGP UPDATE (EVPN), Route type: 1 (Ethernet A-D), ESI: "00:11:...:11:01", RT: "65500:10010", Next hop: 10.255.0.11}, tag: [Route type, Next hop]}
  - caption: leaf2 does the same, so leaf3 knows two VTEPs, 10.255.0.11 and 10.255.0.12, reach the same segment.
    send:
      - {path: [leaf2, spine1, leaf3], label: "Type 1 A-D (per-ES + per-EVI)", color: "#2b8a3e", pdu: {proto: BGP UPDATE (EVPN), Route type: 1 (Ethernet A-D), ESI: "00:11:...:11:01", RT: "65500:10010", Next hop: 10.255.0.12}, tag: [Route type, Next hop]}
```

To watch the BGP messages yourself, keep this card active while you configure Task 1 on `leaf1` and `leaf2`:

```show
title: BGP towards leaf3
text: Live. Keep this card active, then configure the segment on leaf1 and leaf2. Expect UPDATEs on spine1's link to leaf3 as the Type 1 and Type 2 routes arrive.
live: {link: "spine1:eth3", filter: "tcp port 179", label: "spine1–leaf3", color: "#1c7ed6"}
```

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
junos:
  cmd: |
    show route table bgp.evpn.0 match-prefix *4:*
    show evpn instance extensive
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/evpn/topics/topic-map/evpn-mh-df-election.html
ios-xe:
  cmd: |
    show bgp l2vpn evpn route-type 4
    show l2vpn evpn ethernet-segment detail
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst_standalones/Multihoming/multihoming-in-bgp-evpn-vxlan-fabric.pdf
sros:
  cmd: |
    show router bgp routes evpn eth-seg
    show router bgp routes evpn auto-disc
  doc: https://documentation.nokia.com/sr/26-7/7750-sr/books/services-configuration-reference/show-commands.html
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

Both `leaf1` and `leaf2` originated Route Type 4 (ES) and Route Type 1 (A-D) for `00:11:11:11:11:11:11:11:11:01`. Only `leaf1` and `leaf2` imported each other's Type 4 routes, because only they have that ESI configured; `leaf1` lists `leaf2` as the segment's other VTEP. `leaf3` imported both leaves' Type 1 routes and built a remote segment with both VTEPs.

`h1`'s Type 2 MAC route now carries the ESI instead of all zeros. So `leaf3` lists `h1` against the segment rather than one leaf, and the MAC no longer moves when `h1` hashes a flow to the other link.

**If the two ESIs don't match.** (The lesson's own reasoning from the rules above, not a measured run.) Neither leaf can tell that anything is wrong, because each one simply has a segment of its own. Each then elects itself DF, so h1 gets remote broadcasts twice, and leaf3 sees h1 behind two different segments. On spine1 the two Type 4 routes show different ESIs. On each leaf, the segment detail lists no other VTEP.

<details class="deeper"><summary>Going deeper: VXLAN split horizon and FRR's nexthop groups</summary>

For split horizon, VXLAN EVPN uses **Local Bias** (RFC 8365 §8.3.1): when a BUM VXLAN packet arrives from a peer VTEP (`10.255.0.11`) sharing the same ESI, `leaf2` never forwards it back out `bond1`. Multiprotocol Label Switching (MPLS)-based EVPN uses the ESI label for this instead (RFC 7432 §8.3); VXLAN has no label stack to carry it, so the outer source address does the job.

The `Nexthop group: 536870913` in `show evpn es detail` is a Linux kernel nexthop group (see `ip nexthop show`), one per segment. Zebra points every MAC behind the segment at it, so changing the group's members moves all those MACs at once. Lab 4 uses that.

</details>

```quiz
question: "Which leaves import the Type 4 routes for the segment, and why?"
choices:
  - text: "Only leaf1 and leaf2, because only they have that ESI"
    correct: true
    why: "FRR compares the ESI in the route with its own, and only leaves configured with that ESI import it."
  - text: "All three leaves, because they all import 65500:10010"
    why: "Type 4 routes carry the ES-Import RT, not the VNI's RT."
  - text: "Only the spines"
    why: "Spines reflect the routes; the segment's leaves use them to find each other."
```

```quiz
question: "Both of leaf1's uplinks fail while its link to h1 stays up. What does `evpn mh uplink` make zebra do?"
choices:
  - text: "Put bond1 into protodown, so h1 stops sending to leaf1"
    correct: true
    why: "Uplink tracking takes the segment port down when no uplink remains, so h1's bond moves its flows to leaf2."
  - text: "Withdraw h1's MAC but keep bond1 up"
    why: "Keeping bond1 up would leave h1 hashing half its flows into a leaf that can't forward them."
  - text: "Nothing; LACP will notice by itself"
    why: "LACP only sees the link to h1, which is healthy; it can't know the uplinks are gone."
```

## Summary

- An Ethernet Segment Identifier is a shared name for the links to one server. The same value on both leaves tells the fabric that they reach the same server.
- Nobody checks a hand-set value for you. If the two values differ, each leaf simply has a segment of its own.
- You gave both leaves the same identifier, and each of them then sent Route Type 4 and Route Type 1.
- Route Type 4 lets the leaves on one segment find each other. The spine passes it on, but the remote leaf has no such segment and ignores it.
- Route Type 1 goes to every leaf that serves the tenant. The per-ES route answers what happens when the link fails, and the per-EVI route says who else can reach the segment.
- The server's Route Type 2 now carries the identifier too, so the remote leaf ties its MAC address to the segment and not to one leaf, and the address stops moving.
- With local bias, a leaf never sends a broadcast from its peer leaf back down the shared segment.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Ethernet Segment Identifier (ESI) | The 10-byte name of a multihomed link, unique across the network: one type byte and nine identifier bytes | The 10-byte ESI and EVPN Route Types 4 and 1 |
| Type 0 ESI | A value the operator chooses; its uniqueness is your job | The 10-byte ESI and EVPN Route Types 4 and 1 |
| Route Type 4 | The Ethernet Segment route, by which the leaves on a segment find each other | The 10-byte ESI and EVPN Route Types 4 and 1 |
| ES-Import Route Target | The tag on a Type 4 route, taken from six bytes of the ESI, that says which leaves the route is for | The 10-byte ESI and EVPN Route Types 4 and 1 |
| A-D per-ES route | The Type 1 route for the whole segment; withdrawing it is a mass withdraw | The 10-byte ESI and EVPN Route Types 4 and 1 |
| A-D per-EVI route | The Type 1 route that says a leaf can reach the segment inside one tenant network; it enables aliasing | The 10-byte ESI and EVPN Route Types 4 and 1 |
| Local bias | Split horizon by outer source address: a leaf doesn't send a peer's broadcast back down the segment they share | The 10-byte ESI and EVPN Route Types 4 and 1 |
| Uplink tracking | Taking the server's link down when all marked spine-facing interfaces are down | How FRR turns a bond into an Ethernet Segment |
| Startup delay | The time the segment's ports are held down after a start, so that BGP can converge first | How FRR turns a bond into an Ethernet Segment |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-esi-type-4-type-1-frr
```

## Security lens

- Assigning the same ESI accidentally to two *different* servers on different racks causes EVPN to treat them as one multihomed host, misdirecting traffic between unrelated servers.
- Notice it: `show bgp l2vpn evpn route type es` on a spine shows an unexpected leaf VTEP originating the same ESI.
- Stop it: derive ESIs deterministically (Type 1 from the LACP system MAC, or Type 3 from `es-sys-mac` and a number) or generate unique Type 0 ESIs from your inventory source of truth. FRR builds only Type 3 itself; compute the others in the tool that writes the configuration.

## Further consideration

1. If `h1` hashes all its outbound traffic up `leaf1` (`eth1`), how does `leaf2` learn `h1`'s MAC address so it can forward return traffic locally out `bond1` without tromboning back across the spines?
2. Why does VXLAN EVPN use Local Bias (outer source VTEP address) for split horizon instead of the Multiprotocol Label Switching (MPLS) ESI label defined in RFC 7432 §8.3?
3. A server with four network ports could be multihomed to four leaves on one segment. What changes in the Type 4 and Type 1 routes, and in what `leaf3` has to track?

## Reference

- [RFC 7432 §5](https://www.rfc-editor.org/rfc/rfc7432.html#section-5): the ESI and its six types (Concepts fold)
- [RFC 7432 §7.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.1): Ethernet Auto-discovery route layout (the figure)
- [RFC 7432 §7.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.4): Ethernet Segment route layout (Concepts fold)
- [RFC 7432 §7.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.5): ESI Label extended community (Concepts fold)
- [RFC 7432 §7.6](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.6): ES-Import Route Target taken from the ESI
- [RFC 7432 §8.1–§8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.1): EVPN Route Type 4 (ES), Route Type 1 (Ethernet A-D per-ES and per-EVI), and split horizon; §8.2 for the per-ES route carrying every EVI's route targets, §8.3 for split horizon with the ESI label in MPLS
- [RFC 7432 §14.1.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-14.1.1): a remote leaf keeps the second leaf as a backup path on a Single-Active segment (Concepts fold)
- [RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.3): the per-EVI route carries the VNI in its label field (Concepts fold)
- [RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1): Local Bias split-horizon filtering for VXLAN EVPN multihoming
- [RFC 7209 §4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3), [§8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8): Requirements for Ethernet VPN (A. Sajassi and others, May 2014): sharing a server without a link between the leaves, and recovery that doesn't depend on the number of MAC addresses
- [RFC 7432 §5](https://www.rfc-editor.org/rfc/rfc7432.html#section-5), [§7.6](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.6), [§8.1.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.1.1): when an ESI must be configured by hand, and the import filter built from it
- [RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2), [§8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4), [§8.4.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4.1): why there are two kinds of Type 1 route, and which one is optional
- [RFC 7432 §8.2.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2.1): the per-ES A-D route is required
- [RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1): why VXLAN filters on the outer source address, and what the first leaf must do in return
- [FRR 10.4 user guide: BGP, EVPN Multihoming](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming): `evpn mh es-id`, `evpn mh uplink`, `evpn mh startup-delay`, and working without per-EVI routes
- [FRR 10.4 source, bgp_evpn.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn.c): Type 4 routes matched on the full ESI; [kernel_netlink.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/kernel_netlink.c): the netlink provider ignores the bridge-port update that carries the DF decision
- [FRR 10.4 source, zebra_evpn_mh.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c) and [zebra_evpn_mh.h](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.h): when the startup delay runs, and its default
