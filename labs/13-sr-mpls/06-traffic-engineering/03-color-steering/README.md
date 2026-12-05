# Steering BGP routes with Color Extended Communities

## Scenario

Headend `r1` now has an active Segment Routing Traffic Engineering (SR-TE) policy `<color 100, endpoint 10.255.0.5>` using `VIA-SOUTH` (`[16006, 16005]` via `r4`), but no customer traffic enters it yet: both Bulk (`h2`, `192.168.2.0/24`) and Gold (`h3`, `192.168.3.0/24`) still travel north. In this lab you tag Gold with a Border Gateway Protocol (BGP) Color Extended Community on `r5` and steer it into policy `color 100` on `r1`, splitting the two services across disjoint core planes.

| Service | Prefix | Host | BGP Color on `r5` | Forwarding on `r1` |
|---------|--------|------|-------------------|--------------------|
| Bulk | `192.168.2.0/24` | `h2` (`192.168.2.10`) | *(none)* | North (`eth1` → `r2`), label `[16005]` |
| Gold | `192.168.3.0/24` | `h3` (`192.168.3.10`) | `Color:00:100` | South (`eth2` → `r4`), stack `[16006, 16005]` |

## Before you start

- `srmpls-reading-policies-and-flex-algo`: BGP Color Extended Community format, Color-Only (CO) bits, and Automated Steering.
- `srmpls-traffic-engineering-candidate-paths`: active `PRIMARY` candidate path (`VIA-SOUTH`) on `<color 100, endpoint 10.255.0.5>`.

## Concepts for this lab

Headend `r1` now has an active SR-TE policy `<color 100, endpoint 10.255.0.5>` across the south plane (`[16006, 16005]`), but instantiating a transport tunnel does not move customer traffic on its own (`srmpls-reading-policies-and-flex-algo` explains Automated Steering in full). Because both Bulk (`192.168.2.0/24`) and Gold (`192.168.3.0/24`) share the exact same BGP next hop `10.255.0.5`, plain recursive lookup sends both prefixes down the north plane (`eth1`, `[16005]`).

**Why BGP Color Extended Communities exist (Request for Comments, RFC 9012 §4.3).** Without a transport-intent tag, splitting Bulk and Gold onto different paths would force you to configure static routes or per-prefix tunnel bindings on every ingress router — work that breaks every time a new customer prefix is added on `r5`. Instead, egress Provider Edge (PE) `r5` stamps an 8-byte **Color Extended Community** onto Gold's BGP UPDATE: 2-byte Type/Sub-Type **`0x030b`** (Transitive Opaque Extended Community), 2-byte Flags whose top 2 bits are the **CO bits** (RFC 9256 §8.8.1) and remaining 14 bits are reserved (`0`), and a 4-byte **Color** value (`100`).

```figure
type: header
title: Color Extended Community (RFC 9012 §4.3; CO bits from RFC 9256 §8.8.1), color 100
fields:
  - {name: Type, bits: 8, value: "0x03", about: "Transitive opaque extended community"}
  - {name: Sub-Type, bits: 8, value: "0x0b", about: "0x0b means Color"}
  - {name: Color-Only bits, short: CO, bits: 2, value: "00", highlight: true, about: "What to do when no SR Policy matches: 00 falls back to the IGP path"}
  - {name: Reserved flags, short: Reserved, bits: 14, about: "Sent as zero"}
  - {name: Color Value, short: Color, bits: 32, value: 100, highlight: true, about: "The intent the route asks for; matches the SR Policy's color"}
```

**How the CO bits control fallback (RFC 9256 §8.8.1).** Written in Free Range Routing (FRR) as `Color:00:100`, the 2-bit CO prefix tells headend `r1` what to do if `<color 100, endpoint 10.255.0.5>` is down:

- **`CO=00` (default):** resolve over `<10.255.0.5, 100>` if active; otherwise fall back to the normal Interior Gateway Protocol (IGP) shortest path (`r1–r2–r3–r5`).
- **`CO=01`:** try `<10.255.0.5, 100>`, then a null-endpoint (`0.0.0.0`) policy with color `100`, before falling back to IGP.
- **`CO=10`:** same lookup order as `01`, except it **never** falls back to IGP (preventing silent Service Level Agreement, SLA, violations when a drop policy is absent).

**Color-based Automated Steering step by step (RFC 9256 §8.4).** When `r1` receives both prefixes with BGP next hop `10.255.0.5`, recursive resolution diverges by color. Uncolored `192.168.2.0/24` resolves over Intermediate System to Intermediate System (IS-IS) Segment Routing over Multiprotocol Label Switching (SR-MPLS) (`eth1`, single label `16005`). Colored `192.168.3.0/24` matches `Color:00:100`, binds `(10.255.0.5, 100)` to the active SR-TE policy, and installs the two-label stack `16006/16005` out `eth2`. Because SR Policies are **unidirectional** (RFC 9256 §2.1), return packets from `h3` still follow the north IGP shortest path unless `r5` defines a reverse policy toward `r1`.

**Wire-level proof and `show` output.** Each MPLS shim header is **4 bytes** (RFC 3032 §2.1), so a standard 64-byte ping (`14` Ethernet + `20` Internet Protocol version 4, IPv4 + `64` Internet Control Message Protocol, ICMP = `98` bytes bare) measures **`102` bytes** on `r1–r2` (one label) and **`106` bytes** on `r1–r4` (two labels: `16006` with `S=0`, `16005` with `S=1`). In `show bgp ipv4 unicast 192.168.3.0/24`, look for **`Extended Community: Color:00:100`**; in `show ip route`, both prefixes still display **`10.255.0.5 (recursive)`** while resolving to disjoint interfaces and label stacks.

## Color-based automated steering

You configure both halves of Automated Steering: `r5` attaches `Color:00:100` outbound to Gold (`192.168.3.0/24`), and `r1` matches `00:100` inbound and binds it to `sr-te color 100`.

```show
title: "Disjoint forwarding: Bulk (north, 16005) vs Gold (south, 16006/16005)"
text: After Tasks 1 and 2, run Steady dual-path ping in Tests and click Live to watch MPLS-stacked Gold packets crossing r1–r4.
live: {link: "r1:eth2", filter: "mpls", match: "Echo", label: "Gold [16006/16005]", color: "#2b8a3e"}
simulate:
  - {path: [h1, r1, r2, r3, r5, h2], label: "Bulk: [16005] (north)", at: 0, color: "#e8590c"}
  - {path: [h1, r1, r4, r6, r5, h3], label: "Gold: [16006, 16005] (south)", at: 0.4, color: "#2b8a3e"}
```

**Predict.** Once both tasks are done, compare frame lengths in **Capture** (preset **MPLS**) on `r1–r2` versus `r1–r4` for a standard 64-byte Internet Control Message Protocol (ICMP) echo request from `h1`. Why will Gold frames on `r1–r4` be **4 bytes longer** (`106` bytes vs `102` bytes) than Bulk frames on `r1–r2`?

**Task 1.** On `r5`, match `192.168.3.0/24` in an outbound BGP route-map toward `r1` (`10.255.0.1`) and attach Color Extended Community `00:100`, leaving `192.168.2.0/24` uncolored:

```on:r5
configure terminal
ip prefix-list GOLD seq 10 permit 192.168.3.0/24
route-map COLOR-OUT permit 10
 match ip address prefix-list GOLD
 set extcommunity color 00:100
exit
route-map COLOR-OUT permit 20
exit
router bgp 65000
 address-family ipv4 unicast
  neighbor 10.255.0.1 route-map COLOR-OUT out
 exit-address-family
exit
end
```

```vendors
ios-xr:
  cmd: |
    extcommunity-set opaque GOLD-COLOR
      100
    end-set
    route-policy COLOR-OUT
      if destination in (192.168.3.0/24) then
        set extcommunity color GOLD-COLOR
      endif
      pass
    end-policy
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
```

**Task 2.** On `r1`, match Color Extended Community `00:100` on routes received from `r5` (`10.255.0.5`) and apply `set sr-te color 100` to bind them to the color-100 SR-TE policy:

```on:r1
configure terminal
bgp extcommunity-list standard GOLD-COLOR permit color 00:100
route-map STEER-SRTE permit 10
 match extcommunity GOLD-COLOR
 set sr-te color 100
exit
route-map STEER-SRTE permit 20
exit
router bgp 65000
 address-family ipv4 unicast
  neighbor 10.255.0.5 route-map STEER-SRTE in
 exit-address-family
exit
end
```

Inspect the BGP attribute and both Routing Information Base (RIB) and Forwarding Information Base (FIB) routes on `r1`:

```on:r1
show bgp ipv4 unicast 192.168.3.0/24
show ip route 192.168.3.0/24
show ip route 192.168.2.0/24
```

```vendors
ios-xr:
  cmd: |
    show bgp ipv4 unicast 192.168.3.0/24
    show cef 192.168.3.0/24 detail
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
```

Both routes still show BGP next hop `10.255.0.5`, yet resolve onto disjoint interfaces and Multiprotocol Label Switching (MPLS) label stacks:

```text
Routing entry for 192.168.3.0/24
  Known via "bgp", distance 200, metric 0, best
    10.255.0.5 (recursive), weight 1
  *   10.0.2.1, via eth2, label 16006/16005, weight 1

Routing entry for 192.168.2.0/24
  Known via "bgp", distance 200, metric 0, best
    10.255.0.5 (recursive), weight 1
  *   10.0.1.1, via eth1, label 16005, weight 1
```

Now run **Steady dual-path ping (h1 → h2 & h3, 30 s)** from **Tests**, open **Flows** to watch Bulk go north and Gold go south simultaneously, and open **Capture** (preset **MPLS**) on `r1–r4`:

```text
Frame 1: 106 bytes on wire (848 bits)
MultiProtocol Label Switching Header, Label: 16006, Exp: 0, S: 0, TTL: 63
MultiProtocol Label Switching Header, Label: 16005, Exp: 0, S: 1, TTL: 63
Internet Protocol Version 4, Src: 192.168.1.10, Dst: 192.168.3.10
```

### What happened

In `show bgp ipv4 unicast 192.168.3.0/24`, `Extended Community: Color:00:100` confirms `r5` tagged Gold; in `show ip route`, both prefixes still resolve recursively via `10.255.0.5 (recursive)`, yet `192.168.3.0/24` installs `* 10.0.2.1, via eth2, label 16006/16005` while `192.168.2.0/24` keeps `* 10.0.1.1, via eth1, label 16005`.

In **Capture** on `r1–r4`, `Frame 1: 106 bytes` reflects the two 4-byte MPLS headers (`16006` with `S: 0` meaning another label follows, `16005` with `S: 1` marking Bottom of Stack before IPv4 — 4 bytes longer than `102` bytes on `r1–r2`). Neither `r4` nor `r6` needed any traffic-engineering config. Notice also that **SR Policies are unidirectional** (RFC 9256 §2.1): return replies from `h3` still travel north (`r5–r3–r2–r1`, label `16001`) because `r5` has no return SR-TE policy toward `r1`.

<details class="deeper"><summary>Going deeper: FRR 10.4 BGP color steering and CO-bit syntax</summary>

- **Explicit `set sr-te color` on the headend:** Under RFC 9256 §8.4, receiving an RFC 9012 Color Extended Community (`0x030b`) is sufficient for automated steering. In Free Range Routing (FRR) 10.4 `bgpd`, receiving `Color:00:100` stores the community in BGP, but does not set `srteColor` on the nexthop sent to Zebra until an inbound route-map explicitly runs `match extcommunity <list>` and `set sr-te color <N>`.
- **Strict 2-digit Color-Only (CO) syntax:** FRR 10.4 enforces RFC 9256 §8.8.1's 2-bit CO prefix as two binary digits (`00:100`, `01:100`, `10:100`, `11:100`). Typing `set extcommunity color 0:100` fails the YANG (Yet Another Next Generation) data model's validation.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-traffic-engineering-color-steering
```

## Security lens

- Color Extended Communities (`0x030b`) are transitive opaque BGP communities: if an external BGP (eBGP) peer is allowed to send arbitrary Color communities, an outsider can tag bulk prefixes with `Color:00:100` and hijack capacity on your premium Gold SR-TE tunnels.
- Conversely, stripping or rewriting Color communities on a route reflector silently drops Gold traffic back onto the uncolored shortest path, violating Service Level Agreements (SLAs).
- Notice it: `show bgp ipv4 unicast <prefix>` shows an unexpected `Color:` extended community, or `show ip route <prefix>` shows `eth1` (single label) instead of `eth2` (stacked labels).
- Stop it: strip all Color Extended Communities at every untrusted eBGP ingress boundary with an inbound route-map, and only attach colors inside your own Autonomous System (AS).

## Further consideration

1. **Fallback vs strict SLA (CO-bits `00` / `01` / `10`):** When policy `<color 100, endpoint r5>` goes down, default `CO=00` falls back to the Interior Gateway Protocol (IGP) shortest path (`r1–r2–r3–r5`). For traffic with a strict regulatory or latency contract, how do `CO=01` / `CO=10` (RFC 9256 §8.8.1) and a null-endpoint (`0.0.0.0`) drop-policy prevent silent SLA violations?
2. **Static SR-TE policies vs Flexible Algorithm (Flex-Algo):** Explicit segment lists work well for a handful of high-value flows, but configuring per-pair `<headend, endpoint>` policies across 500 PEs creates `250,000` policies. When should you solve intent-based path separation with Flex-Algo (RFC 9350) instead of explicit SR-TE policies?

## Reference

- [RFC 9256 §8.4, §8.8.1](https://www.rfc-editor.org/rfc/rfc9256#section-8.4): Color-based automated steering and Color-Only (CO) bits
- [RFC 9012 §4.3](https://www.rfc-editor.org/rfc/rfc9012#section-4.3): BGP Tunnel Encapsulation Attribute — Color Extended Community (`0x030b`)
- [RFC 9350](https://www.rfc-editor.org/rfc/rfc9350): IGP Flexible Algorithm
- [FRR BGP Route-Map documentation](https://docs.frrouting.org/en/latest/bgp.html): `set extcommunity color`, `bgp extcommunity-list`, and `set sr-te color`
