# The Clos fabric and eBGP underlay

## Before you start

- `bgp-best-path-multipath-ecmp`: Border Gateway Protocol (BGP) path selection and why BGP installs one best path by default.
- `routing-static`: the Routing Information Base (RIB), the Forwarding Information Base (FIB), and Equal-Cost Multi-Path (ECMP) forwarding.

## Scenario

You are bringing up a small data center fabric. It has two **spines** (`spine1`, `spine2`) and two **leaves** (`leaf1`, `leaf2`), all running Nokia SR Linux, with servers `h1` and `h2` plugged into the leaves. Every `/31` link, `/32` loopback, and `/24` server subnet is addressed and up. Both spines already run External Border Gateway Protocol (eBGP). Right now `h1` cannot reach `h2`. Your job is to bring up eBGP on both leaves.

| Node | Role | Autonomous System Number (ASN) | Loopback (`system0`) | Interfaces |
|------|------|-----|----------------------|------------|
| `spine1` | Spine | `65001` | `10.255.0.1/32` | `e1-1` `10.0.1.1/31` → `leaf1`, `e1-2` `10.0.3.1/31` → `leaf2` |
| `spine2` | Spine | `65002` | `10.255.0.2/32` | `e1-1` `10.0.2.1/31` → `leaf1`, `e1-2` `10.0.4.1/31` → `leaf2` |
| `leaf1` | Leaf | `65101` | `10.255.0.11/32` | `e1-1` `10.0.1.0/31` → `spine1`, `e1-2` `10.0.2.0/31` → `spine2`, `e1-3` `192.168.1.1/24` → `h1` |
| `leaf2` | Leaf | `65102` | `10.255.0.12/32` | `e1-1` `10.0.3.0/31` → `spine1`, `e1-2` `10.0.4.0/31` → `spine2`, `e1-3` `192.168.2.1/24` → `h2` |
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
2. Each sends an `OPEN` carrying its ASN, its BGP Router ID, a Hold Time (default `90 s`) and its address-family capabilities (`ipv4-unicast`).
3. Each confirms with a `KEEPALIVE`, and the session reaches `Established`.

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

Once the session is established, each leaf advertises its `/24` server subnet and its `/32` `system0` loopback in BGP `UPDATE` messages. The loopback stays reachable as long as at least one uplink is up. That makes it a stable address, and it later serves as the tunnel endpoint for Virtual Extensible LAN (VXLAN) overlays.

On every eBGP hop, two attributes change:

- The sender **prepends** its own ASN to the `AS_PATH`. A route from `leaf2` reaches `leaf1` as `[65001, 65102]`. Read it right to left: "originated in 65102, then passed through 65001".
- The sender sets the `NEXT_HOP` to its own address on the link. So `leaf1` learns `192.168.2.0/24` with next hop `10.0.1.1`, an address it can reach directly.

That is why an eBGP underlay needs no IGP underneath it: every next hop is one link away.

<details class="deeper"><summary>Going deeper: what BGP messages carry, byte by byte</summary>

Every BGP message starts with the same 19-byte header: a 16-byte Marker of all ones, a 2-byte Length and a 1-byte Type. Type 1 is the BGP OPEN Message (OPEN), 2 the BGP UPDATE message (UPDATE), 3 NOTIFICATION and 4 KEEPALIVE. A KEEPALIVE is nothing else: 19 bytes, header only (RFC 4271 §4.1, §4.4).

**OPEN** (RFC 4271 §4.2) adds Version (4), My Autonomous System (2 bytes), Hold Time (2 bytes), BGP Identifier (the router ID, 4 bytes) and Optional Parameters. The parameters carry **capabilities** (RFC 5492), the features each side supports. You'll see three on this fabric:

- Multiprotocol Extensions (code 1) names the address families, such as IPv4 unicast or, later, Ethernet VPN (EVPN).
- Route Refresh (code 2) lets a peer ask for routes again after a policy change.
- Four-octet AS numbers (code 65, RFC 6793) carries the real ASN when it doesn't fit in the 2-byte field.

Only address families that *both* sides list become active.

**UPDATE** (RFC 4271 §4.3) has three parts: withdrawn routes (prefixes no longer reachable), path attributes, and Network Layer Reachability Information (NLRI), the prefixes that share those attributes. leaf1's first UPDATE to spine1 carries three path attributes: the BGP ORIGIN Path Attribute (ORIGIN), AS_PATH and NEXT_HOP. These are the values captured on spine1's `e1-1` after Task 1:

| Attribute | Type code | Value on leaf1 → spine1 |
|---|---|---|
| ORIGIN | 1 | `i` (IGP, value `0`): SR Linux sets it for the local routes its export policy advertises |
| AS_PATH | 2 | `65101` |
| NEXT_HOP | 3 | `10.0.1.0`, leaf1's end of the link |
| NLRI | — | `10.255.0.11/32`, `10.0.1.0/31`, `10.0.2.0/31`, `192.168.1.0/24` |

One UPDATE can carry many prefixes, as long as they share the same attributes. That is how BGP sends a full table quickly. Here four prefixes share one set: the loopback, both uplink `/31`s and the server subnet. They are there because `accept-all` exports every local route in the default network instance (see "What `accept-all` exports on SR Linux" in the Part 2 fold). The whole message is 62 bytes.

Here is that UPDATE laid out after its 19-byte header. Each prefix in the NLRI is one length byte
(in bits) followed by only as many bytes as the prefix needs (RFC 4271 §4.3). So a `/24` costs 4
bytes on the wire and a `/32` or `/31` costs 5. The prefixes are in the order they were captured. The sizes add up: 2 + 2 + 20 bytes of attributes + 19 bytes of NLRI, after the 19-byte header, make the 62-byte message:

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

There's no count of prefixes. The receiver knows where the NLRI ends because the message length in
the header, minus everything before it, is what's left (RFC 4271 §4.3).

</details>

### Default deny: no policy, no routes

RFC 8212 §3 says an eBGP speaker MUST NOT accept or advertise routes until explicit `import-policy` and `export-policy` statements are attached. SR Linux enforces this strictly. An eBGP session can reach `established` state and still exchange zero routes until both policies are configured.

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

### Reading the `show` output in this lab

You will inspect `show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24` on SR Linux. Read each field as follows:

| Field | Meaning |
|---|---|
| `Received Paths` | Total candidate paths in `leaf1`'s BGP RIB for this prefix |
| `<Best,Valid,Used,>` | `Valid` means next hop is reachable; `Best` won the BGP decision process; `Used` means installed in the FIB |
| `Route source` | The neighbor IP address (`10.0.1.1` = `spine1`, `10.0.2.1` = `spine2`) that advertised this path |
| `Path : i [65001, 65102]` | Origin code `i` (IGP/locally originated) followed by `AS_PATH` from nearest neighbor (`65001`) to origin (`65102`) |
| `Path 1 was advertised to` | Peers to which `leaf1` re-advertised its best path—watch this line closely for valley routing |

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

When you bring up eBGP on a leaf, it opens TCP port 179 sessions to both spines. It exchanges `OPEN` messages carrying its ASN and router ID. Then it advertises its connected loopback and server `/24`, because `accept-all` permits all routes in and out.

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
  - caption: spine1 advertises its loopback the same way. Every switch learns routes only from its directly connected neighbors, hop by hop.
    send:
      - {from: spine1, to: leaf1, label: "UPDATE 10.255.0.1/32", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.1/32, AS_PATH: "65001", Next hop: 10.0.1.1}, tag: [NLRI, AS_PATH]}
```

The same bring-up as it really happened on the leaf1–spine1 cable, from a capture of one run of Task 1:

```show
title: leaf1 and spine1 open their session, message by message
text: Every BGP message on leaf1's link to spine1 while Task 1 was committed, in order, with the time each one left.
simplifies: TCP's own acknowledgments are left out, and each End-of-RIB marker (an empty UPDATE) is drawn with the UPDATE it followed. Times are from one run.
scene:
  type: ladder
  from: "dc-leaf-spine-underlay-ebgp-underlay, capture on leaf1 e1-1, tcp port 179, SR Linux 25.10"
  parties: [{leaf1: "leaf1 (AS 65101)"}, {spine1: "spine1 (AS 65001)"}]
start: {mark: {leaf1: {text: no BGP yet, tone: muted}, spine1: {text: waiting for leaf1, tone: muted}}}
simulate:
  - caption: "spine1 was already configured and keeps trying, so it is spine1 that opens the TCP connection to port 179, a three-way handshake."
    send:
      - {from: spine1, to: leaf1, label: "TCP SYN to port 179", time: "0 s"}
      - {from: leaf1, to: spine1, label: "TCP SYN-ACK", time: "+3 ms"}
      - {from: spine1, to: leaf1, label: "TCP ACK", time: "+6 ms"}
  - caption: "Each side introduces itself in an OPEN: its AS number, how long it will wait in silence before giving up (the hold time, 90 s on both), and its router ID. Both also offer the same four capabilities, such as 4-byte AS numbers and route refresh."
    send:
      - {from: spine1, to: leaf1, label: "OPEN: I am AS 65001", time: "+6 ms", pdu: {proto: BGP OPEN, My AS: "65001", Hold Time: 90 s, BGP ID: 10.255.0.1, Capabilities: "MP, route refresh, 4-byte AS, GR"}, tag: [My AS, Hold Time]}
      - {from: leaf1, to: spine1, label: "OPEN: I am AS 65101", time: "+9 ms", pdu: {proto: BGP OPEN, My AS: "65101", Hold Time: 90 s, BGP ID: 10.255.0.11, Capabilities: "MP, route refresh, 4-byte AS, GR"}, tag: [My AS, Hold Time]}
  - caption: "A KEEPALIVE each way says \"I accept your OPEN\". The session is now up (Established), 30 ms after the first SYN."
    send:
      - {from: spine1, to: leaf1, label: "KEEPALIVE: OPEN accepted", time: "+12 ms"}
      - {from: leaf1, to: spine1, label: "KEEPALIVE: OPEN accepted", time: "+30 ms"}
    mark: {leaf1: {text: Established, tone: ok}, spine1: {text: Established, tone: ok}}
  - caption: "About 4.7 s later leaf1 sends its own routes, which accept-all lets out: its loopback, its two uplink /31s and h1's subnet. Its own AS is the whole AS path, and it names itself as next hop. An empty UPDATE follows, the End-of-RIB marker: \"that is everything I have\"."
    send:
      - {from: leaf1, to: spine1, label: "UPDATE: 4 routes, then End-of-RIB", time: "+4.75 s", pdu: {proto: BGP UPDATE, NLRI: "10.255.0.11/32, 2 x /31, 192.168.1.0/24", AS_PATH: "65101", Next hop: 10.0.1.0}, tag: [AS_PATH, Next hop]}
  - caption: "spine1 sends what it has: its own loopback, with AS path 65001 and next hop 10.0.1.1, and its End-of-RIB."
    send:
      - {from: spine1, to: leaf1, label: "UPDATE: 10.255.0.1/32, then End-of-RIB", time: "+5.00 s", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.1/32, AS_PATH: "65001", Next hop: 10.0.1.1}, tag: [NLRI, AS_PATH]}
  - caption: "4 s after that, leaf1 passes spine1 a route it learned from spine2: spine2's loopback, AS path 65101 65002. accept-all exports what leaf1 learns too, so it sends spine2's routes up to spine1. Part 2 and the valley-routes lab come back to this."
    send:
      - {from: leaf1, to: spine1, label: "UPDATE: 10.255.0.2/32 via 65101 65002", time: "+8.76 s", pdu: {proto: BGP UPDATE, NLRI: 10.255.0.2/32, AS_PATH: "65101 65002", Next hop: 10.0.1.0}, new: [AS_PATH], tag: [NLRI, AS_PATH]}
    mark: {leaf1: {text: "sends spine2's route up", tone: warn}}
  - caption: "From then on the session is quiet except for one KEEPALIVE each way every 30 s, a third of the 90 s hold time."
    send:
      - {from: leaf1, to: spine1, label: KEEPALIVE, time: "+30.01 s"}
      - {from: spine1, to: leaf1, label: KEEPALIVE, time: "+30.05 s"}
```

**Predict.** After you bring up eBGP on both leaves with an `accept-all` policy, how many BGP routes to `192.168.2.0/24` will `leaf1` learn? And how many next hops will `leaf1` install in its forwarding table?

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

## Part 2 — Two paths, one winner

Inspect `leaf1`'s neighbors, BGP table, and route table for `192.168.2.0/24`. Then ping `h2` from `h1`:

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

Look at the BGP routes on `leaf1`. Both paths are `Valid`, yet only Path 1 is `<Best,Valid,Used,>`:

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

Both spines re-advertised `leaf2`'s subnet `192.168.2.0/24` to `leaf1`. That gives `leaf1` two valid paths: `[65001, 65102]` through `spine1` and `[65002, 65102]` through `spine2`. To choose between them, `leaf1` runs the BGP decision process (RFC 4271 §9.1.2.2), one step at a time:

| Step | Path via `spine1` | Path via `spine2` |
|---|---|---|
| Highest Local Preference | `100` (default) | `100` (default) |
| Shortest `AS_PATH` | length `2` | length `2` |
| Lowest Origin | `i` | `i` |
| Lowest Multi-Exit Discriminator (MED) | tie | tie |
| eBGP over Internal BGP (iBGP) | eBGP | eBGP |
| Lowest IGP cost to the next hop | directly connected | directly connected |
| Lowest router ID | `10.255.0.1`, wins | `10.255.0.2` |

Every attribute ties until the router-ID step (RFC 4271 calls it the BGP Identifier). There `spine1`'s BGP Router ID (`10.255.0.1`) beats `spine2`'s (`10.255.0.2`). BGP installs only **one** best path by default (`ebgp maximum-paths 1`). So `leaf1` programs only `spine1`, through `ethernet-1/1.0`, into its FIB, and leaves `spine2` idle.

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
  - caption: Local Preference, AS path length, Origin, Multi-Exit Discriminator (MED), eBGP and IGP cost all tie. The last tie-breaker is the lowest router ID, 10.255.0.1 on spine1, so that path is Best and Used.
    tables: {"leaf1: paths to 192.168.2.0/24": {set: [[spine1, "65001 65102", "Best, Used"]]}}
    ports: {leaf1:e1-1: {text: Used, tone: ok}, leaf1:e1-2: {text: valid · idle, tone: warn}}
  - caption: h1's ping takes spine1 only. With maximum-paths at its default of 1, spine2 stays idle.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "ICMP echo", color: "#e8590c"}]
```

The same decision as leaf1 printed it, check by check:

```show
title: leaf1's two paths, compared check by check
text: leaf1's BGP routes for 192.168.2.0/24 after Tasks 1 and 2, and the one next hop that reached its route table.
simplifies: Steps that compare nothing here (weight, origin type) are folded into the rows shown.
scene:
  type: table
  from: "dc-leaf-spine-underlay-ebgp-underlay, show bgp routes ipv4 prefix 192.168.2.0/24 detail on leaf1"
tables:
  "leaf1: paths to 192.168.2.0/24":
    columns: [check, via spine1 (10.0.1.1), via spine2 (10.0.2.1)]
    rows: []
  "leaf1: route table, 192.168.2.0/24":
    columns: [next hop, interface, type]
    rows: []
simulate:
  - caption: "Received Paths: 2. Both spines passed leaf2's subnet on, each adding its own AS, so the two AS paths differ only in the spine's number."
    tables: {"leaf1: paths to 192.168.2.0/24": {set: [[AS path, "i [65001, 65102]", "i [65002, 65102]"]]}}
  - caption: "Local preference and MED: neither path carries one (No LocalPref, MED is -). A tie."
    tables: {"leaf1: paths to 192.168.2.0/24": {set: [[local pref and MED, "none, -", "none, -"]]}}
    mark: {"leaf1: paths to 192.168.2.0/24": {local pref and MED: muted}}
  - caption: "AS path length: two ASes each, and origin i (from inside BGP) on both. Another tie."
    tables: {"leaf1: paths to 192.168.2.0/24": {set: [[path length, "2", "2"]]}}
    mark: {"leaf1: paths to 192.168.2.0/24": {path length: muted}}
  - caption: "Down at the last steps, the router ID decides. SR Linux names it as the path's Tie Break Reason, peer-router-id: spine1's ID, 10.255.0.1, is the lower one."
    tables: {"leaf1: paths to 192.168.2.0/24": {set: [[tie break reason, none (the winner), peer-router-id]]}}
    mark: {"leaf1: paths to 192.168.2.0/24": {tie break reason: {via spine2 (10.0.2.1): bad}}}
  - caption: "Result: spine1's path is Best, Valid and Used; spine2's is only Valid."
    tables: {"leaf1: paths to 192.168.2.0/24": {set: [[result, "used (Best,Valid,Used)", "backup (Valid)"]]}}
    mark: {"leaf1: paths to 192.168.2.0/24": {result: {via spine1 (10.0.1.1): ok, via spine2 (10.0.2.1): warn}}}
  - caption: "With maximum-paths at 1, only the winner reaches the route table: one next hop out ethernet-1/1.0, BGP's preference 170. spine2's link carries none of this traffic."
    tables: {"leaf1: route table, 192.168.2.0/24": {set: [[10.0.1.1 (spine1), ethernet-1/1.0, "bgp, pref 170"]]}}
    mark: {"leaf1: route table, 192.168.2.0/24": {10.0.1.1 (spine1): ok}}
```

`Received Paths: 2` with only one `Used` is the signature of this lab's starting point. BGP knows two ways to `leaf2`'s rack but forwards over one. The route table command shows the same thing from the forwarding side: one next hop, `10.0.1.1`, for `192.168.2.0/24`.

<details class="deeper"><summary>Going deeper: the full BGP decision process, and where vendors differ</summary>

RFC 4271 §9.1.2.2 compares two paths step by step and stops at the first step that separates them. In practice every implementation runs a longer list. The common order is:

1. Highest Local Preference (iBGP only; default 100).
2. Shortest AS_PATH (an AS_SET counts as 1).
3. Lowest ORIGIN: IGP (`i`) < Exterior Gateway Protocol (EGP, BGP's long-retired predecessor, `e`) < incomplete (`?`).
4. Lowest MED, by default only between paths from the same neighboring AS.
5. eBGP-learned over iBGP-learned.
6. Lowest IGP metric to the NEXT_HOP.
7. Lowest BGP Identifier (router ID) of the advertising router.
8. Lowest peer address.

Vendors add steps before and between these. Cisco and FRRouting (FRR) start with a local *weight*. Cisco and FRR also prefer the *oldest* eBGP path before comparing router IDs. RFC 5004 suggests this, to avoid churn when two paths flap. So on those platforms the spine whose route arrived first can win; FRR turns that step off with `bgp bestpath compare-routerid`. SR Linux follows the RFC order here, which is why the lower router ID, spine1, wins every time in this lab.

</details>

Notice the last line of the output too: `Path 1 was advertised to: [ 10.0.2.1 ]`. `leaf1` leaked `spine1`'s route right back up to `spine2`. We fix both issues in the next two labs: the single next hop, then the leak.

```show
title: leaf1 sends spine1's route back up the fabric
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

Need more server ports? Add leaves (up to the spines' port count). Need more east-west bandwidth? Add spines (up to the leaves' uplink count). A two-tier fabric with 32-port spines tops out at 32 leaves. So hyperscale fabrics add a tier of "super-spines" connecting pods, a five-stage Clos (RFC 7938 §3.2.3). When a fabric outgrows the 1,023 16-bit private ASNs (`64512–65534`), operators use the 32-bit private ASN range `4200000000–4294967294` (RFC 6996 §5).

SR Linux rejects all routes in and out of an eBGP session until explicit `import-policy` and `export-policy` are attached (RFC 8212 §3). FRR enforces the same default (`bgp ebgp-requires-policy`, on by default). Some vendors have always required a policy on eBGP sessions. Others, Junos among them, still accept and advertise by default unless configured otherwise.

**What `accept-all` exports on SR Linux.** An SR Linux export policy is evaluated against routes in the network instance's route table, not only routes BGP learned. So an accept-everything export can advertise local routes as well as every BGP route the leaf has learned. Check exactly which ones with `show network-instance default protocols bgp neighbor 10.0.1.1 advertised-routes ipv4`. FRR works the other way round: BGP advertises only what you put into it with `network` or `redistribute`, and the export policy filters that. Same policy name, very different blast radius.

</details>

<details class="deeper"><summary>Going deeper: why `/31` links work</summary>

A `/30` has four addresses: network, two hosts, broadcast. On a point-to-point link there is nobody to broadcast to, so RFC 3021 lets a `/31` use both of its addresses as hosts. `10.0.1.0/31` gives `leaf1` `.0` and `spine1` `.1`. In a fabric with 64 leaves and 4 spines, that is 256 links and 512 addresses instead of 1,024. Every modern router supports it. The one trap is an old host or tool that treats `.0` as a network address and refuses to ping it.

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-ebgp-underlay
```

## Security lens

- An `accept-all` import policy lets a compromised leaf or rogue peer inject any prefix, such as another rack's `/24` or a more-specific `/25`. That can hijack east-west traffic across the fabric.
- Unauthenticated TCP port 179 sessions on fabric links can be reset or spoofed by anyone who gains access to a leaf-spine link.
- Notice it: `show network-instance default protocols bgp neighbor` shows unexpected `received-routes` counts or unfamiliar peer prefixes.
- Stop it: enforce strict prefix-list import/export filters per role (covered in lab 3) and add BGP maximum-prefix limits. Authenticate eBGP sessions with TCP Authentication Option (TCP-AO) plus Time to Live (TTL) hop-limit checks (covered in the internet-edge module).

## Further consideration

1. Many operators run IS-IS or OSPF as the underlay and iBGP only for the overlay, while hyperscalers prefer eBGP for the underlay (RFC 7938 §5.1). What operational problems does eBGP solve at 1,000+ switches? What extra complexity does it introduce when you layer an overlay on top?
2. This lab configured `/31` Internet Protocol version 4 (IPv4) addresses on every leaf-spine link. How does BGP unnumbered (RFC 5549 / RFC 8950) eliminate `/31` link addressing using Internet Protocol version 6 (IPv6) link-local Router Advertisements? What changes when you run `traceroute`?
3. `accept-all` exported every local route on `leaf1`, including both uplink `/31`s. Which of those prefixes does the fabric really need, and what would you leave out?

## Reference

- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271), A Border Gateway Protocol 4 (BGP-4): [§4](https://www.rfc-editor.org/rfc/rfc4271#section-4) message formats and path attributes; [§4.1](https://www.rfc-editor.org/rfc/rfc4271#section-4.1) the 19-byte header; [§4.2](https://www.rfc-editor.org/rfc/rfc4271#section-4.2) OPEN; [§4.3](https://www.rfc-editor.org/rfc/rfc4271#section-4.3) UPDATE layout, NLRI as <length, prefix> with the prefix padded only to a byte boundary, NLRI length derived from the message length (Going deeper: byte by byte); [§4.4](https://www.rfc-editor.org/rfc/rfc4271#section-4.4) KEEPALIVE; [§8](https://www.rfc-editor.org/rfc/rfc4271#section-8) the session state machine; [§9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2.2) single best-path tie-breaking (Part 2)
- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938), Use of BGP for Routing in Large-Scale Data Centers: [§3.2](https://www.rfc-editor.org/rfc/rfc7938#section-3.2) Clos topology, [§3.2.3](https://www.rfc-editor.org/rfc/rfc7938#section-3.2.3) five-stage Clos, [§4.3](https://www.rfc-editor.org/rfc/rfc7938#section-4.3) eBGP-only underlay, [§5.1](https://www.rfc-editor.org/rfc/rfc7938#section-5.1) why BGP
- [RFC 5492](https://www.rfc-editor.org/rfc/rfc5492): capabilities advertisement in OPEN
- [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793): BGP Support for Four-Octet AS Number Space
- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021): 31-bit prefixes on point-to-point links
- [RFC 5004](https://www.rfc-editor.org/rfc/rfc5004): preferring the oldest eBGP path (why FRR and Cisco can differ from SR Linux)
- [RFC 6996 §5](https://www.rfc-editor.org/rfc/rfc6996#section-5): Private Use 16-bit and 32-bit Autonomous System Numbers
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212#section-3): Default eBGP route propagation behavior without policies
- [RFC 5549](https://www.rfc-editor.org/rfc/rfc5549) and [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950), which replaces it: Advertising IPv4 NLRI with an IPv6 Next Hop (Further consideration 2)
- [Nokia SR Linux 25.10 BGP Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux eBGP and routing-policy syntax
