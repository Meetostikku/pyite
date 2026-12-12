# Valley-free export policies (stopping the route leak)

## Scenario

`isp` (FRRouting (FRR), Autonomous System (AS) 65001) now stamps every inbound route with its relationship community (`65001:100` for `cust`, `65001:200` for `peer`, `65001:300` for `transit`). Yet `isp`'s export policies still accept everything, so `isp` is leaking `peer` routes to `transit` and `transit` routes to `peer` — paying its upstream to carry traffic between two networks that pay `isp` nothing. In this lab you replace those wide-open exports with valley-free community policies.

| Export policy | Advertise to | Allowed communities | Blocked |
|---|---|---|---|
| `export-to-cust` | `cust` (AS 65100) | `65001:100`, `65001:200`, `65001:300` | Anything untagged |
| `export-to-peer` | `peer` (AS 65200) | `65001:100` only | Peer and transit routes |
| `export-to-transit` | `transit` (AS 65300) | `65001:100` only | Peer and transit routes |

## Concepts for this lab

In the previous lab (`bgp-policy-communities-communities-localpref-frr`), `isp` tagged every inbound route with its relationship community (`65001:100` customer, `65001:200` peer, `65001:300` transit) and set Gao–Rexford `LOCAL_PREF`. Yet `isp`'s export policies still advertise every route to every neighbor — meaning `isp` is advertising `peer`'s routes to `transit` and `transit`'s routes to `peer`.

That misconfiguration is a **route leak** as Request for Comments (RFC) 7908 classifies them: `transit`'s routes sent to `peer` are a Type 3 leak, and `peer`'s routes sent to `transit` a Type 4 leak. If `peer` sends traffic for `203.0.113.0/24` (`transit`) through `isp`, `isp` pays its transit provider to carry traffic between two networks that pay `isp` nothing — and often saturates its own links in the process.

The **Gao–Rexford valley-free rule** prevents this by following the money: **propagate a route only when at least one end of the transaction is a paying customer**. Think of the Internet hierarchy as elevation — customer-to-provider climbs "up", peer-to-peer crosses "flat", and provider-to-customer descends "down". A valid path may climb up, cross at most one peering link, and descend down, but never dip into an AS and climb back up to another peer or transit provider.

Trace the resulting export matrix on `isp` using the tags from the previous lab:

- **Customer routes (`65001:100`, e.g., `192.168.1.0/24`):** Advertised to `peer` and `transit` (customers pay `isp` for global reachability).
- **Peer routes (`65001:200`, e.g., `192.168.2.0/24`) and transit routes (`65001:300`, e.g., `203.0.113.0/24`):** Advertised **only** to `cust`, never to each other.
- **Untagged routes (for example, `isp`'s own `10.0.1.0/31`–`10.0.3.0/31` links, if someone later adds `redistribute connected`):** Match no community sequence and automatically hit the route-map's implicit deny.

Because every route is already colored at ingress, `export-to-peer` and `export-to-transit` need only one `permit` sequence (matching community list `comm-cust`) plus the implicit deny, while `export-to-cust` permits all three (`comm-cust`, `comm-peer`, `comm-transit`) so `cust` receives the full routing table it pays for. Adding a hundred new customers or peers later requires zero changes to any export policy — you simply assign the new neighbor to the right import policy so its routes receive the matching community tag.

When you change the export route-maps, `isp` re-evaluates `Loc-RIB` against each neighbor's `Adj-RIB-Out`, computes the diff, and sends incremental Border Gateway Protocol (BGP) `UPDATE` withdrawals (not delayed by the Minimum Route Advertisement Interval (MRAI), which is 0 s by default on FRR) without resetting Transmission Control Protocol (TCP). In `show bgp ipv4 unicast` afterward, `203.0.113.0/24` disappears from `peer`, `192.168.2.0/24` disappears from `transit`, both remain on `cust`, and end-to-end forwarding between `h1` and `h2` keeps working because customer-to-peer is a valid valley-free path. Note that community-driven export policy enforces valley-free behavior locally; RFC 9234 (`inet-route-leaks`) adds protocol-level protection across AS boundaries. See `bgp-reading-policy-and-communities` for the full economic model.

## Before you start

- `bgp-policy-communities-communities-localpref-frr`: standard Border Gateway Protocol (BGP) communities and Gao–Rexford `LOCAL_PREF`.

## The Gao–Rexford valley-free rule

Re-advertising a route learned from a peer or transit provider to another peer or transit provider is a **route leak** (RFC 7908 Types 1 to 4, depending on the two relationships; provider to provider is the Type 1 "hairpin turn"). The **Gao–Rexford valley-free rule** follows the money: only propagate a route when **at least one end is a paying customer**. Routes may climb "up" from customer to transit and descend "down" from transit to customer, never dip down into your AS and climb back up to another peer or transit provider:

```mermaid
flowchart TD
  T["transit (AS65300)"]
  I["isp (AS65001)"]
  P["peer (AS65200)"]
  C["cust (AS65100)"]
  C <-->|"all routes (65001:100/200/300)"| I
  I <-->|"cust only (65001:100)"| T
  I <-->|"cust only (65001:100)"| P
```

Because every route was colored at ingress, each export route-map is just one to three `permit` sequences matching community lists, with the implicit deny behind them. For example, `export-to-peer` matches only community list `comm-cust` (`65001:100`), so `192.168.1.0/24` goes to `peer` while `203.0.113.0/24` (`65001:300`) and anything untagged are automatically denied.

Step through all three export policies, route by route, once Task 1 is in place:

```show
title: Three export policies, one rule
text: Simulated. Which tagged routes each neighbor receives after Task 1.
tables:
  "isp: export result":
    columns: [route, tag, cust, peer, transit]
    rows: []
simulate:
  - caption: cust's 192.168.1.0/24 carries 65001:100. A paying customer's route goes up to peer and transit.
    send:
      - {from: isp, to: peer, label: "192.168.1.0/24", color: "#2b8a3e"}
      - {from: isp, to: transit, label: "192.168.1.0/24", color: "#2b8a3e"}
    tables: {"isp: export result": {set: [["192.168.1.0/24", "65001:100", "-", sent, sent]]}}
  - caption: transit's 203.0.113.0/24 carries 65001:300. It goes down to cust, but export-to-peer accepts only 65001:100, so peer doesn't get it.
    send:
      - {from: isp, to: cust, label: "203.0.113.0/24", color: "#1c7ed6"}
      - {from: isp, to: peer, label: "203.0.113.0/24", color: "#c92a2a", drop: "not 65001:100"}
    tables: {"isp: export result": {set: [["203.0.113.0/24", "65001:300", sent, "rejected", "-"]]}}
  - caption: peer's 192.168.2.0/24 carries 65001:200. It goes down to cust, never across to transit.
    send:
      - {from: isp, to: cust, label: "192.168.2.0/24", color: "#1c7ed6"}
      - {from: isp, to: transit, label: "192.168.2.0/24", color: "#c92a2a", drop: "not 65001:100"}
    tables: {"isp: export result": {set: [["192.168.2.0/24", "65001:200", sent, "-", "rejected"]]}}
  - caption: isp's own /31 links carry no tag at all, so the implicit deny keeps them away from peer and transit.
    tables: {"isp: export result": {set: [["10.0.x.0/31", none, "-", "rejected", "rejected"]]}}
```

Now follow two routes all the way through `isp`, in and out, to see the rule as a whole:

```show
title: Valley-free route propagation across AS65001
text: Customer routes propagate to peer and transit; peer and transit routes propagate ONLY to cust — never to each other.
live: {link: "isp:eth3", filter: "tcp port 179", match: UPDATE, label: "UPDATE (withdraw leaks)", color: "#2b8a3e"}
simulate:
  - caption: cust announces 192.168.1.0/24. import-cust tags it 65001:100 as it enters isp.
    send:
      - {from: cust, to: isp, label: "65001:100 (cust)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65100"}, tag: [NLRI]}
    ports: {isp:eth1: {text: "tag 65001:100", tone: ok}}
  - caption: export-to-peer and export-to-transit both permit 65001:100, so the customer's route goes up to both. Carrying it earns isp money from cust.
    send:
      - {from: isp, to: peer, label: "Export 65001:100 to peer", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: 65001 65100}, tag: [NLRI, AS_PATH]}
      - {from: isp, to: transit, label: "Export 65001:100 to transit", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: 65001 65100}, tag: [NLRI, AS_PATH]}
  - caption: transit announces 203.0.113.0/24. import-transit tags it 65001:300.
    send:
      - {from: transit, to: isp, label: "65001:300 (transit)", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: "65300"}, tag: [NLRI]}
    ports: {isp:eth3: {text: "tag 65001:300", tone: info}}
  - caption: Only export-to-cust permits 65001:300, so the route goes down to cust and nowhere else. Sending it across to peer would make isp carry transit's traffic for free, a valley.
    send:
      - {from: isp, to: cust, label: "Export 65001:300 ONLY to cust", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001 65300}, tag: [NLRI, AS_PATH]}
      - {from: isp, to: peer, label: "203.0.113.0/24", color: "#c92a2a", drop: "not 65001:100"}
```

**Predict:** Which prefixes will disappear from `peer` and `transit` once the three community-driven export route-maps are in place — and will `h1` still be able to ping `h2`?

Before you change anything, look at what `peer` and `transit` learn from `isp`:

```on:peer
show bgp ipv4 unicast
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   10.0.2.0                               0 65001 65100 i
 *>  192.168.2.0/24   0.0.0.0                  0         32768 i
 *>  198.51.100.0/24  10.0.2.0                               0 65001 65100 i
 *>  198.51.101.0/24  10.0.2.0                               0 65001 65100 i
 *>  198.51.200.0/24  0.0.0.0                  0         32768 i
 *>  198.51.201.0/24  0.0.0.0                  0         32768 i
 *>  203.0.113.0/24   10.0.2.0                               0 65001 65300 i
```

```on:transit
show bgp ipv4 unicast
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   10.0.3.0                               0 65001 65100 i
 *>  192.168.2.0/24   10.0.3.0                               0 65001 65200 i
 *>  198.51.100.0/24  10.0.3.0                               0 65001 65100 i
 *>  198.51.101.0/24  10.0.3.0                               0 65001 65100 i
 *>  198.51.200.0/24  0.0.0.0                  0         32768 i
 *                    10.0.3.0                               0 65001 65200 i
 *>  203.0.113.0/24   0.0.0.0                  0         32768 i
```

Both leaks are live: `peer` reaches `transit`'s `203.0.113.0/24` through `isp` (`65001 65300`), and `transit` reaches `peer`'s `192.168.2.0/24` and `198.51.200.0/24` through `isp` (`65001 65200`). `isp` is the valley in the middle.

**Task 1.** On `isp`, define one standard community list per relationship tag, then replace each catch-all `permit 100` in the export route-maps with `permit` sequences that match those lists:

```on:isp
configure terminal
bgp community-list standard comm-cust seq 10 permit 65001:100
bgp community-list standard comm-peer seq 10 permit 65001:200
bgp community-list standard comm-transit seq 10 permit 65001:300
route-map export-to-cust permit 10
 match community comm-cust
exit
route-map export-to-cust permit 20
 match community comm-peer
exit
route-map export-to-cust permit 30
 match community comm-transit
exit
no route-map export-to-cust permit 100
route-map export-to-peer permit 10
 match community comm-cust
exit
no route-map export-to-peer permit 100
route-map export-to-transit permit 10
 match community comm-cust
exit
no route-map export-to-transit permit 100
end
```

`match community comm-cust` succeeds when the route carries **any** community the list permits; the route may carry others too. `export-to-cust` keeps three separate sequences so `show route-map export-to-cust` counts how many routes of each kind it sends.

A few seconds later (FRR's route-map delay plus the advertisement interval), inspect what `isp` now sends `transit`, and the BGP tables on `cust`, `peer`, and `transit`:

```on:isp
show bgp ipv4 unicast neighbors 10.0.3.1 advertised-routes
```

```on:cust
show bgp ipv4 unicast
```

```on:peer
show bgp ipv4 unicast
```

```on:transit
show bgp ipv4 unicast
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

`isp` now advertises only the customer's three prefixes to `transit`:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   0.0.0.0                       200      0 65100 i
 *>  198.51.100.0/24  0.0.0.0                       200      0 65100 i
 *>  198.51.101.0/24  0.0.0.0                       200      0 65100 i

Total number of prefixes 3
```

This view shows each route as `isp` holds it before the outbound update is built, so `LocPrf 200` and next hop `0.0.0.0` ("myself") appear here; on the wire, `LOCAL_PREF` is stripped at the eBGP border and the next hop becomes `10.0.3.0`. On the neighbors:

```text
peer:
 *>  192.168.1.0/24   10.0.2.0                               0 65001 65100 i
 *>  192.168.2.0/24   0.0.0.0                  0         32768 i
 *>  198.51.100.0/24  10.0.2.0                               0 65001 65100 i
 *>  198.51.101.0/24  10.0.2.0                               0 65001 65100 i
 *>  198.51.200.0/24  0.0.0.0                  0         32768 i
 *>  198.51.201.0/24  0.0.0.0                  0         32768 i

transit:
 *>  192.168.1.0/24   10.0.3.0                               0 65001 65100 i
 *>  198.51.100.0/24  10.0.3.0                               0 65001 65100 i
 *>  198.51.101.0/24  10.0.3.0                               0 65001 65100 i
 *>  198.51.200.0/24  0.0.0.0                  0         32768 i
 *>  203.0.113.0/24   0.0.0.0                  0         32768 i

cust:
 *>  192.168.1.0/24   0.0.0.0                  0         32768 i
 *>  192.168.2.0/24   10.0.1.0                               0 65001 65200 i
 *>  198.18.99.0/24   0.0.0.0                  0         32768 i
 *>  198.51.100.0/24  0.0.0.0                  0         32768 i
 *>  198.51.101.0/24  0.0.0.0                  0         32768 i
 *>  198.51.200.0/24  10.0.1.0                               0 65001 65200 i
 *>  203.0.113.0/24   10.0.1.0                               0 65001 65300 i
```

`peer` no longer has `203.0.113.0/24`, `transit` no longer has `192.168.2.0/24` or the `65001 65200` copy of `198.51.200.0/24`, and `cust` still has both `192.168.2.0/24` and `203.0.113.0/24`. (`cust` still lists its own rogue `198.18.99.0/24`: that is its local `network` statement; `isp` simply refuses it.)

### What happened

`isp` re-ran each peer's export policy against `Loc-RIB` (Local Routing Information Base) and sent BGP `UPDATE` withdrawals for every route that no longer matched. `peer` and `transit` are now isolated from each other across AS 65001 (valley-free), while `h1 ↔ h2` stays up because customer (`65001:100`) ↔ peer (`65001:200`) is a valid path.

```show
title: Valley-free, and h1 still reaches h2
text: Simulated. The withdrawals Task 1 caused, then a ping that still works.
simulate:
  - caption: isp withdraws the leaked routes. peer loses transit's 203.0.113.0/24, and transit loses peer's 192.168.2.0/24.
    send:
      - {from: isp, to: peer, label: "WITHDRAW 203.0.113.0/24", color: "#c92a2a"}
      - {from: isp, to: transit, label: "WITHDRAW 192.168.2.0/24", color: "#c92a2a"}
  - caption: h1 pings h2. cust's route reached peer and peer's route reached cust, because one end, cust, is a paying customer.
    send:
      - {path: [h1, cust, isp, peer, h2], label: "echo dst 192.168.2.10", color: "#e8590c"}
      - {path: [h2, peer, isp, cust, h1], label: "reply dst 192.168.1.10", color: "#c2255c", at: 1.6}
  - caption: Traffic between transit and peer can no longer cross isp. Neither pays isp for it, so they must reach each other some other way.
    send: [{path: [transit, isp, peer], label: "dst 192.168.2.10", color: "#e8590c", drop: "no route"}]
```

<details class="deeper"><summary>Going deeper: reading a valley in an AS_PATH</summary>

You can check any path for a valley by writing the relationship of each hop beside it. Read the `AS_PATH` from right to left (origin first). Label each link **up** (customer → provider), **flat** (peer ↔ peer) or **down** (provider → customer). A path is valley-free when its labels have the shape:

`up* , flat? , down*`

That means zero or more ups, then at most one flat, then zero or more downs. Anything else, such as down then up, or flat then flat, is a valley.

Worked example with this lab's names. Before Task 1, `peer` receives `203.0.113.0/24` with `AS_PATH 65001 65300`:

| Hop (origin first) | Relationship | Label |
| --- | --- | --- |
| 65300 (`transit`) → 65001 (`isp`) | provider → customer | down |
| 65001 (`isp`) → 65200 (`peer`) | peer ↔ peer | flat |

Down then flat is a valley: `isp` carried a route learned from its provider to a peer, an RFC 7908 Type 3 leak. After Task 1, the only route `peer` hears from `isp` is `192.168.1.0/24`, `AS_PATH 65001 65100`: up (cust → isp), then flat (isp → peer). That is a valid shape.

The rule is local in practice. Each AS enforces it only on its own exports, by the tag set at import. No router can see the business relationships of the other ASes in a path, which is why a leak two hops away looks perfectly normal to you. Research datasets such as the Center for Applied Internet Data Analysis AS Relationships dataset infer them from public data.

</details>

<details class="deeper"><summary>Going deeper: what an export-policy change sends on the wire</summary>

On FRR and SR Linux, changing an export policy doesn't reset the session. The router re-runs the new policy over its `Loc-RIB` for that neighbor, compares the result with what it last sent (its `Adj-RIB-Out`), and sends only the difference:

- A route that the new policy rejects goes out as a **withdrawal**. For IPv4 unicast it sits in the Withdrawn Routes field of a BGP UPDATE message (RFC 4271 §4.3): just the prefix length and prefix, no attributes. `203.0.113.0/24` costs 4 bytes (1 length byte + 3 prefix bytes).
- A route that the new policy now accepts goes out as a normal advertisement with all its attributes.
- A route whose attributes changed (a different prepend, say) is simply re-advertised. The new copy replaces the old one, so no withdrawal is needed (an implicit withdraw).

RFC 4271 §9.2.1.1 applies the Minimum Route Advertisement Interval (MRAI) to withdrawals as well as advertisements.

Inbound changes are different: to apply a new **import** policy, the router needs the routes as the neighbor originally sent them. It either kept a copy (soft reconfiguration inbound, which costs memory) or asks the neighbor to send everything again with a Route Refresh message (RFC 2918). Outbound changes never need either, because the router already has everything in its own `Loc-RIB`.

On FRR, `bgp route-map delay-timer` sets how long bgpd waits before processing route-map changes, 5 seconds by default (`RMAP_DEFAULT_UPDATE_TIMER` in its source). FRR's MRAI is 0 by default (FRR BGP documentation), so the updates go out once that processing finishes.

</details>

```quiz
question: "After Task 1, why does `transit` no longer have `192.168.2.0/24`?"
choices:
  - text: "`peer` stopped announcing it"
    why: "`peer` still announces it, and `cust` still receives it through `isp`."
  - text: "It carries `65001:200` (peer), and `export-to-transit` accepts only `65001:100` (customer)"
    correct: true
    why: "A peer's route must not go up to a transit provider: neither end of that path is a paying customer."
  - text: "`transit`'s import policy rejected it"
    why: "The route never left `isp`; `isp` sent a withdrawal when its own export policy changed."
```

```quiz
question: "Does `h1` still reach `h2` after the valley-free policies?"
choices:
  - text: "Yes: the path is customer to peer, and one end is a paying customer"
    correct: true
    why: "`cust`'s routes go to `peer`, and `peer`'s routes go to `cust`, so both directions have a route."
  - text: "No: peer routes may only be sent to transit"
    why: "It's the other way round. Peer routes go only to customers."
  - text: "Only if `transit` carries the traffic"
    why: "Traffic goes `cust`–`isp`–`peer`; `transit` isn't on the path."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-policy-communities-valley-free-frr
```

## Security lens

- A single typo in an export policy turns a stub or regional Internet Service Provider (ISP) into a transit hair-pin, pulling global traffic onto links that cannot carry it and causing massive outages (RFC 7908).
- Notice it: audit advertised routes per neighbor with `show bgp ipv4 unicast neighbors 10.0.3.1 advertised-routes` on `isp`.
- Stop it: enforce community-driven valley-free exports that end in a deny (FRR's implicit one, or an explicit `route-map X deny 1000` so the intent is visible) and add protocol-level protection with RFC 9234 BGP Roles and the Only to Customer (`OTC`) attribute (`inet-route-leaks`).

## Further consideration

1. Suppose AS 65001 later adds a **second** settlement-free peer `peer2` (AS 65201) and a **second** customer `cust2` (AS 65101). How many lines of export policy on `isp` do you have to change to keep the whole network valley-free?
2. How does RFC 9234 (`OTC`, covered in `inet-route-leaks`) move valley-free leak prevention from manual export policies into the BGP protocol itself?

## Reference

- [RFC 7908](https://www.rfc-editor.org/rfc/rfc7908): Problem Definition and Classification of BGP Route Leaks
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#community-lists): community lists and `match community`
- [RFC 4271 §4.3, §9.2.1.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.2.1.1): withdrawals and MRAI
- [RFC 2918](https://www.rfc-editor.org/rfc/rfc2918): Route Refresh
- [Center for Applied Internet Data Analysis: AS relationships](https://www.caida.org/catalog/datasets/as-relationships/): inferred customer/peer/provider links
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `advertisement-interval` default 0, `soft-reconfiguration inbound`
- [FRR source, bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/master/bgpd/bgpd.h): `RMAP_DEFAULT_UPDATE_TIMER 5` (`bgp route-map delay-timer`)
