# Valley-free export policies (stopping the route leak)

## Scenario

`isp` (Nokia SR Linux, Autonomous System (AS) 65001) now stamps every inbound route with its relationship community (`65001:100` for `cust`, `65001:200` for `peer`, `65001:300` for `transit`). Yet `isp`'s export policies still accept everything, so `isp` is leaking `peer` routes to `transit` and `transit` routes to `peer` — paying its upstream to carry traffic between two networks that pay `isp` nothing. In this lab you replace those wide-open exports with valley-free community policies.

| Export policy | Advertise to | Allowed communities | Blocked |
|---|---|---|---|
| `export-to-cust` | `cust` (AS 65100) | `65001:100`, `65001:200`, `65001:300` | Internal `/31` links |
| `export-to-peer` | `peer` (AS 65200) | `65001:100` only | Peer and transit routes |
| `export-to-transit` | `transit` (AS 65300) | `65001:100` only | Peer and transit routes |

## Concepts for this lab

In the previous lab (`bgp-policy-communities-communities-localpref`), `isp` tagged every inbound route with its relationship community (`65001:100` customer, `65001:200` peer, `65001:300` transit) and set Gao–Rexford `LOCAL_PREF`. Yet `isp`'s export policies still advertise every route to every neighbor — meaning `isp` is advertising `peer`'s routes to `transit` and `transit`'s routes to `peer`.

That misconfiguration is a **route leak** as Request for Comments (RFC) 7908 classifies them: `transit`'s routes sent to `peer` are a Type 3 leak, and `peer`'s routes sent to `transit` a Type 4 leak. If `peer` sends traffic for `203.0.113.0/24` (`transit`) through `isp`, `isp` pays its transit provider to carry traffic between two networks that pay `isp` nothing — and often saturates its own links in the process.

The **Gao–Rexford valley-free rule** prevents this by following the money: **propagate a route only when at least one end of the transaction is a paying customer**. Think of the Internet hierarchy as elevation — customer-to-provider climbs "up", peer-to-peer crosses "flat", and provider-to-customer descends "down". A valid path may climb up, cross at most one peering link, and descend down, but never dip into an AS and climb back up to another peer or transit provider.

Trace the resulting export matrix on `isp` using the tags from the previous lab:

- **Customer routes (`65001:100`, e.g., `192.168.1.0/24`):** Advertised to `peer` and `transit` (customers pay `isp` for global reachability).
- **Peer routes (`65001:200`, e.g., `192.168.2.0/24`) and transit routes (`65001:300`, e.g., `203.0.113.0/24`):** Advertised **only** to `cust`, never to each other.
- **Untagged internal routes (e.g., `10.0.1.0/31`–`10.0.3.0/31`):** Match no community statement and automatically hit `default-action reject`.

Because every route is already colored at ingress, `export-to-peer` and `export-to-transit` need only one accept statement (`comm-cust`) plus `default-action reject`, while `export-to-cust` accepts all three (`comm-cust`, `comm-peer`, `comm-transit`) so `cust` receives the full routing table it pays for. Adding a hundred new customers or peers later requires zero changes to any export policy — you simply assign the new neighbor to the right import policy so its routes receive the matching community tag.

When you commit the tighter policies, `isp` re-evaluates `Loc-RIB` against each neighbor's `Adj-RIB-Out`, computes the diff, and sends incremental Border Gateway Protocol (BGP) `UPDATE` withdrawals (paced by Minimum Route Advertisement Interval (MRAI)) without resetting Transmission Control Protocol (TCP). In `show bgp ipv4 unicast` afterward, `203.0.113.0/24` disappears from `peer`, `192.168.2.0/24` disappears from `transit`, both remain on `cust`, and end-to-end forwarding between `h1` and `h2` keeps working because customer-to-peer is a valid valley-free path. Note that community-driven export policy enforces valley-free behavior locally; RFC 9234 (`inet-route-leaks`) adds protocol-level protection across AS boundaries. See `bgp-reading-policy-and-communities` for the full economic model.

## Before you start

- `bgp-policy-communities-communities-localpref`: standard Border Gateway Protocol (BGP) communities and Gao–Rexford `LOCAL_PREF`.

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

Because every route was colored at ingress, each export policy is just one to three statements matching communities with `default-action reject`. For example, `export-to-peer` matches only `comm-cust` (`65001:100`), so `192.168.1.0/24` goes to `peer` while `203.0.113.0/24` (`65001:300`) and `isp`'s own `/31` links (untagged) are automatically rejected.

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
  - caption: isp's own /31 links carry no tag at all, so default-action reject keeps them away from peer and transit.
    tables: {"isp: export result": {set: [["10.0.x.0/31", none, "-", "rejected", "rejected"]]}}
```

Now follow two routes all the way through `isp`, in and out, to see the rule as a whole:

```show
title: Valley-free route propagation across AS65001
text: Customer routes propagate to peer and transit; peer and transit routes propagate ONLY to cust — never to each other.
live: {link: "isp:e1-3", filter: "tcp port 179", match: UPDATE, label: "UPDATE (withdraw leaks)", color: "#2b8a3e"}
simulate:
  - caption: cust announces 192.168.1.0/24. import-cust tags it 65001:100 as it enters isp.
    send:
      - {from: cust, to: isp, label: "65001:100 (cust)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65100"}, tag: [NLRI]}
    ports: {isp:e1-1: {text: "tag 65001:100", tone: ok}}
  - caption: export-to-peer and export-to-transit both permit 65001:100, so the customer's route goes up to both. Carrying it earns isp money from cust.
    send:
      - {from: isp, to: peer, label: "Export 65001:100 to peer", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: 65001 65100}, tag: [NLRI, AS_PATH]}
      - {from: isp, to: transit, label: "Export 65001:100 to transit", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: 65001 65100}, tag: [NLRI, AS_PATH]}
  - caption: transit announces 203.0.113.0/24. import-transit tags it 65001:300.
    send:
      - {from: transit, to: isp, label: "65001:300 (transit)", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: "65300"}, tag: [NLRI]}
    ports: {isp:e1-3: {text: "tag 65001:300", tone: info}}
  - caption: Only export-to-cust permits 65001:300, so the route goes down to cust and nowhere else. Sending it across to peer would make isp carry transit's traffic for free, a valley.
    send:
      - {from: isp, to: cust, label: "Export 65001:300 ONLY to cust", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001 65300}, tag: [NLRI, AS_PATH]}
      - {from: isp, to: peer, label: "203.0.113.0/24", color: "#c92a2a", drop: "not 65001:100"}
```

**Predict:** Which prefixes will disappear from `peer` and `transit` once the three community-driven export policies are committed — and will `h1` still be able to ping `h2`?

**Task 1.** On `isp`, replace the permissive export policies with community-based valley-free policies (`export-to-cust`, `export-to-peer`, `export-to-transit`):

```on:isp
enter candidate
set / routing-policy policy export-to-cust statement 10 match bgp community-set comm-cust
set / routing-policy policy export-to-cust statement 10 action policy-result accept
set / routing-policy policy export-to-cust statement 20 match bgp community-set comm-peer
set / routing-policy policy export-to-cust statement 20 action policy-result accept
set / routing-policy policy export-to-cust statement 30 match bgp community-set comm-transit
set / routing-policy policy export-to-cust statement 30 action policy-result accept
set / routing-policy policy export-to-cust default-action policy-result reject
set / routing-policy policy export-to-peer statement 10 match bgp community-set comm-cust
set / routing-policy policy export-to-peer statement 10 action policy-result accept
set / routing-policy policy export-to-peer default-action policy-result reject
set / routing-policy policy export-to-transit statement 10 match bgp community-set comm-cust
set / routing-policy policy export-to-transit statement 10 action policy-result accept
set / routing-policy policy export-to-transit default-action policy-result reject
commit now
```

Wait 5 seconds for the Minimum Route Advertisement Interval (MRAI), then inspect the BGP tables on `cust`, `peer`, and `transit`:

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

`peer` no longer has `203.0.113.0/24` (or any `10.0.x.0/31` link), `transit` no longer has `192.168.2.0/24`, and `cust` still has both `192.168.2.0/24` and `203.0.113.0/24`.

#### Measured: the tables before and after, and the withdrawals

We ran Task 1 in this lab with a capture on `peer:eth1` and `transit:eth1`. Before the commit, `peer` held eleven routes. Five came from `isp` but belong to nobody `isp` is paid by: `isp`'s three link `/31`s, its loopback `10.255.0.1/32`, and `transit`'s `203.0.113.0/24`:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.0.1.0/31      10.0.2.0                               0 65001 i
 *>  10.0.2.0/31      10.0.2.0                               0 65001 i
 *>  10.0.3.0/31      10.0.2.0                               0 65001 i
 *>  10.255.0.1/32    10.0.2.0                               0 65001 i
 *>  192.168.1.0/24   10.0.2.0                               0 65001 65100 i
 *>  192.168.2.0/24   0.0.0.0                  0         32768 i
 *>  198.51.100.0/24  10.0.2.0                               0 65001 65100 i
 *>  198.51.101.0/24  10.0.2.0                               0 65001 65100 i
 *>  198.51.200.0/24  0.0.0.0                  0         32768 i
 *>  198.51.201.0/24  0.0.0.0                  0         32768 i
 *>  203.0.113.0/24   10.0.2.0                               0 65001 65300 i
```

`transit` had the same five `isp` routes, plus `peer`'s `192.168.2.0/24` and a second path to `198.51.200.0/24` with `AS_PATH 65001 65200`: the Type 4 leak.

About 0.4 s after the commit returned, `peer` received one `UPDATE` withdrawing all five at once:

```text
Update Message (2), length: 47
  Withdrawn routes:
    10.255.0.1/32
    10.0.2.0/31
    10.0.3.0/31
    10.0.1.0/31
    203.0.113.0/24
```

The withdrawal for `transit` came about 4 s later than `peer`'s (51 bytes: the same four `isp` routes plus `198.51.200.0/24` and `192.168.2.0/24`). Both arrived inside the 5-second MRAI, but don't read the gap as a fixed figure; it is one run. The byte count checks out: 19-byte header, 2-byte Withdrawn Routes Length, 24 bytes of prefixes (four of 5 bytes for the `/32` and `/31`s, which need all 4 address bytes, and 4 bytes for the `/24`), and a 2-byte Total Path Attribute Length of 0. `tcpdump` also prints `End-of-Rib Marker (empty NLRI)` under it; that is a misprint, as there are withdrawals in the message.

```figure
type: header
title: isp's withdrawal UPDATE to peer (47 bytes)
fields:
  - {name: Marker, bits: 128, value: "all ff", about: "BGP header, always all ones"}
  - {name: Length, bits: 16, value: 47, about: "Whole message"}
  - {name: Type, bits: 8, value: 2, about: "UPDATE"}
  - {name: Withdrawn Routes Length, bits: 16, value: 24, highlight: true, about: "4 × 5 bytes + 1 × 4 bytes"}
  - {name: Withdrawn Routes, bits: 192, value: "/32, 3 × /31, 203.0.113.0/24", highlight: true, about: "Length byte, then only the prefix bytes that length needs"}
  - {name: Total Path Attribute Length, bits: 16, value: 0, about: "No attributes, no new routes"}
```

50 ms after each withdrawal, `peer` and `transit` (both FRR) each sent `isp` a withdrawal of their own for the same prefixes. FRR had been advertising them back to `isp`, which drops them on receipt because its own `65001` is in the path; with the routes gone, FRR withdraws those copies too.

After the commit `peer` holds six routes (`192.168.1.0/24`, `198.51.100.0/24` and `198.51.101.0/24` from `cust`, plus its own three) and `transit` five. `transit` now has no route at all to `h2`: `ip route get 192.168.2.10` on `transit` answers `Network unreachable`. A ping from `h1` to `192.168.2.10` still gets both replies.

One more thing the capture shows: `peer`'s copy of `192.168.1.0/24` arrives with `Community: 65001:100`. `isp`'s relationship tag is an internal label, but nothing in this lab removes it on export, so `peer` can read how `isp` classifies the route. Whether to strip internal communities on export is a policy decision each network makes.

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
  - caption: Traffic between transit and peer can no longer cross isp. transit has no route for 192.168.2.0/24 any more, so its packets never leave it. Neither network pays isp for that traffic, so they must reach each other some other way.
    send: [{path: [transit, isp], label: "dst 192.168.2.10", color: "#e8590c", drop: "no route on transit"}]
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

On SR Linux the new policy takes effect at `commit`, and the withdrawals follow within the MRAI, 5 seconds by default (`minimum-advertisement-interval`; it covers withdrawals unless `rapid-withdrawal` is enabled, which it isn't by default).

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
labctl check bgp-policy-communities-valley-free
```

## Security lens

- A single typo in an export policy turns a stub or regional Internet Service Provider (ISP) into a transit hair-pin, pulling global traffic onto links that cannot carry it and causing massive outages (RFC 7908).
- Notice it: audit advertised routes per neighbor with `show network-instance default protocols bgp neighbor 10.0.3.1 advertised-routes ipv4` on `isp`.
- Stop it: enforce community-driven valley-free exports with `default-action reject` and add protocol-level protection with RFC 9234 BGP Roles and the Only to Customer (`OTC`) attribute (`inet-route-leaks`).

## Further consideration

1. Suppose AS 65001 later adds a **second** settlement-free peer `peer2` (AS 65201) and a **second** customer `cust2` (AS 65101). How many lines of export policy on `isp` do you have to change to keep the whole network valley-free?
2. How does RFC 9234 (`OTC`, covered in `inet-route-leaks`) move valley-free leak prevention from manual export policies into the BGP protocol itself?

## Reference

- [RFC 7908](https://www.rfc-editor.org/rfc/rfc7908): Problem Definition and Classification of BGP Route Leaks
- [Nokia SR Linux 25.10 Routing Policy Documentation](https://documentation.nokia.com/srlinux/): matching `community-set` in export policies
- [RFC 4271 §4.3, §9.2.1.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.2.1.1): withdrawals and MRAI
- [RFC 2918](https://www.rfc-editor.org/rfc/rfc2918): Route Refresh
- Live output from this lab (Dec 2026): `show bgp ipv4 unicast` on `peer`, `transit` and `cust` before and after Task 1; withdrawal UPDATEs captured on `peer:eth1` and `transit:eth1`; `ip route get` on `transit`
- [Center for Applied Internet Data Analysis: AS relationships](https://www.caida.org/catalog/datasets/as-relationships/): inferred customer/peer/provider links
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `minimum-advertisement-interval` default 5, `rapid-withdrawal` default false
