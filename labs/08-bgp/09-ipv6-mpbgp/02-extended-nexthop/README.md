# RFC 2545 IPv6 next hops and RFC 8950 Extended Next Hop

## Scenario

Native Internet Protocol version 6 (IPv6) Multiprotocol Border Gateway Protocol (MP-BGP) is now up across `r1–r2–r3`, so `h1` can ping `h2` over IPv6. However, `h1` (`192.168.1.10`) and `h2` (`192.168.2.10`) also speak Internet Protocol version 4 (IPv4), while the transit core has **zero IPv4 addresses**. In this lab you compare Request for Comments (RFC) 2545 IPv6 next-hop encoding across FRRouting (FRR) and Nokia SR Linux, then enable RFC 8950 Extended Next Hop on `r1–r2`.

| Node | Platform | Role / AS | Transit link (`r1–r2`) | Edge IPv4 Local Area Network (LAN) |
|---|---|---|---|---|
| `r1` | SR Linux | Edge, Autonomous System (AS) 65001 | `e1-1` `2001:db8:0:1::/127` | `e1-2` `192.168.1.1/24` → `h1` |
| `r2` | FRR | Transit, AS 65002 | `eth1` `2001:db8:0:1::1/127` | — |

## Concepts for this lab

With native IPv6 unicast MP-BGP (`AFI=2, SAFI=1`) running across `r1–r2–r3` (`bgp-ipv6-mpbgp-mpbgp-ipv6`), this lab introduces two next-hop mechanisms: **RFC 2545 dual IPv6 next hops** and **RFC 8950 Extended Next Hop Encoding** (see `bgp-reading-mpbgp-and-convergence`).

**RFC 2545 §3 dual IPv6 next hops.** In IPv6, routers normally use link-local addresses (`fe80::...`) as on-link next hops for IPv6 Neighbor Discovery (ND) and Internet Control Message Protocol version 6 (ICMPv6) Redirects. On a shared-subnet External BGP (eBGP) link, RFC 2545 §3 therefore allows `MP_REACH_NLRI` to encode either a 16-byte global unicast address (`Next Hop Len = 16`) or a **32-byte** pair (`Next Hop Len = 32`: 16-byte global address **plus** 16-byte link-local address). Compare both implementations on `r2`: FRR `r3` advertises the 32-byte pair and FRR installs `fe80::... (used)` in its Forwarding Information Base (FIB), whereas in this lab SR Linux `r1` sent only the 16-byte global address (`2001:db8:0:1::`) to its globally addressed peer.

**RFC 8950 Extended Next Hop Encoding (obsoleting RFC 5549).** Running dual-stack transit links forces operators to allocate, configure, and secure both IPv4 and IPv6 subnets on every core link. RFC 8950 eliminates IPv4 transit addressing completely so one IPv6 BGP session carries **both** IPv6 and IPv4 prefixes:

1. **Negotiate Capability Code `5` (`EXT_NH_ENCODING`):** During `OPEN`, `r1` and `r2` advertise a tuple mapping IPv4 Network Layer Reachability Information (NLRI) (`AFI=1, SAFI=1`) → IPv6 Next Hop (`AFI=2`).
2. **Advertise IPv4 NLRI inside `MP_REACH_NLRI`:** Instead of using the legacy 4-byte `NEXT_HOP`, `r1` sends `192.168.1.0/24` inside `MP_REACH_NLRI (AFI=1, SAFI=1)` with IPv6 next hop `2001:db8:0:1::`.
3. **Forward unencapsulated IPv4:** On the wire, data packets carry **zero tunnel headers** — they remain plain Ethernet (`0x0800`) + IPv4. The router simply uses IPv6 ND instead of Address Resolution Protocol (ARP) to resolve the peer's Media Access Control (MAC) address.

Note two SR Linux details: an IPv6-only subinterface drops incoming IPv4 packets unless you enable `ipv4 unnumbered` (borrowing `system0.0`), and SR Linux configures `advertise-ipv6-next-hops` and `receive-ipv6-next-hops` separately (while FRR enables both with `capability extended-nexthop`). Remember also that enabling a new address family or capability requires a fresh `OPEN` exchange, so committing RFC 8950 on `r1–r2` resets the existing IPv6 Transmission Control Protocol (TCP) session briefly to negotiate both Capability `1` (`AFI=1, SAFI=1`) and Capability `5` (`EXT_NH_ENCODING`).

In `show` output, confirm `EXT_NH_ENCODING` in `r1`'s `received-capabilities` and `192.168.1.0/24` with Next Hop `2001:db8:0:1::` in `r2`'s `show bgp ipv4 unicast` — proving IPv4 reachability now rides over an IPv6 next hop with zero IPv4 transit addressing. Remember the operational trade-off: carrying both address families on one TCP session creates fate sharing, so a single session reset drops both IPv4 and IPv6 together.

## Before you start

- `bgp-ipv6-mpbgp-mpbgp-ipv6`: Border Gateway Protocol (BGP) MP-BGP (`AFI 2 / SAFI 1`) and IPv6 unicast.

## RFC 2545 dual next hops and RFC 8950 Extended Next Hop

First, inspect both `2001:db8:2::/64` (from FRR `r3`) and `2001:db8:1::/64` (from SR Linux `r1`) on `r2`:

```on:r2
show bgp ipv6 unicast 2001:db8:2::/64
show bgp ipv6 unicast 2001:db8:1::/64
```

`r3` sent **two** IPv6 next hops (`2001:db8:0:2::1` plus link-local `fe80::... (used)`), while `r1` sent only `2001:db8:0:1::`. **RFC 2545 §3** allows a 32-byte Next Hop on shared-subnet External Border Gateway Protocol (eBGP) links (16-byte global + 16-byte link-local) for IPv6 Neighbor Discovery (ND). FRR sends both and installs the link-local address in its Forwarding Information Base (FIB); SR Linux `r1` sent only the 16-byte global address here.

Here is the difference between the two kinds of next hop you just saw:

```show
title: One next hop or two
text: Simulated. What r3 (FRR) and r1 (SR Linux) put in MP_REACH_NLRI for their IPv6 LANs.
tables:
  "r2: IPv6 next hops received":
    columns: [prefix, global, link-local, installed]
    rows: []
simulate:
  - caption: "r3 sends 2001:db8:2::/64 with a 32-byte next hop, its global 2001:db8:0:2::1 and its fe80:: link-local address. RFC 2545 allows both on a shared link."
    send: [{from: r3, to: r2, label: "NH global + fe80::", color: "#2b8a3e"}]
    tables: {"r2: IPv6 next hops received": {set: [["2001:db8:2::/64", "2001:db8:0:2::1", "fe80::…", "link-local"]]}}
  - caption: r1 sends 2001:db8:1::/64 with only its 16-byte global address, 2001:db8:0:1::. Either way r2 resolves the next hop's MAC with Neighbor Discovery.
    send: [{from: r1, to: r2, label: "NH 2001:db8:0:1::", color: "#2b8a3e"}]
    tables: {"r2: IPv6 next hops received": {set: [["2001:db8:1::/64", "2001:db8:0:1::", "-", "global"]]}}
```

Now for IPv4 across an IPv6-only link: **RFC 8950** (*Advertising IPv4 Network Layer Reachability Information (NLRI) with an IPv6 Next Hop*, obsoleting RFC 5549) lets a router advertise an IPv4 prefix (`192.168.1.0/24`) with an **IPv6 next hop** (`2001:db8:0:1::`) over the existing IPv6 BGP session:

```mermaid
flowchart TD
  PKT["IPv4 packet to 192.168.2.10"] --> FIB["IPv4 FIB lookup:<br/>via inet6 2001:db8:0:1::1"]
  FIB --> ND["IPv6 ND resolves<br/>next hop → Ethernet MAC"]
  ND --> WIRE["Plain Ethernet (0x0800) + IPv4<br/>(zero tunnel overhead)"]
```

Think of an envelope addressed in English (`192.168.2.10`) while the routing slip telling the driver which truck to load it onto is written in another language (`2001:db8:0:1::1`). The router resolves the neighbor's Ethernet Media Access Control (MAC) address via IPv6 ND instead of Address Resolution Protocol (ARP), then sends an ordinary **unencapsulated IPv4 packet**.

One SR Linux detail on `r1`: SR Linux drops **incoming** IPv4 packets on an unaddressed IPv6-only subinterface unless you enable `ipv4 unnumbered` (borrowing `system0.0`) on `ethernet-1/1.0`.

```show
title: Extended Next Hop on r1–r2
text: Simulated. The capability, the route and a packet once Task 1 is in place.
tables:
  "r2: IPv4 routes":
    columns: [prefix, next hop]
    rows: []
simulate:
  - caption: r1 and r2 reset their IPv6 session and both list capability 5, Extended Next Hop Encoding, for IPv4 unicast with an IPv6 next hop.
    send:
      - {from: r1, to: r2, label: "OPEN cap 5", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "OPEN cap 5", color: "#1c7ed6"}
  - caption: r1 advertises the IPv4 LAN 192.168.1.0/24 inside MP_REACH_NLRI for AFI 1, with its IPv6 link address as next hop.
    send: [{from: r1, to: r2, label: "192.168.1.0/24 NH v6", color: "#2b8a3e"}]
    tables: {"r2: IPv4 routes": {set: [["192.168.1.0/24", "2001:db8:0:1::"]]}}
  - caption: An IPv4 packet for 192.168.1.10 arrives at r2. r2 finds r1's MAC with IPv6 Neighbor Discovery and sends a plain IPv4 frame. ipv4 unnumbered lets r1 accept IPv4 on its IPv6-only interface.
    ports: {r1:e1-1: {text: ipv4 unnumbered, tone: ok}}
    send: [{path: [r2, r1, h1], label: "IPv4 dst 192.168.1.10", color: "#e8590c"}]
```

**Predict:** Once RFC 8950 is enabled on `r1–r2`, what will `r2`'s `show bgp ipv4 unicast` display in the **Next Hop** column for `192.168.1.0/24`?

**Task 1.** On `r1` (SR Linux), enable `ipv4 unnumbered` on `ethernet-1/1.0`, add `local-v4` (`192.168.1.0/24`) and `remote-v4` (`192.168.2.0/24`) to the BGP policies, and enable `ipv4-unicast` with `advertise-ipv6-next-hops true` and `receive-ipv6-next-hops true`. On `r2` (FRR), enable `capability extended-nexthop` and activate `ipv4 unicast` toward `r1`:

```on:r1
enter candidate
set / interface ethernet-1/1 subinterface 0 ipv4 unnumbered admin-state enable
set / interface ethernet-1/1 subinterface 0 ipv4 unnumbered interface system0.0
set / routing-policy prefix-set local-v4 prefix 192.168.1.0/24 mask-length-range exact
set / routing-policy prefix-set remote-v4 prefix 192.168.2.0/24 mask-length-range exact
set / routing-policy policy export-ebgp statement 20 match prefix prefix-set local-v4
set / routing-policy policy export-ebgp statement 20 action policy-result accept
set / routing-policy policy import-ebgp statement 20 match prefix prefix-set remote-v4
set / routing-policy policy import-ebgp statement 20 action policy-result accept
set / network-instance default protocols bgp afi-safi ipv4-unicast admin-state enable
set / network-instance default protocols bgp group ebgp-v6 afi-safi ipv4-unicast admin-state enable
set / network-instance default protocols bgp group ebgp-v6 afi-safi ipv4-unicast ipv4-unicast advertise-ipv6-next-hops true
set / network-instance default protocols bgp group ebgp-v6 afi-safi ipv4-unicast ipv4-unicast receive-ipv6-next-hops true
commit now
```

```on:r2
configure terminal
router bgp 65002
 neighbor 2001:db8:0:1:: capability extended-nexthop
 address-family ipv4 unicast
  neighbor 2001:db8:0:1:: activate
  neighbor 2001:db8:0:1:: route-map ALL in
  neighbor 2001:db8:0:1:: route-map ALL out
 exit-address-family
exit
end
```

Inspect the negotiated capabilities on `r1` and the IPv4 BGP table on `r2`:

```on:r1
info from state network-instance default protocols bgp neighbor 2001:db8:0:1::1 received-capabilities
```

```on:r2
show bgp ipv4 unicast
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route table inet.0 protocol bgp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

`r1` lists `EXT_NH_ENCODING` under `received-capabilities`, and `r2` installs `192.168.1.0/24` with IPv6 next hop `2001:db8:0:1::`:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   2001:db8:0:1::                         0 65001 i
```

Step through the messages that produced that entry:

```show
title: RFC 8950 Extended Next Hop on r1–r2 (IPv4 NLRI with IPv6 Next Hop)
text: After Task 1, r1 and r2 negotiate Capability 5 (EXT_NH_ENCODING) and advertise 192.168.1.0/24 inside MP_REACH_NLRI with IPv6 next hop 2001:db8:0:1::.
tables:
  "r2: 192.168.1.0/24":
    columns: [next hop, status]
    rows: []
simulate:
  - caption: After the reset, r1's OPEN lists capability 5, Extended Next Hop Encoding, for AFI 1 (IPv4) and SAFI 1 (unicast) with an IPv6 next hop.
    send:
      - {from: r1, to: r2, label: "OPEN (Cap 5: EXT_NH_ENCODING)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", Capability: "5 (IPv4 uni, NH IPv6)"}, tag: [Capability]}
  - caption: r2's OPEN lists the same capability, so both sides may now carry IPv4 routes with IPv6 next hops on this one IPv6 session.
    send:
      - {from: r2, to: r1, label: "OPEN (Cap 5: EXT_NH_ENCODING)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65002", Capability: "5 (IPv4 uni, NH IPv6)"}, tag: [Capability]}
  - caption: r1 advertises its IPv4 LAN inside MP_REACH_NLRI for AFI 1, with one IPv6 next hop, its global link address 2001:db8:0:1::. r2 installs the IPv4 route with that IPv6 next hop and finds r1's MAC address with Neighbor Discovery.
    send:
      - {from: r1, to: r2, label: "MP_REACH 192.168.1.0/24 NH=2001:db8:0:1::", color: "#2b8a3e", pdu: {proto: BGP UPDATE, MP_REACH AFI: 1 (IPv4), MP_REACH NLRI: 192.168.1.0/24, MP_REACH NH: "2001:db8:0:1::"}, tag: [MP_REACH NLRI, MP_REACH NH]}
    tables: {"r2: 192.168.1.0/24": {set: [["2001:db8:0:1::", "used"]]}}
```

### What happened

`r1` and `r2` reset their single IPv6 Transmission Control Protocol (TCP) session to renegotiate `OPEN` with Capability 5 (`EXT_NH_ENCODING`) and `(AFI=1, SAFI=1)`. Both IPv6 and IPv4 unicast routes now ride over that one IPv6 BGP session, and `r1` advertised `192.168.1.0/24` with its IPv6 link address `2001:db8:0:1::`.

**The resets, measured.** We captured `r2`'s `eth1` while applying Task 1. The session went down twice. Committing on `r1` made `r1` send a `NOTIFICATION`, Cease, subcode 6 "Other Configuration Change" (RFC 4486 §3), and open again with a 63-byte `OPEN` that now listed IPv4 unicast and capability 5. `r2`, not yet configured, answered with its old 99-byte `OPEN`; when `r2`'s own configuration landed a moment later, `r2` sent the same Cease subcode 6 and reopened with a 133-byte `OPEN` carrying IPv4 unicast and capability 5 too. In both `OPEN` messages capability 5 has length 6 and one tuple, `00 01 00 01 00 02`: IPv4 (Address Family Identifier, AFI, 1), unicast (Subsequent Address Family Identifier, SAFI, 1), next hop IPv6 (AFI 2). `r1`'s `received-capabilities` afterwards reads `ROUTE_REFRESH`, `EXT_NH_ENCODING`, `4-OCTET_ASN`, `MP_BGP`, `GRACEFUL_RESTART`, `ADD_PATH`.

**r1's `UPDATE`.** Five seconds after the reopen, `r1` sent its IPv4 route, a 65-byte `UPDATE` with no NEXT_HOP attribute and nothing in the classic NLRI field; everything sits in `MP_REACH_NLRI`:

```figure
type: header
title: "MP_REACH_NLRI in r1's UPDATE, as captured on r2's eth1"
note: "Layout from RFC 4760 §3 and RFC 8950 §3."
fields:
  - {name: Address Family Identifier, short: AFI, bits: 16, value: "1 (IPv4)", highlight: true, about: "The family of the routes, not of the next hop"}
  - {name: Subsequent AFI, short: SAFI, bits: 8, value: "1 (unicast)"}
  - {name: Length of Next Hop, short: NH Len, bits: 8, value: 16, highlight: true, about: "16 means one IPv6 global address; 32 would add a link-local"}
  - {name: Next Hop, bits: 128, value: "2001:db8:0:1::", highlight: true, about: "r1's own address on the link"}
  - {name: Reserved, bits: 8, value: 0}
  - {name: NLRI, bits: 32, value: "/24 192.168.1", about: "One length byte, then 3 prefix bytes"}
```

The attribute is 25 bytes long: 2 + 1 + 1 + 16 + 1 + 4. `r2` then advertised `192.168.1.0/24` back to `r1` (AS path `65002 65001`), and FRR used the other form: next-hop length 32, its global `2001:db8:0:1::1` followed by its link-local `fe80::a8c1:abff:fe66:83db`. RFC 8950 §3 allows both lengths. `r1` doesn't install that copy: its import policy accepts only `192.168.2.0/24`, and the AS path holds its own AS.

**r2's forwarding.** In the Linux kernel on `r2` the route reads `192.168.1.0/24 nhid 23 via inet6 2001:db8:0:1:: dev eth1 proto bgp metric 20`: an IPv4 route whose gateway is an IPv6 address. A ping from `r2` to `192.168.1.10`, captured on `eth1` after flushing `r2`'s neighbor table, shows the whole mechanism in three frames: a Neighbor Solicitation for `2001:db8:0:1::`, `r1`'s Neighbor Advertisement with MAC `1a:2b:02:ff:00:01`, then the echo request in an ordinary Ethernet frame, EtherType `0x0800`, destination MAC `1a:2b:02:ff:00:01`, source address `10.255.0.2`. No ARP at all. (That echo gets no reply, because nothing in this step advertises `r2`'s loopback `10.255.0.2` to `r1`; `h1`'s IPv4 traffic only gets a full path once IPv4 is carried end to end.) On `r1`, `show interface ethernet-1/1.0 detail` shows what makes the packet acceptable: `IPv4 addr: 10.255.0.1 (unnumbered, using system0.0)`.

**A side effect of FRR's Extended Next Hop.** The same capture shows `r2` sending ICMPv6 Router Advertisements on `eth1`, and `show interface eth1` on `r2` reports `ND router advertisements are sent every 10 seconds`. FRR does this on purpose: for a peer with the Extended Next Hop capability, `bgpd` asks zebra to start Router Advertisements on the interfaces toward it (`bgp_zebra_initiate_radv()` in `bgp_zebra.c`, interval `BGP_UNNUM_DEFAULT_RA_INTERVAL`, 10 seconds), which is how BGP unnumbered peers learn each other's link-local addresses. `no bgp ipv6-auto-ra` turns it off (`bgp_vty.c`).

```show
title: The BGP session on r1–r2
text: Live. Keep this card active while you apply Task 1; the Cease NOTIFICATIONs, the new OPENs with capability 5 and the MP_REACH_NLRI updates cross here.
live:
  link: r2:eth1
  filter: tcp port 179
  label: BGP
  color: "#1c7ed6"
```

<details class="deeper"><summary>Going deeper: RFC 8950 Capability Code 5 and vendor differences</summary>

In `OPEN`, peers advertise Extended Next Hop Encoding (Capability Code `5`) mapping `(NLRI AFI=1, SAFI=1)` → `(Next Hop AFI=2)`. Once negotiated, IPv4 prefixes travel inside `MP_REACH_NLRI (AFI=1, SAFI=1)` with a 16- or 32-octet IPv6 next hop.

SR Linux 25.10 reports Capability 5 as `EXT_NH_ENCODING` and separates `advertise-ipv6-next-hops` from `receive-ipv6-next-hops`, while FRR 10.4 enables both directions with `neighbor <peer> capability extended-nexthop`.

</details>

<details class="deeper"><summary>Going deeper: next-hop bytes, link-local choice and the capability layout</summary>

**Which next hop goes in `MP_REACH_NLRI` (RFC 2545 §3).** The Length of Next Hop byte tells the receiver which form it got:

| Length | Contents | When |
| --- | --- | --- |
| 16 | Global address | Always allowed |
| 32 | Global address, then link-local address | Only when the next hop is on the link shared with the peer |

RFC 2545 §3 allows the link-local address only when the speaker shares a subnet with both the next hop and the peer; in all other cases, including most iBGP advertisements, only the global address is sent.

**Which one gets installed.** When both are present, FRR keeps both in its BGP table and installs the link-local one by default; `set ipv6 next-hop prefer-global` in a route-map makes it install the global one instead (FRR BGP documentation).

**The Extended Next Hop capability (RFC 8950 §4).** Its value is a list of 6-byte tuples: NLRI Address Family Identifier (AFI, 2 bytes), NLRI Subsequent Address Family Identifier (SAFI, 2 bytes), Next Hop AFI (2 bytes). IPv4 unicast with an IPv6 next hop is `00 01 00 01 00 02`. A speaker must check the peer's capability before it sends an IPv6 next hop for that family (RFC 8950 §4). SR Linux exposes sending and accepting as two separate settings.

</details>

```quiz
question: "After Task 1, `r2` lists `192.168.1.0/24` with next hop `2001:db8:0:1::`. How does `r2` forward an IPv4 packet to that prefix?"
choices:
  - text: "It wraps the IPv4 packet in an IPv6 header addressed to `2001:db8:0:1::`"
    why: "There's no tunnel. The IPv6 next hop only tells `r2` which neighbor to hand the packet to."
  - text: "It resolves `2001:db8:0:1::` to a MAC with Neighbor Discovery and sends a plain IPv4 frame"
    correct: true
    why: "EtherType 0x0800, IPv4 header untouched. IPv6 just replaces ARP as the way to find the neighbor's MAC."
  - text: "It can't: it needs an IPv4 address on the link"
    why: "That's the point of RFC 8950: no IPv4 subnet is needed on the link."
```

```quiz
question: "Why did `r1` need `ipv4 unnumbered` on `ethernet-1/1.0`?"
choices:
  - text: "SR Linux drops incoming IPv4 packets on a subinterface with no IPv4 address unless unnumbered is enabled"
    correct: true
    why: "Unnumbered borrows `system0.0`'s IPv4 address, so the subinterface accepts IPv4 without a subnet of its own."
  - text: "BGP can't negotiate capability 5 without it"
    why: "The capability is negotiated in OPEN over the IPv6 session. Unnumbered is about accepting IPv4 data packets."
  - text: "To give the link an IPv4 next hop for BGP"
    why: "The next hop stays IPv6 (`2001:db8:0:1::`). Unnumbered doesn't change what BGP advertises."
```

```quiz
question: "`r3` (FRR) sent two IPv6 next hops but `r1` (SR Linux) sent one. Which is right?"
choices:
  - text: "Both: RFC 2545 allows a global address alone, or a global plus a link-local on a shared link"
    correct: true
    why: "The receiver resolves whichever it uses with Neighbor Discovery. FRR prefers to install the link-local."
  - text: "Only FRR: every IPv6 next hop must include a link-local"
    why: "The link-local is optional; a 16-byte global next hop is valid on its own."
  - text: "Only SR Linux: 32-byte next hops are not allowed"
    why: "RFC 2545 §3 defines the 32-byte form for exactly this case."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ipv6-mpbgp-extended-nexthop
```

## Security lens

- Carrying both IPv4 and IPv6 over one BGP session creates fate sharing: a single session reset, max-prefix trip, or TCP attack knocks down both address families at once.
- Because IPv4 forwarding now relies on IPv6 ND to resolve next-hop MAC addresses, an on-link IPv6 ND spoofing attack can hijack IPv4 transit traffic too.
- FRR starts sending Router Advertisements toward an Extended Next Hop peer (measured on `r2`'s `eth1`); on a link where hosts could listen, that is a router announcing itself. `no bgp ipv6-auto-ra` stops it where it isn't wanted.
- Notice it: inspect IPv4-over-IPv6 capabilities with `info from state network-instance default protocols bgp neighbor 2001:db8:0:1::1 received-capabilities`.
- Stop it: apply per-AFI max-prefix limits, harden the single TCP session (`inet-session-hardening`), and secure transit links against Layer 2 ND spoofing.

## Further consideration

1. Why does RFC 8950 need **no** IPv4-in-IPv6 encapsulation on the wire? What header actually sits on the Ethernet frame when `r1` forwards an IPv4 packet to `r2`?
2. Why do data center fabrics overwhelmingly prefer single-session RFC 8950 while Internet Exchange Points (IXPs) often keep separate IPv4 and IPv6 BGP sessions?

## Reference

- [RFC 2545 §3](https://www.rfc-editor.org/rfc/rfc2545#section-3): Use of BGP-4 Multiprotocol Extensions for IPv6 Inter-Domain Routing
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950): Advertising IPv4 NLRI with an IPv6 Next Hop
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `advertise-ipv6-next-hops`, `receive-ipv6-next-hops`, `ipv4 unnumbered`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `capability extended-nexthop`
- [RFC 2545 §3](https://www.rfc-editor.org/rfc/rfc2545#section-3): IPv6 global and link-local next hops
- [RFC 8950 §3, §4](https://www.rfc-editor.org/rfc/rfc8950#section-3): IPv4 NLRI with a 16- or 32-byte IPv6 next hop; the Extended Next Hop capability
- [RFC 4760 §3](https://www.rfc-editor.org/rfc/rfc4760#section-3): MP_REACH_NLRI layout (the figure)
- [RFC 4486 §3](https://www.rfc-editor.org/rfc/rfc4486#section-3): Cease subcode 6, Other Configuration Change
- [FRR 10.4 source, bgpd/bgp_zebra.c and bgpd.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_zebra.c): `bgp_zebra_initiate_radv()` starts Router Advertisements for Extended Next Hop peers, `BGP_UNNUM_DEFAULT_RA_INTERVAL` 10; `bgp_vty.c`: `[no] bgp ipv6-auto-ra`
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): BGP capture on `r2` `eth1` during Task 1, `received-capabilities` on `r1`, `ip route` and a ping capture on `r2`, `show interface eth1` on `r2`, `show interface ethernet-1/1.0 detail` on `r1`
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html) and [FRR route-map documentation, `set ipv6 next-hop prefer-global`](https://docs.frrouting.org/en/latest/routemap.html): link-local installed by default, route-map override
