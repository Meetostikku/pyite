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

That misconfiguration is a **Request for Comments (RFC) 7908 Type 1 route leak** ("hairpin turn"). If `peer` sends traffic for `203.0.113.0/24` (`transit`) through `isp`, `isp` pays its transit provider to carry traffic between two networks that pay `isp` nothing — and often saturates its own links in the process.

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

Re-advertising a route learned from a peer or transit provider to another peer or transit provider is a **Request for Comments (RFC) 7908 Type 1 route leak** ("hairpin turn"). The **Gao–Rexford valley-free rule** follows the money: only propagate a route when **at least one end is a paying customer**. Routes may climb "up" from customer to transit and descend "down" from transit to customer, never dip down into your AS and climb back up to another peer or transit provider:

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

```show
title: Valley-free route propagation across AS65001
text: Customer routes propagate to peer and transit; peer and transit routes propagate ONLY to cust — never to each other.
live: {link: "isp:e1-3", filter: "tcp port 179", match: UPDATE, label: "UPDATE (withdraw leaks)", color: "#2b8a3e"}
simulate:
  - {from: cust, to: isp, label: "65001:100 (cust)", at: 0, color: "#2b8a3e"}
  - {from: isp, to: peer, label: "Export 65001:100 to peer", at: 0.9, color: "#2b8a3e"}
  - {from: isp, to: transit, label: "Export 65001:100 to transit", at: 1.0, color: "#2b8a3e"}
  - {from: transit, to: isp, label: "65001:300 (transit)", at: 2.0, color: "#e8590c"}
  - {from: isp, to: cust, label: "Export 65001:300 ONLY to cust", at: 2.9, color: "#e8590c"}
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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

`peer` no longer has `203.0.113.0/24` (or any `10.0.x.0/31` link), `transit` no longer has `192.168.2.0/24`, and `cust` still has both `192.168.2.0/24` and `203.0.113.0/24`.

### What happened

`isp` re-ran each peer's export policy against `Loc-RIB` (Local Routing Information Base) and sent BGP `UPDATE` withdrawals for every route that no longer matched. `peer` and `transit` are now isolated from each other across AS 65001 (valley-free), while `h1 ↔ h2` stays up because customer (`65001:100`) ↔ peer (`65001:200`) is a valid path.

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
