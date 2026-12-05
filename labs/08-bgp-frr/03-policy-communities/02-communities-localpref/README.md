# Tagging relationships with Standard Communities and Gao–Rexford LOCAL_PREF

## Scenario

`isp` (Free Range Routing (FRR), Autonomous System (AS) 65001) now filters unauthorized prefixes from `cust` (AS 65100) and third-party leaks from `peer` (AS 65200) at ingress. However, `isp` still treats customer, peer, and `transit` (AS 65300) routes equally, so `198.51.200.0/24` has no business preference between free peering and paid transit. In this lab you tag every inbound route with a standard Border Gateway Protocol (BGP) community and set Gao–Rexford Local Preference (`LOCAL_PREF`).

| Relationship | Neighbor | Ingress community | `LOCAL_PREF` |
|---|---|---|---|
| Customer | `cust` (`10.0.1.1`, AS 65100) | `65001:100` | `200` |
| Peer | `peer` (`10.0.2.1`, AS 65200) | `65001:200` | `150` |
| Transit | `transit` (`10.0.3.1`, AS 65300) | `65001:300` | `100` |

## Concepts for this lab

With unauthorized prefixes filtered at ingress (`bgp-policy-communities-ingress-filters-frr`), `isp` now needs a scalable way to encode two business decisions: **which path to prefer outbound**, and **which routes are allowed to be exported later**. Listing every customer prefix inside every export policy on every router breaks down as soon as a network grows beyond a handful of peers.

**Standard BGP Communities** (Request for Comments (RFC) 1997, Attribute Type `8`, optional transitive) decouple ingress classification from egress policy. A standard community is a 32-bit tag written as `16-bit ASN : 16-bit value` (such as `65001:100`). You stamp the tag **once at ingress** where you know the neighbor's business role, and every downstream router and export policy simply matches the tag.

Three operational rules keep communities safe and predictable:

- **Use `additive`:** Always append communities (`set community ... additive` on FRR and Cisco) rather than replacing them, or you will accidentally wipe existing customer tags such as `no-export`.
- **Transitivity and defaults:** Because `COMMUNITIES` is optional transitive, FRR propagates communities across both Internal BGP (iBGP) and External BGP (eBGP) by default (unlike classic Cisco Internetwork Operating System (IOS), which strips them unless `send-community` is enabled).
- **Ingress scrubbing:** In production, always strip inbound communities matching your own Autonomous System Number (ASN) (`65001:*`) on untrusted eBGP sessions before stamping your own tags, so a peer cannot spoof `65001:100` (customer) and trick your export policies.

At the same ingress step, `isp` applies **Gao–Rexford commercial economics** using `LOCAL_PREF` (Step 1 of the decision waterfall): prefer paying **customers** (`LOCAL_PREF 200`, `65001:100`) over settlement-free **peers** (`150`, `65001:200`) over paid **transit** (`100`, `65001:300`). Why does commercial preference sit above `AS_PATH` length? Because sending traffic to a paying customer generates revenue and sending it to a peer is free, whereas sending it to transit costs money per Megabit per second (Mbps) — even if transit happens to have a shorter `AS_PATH`.

Trace `198.51.200.0/24`: it arrives from both `peer` (free) and `transit` (paid). Stamping `150` vs `100` steers outbound traffic over `peer` while leaving `transit` valid in `Loc-RIB` as an automatic failover backup if the peering link ever drops.

In FRR's `show bgp ipv4 unicast 198.51.200.0/24`, look for `localpref 150` and `Community: 65001:200` on the path marked `best (Local Pref)`, and `localpref 100` with `Community: 65001:300` on `transit`'s backup path. See `bgp-reading-policy-and-communities` for the full community architecture.

## Before you start

- `bgp-policy-communities-ingress-filters-frr`: ingress prefix lists and AS-path regular expressions.

## Standard Communities and Gao–Rexford `LOCAL_PREF`

Hard-coding customer and peer prefix lists into every **export** policy on every border router breaks down fast: adding one new customer would require editing dozens of routers. Instead, operators stamp every incoming route **once at ingress** with a **BGP community** (Request for Comments (RFC) 1997) — a tag written `ASN:VALUE` (using your Autonomous System Number (ASN)) — and set its economic priority (`LOCAL_PREF`) at the same time.

Think of airport baggage tags: check-in prints one sticker saying where a bag came from, and every sorting belt downstream reads the sticker instead of checking the passenger manifest. The analogy stops at trust: BGP communities travel between ASes automatically, so an untrusted neighbor could pre-stamp your own tags unless you strip your ASN's communities on ingress.

Take `198.51.200.0/24`: it arrives from both `peer` (settlement-free, zero per Megabit per second (Mbps)) and `transit` (paid upstream). Stamping `cust` with `65001:100` (`LOCAL_PREF 200`), `peer` with `65001:200` (`150`), and `transit` with `65001:300` (`100`) implements Gao–Rexford economics: always prefer customer > peer > transit, while keeping `transit` as a valid backup.

```show
title: Ingress relationship tagging and Gao-Rexford LOCAL_PREF
text: After Task 1, isp stamps 65001:100/200/300 and sets LOCAL_PREF 200 > 150 > 100 so 198.51.200.0/24 prefers peer over transit.
simulate:
  - {from: cust, to: isp, label: "cust → tag 65001:100, LP 200", at: 0, color: "#2b8a3e"}
  - {from: peer, to: isp, label: "peer → tag 65001:200, LP 150", at: 0.5, color: "#1c7ed6"}
  - {from: transit, to: isp, label: "transit → tag 65001:300, LP 100", at: 1.0, color: "#e8590c"}
```

Look at `198.51.200.0/24` on `isp` first:

```on:isp
show bgp ipv4 unicast 198.51.200.0/24
```

```text
  65200
    10.0.2.1 from 10.0.2.1 (10.255.0.3)
      Origin IGP, metric 0, valid, external, best (Older Path)
  65300
    10.0.3.1 from 10.0.3.1 (10.255.0.4)
      Origin IGP, metric 0, valid, external
```

Both paths are one AS long, with equal everything, so FRR fell all the way through to `Older Path` (RFC 5004: keep the eBGP path that has been up longest). Today that happens to be `peer`, but only by luck: if the `peer` session flapped, `transit`'s path would become the older one and win, and you'd pay for traffic you could send for free.

**Predict:** Once `LOCAL_PREF` is `150` on `peer` and `100` on `transit`, which neighbor will `isp` choose for `198.51.200.0/24`, and what reason will FRR print after `best`?

**Task 1.** On `isp`, add the community tag and the Gao–Rexford `local-preference` to sequence `10` of `import-cust` and `import-peer` (the filters you built in the previous lab), and give `import-transit` a `permit 10` that does the same in place of its catch-all `permit 100`:

```on:isp
configure terminal
route-map import-cust permit 10
 set local-preference 200
 set community 65001:100 additive
exit
route-map import-peer permit 10
 set local-preference 150
 set community 65001:200 additive
exit
route-map import-transit permit 10
 set local-preference 100
 set community 65001:300 additive
exit
no route-map import-transit permit 100
end
```

`route-map import-cust permit 10` reopens the existing sequence: its `match ip address prefix-list cust-prefixes` stays, and the two `set` lines are added beside it. A `set` runs only for routes the sequence permits, so the tag lands only on routes that passed the filter. `set local-preference 100` on `transit` looks redundant (it is the default), but writing it down makes the policy say what it means.

Inspect `198.51.200.0/24` and `192.168.1.0/24` on `isp`, and list everything tagged as a peer route:

```on:isp
show bgp ipv4 unicast 198.51.200.0/24
show bgp ipv4 unicast 192.168.1.0/24
show bgp ipv4 unicast community 65001:200
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 198.51.200.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 198.51.200.0/24 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

On `198.51.200.0/24`, `peer` (`10.0.2.1`) now wins with `localpref 150` and `Community: 65001:200`, and the reason is `Local Pref`; `transit` (`10.0.3.1`, `localpref 100`, `65001:300`) stays valid as the backup:

```text
  65200
    10.0.2.1 from 10.0.2.1 (10.255.0.3)
      Origin IGP, metric 0, localpref 150, valid, external, best (Local Pref)
      Community: 65001:200
  65300
    10.0.3.1 from 10.0.3.1 (10.255.0.4)
      Origin IGP, metric 0, localpref 100, valid, external
      Community: 65001:300
```

The customer local area network (`192.168.1.0/24`) carries the customer tag and the highest preference:

```text
  65100
    10.0.1.1 from 10.0.1.1 (10.255.0.2)
      Origin IGP, metric 0, localpref 200, valid, external, best (First path received)
      Community: 65001:100
```

(`First path received` just means there was only one path to choose from.) The community filter in the last command is how operators audit a policy: `show bgp ipv4 unicast community 65001:200` lists exactly the routes tagged as peer routes, `192.168.2.0/24` and `198.51.200.0/24`, both with `LocPrf 150`:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.2.0/24   10.0.2.1                 0    150      0 65200 i
 *>  198.51.200.0/24  10.0.2.1                 0    150      0 65200 i
```

### What happened

Every route entering AS 65001 now carries both its relationship tag (`65001:100`, `65001:200`, or `65001:300`) and its commercial preference. `isp` automatically sends `198.51.200.0/24` traffic over free peering instead of paid transit — and if `peer` fails, `transit`'s backup path (`LocalPref 100`) takes over seamlessly.

<details class="deeper"><summary>Going deeper: RFC 1997 wire format and send-community defaults</summary>

The BGP `COMMUNITIES` attribute (RFC 1997, attribute type `8`) is an **optional, transitive** list of 32-bit values: 16 bits for the operator's ASN (`65001`) and 16 bits for the value. Free Range Routing (FRR) 10.4 sends standard, extended, and large communities to every neighbor by default (`no neighbor X send-community` turns one type off), and so does Nokia SR Linux 25.10 — unlike classic Cisco Internetwork Operating System (IOS), which strips them unless `neighbor send-community both` is configured.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-policy-communities-communities-localpref-frr
```

## Security lens

- Because `COMMUNITIES` is transitive, an external peer can spoof your internal customer tag (`65001:100`) on a route it sends over a peering port, tricking your export policies into leaking it to transit.
- Notice it: inspect inbound communities with `show bgp ipv4 unicast 198.51.200.0/24`, or list everything carrying one tag with `show bgp ipv4 unicast community 65001:100`.
- Stop it: scrub all inbound communities matching your own ASN (`65001:*`) at every eBGP border before stamping your own relationship tags; in FRR, a `bgp community-list expanded` matching `^65001:` and `set comm-list <name> delete` in the inbound route-map do it.

## Further consideration

1. Why must an Internet Service Provider (ISP) scrub inbound communities matching its own ASN (`65001:*`) *except* explicitly documented customer-signaling action codes?
2. Why does Gao–Rexford economics place customer routes above peer routes and peer routes above transit routes, even when a transit path has a shorter `AS_PATH`?

## Reference

- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997): BGP Communities Attribute
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#communities-attribute): communities, `set community ... additive`, and community lists
