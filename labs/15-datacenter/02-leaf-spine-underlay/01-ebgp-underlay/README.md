# The Clos fabric and eBGP underlay

## Scenario

You are bringing up a small data center fabric with two **spines** (`spine1`, `spine2`) and two **leaves** (`leaf1`, `leaf2`), all running Nokia SR Linux, with servers `h1` and `h2` plugged into the leaves. Every `/31` link, `/32` loopback, and `/24` server subnet is addressed and up, and both spines already run External Border Gateway Protocol (eBGP). Right now `h1` cannot reach `h2`; your job is to bring up eBGP on both leaves.

| Node | Role | Autonomous System Number (ASN) | Loopback (`system0`) | Interfaces |
|------|------|-----|----------------------|------------|
| `spine1` | Spine | `65001` | `10.255.0.1/32` | `e1-1` `10.0.1.1/31` → `leaf1`, `e1-2` `10.0.3.1/31` → `leaf2` |
| `spine2` | Spine | `65002` | `10.255.0.2/32` | `e1-1` `10.0.2.1/31` → `leaf1`, `e1-2` `10.0.4.1/31` → `leaf2` |
| `leaf1` | Leaf | `65101` | `10.255.0.11/32` | `e1-1` `10.0.1.0/31` → `spine1`, `e1-2` `10.0.2.0/31` → `spine2`, `e1-3` `192.168.1.1/24` → `h1` |
| `leaf2` | Leaf | `65102` | `10.255.0.12/32` | `e1-1` `10.0.3.0/31` → `spine1`, `e1-2` `10.0.4.0/31` → `spine2`, `e1-3` `192.168.2.1/24` → `h2` |
| `h1`, `h2` | Servers | — | — | `eth1` `192.168.1.10/24` (gw `.1`), `192.168.2.10/24` (gw `.1`) |

## Concepts for this lab

For the full background on Clos scaling, oversubscription, and Border Gateway Protocol (BGP) underlay design, read `dc-reading-clos-underlay`. Everything you need to build and understand this lab is taught here.

### Why a Clos fabric beats a Spanning Tree

Classic campus networks stacked switches in a Layer 2 (L2) tree and relied on Spanning Tree Protocol (STP) to block redundant links so Ethernet frames could not loop forever. That worked when most traffic climbed north-south to the Internet, but modern data centers carry mostly **east-west** (server-to-server) traffic. Blocking half the uplinks wastes half the paid bandwidth, forces traffic through a single root switch, and turns any broadcast storm into a building-wide outage.

A **two-tier Clos fabric** (Request for Comments (RFC) 7938 §3.2; the RFC calls it a *folded three-stage* Clos, counting leaf, spine and leaf again along a packet's path) solves this with one structural rule: every **leaf** connects to every **spine**, leaves never connect to leaves, and spines never connect to spines. Every leaf-spine link is a routed Layer 3 (L3) point-to-point `/31` subnet (RFC 3021), which uses both addresses for the two router interfaces with no wasted network or broadcast address—cutting underlay Internet Protocol (IP) space in half compared to `/30` subnets. Because every inter-switch link is routed, there are no Layer 2 loops and no STP, and every inter-rack path crosses exactly three switches (`leaf → spine → leaf`), giving uniform latency across the data center.

Clos topologies also make capacity planning predictable. If a leaf has forty-eight `10 Gbps` server ports (`480 Gbps` downlink) and four `40 Gbps` uplinks to spines (`160 Gbps` uplink), its **oversubscription ratio** is `3:1`. Adding spines increases east-west bisection bandwidth without touching server cabling, and adding leaves scales server ports without changing hop count.

### Why large fabrics route the underlay with eBGP

You could route a leaf-spine underlay with an Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS). Large data centers frequently choose **eBGP** on every `/31` link instead (RFC 7938 §4.3, §5.1).

An IGP acts like a shared whiteboard: when any link flaps, every switch in the area floods link-state updates and recomputes Shortest Path First (SPF). With eBGP, each switch is its own Autonomous System (AS) using a private 16-bit ASN from `64512–65534` (RFC 6996 §5)—here `65001`/`65002` on the spines and `65101`/`65102` on the leaves. Link flaps stay localized to affected prefixes, routing policy can be enforced at every hop, and operators run one protocol family (BGP) for both underlay and overlay.

Each leaf-spine peering follows the standard BGP Finite State Machine (RFC 4271 §8). After the Transmission Control Protocol (TCP) three-way handshake on port `179`, both switches exchange `OPEN` messages carrying their ASN, BGP Router ID, Hold Time (default `90 s`), and address-family capabilities (`ipv4-unicast`), then confirm with `KEEPALIVE` to reach `Established`. Once established, each leaf advertises both its `/24` server subnet and its `/32` `system0` loopback in BGP `UPDATE` messages; the loopback stays reachable as long as at least one uplink is up and later serves as the stable tunnel endpoint for Virtual Extensible LAN (VXLAN) overlays.

On every eBGP hop two attributes change. The sender **prepends** its own ASN to the `AS_PATH`, so a route from `leaf2` reaches `leaf1` as `[65001, 65102]`: read it right to left as "originated in 65102, then passed through 65001". And the sender sets the `NEXT_HOP` to its own address on the link, so `leaf1` learns `192.168.2.0/24` with next hop `10.0.1.1`, an address it can reach directly. That is why an eBGP underlay needs no IGP underneath it: every next hop is one link away.

<details class="deeper"><summary>Going deeper: what BGP messages carry, byte by byte</summary>

Every BGP message starts with the same 19-byte header: a 16-byte Marker of all ones, a 2-byte Length and a 1-byte Type: 1 is the BGP OPEN Message (OPEN), 2 the BGP UPDATE message (UPDATE), 3 NOTIFICATION, 4 KEEPALIVE. A KEEPALIVE is nothing else: 19 bytes, header only (RFC 4271 §4.1, §4.4).

**OPEN** (RFC 4271 §4.2) adds Version (4), My Autonomous System (2 bytes), Hold Time (2 bytes), BGP Identifier (the router ID, 4 bytes) and Optional Parameters. The parameters carry **capabilities** (RFC 5492), the features each side supports. The ones you'll see on this fabric: Multiprotocol Extensions (code 1), naming the address families such as IPv4 unicast or, later, Ethernet VPN (EVPN); Route Refresh (code 2), so a peer can ask for routes again after a policy change; and four-octet AS numbers (code 65, RFC 6793), which carries the real ASN when it doesn't fit in the 2-byte field. Only address families *both* sides list become active.

**UPDATE** (RFC 4271 §4.3) has three parts: withdrawn routes (prefixes no longer reachable), path attributes, and Network Layer Reachability Information (NLRI), the prefixes that share those attributes. leaf1's first UPDATE to spine1 carries three path attributes, the BGP ORIGIN Path Attribute (ORIGIN), AS_PATH and NEXT_HOP. These are the values captured on spine1's `e1-1` after Task 1:

| Attribute | Type code | Value on leaf1 → spine1 |
|---|---|---|
| ORIGIN | 1 | `i` (IGP, value `0`): SR Linux sets it for the local routes its export policy advertises |
| AS_PATH | 2 | `65101` |
| NEXT_HOP | 3 | `10.0.1.0`, leaf1's end of the link |
| NLRI | — | `10.255.0.11/32`, `10.0.1.0/31`, `10.0.2.0/31`, `192.168.1.0/24` |

One UPDATE can carry many prefixes, as long as they share the same attributes, which is how BGP sends a full table quickly. Here four prefixes share one set: the loopback, both uplink `/31`s and the server subnet, because `accept-all` exports every local route in the default network instance (see "What `accept-all` exports on SR Linux" below). The whole message is 62 bytes.

Here is that UPDATE laid out after its 19-byte header. Each prefix in the NLRI is one length byte
(in bits) followed by only as many bytes as the prefix needs (RFC 4271 §4.3), so a `/24` costs 4
bytes on the wire and a `/32` or `/31` costs 5. The prefixes are in the order they were captured, and the sizes add up: 2 + 2 + 20 bytes of attributes + 19 bytes of NLRI after the 19-byte header is the 62-byte message:

```figure
type: header
title: leaf1's UPDATE to spine1, after the 19-byte header
note: "Layout from RFC 4271 §4.3; prefix encoding <length, prefix> from the same section."
fields:
  - {name: Withdrawn Routes Length, short: Withdrawn Length, bits: 16, value: 0, about: "nothing withdrawn in a first UPDATE"}
  - {name: Total Path Attribute Length, short: Attribute Length, bits: 16, value: 20, about: "bytes of path attributes that follow"}
  - {name: Path Attributes, bytes: 20, value: "ORIGIN i (0), AS_PATH 65101, NEXT_HOP 10.0.1.0", about: "each one flags, type code, length, value"}
  - {name: NLRI prefix 1 length, short: Len, bits: 8, value: 32}
  - {name: NLRI prefix 1, short: Prefix, bits: 32, value: 10.255.0.11, about: "a /32 needs all 4 bytes"}
  - {name: NLRI prefix 2 length, short: Len, bits: 8, value: 31}
  - {name: NLRI prefix 2, short: Prefix, bits: 32, value: 10.0.1.0, about: "a /31 still needs 4 bytes"}
  - {name: NLRI prefix 3 length, short: Len, bits: 8, value: 31}
  - {name: NLRI prefix 3, short: Prefix, bits: 32, value: 10.0.2.0}
  - {name: NLRI prefix 4 length, short: Len, bits: 8, value: 24, highlight: true, about: "prefix length in bits"}
  - {name: NLRI prefix 4, short: Prefix, bits: 24, value: "192.168.1", highlight: true, about: "3 bytes: c0 a8 01; the final .0 isn't sent"}
```

There's no count of prefixes: the receiver knows where the NLRI ends because the message length in
the header, minus everything before it, is what's left (RFC 4271 §4.3).

</details>

### RFC 8212 default deny and BGP best-path selection

Under **RFC 8212 §3**, an eBGP speaker MUST NOT accept or advertise routes until explicit `import-policy` and `export-policy` statements are attached. SR Linux enforces this strictly: an eBGP session can reach `established` state yet exchange zero routes until both policies are configured.

```show
title: Established is not enough, RFC 8212 default deny
text: Simulated. leaf1's session to spine1 comes up before any policy is attached.
start:
  ports: {leaf1:e1-1: {text: no policy, tone: warn}}
tables:
  "spine1: neighbor 10.0.1.0 (leaf1)":
    columns: [item, value]
    rows:
      - [state, established]
      - [received routes, "0"]
simulate:
  - caption: The TCP session and OPEN exchange succeed and KEEPALIVEs flow. Without an export policy, leaf1 is not allowed to advertise anything, so spine1 receives nothing.
    send: [{from: leaf1, to: spine1, label: KEEPALIVE, color: "#1c7ed6"}]
  - caption: Task 1 attaches accept-all as import and export policy. leaf1 now advertises its local routes in one UPDATE, its loopback, both uplink /31s and the server subnet.
    send: [{from: leaf1, to: spine1, label: "UPDATE 4 prefixes", color: "#2b8a3e"}]
    ports: {leaf1:e1-1: {text: accept-all, tone: ok}}
    tables: {"spine1: neighbor 10.0.1.0 (leaf1)": {set: [[received routes, "4"]]}}
```

When `leaf1` learns `192.168.2.0/24` through both `spine1` (`AS_PATH [65001, 65102]`) and `spine2` (`AS_PATH [65002, 65102]`), it runs the BGP decision process (RFC 4271 §9.1.2.2) in order: highest Local Preference (both default `100`), shortest `AS_PATH` (both length `2`), lowest Origin (`i` on both), lowest Multi-Exit Discriminator (MED), eBGP over Internal BGP (iBGP), and lowest IGP cost to the next hop (both directly connected). Every attribute ties until the router-ID step (RFC 4271 calls it the BGP Identifier), where `spine1`'s BGP Router ID (`10.255.0.1`) beats `spine2`'s (`10.255.0.2`). Because BGP installs only **one** best path by default (`ebgp maximum-paths 1`), `leaf1` programs only `spine1` into its Forwarding Information Base (FIB) and leaves `spine2` idle.

```show
title: Two valid paths, one winner by router ID
text: Simulated. How leaf1 ends up with spine1 only for 192.168.2.0/24.
tables:
  "leaf1: paths to 192.168.2.0/24":
    columns: [via, AS path, result]
    rows: []
simulate:
  - caption: leaf2 advertises 192.168.2.0/24 out both uplinks, AS path 65102.
    send:
      - {from: leaf2, to: spine1, label: "UPDATE · 65102", color: "#1c7ed6"}
      - {from: leaf2, to: spine2, label: "UPDATE · 65102", color: "#1c7ed6"}
  - caption: Each spine adds its own ASN and passes it on, so leaf1 receives two valid paths.
    send:
      - {from: spine1, to: leaf1, label: "65001 65102", color: "#1c7ed6"}
      - {from: spine2, to: leaf1, label: "65002 65102", color: "#1c7ed6"}
    tables: {"leaf1: paths to 192.168.2.0/24": {set: [[spine1, "65001 65102", valid], [spine2, "65002 65102", valid]]}}
  - caption: Local Preference, AS path length, Origin, MED, eBGP and IGP cost all tie. The last tie-breaker is the lowest router ID, 10.255.0.1 on spine1, so that path is Best and Used.
    tables: {"leaf1: paths to 192.168.2.0/24": {set: [[spine1, "65001 65102", "Best, Used"]]}}
    ports: {leaf1:e1-1: {text: Used, tone: ok}, leaf1:e1-2: {text: valid · idle, tone: warn}}
  - caption: h1's ping takes spine1 only. With maximum-paths at its default of 1, spine2 stays idle.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "ICMP echo", color: "#e8590c"}]
```

```mermaid
sequenceDiagram
  participant L as leaf1 (AS 65101)
  participant S as spine1 (AS 65001)
  L->>S: TCP SYN (port 179)
  S->>L: TCP SYN-ACK
  L->>S: TCP ACK
  L->>S: OPEN (AS 65101, Router ID, Hold Time 90)
  S->>L: OPEN (AS 65001, Router ID, Hold Time 90)
  L->>S: KEEPALIVE
  S->>L: KEEPALIVE
  Note over L,S: Established
  L->>S: UPDATE 10.255.0.11/32, 10.0.1.0/31, 10.0.2.0/31, 192.168.1.0/24
```

### Reading the `show` output in this lab

When you inspect `show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24` on SR Linux, read each field as follows:

| Field | Meaning |
|---|---|
| `Received Paths` | Total candidate paths in `leaf1`'s BGP Routing Information Base (RIB) for this prefix |
| `<Best,Valid,Used,>` | `Valid` means next hop is reachable; `Best` won the BGP decision process; `Used` means installed in the Forwarding Information Base (FIB) |
| `Route source` | The neighbor Internet Protocol (IP) address (`10.0.1.1` = `spine1`, `10.0.2.1` = `spine2`) that advertised this path |
| `Path : i [65001, 65102]` | Origin code `i` (IGP/locally originated) followed by `AS_PATH` from nearest neighbor (`65001`) to origin (`65102`) |
| `Path 1 was advertised to` | Peers to which `leaf1` re-advertised its best path—watch this line closely for valley routing |

`Received Paths: 2` with only one `Used` is the signature of this lab's starting point: BGP knows two ways to `leaf2`'s rack but forwards over one. The route table command shows the same thing from the forwarding side: one next hop, `10.0.1.1`, for `192.168.2.0/24`.

<details class="deeper"><summary>Going deeper: the full BGP decision process, and where vendors differ</summary>

RFC 4271 §9.1.2.2 compares two paths step by step and stops at the first step that separates them. In practice every implementation runs a longer list. The common order is:

1. Highest Local Preference (iBGP only; default 100).
2. Shortest AS_PATH (an AS_SET counts as 1).
3. Lowest ORIGIN: IGP (`i`) < Exterior Gateway Protocol (EGP, BGP's long-retired predecessor, `e`) < incomplete (`?`).
4. Lowest MED, by default only between paths from the same neighbouring AS.
5. eBGP-learned over iBGP-learned.
6. Lowest IGP metric to the NEXT_HOP.
7. Lowest BGP Identifier (router ID) of the advertising router.
8. Lowest peer address.

Vendors add steps before and between these. Cisco and FRR start with a local *weight*. Cisco and FRR also prefer the *oldest* eBGP path before comparing router IDs (RFC 5004 suggests this, to avoid churn when two paths flap), so on those platforms the spine whose route arrived first can win; FRR turns that step off with `bgp bestpath compare-routerid`. SR Linux follows the RFC order here, which is why the lower router ID, spine1, wins every time in this lab.

</details>

## Before you start

- `bgp-best-path-multipath-ecmp`: BGP path selection and why BGP installs one best path by default.
- `routing-static`: RIB, FIB, and Equal-Cost Multi-Path (ECMP) forwarding.

## The Clos fabric and eBGP underlay

Every leaf-spine link in this topology is already addressed with a `/31` subnet, and both spines (`spine1` in AS `65001`, `spine2` in AS `65002`) are already configured to peer with `leaf1` and `leaf2`.

```mermaid
flowchart TD
  S1["spine1 · AS 65001"]
  S2["spine2 · AS 65002"]
  L1["leaf1 · AS 65101"]
  L2["leaf2 · AS 65102"]
  H1["h1 · 192.168.1.10"]
  H2["h2 · 192.168.2.10"]
  S1 ---|"10.0.1.0/31"| L1
  S2 ---|"10.0.2.0/31"| L1
  S1 ---|"10.0.3.0/31"| L2
  S2 ---|"10.0.4.0/31"| L2
  L1 ---|"192.168.1.0/24"| H1
  L2 ---|"192.168.2.0/24"| H2
```

When you bring up eBGP on both leaves, each leaf opens Transmission Control Protocol (TCP) port 179 sessions to both spines, exchanges `OPEN` messages carrying its ASN and router ID, and advertises its connected loopback and server `/24` because `accept-all` permits all routes in and out.

```show
title: eBGP underlay session bring-up on leaf1–spine1
text: Step through the session coming up and the first prefixes crossing it. After Task 1, Live animates real BGP messages on leaf1–spine1.
live: {link: "leaf1:e1-1", filter: "tcp port 179", match: "OPEN|UPDATE|KEEPALIVE", label: "BGP", color: "#1c7ed6"}
simulate:
  - caption: Once TCP port 179 is up between 10.0.1.0 and 10.0.1.1, leaf1 sends an OPEN with its own ASN and router ID.
    send:
      - {from: leaf1, to: spine1, label: "OPEN AS 65101", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65101", BGP ID: 10.255.0.11, Hold Time: 90 s, Source: 10.0.1.0, Destination: 10.0.1.1}, tag: [My AS, BGP ID]}
  - caption: spine1 answers with its own OPEN. The ASNs differ, so this is an eBGP session, and after a KEEPALIVE each way it is Established.
    send:
      - {from: spine1, to: leaf1, label: "OPEN AS 65001", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", BGP ID: 10.255.0.1, Hold Time: 90 s, Source: 10.0.1.1, Destination: 10.0.1.0}, tag: [My AS, BGP ID]}
  - caption: accept-all lets leaf1 export its connected routes. It advertises h1's subnet with its own ASN in the AS path and itself as next hop.
    send:
      - {from: leaf1, to: spine1, label: "UPDATE 192.168.1.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65101", Next hop: 10.0.1.0}, tag: [NLRI, AS_PATH]}
  - caption: spine1 advertises its loopback the same way. Every switch learns routes only from its directly connected neighbours, hop by hop.
    send:
      - {from: spine1, to: leaf1, label: "UPDATE 10.255.0.1/32", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.1/32, AS_PATH: "65001", Next hop: 10.0.1.1}, tag: [NLRI, AS_PATH]}
```

**Predict.** After you bring up eBGP on both leaves with an `accept-all` policy, how many BGP routes to `192.168.2.0/24` will `leaf1` learn, and how many next hops will `leaf1` install in its forwarding table?

**Task 1.** On `leaf1`, create an `accept-all` routing policy and configure eBGP (AS `65101`, router ID `10.255.0.11`) peering with `spine1` (`10.0.1.1`, AS `65001`) and `spine2` (`10.0.2.1`, AS `65002`).

```on:leaf1
enter candidate
set / routing-policy policy accept-all default-action policy-result accept
set / network-instance default protocols bgp autonomous-system 65101
set / network-instance default protocols bgp router-id 10.255.0.11
set / network-instance default protocols bgp afi-safi ipv4-unicast admin-state enable
set / network-instance default protocols bgp group spines import-policy [ accept-all ]
set / network-instance default protocols bgp group spines export-policy [ accept-all ]
set / network-instance default protocols bgp neighbor 10.0.1.1 peer-group spines
set / network-instance default protocols bgp neighbor 10.0.1.1 peer-as 65001
set / network-instance default protocols bgp neighbor 10.0.2.1 peer-group spines
set / network-instance default protocols bgp neighbor 10.0.2.1 peer-as 65002
commit now
```

**Task 2.** Configure the mirror eBGP underlay on `leaf2` (AS `65102`, router ID `10.255.0.12`) peering with `spine1` (`10.0.3.1`, AS `65001`) and `spine2` (`10.0.4.1`, AS `65002`).

```on:leaf2
enter candidate
set / routing-policy policy accept-all default-action policy-result accept
set / network-instance default protocols bgp autonomous-system 65102
set / network-instance default protocols bgp router-id 10.255.0.12
set / network-instance default protocols bgp afi-safi ipv4-unicast admin-state enable
set / network-instance default protocols bgp group spines import-policy [ accept-all ]
set / network-instance default protocols bgp group spines export-policy [ accept-all ]
set / network-instance default protocols bgp neighbor 10.0.3.1 peer-group spines
set / network-instance default protocols bgp neighbor 10.0.3.1 peer-as 65001
set / network-instance default protocols bgp neighbor 10.0.4.1 peer-group spines
set / network-instance default protocols bgp neighbor 10.0.4.1 peer-as 65002
commit now
```

Inspect `leaf1`'s neighbors, BGP table, and route table for `192.168.2.0/24`, then ping `h2` from `h1`:

```on:leaf1
show network-instance default protocols bgp neighbor
show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

```vendors
eos:
  cmd: |
    show ip bgp summary
    show ip bgp 192.168.2.0/24
    show ip route 192.168.2.0/24
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
junos:
  cmd: |
    show bgp summary
    show route protocol bgp 192.168.2.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```

```bash on:h1
ping -c 3 -W 1 192.168.2.10
```

Look at the BGP routes on `leaf1`—both paths are `Valid`, yet only Path 1 is `<Best,Valid,Used,>`:

```text
Network: 192.168.2.0/24
Received Paths: 2
  Path 1: <Best,Valid,Used,>
    Route source    : neighbor 10.0.1.1
    Path            :  i [65001, 65102]
  Path 2: <Valid,>
    Route source    : neighbor 10.0.2.1
    Path            :  i [65002, 65102]
Path 1 was advertised to:
[ 10.0.2.1 ]
```

### What happened

Both spines re-advertised `leaf2`'s subnet `192.168.2.0/24` to `leaf1`, giving `leaf1` two valid paths (`[65001, 65102]` and `[65002, 65102]`) with equal `AS_PATH` length and Origin. Because BGP installs one best path by default (`ebgp maximum-paths 1`), `leaf1` broke the tie on the lowest BGP router ID (`10.255.0.1 < 10.255.0.2`, RFC 4271 §9.1.2.2) and installed only `ethernet-1/1.0` (`spine1`), leaving `spine2` idle. Notice that last line too (`Path 1 was advertised to: [ 10.0.2.1 ]`)—`leaf1` leaked `spine1`'s route right back up to `spine2`. We fix both issues in the next two labs.

```show
title: leaf1 leaks spine1's route back up to spine2
text: Simulated. The accept-all export policy re-advertises everything leaf1 learned.
start:
  ports: {leaf1:e1-2: {text: export accept-all, tone: warn}}
simulate:
  - caption: spine1 gives leaf1 its path to 192.168.2.0/24, AS path 65001 65102, and it becomes leaf1's best path.
    send: [{from: spine1, to: leaf1, label: "65001 65102", color: "#1c7ed6"}]
  - caption: leaf1's export policy accepts everything, so it advertises its best path out e1-2 to spine2, adding 65101. That's the line "Path 1 was advertised to [10.0.2.1]".
    send: [{from: leaf1, to: spine2, label: "65101 65001 65102", color: "#c92a2a"}]
  - caption: spine2 is AS 65002, not in that path, so it keeps the route as a backup, a valley path down through leaf1 and up through spine1. The valley-routes lab removes it.
    ports: {spine2:e1-1: {text: valley path, tone: bad}}
```

<details class="deeper"><summary>Going deeper: scaling Clos tiers, 4-byte private ASNs, and RFC 8212</summary>

Need more server ports? Add leaves (up to the spines' port count). Need more east-west bandwidth? Add spines (up to the leaves' uplink count). A two-tier fabric with 32-port spines tops out at 32 leaves, so hyperscale fabrics add a tier of "super-spines" connecting pods, a five-stage Clos (RFC 7938 §3.2.3). When a fabric outgrows the 1,023 16-bit private ASNs (`64512–65534`), operators use the 32-bit private ASN range `4200000000–4294967294` (RFC 6996 §5).

SR Linux rejects all routes in and out of an eBGP session until explicit `import-policy` and `export-policy` are attached (RFC 8212 §3). FRRouting enforces the same default (`bgp ebgp-requires-policy`, on by default). Some vendors have always required a policy on eBGP sessions; others, Junos among them, still accept and advertise by default unless configured otherwise.

**What `accept-all` exports on SR Linux.** An SR Linux export policy is evaluated against routes in the network instance's route table, not only routes BGP learned, so an accept-everything export can advertise local routes as well as every BGP route the leaf has learned. Check exactly which ones with `show network-instance default protocols bgp neighbor 10.0.1.1 advertised-routes ipv4`. FRR works the other way round: BGP advertises only what you put into it with `network` or `redistribute`, and the export policy filters that. Same policy name, very different blast radius.

</details>

<details class="deeper"><summary>Going deeper: why `/31` links work</summary>

A `/30` has four addresses: network, two hosts, broadcast. On a point-to-point link there is nobody to broadcast to, so RFC 3021 lets a `/31` use both of its addresses as hosts. `10.0.1.0/31` gives `leaf1` `.0` and `spine1` `.1`. In a fabric with 64 leaves and 4 spines that is 256 links and 512 addresses instead of 1,024. Every modern router supports it; the one trap is an old host or tool that treats `.0` as a network address and refuses to ping it.

</details>

</details>

```quiz
question: "After Tasks 1 and 2, leaf1 holds two valid paths to 192.168.2.0/24. Why is only the path via spine1 used?"
choices:
  - text: "Every attribute ties and BGP installs one best path by default; spine1 wins on the lower router ID"
    correct: true
    why: "With `maximum-paths 1`, the decision process must pick exactly one, and the final tie-breaker is the lowest router ID, 10.255.0.1."
  - text: "spine1's AS path is shorter"
    why: "Both paths are two ASNs long, `[65001, 65102]` and `[65002, 65102]`; length doesn't separate them."
  - text: "spine2's session isn't established yet"
    why: "Path 2 is listed as `Valid`, so spine2's session is up and its route is usable; it simply lost the tie-break."
```

```quiz
question: "Before Task 1, spine1 is configured but leaf1 has no BGP. Then leaf1 brings up its session but with no policies attached. What does spine1 receive from leaf1?"
choices:
  - text: "No routes; the session can be established but RFC 8212 blocks advertisement without an export policy"
    correct: true
    why: "SR Linux follows RFC 8212: eBGP exchanges no routes until import and export policies exist."
  - text: "All of leaf1's connected routes, since eBGP advertises connected subnets automatically"
    why: "BGP never advertises connected routes by itself, and RFC 8212 adds a policy requirement on top."
  - text: "Nothing, because the session can't establish without a policy"
    why: "Policies don't gate the session; it reaches `established` and just carries no routes."
```

```quiz
question: "Why does the fabric give the leaves /32 loopbacks and advertise them in BGP, when the servers only need the /24 subnets?"
choices:
  - text: "A loopback stays reachable while any uplink is up, so it makes a stable endpoint, such as a later VXLAN tunnel end"
    correct: true
    why: "A loopback isn't tied to one physical link, so losing one spine doesn't change the address other switches reach leaf1 at."
  - text: "BGP can't form a session without a loopback in the routing table"
    why: "These eBGP sessions use the /31 link addresses, not loopbacks; they'd come up without one."
  - text: "The spines need it to run STP"
    why: "There's no STP on routed leaf-spine links."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-ebgp-underlay
```

## Security lens

- An `accept-all` import policy lets a compromised leaf or rogue peer inject any prefix—including another rack's `/24` or a more-specific `/25`—to hijack east-west traffic across the fabric.
- Unauthenticated TCP port 179 sessions on fabric links can be reset or spoofed by anyone who gains access to a leaf-spine link.
- Notice it: `show network-instance default protocols bgp neighbor` shows unexpected `received-routes` counts or unfamiliar peer prefixes.
- Stop it: enforce strict prefix-list import/export filters per role (covered in lab 3), add BGP maximum-prefix limits, and authenticate eBGP sessions with TCP Authentication Option (TCP-AO) plus Time to Live (TTL) hop-limit checks (covered in the internet-edge module).

## Further consideration

1. Many operators run IS-IS or OSPF as the underlay and Internal BGP (iBGP) only for the overlay, while hyperscalers prefer eBGP for the underlay (RFC 7938 §5.1). What operational problems does eBGP solve at 1,000+ switches, and what extra complexity does it introduce when you layer an overlay on top?
2. This lab configured `/31` Internet Protocol version 4 (IPv4) addresses on every leaf-spine link. How does BGP unnumbered (RFC 5549 / RFC 8950) eliminate `/31` link addressing using Internet Protocol version 6 (IPv6) link-local Router Advertisements, and what changes when you run `traceroute`?

## Reference

- [RFC 4271 §4.3](https://www.rfc-editor.org/rfc/rfc4271#section-4.3): UPDATE layout, NLRI as <length, prefix> with the prefix padded only to a byte boundary, NLRI length derived from the message length (Going deeper: byte by byte)

- [RFC 7938 §3.2 & §4.3](https://www.rfc-editor.org/rfc/rfc7938#section-3.2): Clos topology scaling and eBGP-only data center underlay
- [RFC 4271 §4](https://www.rfc-editor.org/rfc/rfc4271#section-4): message formats (OPEN, UPDATE, KEEPALIVE) and path attributes
- [RFC 5492](https://www.rfc-editor.org/rfc/rfc5492): capabilities advertisement in OPEN
- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021): 31-bit prefixes on point-to-point links
- [RFC 5004](https://www.rfc-editor.org/rfc/rfc5004): preferring the oldest eBGP path (why FRR and Cisco can differ from SR Linux)
- [RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2.2): BGP single best-path tie-breaking
- [RFC 6996 §5](https://www.rfc-editor.org/rfc/rfc6996#section-5): Private Use 16-bit and 32-bit Autonomous System Numbers
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212#section-3): Default eBGP route propagation behavior without policies
- [Nokia SR Linux 25.10 BGP Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux eBGP and routing-policy syntax
- [RFC 4271 §4.1](https://www.rfc-editor.org/rfc/rfc4271#section-4.1): A Border Gateway Protocol 4 (BGP-4)
- [RFC 4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271#section-4.2): A Border Gateway Protocol 4 (BGP-4)
- [RFC 4271 §4.3](https://www.rfc-editor.org/rfc/rfc4271#section-4.3): A Border Gateway Protocol 4 (BGP-4)
- [RFC 4271 §4.4](https://www.rfc-editor.org/rfc/rfc4271#section-4.4): A Border Gateway Protocol 4 (BGP-4)
- [RFC 4271 §8](https://www.rfc-editor.org/rfc/rfc4271#section-8): A Border Gateway Protocol 4 (BGP-4)
- [RFC 5549](https://www.rfc-editor.org/rfc/rfc5549): Advertising IPv4 NLRI with an IPv6 Next Hop
- [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793): BGP Support for Four-Octet AS Number Space
- [RFC 7938 §3.2.3](https://www.rfc-editor.org/rfc/rfc7938#section-3.2.3): Use of BGP for Routing in Large-Scale Data Centers
- [RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938#section-5.1): Use of BGP for Routing in Large-Scale Data Centers
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950): Advertising IPv4 NLRI with an IPv6 Next Hop
