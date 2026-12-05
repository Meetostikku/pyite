# Exporting prefixes and the BGP RIB model

## Scenario

Your External Border Gateway Protocol (eBGP) session between `r1` (Autonomous System (AS) 65001) and `r2` (AS 65002) is `established` with 3 s / 9 s timers, yet `[Rx/Active/Tx]` still reads `[0/0/0]`. Each router owns a `/32` loopback and a `/24` customer Local Area Network (LAN), and neither is advertising anything yet. In this lab you build a scoped export policy and watch prefixes move across the BGP routing tables.

| Node | Platform | Role / AS | Loopback | Interfaces |
|---|---|---|---|---|
| `r1` | SR Linux | Border router, AS 65001 | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.12.0/31` → `r2`, `e1-2` `192.168.1.1/24` → `h1` |
| `r2` | SR Linux | Border router, AS 65002 | `10.255.0.2/32` (`system0`) | `e1-1` `10.0.12.1/31` → `r1`, `e1-2` `192.168.2.1/24` → `h2` |

## Concepts for this lab

Your eBGP session between `r1` and `r2` is `established` with negotiated 3 s / 9 s timers (`bgp-ebgp-fundamentals-timers-liveness`), yet zero routes are moving. Unlike Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS), Border Gateway Protocol (BGP) never advertises interfaces automatically; every prefix passes through a three-table **Routing Information Base (RIB)** pipeline gated by explicit policy (Request for Comments (RFC) 4271 §3.2):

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

1. **Match:** `r1` checks its active route table against `export-local`. `10.255.0.1/32` and `192.168.1.0/24` match statement 10 (`exact`), while `10.0.12.0/31` falls through to `default-action reject`.
2. **Stamp:** As the two routes leave AS `65001` across eBGP, `r1` sets `ORIGIN = i`, prepends `65001` to `AS_PATH`, and sets `NEXT_HOP = 10.0.12.0` (its own peering interface).
3. **Pack and pace:** Because both prefixes share identical attributes, `r1` places them in `Adj-RIB-Out`, waits up to its Minimum Route Advertisement Interval (MRAI, default `5` s on SR Linux), and packs both NLRIs into a single `UPDATE`. If one prefix later carried a different Multi-Exit Discriminator (MED) or community, BGP would have to emit a second `UPDATE`.
4. **Receive:** `r2` stores both routes in `Adj-RIB-In`.

Under **RFC 8212 §4**, an eBGP peer without an explicit export policy advertises **nothing** into `Adj-RIB-Out`. On SR Linux, BGP `export-policy` evaluates directly against active routes in the network-instance route table — so matching a connected prefix in `export-local` originates it into BGP automatically (whereas Free Range Routing (FRR) requires `network` or `redistribute` first).

In `show` output, `advertised-routes` displays `Adj-RIB-Out` (what `r1` sent, with `Next Hop 10.0.12.0` and `AsPath [65001]`), while `received-routes` displays `Adj-RIB-In` — where routes wait with blank `Status` flags (`0 used 0 valid`) until an import policy admits them. See `bgp-reading-sessions-and-ribs` for the full pipeline and attribute table.

## Before you start

- `bgp-ebgp-fundamentals-timers-liveness`: Border Gateway Protocol (BGP) keepalives and hold-time negotiation.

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

- **`ORIGIN` = `i`:** how the route entered BGP (`i` for Interior Gateway Protocol (IGP) / locally originated, `e` for legacy Exterior Gateway Protocol (EGP), `?` for incomplete/redistributed).
- **`AS_PATH` = `[65001]`:** the Autonomous Systems (ASes) traversed so far. `r1` prepends `65001` as the route leaves its AS; if `r1` ever receives a route containing `65001`, it rejects it (RFC 4271 §9).
- **`NEXT_HOP` = `10.0.12.0`:** the Internet Protocol (IP) address `r2` should forward packets to in order to reach `192.168.1.0/24`.

Why are zero routes in `Adj-RIB-Out` right now? **RFC 8212 §4** requires an eBGP speaker to advertise **nothing** until you attach an explicit export policy. Without one, SR Linux blocks every prefix from leaving the router.

```show
title: UPDATE messages advertising each AS's prefixes
text: After Task 1 attaches export-local on r1 and r2, each router advertises only its loopback and customer LAN (never the transit /31).
live: {link: "r1:e1-1", filter: "tcp port 179", match: UPDATE, label: "UPDATE", color: "#2b8a3e"}
simulate:
  - {from: r1, to: r2, label: "UPDATE 10.255.0.1/32, 192.168.1.0/24", at: 0, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "UPDATE 10.255.0.2/32, 192.168.2.0/24", at: 1.2, color: "#2b8a3e"}
```

**Predict:** Once both routers attach an **export** policy — while **neither** has an **import** policy yet — what will `r1` show in `advertised-routes` and `received-routes`? Will `r1` install `192.168.2.0/24` into its route table?

**Task 1.** On `r1`, create prefix-set `local` matching only `10.255.0.1/32` and `192.168.1.0/24` (`exact`), wrap it in policy `export-local` with `default-action` `reject`, and attach it to peer-group `ebgp`:

```on:r1
enter candidate
set / routing-policy prefix-set local prefix 10.255.0.1/32 mask-length-range exact
set / routing-policy prefix-set local prefix 192.168.1.0/24 mask-length-range exact
set / routing-policy policy export-local statement 10 match prefix prefix-set local
set / routing-policy policy export-local statement 10 action policy-result accept
set / routing-policy policy export-local default-action policy-result reject
set / network-instance default protocols bgp group ebgp export-policy [ export-local ]
commit now
```

Do the mirror image on `r2` with AS 65002's loopback and customer LAN:

```on:r2
enter candidate
set / routing-policy prefix-set local prefix 10.255.0.2/32 mask-length-range exact
set / routing-policy prefix-set local prefix 192.168.2.0/24 mask-length-range exact
set / routing-policy policy export-local statement 10 match prefix prefix-set local
set / routing-policy policy export-local statement 10 action policy-result accept
set / routing-policy policy export-local default-action policy-result reject
set / network-instance default protocols bgp group ebgp export-policy [ export-local ]
commit now
```

Wait about 5 seconds (SR Linux's default Minimum Route Advertisement Interval (MRAI) is 5 s), then inspect `r1`'s `Adj-RIB-Out` (`advertised-routes`) and `Adj-RIB-In` (`received-routes`):

```on:r1
show network-instance default protocols bgp neighbor 10.0.12.1 advertised-routes ipv4
show network-instance default protocols bgp neighbor 10.0.12.1 received-routes ipv4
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

`r1` advertises its two exact prefixes with `Next Hop 10.0.12.0`, `AsPath [65001]`, `Origin i`, and receives `r2`'s two prefixes with **blank status flags** (`0 used 0 valid`):

```text
Status codes: u=used, *=valid, >=best, x=stale, b=backup, w=unused-weight-only
Origin codes: i=IGP, e=EGP, ?=incomplete
+--------+----------------+---------+-----------+-----+---------+---------+--------+
| Status | Network        | Path-id | Next Hop  | MED | LocPref | AsPath  | Origin |
+========+================+=========+===========+=====+=========+=========+========+
|        | 10.255.0.2/32  | 0       | 10.0.12.1 | -   |         | [65002] | i      |
|        | 192.168.2.0/24 | 0       | 10.0.12.1 | -   |         | [65002] | i      |
+--------+----------------+---------+-----------+-----+---------+---------+--------+
2 received BGP routes : 0 used 0 valid
```

Reading the columns: `Status` is blank because neither route is valid (`*`), best (`>`), or used in the Forwarding Information Base (`u`); `Path-id` is `0` when `ADD-PATH` is not in use; `Next Hop` is `r2`'s peering IP (`10.0.12.1`); `MED` is `-` (none received) and `LocPref` is blank (not carried on eBGP); `AsPath` is `[65002]`; and `Origin` is `i` (IGP/locally originated).

### What happened

`export-local` matched `10.255.0.1/32` and `192.168.1.0/24` and placed them in `Adj-RIB-Out`, while `default-action reject` kept the peering link `10.0.12.0/31` out of BGP. `r2` did the mirror image, so both of AS 65002's prefixes arrived in `r1`'s `Adj-RIB-In`.

Yet `r1` left their status flags blank: `0 used 0 valid`. The routes arrived safely, and then hit the inbound half of RFC 8212 — the subject of the next lab.

<details class="deeper"><summary>Going deeper: `UPDATE` packing, MRAI, and SR Linux vs FRR origination</summary>

A BGP `UPDATE` message separates path attributes from the list of prefixes, called **Network Layer Reachability Information (NLRI)** (RFC 4271 §4.3). Because `10.255.0.1/32` and `192.168.1.0/24` share the exact same `ORIGIN`, `AS_PATH`, and `NEXT_HOP`, `r1` packs both prefixes into a single `UPDATE` packet instead of sending two.

**Prefix origination (SR Linux vs Free Range Routing (FRR)):** SR Linux evaluates BGP `export-policy` directly against active routes in the network-instance route table (similar to Junos), so matching `10.255.0.1/32` and `192.168.1.0/24` in `export-local` originates them into BGP with `ORIGIN i` without a separate `network` command. FRR requires routes to be explicitly originated via `network` or `redistribute` before outbound `route-map` policy runs.

**Default MRAI:** RFC 4271 §10 recommends 30 s for eBGP peers; SR Linux 25.10 defaults `minimum-advertisement-interval` to `5` seconds.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ebgp-fundamentals-export-rib
```

## Security lens

- An overly broad export policy (or redistributing connected routes without a prefix-set) leaks internal infrastructure prefixes like `10.0.12.0/31` — or worse, another provider's routes (a route leak).
- Advertising point-to-point peering links exposes router interfaces directly to remote scanning and Distributed Denial of Service (DDoS) attacks.
- Notice it: audit outbound announcements with `show network-instance default protocols bgp neighbor 10.0.12.1 advertised-routes ipv4`.
- Stop it: always pair `export-policy` with explicit `exact` prefix-sets and `default-action policy-result reject` (and valley-free export policies in `bgp-policy-communities-valley-free`).

## Further consideration

1. Why did we explicitly exclude `10.0.12.0/31` from `export-local`? What happens to an Internet Service Provider's (ISP's) routing table and attack surface when operators advertise point-to-point peering links into BGP?
2. How does packing multiple NLRIs into one `UPDATE` message depend on path attributes, and what happens to `UPDATE` packing when you attach a different community or Multi-Exit Discriminator (MED) to one prefix?

## Reference

- [RFC 4271 §3.2, §4.3, §5.1, §9](https://www.rfc-editor.org/rfc/rfc4271#section-3.2): BGP RIB model, UPDATE messages, well-known mandatory attributes, and loop detection
- [RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212#section-4): default eBGP export-reject behavior without explicit policy
- [Nokia SR Linux 25.10 BGP & Routing Policy Documentation](https://documentation.nokia.com/srlinux/): `prefix-set`, `routing-policy`, and `export-policy` evaluation
