# Multiprotocol BGP (RFC 4760) and IPv6 unicast

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol that runs between separately run networks, each an **Autonomous System (AS)**. Every route carries the `AS_PATH`, the list of ASes it has crossed, and a router rejects a route that already lists its own AS. `bgp-ebgp-fundamentals-fsm-session` tells the protocol's full story, and `bgp-primer` covers the basics.

**What Multiprotocol BGP is.** Multiprotocol BGP (MP-BGP) is the same protocol with one extension: a route can belong to a network protocol other than Internet Protocol version 4 (IPv4), such as Internet Protocol version 6 (IPv6). The session and the path attributes stay as they were. What changes is that every route says which protocol it belongs to, and its next hop is written in that protocol's addresses (Request for Comments (RFC) 4760 §1).

**The problem it solves.** BGP version 4 (BGP-4) was written for IPv4 alone. In February 1998 Tony Bates, Ravi Chandra, Dave Katz and Yakov Rekhter opened RFC 2283 by saying that BGP-4 could carry routing information only for IPv4, and that other network protocols, IPv6 among them, needed it too.

**Where it came from.** The authors looked for what in BGP-4 was tied to IPv4 and found only three pieces: the `NEXT_HOP` attribute, the `AGGREGATOR` attribute and the Network Layer Reachability Information (NLRI), BGP's name for the prefixes a message is about. Only two needed to change: a route's prefixes and its next hop had to say which protocol they belonged to ([RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1)).

They carried both in two new attributes, optional and non-transitive. A router that doesn't support them ignores them and doesn't pass them on, so a network could add the new protocol one router at a time (RFC 2283). The same document let a route be marked for unicast, for multicast or for both, so a network could keep separate routes for multicast traffic.

**Later editions.** RFC 2858 replaced RFC 2283 in June 2000, and RFC 4760 replaced that in January 2007, all by the same four authors. RFC 2283 could pack several families into one attribute; RFC 4760 allows one family per attribute, and has peers announce in advance which families they speak ([RFC 4760 §11](https://www.rfc-editor.org/rfc/rfc4760.html#section-11)).

**Where it's used today.** The same address families also carry Virtual Private Network (VPN) routes for provider Layer 3 VPNs (RFC 4364, see `mpls-reading-l3vpn-architecture`) and Ethernet VPN (EVPN) routes in data centers (RFC 7432, see `dc-reading-vxlan-evpn-l2`).

**Where this lab fits.** This is the first of three labs in the MP-BGP and IPv6 series of the BGP module, after the policy and communities series. Here you bring up IPv6 routes over an IPv6 BGP session. The next labs keep this network and look at the next hop: `extended-nexthop` compares how IPv6 next hops are written and lets IPv4 routes carry an IPv6 next hop, and `ipv4-over-ipv6-core` forwards IPv4 end to end across a core with no IPv4 addresses. The reading lesson `bgp-reading-mpbgp-and-convergence` covers all three in more depth.

## Before you start

<!-- only: srl -->
- `bgp-best-path-multipath-ecmp`: Border Gateway Protocol (BGP) basics: external BGP (eBGP) sessions, routing policy on SR Linux and FRRouting (FRR), and BGP capabilities.
<!-- /only -->
<!-- only: frr -->
- `bgp-best-path-multipath-ecmp-frr`: Border Gateway Protocol (BGP) basics: external BGP (eBGP) sessions, FRRouting (FRR) route-maps, and BGP capabilities.
<!-- /only -->
- Internet Protocol version 6 (IPv6) addressing: global and link-local addresses, and prefix lengths such as /64 and /127.

## Scenario

<!-- only: srl -->
Three Autonomous Systems (ASes) sit in a line: **AS 65001** (`r1`, Nokia SR Linux), **AS 65002** (`r2`, FRR) and **AS 65003** (`r3`, FRR). The links between the routers carry **Internet Protocol version 6 (IPv6) only** (`2001:db8:0:1::/127` and `2001:db8:0:2::/127`). At each edge sits a dual-stack customer host (it runs both IPv4 and IPv6), `h1` and `h2`. At startup, `r2–r3` already runs an IPv6 Multiprotocol BGP (MP-BGP) session, while `r1` has no BGP configured yet. Your job is to bring up IPv6 MP-BGP between `r1` and `r2`, then check that `h1` and `h2` reach each other over native IPv6.
<!-- /only -->
<!-- only: frr -->
Three Autonomous Systems (ASes) sit in a line: **AS 65001** (`r1`), **AS 65002** (`r2`) and **AS 65003** (`r3`), all running FRR. The links between the routers carry **Internet Protocol version 6 (IPv6) only** (`2001:db8:0:1::/127` and `2001:db8:0:2::/127`). At each edge sits a dual-stack customer host (it runs both IPv4 and IPv6), `h1` and `h2`. At startup, `r2–r3` already runs an IPv6 Multiprotocol BGP (MP-BGP) session, while `r1` has no BGP configured yet. Your job is to bring up IPv6 MP-BGP between `r1` and `r2`, then check that `h1` and `h2` reach each other over native IPv6.
<!-- /only -->

| Node | Platform | Role / AS | Loopbacks | Interfaces |
|---|---|---|---|---|
<!-- only: srl -->
| `r1` | SR Linux | Edge, AS 65001 | `2001:db8:ffff::1/128`, `10.255.0.1/32` | `e1-1` `2001:db8:0:1::/127` → `r2`, `e1-2` `2001:db8:1::1/64` → `h1` |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | Edge, AS 65001 | `2001:db8:ffff::1/128`, `10.255.0.1/32` | `eth1` `2001:db8:0:1::/127` → `r2`, `eth2` `2001:db8:1::1/64` → `h1` |
<!-- /only -->
| `r2` | FRR | Transit, AS 65002 | `2001:db8:ffff::2/128`, `10.255.0.2/32` | `eth1` `2001:db8:0:1::1/127` → `r1`, `eth2` `2001:db8:0:2::/127` → `r3` |
| `r3` | FRR | Edge, AS 65003 | `2001:db8:ffff::3/128`, `10.255.0.3/32` | `eth1` `2001:db8:0:2::1/127` → `r2`, `eth2` `2001:db8:2::1/64` → `h2` |
| `h1`, `h2` | Host | Dual-stack hosts | — | `2001:db8:1::10/64` → `r1`, `2001:db8:2::10/64` → `r3` |

## Concepts for this lab

### The problem: BGP-4 only speaks IPv4

The original Border Gateway Protocol version 4 (BGP-4, Request for Comments (RFC) 4271) was built for Internet Protocol version 4 (IPv4). Its message layout has no room for anything else:

- The `NEXT_HOP` attribute is fixed at 4 bytes, the size of one IPv4 address.
- The top-level `Withdrawn Routes` and Network Layer Reachability Information (`NLRI`) sections carry only IPv4 prefixes. NLRI is BGP's name for "the prefixes this message is about".

An IPv6 address is 16 bytes, so neither place can hold one.

### The fix: one BGP, many address families

Rather than invent a new routing protocol for every address family, **Multiprotocol BGP (MP-BGP, RFC 4760)** extends the one we have. Everything you know stays the same: the Transmission Control Protocol (TCP) session on port `179`, the Finite State Machine (FSM), `AS_PATH`, `LOCAL_PREF` and the best-path steps.

What's new is a label on every route. It is a pair of numbers:

- The **Address Family Identifier (AFI)** names the network protocol: `1` is IPv4, `2` is IPv6.
- The **Subsequent Address Family Identifier (SAFI)** names the kind of route within it: `1` is unicast.

So IPv6 unicast is `AFI=2, SAFI=1`, and IPv4 unicast is `AFI=1, SAFI=1`. Later labs use other pairs, such as `1/128` for Virtual Private Network (VPN) routes over IPv4, which RFC 4364 calls VPN-IPv4 (VPNv4), and `25/70` for Ethernet Virtual Private Network (EVPN).

MP-BGP adds three pieces to the wire:

| Piece | Travels in | What it does |
|---|---|---|
| Multiprotocol capability (code `1`, RFC 4760 §8) | `OPEN`, inside the Capabilities parameter of RFC 5492 | One 4-byte value per family the router wants: AFI, a reserved byte, SAFI. Only families that **both** peers list become active on the session. |
| `MP_REACH_NLRI` (attribute type `14`, optional non-transitive) | `UPDATE` | Announces routes of any family. It carries the AFI, the SAFI, a `Next Hop Length` (`16` or `32` bytes for IPv6), the next hop, a reserved zero byte, and the prefixes. It replaces the IPv4 `NEXT_HOP` and `NLRI` fields, so the legacy `NLRI` section stays empty. |
| `MP_UNREACH_NLRI` (attribute type `15`, optional non-transitive) | `UPDATE` | Withdraws routes of any family: the AFI, the SAFI and the withdrawn prefixes. |

Both attributes are **non-transitive**. The RFC's stated aim is backward compatibility: a legacy IPv4-only speaker just ignores them and does not pass them on to other speakers ([RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1)).

**Why the next hop moved inside.** In plain BGP-4 the next hop is an attribute of its own. The authors of MP-BGP noted that a next hop means something only next to destinations you can reach; for a withdrawn route it means nothing.

So they put the next hop and the reachable prefixes together in one attribute, and the withdrawn prefixes in another ([RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1)). That's why the table lists two attributes, and why only the first carries a next hop.

Here is `r1`'s IPv6 route, field by field:

```figure
type: header
title: MP_REACH_NLRI attribute value, r1's IPv6 route
note: "Layout from RFC 4760 §3."
fields:
  - {name: Address Family Identifier, short: AFI, bits: 16, value: 2, about: "Which network protocol the prefixes belong to (1 IPv4, 2 IPv6)"}
  - {name: Subsequent Address Family Identifier, short: SAFI, bits: 8, value: 1, about: "Which kind of routes within that family (1 unicast)"}
  - {name: Next Hop Length, bits: 8, about: "Length in bytes of the next hop address"}
  - {name: Next Hop, bits: var, value: "2001:db8:0:1::", highlight: true, about: "Address of the router to forward to"}
  - {name: Reserved, bits: 8, value: 0, about: "Was the SNPA count; sent as zero and ignored"}
  - {name: Network Layer Reachability Information, short: NLRI, bits: var, value: "2001:db8:1::/64", about: "The prefixes announced for this family"}
```

And the whole exchange on `r1–r2`, from `OPEN` to the first routes:

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant r1 as r1 (AS 65001 · SRL)
  participant r2 as r2 (AS 65002 · FRR)
  r1->>r2: OPEN (ID 10.255.0.1, Cap 1: AFI=2 SAFI=1)
  r2->>r1: OPEN (ID 10.255.0.2, Cap 1: AFI=2 SAFI=1)
  r1->>r2: UPDATE MP_REACH_NLRI (2001:db8:1::/64, NH=2001:db8:0:1::)
  r2->>r1: UPDATE MP_REACH_NLRI (2001:db8:2::/64, NH=2001:db8:0:1::1)
```
<!-- /only -->
<!-- only: frr -->
```mermaid
sequenceDiagram
  participant r1 as r1 (AS 65001 · FRR)
  participant r2 as r2 (AS 65002 · FRR)
  r1->>r2: OPEN (ID 10.255.0.1, Cap 1: AFI=2 SAFI=1)
  r2->>r1: OPEN (ID 10.255.0.2, Cap 1: AFI=2 SAFI=1)
  r1->>r2: UPDATE MP_REACH_NLRI (2001:db8:1::/64, NH=2001:db8:0:1::)
  r2->>r1: UPDATE MP_REACH_NLRI (2001:db8:2::/64, NH=2001:db8:0:1::1)
```
<!-- /only -->

### The session and the routes are separate

The TCP session is only the transport. `r1` and `r2` open TCP port `179` between their IPv6 link addresses (`2001:db8:0:1::` ↔ `2001:db8:0:1::1`). That one connection carries IPv6 unicast in this lab, and IPv4 unicast in the next lab.

The choice of transport still matters a little. IPv6 routes can also travel over a BGP session that runs on IPv4, but then someone has to configure the peer's IPv6 address separately, because BGP can't read it off the session. Running the session over IPv6, as here, avoids that. It also proves that the two peers can reach each other over IPv6 ([RFC 2545 §4](https://www.rfc-editor.org/rfc/rfc2545.html#section-4)).

Inside each `UPDATE`, the usual path attributes don't change. `ORIGIN`, `AS_PATH`, `LOCAL_PREF`, Multi-Exit Discriminator (`MED`) and communities apply to the prefixes in `MP_REACH_NLRI`. The legacy IPv4 `Withdrawn Routes` and `NLRI` fields are zero bytes long.

### One route, end to end

Follow `h1`'s Local Area Network (LAN), `2001:db8:1::/64`, across AS `65001`, AS `65002` and AS `65003`:

<!-- only: srl -->
1. `r1` (SR Linux) matches `2001:db8:1::/64` and `2001:db8:ffff::1/128` in `export-ebgp`. It packs them into `MP_REACH_NLRI (AFI=2, SAFI=1)` with `Next Hop = 2001:db8:0:1::` and `AS_PATH = [65001]`, and sends the `UPDATE` to `r2`.
<!-- /only -->
<!-- only: frr -->
1. `r1` originates `2001:db8:1::/64` and `2001:db8:ffff::1/128` with `network` statements and lets them through its `export-ebgp` route-map. It packs them into `MP_REACH_NLRI (AFI=2, SAFI=1)` with `Next Hop = 2001:db8:0:1::` (plus its link-local address, see below) and `AS_PATH = [65001]`, and sends the `UPDATE` to `r2`.
<!-- /only -->
2. `r2` (FRR) installs `2001:db8:1::/64` in its IPv6 `Loc-RIB` (its Routing Information Base (RIB) of chosen routes) and its Forwarding Information Base (FIB). It re-advertises the route to `r3` with `AS_PATH = [65002, 65001]` and its own `r2–r3` next hop: `2001:db8:0:2::` plus its link-local address.
<!-- only: srl -->
3. In the other direction, `r2` relays `r3`'s `2001:db8:2::/64` (`AS_PATH = [65002, 65003]`) to `r1`. There `import-ebgp` admits it into `r1`'s IPv6 FIB, so `h1` and `h2` reach each other natively over IPv6.
<!-- /only -->
<!-- only: frr -->
3. In the other direction, `r2` relays `r3`'s `2001:db8:2::/64` (`AS_PATH = [65002, 65003]`) to `r1`. There the `import-ebgp` route-map admits it into `r1`'s IPv6 FIB, so `h1` and `h2` reach each other natively over IPv6.
<!-- /only -->

<!-- only: srl -->
### Two ways to fill the next hop
<!-- /only -->
<!-- only: frr -->
### A next hop you didn't configure
<!-- /only -->

<!-- only: srl -->
The two implementations fill `Next Hop` differently, as a capture on `r1`'s `e1-1` shows:

| Sender | `Next Hop Length` | What it sends |
|---|---|---|
| `r1` (SR Linux) | 16 bytes | The global address `2001:db8:0:1::` only |
| `r2` (FRR), to `r1` and to `r3` | 32 bytes | Its global address, then its link-local `fe80::` address |

RFC 2545 §3 says the link-local address "shall be included ... if and only if" the speaker shares a subnet with the peer. Both do here. So FRR follows the letter of the RFC and SR Linux 25.10 does not. Both worked in this lab's capture. The next lab looks at this closely.
<!-- /only -->
<!-- only: frr -->
On a shared link, an IPv6 `UPDATE` can carry two next hops: the sender's global address and its **link-local** address (`fe80::...`). That is RFC 2545 at work, and FRR uses it. So on `r1`, routes from `r2` show a link-local next hop, not `2001:db8:0:1::1`, and FRR forwards via the link-local one. The next lab looks at this closely.
<!-- /only -->

### Three rules carry over from IPv4 BGP

- **32-bit Router ID (RFC 6286):** Every BGP speaker still sends a 32-bit `BGP Identifier` (`10.255.0.1`–`10.255.0.3`) in `OPEN`, even to an IPv6-only peer. The `OPEN` message reserves exactly 4 octets for it. RFC 4271 wants one of the router's own IPv4 addresses there. RFC 6286 relaxed that to any nonzero 4-byte number that is unique within the AS, with IPv6-only networks in mind ([RFC 6286 §1](https://www.rfc-editor.org/rfc/rfc6286.html#section-1)).
- **RFC 8212 default-deny:** eBGP sessions need explicit import and export policies for `ipv6-unicast`, just as for `ipv4-unicast`.
<!-- only: srl -->
- **Explicit family activation:** On FRR, `no bgp default ipv4-unicast` turns off automatic IPv4 activation, so every address family must be enabled explicitly. That matches SR Linux's model of `admin-state enable` per AFI/SAFI.
<!-- /only -->
<!-- only: frr -->
- **Explicit family activation:** FRR's `no bgp default ipv4-unicast` turns off automatic IPv4 activation. Every address family must then be enabled explicitly, with `neighbor X activate` under its `address-family`.
<!-- /only -->

<!-- only: srl -->
The task below shows where each of these appears in `show` output. For the full MP-BGP walkthrough, see `bgp-reading-mpbgp-and-convergence`.
<!-- /only -->
<!-- only: frr -->
The task below shows where each of these appears in `show` output, and MP-BGP follows the same BGP procedures as IPv4 unless the RFC says otherwise ([RFC 2545 §1](https://www.rfc-editor.org/rfc/rfc2545.html#section-1)). For the full MP-BGP walkthrough, see `bgp-reading-mpbgp-and-convergence`.
<!-- /only -->

## Multiprotocol BGP and IPv6 unicast

**Why.** `r2` and `r3` already swap IPv6 routes. But `r1` speaks no BGP at all, so `h1`'s LAN is invisible to the rest of the network. To join, `r1` needs a BGP session to `r2` that carries the IPv6 unicast family.

**How.** In `OPEN`, each peer lists the `(AFI, SAFI)` pairs it supports; here both list `(2, 1)`. Then `r1` packs `2001:db8:1::/64` and its IPv6 next hop `2001:db8:0:1::` into the **`MP_REACH_NLRI`** (Multiprotocol Reachable NLRI) path attribute. Withdrawals would travel in **`MP_UNREACH_NLRI`**.

Step through how an IPv6 route rides the session, using this lab's addresses:

```show
title: An IPv6 route in MP_REACH_NLRI, hop by hop
text: Simulated. 2001:db8:1::/64 traveling r1, r2, r3 after Task 1.
tables:
  "2001:db8:1::/64 as received":
    columns: [router, AS_PATH, next hop]
    rows: []
simulate:
  - caption: "In their OPENs, r1 and r2 both list the Multiprotocol capability for AFI 2, SAFI 1, IPv6 unicast. The session itself runs over IPv6, between 2001:db8:0:1:: and 2001:db8:0:1::1."
    send:
      - {from: r1, to: r2, label: "OPEN MP (2,1) id 10.255.0.1", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "OPEN MP (2,1) id 10.255.0.2", color: "#1c7ed6"}
  - caption: r1 announces h1's LAN inside MP_REACH_NLRI with its own link address as the IPv6 next hop. The old IPv4 NEXT_HOP and NLRI fields stay empty.
    send: [{from: r1, to: r2, label: "MP_REACH 2001:db8:1::/64", color: "#2b8a3e"}]
    tables: {"2001:db8:1::/64 as received": {set: [[r2, "65001", "2001:db8:0:1::"]]}}
  - caption: r2 passes it on to r3 over their IPv6 session, adding AS 65002 and putting its own address in as next hop, as eBGP normally does.
    send: [{from: r2, to: r3, label: "MP_REACH 2001:db8:1::/64", color: "#2b8a3e"}]
    tables: {"2001:db8:1::/64 as received": {set: [[r3, "65002 65001", "2001:db8:0:2::"]]}}
  - caption: With routes in both directions, h1 and h2 reach each other over native IPv6.
    send: [{path: [h1, r1, r2, r3, h2], label: "ping6 dst 2001:db8:2::10", color: "#e8590c"}]
```

Two details matter even when every link is IPv6-only. BGP still needs a 32-bit **router-id** in `OPEN` (RFC 6286), so all three routers use `10.255.0.x`. And the FRR configs include `no bgp default ipv4-unicast`, so FRR activates only the address families you enable.

Here is what Task 1 puts on the `r1–r2` link, with both details in place:

<!-- only: srl -->
```show
title: IPv6 MP-BGP OPEN and MP_REACH_NLRI across r1–r2
text: Task 1 as we captured it on r1 e1-1. r1 and r2 negotiate MP_BGP (AFI 2, SAFI 1) over TCP/IPv6 and exchange IPv6 routes inside MP_REACH_NLRI.
simplifies: TCP acknowledgments and KEEPALIVEs are left out, and so is r2 sending r1's own routes back. Times count from the SYN; yours will differ.
scene:
  type: ladder
  from: "bgp-ipv6-mpbgp-mpbgp-ipv6, VM run of Task 1, capture on r1 e1-1"
  parties: [{r1: "r1 (SR Linux, 65001)"}, {r2: "r2 (FRR, 65002)"}]
simulate:
  - caption: "The TCP session runs between IPv6 addresses: r2 dials from 2001:db8:0:1::1 to r1's 2001:db8:0:1:: on port 179."
    send:
      - {from: r2, to: r1, label: "SYN to [2001:db8:0:1::]:179", time: "0 ms", color: "#1c7ed6"}
      - {from: r1, to: r2, label: "SYN-ACK", time: "+1.8 ms", color: "#1c7ed6"}
  - caption: "Each OPEN carries a 32-bit BGP Identifier even on an IPv6-only link (10.255.0.2 and 10.255.0.1), and the Multiprotocol capability for AFI 2 (IPv6), SAFI 1 (unicast). Both offer it, so IPv6 unicast is negotiated."
    send:
      - {from: r2, to: r1, label: "OPEN: MP_BGP AFI 2 SAFI 1", time: "+2.1 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65002", BGP ID: 10.255.0.2, Capability: MP_BGP AFI 2 SAFI 1}, tag: [Capability, BGP ID]}
      - {from: r1, to: r2, label: "OPEN: MP_BGP AFI 2 SAFI 1", time: "+3.0 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", BGP ID: 10.255.0.1, Capability: MP_BGP AFI 2 SAFI 1}, tag: [Capability, BGP ID]}
  - caption: "r2 sends its IPv6 routes. An IPv6 prefix doesn't fit the classic IPv4 NLRI field, so each travels in MP_REACH_NLRI with an IPv6 next hop: 2001:db8:0:1::1, plus r2's link-local address."
    send:
      - {from: r2, to: r1, label: "MP_REACH 2001:db8:2::/64 +2 more", time: "+1.12 s", color: "#2b8a3e", pdu: {proto: BGP UPDATE, AS_PATH: 65002 65003, MP_REACH NLRI: "2001:db8:2::/64", MP_REACH NH: "2001:db8:0:1::1"}, tag: [MP_REACH NLRI]}
  - caption: "r1 advertises h1's LAN and its loopback the same way, with next hop 2001:db8:0:1::. The legacy NLRI and NEXT_HOP fields stay empty."
    send:
      - {from: r1, to: r2, label: "MP_REACH 2001:db8:1::/64 +1", time: "+4.66 s", color: "#2b8a3e", pdu: {proto: BGP UPDATE, AS_PATH: "65001", MP_REACH NLRI: "2001:db8:1::/64", MP_REACH NH: "2001:db8:0:1::"}, tag: [MP_REACH NLRI]}
    mark: {r1: {text: "3 of r2's routes u*>", tone: ok}, r2: {text: "r1's 2 routes *>", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: IPv6 MP-BGP OPEN and MP_REACH_NLRI across r1–r2
text: After Task 1, r1 and r2 negotiate MP_BGP (AFI 2, SAFI 1) over TCP/IPv6 and exchange IPv6 routes inside MP_REACH_NLRI.
live: {link: "r1:eth1", filter: "tcp port 179", match: "OPEN|UPDATE|KEEPALIVE", label: "MP-BGP", color: "#1c7ed6"}
simulate:
  - caption: "The TCP session runs between IPv6 addresses 2001:db8:0:1:: and 2001:db8:0:1::1. r1's OPEN carries a 32-bit router-id, 10.255.0.1, and the Multiprotocol capability for AFI 2 (IPv6), SAFI 1 (unicast)."
    send:
      - {from: r1, to: r2, label: "OPEN (MP_BGP AFI=2 SAFI=1)", color: "#1c7ed6", pdu: {proto: BGP OPEN, Source IP: "2001:db8:0:1::", Destination IP: "2001:db8:0:1::1", My AS: "65001", BGP ID: 10.255.0.1, Capability: MP_BGP AFI 2 SAFI 1}, tag: [Capability, BGP ID]}
  - caption: r2's OPEN offers the same family, with router-id 10.255.0.2. Both sides support it, so IPv6 unicast is negotiated for the session.
    send:
      - {from: r2, to: r1, label: "OPEN (MP_BGP AFI=2 SAFI=1)", color: "#1c7ed6", pdu: {proto: BGP OPEN, Source IP: "2001:db8:0:1::1", Destination IP: "2001:db8:0:1::", My AS: "65002", BGP ID: 10.255.0.2, Capability: MP_BGP AFI 2 SAFI 1}, tag: [Capability, BGP ID]}
  - caption: r1 advertises h1's LAN. An IPv6 prefix doesn't fit the classic IPv4 NLRI field, so it travels in the MP_REACH_NLRI attribute together with its IPv6 next hop.
    send:
      - {from: r1, to: r2, label: "MP_REACH_NLRI 2001:db8:1::/64", color: "#2b8a3e", pdu: {proto: BGP UPDATE, AS_PATH: "65001", MP_REACH NLRI: "2001:db8:1::/64", MP_REACH NH: "2001:db8:0:1::"}, tag: [MP_REACH NLRI]}
  - caption: r2 advertises 2001:db8:2::/64 the same way, with next hop 2001:db8:0:1::1. The legacy IPv4 NLRI and NEXT_HOP fields stay empty in both UPDATE messages.
    send:
      - {from: r2, to: r1, label: "MP_REACH_NLRI 2001:db8:2::/64", color: "#2b8a3e", pdu: {proto: BGP UPDATE, AS_PATH: 65002 65003, MP_REACH NLRI: "2001:db8:2::/64", MP_REACH NH: "2001:db8:0:1::1"}, tag: [MP_REACH NLRI]}
```
<!-- /only -->

<!-- only: srl -->
**Predict:** `r2` will send `r1` several IPv6 prefixes. Look at the `remote-v6` prefix-set in Task 1: how many of them do you expect `r1` to accept as active routes?
<!-- /only -->
<!-- only: frr -->
**Predict:** `r2` will send `r1` several IPv6 prefixes. Look at the `remote-v6` prefix list in Task 1: how many of them do you expect `r1` to accept?
<!-- /only -->

<!-- only: srl -->
**Task 1.** Configure IPv6 unicast MP-BGP between `r1` (SR Linux, AS 65001) and `r2` (FRR, AS 65002) across `2001:db8:0:1::/127`:
<!-- /only -->
<!-- only: frr -->
**Task 1.** Configure IPv6 unicast MP-BGP between `r1` (AS 65001) and `r2` (AS 65002) across `2001:db8:0:1::/127`. On `r1`, build the prefix lists and route-maps first, then the BGP process with only the IPv6 family active:
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / routing-policy prefix-set local-v6 prefix 2001:db8:1::/64 mask-length-range exact
set / routing-policy prefix-set local-v6 prefix 2001:db8:ffff::1/128 mask-length-range exact
set / routing-policy prefix-set remote-v6 prefix 2001:db8:2::/64 mask-length-range exact
set / routing-policy prefix-set remote-v6 prefix 2001:db8:ffff::2/128 mask-length-range exact
set / routing-policy prefix-set remote-v6 prefix 2001:db8:ffff::3/128 mask-length-range exact
set / routing-policy policy export-ebgp statement 10 match prefix prefix-set local-v6
set / routing-policy policy export-ebgp statement 10 action policy-result accept
set / routing-policy policy export-ebgp default-action policy-result reject
set / routing-policy policy import-ebgp statement 10 match prefix prefix-set remote-v6
set / routing-policy policy import-ebgp statement 10 action policy-result accept
set / routing-policy policy import-ebgp default-action policy-result reject
set / network-instance default protocols bgp autonomous-system 65001
set / network-instance default protocols bgp router-id 10.255.0.1
set / network-instance default protocols bgp afi-safi ipv6-unicast admin-state enable
set / network-instance default protocols bgp group ebgp-v6 peer-as 65002
set / network-instance default protocols bgp group ebgp-v6 afi-safi ipv6-unicast admin-state enable
set / network-instance default protocols bgp group ebgp-v6 export-policy [ export-ebgp ]
set / network-instance default protocols bgp group ebgp-v6 import-policy [ import-ebgp ]
set / network-instance default protocols bgp neighbor 2001:db8:0:1::1 peer-group ebgp-v6
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
ipv6 prefix-list local-v6 seq 10 permit 2001:db8:1::/64
ipv6 prefix-list local-v6 seq 20 permit 2001:db8:ffff::1/128
ipv6 prefix-list remote-v6 seq 10 permit 2001:db8:2::/64
ipv6 prefix-list remote-v6 seq 20 permit 2001:db8:ffff::2/128
ipv6 prefix-list remote-v6 seq 30 permit 2001:db8:ffff::3/128
route-map export-ebgp permit 10
 match ipv6 address prefix-list local-v6
exit
route-map import-ebgp permit 10
 match ipv6 address prefix-list remote-v6
exit
router bgp 65001
 bgp router-id 10.255.0.1
 no bgp default ipv4-unicast
 neighbor 2001:db8:0:1::1 remote-as 65002
 neighbor 2001:db8:0:1::1 description r2
 address-family ipv6 unicast
  network 2001:db8:1::/64
  network 2001:db8:ffff::1/128
  neighbor 2001:db8:0:1::1 activate
  neighbor 2001:db8:0:1::1 route-map import-ebgp in
  neighbor 2001:db8:0:1::1 route-map export-ebgp out
 exit-address-family
end
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: |
    router bgp 65001
     neighbor 2001:db8:0:1::1 remote-as 65002
     address-family ipv6 unicast
      neighbor 2001:db8:0:1::1 activate
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_ip6-mbgp-ext-xe.html
junos:
  cmd: |
    set protocols bgp group ebgp-v6 type external
    set protocols bgp group ebgp-v6 peer-as 65002
    set protocols bgp group ebgp-v6 family inet6 unicast
    set protocols bgp group ebgp-v6 neighbor 2001:db8:0:1::1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/multiprotocol-bgp.html
sros:
  cmd: |
    /configure router "Base" bgp group "ebgp-v6" peer-as 65002
    /configure router "Base" bgp group "ebgp-v6" family ipv6 true
    /configure router "Base" bgp neighbor "2001:db8:0:1::1" group "ebgp-v6"
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1225-ipv4-nlri-ipv6-nh-md-cli.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    ipv6 prefix-list remote-v6 seq 10 permit 2001:db8:2::/64
    route-map import-ebgp permit 10
     match ipv6 address prefix-list remote-v6
    router bgp 65001
     bgp router-id 10.255.0.1
     no bgp default ipv4-unicast
     neighbor 2001:db8:0:1::1 remote-as 65002
     address-family ipv6 unicast
      network 2001:db8:1::/64
      neighbor 2001:db8:0:1::1 activate
      neighbor 2001:db8:0:1::1 route-map import-ebgp in
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_ip6-mbgp-ext-xe.html
junos:
  cmd: |
    set protocols bgp group ebgp type external
    set protocols bgp group ebgp family inet6 unicast
    set protocols bgp group ebgp peer-as 65002
    set protocols bgp group ebgp neighbor 2001:db8:0:1::1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/multiprotocol-bgp.html
```

IPv6 prefix lists are a separate command (`ipv6 prefix-list`), and a route-map matches them with `match ipv6 address prefix-list`. `bgp router-id` matters here. With no IPv4 address on the peering link, the 32-bit identifier has to come from somewhere; without it, FRR takes the largest IP address among the router's interfaces ([FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html)).
<!-- /only -->

```on:r2
configure terminal
router bgp 65002
 neighbor 2001:db8:0:1:: remote-as 65001
 neighbor 2001:db8:0:1:: description r1
 address-family ipv6 unicast
  neighbor 2001:db8:0:1:: activate
  neighbor 2001:db8:0:1:: route-map ALL in
  neighbor 2001:db8:0:1:: route-map ALL out
 exit-address-family
exit
end
```

<!-- only: srl -->
Check the `ipv6-unicast` session on `r1`, then test native IPv6 from `h1` to `h2`. You can also run **IPv6 traceroute h1 → h2** in **Tests**.
<!-- /only -->
<!-- only: frr -->
Check the IPv6 unicast session on `r1`, then test native IPv6 from `h1` to `h2`. You can also run **IPv6 traceroute h1 → h2** in **Tests**.
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance default protocols bgp neighbor
show network-instance default protocols bgp routes ipv6 summary
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show bgp ipv6 unicast summary
show bgp ipv6 unicast
show bgp ipv6 unicast 2001:db8:2::/64
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show bgp ipv6 unicast 2001:db8:2::/64
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: |
    show bgp summary
    show route protocol bgp table inet6.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/multiprotocol-bgp.html
sros:
  cmd: show router bgp summary all
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1224-ebgp-def-reject-policy-md-cli.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    show ip bgp ipv6 unicast
    show ip bgp ipv6 unicast 2001:db8:2::/64
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route table inet6.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-table.html
sros:
  cmd: show router bgp routes ipv6
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```
<!-- /only -->

```bash on:h1
ping6 -c3 -W1 2001:db8:2::10
```

<!-- only: srl -->
In the neighbor output, `AFI/SAFI` reads `ipv6-unicast` and `[Rx/Active/Tx]` reads `[5/3/2]`:
<!-- /only -->
<!-- only: frr -->
`r1`'s session to `r2` is up in the IPv6 family. `PfxRcd 3` counts the IPv6 prefixes accepted into `Loc-RIB` by `remote-v6`, and `PfxSnt 2` the two advertised by `local-v6`:
<!-- /only -->

<!-- only: srl -->
| Number | Meaning |
|---|---|
| `5` received | IPv6 prefixes from `r2` in `Adj-RIB-In` (what the peer sent, before policy) |
| `3` active | Accepted into `Loc-RIB` by `remote-v6` |
| `2` sent | Advertised from `Adj-RIB-Out` (what `r1` sends this peer) by `local-v6` |
<!-- /only -->
<!-- only: frr -->
```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
2001:db8:0:1::1 4      65002        11         7        5    0    0 00:00:11            3        2 r2
```
<!-- /only -->

<!-- only: srl -->
In the routes summary, each active prefix shows as `u*>` with its IPv6 next hop (`2001:db8:0:1::1`) and `AS_PATH` (`[65002, 65003]` for `h2`'s LAN). This is the same RIB pipeline and best-path selection that IPv4 BGP uses. `h1` reaches `2001:db8:2::10` with `0% packet loss`.
<!-- /only -->
<!-- only: frr -->
```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  2001:db8:1::/64  ::                       0         32768 i
 *>  2001:db8:2::/64  fe80::a8c1:abff:fe77:7fb3
                                                           0 65002 65003 i
 *>  2001:db8:ffff::1/128
                    ::                       0         32768 i
 *>  2001:db8:ffff::2/128
                    fe80::a8c1:abff:fe77:7fb3
                                             0             0 65002 i
 *>  2001:db8:ffff::3/128
                    fe80::a8c1:abff:fe77:7fb3
                                                           0 65002 65003 i
```

In the table, each prefix shows its `AS_PATH` (`65002 65003` for `h2`'s LAN) and a link-local next hop. How to read it:

- Long IPv6 prefixes and next hops wrap onto a second line.
- Your link-local addresses will differ. They're built from each interface's random Media Access Control (MAC) address.
- Next hop `::` marks `r1`'s own `network` routes. It is the IPv6 version of `0.0.0.0`.

The detail view shows both next hops `r2` sent:

```text
  65002 65003
    2001:db8:0:1::1 from 2001:db8:0:1::1 (10.255.0.2)
    (fe80::a8c1:abff:fe77:7fb3) (used)
      Origin IGP, valid, external, best (First path received)
```

- The first line is the global next hop and the peer. `(10.255.0.2)` is `r2`'s 32-bit Router ID.
- The second line is the link-local next hop. It is marked `(used)` because that's the one `r1` installs in its FIB.

`h1` reaches `2001:db8:2::10` with `0% packet loss`.
<!-- /only -->

### What happened

`r1` and `r2` opened TCP port 179 over IPv6 (`2001:db8:0:1::` ↔ `2001:db8:0:1::1`). Both `OPEN`s listed `(AFI=2, SAFI=1)`, so the session negotiated `MP_BGP` for IPv6 unicast. They then exchanged IPv6 prefixes inside `MP_REACH_NLRI` and left the legacy IPv4 `NLRI` and `NEXT_HOP` fields empty.

`r2` relayed `2001:db8:1::/64` to `r3` and `2001:db8:2::/64` to `r1`, so `h1` and `h2` now reach each other over native IPv6.

<!-- only: srl -->
The policies did the rest. Without Task 1's export and import policies, the session would still come up, but RFC 8212 would let no route through in either direction:
<!-- /only -->
<!-- only: frr -->
The route-maps did the rest. Without Task 1's inbound and outbound route-maps, the session would still come up, but RFC 8212 would let no route through in either direction:
<!-- /only -->

<!-- only: srl -->
```show
title: No policy, no IPv6 routes
text: Simulated. RFC 8212 applies to every address family, IPv6 included.
start:
  ports: {r1:e1-1: {text: "no v6 policy", tone: bad}}
simulate:
  - caption: Before Task 1's policies, r2's IPv6 routes arrive at r1 but r1's import gate rejects them, and r1 sends nothing back.
    send: [{from: r2, to: r1, label: "MP_REACH 2001:db8:2::/64", color: "#2b8a3e"}]
  - caption: Attaching local-v6 (export) and remote-v6 (import) opens both gates for the IPv6 family. r1 advertises 2 prefixes and accepts 3 of the 5 it receives.
    ports: {r1:e1-1: {text: "local-v6 / remote-v6", tone: ok}}
    send: [{from: r1, to: r2, label: "MP_REACH 2001:db8:1::/64 +1", color: "#2b8a3e"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: No policy, no IPv6 routes
text: Simulated. RFC 8212 applies to every address family, IPv6 included.
start:
  ports: {r1:eth1: {text: "no v6 policy", tone: bad}}
simulate:
  - caption: Without route-maps on the session, r2's IPv6 routes arrive at r1 but RFC 8212 keeps them out of its table, and r1 sends nothing back.
    send: [{from: r2, to: r1, label: "MP_REACH 2001:db8:2::/64", color: "#2b8a3e"}]
  - caption: Task 1's export-ebgp (matching local-v6) and import-ebgp (matching remote-v6) open both gates for the IPv6 family. r1 advertises 2 prefixes and accepts 3.
    ports: {r1:eth1: {text: "route-maps in/out", tone: ok}}
    send: [{from: r1, to: r2, label: "MP_REACH 2001:db8:1::/64 +1", color: "#2b8a3e"}]
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: FRR's default ipv4-unicast</summary>

<!-- only: srl -->
By default, FRR activates `ipv4 unicast` for every BGP neighbor automatically. Best practice in MP-BGP FRR configs is `no bgp default ipv4-unicast`, which makes you activate each AFI/SAFI explicitly. That matches SR Linux's model of an explicit `admin-state enable` per AFI/SAFI.
<!-- /only -->
<!-- only: frr -->
By default, FRR activates `ipv4 unicast` for every BGP neighbor automatically, even one with an IPv6 address. Without the `no` form, `r1` would also offer IPv4 unicast to `r2` on this session. Best practice in MP-BGP FRR configs is `no bgp default ipv4-unicast`, which makes you activate each AFI/SAFI explicitly. The SR Linux version of this lab does the same with `admin-state enable` per AFI/SAFI.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: how a family gets turned on, and what happens when it doesn't</summary>

Each side lists the families it wants in its `OPEN`, one Multiprotocol capability per family. The capability value is 4 bytes: AFI (2 bytes), a reserved byte, SAFI (1 byte). IPv6 unicast is `00 02 00 01`. A family is used on the session only if **both** `OPEN` messages list it (RFC 4760 §8).

If they don't match, the family cannot be used on that session (RFC 5492 §3). A speaker may also choose to end the session, but that is its own decision; otherwise the session still reaches `Established` and carries the families in common.

That gives three ways an IPv6 session can be up and still useless, and each looks different:

| Symptom in `show` | Cause |
| --- | --- |
| Session `Established`, IPv6 family missing from the neighbor's negotiated families | One side never activated IPv6 unicast for this neighbor |
| Family negotiated, routes received, none accepted | Import policy missing for that family: with no policy, an eBGP route is rejected (RFC 8212) |
| Routes accepted but not best, or not in the FIB | Next hop unreachable, for example a link-local next hop on the wrong interface |

Capabilities travel in the `OPEN` message (RFC 5492). So in standard BGP, adding a family to a running session means a new session, and every family on it goes down briefly. (FRR's optional `neighbor PEER capability dynamic` can change some capabilities, such as graceful-restart timers and additional paths (`ADD-PATH`), without a reset; the FRR documentation doesn't list address families among them.) Plan family changes accordingly.

**Why the transport doesn't matter.** The TCP connection only carries BGP messages. A session over IPv4 addresses can carry IPv6 routes, and the other way round. The session's address family decides only where the TCP packets go.

What does matter is the next hop. Over an IPv4 session, an IPv6 route still needs an IPv6 next hop that the receiver can reach. Two common designs are one session per family, or one IPv6 session that also carries IPv4 routes with IPv6 next hops (RFC 8950).

</details>

```quiz
question: "Where does `r1` put the next hop for `2001:db8:1::/64` in its UPDATE?"
choices:
  - text: "In the classic NEXT_HOP attribute"
    why: "NEXT_HOP is fixed at 4 bytes, too small for an IPv6 address. It stays empty for IPv6 routes."
  - text: "Inside MP_REACH_NLRI, together with the AFI, SAFI and the prefixes"
    correct: true
    why: "RFC 4760 carries each family's next hop and prefixes in MP_REACH_NLRI, with a next-hop length field so IPv6 fits."
  - text: "In the OPEN message's capabilities"
    why: "OPEN only says which families the session can carry. Routes and their next hops go in UPDATEs."
```

```quiz
question: "All three routers run IPv6 only on their links. Why do they still have router IDs like `10.255.0.1`?"
choices:
  - text: "OPEN's BGP Identifier is a 32-bit number, required whatever families the session carries"
    correct: true
    why: "RFC 6286 makes it a 32-bit value that only has to be unique in the AS. It's written like an IPv4 address but needn't be one."
  - text: "The session secretly runs over IPv4"
    why: "The TCP session runs between the IPv6 link addresses `2001:db8:0:1::` and `2001:db8:0:1::1`."
  - text: "IPv6 routes need an IPv4 next hop"
    why: "They carry an IPv6 next hop inside MP_REACH_NLRI. The router ID isn't a next hop."
```

<!-- only: srl -->
```quiz
question: "Why does `r1` need an export and import policy for the IPv6 family too?"
choices:
  - text: "RFC 8212's default-deny applies to every eBGP session and family, not just IPv4"
    correct: true
    why: "Without them SR Linux accepts and advertises nothing on `ebgp-v6`, whatever the session's address family."
  - text: "IPv6 sessions don't come up without a policy"
    why: "The session reaches Established without any policy; it just carries no routes."
  - text: "The IPv4 policies block IPv6 routes"
    why: "Policies are matched per prefix; the IPv4 prefix-sets simply don't match IPv6 prefixes, and RFC 8212 does the rest."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why does `r1` need inbound and outbound route-maps for the IPv6 family too?"
choices:
  - text: "RFC 8212's default-deny applies to every eBGP session and family, not just IPv4"
    correct: true
    why: "Without them FRR accepts and advertises nothing on the session (`(Policy)`), whatever its address family."
  - text: "IPv6 sessions don't come up without a policy"
    why: "The session reaches Established without any policy; it just carries no routes."
  - text: "The IPv4 policies block IPv6 routes"
    why: "Policies are matched per prefix; the IPv4 prefix-sets simply don't match IPv6 prefixes, and RFC 8212 does the rest."
```
<!-- /only -->

## Summary

- BGP-4 as first defined carries only IPv4: its next hop is 4 bytes, and its prefix fields hold only IPv4 prefixes.
- MP-BGP keeps the same session, state machine and best-path steps, and labels every route with an address family (AFI) and a sub-family (SAFI). IPv6 unicast is AFI 2, SAFI 1.
- Both peers must list a family in their Open messages before the session can carry it.
- MP_REACH_NLRI announces routes together with their next hop. MP_UNREACH_NLRI withdraws them and carries no next hop.
- Session and routes are separate: the TCP connection only carries messages, and the next hop inside the route is what must be reachable.
- A 32-bit router ID is still required on an IPv6-only router, and RFC 8212 still blocks eBGP routes that have no policy.
<!-- only: srl -->
- The two implementations fill the next hop differently: SR Linux sent only its global address, and FRR sent its global and its link-local address.
- You brought up the IPv6 session on r1. It received 5 prefixes, accepted 3 and sent 2, and h1 reached h2 over native IPv6.
<!-- /only -->
<!-- only: frr -->
- On a shared link FRR sends two next hops, its global and its link-local address, and forwards through the link-local one.
- You brought up the IPv6 session on r1. It accepted 3 prefixes and sent 2, and h1 reached h2 over native IPv6.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| MP-BGP | The BGP extension that carries routes of many address families over one session | The fix: one BGP, many address families |
| AFI | The number that names the network protocol: 1 is IPv4, 2 is IPv6 | The fix: one BGP, many address families |
| SAFI | The number that names the kind of route within the AFI: 1 is unicast | The fix: one BGP, many address families |
| NLRI | The prefixes a BGP message is about | The problem: BGP-4 only speaks IPv4 |
| Multiprotocol capability | The entry in the Open message that lists one family the router wants | The fix: one BGP, many address families |
| MP_REACH_NLRI | The attribute that announces routes of any family, with their next hop | The fix: one BGP, many address families |
| MP_UNREACH_NLRI | The attribute that withdraws routes of any family | The fix: one BGP, many address families |
| BGP Identifier (router ID) | A nonzero 32-bit number, unique within the AS, that every speaker sends in its Open message | Three rules carry over from IPv4 BGP |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-ipv6-mpbgp-mpbgp-ipv6
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-ipv6-mpbgp-mpbgp-ipv6-frr
```
<!-- /only -->

## Security lens

- The risk: operators harden their IPv4 BGP filters (prefix lists, max-prefix, and filters for bogons, the addresses that should never appear in Internet routing) and forget the IPv6 address family. That leaves IPv6 open to route leaks and hijacks.
<!-- only: srl -->
- Notice it: audit IPv6 peer prefix counts with `show network-instance default protocols bgp neighbor` on `r1` and `show bgp ipv6 unicast summary` on `r2`.
<!-- /only -->
<!-- only: frr -->
- Notice it: audit IPv6 peer prefix counts with `show bgp ipv6 unicast summary` on `r1` and `r2`.
<!-- /only -->
- Stop it: enforce RFC 8212 explicit import/export policies, IPv6 prefix-sets, max-prefix limits, and Resource Public Key Infrastructure (RPKI) validation on IPv6 unicast just as strictly as on IPv4.

## Further consideration

1. RFC 4760 defines `MP_REACH_NLRI` (14) and `MP_UNREACH_NLRI` (15) as optional **non-transitive** attributes. What would happen if a legacy BGP-4 router that did not understand IPv6 blindly forwarded `MP_REACH_NLRI` to a third peer?
2. BGP still requires a 32-bit router-id (RFC 6286), even on a router with zero IPv4 interfaces. In a large IPv6-only network, how would you hand out router-ids so they stay unique in each AS?

## Reference

<!-- only: srl -->
- [RFC 2545 §3](https://www.rfc-editor.org/rfc/rfc2545.html#section-3): IPv6 next hop length 16 (global) or 32 (global plus link-local); [§4](https://www.rfc-editor.org/rfc/rfc2545.html#section-4): IPv4 or IPv6 as the session's transport
<!-- /only -->
- [RFC 4760](https://www.rfc-editor.org/rfc/rfc4760.html): Multiprotocol Extensions for BGP-4, January 2007; [§1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1): the IPv4-specific pieces of BGP-4, and why the next hop travels with the reachable prefixes and apart from the withdrawn ones; [§11](https://www.rfc-editor.org/rfc/rfc4760.html#section-11): changes since RFC 2283 (Introduction)
- T. Bates, R. Chandra, D. Katz and Y. Rekhter, ["Multiprotocol Extensions for BGP-4"](https://www.rfc-editor.org/rfc/rfc2283.html), RFC 2283, February 1998: BGP-4 carried only IPv4; IPv6 among the examples; optional non-transitive attributes that non-supporting speakers ignore and don't pass on; SAFI unicast, multicast, both (Introduction); [RFC 2858](https://www.rfc-editor.org/rfc/rfc2858.html), June 2000, the edition between it and RFC 4760 (Introduction)
<!-- only: frr -->
- [RFC 2545 §4](https://www.rfc-editor.org/rfc/rfc2545.html#section-4): IPv4 or IPv6 as the transport of a session that carries IPv6 routes; [§1](https://www.rfc-editor.org/rfc/rfc2545.html#section-1): BGP-4 procedures apply unless stated otherwise
<!-- /only -->
- [RFC 4364 §4.1 and §4.3.4](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1): the VPN-IPv4 address family, carried with AFI 1 and SAFI 128 (Introduction, Concepts)
- [RFC 6286](https://www.rfc-editor.org/rfc/rfc6286.html): Autonomous-System-Wide Unique BGP Identifier for BGP-4: a 4-byte, nonzero number unique within the AS, for networks such as IPv6-only ones ([§1](https://www.rfc-editor.org/rfc/rfc6286.html#section-1))
<!-- only: srl -->
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `afi-safi ipv6-unicast`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `no bgp default ipv4-unicast`
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#address-families): address families and `no bgp default ipv4-unicast`
<!-- /only -->
- [RFC 4760 §8](https://www.rfc-editor.org/rfc/rfc4760.html#section-8): Multiprotocol capability
- [RFC 5492](https://www.rfc-editor.org/rfc/rfc5492.html): Capabilities Advertisement with BGP-4; [§3](https://www.rfc-editor.org/rfc/rfc5492.html#section-3): a capability is usable only if both peers advertise it, and ending the session is the speaker's own choice
- [RFC 7432 §7](https://www.rfc-editor.org/rfc/rfc7432.html#section-7): EVPN routes use AFI 25 and SAFI 70 (Introduction, Concepts)
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): eBGP default reject without policy
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950.html): IPv4 routes with IPv6 next hops
<!-- only: srl -->
- [FRR BGP documentation, `neighbor PEER capability dynamic`](https://docs.frrouting.org/en/latest/bgp.html): changes some capabilities without a session reset
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `no bgp default ipv4-unicast`, and `neighbor PEER capability dynamic`, which changes some capabilities without a session reset
<!-- /only -->
