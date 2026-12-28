# RFC 2545 IPv6 next hops and RFC 8950 Extended Next Hop

## Before you start

- `bgp-ipv6-mpbgp-mpbgp-ipv6`: Multiprotocol Border Gateway Protocol (MP-BGP) and Internet Protocol version 6 (IPv6) unicast (`AFI 2 / SAFI 1`).
- How a router finds a neighbor's hardware address: Address Resolution Protocol (ARP) for IPv4 and Neighbor Discovery for IPv6.

## Scenario

Native IPv6 MP-BGP is now up across `r1–r2–r3`, so `h1` can ping `h2` over IPv6. But `h1` (`192.168.1.10`) and `h2` (`192.168.2.10`) also speak Internet Protocol version 4 (IPv4), and the transit core has **zero IPv4 addresses**. In this lab you compare Request for Comments (RFC) 2545 IPv6 next-hop encoding on FRRouting (FRR) and Nokia SR Linux. Then you enable RFC 8950 Extended Next Hop on `r1–r2`.

| Node | Platform | Role / Autonomous System (AS) | Transit link (`r1–r2`) | Edge IPv4 Local Area Network (LAN) |
|---|---|---|---|---|
| `r1` | SR Linux | Edge, AS 65001 | `e1-1` `2001:db8:0:1::/127` | `e1-2` `192.168.1.1/24` → `h1` |
| `r2` | FRR | Transit, AS 65002 | `eth1` `2001:db8:0:1::1/127` | — |

## Concepts for this lab

The previous lab (`bgp-ipv6-mpbgp-mpbgp-ipv6`) brought up native IPv6 unicast MP-BGP across `r1–r2–r3`: Address Family Identifier (AFI) `2`, Subsequent Address Family Identifier (SAFI) `1`. This lab is about the next hop, in two ways. RFC 2545 says how an IPv6 route's next hop is written. RFC 8950 lets an IPv4 route carry an IPv6 next hop. The reading lesson `bgp-reading-mpbgp-and-convergence` covers both in more depth.

### One IPv6 next hop, or two (RFC 2545)

**The idea.** On a shared link, IPv6 routers normally use link-local addresses (`fe80::...`) as on-link next hops. IPv6 Neighbor Discovery (ND) and Internet Control Message Protocol version 6 (ICMPv6) Redirects both work that way. So a BGP speaker on a shared link may want to hand its peer a link-local next hop as well as a global one.

**Why not just one kind?** Neither address does both jobs. An ICMPv6 Redirect, the message in which a router tells a host about a better next hop, may only name a link-local address, and some routing protocols use only link-local next hops, so a router needs its neighbor's link-local address. BGP's own rules for next hops, on the other hand, suit a global address better. RFC 2545 settles it by always sending the global address and adding the link-local one where both routers share the link ([RFC 2545 §2](https://www.rfc-editor.org/rfc/rfc2545.html#section-2)).

**The encoding.** RFC 2545 §3 lets `MP_REACH_NLRI` carry either form. The `Next Hop Len` byte tells the receiver which one it got:

| `Next Hop Len` | Contents |
|---|---|
| `16` | One global unicast address |
| `32` | The 16-byte global address **plus** the 16-byte link-local address, on a shared-subnet External BGP (eBGP) link |

**In this lab.** You compare both implementations on `r2`. FRR `r3` advertises the 32-byte pair, and FRR installs the link-local address, `fe80::... (used)`, in its Forwarding Information Base (FIB). SR Linux `r1` sends only the 16-byte global address (`2001:db8:0:1::`) to its globally addressed peer.

### IPv4 routes with an IPv6 next hop (RFC 8950)

**The problem.** Dual-stack transit links mean two subnets on every core link, one IPv4 and one IPv6. Operators must allocate, configure and secure both.

**The idea.** RFC 8950, Extended Next Hop Encoding (it obsoletes RFC 5549), removes IPv4 transit addressing completely. One IPv6 BGP session carries **both** IPv6 and IPv4 prefixes. It works in three steps:

1. **Negotiate Capability Code `5` (`EXT_NH_ENCODING`).** In `OPEN`, `r1` and `r2` each advertise a tuple: IPv4 Network Layer Reachability Information (NLRI) (`AFI=1, SAFI=1`) may use an IPv6 next hop (`AFI=2`).
2. **Advertise IPv4 NLRI inside `MP_REACH_NLRI`.** Instead of the legacy 4-byte `NEXT_HOP`, `r1` sends `192.168.1.0/24` inside `MP_REACH_NLRI (AFI=1, SAFI=1)`, with IPv6 next hop `2001:db8:0:1::`.
3. **Forward plain IPv4.** Data packets carry **zero tunnel headers**: on the wire they stay plain Ethernet (`0x0800`) + IPv4. The router simply uses IPv6 ND instead of Address Resolution Protocol (ARP) to find the peer's Media Access Control (MAC) address.

**Why this direction needed its own capability.** The opposite case, an IPv6 route with an IPv4 next hop, was already solved: a 4-byte IPv4 address fits inside a 16-byte IPv6 one. A 16-byte address can't be squeezed into a 4-byte field, so the next-hop field itself had to be allowed to change type. An older router would not expect that (this lesson's own inference).

The capability lets each pair of peers find out first, so a network can switch over session by session, with no single day on which every router must change ([RFC 8950 §1](https://www.rfc-editor.org/rfc/rfc8950.html#section-1)).

### Two SR Linux details

- An IPv6-only subinterface drops incoming IPv4 packets unless you enable `ipv4 unnumbered`, which borrows the address of `system0.0`.
- SR Linux configures `advertise-ipv6-next-hops` and `receive-ipv6-next-hops` separately. FRR enables both with one command, `capability extended-nexthop`.

### The cost: a reset, and shared fate

A new address family or capability is normally negotiated in `OPEN` (RFC 8950 §4 uses the capability procedures of RFC 5492). So committing RFC 8950 on `r1–r2` resets the existing IPv6 Transmission Control Protocol (TCP) session briefly. The new `OPEN`s negotiate both Capability `1` (`AFI=1, SAFI=1`) and Capability `5` (`EXT_NH_ENCODING`).

Afterwards, both address families ride one TCP session. That is **fate sharing**: a single session reset drops IPv4 and IPv6 together.

In the task you'll confirm the result in two places: `r1`'s `received-capabilities`, and `r2`'s `show bgp ipv4 unicast`.

## RFC 2545 dual next hops and RFC 8950 Extended Next Hop

First, inspect both `2001:db8:2::/64` (from FRR `r3`) and `2001:db8:1::/64` (from SR Linux `r1`) on `r2`:

```on:r2
show bgp ipv6 unicast 2001:db8:2::/64
show bgp ipv6 unicast 2001:db8:1::/64
```

`r3` sent **two** IPv6 next hops: `2001:db8:0:2::1` plus a link-local `fe80::... (used)`. `r1` sent only `2001:db8:0:1::`. **RFC 2545 §3** calls for the 32-byte form on a shared-subnet eBGP link, 16-byte global plus 16-byte link-local, for IPv6 ND. FRR sends both and installs the link-local address in its FIB. SR Linux `r1` sent only the 16-byte global address here.

Here is the difference between the two kinds of next hop you just saw:

```show
title: One next hop or two
text: Simulated. What r3 (FRR) and r1 (SR Linux) put in MP_REACH_NLRI for their IPv6 LANs.
tables:
  "r2: IPv6 next hops received":
    columns: [prefix, global, link-local, installed]
    rows: []
simulate:
  - caption: "r3 sends 2001:db8:2::/64 with a 32-byte next hop, its global 2001:db8:0:2::1 and its fe80:: link-local address. RFC 2545 calls for both on a shared link."
    send: [{from: r3, to: r2, label: "NH global + fe80::", color: "#2b8a3e"}]
    tables: {"r2: IPv6 next hops received": {set: [["2001:db8:2::/64", "2001:db8:0:2::1", "fe80::…", "link-local"]]}}
  - caption: r1 sends 2001:db8:1::/64 with only its 16-byte global address, 2001:db8:0:1::. Either way r2 resolves the next hop's MAC with Neighbor Discovery.
    send: [{from: r1, to: r2, label: "NH 2001:db8:0:1::", color: "#2b8a3e"}]
    tables: {"r2: IPv6 next hops received": {set: [["2001:db8:1::/64", "2001:db8:0:1::", "-", "global"]]}}
```

Now for IPv4 across an IPv6-only link. **RFC 8950** (*Advertising IPv4 NLRI with an IPv6 Next Hop*) lets a router advertise an IPv4 prefix (`192.168.1.0/24`) with an **IPv6 next hop** (`2001:db8:0:1::`) over the existing IPv6 BGP session. This is how a router forwards with such a route:

```mermaid
flowchart TD
  PKT["IPv4 packet to 192.168.2.10"] --> FIB["IPv4 FIB lookup:<br/>via inet6 2001:db8:0:1::1"]
  FIB --> ND["IPv6 ND resolves<br/>next hop → Ethernet MAC"]
  ND --> WIRE["Plain Ethernet (0x0800) + IPv4<br/>(zero tunnel overhead)"]
```

Think of a letter. The envelope is addressed in English (`192.168.2.10`). The routing slip that tells the driver which truck to load it onto is written in another language (`2001:db8:0:1::1`). The letter itself never changes. In the same way, the router finds the neighbor's Ethernet MAC address with IPv6 ND instead of ARP, then sends an ordinary **unencapsulated IPv4 packet**.

One SR Linux detail on `r1`: SR Linux drops **incoming** IPv4 packets on an unaddressed IPv6-only subinterface. Enabling `ipv4 unnumbered` on `ethernet-1/1.0` (borrowing `system0.0`) fixes that.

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

**Predict:** Task 1 is two commits, one on `r1` and one on `r2`. How many times do you expect the `r1–r2` session to go down, and which router sends the `NOTIFICATION` each time?

Keep this live card active while you do Task 1, and count what crosses the link:

```show
title: The BGP session on r1–r2
text: Live. Keep this card active while you apply Task 1, and count the Cease NOTIFICATIONs, the new OPENs with capability 5 and the MP_REACH_NLRI updates that cross here.
live:
  link: r2:eth1
  filter: tcp port 179
  label: BGP
  color: "#1c7ed6"
```

**Task 1.** On `r1` (SR Linux):

- enable `ipv4 unnumbered` on `ethernet-1/1.0`;
- add `local-v4` (`192.168.1.0/24`) and `remote-v4` (`192.168.2.0/24`) to the BGP policies;
- enable `ipv4-unicast` with `advertise-ipv6-next-hops true` and `receive-ipv6-next-hops true`.

On `r2` (FRR), enable `capability extended-nexthop` and activate `ipv4 unicast` toward `r1`:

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

```vendors
junos:
  cmd: set protocols bgp group ebgp-v6 family inet unicast extended-nexthop
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/autogen-protocols-bgp-group-family-inet-unicast-extended-nexthop.html
sros:
  cmd: |
    /configure router "Base" bgp group "ebgp-v6" extended-nh-encoding ipv4 true
    /configure router "Base" bgp group "ebgp-v6" advertise-ipv6-next-hops ipv4 true
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1225-ipv4-nlri-ipv6-nh-md-cli.html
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

```vendors
junos:
  cmd: show bgp neighbor 2001:db8:0:1::1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-peering-sessions.html
sros:
  cmd: show router bgp neighbor 2001:db8:0:1::1
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1224-ebgp-def-reject-policy-md-cli.html
```

```on:r2
show bgp ipv4 unicast
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
junos:
  cmd: show route protocol bgp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-peering-sessions.html
sros:
  cmd: show router bgp routes
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1224-ebgp-def-reject-policy-md-cli.html
```

`r1` lists `EXT_NH_ENCODING` under `received-capabilities`, and `r2` installs `192.168.1.0/24` with IPv6 next hop `2001:db8:0:1::`:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   2001:db8:0:1::                         0 65001 i
```

Step through the messages that produced that entry:

```show
title: RFC 8950 Extended Next Hop on r1–r2 (IPv4 NLRI with IPv6 Next Hop)
text: Task 1 as we captured it on r1 e1-1. Both routers reset the session, then 192.168.1.0/24 inside MP_REACH_NLRI with IPv6 next hop 2001:db8:0:1::.
simplifies: TCP segments, KEEPALIVEs and the IPv6 routes are left out; times count from r1's first NOTIFICATION. Your timings will differ.
scene:
  type: ladder
  from: "bgp-ipv6-mpbgp-extended-nexthop, VM run of Task 1, capture on r1 e1-1"
  parties: [{r1: "r1 (SR Linux)"}, {r2: "r2 (FRR)"}]
tables:
  "r2: 192.168.1.0/24":
    columns: [next hop, in r2's kernel]
    rows: []
simulate:
  - caption: "Committing on r1 resets the session: NOTIFICATION Cease, subcode 6, Other Configuration Change. r1 reopens with a 63-byte OPEN that now lists IPv4 unicast and capability 5, Extended Next Hop Encoding."
    send:
      - {from: r1, to: r2, label: "reset: config changed (6/6)", time: "0 ms", color: "#c92a2a"}
      - {from: r1, to: r2, label: "OPEN 63 B: cap 5", time: "+46.0 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", Capability: "5 (IPv4 uni, NH IPv6)"}, tag: [Capability]}
  - caption: "r2 isn't configured yet and answers with its old 99-byte OPEN, without capability 5."
    send: [{from: r2, to: r1, label: "OPEN 99 B: no cap 5", time: "+46.9 ms", color: "#868e96"}]
  - caption: "r2's own configuration lands 130 ms later, so r2 resets too, with the same Cease subcode 6. Both reopen, and this time both OPENs carry capability 5: one tuple, AFI 1 (IPv4), SAFI 1 (unicast), next-hop AFI 2 (IPv6)."
    send:
      - {from: r2, to: r1, label: "reset: config changed (6/6)", time: "+176.7 ms", color: "#c92a2a"}
      - {from: r1, to: r2, label: "OPEN 63 B: cap 5", time: "+182.6 ms", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "OPEN 133 B: cap 5", time: "+182.8 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65002", Capability: "5 (IPv4 uni, NH IPv6)"}, tag: [Capability]}
  - caption: "r1 advertises its IPv4 LAN inside MP_REACH_NLRI for AFI 1, with one IPv6 next hop, its link address 2001:db8:0:1::. The classic IPv4 NEXT_HOP attribute isn't used."
    send:
      - {from: r1, to: r2, label: "MP_REACH 192.168.1.0/24, NH v6", time: "+3.94 s", color: "#2b8a3e", pdu: {proto: BGP UPDATE, MP_REACH AFI: 1 (IPv4), MP_REACH NLRI: 192.168.1.0/24, MP_REACH NH: "2001:db8:0:1::"}, tag: [MP_REACH NLRI, MP_REACH NH]}
  - caption: "r2 installs the IPv4 route with that IPv6 next hop. Its kernel reads: 192.168.1.0/24 via inet6 2001:db8:0:1:: dev eth1 proto bgp."
    tables: {"r2: 192.168.1.0/24": {set: [["2001:db8:0:1::", "via inet6, dev eth1"]]}}
    mark: {r2: {text: "IPv4 via v6 hop", tone: ok}}
```

### What happened

`r1` and `r2` reset their single IPv6 TCP session to renegotiate `OPEN` with Capability 5 (`EXT_NH_ENCODING`) and `(AFI=1, SAFI=1)`. Both IPv6 and IPv4 unicast routes now ride over that one IPv6 BGP session. `r1` advertised `192.168.1.0/24` with its IPv6 link address `2001:db8:0:1::`.

**The resets, measured.** We captured `r2`'s `eth1` while applying Task 1. The session went down twice:

1. Committing on `r1` made `r1` send a `NOTIFICATION`: Cease, subcode 6 "Other Configuration Change" (RFC 4486 §3). `r1` then opened again with a 63-byte `OPEN` that now listed IPv4 unicast and capability 5.
2. `r2`, not yet configured, answered with its old 99-byte `OPEN`.
3. When `r2`'s own configuration landed a moment later, `r2` sent the same Cease subcode 6. It reopened with a 133-byte `OPEN` that carried IPv4 unicast and capability 5 too.

In both new `OPEN` messages, capability 5 has length 6 and one tuple, `00 01 00 01 00 02`: IPv4 (AFI 1), unicast (SAFI 1), next hop IPv6 (AFI 2). Afterwards, `r1`'s `received-capabilities` reads `ROUTE_REFRESH`, `EXT_NH_ENCODING`, `4-OCTET_ASN`, `MP_BGP`, `GRACEFUL_RESTART`, `ADD_PATH`.

**r1's `UPDATE`.** Five seconds after the reopen, `r1` sent its IPv4 route in a 65-byte `UPDATE`. It has no NEXT_HOP attribute and nothing in the classic NLRI field. Everything sits in `MP_REACH_NLRI`:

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

The attribute is 25 bytes long: 2 + 1 + 1 + 16 + 1 + 4.

`r2` then advertised `192.168.1.0/24` back to `r1` (AS path `65002 65001`). FRR used the other form: next-hop length 32, its global `2001:db8:0:1::1` followed by its link-local `fe80::a8c1:abff:fe66:83db`. RFC 8950 §3 allows both lengths. `r1` doesn't install that copy, for two reasons: its import policy accepts only `192.168.2.0/24`, and the AS path holds its own AS.

**r2's forwarding.** In the Linux kernel on `r2`, the route reads `192.168.1.0/24 nhid 23 via inet6 2001:db8:0:1:: dev eth1 proto bgp metric 20`. That is an IPv4 route whose gateway is an IPv6 address.

We flushed `r2`'s neighbor table, then pinged `192.168.1.10` from `r2` and captured `eth1`. Three frames show the whole mechanism:

1. A Neighbor Solicitation for `2001:db8:0:1::`.
2. `r1`'s Neighbor Advertisement, with MAC `1a:2b:02:ff:00:01`.
3. The echo request in an ordinary Ethernet frame: EtherType `0x0800`, destination MAC `1a:2b:02:ff:00:01`, source address `10.255.0.2`.

No ARP at all. (That echo gets no reply, because nothing in this step advertises `r2`'s loopback `10.255.0.2` to `r1`. `h1`'s IPv4 traffic only gets a full path once IPv4 is carried end to end.) On `r1`, `show interface ethernet-1/1.0 detail` shows what makes the packet acceptable: `IPv4 addr: 10.255.0.1 (unnumbered, using system0.0)`.

**A side effect of FRR's Extended Next Hop.** The same capture shows `r2` sending ICMPv6 Router Advertisements on `eth1`. `show interface eth1` on `r2` reports `ND router advertisements are sent every 10 seconds`. FRR does this on purpose. For a peer with the Extended Next Hop capability, `bgpd` asks zebra, the FRR daemon that manages interfaces and the kernel's routes, to start Router Advertisements on the interfaces toward it (`bgp_zebra_initiate_radv()` in `bgp_zebra.c`, interval `BGP_UNNUM_DEFAULT_RA_INTERVAL`, 10 seconds).

That is how BGP unnumbered peers learn each other's link-local addresses. `no bgp ipv6-auto-ra` turns it off (`bgp_vty.c`).

<details class="deeper"><summary>Going deeper: RFC 8950 Capability Code 5 and vendor differences</summary>

Once Capability Code `5` is negotiated, IPv4 prefixes travel inside `MP_REACH_NLRI (AFI=1, SAFI=1)` with a 16- or 32-octet IPv6 next hop.

SR Linux 25.10 reports Capability 5 as `EXT_NH_ENCODING`, and separates `advertise-ipv6-next-hops` from `receive-ipv6-next-hops`. FRR 10.4 enables both directions with `neighbor <peer> capability extended-nexthop`.

</details>

<details class="deeper"><summary>Going deeper: next-hop bytes, link-local choice and the capability layout</summary>

**Which next hop goes in `MP_REACH_NLRI` (RFC 2545 §3).** The Length of Next Hop byte tells the receiver which form it got:

| Length | Contents | When |
| --- | --- | --- |
| 16 | Global address | In all other cases |
| 32 | Global address, then link-local address | Only when the next hop is on the link shared with the peer |

RFC 2545 §3 includes the link-local address if, and only if, the speaker shares a subnet with both the next hop and the peer. In all other cases, including most internal BGP (iBGP) advertisements, only the global address is sent.

**Which one gets installed.** When both are present, FRR keeps both in its BGP table and installs the link-local one by default. `set ipv6 next-hop prefer-global` in a route-map makes it install the global one instead (FRR BGP documentation).

**The Extended Next Hop capability (RFC 8950 §4).** Its value is a list of 6-byte tuples: NLRI AFI (2 bytes), NLRI SAFI (2 bytes), Next Hop AFI (2 bytes). IPv4 unicast with an IPv6 next hop is `00 01 00 01 00 02`. A speaker must check the peer's capability before it sends an IPv6 next hop for that family (RFC 8950 §4). SR Linux exposes sending and accepting as two separate settings.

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
question: "`r3` (FRR) sent two IPv6 next hops but `r1` (SR Linux) sent one. Which follows RFC 2545 on these links?"
choices:
  - text: "FRR: on a shared link the RFC calls for the global address plus the link-local"
    correct: true
    why: "RFC 2545 §3 includes the link-local address when the speaker, the next hop and the peer share a subnet. A global address alone is for all other cases, though r2 could still use the one r1 sent."
  - text: "Both: the link-local address is always the sender's choice"
    why: "RFC 2545 §3 decides it: include the link-local address if, and only if, the speaker shares a subnet with both the next hop and the peer. It isn't left to the sender."
  - text: "SR Linux: 32-byte next hops are not allowed"
    why: "RFC 2545 §3 defines the 32-byte form for exactly this case."
```

## Summary

- An IPv6 next hop can be 16 bytes, the global address, or 32 bytes, the global address followed by the link-local one. RFC 2545 calls for the pair when both routers share the link.
- FRR sends both and installs the link-local address. SR Linux sent only its global address in this lab.
- RFC 8950 lets an IPv4 route carry an IPv6 next hop, so a link between routers needs no IPv4 subnet.
- Both peers must agree first, with capability 5 in their Open messages. The capability names a family and the kind of next hop it may use.
- The packets stay plain IPv4 in Ethernet, with no tunnel. The router finds the neighbor's MAC address with Neighbor Discovery instead of ARP.
- One session now carries both families, so one reset drops IPv4 and IPv6 together.
- SR Linux drops incoming IPv4 on an interface with no IPv4 address until you enable unnumbered mode, which borrows a loopback's address.
- You enabled the capability on r1 and r2, and r2 installed r1's IPv4 network with an IPv6 next hop. The session was reset twice on the way, once for each router's change.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Global next hop | The sender's global IPv6 address, always present in the next-hop field | One IPv6 next hop, or two (RFC 2545) |
| Link-local next hop | The sender's fe80 address, added when both routers share the link | One IPv6 next hop, or two (RFC 2545) |
| Neighbor Discovery (ND) | The IPv6 way to find a neighbor's MAC address | IPv4 routes with an IPv6 next hop (RFC 8950) |
| Extended Next Hop Encoding | Capability 5: IPv4 routes on this session may carry an IPv6 next hop | IPv4 routes with an IPv6 next hop (RFC 8950) |
| Fate sharing | Two address families on one session go down together | The cost: a reset, and shared fate |
| Unnumbered interface | An interface with no IPv4 address of its own that borrows another one's | Two SR Linux details |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ipv6-mpbgp-extended-nexthop
```

## Security lens

- Carrying both IPv4 and IPv6 over one BGP session creates fate sharing. A single session reset, max-prefix trip or TCP attack knocks down both address families at once.
- IPv4 forwarding now relies on IPv6 ND to resolve next-hop MAC addresses. So an on-link IPv6 ND spoofing attack can hijack IPv4 transit traffic too.
- FRR starts sending Router Advertisements toward an Extended Next Hop peer (measured on `r2`'s `eth1`). On a link where hosts could listen, that is a router announcing itself. `no bgp ipv6-auto-ra` stops it where it isn't wanted.
- Notice it: inspect IPv4-over-IPv6 capabilities with `info from state network-instance default protocols bgp neighbor 2001:db8:0:1::1 received-capabilities`.
- Stop it: apply per-AFI max-prefix limits, harden the single TCP session (`inet-session-hardening`), and secure transit links against Layer 2 ND spoofing.

## Further consideration

1. Why does RFC 8950 need **no** IPv4-in-IPv6 encapsulation on the wire? What header actually sits on the Ethernet frame when `r1` forwards an IPv4 packet to `r2`?
2. Why do data center fabrics overwhelmingly prefer single-session RFC 8950 while Internet Exchange Points (IXPs) often keep separate IPv4 and IPv6 BGP sessions?

## Background

**Two IPv6 next hops.** RFC 2545, which defines the global and link-local pair, dates from March 1999.

**What changed from RFC 5549.** RFC 5549 (May 2009) introduced the idea, and RFC 8950 (November 2020) replaced it. For the plain IPv4 routes in this lab the next hop is still 16 or 32 bytes. The change is in Virtual Private Network (VPN) routes: their IPv6 next hop is now written as a VPN address of 24 or 48 bytes. The authors say all known implementations already sent it that way, so the new text broke nothing. RFC 8950 also adds multicast VPN routes ([RFC 8950 §2](https://www.rfc-editor.org/rfc/rfc8950.html#section-2)).

## Reference

- [RFC 2545 §3](https://www.rfc-editor.org/rfc/rfc2545.html#section-3): Use of BGP-4 Multiprotocol Extensions for IPv6 Inter-Domain Routing; IPv6 global and link-local next hops; [§2](https://www.rfc-editor.org/rfc/rfc2545.html#section-2): why a next hop sometimes needs both
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950.html): Advertising IPv4 NLRI with an IPv6 Next Hop; [§1](https://www.rfc-editor.org/rfc/rfc8950.html#section-1): why a capability, and gradual deployment; [§2](https://www.rfc-editor.org/rfc/rfc8950.html#section-2): changes from RFC 5549 (Background)
- [RFC 5549](https://www.rfc-editor.org/rfc/rfc5549.html): the May 2009 original that RFC 8950 obsoletes
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `advertise-ipv6-next-hops`, `receive-ipv6-next-hops`, `ipv4 unnumbered`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `capability extended-nexthop`; a link-local next hop is installed by default
- [RFC 8950 §3, §4](https://www.rfc-editor.org/rfc/rfc8950.html#section-3): IPv4 NLRI with a 16- or 32-byte IPv6 next hop; the Extended Next Hop capability
- [RFC 4760 §3](https://www.rfc-editor.org/rfc/rfc4760.html#section-3): MP_REACH_NLRI layout (the figure)
- [RFC 4486 §3](https://www.rfc-editor.org/rfc/rfc4486.html#section-3): Cease subcode 6, Other Configuration Change
- [FRR 10.4 source, bgpd/bgp_zebra.c and bgpd.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_zebra.c): `bgp_zebra_initiate_radv()` starts Router Advertisements for Extended Next Hop peers, `BGP_UNNUM_DEFAULT_RA_INTERVAL` 10; `bgp_vty.c`: `[no] bgp ipv6-auto-ra`
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): BGP capture on `r2` `eth1` during Task 1, `received-capabilities` on `r1`, `ip route` and a ping capture on `r2`, `show interface eth1` on `r2`, `show interface ethernet-1/1.0 detail` on `r1`
- [FRR route-map documentation, `set ipv6 next-hop prefer-global`](https://docs.frrouting.org/en/latest/routemap.html): route-map override to install the global next hop
