# Exporting prefixes and the BGP RIB model

## Scenario

Your External Border Gateway Protocol (eBGP) session between `r1` (Autonomous System (AS) 65001) and `r2` (AS 65002) is `Established` with 3 s / 9 s timers, yet `show bgp summary` still reads `(Policy)`: nothing sent, nothing accepted. Each router owns a `/32` loopback and a `/24` customer Local Area Network (LAN), and neither is advertising anything yet. In this lab you build a scoped export policy and watch prefixes move across the BGP routing tables.

| Node | Platform | Role / AS | Loopback | Interfaces |
|---|---|---|---|---|
| `r1` | FRR | Border router, AS 65001 | `10.255.0.1/32` (`lo`) | `eth1` `10.0.12.0/31` → `r2`, `eth2` `192.168.1.1/24` → `h1` |
| `r2` | FRR | Border router, AS 65002 | `10.255.0.2/32` (`lo`) | `eth1` `10.0.12.1/31` → `r1`, `eth2` `192.168.2.1/24` → `h2` |

## Concepts for this lab

Your eBGP session between `r1` and `r2` is `Established` with negotiated 3 s / 9 s timers (`bgp-ebgp-fundamentals-timers-liveness-frr`), yet zero routes are moving. Unlike Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS), Border Gateway Protocol (BGP) never advertises interfaces automatically; every prefix passes through a three-table **Routing Information Base (RIB)** pipeline gated by explicit policy (Request for Comments (RFC) 4271 §3.2):

- **`Adj-RIB-In`:** raw routes received from one peer, before import policy runs.
- **`Loc-RIB`:** routes that passed import policy and won best-path selection.
- **`Adj-RIB-Out`:** routes permitted by export policy to be sent to one peer in `UPDATE` messages.

On the wire, each **`UPDATE`** message (RFC 4271 §4.3) has three sections: **Withdrawn Routes**, **Path Attributes**, and **Network Layer Reachability Information (NLRI)** (the advertised prefixes). Because attributes appear once per `UPDATE`, BGP packs multiple prefixes that share identical attributes (`10.255.0.1/32` and `192.168.1.0/24`) into a single packet.

```figure
type: header
title: BGP UPDATE message body (RFC 4271 §4.3)
fields:
  - {name: Withdrawn Routes Length, short: Withdrawn Len, bits: 16, about: "Length in bytes of the withdrawn routes"}
  - {name: Withdrawn Routes, bits: var, about: "Prefixes that are no longer reachable"}
  - {name: Total Path Attribute Length, short: Attr Len, bits: 16, about: "Length in bytes of the path attributes"}
  - {name: Path Attributes, bits: var, about: "Properties shared by every prefix announced in this message", highlight: true}
  - {name: Network Layer Reachability Information, short: NLRI, bits: var, about: "The prefixes being announced, as length and prefix pairs", highlight: true}
```

BGP classifies path attributes into four categories: **well-known mandatory** (must appear in every `UPDATE`), **well-known discretionary** (optional, understood by all), **optional transitive** (passed on even if unrecognized), and **optional non-transitive** (dropped if unrecognized). Every eBGP `UPDATE` carries the three well-known mandatory attributes (RFC 4271 §5.1): **`ORIGIN`** (`i` = Interior Gateway Protocol (IGP) / locally originated, `e` = legacy Exterior Gateway Protocol (EGP), `?` = incomplete), **`AS_PATH`** (the ASes traversed; seeing your own Autonomous System Number (ASN) drops the route as a loop, RFC 4271 §9), and **`NEXT_HOP`** (the Internet Protocol (IP) address to forward toward).

Trace a concrete prefix through `r1` when `export-local` is attached:

1. **Originate:** `redistribute connected` copies every connected route on `r1` into its BGP table (`Loc-RIB`) with `ORIGIN = ?` (incomplete: learned from outside BGP): `10.0.12.0/31`, `10.255.0.1/32`, `192.168.1.0/24`, and the lab's management network `172.20.20.0/24` on `eth0`.
2. **Match:** for each route, `r1` runs route-map `export-local` toward `r2`. `10.255.0.1/32` and `192.168.1.0/24` match prefix-list `local` in sequence 10 and are permitted; `10.0.12.0/31` and `172.20.20.0/24` match nothing, and a route-map denies whatever no sequence permits.
3. **Stamp and pack:** As the two routes leave AS `65001` across eBGP, `r1` keeps `ORIGIN = ?`, prepends `65001` to `AS_PATH`, and sets `NEXT_HOP = 10.0.12.0` (its own peering interface). Because both prefixes share identical attributes, `r1` places them in `Adj-RIB-Out` and packs both NLRIs into a single `UPDATE`, after its Minimum Route Advertisement Interval (MRAI, `0` s for eBGP on FRR). If one prefix later carried a different Multi-Exit Discriminator (MED) or community, BGP would have to emit a second `UPDATE`.
4. **Receive:** `r2` stores both routes in `Adj-RIB-In`.

Under **RFC 8212 §4**, an eBGP peer without an explicit export policy advertises **nothing** into `Adj-RIB-Out`; FRR implements this as `bgp ebgp-requires-policy`, on by default. A route reaches the BGP table only through `network` (one prefix, `ORIGIN = i`) or `redistribute` (a whole class of routes, `ORIGIN = ?`); the outbound route-map then decides what each peer gets.

In `show` output, `advertised-routes` displays `Adj-RIB-Out` (what `r1` sent, with `Path 65001 ?` as `r2` will see it), while `received-routes` displays `Adj-RIB-In`. FRR keeps an `Adj-RIB-In` copy only when you ask for it with `soft-reconfiguration inbound`; otherwise it reads a route, applies import policy, and keeps only what passes. See `bgp-reading-sessions-and-ribs` for the full pipeline and attribute table.

## Before you start

- `bgp-ebgp-fundamentals-timers-liveness-frr`: Border Gateway Protocol (BGP) keepalives and hold-time negotiation.

## The BGP RIB model and outbound policy

Unlike Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS), BGP does not advertise your interfaces just because a neighbor is up. A BGP router keeps three separate **Routing Information Bases (RIBs)** with policy gates between them (Request for Comments (RFC) 4271 §3.2):

```mermaid
flowchart TD
  IN["Peer UPDATE"] --> ARI["Adj-RIB-In<br/>raw received routes"]
  ARI -->|import policy| LOC["Loc-RIB<br/>best active routes"]
  LOC -->|export policy| ARO["Adj-RIB-Out<br/>routes to advertise"]
  ARO --> OUT["Peer UPDATE"]
```

- **Adj-RIB-In (Adjacent RIB In):** untouched routes received from one peer, before your import filter runs.
- **Loc-RIB (Local RIB):** routes that passed import policy and won best-path selection.
- **Adj-RIB-Out (Adjacent RIB Out):** routes allowed by export policy to be sent to one peer in `UPDATE` messages (RFC 4271 §4.3).

Every prefix leaving `Adj-RIB-Out` carries three **well-known mandatory** path attributes (RFC 4271 §5.1). When `r1` advertises `192.168.1.0/24` to `r2`, those attributes are:

- **`ORIGIN` = `?`:** how the route entered BGP (`i` for Interior Gateway Protocol (IGP) / a `network` statement, `e` for legacy Exterior Gateway Protocol (EGP), `?` for incomplete: redistributed, as here).
- **`AS_PATH` = `[65001]`:** the Autonomous Systems (ASes) traversed so far. `r1` prepends `65001` as the route leaves its AS; if `r1` ever receives a route containing `65001`, it rejects it (RFC 4271 §9).
- **`NEXT_HOP` = `10.0.12.0`:** the Internet Protocol (IP) address `r2` should forward packets to in order to reach `192.168.1.0/24`.

Why are zero routes in `Adj-RIB-Out` right now? **RFC 8212 §4** requires an eBGP speaker to advertise **nothing** until you attach an explicit export policy. Without one, FRR blocks every prefix from leaving the router.

```show
title: UPDATE messages advertising each AS's prefixes
text: After Task 1 attaches export-local on r1 and r2, each router advertises only its loopback and customer LAN (never the transit /31).
live: {link: "r1:eth1", filter: "tcp port 179", match: UPDATE, label: "UPDATE", color: "#2b8a3e"}
simulate:
  - {from: r1, to: r2, label: "UPDATE 10.255.0.1/32, 192.168.1.0/24", at: 0, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "UPDATE 10.255.0.2/32, 192.168.2.0/24", at: 1.2, color: "#2b8a3e"}
```

**Predict:** Once both routers attach an **export** policy — while **neither** has an **import** policy yet — what will `r1` show in `advertised-routes` and `received-routes`? Will `192.168.2.0/24` appear in `r1`'s BGP table (`show bgp ipv4 unicast`)?

**Task 1.** On `r1`, create prefix-list `local` permitting only `10.255.0.1/32` and `192.168.1.0/24`,
wrap it in route-map `export-local`, redistribute connected routes into BGP, and attach the
route-map outbound to peer group `ebgp`. Also turn on `soft-reconfiguration inbound`, so `r1` keeps
a copy of everything `r2` sends (its `Adj-RIB-In`) for you to inspect:

```on:r1
configure terminal
ip prefix-list local seq 10 permit 10.255.0.1/32
ip prefix-list local seq 20 permit 192.168.1.0/24
route-map export-local permit 10
 match ip address prefix-list local
exit
router bgp 65001
 address-family ipv4 unicast
  redistribute connected
  neighbor ebgp soft-reconfiguration inbound
  neighbor ebgp route-map export-local out
end
```

Do the mirror image on `r2` with AS 65002's loopback and customer LAN:

```on:r2
configure terminal
ip prefix-list local seq 10 permit 10.255.0.2/32
ip prefix-list local seq 20 permit 192.168.2.0/24
route-map export-local permit 10
 match ip address prefix-list local
exit
router bgp 65002
 address-family ipv4 unicast
  redistribute connected
  neighbor ebgp soft-reconfiguration inbound
  neighbor ebgp route-map export-local out
end
```

Then inspect `r1`'s `Adj-RIB-Out` (`advertised-routes`), its `Adj-RIB-In` (`received-routes`) and
its own BGP table (`Loc-RIB`):

```on:r1
show bgp ipv4 unicast neighbors 10.0.12.1 advertised-routes
show bgp ipv4 unicast neighbors 10.0.12.1 received-routes
show bgp ipv4 unicast
show bgp summary
```

```vendors
ios-xe:
  cmd: |
    show bgp ipv4 unicast neighbors 10.0.12.1 advertised-routes
    show bgp ipv4 unicast neighbors 10.0.12.1 received-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: |
    show route advertising-protocol bgp 10.0.12.1
    show route receive-protocol bgp 10.0.12.1
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

`r1` advertises exactly its two prefixes, and `r2`'s two have arrived in `Adj-RIB-In`:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.255.0.1/32    0.0.0.0                  0         32768 ?
 *>  192.168.1.0/24   0.0.0.0                  0         32768 ?

Total number of prefixes 2
     Network          Next Hop            Metric LocPrf Weight Path
 *> 10.255.0.2/32    10.0.12.1                0             0 65002 ?
 *> 192.168.2.0/24   10.0.12.1                0             0 65002 ?

Total number of prefixes 2
```

But `r1`'s own BGP table holds only its four connected routes, and the summary still says
`(Policy)` for what it accepts, while `PfxSnt` is now `2`:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.0.12.0/31     0.0.0.0                  0         32768 ?
 *>  10.255.0.1/32    0.0.0.0                  0         32768 ?
 *>  172.20.20.0/24   0.0.0.0                  0         32768 ?
 *>  192.168.1.0/24   0.0.0.0                  0         32768 ?

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.1       4      65002        36        37        4    0    0 00:01:02     (Policy)        2 N/A
```

Reading the columns: the status codes `*` (valid) and `>` (best) describe each entry within the
table being shown; `Network` is the prefix; `Next Hop` is `0.0.0.0` for routes `r1` originated
itself and `r2`'s peering address (`10.0.12.1`) for routes learned from it; `Metric` is the
Multi-Exit Discriminator (MED), here the connected route's metric `0`; `LocPrf` is blank because
Local Preference is not carried on eBGP; `Weight` is FRR's own local preference for routes this
router originated (`32768`); and `Path` is the `AS_PATH` followed by the `ORIGIN` code (`65002 ?`).
In `advertised-routes`, the path shows as `?` alone because `r1` adds `65001` as the route leaves.

### What happened

`redistribute connected` brought all four connected routes into `r1`'s BGP table, and `export-local` let only `10.255.0.1/32` and `192.168.1.0/24` into `Adj-RIB-Out`: the peering link `10.0.12.0/31` and the management network stayed home, caught by the route-map's implicit deny. `r2` did the mirror image, so both of AS 65002's prefixes arrived in `r1`'s `Adj-RIB-In`.

Yet they never reached `r1`'s BGP table, and `show bgp summary` still says `(Policy)`. The routes arrived safely, and then hit the inbound half of RFC 8212 — the subject of the next lab.

<details class="deeper"><summary>Going deeper: `UPDATE` packing, MRAI, and how routes get into BGP</summary>

A BGP `UPDATE` message separates path attributes from the list of prefixes, called **Network Layer Reachability Information (NLRI)** (RFC 4271 §4.3). Because `10.255.0.1/32` and `192.168.1.0/24` share the exact same `ORIGIN`, `AS_PATH`, and `NEXT_HOP`, `r1` packs both prefixes into a single `UPDATE` packet instead of sending two.

**Prefix origination:** FRR, like Cisco routers, puts a route into BGP only through `network` (one prefix, which must already be in the routing table, `ORIGIN i`) or `redistribute` (every route of a kind, `ORIGIN ?`); the outbound route-map then filters per peer. Many operators prefer `network` statements for the prefixes they mean to announce, so a new connected interface can't leak by accident. SR Linux and Junos work differently: their export policy reads the routing table directly, so matching a connected prefix in the policy is enough to originate it.

**Default MRAI:** RFC 4271 §10 recommends 30 s for eBGP peers; FRR uses `0` s for eBGP (SR Linux uses `5` s). A value of `0` sends each change as soon as it's ready.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ebgp-fundamentals-export-rib-frr
```

## Security lens

- An overly broad export policy (or redistributing connected routes without a prefix-list) leaks internal infrastructure prefixes like `10.0.12.0/31` — or worse, another provider's routes (a route leak).
- Advertising point-to-point peering links exposes router interfaces directly to remote scanning and Distributed Denial of Service (DDoS) attacks.
- Notice it: audit outbound announcements with `show bgp ipv4 unicast neighbors 10.0.12.1 advertised-routes`.
- Stop it: always pair `redistribute` with an outbound route-map that permits explicit prefix-lists and denies the rest (and valley-free export policies in `bgp-policy-communities-valley-free`).

## Further consideration

1. Why did we explicitly exclude `10.0.12.0/31` from `export-local`? What happens to an Internet Service Provider's (ISP's) routing table and attack surface when operators advertise point-to-point peering links into BGP?
2. How does packing multiple NLRIs into one `UPDATE` message depend on path attributes, and what happens to `UPDATE` packing when you attach a different community or Multi-Exit Discriminator (MED) to one prefix?

## Reference

- [RFC 4271 §3.2, §4.3, §5.1, §9](https://www.rfc-editor.org/rfc/rfc4271#section-3.2): BGP RIB model, UPDATE messages, well-known mandatory attributes, and loop detection
- [RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212#section-4): default eBGP export-reject behavior without explicit policy
- [FRR documentation: BGP](https://docs.frrouting.org/en/latest/bgp.html): `redistribute`, `network`, `soft-reconfiguration inbound`, and `advertised-routes` / `received-routes`
- [FRR documentation: route-maps](https://docs.frrouting.org/en/latest/routemap.html) and [prefix-lists](https://docs.frrouting.org/en/latest/filter.html): how a route-map's sequences and implicit deny work
