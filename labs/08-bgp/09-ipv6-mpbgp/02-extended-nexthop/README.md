# RFC 2545 IPv6 next hops and RFC 8950 Extended Next Hop

## Scenario

Native Internet Protocol version 6 (IPv6) Multiprotocol Border Gateway Protocol (MP-BGP) is now up across `r1–r2–r3`, so `h1` can ping `h2` over IPv6. However, `h1` (`192.168.1.10`) and `h2` (`192.168.2.10`) also speak Internet Protocol version 4 (IPv4), while the transit core has **zero IPv4 addresses**. In this lab you compare Request for Comments (RFC) 2545 IPv6 next-hop encoding across Free Range Routing (FRR) and Nokia SR Linux, then enable RFC 8950 Extended Next Hop on `r1–r2`.

| Node | Platform | Role / AS | Transit link (`r1–r2`) | Edge IPv4 Local Area Network (LAN) |
|---|---|---|---|---|
| `r1` | SR Linux | Edge, Autonomous System (AS) 65001 | `e1-1` `2001:db8:0:1::/127` | `e1-2` `192.168.1.1/24` → `h1` |
| `r2` | FRR | Transit, AS 65002 | `eth1` `2001:db8:0:1::1/127` | — |

## Concepts for this lab

With native IPv6 unicast MP-BGP (`AFI=2, SAFI=1`) running across `r1–r2–r3` (`bgp-ipv6-mpbgp-mpbgp-ipv6`), this lab introduces two next-hop mechanisms: **RFC 2545 dual IPv6 next hops** and **RFC 8950 Extended Next Hop Encoding** (see `bgp-reading-mpbgp-and-convergence`).

**RFC 2545 §3 dual IPv6 next hops.** In IPv6, routers normally use link-local addresses (`fe80::...`) as on-link next hops for IPv6 Neighbor Discovery (ND) and Internet Control Message Protocol version 6 (ICMPv6) Redirects. On a shared-subnet External BGP (eBGP) link, RFC 2545 §3 therefore allows `MP_REACH_NLRI` to encode either a 16-byte global unicast address (`Next Hop Len = 16`) or a **32-byte** pair (`Next Hop Len = 32`: 16-byte global address **plus** 16-byte link-local address). Compare both implementations on `r2`: FRR `r3` advertises the 32-byte pair and FRR installs `fe80::... (used)` in its Forwarding Information Base (FIB), whereas SR Linux `r1` sends only the 16-byte global address (`2001:db8:0:1::`) on globally addressed peers.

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

`r3` sent **two** IPv6 next hops (`2001:db8:0:2::1` plus link-local `fe80::... (used)`), while `r1` sent only `2001:db8:0:1::`. **RFC 2545 §3** allows a 32-byte Next Hop on shared-subnet External Border Gateway Protocol (eBGP) links (16-byte global + 16-byte link-local) for IPv6 Neighbor Discovery (ND). FRR sends both and installs the link-local address in its Forwarding Information Base (FIB); SR Linux sends only the 16-byte global address on global-addressed peers.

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
title: RFC 8950 Extended Next Hop on r1–r2 (IPv4 NLRI with IPv6 Next Hop)
text: After Task 1, r1 and r2 negotiate Capability 5 (EXT_NH_ENCODING) and advertise 192.168.1.0/24 inside MP_REACH_NLRI with IPv6 next hop 2001:db8:0:1::.
simulate:
  - {from: r1, to: r2, label: "OPEN (Cap 5: EXT_NH_ENCODING)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "OPEN (Cap 5: EXT_NH_ENCODING)", at: 0.3, color: "#1c7ed6"}
  - {from: r1, to: r2, label: "MP_REACH 192.168.1.0/24 NH=2001:db8:0:1::", at: 1.5, color: "#2b8a3e"}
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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-bgp5.html
junos:
  cmd: show route table inet.0 protocol bgp
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

`r1` lists `EXT_NH_ENCODING` under `received-capabilities`, and `r2` installs `192.168.1.0/24` with IPv6 next hop `2001:db8:0:1::`:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   2001:db8:0:1::                         0 65001 i
```

### What happened

`r1` and `r2` reset their single IPv6 Transmission Control Protocol (TCP) session to renegotiate `OPEN` with Capability 5 (`EXT_NH_ENCODING`) and `(AFI=1, SAFI=1)`. Both IPv6 and IPv4 unicast routes now ride over that one IPv6 BGP session, and `r1` advertised `192.168.1.0/24` with its IPv6 link address `2001:db8:0:1::`.

<details class="deeper"><summary>Going deeper: RFC 8950 Capability Code 5 and vendor differences</summary>

In `OPEN`, peers advertise Extended Next Hop Encoding (Capability Code `5`) mapping `(NLRI AFI=1, SAFI=1)` → `(Next Hop AFI=2)`. Once negotiated, IPv4 prefixes travel inside `MP_REACH_NLRI (AFI=1, SAFI=1)` with a 16- or 32-octet IPv6 next hop.

SR Linux 25.10 reports Capability 5 as `EXT_NH_ENCODING` and separates `advertise-ipv6-next-hops` from `receive-ipv6-next-hops`, while FRR 10.4 enables both directions with `neighbor <peer> capability extended-nexthop`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ipv6-mpbgp-extended-nexthop
```

## Security lens

- Carrying both IPv4 and IPv6 over one BGP session creates fate sharing: a single session reset, max-prefix trip, or TCP attack knocks down both address families at once.
- Because IPv4 forwarding now relies on IPv6 ND to resolve next-hop MAC addresses, an on-link IPv6 ND spoofing attack can hijack IPv4 transit traffic too.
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
