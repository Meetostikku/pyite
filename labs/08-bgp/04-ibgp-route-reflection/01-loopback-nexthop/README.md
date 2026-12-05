# Loopback iBGP sessions and the NEXT_HOP preservation rule

## Scenario

You operate transit backbone **Autonomous System (AS) 65000** running Free Range Routing (FRR) 10.4 across three Provider Edge (PE) routers (`pe1`, `pe2`, `pe3`) and one dedicated Route Reflector (RR) (`rr1`), with Customer Edge (CE) routers `ce1` (AS 65101) and `ce3` (AS 65103) already peering over External Border Gateway Protocol (eBGP). Intermediate System to Intermediate System (IS-IS) Level 2 is converged inside AS 65000 (metric `10` on `pe1–pe2–pe3`, metric `100` to `rr1`), but no Internal Border Gateway Protocol (iBGP) exists yet. Your job is to bring up loopback-sourced iBGP sessions to `rr1` and watch what happens to eBGP `NEXT_HOP` addresses.

| Node | Role / AS | Loopback | Interfaces |
|---|---|---|---|
| `rr1` | Route reflector, AS 65000 | `10.255.0.10/32` | `eth1` `10.1.1.1/31` → `pe1`, `eth2` `10.1.2.1/31` → `pe2`, `eth3` `10.1.3.1/31` → `pe3` |
| `pe1` | West PE, AS 65000 | `10.255.0.1/32` | `eth1` `10.1.1.0/31` → `rr1`, `eth2` `10.1.12.0/31` → `pe2`, `eth3` `172.31.1.0/31` → `ce1` |
| `pe2` | Transit PE, AS 65000 | `10.255.0.2/32` | `eth1` `10.1.2.0/31` → `rr1`, `eth2` `10.1.12.1/31` → `pe1`, `eth3` `10.1.23.0/31` → `pe3` |
| `pe3` | East PE, AS 65000 | `10.255.0.3/32` | `eth1` `10.1.3.0/31` → `rr1`, `eth2` `10.1.23.1/31` → `pe2`, `eth3` `172.31.3.0/31` → `ce3` |
| `ce1`, `ce3` | Customers, AS 65101 / 65103 | `172.16.1.1/32`, `.3.1/32` | `eth1` `172.31.1.1/31` → `pe1`, `172.31.3.1/31` → `pe3` |

## Concepts for this lab

Inside a single Autonomous System (AS), networks split routing into two layers. An Interior Gateway Protocol (IGP) such as Intermediate System to Intermediate System (IS-IS) or Open Shortest Path First (OSPF) carries only internal links and `/32` router **loopbacks**, converging fast on topology changes. **Internal BGP (iBGP)** runs on top between those loopbacks to carry external customer and Internet prefixes across the AS.

Why not simply redistribute external prefixes into IS-IS? Link-state IGPs flood every topology change to every router and recompute Shortest Path First (SPF) whenever a prefix flaps. Carrying hundreds of thousands of Internet routes inside IS-IS would overwhelm router Central Processing Units (CPUs) — and IGPs cannot carry BGP policy attributes such as `AS_PATH`, `LOCAL_PREF`, or communities. Keeping the IGP small and letting iBGP transport external prefixes solves both problems.

Unlike External BGP (eBGP), whose Transmission Control Protocol (TCP) port `179` sessions normally cross a single physical link with Internet Protocol (IP) Time to Live (TTL) `1`, iBGP peers are routinely multiple hops apart (using a default TTL of `255`). Peering between `/32` loopbacks keeps the TCP session alive even if a physical link fails, because IS-IS reroutes loopback packets over another path. Both ends must configure `update-source lo` (on SR Linux, `transport local-address <lo-ip>`): without it, `pe1` stamps its outgoing physical interface IP (`10.1.1.0`) as the TCP source when connecting to `10.255.0.10`, and `rr1` — expecting `10.255.0.1` — rejects the connection with a TCP Reset (`RST`). Unlike eBGP, iBGP does **not** enforce Request for Comments (RFC) 8212 default-deny, so peers exchange routes immediately without explicit policies.

Two RFC 4271 rules interact to create the central surprise of this lab:

- **`NEXT_HOP` preservation (RFC 4271 §5.1.3):** When a border router (`pe1`) advertises an eBGP-learned route (`172.16.1.1/32` from `ce1`) to an iBGP peer (`rr1`), it leaves `NEXT_HOP` set to the external peer's address (`172.31.1.1`). At the same time, because the update stays inside AS `65000`, `pe1` does **not** prepend `65000` to `AS_PATH` (it stays `[65101]`) and attaches the iBGP-only `LOCAL_PREF` attribute (default `100`).
- **Phase 2 next-hop resolvability (RFC 4271 §9.1.2.1):** Before a route can compete in best-path selection, the receiving router must have a valid route to `NEXT_HOP` in its routing table. If `172.31.1.0/31` is absent from IS-IS, `rr1` cannot reach `172.31.1.1`, so it marks the route **`inaccessible`** (`invalid`) and excludes it from best-path selection.

```mermaid
sequenceDiagram
  participant ce1 as ce1 (AS 65101)
  participant pe1 as pe1 (AS 65000)
  participant rr1 as rr1 (AS 65000)
  ce1->>pe1: eBGP UPDATE 172.16.1.1/32<br/>AS=[65101] NH=172.31.1.1
  pe1->>rr1: iBGP UPDATE 172.16.1.1/32<br/>AS=[65101] LP=100 NH=172.31.1.1
  Note over rr1: Lookup 172.31.1.1 in IS-IS -> MISS<br/>Mark path inaccessible (no best path)
```

In `show bgp ipv4 unicast 172.16.1.1/32` on `rr1`, this failure is unmistakable: the header reports `Paths: (1 available, no best path)`, and the path line prints `172.31.1.1 (inaccessible, import-check enabled)` alongside `invalid, internal`. The route sits in `Adj-RIB-In` waiting for `172.31.1.1` to become reachable — or for `pe1` to rewrite the next hop.

Why did RFC 4271 design `NEXT_HOP` preservation this way instead of rewriting it on every iBGP hop? On a multi-access broadcast segment — such as an Internet Exchange Point (IXP) Local Area Network (LAN) where an internal router and an external peer share the same subnet — preserving the external peer's `NEXT_HOP` lets internal routers forward packets **directly** to the external peer in one hop rather than taking an extra detour through the border router that advertised the route. On point-to-point customer links like `pe1–ce1`, however, no other router in AS `65000` sits on `172.31.1.0/31`, so preservation leaves internal peers unable to resolve the next hop until you either carry the `/31` passively in IS-IS or configure `next-hop-self` (the subject of the next lab).

Notice also how iBGP interacts with the underlying IGP during forwarding: even when a `NEXT_HOP` *is* reachable, BGP only provides the **recursive** target (a loopback or peering IP). The router then consults IS-IS to find the actual outgoing physical interface and directly connected neighbor IP, and installs that resolved next hop into the Forwarding Information Base (FIB).

On Free Range Routing (FRR), Zebra Next-Hop Tracking (NHT) would normally resolve unknown next hops through a container's default route (`0.0.0.0/0` on `eth0`), so the starting configs include `no ip nht resolve-via-default` to preserve realistic backbone behaviour. For the complete iBGP and route-reflection model, see `bgp-reading-ibgp-and-best-path`.

## Before you start

- `bgp-ebgp-fundamentals-import-rfc8212`: Border Gateway Protocol (BGP) sessions, Routing Information Bases (RIBs), and eBGP policies.
- `isis-fundamentals-wide-metrics-steering`: IS-IS Level 2 reachability and metrics.

## Loopback peering and `NEXT_HOP` preservation

Inside an AS, routers are often several hops apart with redundant links. If two iBGP routers peered over a physical interface address, one link flap would tear down their Transmission Control Protocol (TCP) session even while an alternate path remained up.

Instead, iBGP speakers peer between `/32` **loopbacks** kept reachable by the Interior Gateway Protocol (IGP — IS-IS here). It's like calling a mobile number instead of one desk phone: if one line fails, the call routes around it. You must still set `update-source lo`, or the router stamps its physical interface Internet Protocol (IP) as the TCP source and the peer refuses the session.

Once the session comes up, Request for Comments (RFC) 4271 §5.1.3 trips up almost every newcomer: when `pe1` passes an eBGP route (`172.16.1.1/32` from `ce1`) into iBGP, it **preserves `NEXT_HOP`** as `172.31.1.1` (`ce1`'s interface).

```mermaid
flowchart LR
  CE1["ce1<br/>172.31.1.1"] -->|"eBGP: NH=172.31.1.1"| PE1["pe1"]
  PE1 -->|"iBGP: NH stays 172.31.1.1"| RR1["rr1<br/>172.31.1.1 unknown<br/>in IS-IS → invalid"]
```

It's like a delivery slip saying "drop at Joe's loading dock": obvious to `pe1` next door to Joe, useless to `rr1` across town because `172.31.1.0/31` is not in AS 65000's IS-IS table. `rr1` marks the route **inaccessible** and excludes it from best-path selection (RFC 4271 §9.1.2.1).

First confirm the starting state on `pe1`: IS-IS reaches `pe3` via `pe2` (`10.1.12.1`), and `pe1` holds `ce1`'s prefixes:

```on:pe1
show ip route isis
show bgp ipv4 unicast
```

```show
title: Loopback iBGP session setup and eBGP UPDATE to rr1
text: Simulate shows loopback-sourced iBGP sessions establishing between pe1/pe2/pe3 and rr1, followed by pe1 sending 172.16.1.1/32 with NEXT_HOP 172.31.1.1.
live: {link: "pe1:eth1", filter: "tcp port 179", match: "OPEN|UPDATE|KEEPALIVE", label: "iBGP", color: "#1c7ed6"}
simulate:
  - {from: pe1, to: rr1, label: "iBGP OPEN (lo .1 → .10)", at: 0, color: "#1c7ed6"}
  - {from: pe2, to: rr1, label: "iBGP OPEN (lo .2 → .10)", at: 0.2, color: "#1c7ed6"}
  - {from: pe3, to: rr1, label: "iBGP OPEN (lo .3 → .10)", at: 0.4, color: "#1c7ed6"}
  - {from: pe1, to: rr1, label: "UPDATE 172.16.1.1/32 NH=172.31.1.1", at: 1.6, color: "#c92a2a"}
  - {from: pe3, to: rr1, label: "UPDATE 172.16.3.1/32 NH=172.31.3.1", at: 1.9, color: "#c92a2a"}
```

**Predict:** Once the iBGP sessions come up without `next-hop-self`, what will `show bgp ipv4 unicast 172.16.1.1/32` display on `rr1`? Will `rr1` select a best path?

**Task 1.** Configure loopback-sourced iBGP sessions (AS 65000, `update-source lo`) between `rr1` and all three PEs (`pe1`, `pe2`, `pe3`). Do **not** add `next-hop-self` or `route-reflector-client` yet:

```on:rr1
configure terminal
router bgp 65000
 neighbor CLIENTS peer-group
 neighbor CLIENTS remote-as 65000
 neighbor CLIENTS update-source lo
 neighbor 10.255.0.1 peer-group CLIENTS
 neighbor 10.255.0.2 peer-group CLIENTS
 neighbor 10.255.0.3 peer-group CLIENTS
exit
end
```

Configure the matching `RR` peer-group on `pe1`, `pe2`, and `pe3`:

```on:pe1
configure terminal
router bgp 65000
 neighbor RR peer-group
 neighbor RR remote-as 65000
 neighbor RR update-source lo
 neighbor 10.255.0.10 peer-group RR
exit
end
```

```on:pe2
configure terminal
router bgp 65000
 neighbor RR peer-group
 neighbor RR remote-as 65000
 neighbor RR update-source lo
 neighbor 10.255.0.10 peer-group RR
exit
end
```

```on:pe3
configure terminal
router bgp 65000
 neighbor RR peer-group
 neighbor RR remote-as 65000
 neighbor RR update-source lo
 neighbor 10.255.0.10 peer-group RR
exit
end
```

Inspect the iBGP sessions and `172.16.1.1/32` on `rr1`:

```on:rr1
show bgp ipv4 unicast summary
show bgp ipv4 unicast 172.16.1.1/32
```

```vendors
ios-xe:
  cmd: |
    show bgp ipv4 unicast summary
    show bgp ipv4 unicast 172.16.1.1/32
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: |
    show bgp summary
    show route protocol bgp 172.16.1.1/32 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

All three sessions reach `Established`, yet `172.16.1.1/32` has **no best path**:

```text
BGP routing table entry for 172.16.1.1/32, version 1
Paths: (1 available, no best path)
  Not advertised to any peer
  65101
    172.31.1.1 (inaccessible, import-check enabled) from 10.255.0.1 (10.255.0.1)
      Origin IGP, metric 0, localpref 100, invalid, internal
```

Read every line of that FRR entry: `version 1` is the RIB generation counter; `no best path` means zero candidates passed Phase 2; `65101` is the `AS_PATH`; `172.31.1.1 (inaccessible, import-check enabled)` shows the preserved eBGP `NEXT_HOP` failed IGP lookup; `from 10.255.0.1 (10.255.0.1)` is the sending iBGP peer's IP and Router ID; and `localpref 100, invalid, internal` confirms the route arrived via iBGP with default `LOCAL_PREF` (`100`) but was disqualified as `invalid`.

### What happened

`pe1` advertised `172.16.1.1/32` to `rr1` without any explicit policy because RFC 8212 default-deny applies only to eBGP, never iBGP. Per RFC 4271 §5.1.3, `pe1` left `NEXT_HOP` set to `172.31.1.1`. When `rr1` looked up `172.31.1.1` in IS-IS (RFC 4271 §9.1.2.1), the lookup failed, so `rr1` flagged the path `invalid` and `inaccessible`.

<details class="deeper"><summary>Going deeper: FRR Next-Hop Tracking and vendor syntax</summary>

**FRR `no ip nht resolve-via-default`:** FRR 10.4 with `frr defaults traditional` enables Zebra Next-Hop Tracking (NHT) resolution through a default route (`ip nht resolve-via-default`). Because containers receive a Docker management default route (`0.0.0.0/0 via eth0`), FRR would falsely resolve `172.31.1.1` out `eth0` unless `no ip nht resolve-via-default` is configured (included in the starting configs). SR Linux avoids this by isolating management into a separate `mgmt` network-instance.

**Loopback source syntax:** SR Linux uses `transport local-address <lo-ip>` instead of FRR's `update-source lo`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ibgp-route-reflection-loopback-nexthop
```

## Security lens

- Because iBGP sessions run across multiple internal hops, an attacker who compromises a transit link or injects a rogue route into the IGP can intercept or reset loopback-to-loopback TCP port 179 sessions.
- Without authentication on iBGP, a rogue router inside the AS can inject bogus internal routes with high `LOCAL_PREF` and hijack traffic across the entire backbone.
- Notice it: verify expected iBGP peers and uptime with `show bgp ipv4 unicast summary`.
- Stop it: authenticate iBGP sessions with TCP Message Digest 5 (TCP-MD5) or TCP Authentication Option (TCP-AO) and protect the IGP with IS-IS cryptographic authentication.

## Further consideration

1. Another way to make `172.31.1.1` reachable is to add `pe1`'s customer-facing link `172.31.1.0/31` as a passive IS-IS interface. Why do large Internet Service Providers (ISPs) prefer `next-hop-self` over carrying every customer peering `/31` in their IGP?
2. Why does RFC 8212 require explicit import and export policies on eBGP sessions but leave iBGP sessions open by default?

## Reference

- [RFC 4271 §5.1.3 & §9.1.2.1](https://www.rfc-editor.org/rfc/rfc4271#section-5.1.3): `NEXT_HOP` preservation across iBGP and route resolvability
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `update-source`, `ip nht resolve-via-default`
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `transport local-address`
