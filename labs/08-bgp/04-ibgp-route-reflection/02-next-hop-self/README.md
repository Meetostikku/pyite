# Fixing reachability with next-hop-self and iBGP split horizon

## Scenario

All three Provider Edge (PE) routers (`pe1`, `pe2`, `pe3`) now have `Established` Internal Border Gateway Protocol (iBGP) sessions to `rr1` inside Autonomous System (AS) 65000, but `rr1` marks `ce1`'s and `ce3`'s prefixes `inaccessible` because their external `NEXT_HOP` addresses are absent from Intermediate System to Intermediate System (IS-IS). In this lab you rewrite those next hops with `next-hop-self` — and immediately run into the iBGP split-horizon rule.

| Node | Role / AS | Loopback | iBGP peer |
|---|---|---|---|
| `rr1` | Route reflector, AS 65000 | `10.255.0.10/32` | `pe1`, `pe2`, `pe3` (`CLIENTS`) |
| `pe1`, `pe2`, `pe3` | PEs, AS 65000 | `10.255.0.1/32`, `.2/32`, `.3/32` | `rr1` (`10.255.0.10`, peer-group `RR`) |

## Concepts for this lab

In the previous lab (`bgp-ibgp-route-reflection-loopback-nexthop`), `pe1` and `pe3` sent customer routes over loopback iBGP to `rr1` while preserving their external External BGP (eBGP) `NEXT_HOP` addresses (`172.31.1.1`, `172.31.3.1`), causing `rr1` to mark them `inaccessible`. This lab introduces two core iBGP mechanisms: **`next-hop-self`** and **iBGP split horizon** (see `bgp-reading-ibgp-and-best-path` for the full picture).

**How `next-hop-self` fixes reachability.** You have two ways to make an external `NEXT_HOP` reachable inside an AS: advertise every external customer `/31` into IS-IS as a passive interface, or configure `next-hop-self` on the border router. Carrying external `/31` links in the Interior Gateway Protocol (IGP) bloats the link-state database and exposes customer-facing interfaces to internal reachability. Instead, `next-hop-self` tells `pe1` to replace `172.31.1.1` with its own iBGP loopback (`10.255.0.1`) whenever it advertises an eBGP-learned or locally originated route into iBGP.

Trace the resulting **recursive IGP lookup** on `rr1`: when `172.16.1.1/32` arrives with `NEXT_HOP = 10.255.0.1`, `rr1` looks up `10.255.0.1/32` in IS-IS, finds it via `10.1.1.0` out `eth1` at IS-IS metric `110` (`100` for the `rr1–pe1` link plus `10` for `pe1`'s loopback), and promotes the path to `valid, internal, best`. Crucially, standard `next-hop-self` leaves iBGP-learned routes untouched so a Route Reflector never hijacks the data plane (rewriting iBGP routes requires `next-hop-self force`).

**Why iBGP split horizon blocks re-advertisement.** Even after `rr1` selects `172.16.1.1/32` as `best`, it refuses to advertise the prefix to `pe2` or `pe3`. Inside AS `65000`, `AS_PATH` does not change across iBGP hops — `172.16.1.1/32` still carries `[65101]` everywhere inside the AS — so `AS_PATH` cannot catch internal routing loops. If ordinary iBGP routers re-advertised iBGP routes freely, an update could circulate `pe1 → rr1 → pe2 → pe1` forever.

To guarantee loop freedom, **Request for Comments (RFC) 4271 §9.2** enforces the **iBGP split-horizon rule**: an iBGP speaker **never** re-advertises a route learned from one iBGP peer to another iBGP peer. Without Route Reflection, every router in an AS must maintain a direct iBGP session to every other router — a **full mesh** of `n(n-1)/2` sessions (`6` sessions for `4` routers, `190` for `20`, and `4,950` for `100`).

```mermaid
flowchart LR
  PE1["pe1 (iBGP)"] -->|"172.16.1.1/32<br/>NH=10.255.0.1"| RR1["rr1 (plain iBGP)"]
  RR1 -.->|"BLOCKED by<br/>iBGP split horizon"| PE3["pe3 (iBGP)"]
```

In `show bgp ipv4 unicast 172.16.1.1/32`, you see both effects side by side: `rr1` now prints `10.255.0.1 (metric 110)` and `valid, internal, best` (fixing reachability), yet still prints `Not advertised to any peer`, while `pe3` reports `% Network not in table` (proving split horizon). Notice that this split-horizon block is not a policy filter — even with wide-open iBGP policies, RFC 4271 §9.2 forbids `rr1` from relaying an iBGP-learned route to `pe2` or `pe3` until you explicitly lift split horizon with Route Reflection in the next lab.

## Before you start

- `bgp-ibgp-route-reflection-loopback-nexthop`: loopback Border Gateway Protocol (BGP) sessions and `NEXT_HOP` preservation.

## `next-hop-self` and the iBGP split-horizon rule

`neighbor RR next-hop-self` tells `pe1` to rewrite `NEXT_HOP` on External Border Gateway Protocol (eBGP) routes before sending them into iBGP: instead of `172.31.1.1`, `pe1` writes its own iBGP source address, `10.255.0.1`. Every router in AS 65000 already reaches `10.255.0.1/32` via IS-IS, so the route becomes valid across the backbone without adding customer links to the Interior Gateway Protocol (IGP).

Even after `rr1` marks `172.16.1.1/32` valid and best, it still will **not** pass the route to `pe2` or `pe3`. Inside AS 65000, every router shares AS `65000`, so `AS_PATH` cannot catch internal loops. To guarantee loop freedom, **Request for Comments (RFC) 4271 §9.2** enforces the **iBGP split-horizon rule**:

> A BGP speaker **shall not** re-advertise a route learned from an internal (iBGP) peer to any other internal (iBGP) peer.

Without route reflection, every router in AS 65000 would need a direct iBGP session to every other router — a **full mesh** of `n(n-1)/2` sessions. Four routers need `6` sessions; 100 routers need `4,950`.

```show
title: next-hop-self makes the route valid on rr1, but iBGP split horizon blocks re-advertisement
text: After Task 1, pe1 rewrites NEXT_HOP to 10.255.0.1 so rr1 accepts the path as best — yet rr1 refuses to advertise an iBGP route to pe2 or pe3.
simulate:
  - {from: pe1, to: rr1, label: "UPDATE 172.16.1.1/32 NH=10.255.0.1", at: 0, color: "#2b8a3e"}
  - {from: pe3, to: rr1, label: "UPDATE 172.16.3.1/32 NH=10.255.0.3", at: 0.4, color: "#2b8a3e"}
```

**Predict:** After enabling `next-hop-self` on the PEs, what will `rr1` show for `172.16.1.1/32` — and what will `pe3` show for the same prefix?

**Task 1.** On `pe1`, `pe2`, and `pe3`, enable `next-hop-self` for the `RR` peer-group under `address-family ipv4 unicast` (Internet Protocol version 4 (IPv4)):

```on:pe1
configure terminal
router bgp 65000
 address-family ipv4 unicast
  neighbor RR next-hop-self
 exit-address-family
exit
end
```

```on:pe2
configure terminal
router bgp 65000
 address-family ipv4 unicast
  neighbor RR next-hop-self
 exit-address-family
exit
end
```

```on:pe3
configure terminal
router bgp 65000
 address-family ipv4 unicast
  neighbor RR next-hop-self
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     address-family ipv4 unicast
      neighbor RR next-hop-self
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
```

Check `172.16.1.1/32` on both `rr1` and `pe3`:

```on:rr1
show bgp ipv4 unicast 172.16.1.1/32
```

```on:pe3
show bgp ipv4 unicast 172.16.1.1/32
```

On `rr1`, the next hop is now `10.255.0.1 (metric 110)` and the path is `valid, internal, best` — yet look at `Not advertised to any peer`, and `pe3` returns `% Network not in table`:

```text
BGP routing table entry for 172.16.1.1/32, version 5
Paths: (1 available, best #1, table default)
  Not advertised to any peer
  65101
    10.255.0.1 (metric 110) from 10.255.0.1 (10.255.0.1)
      Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
```

Notice the two key changes on `rr1`: `(metric 110)` is the recursive IS-IS cost to reach `10.255.0.1` (`100` for the `rr1–pe1` link plus `10` for `pe1`'s loopback), promoting the path to `valid, internal, best`. Yet `Not advertised to any peer` proves split horizon is still blocking `rr1` from passing an iBGP route to `pe2` or `pe3`.

### What happened

`next-hop-self` fixed next-hop resolution: `rr1` resolved `10.255.0.1` via IS-IS (`metric 110`: link cost `100` plus `pe1`'s loopback cost `10`) and promoted `172.16.1.1/32` to `best`. Yet `rr1` sent zero updates to `pe2` or `pe3` because RFC 4271 §9.2 forbids an ordinary iBGP speaker from re-advertising an iBGP route to another iBGP peer.

<details class="deeper"><summary>Going deeper: next-hop-self vs next-hop-self force across vendors</summary>

In Free Range Routing (FRR) 10.4, `neighbor <peer> next-hop-self` rewrites `NEXT_HOP` only for eBGP-learned and locally originated routes; rewriting iBGP/reflected routes requires `next-hop-self force`. In Nokia SR Linux 25.10, `next-hop-self true` likewise applies to eBGP routes, while forcing a Route Reflector (RR) to rewrite next hops on reflected Virtual Private Network (VPN) or Ethernet Virtual Private Network (EVPN) routes uses `next-hop-self-route-reflector`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ibgp-route-reflection-next-hop-self
```

## Security lens

- Leaving external customer peering subnets (`172.31.1.0/31`) out of the IGP shrinks your internal attack surface: external interfaces are not reachable from inside the backbone by default.
- Conversely, mistakenly forcing `next-hop-self` on a Route Reflector drags all customer data-plane traffic onto the control-plane box, turning a misconfiguration into a self-inflicted Denial of Service (DoS).
- Notice it: inspect the `Next Hop` field in `show bgp ipv4 unicast 172.16.1.1/32` to confirm it points to the ingress PE (`10.255.0.1`), never the RR.
- Stop it: apply `next-hop-self` only on edge PEs facing iBGP, never `next-hop-self force` on a dedicated Route Reflector.

## Further consideration

1. Suppose `pe1` and `pe3` had a direct iBGP session to each other (without `pe2`), and both used `next-hop-self`. Both `pe1` and `pe3` would install each other's customer prefixes — yet would `ce1` be able to ping `ce3`? Trace what `pe2` does when a packet for `172.16.3.1` arrives.
2. Why does the number of iBGP sessions in a full mesh grow as `n(n-1)/2`, and what operational problems appear when you add a single new PE to a 50-router full mesh?

## Reference

- [RFC 4271 §5.1.3, §9.1.2.1, §9.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.2): `NEXT_HOP` resolvability and the iBGP split-horizon rule
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `next-hop-self` and `next-hop-self force`
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `next-hop-self` behavior
