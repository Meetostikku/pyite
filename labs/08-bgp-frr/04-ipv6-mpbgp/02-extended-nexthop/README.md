# RFC 2545 IPv6 next hops and RFC 8950 Extended Next Hop

## Scenario

Native Internet Protocol version 6 (IPv6) Multiprotocol Border Gateway Protocol (MP-BGP) is now up across `r1–r2–r3`, so `h1` can ping `h2` over IPv6. However, `h1` (`192.168.1.10`) and `h2` (`192.168.2.10`) also speak Internet Protocol version 4 (IPv4), while the transit core has **zero IPv4 addresses**. In this lab you read Request for Comments (RFC) 2545 IPv6 next-hop encoding on the FRRouting (FRR) routers, then enable RFC 8950 Extended Next Hop on `r1–r2`.

| Node | Platform | Role / AS | Transit link (`r1–r2`) | Edge IPv4 Local Area Network (LAN) |
|---|---|---|---|---|
| `r1` | FRR | Edge, Autonomous System (AS) 65001 | `eth1` `2001:db8:0:1::/127` | `eth2` `192.168.1.1/24` → `h1` |
| `r2` | FRR | Transit, AS 65002 | `eth1` `2001:db8:0:1::1/127` | — |

## Concepts for this lab

With native IPv6 unicast MP-BGP (`AFI=2, SAFI=1`) running across `r1–r2–r3` (`bgp-ipv6-mpbgp-mpbgp-ipv6-frr`), this lab introduces two next-hop mechanisms: **RFC 2545 dual IPv6 next hops** and **RFC 8950 Extended Next Hop Encoding** (see `bgp-reading-mpbgp-and-convergence`).

**RFC 2545 §3 dual IPv6 next hops.** In IPv6, routers normally use link-local addresses (`fe80::...`) as on-link next hops for IPv6 Neighbor Discovery (ND) and Internet Control Message Protocol version 6 (ICMPv6) Redirects. On a shared-subnet External BGP (eBGP) link, RFC 2545 §3 therefore allows `MP_REACH_NLRI` to encode either a 16-byte global unicast address (`Next Hop Len = 16`) or a **32-byte** pair (`Next Hop Len = 32`: 16-byte global address **plus** 16-byte link-local address). FRR sends the 32-byte pair to an eBGP neighbor on a shared link and installs the link-local address, marked `fe80::... (used)`, in its Forwarding Information Base (FIB). Not every implementation does: in the Nokia SR Linux version of this lab, SR Linux sent only the 16-byte global address to its globally addressed peer, and a receiver then forwards via the global address instead.

**RFC 8950 Extended Next Hop Encoding (obsoleting RFC 5549).** Running dual-stack transit links forces operators to allocate, configure, and secure both IPv4 and IPv6 subnets on every core link. RFC 8950 eliminates IPv4 transit addressing completely so one IPv6 BGP session carries **both** IPv6 and IPv4 prefixes:

1. **Negotiate Capability Code `5` (`EXT_NH_ENCODING`):** During `OPEN`, `r1` and `r2` advertise a tuple mapping IPv4 Network Layer Reachability Information (NLRI) (`AFI=1, SAFI=1`) → IPv6 Next Hop (`AFI=2`).
2. **Advertise IPv4 NLRI inside `MP_REACH_NLRI`:** Instead of using the legacy 4-byte `NEXT_HOP`, `r1` sends `192.168.1.0/24` inside `MP_REACH_NLRI (AFI=1, SAFI=1)` with IPv6 next hop `2001:db8:0:1::`.
3. **Forward unencapsulated IPv4:** On the wire, data packets carry **zero tunnel headers** — they remain plain Ethernet (`0x0800`) + IPv4. The router simply uses IPv6 ND instead of Address Resolution Protocol (ARP) to resolve the peer's Media Access Control (MAC) address.

On FRR, one command, `neighbor X capability extended-nexthop`, both advertises and accepts Capability `5`, and the Linux kernel forwards IPv4 on an interface that has no IPv4 address without complaint (some routers, Nokia SR Linux among them, need IPv4 enabled on the interface first, as an unnumbered interface). Remember also that a new address family or capability is negotiated only in `OPEN`, so enabling RFC 8950 on `r1–r2` makes FRR reset the existing IPv6 Transmission Control Protocol (TCP) session briefly to negotiate both Capability `1` (`AFI=1, SAFI=1`) and Capability `5` (`EXT_NH_ENCODING`).

In `show` output, confirm `Extended nexthop: advertised and received` in `r1`'s `show bgp neighbors 2001:db8:0:1::1` and `192.168.1.0/24` with an IPv6 next hop in `r2`'s `show bgp ipv4 unicast` — proving IPv4 reachability now rides over an IPv6 next hop with zero IPv4 transit addressing. Remember the operational trade-off: carrying both address families on one TCP session creates fate sharing, so a single session reset drops both IPv4 and IPv6 together.

## Before you start

- `bgp-ipv6-mpbgp-mpbgp-ipv6-frr`: Border Gateway Protocol (BGP) MP-BGP (`AFI 2 / SAFI 1`) and IPv6 unicast.

## RFC 2545 dual next hops and RFC 8950 Extended Next Hop

First, inspect both `2001:db8:2::/64` (from `r3`) and `2001:db8:1::/64` (from `r1`) on `r2`:

```on:r2
show bgp ipv6 unicast 2001:db8:2::/64
show bgp ipv6 unicast 2001:db8:1::/64
```

```text
  65003
    2001:db8:0:2::1 from 2001:db8:0:2::1 (10.255.0.3)
    (fe80::a8c1:abff:fe2b:e79f) (used)
      Origin IGP, metric 0, valid, external, best (First path received)

  65001
    2001:db8:0:1:: from 2001:db8:0:1:: (10.255.0.1)
    (fe80::a8c1:abff:feab:649b) (used)
      Origin IGP, metric 0, valid, external, best (First path received)
```

Both `r3` and `r1` sent **two** IPv6 next hops: the global address of their link (`2001:db8:0:2::1`, `2001:db8:0:1::`) and their link-local address (`fe80::...`), which `r2` marks `(used)`. **RFC 2545 §3** allows this 32-byte Next Hop on shared-subnet External Border Gateway Protocol (eBGP) links (16-byte global + 16-byte link-local) for IPv6 Neighbor Discovery (ND). FRR sends both and installs the link-local address in its Forwarding Information Base (FIB). The global address is still useful: it names the peer in the output, and a router that receives the route over iBGP, where the link-local address would mean nothing, uses it.

Here is what each router put in its next hop field, and which address `r2` uses:

```show
title: A global and a link-local next hop
text: Simulated. What r3 and r1 put in MP_REACH_NLRI for their IPv6 LANs, and which address r2 uses.
tables:
  "r2: IPv6 next hops received":
    columns: [prefix, global, link-local, used]
    rows: []
simulate:
  - caption: "r3 sends 2001:db8:2::/64 with a 32-byte next hop, its global 2001:db8:0:2::1 and its fe80:: link-local address. RFC 2545 allows both on a shared link."
    send: [{from: r3, to: r2, label: "NH global + fe80::", color: "#2b8a3e"}]
    tables: {"r2: IPv6 next hops received": {set: [["2001:db8:2::/64", "2001:db8:0:2::1", "fe80::…", "link-local"]]}}
  - caption: r1, also FRR, does the same for 2001:db8:1::/64. r2 marks the link-local address (used) and resolves its MAC with Neighbor Discovery.
    send: [{from: r1, to: r2, label: "NH global + fe80::", color: "#2b8a3e"}]
    tables: {"r2: IPv6 next hops received": {set: [["2001:db8:1::/64", "2001:db8:0:1::", "fe80::…", "link-local"]]}}
```

Now for IPv4 across an IPv6-only link: **RFC 8950** (*Advertising IPv4 Network Layer Reachability Information (NLRI) with an IPv6 Next Hop*, obsoleting RFC 5549) lets a router advertise an IPv4 prefix (`192.168.1.0/24`) with an **IPv6 next hop** (`2001:db8:0:1::`) over the existing IPv6 BGP session:

```mermaid
flowchart TD
  PKT["IPv4 packet to 192.168.2.10"] --> FIB["IPv4 FIB lookup:<br/>via inet6 2001:db8:0:1::1"]
  FIB --> ND["IPv6 ND resolves<br/>next hop → Ethernet MAC"]
  ND --> WIRE["Plain Ethernet (0x0800) + IPv4<br/>(zero tunnel overhead)"]
```

Think of an envelope addressed in English (`192.168.2.10`) while the routing slip telling the driver which truck to load it onto is written in another language (`2001:db8:0:1::1`). The router resolves the neighbor's Ethernet Media Access Control (MAC) address via IPv6 ND instead of Address Resolution Protocol (ARP), then sends an ordinary **unencapsulated IPv4 packet**.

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
  - caption: r1 advertises the IPv4 LAN 192.168.1.0/24 inside MP_REACH_NLRI for AFI 1, with IPv6 next hops, its global link address and its link-local.
    send: [{from: r1, to: r2, label: "192.168.1.0/24 NH v6", color: "#2b8a3e"}]
    tables: {"r2: IPv4 routes": {set: [["192.168.1.0/24", "fe80::… (used)"]]}}
  - caption: An IPv4 packet for 192.168.1.10 arrives at r2. r2 finds r1's MAC with IPv6 Neighbor Discovery and sends a plain IPv4 frame, and the Linux kernel on r1 forwards it on to h1.
    send: [{path: [r2, r1, h1], label: "IPv4 dst 192.168.1.10", color: "#e8590c"}]
```

**Predict:** Once RFC 8950 is enabled on `r1–r2`, what will `r2`'s `show bgp ipv4 unicast` display in the **Next Hop** column for `192.168.1.0/24`?

**Task 1.** On `r1`, add `local-v4` (`192.168.1.0/24`) and `remote-v4` (`192.168.2.0/24`) as sequence `20` of the two route-maps, enable `capability extended-nexthop` toward `r2`, and activate the IPv4 unicast family with `r1`'s LAN in it. On `r2`, enable `capability extended-nexthop` and activate `ipv4 unicast` toward `r1`:

```on:r1
configure terminal
ip prefix-list local-v4 seq 10 permit 192.168.1.0/24
ip prefix-list remote-v4 seq 10 permit 192.168.2.0/24
route-map export-ebgp permit 20
 match ip address prefix-list local-v4
exit
route-map import-ebgp permit 20
 match ip address prefix-list remote-v4
exit
router bgp 65001
 neighbor 2001:db8:0:1::1 capability extended-nexthop
 address-family ipv4 unicast
  network 192.168.1.0/24
  neighbor 2001:db8:0:1::1 activate
  neighbor 2001:db8:0:1::1 route-map import-ebgp in
  neighbor 2001:db8:0:1::1 route-map export-ebgp out
 exit-address-family
end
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
show bgp neighbors 2001:db8:0:1::1
show bgp summary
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
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

In `r1`'s `Neighbor capabilities`, the extended next hop is now negotiated for IPv4 unicast, and `show bgp summary` shows a second block, `IPv4 Unicast Summary`, for the same `2001:db8:0:1::1` session:

```text
  Neighbor capabilities:
    4 Byte AS: advertised and received
    ...
    Extended nexthop: advertised and received
      Address families by peer:
                   IPv4 Unicast
```

`r2` installs `192.168.1.0/24` with an IPv6 next hop, `r1`'s link-local address:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   fe80::a8c1:abff:feab:649b
                                             0             0 65001 i
```

`show bgp ipv4 unicast 192.168.1.0/24` on `r2` lists both next hops, as for IPv6: the global `2001:db8:0:1::` first, then the link-local one marked `(used)`.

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
  - caption: r1 advertises its IPv4 LAN inside MP_REACH_NLRI for AFI 1, with two IPv6 next hops, its global link address and its link-local. r2 keeps both and uses the link-local one, which is what show bgp prints in the Next Hop column.
    send:
      - {from: r1, to: r2, label: "MP_REACH 192.168.1.0/24 NH=2001:db8:0:1::", color: "#2b8a3e", pdu: {proto: BGP UPDATE, MP_REACH AFI: 1 (IPv4), MP_REACH NLRI: 192.168.1.0/24, MP_REACH NH: "2001:db8:0:1::, fe80::…"}, tag: [MP_REACH NLRI, MP_REACH NH]}
    tables: {"r2: 192.168.1.0/24": {set: [["2001:db8:0:1::", "kept"], ["fe80::… (r1 link-local)", "used"]]}}
```

### What happened

`r1` and `r2` reset their single IPv6 Transmission Control Protocol (TCP) session to renegotiate `OPEN` with Capability 5 (`EXT_NH_ENCODING`) and `(AFI=1, SAFI=1)`. Both IPv6 and IPv4 unicast routes now ride over that one IPv6 BGP session, and `r1` advertised `192.168.1.0/24` with its IPv6 link addresses, global `2001:db8:0:1::` and link-local `fe80::...`.

<details class="deeper"><summary>Going deeper: RFC 8950 Capability Code 5 and vendor differences</summary>

In `OPEN`, peers advertise Extended Next Hop Encoding (Capability Code `5`) mapping `(NLRI AFI=1, SAFI=1)` → `(Next Hop AFI=2)`. Once negotiated, IPv4 prefixes travel inside `MP_REACH_NLRI (AFI=1, SAFI=1)` with a 16- or 32-octet IPv6 next hop.

FRR 10.4 enables both directions with `neighbor <peer> capability extended-nexthop` and reports the result as `Extended nexthop: advertised and received`, followed by the address families the peer agreed to carry that way. Nokia SR Linux 25.10 calls the same capability `EXT_NH_ENCODING` and splits it into `advertise-ipv6-next-hops` and `receive-ipv6-next-hops`. FRR also turns it on by itself for an *unnumbered* neighbor (`neighbor eth1 interface`), the usual data-center pattern, where there is no global address at all and the link-local address is the only next hop.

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
question: "After Task 1, `r2` lists `192.168.1.0/24` with an IPv6 next hop, `r1`'s link-local address. How does `r2` forward an IPv4 packet to that prefix?"
choices:
  - text: "It wraps the IPv4 packet in an IPv6 header addressed to `r1`"
    why: "There's no tunnel. The IPv6 next hop only tells `r2` which neighbor to hand the packet to."
  - text: "It resolves the IPv6 next hop to a MAC with Neighbor Discovery and sends a plain IPv4 frame"
    correct: true
    why: "EtherType 0x0800, IPv4 header untouched. IPv6 just replaces ARP as the way to find the neighbor's MAC."
  - text: "It can't: it needs an IPv4 address on the link"
    why: "That's the point of RFC 8950: no IPv4 subnet is needed on the link."
```

```quiz
question: "On FRR, what does `neighbor X capability extended-nexthop` do?"
choices:
  - text: "It advertises and accepts capability 5, so IPv4 routes on this IPv6 session may carry IPv6 next hops"
    correct: true
    why: "One command covers both directions on FRR. Both peers must offer it before either sends IPv4 routes with an IPv6 next hop."
  - text: "It adds an IPv4 address to the IPv6-only link"
    why: "The link stays IPv6-only. Only the way the next hop is written in BGP changes."
  - text: "It builds a tunnel between the two routers"
    why: "No tunnel is involved; packets are plain IPv4 frames sent to the neighbor's MAC address."
```


```quiz
question: "`r2` holds two IPv6 next hops for `2001:db8:2::/64`, a global and a link-local. Why does it mark the link-local `(used)`?"
choices:
  - text: "FRR prefers the link-local address of a directly connected peer for forwarding; the global one is kept for other uses"
    correct: true
    why: "RFC 2545 lets a speaker send both on a shared link. Either resolves to the same neighbor MAC address with Neighbor Discovery."
  - text: "The global address is unreachable"
    why: "It's on the directly connected `/127`, so it's reachable. FRR simply prefers the link-local."
  - text: "Link-local next hops are required for IPv6 routes"
    why: "A global next hop alone is valid too; RFC 2545 makes the link-local optional."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ipv6-mpbgp-extended-nexthop-frr
```

## Security lens

- Carrying both IPv4 and IPv6 over one BGP session creates fate sharing: a single session reset, max-prefix trip, or TCP attack knocks down both address families at once.
- Because IPv4 forwarding now relies on IPv6 ND to resolve next-hop MAC addresses, an on-link IPv6 ND spoofing attack can hijack IPv4 transit traffic too.
- Notice it: inspect IPv4-over-IPv6 capabilities with `show bgp neighbors 2001:db8:0:1::1` (the `Neighbor capabilities` block).
- Stop it: apply per-AFI max-prefix limits, harden the single TCP session (`inet-session-hardening`), and secure transit links against Layer 2 ND spoofing.

## Further consideration

1. Why does RFC 8950 need **no** IPv4-in-IPv6 encapsulation on the wire? What header actually sits on the Ethernet frame when `r1` forwards an IPv4 packet to `r2`?
2. Why do data center fabrics overwhelmingly prefer single-session RFC 8950 while Internet Exchange Points (IXPs) often keep separate IPv4 and IPv6 BGP sessions?

## Reference

- [RFC 2545 §3](https://www.rfc-editor.org/rfc/rfc2545#section-3): Use of BGP-4 Multiprotocol Extensions for IPv6 Inter-Domain Routing
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950): Advertising IPv4 NLRI with an IPv6 Next Hop
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `capability extended-nexthop`
- [RFC 2545 §3](https://www.rfc-editor.org/rfc/rfc2545#section-3): IPv6 global and link-local next hops
- [RFC 8950 §4](https://www.rfc-editor.org/rfc/rfc8950#section-4): Extended Next Hop capability
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html) and [FRR route-map documentation, `set ipv6 next-hop prefer-global`](https://docs.frrouting.org/en/latest/routemap.html): link-local installed by default, route-map override
