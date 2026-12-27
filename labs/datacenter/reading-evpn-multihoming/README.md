# EVPN multihoming, DF election and fast recovery

**The problem.** A server plugged into a single top-of-rack leaf loses connectivity the moment that leaf reboots or fails. The cure is to give the server two cables, one to each of two leaves, and use both. This is **dual-homing**, or multihoming.

**The old answer.** A Link Aggregation Group (LAG) bundles several cables into one logical link. Classic **Multi-Chassis LAG (MC-LAG)** stretches that bundle across two switches. It came with costs:

- a dedicated physical peer cable between every leaf pair,
- proprietary protocols to keep the pair in sync,
- identical switch models on both sides,
- and a limit of two leaves.

**The EVPN answer.** **Ethernet Virtual Private Network (EVPN) multihoming** (Request for Comments (RFC) 7432 §8) replaces all of that. The leaves coordinate with open Border Gateway Protocol (BGP) messages over the existing spines, with no peer link.

## Presenting two leaves as one switch to the server

From the server's point of view, nothing changes: it runs standard Institute of Electrical and Electronics Engineers (IEEE) 802.3ad **Link Aggregation Control Protocol (LACP)** across its two network interfaces (`eth1` to `leaf1`, `eth2` to `leaf2`).

An LACP host only puts two cables into the same active aggregator (bundle) if both switch ports at the far end send the same two things:

- the **same System ID**: a System Priority plus a 6-byte system Media Access Control (MAC) address, such as `00:00:00:00:01:01`. From the host's side this is its **Partner System ID**.
- the **same Admin Key**.

So `leaf1` and `leaf2` both configure identical LACP `system-id-mac` and `admin-key` values on `lag1`. The server then sees one logical switch, and it hashes its outbound flows across both uplinks at the same time.

```show
title: Two leaves pretend to be one LACP partner
text: h1 runs LACP on bond0 with one cable to leaf1 and one to leaf2.
simplifies: LACP timers and the full LACP Data Unit (LACPDU) are left out; only the partner System ID and key matter here.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 200], label: VTEP .11}
    leaf2: {at: [500, 200], label: VTEP .12}
    leaf3: {at: [800, 200], label: VTEP .13}
    h1: {at: [350, 370], kind: host, label: bond0}
    h2: {at: [800, 370], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h1-leaf2, h2-leaf3]
simulate:
  - caption: Both leaves send LACPDUs. If leaf1 said system 00:00:00:00:01:01 and leaf2 said something else, h1 would see two different switches and bundle only one of its links.
    send:
      - {from: leaf1, to: h1, label: "LACPDU · sys 00:..:01:01", color: "#1c7ed6"}
      - {from: leaf2, to: h1, label: "LACPDU · sys 00:..:02:02", color: "#c92a2a"}
    ports: {h1:leaf2: {text: not bundled, tone: warn}}
  - caption: With the same system-id-mac and admin-key on lag1 of both leaves, h1 sees one partner and puts both links in the active aggregator.
    send:
      - {from: leaf1, to: h1, label: "LACPDU · sys 00:..:01:01", color: "#1c7ed6"}
      - {from: leaf2, to: h1, label: "LACPDU · sys 00:..:01:01", color: "#1c7ed6"}
    ports: {h1:leaf1: {text: active, tone: ok}, h1:leaf2: {text: active, tone: ok}}
  - caption: h1 now hashes flows across both links. But the leaves themselves don't yet know they share h1; that's EVPN's job.
    send:
      - {from: h1, to: leaf1, label: "flow A", color: "#e8590c"}
      - {from: h1, to: leaf2, label: "flow B", color: "#c2255c"}
```

```mermaid
flowchart TD
  L1["leaf1 · 10.255.0.11<br/>lag1 · ESI ...01"]
  L2["leaf2 · 10.255.0.12<br/>lag1 · ESI ...01"]
  H1["h1 · bond0 (802.3ad)<br/>192.168.10.10"]
  L1 ---|"eth1 (active)"| H1
  L2 ---|"eth2 (active)"| H1
```

LACP fools only the server. Without EVPN, `leaf1` and `leaf2` would have no idea they share `h1`. Both would forward every broadcast down to `h1`, so it would get duplicate frames. And `h1`'s MAC address would keep flapping between `leaf1` and `leaf2`.

```quiz
question: "leaf1 and leaf2 use different LACP system-id-mac values on lag1. What does h1's bond do?"
choices:
  - text: "It puts only one link in the active aggregator, because the two ports seem to belong to different switches"
    correct: true
    why: "LACP bundles links only toward one partner System ID and key; two IDs mean two separate partners."
  - text: "It bundles both links anyway, since both are LACP"
    why: "Running LACP isn't enough; the partner identity on both links must match."
  - text: "It shuts down both links"
    why: "The bond keeps one aggregator working; it just can't include the second link."
```

<details class="deeper"><summary>Going deeper: what LACP actually exchanges</summary>

LACP is a small hello protocol: each end tells the other who it is and what it is willing to bundle, and a link joins the bundle only when both ends agree. The Linux bonding driver calls the LACP mode `802.3ad`.

Each Link Aggregation Control Protocol Data Unit (LACPDU) is 110 bytes (the size of the Linux kernel's `lacpdu` structure). It carries two halves, Actor (me) and Partner (what I last heard from you), each with:

| Field | Size | Meaning |
|---|---|---|
| System Priority | 2 bytes | Tie-breaker for which end decides which links are active |
| System ID | 6 bytes | A MAC address naming the switch or host |
| Key | 2 bytes | Groups ports that may be bundled together |
| Port Priority, Port Number | 2 + 2 bytes | Identify the individual link |
| State | 1 byte | Flags, lowest bit first: Activity, Timeout, Aggregation, Synchronization, Collecting, Distributing, Defaulted, Expired (Linux `if_bonding.h`) |

The host's bond groups links by the partner's (System Priority, System ID, Key). That is why both leaves must send the same three values: a mismatch on any one makes `h1` form two aggregators and use only one. A link carries traffic only after both ends set Synchronization, Collecting and Distributing.

Rate: the Linux `lacp_rate` option asks the partner to send a LACPDU every second (fast) or every 30 seconds (slow, the default). LACP is the only thing that tells the host a leaf has gone away when the cable stays lit, so fast rate is the usual choice on multihomed servers.

</details>

### Where all-active multihoming came from

EVPN did not start in the data center. Service providers already sold Ethernet links between a
customer's sites with **Virtual Private LAN Service (VPLS)**, which RFC 7432 §1 calls "a proven and
widely deployed technology". Its weak spot was a site hung off two provider routers for safety:
VPLS could multihome it only in **single-active** mode. Just one of the two routers forwards a given
VLAN, and the other waits for it to fail (RFC 7209 §1).

In May 2014, RFC 7209 set out the requirements for a successor. Its authors came from Cisco, AT&T,
Verizon, Alcatel-Lucent, Bloomberg and Arktan. Among those requirements: **all-active** redundancy,
where every router attached to the site forwards at the same time (§3), and load balancing per flow
across those links and routers (§4.1). With single-active, half the cables carry nothing until
something breaks.

**RFC 7432 (February 2015) delivered it as EVPN: all-active multihoming coordinated in BGP, with
MAC addresses learned in the control plane** (§4, §8). Its §1 adds that the same limits matter in
data centers, which is why `leaf1` and `leaf2` can both carry `h1`'s traffic. The rest of this
lesson is that machinery: segments, the routes that announce them, and the rules that stop
duplicates.

```show
title: Single-active VPLS against all-active EVPN
text: One server with a cable to each of two edge routers, first the VPLS way, then the EVPN way.
simplifies: One VLAN and two flows; VPLS's own signaling and EVPN's routes are left out, only which links forward is shown.
stage:
  nodes:
    spine1: {at: [500, 40], kind: switch}
    leaf1: {at: [300, 200], kind: switch}
    leaf2: {at: [700, 200], kind: switch}
    h1: {at: [500, 370], kind: host, label: two cables}
  links: [leaf1-spine1, leaf2-spine1, h1-leaf1, h1-leaf2]
simulate:
  - caption: Single-active, as VPLS could do it. Only leaf1 forwards the VLAN; the link to leaf2 is standby.
    links: {h1:leaf2: blocked}
    ports: {leaf1:h1: {text: active, tone: ok}, leaf2:h1: {text: standby, tone: warn}}
  - caption: Both of h1's flows have to use leaf1. The second cable and leaf2's capacity sit idle until leaf1 fails.
    send:
      - {path: [h1, leaf1, spine1], label: flow A, color: "#e8590c"}
      - {path: [h1, leaf1, spine1], label: flow B, color: "#c2255c", at: 0.3}
  - caption: RFC 7209 (2014) asked for all-active instead. Both routers forward the same VLAN at the same time.
    links: {h1:leaf2: up}
    ports: {leaf2:h1: {text: active, tone: ok}}
  - caption: "In the end, RFC 7432 (2015) made this EVPN multihoming: flows hash across both cables, and BGP keeps the two leaves from duplicating or looping traffic."
    send:
      - {path: [h1, leaf1, spine1], label: flow A, color: "#e8590c"}
      - {path: [h1, leaf2, spine1], label: flow B, color: "#c2255c"}
```

## Ethernet Segments and the 10-byte ESI

EVPN needs a name for "the cables to this one server", so every leaf can tell the fabric which server it shares. The set of links connecting a multihomed server (or access switch) to two or more leaves is an **Ethernet Segment (ES)**. It is named by a globally unique 10-byte **Ethernet Segment Identifier (ESI)** (RFC 7432 §5).

```figure
type: header
title: Ethernet Segment Identifier, Type 0
note: "Layout from RFC 7432 §5."
fields:
  - {name: ESI Type, bits: 8, value: "0x00", about: "How the value was made: 0 means an operator-configured value"}
  - {name: Operator-assigned Value, bytes: 9, highlight: true, about: "Any 9 bytes the operator picks; the same on every leaf attached to the server"}
```

The first byte specifies the ESI type:

- **Type 0 (`00:...`):** Manually assigned 9-byte operator value, such as `00:11:11:11:11:11:11:11:11:01`.
- **Type 1 (`01:...`):** Automatically derived from the 6-byte LACP Partner System MAC plus 2-byte Partner Port Key (RFC 7432 §5).
- **All zeros (`00:00:00:00:00:00:00:00:00:00`):** Reserved to mean a **single-homed** host.

An Ethernet Segment runs in one of two redundancy modes:

- **All-Active:** Both `leaf1` and `leaf2` forward unicast traffic for `h1` simultaneously, doubling access bandwidth.
- **Single-Active:** Only one leaf forwards unicast and Broadcast, Unknown Unicast, and Multicast (BUM) traffic; the second leaf stays standby until failure.

## Route Type 4 and Route Type 1: the coordination machinery

The moment `leaf1` and `leaf2` bind `lag1` to the same ESI in All-Active mode, BGP EVPN sends two route types (RFC 7432 §8.1–§8.4). Between them, they replace the old MC-LAG peer link completely.

### Route Type 4 — Ethernet Segment (ES) Route

This is the "who else is on my segment?" route. Each leaf attached to `es-h1` advertises a **Route Type 4** containing its Route Distinguisher (RD), the 10-byte ESI, and its Originating Router's Internet Protocol (IP) address (`10.255.0.11` or `10.255.0.12`).

The key is how it is tagged. Route Type 4 carries a special **ES-Import Route Target (RT)** built from the ESI (RFC 7432 §7.6; in this lab SR Linux uses bytes 1–6, see below). Only leaves configured with a matching ESI import that RT. So **`leaf1` and `leaf2` discover each other**, while the remote leaf `leaf3` ignores Route Type 4 completely. This list of peers is what Designated Forwarder election works from.

### Route Type 1 — Ethernet Auto-Discovery (A-D) Route

This is the "tell everyone else" route. Each multihomed leaf also sends **Route Type 1** in two flavors, and remote leaves such as `leaf3` import both:

| Flavor | Ethernet Tag ID | Route Targets carried | Purpose |
|---|---|---|---|
| **A-D per-ES** | `0xFFFFFFFF` (`MAX-ET`) | All Ethernet VPN Instances (EVIs) on the segment | Carries the **ESI Label Extended Community** (signaling All-Active vs Single-Active) and enables **Mass Withdraw** |
| **A-D per-EVI** | `0` (per Virtual LAN (VLAN) / EVI) | Single EVI RT (`target:65500:10010`) | Carries the Layer 2 (L2) Virtual Extensible LAN (VXLAN) Network Identifier (VNI) (`10010`). Tells remote leaves which VXLAN Tunnel Endpoints (VTEPs) can reach this ESI in this EVI, enabling **Aliasing** |

```figure
type: header
title: EVPN Route Type 1, Ethernet Auto-discovery
note: "Layout from RFC 7432 §7.1."
fields:
  - {name: Route Type, bits: 8, value: 1, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 25, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, highlight: true, about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, about: "A VLAN tag, or all ones (the maximum value) for a per-segment route (RFC 7432 §8.2)"}
  - {name: MPLS Label, bytes: 3, about: "Label used for aliasing; zero for a per-segment route (RFC 7432 §8.2)"}
```

```show
title: Type 4 finds the segment's peers, Type 1 tells everyone else
text: leaf1 and leaf2 both configure ESI 00:11:11:11:11:11:11:11:11:01 on lag1; leaf3 does not.
simplifies: The spine reflects every route; per-ES and per-EVI Type 1 routes are drawn as one message.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 200], label: VTEP .11}
    leaf2: {at: [500, 200], label: VTEP .12}
    leaf3: {at: [800, 200], label: VTEP .13}
    h1: {at: [350, 370], kind: host, label: bond0}
    h2: {at: [800, 370], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h1-leaf2, h2-leaf3]
tables:
  "leaf3: what it knows about ESI ...:01":
    columns: [VTEP, from]
    rows: []
simulate:
  - caption: leaf1 sends a Type 4 Ethernet Segment route with an ES-Import Route Target built from the ESI. The route reflector passes it to all leaves.
    send:
      - {path: [leaf1, spine1, leaf2], label: "type 4 · ES-Import RT", color: "#1c7ed6"}
      - {path: [leaf1, spine1, leaf3], label: "type 4 · ES-Import RT", color: "#1c7ed6", at: 0.2}
  - caption: Only leaves with that ESI import that RT. leaf2 now knows leaf1 shares the segment; leaf3 ignores the route. leaf2's Type 4 does the same in the other direction.
    ports: {leaf2:spine1: {text: peer found, tone: ok}, leaf3:spine1: {text: ignored, tone: muted}}
    send: [{path: [leaf2, spine1, leaf1], label: "type 4 · ES-Import RT", color: "#1c7ed6"}]
  - caption: Both leaves send Type 1 Ethernet Auto-Discovery routes, per ES and per EVI. These carry normal EVI route targets, so leaf3 imports them.
    send:
      - {path: [leaf1, spine1, leaf3], label: "type 1 A-D · ESI ...:01", color: "#2b8a3e"}
      - {path: [leaf2, spine1, leaf3], label: "type 1 A-D · ESI ...:01", color: "#2b8a3e", at: 0.3}
    tables: {"leaf3: what it knows about ESI ...:01": {set: [[10.255.0.11, type 1], [10.255.0.12, type 1]]}}
```

```mermaid
sequenceDiagram
  participant L1 as leaf1 (es-h1)
  participant L2 as leaf2 (es-h1)
  participant S1 as spine1 (route reflector)
  participant L3 as leaf3 (remote)
  L1->>S1: Type 4 ES (ES-Import RT)
  S1->>L2: Reflect Type 4 ES (leaf1)
  L2->>S1: Type 4 ES (ES-Import RT)
  S1->>L1: Reflect Type 4 ES (leaf2)
  Note over L1,L2: Auto-discovered -> run DF election
  L1->>S1: Type 1 A-D (per-ES + per-EVI)
  L2->>S1: Type 1 A-D (per-ES + per-EVI)
  S1->>L3: Reflect both Type 1 A-D routes
  Note over L3: Ready for Aliasing and Mass Withdraw
```

<details class="deeper"><summary>Going deeper: Type 4 fields, the ES-Import RT and the ESI Label community</summary>

Type 4 is the "who else is on my segment?" route, so it carries only the segment's name and the sender's address. RFC 7432 §7.4 lays it out as RD (8 bytes), ESI (10), IP Address Length (1, value 32 or 128) and Originating Router's IP Address (4 or 16): 23 bytes for IPv4. The originating address is the sender's VTEP address, and it is the number that DF election sorts.

The ES-Import Route Target (RFC 7432 §7.6) is an extended community holding 6 bytes. For ESI types 1, 2 and 3, the RFC derives it automatically from the high-order 6 bytes of the ESI value, which is a MAC address in those types. For a type 0 ESI such as this one, the implementation chooses the value. Unlike an ordinary route target, it names a segment, not a VPN. A leaf imports it only if it has a segment with a matching ESI. Only 6 of the 9 value bytes go into the RT, so two different ESIs can share an ES-Import RT. A leaf may therefore receive Type 4 routes for segments it does not have.

The ESI Label extended community (RFC 7432 §7.5) rides on the per-ES Type 1 route. It has a flags byte whose low bit, Single-Active, says how the segment is run, and a 3-byte label. Multiprotocol Label Switching (MPLS) EVPN uses that label for split horizon; VXLAN EVPN has no label stack to put it in and uses local bias instead (RFC 8365 §8.3.1). A remote leaf that sees Single-Active treats the MAC as reachable only through the primary leaf and keeps the other as a backup path rather than load-balancing (RFC 7432 §8.4, §14.1.1).

</details>

Meanwhile, whenever `leaf1` learns `h1`'s MAC address locally, it advertises `h1` in **Route Type 2** as usual. But the route carries the **non-zero ESI `00:11:11:11:11:11:11:11:11:01`** instead of all zeros. That ESI ties `h1`'s MAC to the Ethernet Segment across the entire fabric.

```quiz
question: "leaf3 receives leaf1's Type 4 route for ESI ...:01 but has no host on that segment. What does it do with it?"
choices:
  - text: "Ignores it, because it doesn't import that ESI's ES-Import Route Target"
    correct: true
    why: "Type 4 is scoped to leaves configured with the same ESI; that's how the segment's peers find each other and no one else."
  - text: "Joins the DF election for the segment"
    why: "Only leaves attached to the segment are candidates; leaf3 isn't attached."
  - text: "Installs it as a MAC route for h1"
    why: "Type 4 carries no MAC addresses; h1's MAC comes in a Type 2 route."
```

```quiz
question: "leaf1 advertises h1's MAC in a Type 2 route. Why does the route carry ESI 00:11:...:01 instead of all zeros?"
choices:
  - text: "To tie h1's MAC to the Ethernet Segment, so remote leaves know every leaf on that segment can reach it"
    correct: true
    why: "The non-zero ESI is what lets aliasing and mass withdraw work across the fabric."
  - text: "Because all-zero ESIs are invalid in Type 2 routes"
    why: "All zeros is valid and means single-homed; it just doesn't fit h1, which is dual-homed."
  - text: "So leaf3 can join the segment"
    why: "Joining a segment takes configuration on the leaf and a physical link; the ESI in a Type 2 route only describes where the MAC lives."
```

## Designated Forwarder (DF) election

**The problem.** Remote server `h2` on `leaf3` sends an Address Resolution Protocol (ARP) broadcast. `leaf3` uses ingress replication (Route Type 3) to send one VXLAN copy to `leaf1` and one copy to `leaf2`. If both leaves forwarded that broadcast down `lag1`, `h1` would receive every broadcast and multicast frame twice.

**The fix.** **DF election** (RFC 7432 §8.5). For each Ethernet Segment and EVI, the leaves that found each other through Route Type 4 elect **exactly one DF**. Only the DF forwards BUM traffic down `lag1`. Every **non-DF** leaf drops BUM traffic headed down `lag1`, but still forwards *unicast* traffic normally.

Three DF election algorithms are standardized:

- **Modulo (default, RFC 7432 §8.5 and RFC 8365 §8.1.5):** All candidate leaves sort their VTEP IP addresses in ascending order and number them `0` to `N-1`. For VXLAN, the winner is index `VNI mod N`. It needs no configuration. But adding or rebooting a leaf changes `N`, and that reshuffles which leaf is DF for nearly every VLAN.
- **Highest Random Weight (HRW), RFC 8584 §3:** Each candidate computes a fixed hash over `(VNI, ESI, VTEP-IP)`, and the highest weight wins. BUM traffic spreads evenly across leaves. When one leaf fails, only the VLANs it owned move; nothing else reshuffles.
- **Preference-based (RFC 9785, updating RFC 8584):** Operators give each leaf an explicit 16-bit preference, carried in the **DF Election Extended Community** on Route Type 4. The highest preference wins (or the lowest, if so configured). The winner is chosen deterministically, so maintenance drains are predictable.

What if two leaves on a segment are configured with *different* algorithms by mistake? RFC 8584 makes both fall back to default Modulo election, so they never disagree and elect two DFs at once.

<details class="deeper"><summary>Going deeper: the DF election state machine and its timer</summary>

DF election is not instant: each leaf waits a short while so every peer's Type 4 route has time to arrive, because electing from a partial list gives a wrong answer. RFC 7432 §8.5 sets the steps; RFC 8584 §2.1 turns them into a state machine:

1. **`INIT`.** The segment comes up (here, `lag1` with its ESI). The leaf advertises its Type 4 route.
2. **`DF_WAIT`.** The leaf starts the DF Wait timer, 3 seconds by default (RFC 7432 §8.5), and collects peers' Type 4 routes.
3. **`DF_CALC`.** When the timer expires, the leaf builds the ordered candidate list and runs the algorithm for every VNI on the segment.
4. **`DF_DONE`.** The leaf forwards or blocks BUM traffic per VNI according to the result.

Once the election is done, any change in the candidate list sends the leaf straight back to `DF_CALC`. That change can be a new peer's Type 4 route or a withdrawal. Changes that arrive during the wait do not restart the timer (RFC 8584 §2.1).

During the wait the leaf acts as non-DF (RFC 8584 §2.1). So there can be a short window with no DF, when broadcasts to `h1` are lost. That is the price of never having two DFs and duplicated frames. After a failure, the withdrawal of a peer's Type 4 route is what triggers re-election. So how fast the fabric notices a dead leaf also decides how fast broadcast delivery recovers.

The DF Election Extended Community (RFC 8584 §2.2) on the Type 4 route carries the algorithm number (0 modulo, 1 HRW, 2 and 3 highest and lowest preference per RFC 9785) and capability bits. Each leaf compares what its peers advertise; if they do not all agree, every leaf falls back to modulo. A real-world trap: modulo sorts by VTEP address, so renumbering a loopback can move the DF role for half the VLANs.

</details>

### Modulo by hand, and where it goes wrong

Modulo is easy to compute yourself, which is the best way to see its two weaknesses. Each leaf sorts
the candidates by VTEP address and numbers them from 0; the DF for a VNI is the candidate whose
number is the VNI modulo N, the number of candidates.

**Uneven VNIs.** On `es-h1` there are two candidates: `leaf1` (`10.255.0.11`) is 0 and `leaf2`
(`10.255.0.12`) is 1. If the segment carries VNIs 10100, 10200 and 10300, every one of them is even,
so every VNI mod 2 is 0 and `leaf1` is DF for all three; `leaf2` never forwards a broadcast. RFC
8584 §1.3.1 lists exactly this as the first problem with modulo: when the tags are all even, or all
odd, one of two Provider Edge (PE) routers is DF for every VLAN. A PE is the RFC's word for a leaf.

**Needless moves.** Now picture a segment on three leaves, `10.255.0.11`, `.12` and `.13`, numbered
0, 1 and 2, carrying VNIs 10100, 10101 and 10102. Modulo 3 gives 2, 0 and 1: one VNI each. If `.13`
fails, N drops to 2 and the results become 10100 mod 2 = 0, 10101 mod 2 = 1, 10102 mod 2 = 0. VNI
10100 had to move, since its DF died, but 10101 and 10102 also swap leaves although both their DFs
are still up. Every move is a short gap in broadcast delivery while the DF Wait timer runs. That is
RFC 8584 §1.3.1's third problem, and the reason HRW exists.

```show
title: Modulo election on three leaves, before and after one fails
text: Step through the DF for three VNIs on a segment multihomed to three leaves, then remove one leaf.
simplifies: "A stage of its own: a segment on three leaves, not the lesson's lab. Only the DF result per VNI is shown; the DF Wait timer is left out."
stage:
  nodes:
    srv: {at: [380, 250], kind: host, label: multihomed server}
    l1: {at: [130, 70], kind: router, label: "leaf 10.255.0.11"}
    l2: {at: [380, 70], kind: router, label: "leaf 10.255.0.12"}
    l3: {at: [630, 70], kind: router, label: "leaf 10.255.0.13"}
  links: [srv-l1, srv-l2, srv-l3]
tables:
  "DF per VNI":
    columns: [VNI, "N = 3", "N = 2 (.13 gone)"]
    rows: []
simulate:
  - caption: The three leaves sort their VTEP addresses and number themselves 0, 1 and 2. N = 3.
    ports: {l1:srv: {text: "index 0", tone: info}, l2:srv: {text: "index 1", tone: info}, l3:srv: {text: "index 2", tone: info}}
  - caption: 10100 mod 3 = 2, 10101 mod 3 = 0, 10102 mod 3 = 1. Each leaf is DF for one VNI.
    tables: {"DF per VNI": {set: [["10100", ".13", "-"], ["10101", ".11", "-"], ["10102", ".12", "-"]]}}
  - caption: Leaf .13 fails and its Type 4 route is withdrawn. The two survivors renumber, 0 and 1, and N = 2.
    ports: {l3:srv: {text: failed, tone: warn}}
  - caption: 10100 mod 2 = 0, 10101 mod 2 = 1, 10102 mod 2 = 0. VNI 10100 had to move, but 10101 and 10102 swap leaves too, though both their DFs are still up.
    tables: {"DF per VNI": {set: [["10100", ".13", ".11"], ["10101", ".11", ".12 (moved)"], ["10102", ".12", ".11 (moved)"]]}}
```

```quiz
question: "Two leaves share a segment that carries VNIs 10100, 10200 and 10300. With modulo election, which leaf is DF?"
choices:
  - text: "The leaf with the lower VTEP address, for all three: every VNI is even, so VNI mod 2 is always 0"
    correct: true
    why: "RFC 8584 §1.3.1 names this case: with all-even tags, one of two PEs is DF for every VLAN."
  - text: "Each leaf for some of them, spread evenly"
    why: "Modulo spreads evenly only when the VNIs themselves are spread over the remainders."
  - text: "Both, for redundancy"
    why: "Exactly one DF per VNI per segment; two would duplicate every broadcast."
```

<details class="deeper"><summary>Going deeper: the HRW weight, step by step</summary>

HRW gives every candidate a pseudorandom **weight** for each Ethernet Tag and picks the highest. RFC
8584 §3.2 specifies the function so that every PE computes the same answer:

1. Concatenate the 4-byte Ethernet Tag V (the VNI, for VXLAN) and the 10-byte ESI, in network byte
   order: 14 bytes.
2. Take their CRC-32 (a 32-bit Cyclic Redundancy Check) and drop the most significant bit: a 31-bit
   digest D(V, Es).
3. For each candidate's IP address Si (only its low-order 31 bits matter), compute
   `Wrand = (1103515245 × ((1103515245 × Si + 12345) XOR D) + 12345) mod 2^31`, where `XOR` is
   bitwise exclusive or.
4. The highest weight is the DF; ties go to the numerically lowest address. The second highest is the
   Backup DF, the leaf that takes over if the DF fails.

Two properties follow. First, a leaf's weight for a VNI doesn't depend on which other leaves exist.
So when a leaf that was neither DF nor Backup DF for a VNI fails, nothing moves for that VNI. When the
DF fails, the Backup DF, already known, takes over. Second, because the ESI is part of the digest, two segments on the same
pair of leaves don't end up with the same DF for the same VLANs (RFC 8584 §3.2). The algorithm also
works when some PEs have IPv4 and others IPv6 addresses, which modulo's ordered list can't handle.

</details>

```show
title: One copy for h1, chosen by DF election
text: h2 on leaf3 sends an ARP broadcast in VNI 10010.
simplifies: Modulo election shown for one VNI; HRW and preference elections pick a DF differently but block the non-DF the same way.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 200], label: VTEP .11}
    leaf2: {at: [500, 200], label: VTEP .12}
    leaf3: {at: [800, 200], label: VTEP .13}
    h1: {at: [350, 370], kind: host, label: bond0}
    h2: {at: [800, 370], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h1-leaf2, h2-leaf3]
tables:
  "DF election, ESI ...:01":
    columns: [index, VTEP]
    rows: []
simulate:
  - caption: leaf1 and leaf2 each sort the candidates they learned from Type 4 routes by VTEP address, so both build the same ordered list.
    tables: {"DF election, ESI ...:01": {set: [["0", 10.255.0.11], ["1", 10.255.0.12]]}}
  - caption: Modulo election, 10010 mod 2 = 0. Index 0, leaf1, is the DF for VNI 10010; leaf2 is non-DF.
    ports: {leaf1:h1: {text: DF, tone: ok}, leaf2:h1: {text: non-DF, tone: muted}}
  - caption: h2's broadcast reaches leaf3, which sends one copy to every VTEP on its flood list, including both of h1's leaves.
    send:
      - {from: h2, to: leaf3, label: "ARP · bcast", color: "#e8590c"}
      - {path: [leaf3, spine1, leaf1], label: "BUM copy", color: "#e8590c", at: 0.7}
      - {path: [leaf3, spine1, leaf2], label: "BUM copy", color: "#e8590c", at: 0.9}
  - caption: leaf1, the DF, sends it down lag1. leaf2 drops its copy before lag1, so h1 hears the broadcast exactly once. Unicast is not affected.
    send:
      - {from: leaf1, to: h1, label: "ARP · bcast", color: "#e8590c"}
      - {from: leaf2, to: h1, label: "ARP · bcast", color: "#e8590c", drop: "non-DF"}
```

```quiz
question: "With modulo election, VNI 10011 on a segment shared by 10.255.0.11 and 10.255.0.12. Which leaf is DF?"
choices:
  - text: "10.255.0.12, because 10011 mod 2 = 1 and index 1 is the higher address"
    correct: true
    why: "Candidates are sorted ascending (index 0 = .11, index 1 = .12), and the VNI modulo the count picks the index."
  - text: "10.255.0.11, because the lowest address always wins"
    why: "Lowest address only wins when VNI mod N is 0; different VNIs land on different leaves."
  - text: "Both, so each forwards half the broadcasts"
    why: "Exactly one DF per segment and VNI; two forwarders would duplicate every broadcast."
```

```quiz
question: "Why might an operator choose HRW over modulo election?"
choices:
  - text: "When a leaf joins or fails, modulo reshuffles the DF for nearly every VLAN, while HRW only moves the VLANs that leaf owned"
    correct: true
    why: "Modulo depends on N, so a change in N changes almost every result; HRW's per-candidate weights are independent."
  - text: "HRW lets both leaves forward broadcasts"
    why: "Every algorithm elects exactly one DF per segment and VNI."
  - text: "Modulo only works with MPLS"
    why: "Modulo is the default for VXLAN too, using the VNI."
```

## Split horizon: VXLAN Local Bias

**The problem.** One more loop hazard remains. What if `h1` itself sends an ARP broadcast up `eth1` to `leaf1`? `leaf1` copies that broadcast across VXLAN to both `leaf3` (for `h2`) and `leaf2` (because `leaf2` is on its Route Type 3 flood list). If `leaf2` happened to be the DF for `es-h1`, it would send `h1`'s own broadcast straight back down `eth2` to `h1`.

**The fix.** "Split horizon" means never sending traffic back out the way it came. In Multiprotocol Label Switching (MPLS) EVPN, leaves add a special ESI MPLS label to do this (RFC 7432 §8.3). VXLAN has no MPLS label stack, so **RFC 8365 §8.3.1** defines **Local Bias** instead:

1. A BUM VXLAN packet arrives at `leaf2`. `leaf2` checks its **outer source IP** (`10.255.0.11`).
2. `leaf2` knows from Route Type 4 that `10.255.0.11` shares `es-h1`.
3. So `leaf2` does not send that packet back out `lag1`. It still delivers it to its other local ports that are single-homed.

```show
title: Local bias stops h1 hearing its own broadcast
text: h1 sends an ARP broadcast up its link to leaf1. Suppose leaf2 is the DF for this VNI.
simplifies: leaf1's local delivery to other ports and the copy to leaf3 are summarized in one step.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 200], label: VTEP .11}
    leaf2: {at: [500, 200], label: VTEP .12}
    leaf3: {at: [800, 200], label: VTEP .13}
    h1: {at: [350, 370], kind: host, label: bond0}
    h2: {at: [800, 370], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h1-leaf2, h2-leaf3]
start:
  ports: {leaf2:h1: {text: DF, tone: ok}, leaf1:h1: {text: non-DF, tone: muted}}
simulate:
  - caption: h1's bond hashes the broadcast onto its link to leaf1.
    send: [{from: h1, to: leaf1, label: "ARP · bcast", color: "#e8590c"}]
  - caption: leaf1 replicates it to every VTEP on its flood list, leaf2 and leaf3, with outer source address 10.255.0.11.
    send:
      - {path: [leaf1, spine1, leaf3], label: "BUM · src .11", color: "#e8590c"}
      - {path: [leaf1, spine1, leaf2], label: "BUM · src .11", color: "#e8590c", at: 0.2}
  - caption: leaf2 is the DF, but it checks the outer source address. 10.255.0.11 shares this Ethernet Segment, so h1 already has the frame. leaf2 won't send it down lag1, though it still delivers to any single-homed ports.
    send: [{from: leaf2, to: h1, label: "ARP · bcast", color: "#e8590c", drop: "local bias"}]
```

```quiz
question: "leaf2 is the DF. A broadcast arrives at leaf2 from VTEP 10.255.0.11, which shares es-h1. Does leaf2 send it down lag1?"
choices:
  - text: "No; local bias drops it because a leaf on the same segment already delivered it locally"
    correct: true
    why: "RFC 8365 local bias uses the outer source address: BUM from a peer on the same segment never goes back down that segment."
  - text: "Yes, because leaf2 is the DF"
    why: "DF status applies to BUM from elsewhere; local bias overrides it for traffic that came from the segment itself."
  - text: "No, because only unicast crosses lag1"
    why: "Broadcasts from other leaves do cross lag1 through the DF; this one is blocked because of where it came from."
```

## Aliasing and Mass Withdraw

Two final mechanisms make All-Active multihoming fast: aliasing in normal running, and mass withdraw during failures.

### Aliasing

**The problem.** Suppose `h1` hashes its first ARP request up `eth1` to `leaf1` only. `leaf1` learns `h1`'s MAC and advertises a Route Type 2 (`ESI = ...01`, next hop `10.255.0.11`). `leaf2` has never seen a frame from `h1`, so it advertises nothing. Without aliasing, `leaf3` would send 100% of `h2 → h1` traffic to `leaf1` alone.

**The fix.** With **Aliasing** (RFC 7432 §8.4), `leaf3` works it out from the ESI:

1. It reads `h1`'s Route Type 2 and sees the non-zero ESI `00:11:...01`.
2. It looks up every leaf that sent a **Route Type 1 (A-D per-EVI)** for that ESI: `10.255.0.11` and `10.255.0.12`.
3. It installs an Equal-Cost Multi-Path (ECMP) forwarding group across **both** leaves, even though `leaf2` never advertised `h1`'s MAC.

### Mass Withdraw

**The problem.** Imagine `lag1` on `leaf1` connects not one server but a blade chassis or virtual switch holding 2,000 MAC addresses. The `leaf1–h1` link fails. Withdrawing 2,000 separate Route Type 2 MAC routes takes time, more as the number of MACs grows, and how much depends on the platform.

**The fix.** With **Mass Withdraw** (RFC 7432 §8.2), `leaf1` withdraws its **single Route Type 1 (A-D per-ES)** for `es-h1`. As soon as `leaf3` receives that one BGP withdrawal, it removes `10.255.0.11` from the `es-h1` ECMP group. All 2,000 MACs shift onto `leaf2` in one step, long before the separate Route Type 2 withdrawals finish arriving.

<details class="deeper"><summary>Going deeper: failure cases and the single-active fallback</summary>

Multihoming protects the server from one leaf failing, but only if the failure is visible. Three cases behave differently:

- **The leaf–server link fails.** The leaf sees the port go down, withdraws its per-ES Type 1 route (mass withdraw), its Type 4 route (DF re-election) and, more slowly, its Type 2 routes. The server's bond drops the link at the same moment.
- **The whole leaf dies.** Its BGP sessions to the route reflectors go down when the hold timer expires (or sooner, if Bidirectional Forwarding Detection (BFD) is in use), and the reflectors withdraw everything it sent. Remote leaves can stop using it even earlier. Once its loopback disappears from the underlay, routes with that next hop can't be resolved, so they are removed (RFC 4271 §9.1.2).
- **The leaf loses all its spine uplinks but stays up.** This is the dangerous one: `lag1` stays up, the server keeps hashing half its traffic to a leaf that cannot reach anyone. The fix is core-isolation or uplink tracking, which shuts the server-facing ports (or stops LACP) when the leaf has no route to the fabric. How it is configured is vendor-specific.

In single-active mode, remote leaves reach the segment's MACs only through the primary leaf. They keep the other leaf as a backup path, learned from the Type 1 routes with the Single-Active flag (RFC 7432 §8.4, §14.1.1). When the primary withdraws its per-ES route and there is one backup, the remote leaf can switch to it without waiting for new Type 2 routes.

When `leaf2` also learns `h1`'s MAC, it advertises its own Type 2 route with the same ESI. Remote leaves then hold two routes for one MAC on one segment. RFC 7432 §15 compares the ESI precisely so that this is not mistaken for a host move.

</details>

```show
title: Aliasing spreads traffic, mass withdraw moves it at once
text: leaf3 has learned h1's MAC from leaf1 only.
simplifies: One MAC stands in for the 2,000 a blade chassis might have; the spine reflects every route.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 200], label: VTEP .11}
    leaf2: {at: [500, 200], label: VTEP .12}
    leaf3: {at: [800, 200], label: VTEP .13}
    h1: {at: [350, 370], kind: host, label: bond0}
    h2: {at: [800, 370], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h1-leaf2, h2-leaf3]
tables:
  "leaf3: next hops for ESI ...:01 MACs":
    columns: [VTEP, because]
    rows:
      - [10.255.0.11, "type 2 + type 1"]
simulate:
  - caption: Only leaf1 has seen h1's frames, so only leaf1 sent a Type 2 for h1, with ESI ...:01.
    send: [{path: [leaf1, spine1, leaf3], label: "type 2 · h1 · ESI ...:01", color: "#1c7ed6"}]
  - caption: Aliasing. leaf3 sees the non-zero ESI and finds Type 1 per-EVI routes for it from both leaves, so it builds an ECMP group over both.
    tables: {"leaf3: next hops for ESI ...:01 MACs": {set: [[10.255.0.12, "type 1 (aliasing)"]]}}
    send:
      - {path: [h2, leaf3, spine1, leaf1, h1], label: "flow A", color: "#e8590c"}
      - {path: [h2, leaf3, spine1, leaf2, h1], label: "flow B", color: "#c2255c", at: 0.3}
  - caption: The leaf1–h1 link fails. leaf1 withdraws one route, its Type 1 per-ES for the segment.
    links: {h1:leaf1: down}
    send: [{path: [leaf1, spine1, leaf3], label: "WITHDRAW type 1 per-ES", color: "#c92a2a"}]
  - caption: Mass withdraw. leaf3 drops 10.255.0.11 from the group for every MAC on the segment at once, before any per-MAC Type 2 withdrawals arrive.
    tables: {"leaf3: next hops for ESI ...:01 MACs": {del: [10.255.0.11]}}
    send: [{path: [h2, leaf3, spine1, leaf2, h1], label: "all flows", color: "#e8590c"}]
```

```quiz
question: "leaf2 has never seen a frame from h1. Why does leaf3 still send some of its h1 traffic to leaf2?"
choices:
  - text: "Aliasing: h1's Type 2 carries ESI ...:01, and leaf2 sent a Type 1 per-EVI route for that ESI"
    correct: true
    why: "The ESI links the MAC to the segment, and Type 1 routes list every leaf on it, so leaf3 can load-share."
  - text: "leaf3 floods to both leaves until leaf2 learns h1"
    why: "h1's MAC is known, so traffic is unicast; aliasing, not flooding, adds leaf2."
  - text: "leaf1 forwards half of it to leaf2 over a peer link"
    why: "EVPN multihoming needs no peer link; leaf3 sends straight to leaf2."
```

```quiz
question: "A chassis with 2,000 MACs sits behind lag1, and leaf1's link to it fails. What lets leaf3 move all 2,000 at once?"
choices:
  - text: "leaf1 withdraws its single Type 1 per-ES route, and leaf3 removes leaf1 from the segment's next hops"
    correct: true
    why: "Mass withdraw acts on the segment, so one withdrawal updates every MAC tied to that ESI."
  - text: "leaf1 sends 2,000 Type 2 withdrawals very fast"
    why: "Those do follow, but one per MAC, so they take longer as the MAC count grows; the single Type 1 withdrawal gets there first."
  - text: "DF election moves the MACs to the new DF"
    why: "DF election only governs BUM traffic toward the segment; unicast next hops follow Type 1 and Type 2 routes."
```

## Seen in a running lab

In `dc-evpn-multihoming-aliasing-mass-withdraw`, `h1` is dual-homed to `leaf1` and `leaf2` over
`lag1`, and both leaves configure ESI `00:11:11:11:11:11:11:11:11:01` with preference-based DF
election (`leaf1` preference 200). `leaf1` reports the segment and the election result:

```text
A:leaf1# show system network-instance ethernet-segments detail
...
Name                 : es-h1
Admin State          : enable              Oper State        : up
ESI                  : 00:11:11:11:11:11:11:11:11:01
Multi-homing         : all-active          Oper Multi-homing : all-active
Interface            : lag1
...
ES Activation Timer  : 3
DF Election          : preference          Oper DF Election  : preference
...
DF Candidates
...
Network-instances:
    tenant-a
     Candidates : 10.255.0.11 (DF), 10.255.0.12
     Interface : lag1.0
...
A:leaf1# show network-instance default protocols bgp routes evpn route-type 4 detail
...
Route Distinguisher: 10.255.0.12:0
ESI                : 00:11:11:11:11:11:11:11:11:01
Originating Router : 10.255.0.12
...
    Communities       : [df-election::DF-Type:Preference/DP:0/DF-Preference:100/AC:1, target:11:11:11:11:11:11]
...
```

`ES Activation Timer : 3` is SR Linux's per-segment activation timer, 3 seconds by default in its
YANG (Yet Another Next Generation) data model, the same length as the RFC's DF Wait timer. The candidate list holds both
VTEPs, and `10.255.0.11` (`leaf1`) is DF because its preference 200 beats the 100 that `leaf2`
advertises in its Type 4 route's DF Election community. Its other community, `target:11:11:11:11:11:11`, is the
ES-Import RT; SR Linux built it from bytes 1–6 of the ESI.

On remote `leaf3` (no Type 4 routes, as expected), the Type 1 routes and the MAC table show
aliasing:

```text
A:leaf3# show network-instance default protocols bgp routes evpn route-type 1 summary
...
| u*>    | 10.255.0.11:10                 | 00:11:11:11:11:11:11:11:11:01  | 0          | 10.255.0.1                     | 0      | 10.255.0.11                    | 10010                          |
| *      | 10.255.0.11:10                 | 00:11:11:11:11:11:11:11:11:01  | 0          | 10.255.0.2                     | 0      | 10.255.0.11                    | 10010                          |
| u*>    | 10.255.0.11:10                 | 00:11:11:11:11:11:11:11:11:01  | 4294967295 | 10.255.0.1                     | 0      | 10.255.0.11                    | -                              |
| *      | 10.255.0.11:10                 | 00:11:11:11:11:11:11:11:11:01  | 4294967295 | 10.255.0.2                     | 0      | 10.255.0.11                    | -                              |
| u*>    | 10.255.0.12:10                 | 00:11:11:11:11:11:11:11:11:01  | 0          | 10.255.0.1                     | 0      | 10.255.0.12                    | 10010                          |
...
| u*>    | 10.255.0.12:10                 | 00:11:11:11:11:11:11:11:11:01  | 4294967295 | 10.255.0.1                     | 0      | 10.255.0.12                    | -                              |
...
A:leaf3# show network-instance tenant-a bridge-table mac-table all
...
| AA:C1:AB:7F:14:9E  | vxlan-interface:vxlan1.10                               | 8418278931 | evpn            | true    | N/A    | 2026-12-09T04:37:06.000Z                                |
|                    | esi:00:11:11:11:11:11:11:11:11:01                       |            |                 |         |        |                                                         |
...
A:leaf3# show tunnel-interface vxlan1 vxlan-interface 10 bridge-table unicast-destinations destination
...
| 00:11:11:11:11:11:11:11:11:01 | 8418278931        | 8418278931 | 10.255.0.11  | 10010      | up                 | 1(1/0)                      |
|                               |                   | 8418278929 | 10.255.0.12  | 10010      | up                 |                             |
...
```

Each leaf sends two kinds of Type 1 route: per-EVI (Tag-ID `0`, with the VNI `10010` as label) and
per-ES (Tag-ID `4294967295`, which is `0xFFFFFFFF`, the `MAX-ET` value). `leaf3` hears each one
through both route reflectors. `h1`'s MAC points at the ESI, not at a VTEP. The ESI resolves to both
`10.255.0.11` and `10.255.0.12`. That is aliasing: both leaves are used for `h1`, even if only one
of them advertised the MAC. If one leaf's per-ES route is withdrawn, its VTEP leaves this list for
every MAC on the segment at once, which is mass withdraw.

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| Server `bond0` puts only 1 of 2 links into the active aggregator | Mismatched LACP `system-id-mac` or `admin-key` between `leaf1` and `leaf2` | Host `/proc/net/bonding/bond0` Partner MAC / Aggregator ID and leaf LAG config |
| Both `leaf1` and `leaf2` elect themselves DF (missing peer in candidate list) | Mismatched 10-byte ESI between `leaf1` and `leaf2`, or Route Type 4 not reflected | `ethernet-segments detail` candidate list and spine Route Type 4 table |
| Remote leaf `leaf3` sends all traffic for `h1` to one leaf only | Aliasing ECMP disabled on `leaf3` (`ecmp 1` default), or missing Route Type 1 per-EVI | `leaf3` MAC table destination (`vtep:` vs `esi:`) and `bgp-evpn ecmp` setting |
| Server loses half its outbound traffic when `leaf1` loses all spine uplinks | `lag1` stayed up on isolated `leaf1` without uplink tracking | Leaf operational group / uplink tracking and BGP neighbor state |

## Check your understanding

1. Server `h1` connects `eth1` to `leaf1` and `eth2` to `leaf2` with 802.3ad LACP, but `bond0` leaves `eth2` in standby with a different Aggregator ID. What LACP parameter is most likely mismatched between `leaf1` and `leaf2`?

   <details class="deeper"><summary>Answer</summary>

   The LACP Partner System ID (`system-id-mac` or `system-priority`) or `admin-key`. Both leaves must advertise identical values so `h1` treats them as one logical switch.

   </details>

2. Why does remote leaf `leaf3` import Route Type 1 (A-D) for `es-h1` while ignoring Route Type 4 (ES) for `es-h1`?

   <details class="deeper"><summary>Answer</summary>

   Route Type 4 carries an ES-Import Route Target built from the ESI. Only leaves attached to `es-h1` (`leaf1` and `leaf2`) import it, for DF election. Route Type 1 carries the tenant's EVI Route Target (`target:65500:10010`), so every leaf in `tenant-a`, `leaf3` included, imports it for Aliasing and Mass Withdraw.

   </details>

3. `leaf1` (preference `200`) is elected DF and `leaf2` (preference `100`) is non-DF for `es-h1` in All-Active mode. Does `leaf2` drop *unicast* packets destined for `h1`?

   <details class="deeper"><summary>Answer</summary>

   No. DF election governs only **BUM** traffic sent down the Ethernet Segment. In All-Active mode, both DF and non-DF leaves forward unicast traffic normally.

   </details>

4. How does VXLAN EVPN prevent `leaf2` from looping a broadcast originated by `h1` on `leaf1` back down to `h1`, without using MPLS labels?

   <details class="deeper"><summary>Answer</summary>

   **Local Bias** (RFC 8365 §8.3.1). `leaf2` checks the outer VXLAN source IP (`10.255.0.11`). It knows from Route Type 4 that this peer shares `es-h1`, so it does not forward that BUM frame back out `lag1`.

   </details>

## Where you'll see this

- `dc-evpn-multihoming-mc-lag-no-peer-link`: configuring LACP `lag1` with a shared `system-id-mac` across `leaf1` and `leaf2`.
- `dc-evpn-multihoming-esi-type-4-type-1`: binding `es-h1` to a 10-byte ESI and inspecting Route Type 4 and Route Type 1.
- `dc-evpn-multihoming-df-election`: configuring RFC 9785 preference-based DF election (`200` vs `100`) and inspecting DF candidates.
- `dc-evpn-multihoming-aliasing-mass-withdraw`: enabling `ecmp 2` aliasing on `leaf3` and running a Mass Withdraw failover drill.
- `dc-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Sajassi et al., ["Requirements for Ethernet VPN (EVPN)"](https://www.rfc-editor.org/rfc/rfc7209), RFC 7209, May 2014: VPLS multihoming only single-active (§1), the all-active requirement (§3), flow-based load balancing (§4.1), the authors' affiliations (Where all-active multihoming came from)
- Sajassi et al., ["BGP MPLS-Based Ethernet VPN"](https://www.rfc-editor.org/rfc/rfc7432), RFC 7432, February 2015: VPLS "proven and widely deployed" but limited in multihoming and load balancing, important for data centers (§1); control-plane MAC learning (§4) (Where all-active multihoming came from)
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2): A Border Gateway Protocol 4 (BGP-4), routes with an unresolvable next hop are removed (failure cases fold)
- [RFC 7432 §5](https://www.rfc-editor.org/rfc/rfc7432#section-5): BGP MPLS-Based Ethernet VPN, the Ethernet Segment Identifier, its types and its layout (figure)
- [RFC 7432 §7.1](https://www.rfc-editor.org/rfc/rfc7432#section-7.1): the Ethernet Auto-discovery route (Route Type 1 figure)
- [RFC 7432 §7.4](https://www.rfc-editor.org/rfc/rfc7432#section-7.4): the Ethernet Segment route (Route Type 4) fields
- [RFC 7432 §7.5](https://www.rfc-editor.org/rfc/rfc7432#section-7.5): the ESI Label Extended Community and its Single-Active flag
- [RFC 7432 §7.6](https://www.rfc-editor.org/rfc/rfc7432#section-7.6): the ES-Import Route Target
- [RFC 7432 §8](https://www.rfc-editor.org/rfc/rfc7432#section-8): multihoming functions; §8.1–§8.4 segment discovery, mass withdraw (§8.2), split horizon with the ESI label (§8.3), aliasing and backup paths (§8.4)
- [RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432#section-8.5): Designated Forwarder election, modulo, and the 3-second DF Wait timer
- [RFC 7432 §14.1.1](https://www.rfc-editor.org/rfc/rfc7432#section-14.1.1): single-active redundancy, the primary and backup paths
- [RFC 7432 §15](https://www.rfc-editor.org/rfc/rfc7432#section-15): MAC mobility, and why the same MAC on one ESI is not a move
- [RFC 8365 §8.1.5](https://www.rfc-editor.org/rfc/rfc8365#section-8.1.5): A Network Virtualization Overlay Solution Using EVPN, modulo DF election with the VNI
- [RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365#section-8.3.1): local bias, the VXLAN split-horizon rule
- [RFC 8584 §1.3.1](https://www.rfc-editor.org/rfc/rfc8584#section-1.3.1): Framework for EVPN DF Election Extensibility, modulo's problems: all-even or all-odd tags give one PE every VLAN; a PE failure recomputes the DF for every VLAN (Modulo by hand)
- [RFC 8584 §2.1](https://www.rfc-editor.org/rfc/rfc8584#section-2.1): the DF election state machine
- [RFC 8584 §2.2](https://www.rfc-editor.org/rfc/rfc8584#section-2.2): the DF Election Extended Community and the fallback to modulo
- [RFC 8584 §3](https://www.rfc-editor.org/rfc/rfc8584#section-3): Highest Random Weight (HRW) election
- [RFC 8584 §3.2](https://www.rfc-editor.org/rfc/rfc8584#section-3.2): the HRW weight function (CRC-32 digest of Ethernet Tag and ESI, Wrand), lowest-address tie-break, Backup DF, mixed IPv4 and IPv6 PEs
- [RFC 9785](https://www.rfc-editor.org/rfc/rfc9785): Preference-Based EVPN Designated Forwarder (DF) Election
- [Linux kernel documentation: bonding](https://docs.kernel.org/networking/bonding.html): `802.3ad` mode, `ad_select`, `lacp_rate`
- [Linux `include/uapi/linux/if_bonding.h`](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_bonding.h): `LACP_STATE_*` flag bits; [`include/net/bond_3ad.h`](https://github.com/torvalds/linux/blob/master/include/net/bond_3ad.h): the 110-byte `lacpdu` structure
