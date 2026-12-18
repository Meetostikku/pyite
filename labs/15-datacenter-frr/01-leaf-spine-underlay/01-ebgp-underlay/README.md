# The Clos fabric and eBGP underlay

## Before you start

- `bgp-best-path-multipath-ecmp-frr`: Border Gateway Protocol (BGP) path selection and why one prefix can have several paths.
- `routing-static-frr`: the Routing Information Base (RIB), the Forwarding Information Base (FIB), and Equal-Cost Multi-Path (ECMP) forwarding.

## Scenario

You are bringing up a small data center fabric. It has two **spines** (`spine1`, `spine2`) and two **leaves** (`leaf1`, `leaf2`), all running FRRouting (FRR), with servers `h1` and `h2` plugged into the leaves. Every `/31` link, `/32` loopback, and `/24` server subnet is addressed and up. Both spines already run External Border Gateway Protocol (eBGP). Right now `h1` cannot reach `h2`. Your job is to bring up eBGP on both leaves.

| Node | Role | Autonomous System Number (ASN) | Loopback (`lo`) | Interfaces |
|------|------|-----|----------------------|------------|
| `spine1` | Spine | `65001` | `10.255.0.1/32` | `eth1` `10.0.1.1/31` → `leaf1`, `eth2` `10.0.3.1/31` → `leaf2` |
| `spine2` | Spine | `65002` | `10.255.0.2/32` | `eth1` `10.0.2.1/31` → `leaf1`, `eth2` `10.0.4.1/31` → `leaf2` |
| `leaf1` | Leaf | `65101` | `10.255.0.11/32` | `eth1` `10.0.1.0/31` → `spine1`, `eth2` `10.0.2.0/31` → `spine2`, `eth3` `192.168.1.1/24` → `h1` |
| `leaf2` | Leaf | `65102` | `10.255.0.12/32` | `eth1` `10.0.3.0/31` → `spine1`, `eth2` `10.0.4.0/31` → `spine2`, `eth3` `192.168.2.1/24` → `h2` |
| `h1`, `h2` | Servers | — | — | `eth1` `192.168.1.10/24` (gw `.1`), `192.168.2.10/24` (gw `.1`) |

## Concepts for this lab

For the full background on Clos scaling, oversubscription, and BGP underlay design, read `dc-reading-clos-underlay`. Everything you need to build and understand this lab is taught here.

### Why a Clos fabric beats a spanning tree

Classic campus networks stacked switches in a Layer 2 (L2) tree. Spanning Tree Protocol (STP) blocked the redundant links so Ethernet frames could not loop forever. That worked while most traffic climbed north-south, out to the Internet. Modern data centers carry mostly **east-west** traffic, from server to server. In a tree, blocking half the uplinks wastes half the bandwidth you paid for. It forces traffic through a single root switch, and any broadcast storm becomes a building-wide outage.

A **two-tier Clos fabric** solves this with one rule about cabling: every **leaf** connects to every **spine**. Leaves never connect to leaves, and spines never connect to spines. Request for Comments (RFC) 7938 §3.2 calls this a *folded three-stage* Clos: it counts leaf, spine and leaf again along a packet's path.

Every leaf-spine link is a routed Layer 3 (L3) point-to-point link with a `/31` subnet (RFC 3021). A `/31` uses both of its addresses for the two router interfaces, so no network or broadcast address is wasted. That cuts the underlay's Internet Protocol (IP) space in half compared with `/30` subnets. Because every link between switches is routed, there are no Layer 2 loops and no STP. Every path between racks crosses exactly three switches (`leaf → spine → leaf`), so latency is the same across the data center.

Clos topologies also make capacity planning predictable. Take a leaf with forty-eight `10 Gbps` server ports (`480 Gbps` downlink) and four `40 Gbps` uplinks to the spines (`160 Gbps` uplink). Its **oversubscription ratio** is `3:1`. Adding spines increases east-west bandwidth across the fabric without touching server cabling. Adding leaves adds server ports without changing the hop count.

### Why large fabrics route the underlay with eBGP

You could route a leaf-spine underlay with an Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS). Large data centers often run **eBGP** on every `/31` link instead (RFC 7938 §4.3, §5.1).

An IGP acts like a shared whiteboard. When any link flaps, every switch in the area floods link-state updates and reruns its Shortest Path First (SPF) calculation. With eBGP, each switch is its own Autonomous System (AS), with a private 16-bit ASN from `64512–65534` (RFC 6996 §5). Here the spines are `65001` and `65002`, and the leaves `65101` and `65102`. A link flap stays local to the prefixes it affects. Routing policy can be enforced at every hop. And operators run one protocol family, BGP, for both underlay and overlay.

Each leaf-spine session follows the BGP Finite State Machine (RFC 4271 §8):

1. The two switches complete a Transmission Control Protocol (TCP) three-way handshake on port `179`.
2. Each sends an `OPEN` carrying its ASN, its BGP Router ID, a Hold Time (FRR's default is `180 s`) and its address-family capabilities (IPv4 unicast).
3. Each confirms with a `KEEPALIVE`, and the session reaches `Established`.

```mermaid
sequenceDiagram
  participant L as leaf1 (AS 65101)
  participant S as spine1 (AS 65001)
  L->>S: TCP SYN (port 179)
  S->>L: TCP SYN-ACK
  L->>S: TCP ACK
  L->>S: OPEN (AS 65101, Router ID, Hold Time 180)
  S->>L: OPEN (AS 65001, Router ID, Hold Time 180)
  L->>S: KEEPALIVE
  S->>L: KEEPALIVE
  Note over L,S: Established
  L->>S: UPDATE 192.168.1.0/24, 10.255.0.11/32
```

Once the session is established, each leaf advertises its `/24` server subnet and its `/32` loopback in BGP `UPDATE` messages. The loopback stays reachable as long as at least one uplink is up. That makes it a stable address, and it later serves as the tunnel endpoint for Virtual Extensible LAN (VXLAN) overlays.

On every eBGP hop, two attributes change:

- The sender **prepends** its own ASN to the `AS_PATH`. A route from `leaf2` reaches `leaf1` as `65001 65102`. Read it right to left: "originated in 65102, then passed through 65001".
- The sender sets the `NEXT_HOP` to its own address on the link. So `leaf1` learns `192.168.2.0/24` with next hop `10.0.1.1`, an address it can reach directly.

That is why an eBGP underlay needs no IGP underneath it: every next hop is one link away.

<details class="deeper"><summary>Going deeper: what BGP messages carry, byte by byte</summary>

Every BGP message starts with the same 19-byte header: a 16-byte Marker of all ones, a 2-byte Length and a 1-byte Type. Type 1 is the BGP OPEN Message (OPEN), 2 the BGP UPDATE message (UPDATE), 3 NOTIFICATION and 4 KEEPALIVE. A KEEPALIVE is nothing else: 19 bytes, header only (RFC 4271 §4.1, §4.4).

**OPEN** (RFC 4271 §4.2) adds Version (4), My Autonomous System (2 bytes), Hold Time (2 bytes), BGP Identifier (the router ID, 4 bytes) and Optional Parameters. The parameters carry **capabilities** (RFC 5492), the features each side supports. You'll see these on this fabric:

- Multiprotocol Extensions (code 1) names the address families, such as IPv4 unicast or, later, Ethernet VPN (EVPN).
- Route Refresh (code 2) lets a peer ask for routes again after a policy change.
- Four-octet AS numbers (code 65, RFC 6793).
- FRR also sends a hostname capability, which is why `show bgp summary` can show peer names.

Only address families that *both* sides list become active.

**UPDATE** (RFC 4271 §4.3) has three parts: withdrawn routes (prefixes no longer reachable), path attributes, and Network Layer Reachability Information (NLRI), the prefixes that share those attributes. leaf1's first UPDATE to spine1 carries, among others, the BGP ORIGIN Path Attribute (ORIGIN), AS_PATH and NEXT_HOP:

| Attribute | Type code | Value on leaf1 → spine1 |
|---|---|---|
| ORIGIN | 1 | `i` (IGP): a `network` line originated it; `redistribute` would give `?` (incomplete) |
| AS_PATH | 2 | `65101` |
| NEXT_HOP | 3 | `10.0.1.0`, leaf1's end of the link |
| NLRI | — | `192.168.1.0/24`, `10.255.0.11/32` |

One UPDATE can carry many prefixes, as long as they share the same attributes. That is how BGP sends a full table quickly.

Here is that UPDATE laid out after its 19-byte header. Each prefix in the NLRI is one length byte
(in bits) followed by only as many bytes as the prefix needs (RFC 4271 §4.3). So a `/24` costs 4
bytes on the wire and a `/32` costs 5:

```figure
type: header
title: leaf1's UPDATE to spine1, after the 19-byte header
note: "Layout from RFC 4271 §4.3; prefix encoding <length, prefix> from the same section."
fields:
  - {name: Withdrawn Routes Length, short: Withdrawn Length, bits: 16, value: 0, about: "nothing withdrawn in a first UPDATE"}
  - {name: Total Path Attribute Length, short: Attribute Length, bits: 16, about: "bytes of path attributes that follow"}
  - {name: Path Attributes, bytes: var, value: "ORIGIN, AS_PATH 65101, NEXT_HOP 10.0.1.0", about: "each one flags, type code, length, value"}
  - {name: NLRI prefix 1 length, short: Len, bits: 8, value: 24, highlight: true, about: "prefix length in bits"}
  - {name: NLRI prefix 1, short: Prefix, bits: 24, value: "192.168.1", highlight: true, about: "3 bytes: c0 a8 01; the final .0 isn't sent"}
  - {name: NLRI prefix 2 length, short: Len, bits: 8, value: 32}
  - {name: NLRI prefix 2, short: Prefix, bits: 32, value: 10.255.0.11, about: "a /32 needs all 4 bytes"}
```

There's no count of prefixes. The receiver knows where the NLRI ends because the message length in
the header, minus everything before it, is what's left (RFC 4271 §4.3).

</details>

### What BGP advertises on FRR: `network` statements

BGP does not advertise a router's interfaces on its own. On FRR you tell it which prefixes to originate. A `network 192.168.1.0/24` line under `address-family ipv4 unicast` means "originate this prefix, as long as an exactly matching route is in my routing table". The server subnet is a connected route on `eth3`, so it qualifies the moment `eth3` is up. The loopback `10.255.0.11/32` qualifies through `lo`.

You could use `redistribute connected` instead. But in this lab every node also has a management network (`172.20.20.0/24` on `eth0`) that the lab platform uses to reach it. `redistribute connected` would leak that network into the fabric, and every node would then see every other node's management subnet as a BGP route. Two explicit `network` lines say exactly what this leaf brings to the fabric: one loopback and one server subnet.

```show
title: network lines originate exactly two prefixes
text: Simulated. What leaf1 advertises with two network lines, and what redistribute connected would add.
simulate:
  - caption: The network lines match routes already in leaf1's table, the loopback 10.255.0.11/32 on lo and the connected 192.168.1.0/24 on eth3, so leaf1 originates those two.
    send: [{from: leaf1, to: spine1, label: "UPDATE .11/32, 192.168.1.0/24", color: "#2b8a3e"}]
    ports: {leaf1:eth3: {text: network line, tone: ok}}
  - caption: With redistribute connected instead, leaf1 would also advertise the lab platform's management network 172.20.20.0/24 on eth0, and every node would learn every other node's management subnet through BGP.
    send: [{from: leaf1, to: spine1, label: "UPDATE 172.20.20.0/24", color: "#c92a2a", drop: "not wanted"}]
```

### Default deny: no policy, no routes

RFC 8212 §3 says an eBGP speaker MUST NOT accept or advertise routes until an explicit import and export policy is attached. FRR enforces this with `bgp ebgp-requires-policy`, which is on by default. An eBGP session can reach `Established` and still exchange zero routes. `show bgp summary` then shows `(Policy)` in place of the prefix counts.

On FRR a policy is a **route-map**, applied to a neighbor `in` (import) or `out` (export). The smallest one, `route-map accept-all permit 10`, has no `match` lines, so it permits every route. That is enough to bring the fabric up; lab 3 tightens the export side.

```show
title: Established is not enough, RFC 8212 default deny
text: Simulated. leaf1's session to spine1 comes up before any route-map is attached.
start:
  ports: {leaf1:eth1: {text: no route-map, tone: warn}}
simulate:
  - caption: The TCP session and OPEN exchange succeed and KEEPALIVEs flow. With no route-map out, bgp ebgp-requires-policy lets leaf1 advertise nothing, and show bgp summary shows (Policy) in place of the prefix counts.
    send: [{from: leaf1, to: spine1, label: KEEPALIVE, color: "#1c7ed6"}]
  - caption: Task 1 attaches accept-all in and out. leaf1 now advertises the prefixes its two network lines originate, its loopback and the server subnet.
    send: [{from: leaf1, to: spine1, label: "UPDATE .11/32, 192.168.1.0/24", color: "#2b8a3e"}]
    ports: {leaf1:eth1: {text: accept-all, tone: ok}}
```

### Reading the `show` output in this lab

`show bgp summary` gives one line per neighbor:

- `Neighbor` and `AS` name the peer.
- `MsgRcvd`/`MsgSent` count BGP messages each way.
- `Up/Down` is how long the session has been in its current state.
- `State/PfxRcd` shows the state name (`Active`, `Connect`) while the session is down. Once it's `Established`, it shows the number of prefixes accepted from the peer.
- `PfxSnt` counts prefixes sent.

`show bgp ipv4 unicast 192.168.2.0/24` lists every path `leaf1` holds for one prefix:

| Field | Meaning |
|---|---|
| `Paths: (2 available, best #1, ...)` | Total candidate paths in `leaf1`'s BGP RIB for this prefix, and which one won |
| `Advertised to peers:` | Peers to which `leaf1` re-advertised its best path—watch this line closely for valley routing |
| `65001 65102` | The `AS_PATH`, from the nearest neighbor (`65001`) to the origin (`65102`) |
| `10.0.1.1 from 10.0.1.1 (10.255.0.1)` | Next hop, the neighbor that sent the path, and that neighbor's router ID |
| `Origin IGP, valid, external` | Origin code `i`; `valid` means the next hop is reachable; `external` means learned over eBGP |
| `best (Router ID)` | This path won, and the decision step that decided it |

`show ip route 192.168.2.0/24` then shows what reached the kernel: one line per next hop, with `*` marking next hops installed in the FIB. `Known via "bgp", distance 20` says the route came from BGP with administrative distance 20, the eBGP default (iBGP is 200). The zebra daemon uses that distance to choose between routes to the same prefix from different protocols.

FRR is several daemons. `bgpd` runs BGP and holds the BGP table. It hands its best routes to `zebra`, which picks among protocols and programs the Linux kernel's forwarding table. `show bgp` asks `bgpd`; `show ip route` asks `zebra`. When a route is in the first and not the second, the problem is between them.

## Part 1 — Bring up eBGP on the leaves

Every leaf-spine link in this topology is already addressed with a `/31` subnet. Both spines (`spine1` in AS `65001`, `spine2` in AS `65002`) are already configured to peer with `leaf1` and `leaf2`.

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

When you bring up eBGP on a leaf, it opens TCP port 179 sessions to both spines. It exchanges `OPEN` messages carrying its ASN and router ID. Then it advertises its loopback and server `/24` from its two `network` lines, because `accept-all` permits all routes in and out.

```show
title: eBGP underlay session bring-up on leaf1–spine1
text: Step through the session coming up and the first prefixes crossing it. After Task 1, Live animates real BGP messages on leaf1–spine1.
live: {link: "leaf1:eth1", filter: "tcp port 179", match: "OPEN|UPDATE|KEEPALIVE", label: "BGP", color: "#1c7ed6"}
simulate:
  - caption: Once TCP port 179 is up between 10.0.1.0 and 10.0.1.1, leaf1 sends an OPEN with its own ASN and router ID.
    send:
      - {from: leaf1, to: spine1, label: "OPEN AS 65101", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65101", BGP ID: 10.255.0.11, Hold Time: 180 s, Source: 10.0.1.0, Destination: 10.0.1.1}, tag: [My AS, BGP ID]}
  - caption: spine1 answers with its own OPEN. The ASNs differ, so this is an eBGP session, and after a KEEPALIVE each way it is Established.
    send:
      - {from: spine1, to: leaf1, label: "OPEN AS 65001", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", BGP ID: 10.255.0.1, Hold Time: 180 s, Source: 10.0.1.1, Destination: 10.0.1.0}, tag: [My AS, BGP ID]}
  - caption: leaf1's network line originates h1's subnet, and accept-all lets it out. It carries leaf1's ASN in the AS path and leaf1 as next hop.
    send:
      - {from: leaf1, to: spine1, label: "UPDATE 192.168.1.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65101", Next hop: 10.0.1.0}, tag: [NLRI, AS_PATH]}
  - caption: spine1 advertises its loopback the same way. Every switch learns routes only from its directly connected neighbours, hop by hop.
    send:
      - {from: spine1, to: leaf1, label: "UPDATE 10.255.0.1/32", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.1/32, AS_PATH: "65001", Next hop: 10.0.1.1}, tag: [NLRI, AS_PATH]}
```

Task 1 also adds one line that needs explaining, `bgp bestpath compare-routerid`. When two eBGP paths tie on every attribute, FRR prefers the **older** one (RFC 5004), so a route doesn't flap between peers every time one of them refreshes. That makes the winner depend on which spine happened to answer first. `bgp bestpath compare-routerid` switches that rule off and goes straight to the router-ID comparison, so every learner sees the same winner. The spines in this lab already use it, and you add it on the leaves.

**Predict.** After you bring up eBGP on both leaves with an `accept-all` route-map, how many BGP paths to `192.168.2.0/24` will `leaf1` learn? And how many next hops will `leaf1` install in its forwarding table?

**Task 1.** On `leaf1`, create an `accept-all` route-map and configure eBGP (AS `65101`, router ID `10.255.0.11`) peering with `spine1` (`10.0.1.1`, AS `65001`) and `spine2` (`10.0.2.1`, AS `65002`) in a peer group `spines`. Originate the loopback and the server subnet with `network` lines.

```on:leaf1
configure terminal
route-map accept-all permit 10
exit
router bgp 65101
 bgp router-id 10.255.0.11
 bgp bestpath compare-routerid
 neighbor spines peer-group
 neighbor 10.0.1.1 remote-as 65001
 neighbor 10.0.1.1 peer-group spines
 neighbor 10.0.2.1 remote-as 65002
 neighbor 10.0.2.1 peer-group spines
 address-family ipv4 unicast
  network 10.255.0.11/32
  network 192.168.1.0/24
  neighbor spines route-map accept-all in
  neighbor spines route-map accept-all out
 exit-address-family
end
```

A **peer group** is a template: settings on `spines` (here the two route-maps) apply to every neighbor in it. Each spine is in a different AS, so `remote-as` goes on the neighbor, not on the group.

**Task 2.** Configure the mirror eBGP underlay on `leaf2` (AS `65102`, router ID `10.255.0.12`) peering with `spine1` (`10.0.3.1`, AS `65001`) and `spine2` (`10.0.4.1`, AS `65002`).

```on:leaf2
configure terminal
route-map accept-all permit 10
exit
router bgp 65102
 bgp router-id 10.255.0.12
 bgp bestpath compare-routerid
 neighbor spines peer-group
 neighbor 10.0.3.1 remote-as 65001
 neighbor 10.0.3.1 peer-group spines
 neighbor 10.0.4.1 remote-as 65002
 neighbor 10.0.4.1 peer-group spines
 address-family ipv4 unicast
  network 10.255.0.12/32
  network 192.168.2.0/24
  neighbor spines route-map accept-all in
  neighbor spines route-map accept-all out
 exit-address-family
end
```

```quiz
question: "Before any route-map is attached, `show bgp summary` on leaf1 shows the spine sessions as Established but `(Policy)` instead of prefix counts. Why?"
choices:
  - text: "bgp ebgp-requires-policy (RFC 8212) blocks routes in both directions until a route-map is applied"
    correct: true
    why: "The session can be up, but FRR exchanges no routes on eBGP without import and export policies."
  - text: "The spines have no routes to send"
    why: "The spines do have routes; leaf1 just won't accept them without a policy."
  - text: "The network lines are wrong"
    why: "Wrong network lines would affect what leaf1 sends, not show (Policy) for both directions."
```

```quiz
question: "Why does this lab use network lines rather than redistribute connected?"
choices:
  - text: "redistribute connected would also advertise the 172.20.20.0/24 management network on eth0"
    correct: true
    why: "network lines originate exactly the prefixes named, the loopback and the server subnet."
  - text: "redistribute connected doesn't work with eBGP"
    why: "It works with any BGP session; the problem is that it advertises too much."
  - text: "network lines advertise prefixes even if the interface is down"
    why: "A network line needs a matching route in the routing table, so a down interface's subnet isn't advertised."
```

## Part 2 — Two paths, one winner

Inspect `leaf1`'s neighbors, BGP table, and route table for `192.168.2.0/24`. Then ping `h2` from `h1`:

```on:leaf1
show bgp summary
show bgp ipv4 unicast 192.168.2.0/24
show ip route 192.168.2.0/24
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

Both sessions are up, each with three prefixes received and six sent:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65001        13        16        6    0    0 00:00:12            3        6 N/A
10.0.2.1        4      65002        13        16        6    0    0 00:00:12            3        6 N/A
```

`leaf1` sends six prefixes but owns only two. The other four are routes it learned from one spine and passes on to the other: keep that number in mind for lab 3. Now look at the BGP paths on `leaf1`. Both are `valid`, yet only the first is `best`:

```text
BGP routing table entry for 192.168.2.0/24, version 5
Paths: (2 available, best #1, table default)
  Advertised to peers:
  10.0.1.1 10.0.2.1
  65001 65102
    10.0.1.1 from 10.0.1.1 (10.255.0.1)
      Origin IGP, valid, external, best (Router ID)
  65002 65102
    10.0.2.1 from 10.0.2.1 (10.255.0.2)
      Origin IGP, valid, external
```

And the kernel route has a single next hop:

```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.0.1.1, via eth1, weight 1
```

### What happened

Both spines re-advertised `leaf2`'s subnet `192.168.2.0/24` to `leaf1`. That gives `leaf1` two valid paths: `65001 65102` through `spine1` and `65002 65102` through `spine2`. To choose between them, `leaf1` runs the BGP decision process (RFC 4271 §9.1.2.2), one step at a time:

| Step | Path via `spine1` | Path via `spine2` |
|---|---|---|
| Highest Local Preference | `100` (default) | `100` (default) |
| Shortest `AS_PATH` | length `2` | length `2` |
| Lowest Origin | `i` | `i` |
| Lowest Multi-Exit Discriminator (MED) | tie | tie |
| eBGP over Internal BGP (iBGP) | eBGP | eBGP |
| Lowest IGP cost to the next hop | directly connected | directly connected |
| Older path (RFC 5004) | skipped: `compare-routerid` | skipped: `compare-routerid` |
| Lowest router ID | `10.255.0.1`, wins | `10.255.0.2` |

Every attribute tied, so `leaf1` broke the tie on the lowest BGP router ID: `best (Router ID)`, `10.255.0.1 < 10.255.0.2`. It installed only `eth1` (`spine1`) and left `spine2` idle.

```show
title: Two valid paths, one winner by router ID
text: Simulated. How leaf1 picks one path to 192.168.2.0/24.
tables:
  "leaf1: paths to 192.168.2.0/24":
    columns: [via, AS path, result]
    rows: []
simulate:
  - caption: leaf2 advertises 192.168.2.0/24 out both uplinks, and each spine passes it on with its own ASN in front.
    send:
      - {path: [leaf2, spine1, leaf1], label: "65001 65102", color: "#1c7ed6"}
      - {path: [leaf2, spine2, leaf1], label: "65002 65102", color: "#1c7ed6", at: 0.3}
    tables: {"leaf1: paths to 192.168.2.0/24": {set: [[spine1, "65001 65102", valid], [spine2, "65002 65102", valid]]}}
  - caption: Local Preference, AS path length, Origin, Multi-Exit Discriminator (MED), eBGP and IGP cost all tie. Left alone, FRR would now keep whichever path is older, so the winner would depend on which spine answered first.
  - caption: With bgp bestpath compare-routerid, FRR skips the age rule and compares router IDs. spine1's 10.255.0.1 is lower, so its path wins on every leaf, every time.
    tables: {"leaf1: paths to 192.168.2.0/24": {set: [[spine1, "65001 65102", "best (Router ID)"]]}}
    ports: {leaf1:eth1: {text: in FIB, tone: ok}, leaf1:eth2: {text: valid · idle, tone: warn}}
```

Even with two valid paths, `leaf1` installs only **one** next hop in its FIB and leaves `spine2` idle. FRR's `maximum-paths` already defaults to 64, so why? That is the subject of the next lab.

<details class="deeper"><summary>Going deeper: FRR's full best-path order</summary>

FRR compares two paths step by step and stops at the first difference (FRR documentation, "Route Selection"):

1. Highest weight (a local, Cisco-style value; never sent to peers).
2. Highest Local Preference.
3. Locally originated (`network`, `redistribute`, aggregates) over learned.
4. Shortest AS_PATH.
5. Lowest ORIGIN: IGP < Exterior Gateway Protocol (EGP, BGP's long-retired predecessor) < incomplete.
6. Lowest MED, by default only between paths from the same neighbouring AS.
7. eBGP over iBGP.
8. Lowest IGP cost to the next hop.
9. Multipath check: paths that tie this far are candidates for ECMP forwarding (next lab).
10. Already-selected external path: of two eBGP paths, keep the current best (RFC 5004). Skipped with `bgp bestpath compare-routerid`.
11. Lowest router ID.
12. Shortest cluster list (route reflection), then the peer address as a last resort.

SR Linux has no "already selected" step, so on the SR Linux version of this lab the router ID always decides. This is one reason to pin `compare-routerid` in a multi-vendor fabric: both platforms then make the same choice.

</details>

Notice the `Advertised to peers:` line too: `leaf1` sent its best path to **both** spines. FRR sends a route even to the peer it came from. `spine1` throws it away on receipt, because it sees its own AS `65001` in the `AS_PATH`. The copy sent to `spine2` is worse: `spine2` accepts a path to `leaf2`'s subnet that runs `spine2 → leaf1 → spine1 → leaf2`. We fix the single next hop in the next lab and the leaked routes in lab 3.

```show
title: leaf1 sends spine1's route back up the fabric
text: Simulated. accept-all on the way out means everything leaf1 knows goes back up.
simulate:
  - caption: leaf1's best path to 192.168.2.0/24 came from spine1, AS path 65001 65102.
    send: [{from: spine1, to: leaf1, label: "65001 65102", color: "#1c7ed6"}]
  - caption: FRR sends it to both spines, adding 65101. spine1 sees its own AS 65001 in the path and discards it on receipt.
    send: [{from: leaf1, to: spine1, label: "65101 65001 65102", color: "#c92a2a", drop: "own AS in path"}]
  - caption: spine2, AS 65002, finds nothing of its own in the path and keeps it, a path to leaf2 that runs down through leaf1 and up through spine1. Lab 3 removes it.
    send: [{from: leaf1, to: spine2, label: "65101 65001 65102", color: "#c92a2a"}]
    ports: {spine2:eth1: {text: valley path, tone: bad}}
```

<details class="deeper"><summary>Going deeper: scaling Clos tiers, 4-byte private ASNs, and RFC 8212</summary>

Need more server ports? Add leaves (up to the spines' port count). Need more east-west bandwidth? Add spines (up to the leaves' uplink count). A two-tier fabric with 32-port spines tops out at 32 leaves. So hyperscale fabrics add a tier of "super-spines" connecting pods, a five-stage Clos (RFC 7938 §3.2.3). When a fabric outgrows the 1,023 16-bit private ASNs (`64512–65534`), operators use the 32-bit private ASN range `4200000000–4294967294` (RFC 6996 §5).

FRR rejects all routes in and out of an eBGP session until a route-map is attached in each direction (`bgp ebgp-requires-policy`, RFC 8212 §3). SR Linux does the same; some vendors, Junos among them, still accept and advertise by default unless configured otherwise.

FRR's `frr defaults datacenter` profile (used by many Clos deployments) changes several defaults at once:

- faster timers (keepalive 3 s, hold 9 s);
- logging of neighbor changes;
- deterministic MED;
- `bgp ebgp-requires-policy` *off*, so a datacenter-profile router exchanges routes with no route-map at all.

This lab uses `frr defaults traditional` so you set each knob yourself and see what it does.

</details>

<details class="deeper"><summary>Going deeper: why `/31` links work</summary>

A `/30` has four addresses: network, two hosts, broadcast. On a point-to-point link there is nobody to broadcast to, so RFC 3021 lets a `/31` use both of its addresses as hosts. `10.0.1.0/31` gives `leaf1` `.0` and `spine1` `.1`. In a fabric with 64 leaves and 4 spines, that is 256 links and 512 addresses instead of 1,024. Linux and FRR support it fully. The one trap is an old host or tool that treats `.0` as a network address and refuses to ping it.

</details>

```quiz
question: "After Tasks 1 and 2, leaf1 holds two valid paths to 192.168.2.0/24. Why is only the path via spine1 installed?"
choices:
  - text: "Every attribute ties and, with compare-routerid, the lower router ID 10.255.0.1 wins; only that best path goes in the FIB for now"
    correct: true
    why: "The decision process ends at the router ID; why the second path doesn't join as ECMP is the next lab's subject."
  - text: "spine1's AS path is shorter"
    why: "Both are two ASNs long, `65001 65102` and `65002 65102`."
  - text: "spine2's session isn't up"
    why: "spine2's path is listed as valid, so its session is established; it just lost the tie-break."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-ebgp-underlay-frr
```

## Security lens

- An `accept-all` import route-map lets a compromised leaf or rogue peer inject any prefix, such as another rack's `/24` or a more-specific `/25`. That can hijack east-west traffic across the fabric.
- Unauthenticated TCP port 179 sessions on fabric links can be reset or spoofed by anyone who gains access to a leaf-spine link.
- Notice it: `show bgp summary` shows unexpected `State/PfxRcd` counts, or `show bgp ipv4 unicast` shows unfamiliar prefixes.
- Stop it: enforce strict prefix-list import/export filters per role (covered in lab 3) and add `neighbor spines maximum-prefix` limits. Authenticate eBGP sessions with TCP Authentication Option (TCP-AO) or `neighbor ... password`, plus Time to Live (TTL) hop-limit checks (`neighbor ... ttl-security hops 1`).

## Further consideration

1. Many operators run IS-IS or OSPF as the underlay and iBGP only for the overlay, while hyperscalers prefer eBGP for the underlay (RFC 7938 §5.1). What operational problems does eBGP solve at 1,000+ switches? What extra complexity does it introduce when you layer an overlay on top?
2. This lab configured `/31` Internet Protocol version 4 (IPv4) addresses on every leaf-spine link. How does BGP unnumbered (RFC 5549 / RFC 8950, `neighbor eth1 interface remote-as external` on FRR) eliminate `/31` link addressing using Internet Protocol version 6 (IPv6) link-local addresses learned from Router Advertisements? What changes when you run `traceroute`?
3. You used `network` lines instead of `redistribute connected`. Which connected prefixes on `leaf1` would `redistribute connected` have advertised, and which of them would you not want in the fabric?

## Reference

- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271), A Border Gateway Protocol 4 (BGP-4): [§4](https://www.rfc-editor.org/rfc/rfc4271#section-4) message formats and path attributes; [§4.1](https://www.rfc-editor.org/rfc/rfc4271#section-4.1) the 19-byte header; [§4.2](https://www.rfc-editor.org/rfc/rfc4271#section-4.2) OPEN; [§4.3](https://www.rfc-editor.org/rfc/rfc4271#section-4.3) UPDATE layout, NLRI as <length, prefix> with the prefix padded only to a byte boundary, NLRI length derived from the message length (Going deeper: byte by byte); [§4.4](https://www.rfc-editor.org/rfc/rfc4271#section-4.4) KEEPALIVE; [§8](https://www.rfc-editor.org/rfc/rfc4271#section-8) the session state machine; [§9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2.2) single best-path tie-breaking (Part 2)
- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938), Use of BGP for Routing in Large-Scale Data Centers: [§3.2](https://www.rfc-editor.org/rfc/rfc7938#section-3.2) Clos topology, [§3.2.3](https://www.rfc-editor.org/rfc/rfc7938#section-3.2.3) five-stage Clos, [§4.3](https://www.rfc-editor.org/rfc/rfc7938#section-4.3) eBGP-only underlay, [§5.1](https://www.rfc-editor.org/rfc/rfc7938#section-5.1) why BGP
- [RFC 5004](https://www.rfc-editor.org/rfc/rfc5004): Avoid BGP best path transitions from one external to another (FRR's "older path" rule)
- [RFC 6996 §5](https://www.rfc-editor.org/rfc/rfc6996#section-5): Private Use 16-bit and 32-bit Autonomous System Numbers
- [RFC 5492](https://www.rfc-editor.org/rfc/rfc5492): capabilities advertisement in OPEN
- [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793): BGP Support for Four-Octet AS Number Space
- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021): 31-bit prefixes on point-to-point links
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212#section-3): Default eBGP route propagation behavior without policies
- [RFC 5549](https://www.rfc-editor.org/rfc/rfc5549) and [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950), which replaces it: Advertising IPv4 NLRI with an IPv6 Next Hop (Further consideration 2)
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `network`, peer groups, `bgp bestpath compare-routerid`, `bgp ebgp-requires-policy`
- [FRR 10.4 user guide: BGP, Route Selection](https://docs.frrouting.org/en/latest/bgp.html#route-selection): the decision steps in order
- [FRR 10.4 source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `FRR_CFG_DEFAULT_*` entries for the `datacenter` profile (timers, log-neighbor-changes, deterministic-med, ebgp-requires-policy off; no multipath-relax entry)
