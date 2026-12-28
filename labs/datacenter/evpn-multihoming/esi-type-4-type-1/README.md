# Ethernet Segment Identifier, Route Type 4, and Route Type 1

## Before you start

- `dc-evpn-multihoming-mc-lag-no-peer-link`: multi-chassis Link Aggregation Control Protocol (LACP) `lag1` across `leaf1` and `leaf2`. You should know how a server's bond treats two leaves as one LACP partner, and why its Media Access Control (MAC) address still moves between them.
- From the lessons on the Layer 2 overlay: a leaf advertises a server's MAC address in Route Type 2, and a route target decides which leaves import a route.

## Scenario

`h1`'s LACP bond `bond0` now has both uplinks active, one to `leaf1` and one to `leaf2`. Yet neither leaf knows it shares `h1` with the other. In this lab you bind `lag1` on both leaves to a shared **Ethernet Segment Identifier (ESI)** and watch Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN) advertise Route Type 4 and Route Type 1 across the fabric.

| Node | Role | Ethernet Segment | ESI |
|------|------|------------------|-----|
| `leaf1` (`10.255.0.11`) | Multihomed Leaf 1 | `es-h1` (`lag1`) | `00:11:11:11:11:11:11:11:11:01` |
| `leaf2` (`10.255.0.12`) | Multihomed Leaf 2 | `es-h1` (`lag1`) | `00:11:11:11:11:11:11:11:11:01` |
| `leaf3` (`10.255.0.13`) | Remote Leaf (`h2`) | — | Imports Type 1 Ethernet Auto-Discovery (A-D) routes |

## Concepts for this lab

In lab 1 you brought up LACP `lag1` on `leaf1` and `leaf2`. Here you bind `lag1` to a shared **Ethernet Segment**, so BGP EVPN can coordinate `leaf1`, `leaf2` and remote leaf `leaf3`. (`dc-reading-evpn-multihoming` covers the full EVPN multihoming architecture.)

### The 10-byte ESI and EVPN Route Types 4 and 1

**The plain idea.** Each leaf needs a name for "my link to `h1`" that the other leaf recognizes as the same link. That name is the **ESI** (Request for Comments (RFC) 7432 §5). Configure the same ESI on both leaves, and BGP EVPN can tell every leaf which leaves share the link.

**What goes wrong without it.** The bond makes the server see one switch, but it tells the leaves nothing about each other. When h1's traffic lands first on leaf1 and then on leaf2, leaf3 sees one host claimed by one leaf and then by the other, as if it kept moving. A broadcast from h2 reaches both leaves, both pass it on, and h1 gets it twice. The shared name lets the rest of the fabric treat the two links as one.

**Why a name and some BGP routes, and no cable between the leaves?** The written requirements for EVPN say that sharing a server must work without a dedicated link between the leaves. Leaves of one group may stand in different places, and there such a link costs too much to be attractive ([RFC 7209 §4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3)).

The trade is that the leaves have no private line. All they know about each other arrives through the spines, in BGP.

**The value.** Each multihomed access link gets its own 10-byte ESI, unique across the network: a 1-byte ESI Type, then 9 identifier bytes. This lab uses a manual Type `0` ESI, `00:11:11:11:11:11:11:11:11:01`; the leading `00` means operator-assigned. Type `1` is derived automatically from the LACP system Media Access Control (MAC) address and key. All zeros means a single-homed port.

Binding `lag1` to `es-h1` in `all-active` mode makes the leaves advertise two route types that coordinate the pair and every remote leaf (RFC 7432 §8).

**Why let the operator choose the value?** An automatic value needs something that both leaves can see and no other segment shares, such as the server's LACP identity. RFC 7432 allows each automatic type only where the result is unique. For a server the operator doesn't manage, it requires a configured value that is unique across the network ([RFC 7432 §5](https://www.rfc-editor.org/rfc/rfc7432.html#section-5)).

The price of a hand-set value is that nobody checks it for you. SR Linux 25.10 takes only a typed-in ESI ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). It refuses one whose bytes 1 to 6 are all zero, because the Route Target described next is made from them ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-system-network-instance-bgp-evpn-ethernet-segments.yang)).

**Route Type 4, the Ethernet Segment (ES) route** (RFC 7432 §8.1), finds the peer. It is tagged with an **ES-Import Route Target (RT)** built from the high-order 6 bytes of the 9-byte ESI value: `11:11:11:11:11:11`. RFC 7432 §7.6 makes that derivation automatic for ESI types 1, 2 and 3. For this Type 0 ESI, SR Linux derives it the same way (measured below: `target:11:11:11:11:11:11`). **Only** leaves attached to that ESI import that RT. So `leaf1` and `leaf2` discover each other, and `leaf3` ignores Type 4 completely.

**Why a Route Target of its own?** RFC 7432 requires that only the leaves attached to the segment import this route, so each builds its import filter from the ESI and nobody has to configure it ([RFC 7432 §8.1.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.1.1)).

The lesson's own reasoning: the tenant's normal Route Target would bring the route to every leaf that serves the tenant, though only the leaves on the segment can use it. A Route Target has room for six bytes of value, and the automatic ESI types place a MAC address there ([RFC 7432 §7.6](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.6)).

The two leaves need each other for two jobs. One is Designated Forwarder (DF) election, the next lab. The other is **Local Bias** split horizon (RFC 8365 §8.3.1). `leaf2` never sends a Broadcast, Unknown Unicast, and Multicast (BUM) Virtual Extensible LAN (VXLAN) packet from its peer VXLAN Tunnel Endpoint (VTEP) `10.255.0.11` back down `lag1`. So `h1`'s own broadcasts never loop back to it.

**Why judge a frame by who sent it?** EVPN was first written for Multiprotocol Label Switching (MPLS). There, the sending leaf adds a label that names the segment a broadcast came from. The VXLAN header carries no such label, so the receiving leaf looks at the outer source address instead.

One address per leaf is then enough, rather than one per segment on every leaf. The cost falls on the first leaf. It must deliver a host's broadcast to all its own local segments itself, whether or not it is their DF ([RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1)).

**Route Type 1, the Ethernet Auto-Discovery (A-D) route** (RFC 7432 §8.2, §8.4), tells the remote leaves. `leaf3` imports it in two flavors:

- **A-D per-ES** (`Ethernet Tag = 0xFFFFFFFF`, `MAX-ET`). It carries the ESI Label extended community with the Single-Active bit `0` (`all-active`). It enables **mass withdraw**: with one tenant, as here, withdrawing this one route tells every remote leaf to stop using the sender for all the MAC addresses behind `es-h1` at once.
- **A-D per-EVI**, one per EVPN Instance (EVI) (`Ethernet Tag = 0`, VXLAN Network Identifier (VNI) `10010`). It tells `leaf3` that both `leaf1` and `leaf2` can reach `es-h1` inside `tenant-a`. That enables **aliasing** in lab 4.

**Why two flavors?** ES stands for Ethernet Segment, and an EVI is one EVPN instance (here, the tenant's network). The two routes answer different questions.

- **Per-ES: what if the link fails?** Without this route, a leaf that lost its link would have to withdraw its Type 2 routes one by one, and recovery would take longer the more hosts there were. With it, one message is enough.

  leaf3 drops leaf1 from the segment and carries on through leaf2. The MAC entries become invalid only if no other leaf advertises the segment ([RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2)). The requirements for EVPN had asked for a recovery time that doesn't depend on the number of MAC addresses ([RFC 7209 §8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8)).
- **Per-EVI: who else can reach it?** A bond picks a link by hashing, so one leaf alone may learn h1's MAC address. leaf3 would then send everything there. With this route the other leaf says "I reach that segment too", even if it has learned nothing there ([RFC 7432 §8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4)).

The two can arrive in either order. A remote leaf must not forward on the per-EVI route until it also has the per-ES routes. RFC 7432 requires the per-ES route and leaves the per-EVI one optional ([RFC 7432 §8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4) for the forwarding rule, [§8.2.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2.1) for the required route, [§8.4.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4.1) for the optional one).

**Route Type 2 carries the ESI too.** Once `es-h1` is active, any local MAC learned on `lag1.0`, such as `h1`'s, is advertised in Route Type 2 with `ESI 00:11:11:11:11:11:11:11:11:01` instead of all zeros. When `leaf2` receives that route, it sees its own local ESI. So it programs `h1` locally out `lag1.0` instead of over VXLAN, and the MAC flapping stops.

```show
title: A non-zero ESI ends the MAC flap
text: Simulated. es-h1 is active on both leaves; h1's flows arrive at both.
tables:
  "h1's MAC as installed":
    columns: [leaf, destination]
    rows: []
simulate:
  - caption: Flow A arrives on leaf1's lag1. leaf1 learns h1's MAC and advertises a Type 2 with ESI 00:11:11:11:11:11:11:11:11:01.
    send:
      - {from: h1, to: leaf1, label: "flow A", color: "#e8590c"}
      - {path: [leaf1, spine1, leaf2], label: "type 2 · h1 · ESI ...:01", color: "#1c7ed6", at: 0.6}
      - {path: [leaf1, spine2, leaf3], label: "type 2 · h1 · ESI ...:01", color: "#1c7ed6", at: 0.6}
  - caption: leaf2 recognizes its own local ESI in the route, so it programs h1 out its own lag1.0, not over VXLAN to leaf1. No move, no flap.
    tables: {"h1's MAC as installed": {set: [[leaf2, "lag1.0 (local ES)"]]}}
  - caption: leaf3 installs h1 against the Ethernet Segment rather than a single VTEP. When flow B later arrives on leaf2, it's the same segment, so nothing moves.
    tables: {"h1's MAC as installed": {set: [[leaf3, "esi ...:01"]]}}
    send: [{from: h1, to: leaf2, label: "flow B", color: "#c2255c"}]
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

The **ES-Import Route Target** on it (RFC 7432 §7.6) holds 6 bytes. For ESI types 1, 2 and 3 the RFC derives it automatically from the high-order 6 bytes of the ESI value; for a type 0 ESI like this lab's, the implementation chooses it. Because only 6 bytes are used, two segments can share an ES-Import RT, so a leaf may receive Type 4 routes for segments it does not have.

**The ESI Label extended community** (RFC 7432 §7.5) rides on the per-ES Type 1 route: one flags byte whose lowest bit is Single-Active, two reserved bytes, and a 3-byte label. In Multiprotocol Label Switching (MPLS) EVPN the label is the split-horizon label; VXLAN uses local bias instead, so only the flag matters here. A remote leaf that sees Single-Active keeps the second leaf as a backup path instead of load-balancing (RFC 7432 §8.4, §14.1.1).

**Per-ES versus per-EVI Type 1.** Both use the same 25-byte layout in the figure above. The per-ES route has Ethernet Tag all ones and label 0, and it carries the route targets of every EVI on the segment so one withdrawal reaches them all; an implementation with many EVIs may split it into several per-ES routes, each carrying a subset of the targets (RFC 7432 §8.2).

The per-EVI route has Ethernet Tag 0 in a VLAN-based service and carries the VNI in its label field (RFC 8365 §5.1.3).

</details>

### Reading the `show` output in this lab

In `show network-instance default protocols bgp routes evpn route-type 4 summary` on `spine1`, verify **two** rows with the exact same `ESI` (`00:11:11:11:11:11:11:11:11:01`) and different `Originator-IP` / `Next-Hop` values (`10.255.0.11` and `10.255.0.12`).

In `show network-instance default protocols bgp routes evpn route-type 1 summary` on `leaf3`:

| Column | Meaning |
|---|---|
| `ESI` | `00:11:11:11:11:11:11:11:11:01` — identifies `es-h1` |
| `Tag-ID` | `4294967295` (`0xFFFFFFFF`, `MAX-ET`) = A-D per-ES; `0` = A-D per-EVI |
| `Next-Hop` | `10.255.0.11` (`leaf1`) and `10.255.0.12` (`leaf2`) — both leaves can reach `es-h1` |

## How EVPN coordinates two independent leaves

Two EVPN route types let `leaf1` and `leaf2` act as one for `h1`: Route Type 4 (Ethernet Segment) and Route Type 1 (A-D).

**Predict.** Once `es-h1` is configured on `leaf1` and `leaf2`, which nodes will import the Route Type 4 (ES) routes: `leaf1` and `leaf2` only, or `leaf3` as well? What about Route Type 1 (A-D)?

Once you have your answer, watch how Route Type 4 stays scoped between `leaf1` and `leaf2` while Route Type 1 reaches `leaf3`.

```show
title: EVPN Route Type 4 and Type 1 signaling for h1's segment
text: Step through leaf1 and leaf2 discovering each other via Type 4 and advertising Type 1 A-D routes to leaf3.
simplifies: Routes are drawn through spine1 only. The spines reflect Type 4 to every leaf too, but leaf3 has no matching ES-Import Route Target and ignores it, so those copies are not drawn.
simulate:
  - caption: leaf1 advertises a Type 4 route for ESI 00:11:11:11:11:11:11:11:11:01. Its ES-Import Route Target is built from the ESI, so only a leaf with the same ESI imports it, here leaf2.
    send:
      - {path: [leaf1, spine1, leaf2], label: "Type 4 ES (es-h1)", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 4 (Ethernet Segment), ESI: "00:11:...:11:01", ES-Import RT: "11:11:11:11:11:11", Originator IP: 10.255.0.11}, tag: [Route type, ES-Import RT]}
  - caption: leaf2 sends its own Type 4 for the same ESI. Each now knows the other shares es-h1, which they need for the Designated Forwarder election.
    send:
      - {path: [leaf2, spine1, leaf1], label: "Type 4 ES (es-h1)", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 4 (Ethernet Segment), ESI: "00:11:...:11:01", ES-Import RT: "11:11:11:11:11:11", Originator IP: 10.255.0.12}, tag: [Route type, ES-Import RT]}
  - caption: leaf1 advertises Type 1 A-D routes, one per ES (Ethernet Tag 0xFFFFFFFF) and one per EVI (Ethernet Tag 0), carrying the tenant's normal Route Target. leaf3 imports them and learns that 10.255.0.11 reaches es-h1.
    send:
      - {path: [leaf1, spine1, leaf3], label: "Type 1 A-D (per-ES + per-EVI)", color: "#2b8a3e", pdu: {proto: BGP UPDATE (EVPN), Route type: 1 (Ethernet A-D), ESI: "00:11:...:11:01", Ethernet Tag: "0xFFFFFFFF and 0", Next hop: 10.255.0.11}, tag: [Route type, Next hop]}
  - caption: leaf2 does the same, so leaf3 knows two VTEPs, 10.255.0.11 and 10.255.0.12, reach the same segment.
    send:
      - {path: [leaf2, spine1, leaf3], label: "Type 1 A-D (per-ES + per-EVI)", color: "#2b8a3e", pdu: {proto: BGP UPDATE (EVPN), Route type: 1 (Ethernet A-D), ESI: "00:11:...:11:01", Ethernet Tag: "0xFFFFFFFF and 0", Next hop: 10.255.0.12}, tag: [Route type, Next hop]}
```

The same routes as the nodes held them in a run of this lab, about 30 s after Task 1:

```show
title: Who holds which route for es-h1
text: show bgp routes evpn route-type 4 and route-type 1 on spine1, leaf1 and leaf3, after Task 1 in a run of this lab.
simplifies: leaf3 got every Type 1 route twice, once through each spine; only the copies from spine1 are drawn. RD is the route distinguisher.
scene:
  type: table
  from: "dc-evpn-multihoming-esi-type-4-type-1, show bgp routes evpn route-type 4 and 1"
tables:
  "spine1: Type 4 routes":
    columns: [RD, originator, status]
    rows:
      - ["10.255.0.11:0", leaf1, "*> valid, 0 used"]
      - ["10.255.0.12:0", leaf2, "*> valid, 0 used"]
  "leaf1: leaf2's Type 4 route":
    columns: [field, value]
    rows:
      - [ESI, "00:11:...:11:01"]
      - [ES-Import RT, "target:11:11:11:11:11:11"]
      - [DF election, "DF-Type:Auto"]
      - [status, "Best, Valid, Used"]
  "leaf3: Type 1 routes (via spine1)":
    columns: [RD, Ethernet Tag, label]
    rows:
      - ["10.255.0.11:10 (leaf1)", "0 (per EVI)", "10010"]
      - ["10.255.0.11:10, ES", "4294967295 (per ES)", "-"]
      - ["10.255.0.12:10 (leaf2)", "0 (per EVI)", "10010"]
      - ["10.255.0.12:10, ES", "4294967295 (per ES)", "-"]
simulate:
  - caption: "spine1 holds both leaves' Type 4 routes, valid and best, but it uses neither: a spine has no Ethernet Segment of its own. It only reflects them."
    mark: {"spine1: Type 4 routes": {"10.255.0.11:0": info, "10.255.0.12:0": info}}
  - caption: "On leaf1, leaf2's Type 4 route is used. Its ES-Import Route Target, 11:11:11:11:11:11, is cut from the ESI itself, and leaf1 imports it because it has the same ESI on lag1."
    mark: {"leaf1: leaf2's Type 4 route": {ES-Import RT: ok, status: ok}}
  - caption: "leaf3 has no segment with that ESI, so its Type 4 table stays empty: the command prints only the header, no routes."
    mark: {"spine1: Type 4 routes": {"10.255.0.11:0": muted, "10.255.0.12:0": muted}}
  - caption: "Type 1 routes do reach leaf3, carrying the tenant's normal Route Target, target:65500:10010. For each leaf there is a per-EVI route with VXLAN label 10010 and a per-ES route with Ethernet Tag 4294967295 (0xFFFFFFFF). Four used routes tell leaf3 that both 10.255.0.11 and 10.255.0.12 reach es-h1."
    mark: {"leaf3: Type 1 routes (via spine1)": {"10.255.0.11:10 (leaf1)": ok, "10.255.0.11:10, ES": ok, "10.255.0.12:10 (leaf2)": ok, "10.255.0.12:10, ES": ok}}
  - caption: "The per-ES route also carries esi-label:0/All-Active: the segment runs all-active, so leaf3 may send to either leaf."
    mark: {"leaf3: Type 1 routes (via spine1)": {"10.255.0.11:10, ES": {Ethernet Tag: info}}}
```

To watch the BGP messages yourself, keep this card active while you commit Task 1 on `leaf1` and `leaf2`:

```show
title: BGP towards leaf3
text: Live. Keep this card active, then commit es-h1 on leaf1 and leaf2. Expect UPDATEs on spine1's link to leaf3 as the Type 1 and Type 2 routes arrive.
live: {link: "spine1:e1-3", filter: "tcp port 179", label: "spine1–leaf3", color: "#1c7ed6"}
```

**Task 1.** On both `leaf1` and `leaf2`, create Ethernet Segment `es-h1` with `esi 00:11:11:11:11:11:11:11:11:01`, `multi-homing-mode all-active`, and `interface lag1`.

```on:leaf1
enter candidate
set / system network-instance protocols bgp-vpn bgp-instance 1
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 admin-state enable
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 esi 00:11:11:11:11:11:11:11:11:01
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 multi-homing-mode all-active
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 interface lag1
commit now
```

```on:leaf2
enter candidate
set / system network-instance protocols bgp-vpn bgp-instance 1
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 admin-state enable
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 esi 00:11:11:11:11:11:11:11:11:01
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 multi-homing-mode all-active
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 interface lag1
commit now
```

Inspect Route Type 4 on `spine1` and Route Type 1 on `leaf3`, then ping `h2` from `h1`:

```on:spine1
show network-instance default protocols bgp routes evpn route-type 4 summary
```

```on:leaf3
show network-instance default protocols bgp routes evpn route-type 1 summary
```

```vendors
eos:
  cmd: |
    show bgp evpn route-type ethernet-segment
    show bgp evpn route-type auto-discovery
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```bash on:h1
ping -c 4 -W 1 192.168.10.20
```

### What happened

Both `leaf1` and `leaf2` originated Route Type 4 (ES) and Route Type 1 (A-D) for `00:11:11:11:11:11:11:11:11:01`. Only `leaf1` and `leaf2` imported each other's Type 4 routes (matching the ES-Import RT), while `leaf3` imported both leaves' Type 1 A-D routes into `tenant-a`.

When `h1` pinged `h2`, its Type 2 MAC route carried `ESI 00:11:11:11:11:11:11:11:11:01` instead of all zeros. That tells `leaf3` that `h1` is multihomed.

**If the two ESIs don't match.** (The lesson's own reasoning from the rules above, not a measured run.) Neither leaf can tell that anything is wrong, because each one simply has a segment of its own. Each then elects itself DF, so h1 gets remote broadcasts twice, and leaf3 sees h1 behind two different segments. On spine1 the two Type 4 routes show different ESIs. On each leaf, the segment detail lists only that leaf as a candidate.

#### Measured: the routes after Task 1

We ran Task 1 in this lab and recorded what the routes looked like.

`spine1` reflects one Type 4 route from each leaf, same ESI, different originator:

```text
| Status | Route-distinguisher | ESI                           | originating-router | neighbor    | Next-Hop    |
| *>     | 10.255.0.11:0       | 00:11:11:11:11:11:11:11:11:01 | 10.255.0.11        | 10.255.0.11 | 10.255.0.11 |
| *>     | 10.255.0.12:0       | 00:11:11:11:11:11:11:11:11:01 | 10.255.0.12        | 10.255.0.12 | 10.255.0.12 |
2 Ethernet Segment routes 0 used, 2 valid, 0 stale
```

(Columns trimmed for width.) `0 used`: a route reflector passes Type 4 routes on, it has no segment to use them for. The detail view of `leaf1`'s route shows the two extended communities it carries:

```text
Communities       : [df-election::DF-Type:Auto/DP:0/DF-Preference:0/AC:1, target:11:11:11:11:11:11]
```

- `target:11:11:11:11:11:11` is the ES-Import Route Target: the first six of the ESI's bytes after the type byte.
- `df-election` is the DF Election Extended Community of RFC 8584 §2.2. A leaf attaches it to its Type 4 route to say which election algorithm and capabilities it wants. `AC:1` sets the capability bit that RFC 8584 §2.2 defines for a DF election influenced by the attachment circuits.

`leaf1`'s segment detail (`show system network-instance ethernet-segments es-h1 detail`) shows the outcome, `Oper DF Election : default` and `Candidates : 10.255.0.11 (DF), 10.255.0.12`. The next lab is about that election.

`spine1` lists `10.255.0.13` among the peers it advertised the Type 4 route to, yet `leaf3`'s own `route-type 4 summary` is empty: `leaf3` has no segment with that ES-Import Route Target, so it keeps nothing.

`leaf3` holds four Type 1 routes, each once from each spine (8 paths, 4 used):

```text
| Status | Route-distinguisher | ESI                           | Tag-ID     | neighbor   | Next-hop    | Label |
| u*>    | 10.255.0.11:10      | 00:11:11:11:11:11:11:11:11:01 | 0          | 10.255.0.1 | 10.255.0.11 | 10010 |
| u*>    | 10.255.0.11:10      | 00:11:11:11:11:11:11:11:11:01 | 4294967295 | 10.255.0.1 | 10.255.0.11 | -     |
| u*>    | 10.255.0.12:10      | 00:11:11:11:11:11:11:11:11:01 | 0          | 10.255.0.1 | 10.255.0.12 | 10010 |
| u*>    | 10.255.0.12:10      | 00:11:11:11:11:11:11:11:11:01 | 4294967295 | 10.255.0.1 | 10.255.0.12 | -     |
```

(Only the paths via `spine1` shown.) The per-EVI routes (`Tag-ID 0`) carry the VNI `10010` as their label; the per-ES routes (`4294967295`) carry no label and, in the detail view, the community `esi-label:0/All-Active`: the ESI Label extended community with the Single-Active bit clear and label 0. All of them carry the tenant's `target:65500:10010`, which is why `leaf3` imports them while it ignored Type 4.

The Type 4 and per-ES Type 1 routes use Type 1 Route Distinguishers, a leaf address followed by a number, as RFC 7432 §8.1.1 and §8.2.1 require (the per-EVI route takes the MAC-VRF's RD, §7.9): `:0` on the Type 4 routes, and `:10`, the same RD as the leaf's other `tenant-a` routes, on the Type 1 routes.

After a ping from `h1`, `leaf3` has `h1`'s MAC address against the segment, not against one VTEP:

```text
| AA:C1:AB:F1:0B:73  | vxlan-interface:vxlan1.10            | 5983860531 | evpn | true | N/A |
|                    | esi:00:11:11:11:11:11:11:11:11:01    |            |      |      |     |
```

Both `leaf1` and `leaf2` list the same MAC as `learnt` on `lag1.0`, and `leaf3` received a Type 2 route for it from each, both with `ESI : 00:11:11:11:11:11:11:11:11:01`. Neither leaf points the MAC at the other over VXLAN.

<details class="deeper"><summary>Going deeper: system bgp-vpn instance and VXLAN Local Bias split horizon</summary>

SR Linux requires `system network-instance protocols bgp-vpn bgp-instance 1` to exist before referencing `bgp-instance 1` under `ethernet-segments` because Yet Another Next Generation (YANG) leafref validation checks the reference at commit time.

Split horizon stops `leaf2` from looping a broadcast that `leaf1` received on `es-h1` back down to `h1`. VXLAN EVPN does it with **Local Bias** (RFC 8365 §8.3.1). When a BUM VXLAN packet arrives from a peer VTEP (`10.255.0.11`) that shares the ESI, `leaf2` does not forward it back out `lag1`.

On SR Linux this filter follows the peer's Type 4 route, not its Type 1 routes. Nokia warns of a side effect. If a leaf's own subinterface toward the server is administratively disabled, the server can miss broadcasts ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). That fits the rule above: the first leaf can't deliver its copy, and the second still assumes that it did.

**After a reboot** there is a related trap. The server's link may come up before the leaf can reach the fabric, and the server then sends traffic into a dead end. SR Linux has a reload-delay timer that keeps the port down for a set time after a boot. It has no default, so without configuration there is no delay ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). This lab doesn't set one.

</details>

```quiz
question: "Which leaves import the Type 4 routes for es-h1, and why?"
choices:
  - text: "Only leaf1 and leaf2, because only they import the ES-Import RT derived from the ESI"
    correct: true
    why: "The ES-Import RT is built from ESI bytes 1–6, and only leaves configured with that ESI import it."
  - text: "All three leaves, because every leaf imports target:65500:10010"
    why: "Type 4 routes don't carry the EVI's RT; they carry the ES-Import RT."
  - text: "Only the spines, which elect the DF"
    why: "Spines reflect the routes but don't elect anything; the attached leaves do."
```

```quiz
question: "Which route type lets leaf3 know that both leaf1 and leaf2 can reach es-h1 in tenant-a?"
choices:
  - text: "Type 1 A-D per-EVI, sent by both leaves"
    correct: true
    why: "Per-EVI A-D routes list which VTEPs serve the segment in this EVI; leaf3 imports them through the EVI's RT."
  - text: "Type 4, the Ethernet Segment route"
    why: "leaf3 doesn't import Type 4 at all; it's scoped to the segment's own leaves."
  - text: "Type 3, the flood list route"
    why: "Type 3 says which VTEPs are in the VNI, not which ones reach a segment."
```

## Summary

- An Ethernet Segment Identifier is a shared name for the links to one server. The same value on both leaves tells the fabric that they reach the same server.
- Nobody checks a hand-set value for you. If the two values differ, each leaf simply has a segment of its own.
- You gave both leaves the same identifier, and each of them then sent Route Type 4 and Route Type 1.
- Route Type 4 lets the leaves on one segment find each other. The spine passes it on, but the remote leaf has no such segment and ignores it.
- Remote leaves import Route Type 1 in two flavors. The per-ES route answers what happens when the link fails, and the per-EVI route says who else can reach the segment.
- The server's Route Type 2 now carries the identifier too, so the remote leaf ties its MAC address to the segment and not to one leaf, and the address stops moving.
- With local bias, a leaf never sends a broadcast from its peer leaf back down the shared segment.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Ethernet Segment Identifier (ESI) | The 10-byte name of a multihomed link, unique across the network: one type byte and nine identifier bytes | The 10-byte ESI and EVPN Route Types 4 and 1 |
| Type 0 ESI | A value the operator chooses; its uniqueness is your job | The 10-byte ESI and EVPN Route Types 4 and 1 |
| Route Type 4 | The Ethernet Segment route, by which the leaves on a segment find each other | The 10-byte ESI and EVPN Route Types 4 and 1 |
| ES-Import Route Target | The tag on a Type 4 route, taken from six bytes of the ESI, that says which leaves the route is for | The 10-byte ESI and EVPN Route Types 4 and 1 |
| Ethernet Auto-Discovery (A-D) per-ES route | The Type 1 route for the whole segment; withdrawing it is a mass withdraw | The 10-byte ESI and EVPN Route Types 4 and 1 |
| Ethernet Auto-Discovery (A-D) per-EVI route | The Type 1 route that says a leaf can reach the segment inside one tenant network; it enables aliasing | The 10-byte ESI and EVPN Route Types 4 and 1 |
| Local bias | Split horizon by outer source address: a leaf doesn't send a peer's broadcast back down the segment they share | The 10-byte ESI and EVPN Route Types 4 and 1 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-esi-type-4-type-1
```

## Security lens

- Assigning the same ESI accidentally to two *different* servers on different racks causes EVPN to treat them as one multihomed host, misdirecting traffic between unrelated servers.
- Notice it: `show network-instance default protocols bgp routes evpn route-type 4 summary` on a spine shows an unexpected leaf VTEP originating the same ESI.
- Stop it: compute ESIs from LACP system MACs (Type 1 ESI) or generate unique Type 0 ESIs from your inventory source of truth. SR Linux won't derive either for you, so let the tool that writes the configuration do it.

## Further consideration

1. If `h1` hashes all its outbound traffic up `leaf1` (`eth1`), how does `leaf2` learn `h1`'s MAC address so it can forward return traffic locally out `lag1` without tromboning back across the spines?
2. Why does VXLAN EVPN use Local Bias (outer source VTEP address) for split horizon instead of the Multiprotocol Label Switching (MPLS) ESI label defined in RFC 7432 §8.3?
3. A server with four network ports could be multihomed to four leaves on one segment. What changes in the Type 4 and Type 1 routes, and in what `leaf3` has to track?

## Background

This section is history. The lab doesn't depend on it.

The requirements for EVPN came out in May 2014 as RFC 7209, from authors at Cisco, Arktan, AT&T, Verizon, Alcatel-Lucent and Bloomberg. Two of them shaped this lab: a shared server without a dedicated link between the leaves, and a recovery time that doesn't grow with the number of MAC addresses. The second was there because virtual machines were driving that number up ([RFC 7209 §8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8)).

## Reference

- [RFC 7432 §5](https://www.rfc-editor.org/rfc/rfc7432.html#section-5): the ESI and its six types (Concepts fold)
- [RFC 7432 §7.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.1): Ethernet Auto-discovery route layout (the figure)
- [RFC 7432 §7.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.4): Ethernet Segment route layout (Concepts fold)
- [RFC 7432 §7.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.5): ESI Label extended community (Concepts fold)
- [RFC 7432 §7.6](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.6): ES-Import Route Target taken from the ESI
- [RFC 7432 §8.1–§8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.1): EVPN Route Type 4 (ES), Route Type 1 (Ethernet A-D per-ES and per-EVI), and split horizon; §8.2 for the per-ES route carrying every EVI's route targets, §8.3 for split horizon with the ESI label in MPLS
- [RFC 7432 §8.1.1, §8.2.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.1.1): Type 1 RD on the Ethernet Segment and per-ES A-D routes; [§7.9](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.9): the per-EVI route takes the MAC-VRF's RD
- [RFC 7432 §14.1.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-14.1.1): a remote leaf keeps the second leaf as a backup path on a Single-Active segment (Concepts fold)
- [RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.3): the per-EVI route carries the VNI in its label field (Concepts fold)
- [RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1): Local Bias split-horizon filtering for VXLAN EVPN multihoming
- [RFC 8584 §2.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-2.2): DF Election Extended Community, DF algorithm and the attachment-circuit capability bit
- [RFC 7209 §4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3), [§8](https://www.rfc-editor.org/rfc/rfc7209.html#section-8): Requirements for Ethernet VPN (A. Sajassi and others, May 2014): sharing a server without a link between the leaves, and recovery that doesn't depend on the number of MAC addresses
- [RFC 7432 §5](https://www.rfc-editor.org/rfc/rfc7432.html#section-5), [§7.6](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.6), [§8.1.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.1.1): when an ESI must be configured by hand, and the import filter built from it
- [RFC 7432 §8.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.2), [§8.4](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4), [§8.4.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.4.1): why there are two kinds of Type 1 route, and which one is optional
- [RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.1): why VXLAN filters on the outer source address, and what the first leaf must do in return
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html), section EVPN Layer 2 multihoming: `ethernet-segments` configuration, manual ESI, local bias filters, reload-delay timer
- [Nokia SR Linux data models, v25.10.1, Ethernet Segments](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-system-network-instance-bgp-evpn-ethernet-segments.yang): ESI values that are refused
- Live output from this lab (Dec 2026): route-type 4 summary and detail on `spine1` and `leaf3`, route-type 1 and 2 detail on `leaf3`, MAC tables on all three leaves, `es-h1` detail on `leaf1`
