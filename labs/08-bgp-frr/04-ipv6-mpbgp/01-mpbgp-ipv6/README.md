# Multiprotocol BGP (RFC 4760) and IPv6 unicast

## Scenario

Three Autonomous Systems (ASes) — **AS 65001** (`r1`), **AS 65002** (`r2`), and **AS 65003** (`r3`), all running Free Range Routing (FRR) — connect over **Internet Protocol version 6 (IPv6)-only transit links** (`2001:db8:0:1::/127` and `2001:db8:0:2::/127`), with dual-stack customer hosts `h1` and `h2` at the edges. At startup, `r2–r3` already runs an IPv6 Multiprotocol Border Gateway Protocol (MP-BGP) session, while `r1` has no Border Gateway Protocol (BGP) configured yet. Your job is to bring up native IPv6 MP-BGP between `r1` and `r2` and verify native IPv6 forwarding between `h1` and `h2`.

| Node | Platform | Role / AS | Loopbacks | Interfaces |
|---|---|---|---|---|
| `r1` | FRR | Edge, AS 65001 | `2001:db8:ffff::1/128`, `10.255.0.1/32` | `eth1` `2001:db8:0:1::/127` → `r2`, `eth2` `2001:db8:1::1/64` → `h1` |
| `r2` | FRR | Transit, AS 65002 | `2001:db8:ffff::2/128`, `10.255.0.2/32` | `eth1` `2001:db8:0:1::1/127` → `r1`, `eth2` `2001:db8:0:2::/127` → `r3` |
| `r3` | FRR | Edge, AS 65003 | `2001:db8:ffff::3/128`, `10.255.0.3/32` | `eth1` `2001:db8:0:2::1/127` → `r2`, `eth2` `2001:db8:2::1/64` → `h2` |
| `h1`, `h2` | Host | Dual-stack hosts | — | `2001:db8:1::10/64` → `r1`, `2001:db8:2::10/64` → `r3` |

## Concepts for this lab

Original Border Gateway Protocol version 4 (BGP-4, Request for Comments (RFC) 4271) hard-coded Internet Protocol version 4 (IPv4) into its packet layout: the `NEXT_HOP` attribute is fixed at 4 bytes, and the top-level `Withdrawn Routes` and Network Layer Reachability Information (`NLRI`) sections carry only IPv4 prefixes. Rather than inventing a separate routing protocol for every new address family, **Multiprotocol BGP (MP-BGP, RFC 4760)** keeps the same Transmission Control Protocol (TCP) port `179` session, Finite State Machine (FSM), `AS_PATH`, `LOCAL_PREF`, and best-path waterfall, and adds three wire extensions:

- **Multiprotocol Capability (Code `1`, RFC 5492):** Carried inside `OPEN`, advertising 4-byte **(Address Family Identifier (AFI), Reserved, Subsequent Address Family Identifier (SAFI))** tuples — `AFI=1, SAFI=1` for IPv4 unicast, `AFI=2, SAFI=1` for IPv6 unicast (and later `1/128` for Virtual Private Network version 4 (VPNv4) and `25/70` for Ethernet Virtual Private Network (EVPN)). Only families advertised by **both** peers become active on the session.
- **`MP_REACH_NLRI` (Attribute Type `14`, optional non-transitive):** Replaces the legacy IPv4 `NEXT_HOP` and `NLRI` fields for non-IPv4 families. It carries `AFI`, `SAFI`, a variable-length `Next Hop Length` (`16` or `32` bytes for IPv6), the IPv6 `Next Hop` (`2001:db8:0:1::`), a reserved zero byte, and the advertised IPv6 prefixes (`2001:db8:1::/64`). The legacy IPv4 `NLRI` section stays empty.
- **`MP_UNREACH_NLRI` (Attribute Type `15`, optional non-transitive):** Carries `AFI`, `SAFI`, and withdrawn prefixes for that family. Both attributes are intentionally **non-transitive** so a legacy IPv4-only speaker discards them instead of blindly forwarding IPv6 reachability it cannot route (which would blackhole traffic).

```figure
type: header
title: MP_REACH_NLRI attribute value (RFC 4760 §3), r1's IPv6 route
fields:
  - {name: Address Family Identifier, short: AFI, bits: 16, value: 2, about: "Which network protocol the prefixes belong to (1 IPv4, 2 IPv6)"}
  - {name: Subsequent Address Family Identifier, short: SAFI, bits: 8, value: 1, about: "Which kind of routes within that family (1 unicast)"}
  - {name: Next Hop Length, bits: 8, about: "Length in bytes of the next hop address"}
  - {name: Next Hop, bits: var, value: "2001:db8:0:1::", highlight: true, about: "Address of the router to forward to"}
  - {name: Reserved, bits: 8, value: 0, about: "Was the SNPA count; sent as zero and ignored"}
  - {name: Network Layer Reachability Information, short: NLRI, bits: var, value: "2001:db8:1::/64", about: "The prefixes announced for this family"}
```

```mermaid
sequenceDiagram
  participant r1 as r1 (AS 65001 · SRL)
  participant r2 as r2 (AS 65002 · FRR)
  r1->>r2: OPEN (ID 10.255.0.1, Cap 1: AFI=2 SAFI=1)
  r2->>r1: OPEN (ID 10.255.0.2, Cap 1: AFI=2 SAFI=1)
  r1->>r2: UPDATE MP_REACH_NLRI (2001:db8:1::/64, NH=2001:db8:0:1::)
  r2->>r1: UPDATE MP_REACH_NLRI (2001:db8:2::/64, NH=2001:db8:0:1::1)
```

Notice that transport and payload are independent: `r1` and `r2` open TCP port `179` over IPv6 (`2001:db8:0:1::` ↔ `2001:db8:0:1::1`), and that single TCP connection can carry IPv6 unicast today and IPv4 unicast in the next lab. Inside each `UPDATE`, standard path attributes — `ORIGIN`, `AS_PATH`, `LOCAL_PREF`, `MED`, and communities — stay unchanged and apply to the prefixes carried in `MP_REACH_NLRI`, while the legacy IPv4 `Withdrawn Routes` and `NLRI` fields remain zero bytes long.

Trace `2001:db8:1::/64` end to end across AS `65001`, AS `65002`, and AS `65003`:

1. `r1` originates `2001:db8:1::/64` and `2001:db8:ffff::1/128` with `network` statements, lets them through its `export-ebgp` route-map, packs them into `MP_REACH_NLRI (AFI=2, SAFI=1)` with `Next Hop = 2001:db8:0:1::` (plus its link-local address, see below) and `AS_PATH = [65001]`, and sends the `UPDATE` to `r2`.
2. `r2` (FRR) installs `2001:db8:1::/64` in its IPv6 `Loc-RIB` and Forwarding Information Base (FIB), then re-advertises it to `r3` with `AS_PATH = [65002, 65001]` and its own `r2–r3` next hop (`2001:db8:0:2::` plus its link-local address).
3. In the reverse direction, `r2` relays `r3`'s `2001:db8:2::/64` (`AS_PATH = [65002, 65003]`) to `r1`, where the `import-ebgp` route-map admits it into `r1`'s IPv6 FIB so `h1` and `h2` reach each other natively over IPv6.

Three operational rules carry over unchanged from IPv4 BGP:

- **32-bit Router ID (RFC 6286):** Every BGP speaker still sends a 32-bit `BGP Identifier` (`10.255.0.1`–`10.255.0.3`) in `OPEN` even on an IPv6-only peer, because the `OPEN` header reserves exactly 4 octets for it.
- **RFC 8212 default-deny:** External BGP (eBGP) sessions require explicit import and export policies for `ipv6-unicast` just like `ipv4-unicast`.
- **Explicit family activation:** FRR's `no bgp default ipv4-unicast` turns off automatic IPv4 activation, so every address family must be enabled explicitly with `neighbor X activate` under its `address-family`.

In FRR's `show bgp ipv6 unicast summary`, the session line for `2001:db8:0:1::1` shows `PfxRcd 3` and `PfxSnt 2`: three IPv6 prefixes accepted into `Loc-RIB` by `remote-v6`, and two advertised by `local-v6`. In `show bgp ipv6 unicast`, each prefix appears with its `AS_PATH` (`65002 65003` for `h2`'s Local Area Network (LAN)) and a next hop that is a **link-local** address (`fe80::...`), not `2001:db8:0:1::1`. That is RFC 2545 at work: on a shared link, an IPv6 `UPDATE` can carry two next hops, the global address and the sender's link-local address, and FRR forwards via the link-local one. MP-BGP reuses the exact same Routing Information Base (RIB) pipeline and best-path selection as IPv4 BGP. See `bgp-reading-mpbgp-and-convergence` for the full MP-BGP walkthrough.

## Before you start

- `bgp-best-path-multipath-ecmp-frr`: External Border Gateway Protocol (eBGP) sessions, FRR route-maps, and BGP capabilities.

## Multiprotocol BGP and IPv6 unicast

Original BGP-4 (Request for Comments (RFC) 4271) hard-coded Internet Protocol version 4 (IPv4) into its message layout: `NEXT_HOP` is fixed at 4 bytes, and the prefix list holds only IPv4 subnets. **MP-BGP** (RFC 4760) turns BGP into a general-purpose carrier over one Transmission Control Protocol (TCP) session by labelling each route family with an **Address Family Identifier (AFI)** (`1` = IPv4, `2` = IPv6) and **Subsequent Address Family Identifier (SAFI)** (`1` = unicast).

During `OPEN`, peers advertise which `(AFI, SAFI)` pairs they support. Then `r1` packs `2001:db8:1::/64` and its IPv6 next hop `2001:db8:0:1::` inside the **`MP_REACH_NLRI`** (Multiprotocol Reachable Network Layer Reachability Information) path attribute, while withdrawals travel in **`MP_UNREACH_NLRI`**.

Two operational details remain even on IPv6-only peers: BGP still requires a 32-bit **router-id** in `OPEN` (RFC 6286), so all three routers use `10.255.0.x`. And FRR configs include `no bgp default ipv4-unicast` so FRR activates only the address families you explicitly enable.

```show
title: IPv6 MP-BGP OPEN and MP_REACH_NLRI across r1–r2
text: After Task 1, r1 and r2 negotiate MP_BGP (AFI 2, SAFI 1) over TCP/IPv6 and exchange IPv6 routes inside MP_REACH_NLRI.
live: {link: "r1:eth1", filter: "tcp port 179", match: "OPEN|UPDATE|KEEPALIVE", label: "MP-BGP", color: "#1c7ed6"}
simulate:
  - {from: r1, to: r2, label: "OPEN (MP_BGP AFI=2 SAFI=1)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "OPEN (MP_BGP AFI=2 SAFI=1)", at: 0.3, color: "#1c7ed6"}
  - {from: r1, to: r2, label: "MP_REACH_NLRI 2001:db8:1::/64", at: 1.4, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "MP_REACH_NLRI 2001:db8:2::/64", at: 1.7, color: "#2b8a3e"}
```

**Predict:** Why does `r1` still need explicit inbound and outbound route-maps on its neighbor even though the session runs over IPv6 (recall RFC 8212)?

**Task 1.** Configure IPv6 unicast MP-BGP between `r1` (AS 65001) and `r2` (AS 65002) across `2001:db8:0:1::/127`. On `r1`, build the prefix lists and route-maps first, then the BGP process with only the IPv6 family active:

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

IPv6 prefix lists are a separate command (`ipv6 prefix-list`), and a route-map matches them with `match ipv6 address prefix-list`. `bgp router-id` matters here: with no IPv4 address on the peering link, the 32-bit identifier has to come from somewhere, and FRR would otherwise pick the highest IPv4 address on the router.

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

Verify the `ipv6-unicast` session on `r1` and test native IPv6 reachability from `h1` to `h2` (or run **IPv6 traceroute h1 → h2** in **Tests**):

```on:r1
show bgp ipv6 unicast summary
show bgp ipv6 unicast
show bgp ipv6 unicast 2001:db8:2::/64
```

```vendors
ios-xe:
  cmd: |
    show bgp ipv6 unicast summary
    show bgp ipv6 unicast
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-bgp5.html
junos:
  cmd: |
    show bgp summary
    show route table inet6.0 protocol bgp
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```bash on:h1
ping6 -c3 -W1 2001:db8:2::10
```

`r1`'s session to `r2` is up in the IPv6 family, with 3 prefixes received and 2 sent:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
2001:db8:0:1::1 4      65002        11         7        5    0    0 00:00:11            3        2 r2
```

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

Long IPv6 prefixes and next hops wrap onto a second line. Your link-local addresses will differ: they're built from each interface's random Media Access Control (MAC) address. Next hop `::` marks `r1`'s own `network` routes, the IPv6 version of `0.0.0.0`. The detail view shows both next hops `r2` sent:

```text
  65002 65003
    2001:db8:0:1::1 from 2001:db8:0:1::1 (10.255.0.2)
    (fe80::a8c1:abff:fe77:7fb3) (used)
      Origin IGP, valid, external, best (First path received)
```

The first line is the global next hop and the peer; `(10.255.0.2)` is `r2`'s 32-bit Router ID; the second line is the link-local next hop, marked `(used)` because that's the one `r1` installs in its FIB. `h1` reaches `2001:db8:2::10` with `0% packet loss`.

### What happened

`r1` and `r2` opened TCP port 179 over IPv6 (`2001:db8:0:1::` ↔ `2001:db8:0:1::1`), negotiated `MP_BGP` for `(AFI=2, SAFI=1)`, and exchanged IPv6 prefixes inside `MP_REACH_NLRI` while leaving the legacy IPv4 `NLRI` and `NEXT_HOP` fields empty. `r2` relayed `2001:db8:1::/64` to `r3` and `2001:db8:2::/64` to `r1`, giving `h1` and `h2` native IPv6 reachability.

<details class="deeper"><summary>Going deeper: RFC 4760 wire encoding and FRR default ipv4-unicast</summary>

RFC 4760 defines three wire elements: Multiprotocol Capability (RFC 5492, Capability Code `1`) in `OPEN`, `MP_REACH_NLRI` (attribute type `14`, optional non-transitive), and `MP_UNREACH_NLRI` (attribute type `15`, optional non-transitive).

**FRR `no bgp default ipv4-unicast`:** By default, FRR activates `ipv4 unicast` for every BGP neighbor automatically, even one with an IPv6 address. Without the `no` form, `r1` would also offer IPv4 unicast to `r2` on this session. Best practice in MP-BGP FRR configs is `no bgp default ipv4-unicast`, activating each AFI/SAFI explicitly; Nokia SR Linux works that way by default, with `admin-state enable` per AFI/SAFI.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ipv6-mpbgp-mpbgp-ipv6-frr
```

## Security lens

- Operators sometimes harden IPv4 BGP filters (prefix lists, max-prefix, bogon filters) and forget to apply matching controls to the IPv6 address family, leaving IPv6 open to leaks and hijacks.
- Notice it: audit IPv6 peer prefix counts with `show bgp ipv6 unicast summary` on `r1` and `r2`.
- Stop it: enforce RFC 8212 explicit import/export policies, IPv6 prefix-sets, max-prefix limits, and Resource Public Key Infrastructure (RPKI) validation on IPv6 unicast just as strictly as on IPv4.

## Further consideration

1. RFC 4760 defines `MP_REACH_NLRI` (14) and `MP_UNREACH_NLRI` (15) as optional **non-transitive** attributes. What would happen if a legacy BGP-4 router that did not understand IPv6 blindly forwarded `MP_REACH_NLRI` to a third peer?
2. Why does BGP still require a 32-bit router-id (RFC 6286) even on a router that has zero IPv4 interfaces?

## Reference

- [RFC 4760](https://www.rfc-editor.org/rfc/rfc4760): Multiprotocol Extensions for BGP-4
- [RFC 6286](https://www.rfc-editor.org/rfc/rfc6286): Autonomous-System-Wide Unique BGP Identifier for BGP-4
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#address-families): address families and `no bgp default ipv4-unicast`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `no bgp default ipv4-unicast`
