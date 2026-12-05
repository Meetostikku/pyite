# BGP multipath (ECMP) across multiple autonomous systems

## Scenario

`edge1` (Nokia SR Linux) in Autonomous System (AS) 65001 receives `192.168.2.0/24` (`h2`) from both `isp1` (AS 65100) and `isp2` (AS 65200) with identical `LOCAL_PREF`, `AS_PATH` length, `ORIGIN`, and `MED`, yet installs only `isp1` into its Forwarding Information Base (FIB), leaving `isp2` idle. In this lab you enable cross-AS Border Gateway Protocol (BGP) multipath on both `edge1` and `edge2` (Free Range Routing (FRR)).

| Node | Platform | Role / AS | Upstream links |
|---|---|---|---|
| `edge1` | SR Linux | Primary border, AS 65001 | `e1-1` `10.0.1.0/31` → `isp1`, `e1-2` `10.0.2.0/31` → `isp2` |
| `edge2` | FRR | Secondary border, AS 65001 | `eth1` → `edge1` (iBGP), `eth2` `10.0.4.0/31` → `isp2` |
| `h1`, `h2` | Host | Source / destination | `192.168.1.10/24` → `edge1`, `192.168.2.10/24` → `dst` |

## Concepts for this lab

In the previous labs (`bgp-best-path-decision-localpref` through `bgp-best-path-med-comparison`), every tie-breaker narrowed a prefix down to a **single** winning path. Left at defaults, Border Gateway Protocol (BGP) installs only that one best path into the Forwarding Information Base (FIB), leaving equal-cost backup links completely idle — even when a router pays for two identical upstream connections.

**BGP multipath** sits at Step 8 of the decision waterfall — right after Interior Gateway Protocol (IGP) cost to `NEXT_HOP` and before Router ID — allowing a router to install up to `maximum-paths` tied routes into the FIB for **Equal-Cost Multi-Path (ECMP)** load sharing. Rather than spraying packets round-robin (which reorders Transmission Control Protocol (TCP) segments), the forwarding plane hashes each flow's 5-tuple (source and destination Internet Protocol (IP) address, protocol, and source and destination port) onto one next hop so every packet in a given flow follows the same link.

To qualify as multipath candidates, routes must tie on **every** earlier step: Weight, `LOCAL_PREF`, `AS_PATH`, `ORIGIN`, `MED`, peer type (all External BGP (eBGP) or all Internal BGP (iBGP)), and IGP cost to `NEXT_HOP`. Under strict Request for Comments (RFC) rules, the `AS_PATH` sequences must also be **identical** — not merely the same length.

Trace `192.168.2.0/24` on both routers in AS `65001`:

- **On `edge1`:** `isp1` sends `[65100, 65300]` and `isp2` sends `[65200, 65300]`. Every attribute through IGP cost ties, and both are eBGP, differing only in the transit Autonomous System Number (ASN). Enabling `allow-multiple-as true` (SR Linux) or `bgp bestpath as-path multipath-relax` (FRR) relaxes the identical-`AS_PATH` rule to same-length matching, so `edge1` installs both `10.0.1.1` and `10.0.2.1` as 2-way ECMP.
- **On `edge2`:** One path arrives over eBGP from `isp2` (`10.0.4.1`) and the other over iBGP from `edge1` (`10.255.0.1`). Because they diverge at Step 6 (`eBGP > iBGP`), before Step 8 runs, `edge2` installs only **one** active path.

Keep control plane and data plane distinct: even when `edge1` installs two ECMP next hops in its FIB, standard BGP still runs Steps 9+ internally to pick **one** overall best path (`isp1`) to advertise to `edge2` (advertising multiple paths requires `ADD-PATH`, covered in `bgp-convergence-add-path`). Notice also the platform difference you will verify in this lab: SR Linux defaults `allow-multiple-as` to `true` (so raising `ebgp maximum-paths` enables cross-AS ECMP immediately), whereas FRR defaults to strict identical-`AS_PATH` matching and requires `bgp bestpath as-path multipath-relax`. In SR Linux `show` output, look for **two** `u*>` rows in `show ... bgp routes ipv4 summary` and two `Next-hop Iface` entries (`ethernet-1/1.0` and `ethernet-1/2.0`) under one active prefix in `show ... route-table ipv4-unicast`. See `bgp-reading-ibgp-and-best-path` for the full decision waterfall.

## Before you start

- `bgp-best-path-med-comparison`: `MED` and `always-compare-med`.

## Equal-Cost Multi-Path across different neighbor ASes

By default, BGP installs only **one** best path per prefix into the FIB, leaving a second upstream link idle. **BGP multipath** (Step 8, after Interior Gateway Protocol (IGP) cost and before Router ID) lets a router install up to `maximum-paths` tied routes for **Equal-Cost Multi-Path (ECMP)** load sharing.

To qualify, paths must tie on **every** step up through Step 7 (`Weight`, `LOCAL_PREF`, `AS_PATH`, `ORIGIN`, `MED`, peer type, IGP cost). In standard BGP, the `AS_PATH` sequences themselves must match **identically** — not just in length. Because `192.168.2.0/24` arrives via `[65100, 65300]` from `isp1` and `[65200, 65300]` from `isp2`, cross-Internet Service Provider (ISP) ECMP requires relaxing that check (`allow-multiple-as true` on SR Linux; `bgp bestpath as-path multipath-relax` on FRR).

```show
title: eBGP multipath across isp1 and isp2 for 192.168.2.0/24
text: After Task 1 raises ebgp maximum-paths to 2 on edge1, edge1 installs both isp1 (e1-1) and isp2 (e1-2) as active ECMP next hops to h2.
simulate:
  - {path: [h1, edge1, isp1, dst, h2], label: "Flow A (via isp1)", at: 0, every: 3, color: "#e8590c"}
  - {path: [h1, edge1, isp2, dst, h2], label: "Flow B (via isp2)", at: 0.4, every: 3, color: "#1c7ed6"}
```

**Predict:** After enabling 2-way External Border Gateway Protocol (eBGP) multipath on `edge1` and `edge2`, why will `edge1` install **two** ECMP next hops for `192.168.2.0/24` while `edge2` still installs only **one** (`10.0.4.1`)?

**Task 1.** Enable 2-way eBGP multipath across different neighbor ASes on `edge1` (SR Linux) and enable `multipath-relax` plus `maximum-paths 2` on `edge2` (FRR):

```on:edge1
enter candidate
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath allow-multiple-as true
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath ebgp maximum-paths 2
commit now
```

```on:edge2
configure terminal
router bgp 65001
 bgp bestpath as-path multipath-relax
 address-family ipv4 unicast
  maximum-paths 2
  maximum-paths ibgp 2
 exit-address-family
exit
end
```

Inspect `192.168.2.0/24` in `edge1`'s BGP Routing Information Base (RIB) and system route table:

```on:edge1
show network-instance default protocols bgp routes ipv4 summary
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 192.168.2.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 192.168.2.0/24 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

Both `10.0.1.1` (`[65100, 65300]`) and `10.0.2.1` (`[65200, 65300]`) are marked `u*>` in BGP, and the route table installs both `ethernet-1/1.0` and `ethernet-1/2.0`:

```text
+----------------+----+------------+-------------+--------+--------+--------+------+-----------------+----------------+
| Prefix         | ID | Route Type | Route Owner | Active | Origin | Metric | Pref | Next-hop (Type) | Next-hop Iface |
+================+====+============+=============+========+========+========+======+=================+================+
| 192.168.2.0/24 | 0  | bgp        | bgp_mgr     | True   | default| 0      | 170  | 10.0.1.0/31     | ethernet-1/1.0 |
|                |    |            |             |        |        |        |      | 10.0.2.0/31     | ethernet-1/2.0 |
+----------------+----+------------+-------------+--------+--------+--------+------+-----------------+----------------+
```

In SR Linux's route table, `Route Type` (`bgp`) and `Route Owner` (`bgp_mgr`) show the daemon that installed the route; `Active: True` confirms it won over any other protocol; `Pref: 170` is SR Linux's default BGP route preference; and the two rows under `Next-hop (Type)` / `Next-hop Iface` (`ethernet-1/1.0` and `ethernet-1/2.0`) prove both upstream links are programmed as active ECMP next hops.

Run **Traceroute h1 → h2** and **Steady ping h1 → h2 (60 s)** from **Tests** to confirm end-to-end Internet Control Message Protocol (ICMP) forwarding.

### What happened

`192.168.2.0/24` tied on every step through IGP cost on `edge1`, differing only in the ISP AS number (`65100` vs `65200`). With `allow-multiple-as true` and `ebgp maximum-paths 2`, SR Linux installed both paths as 2-way ECMP while still advertising only its single overall best path (`isp1`) to `edge2` (advertising multiple paths requires `ADD-PATH`, covered in `bgp-convergence-add-path`).

`edge2` still has only one active path (`10.0.4.1`, eBGP) because its two candidates differ at Step 6 (`eBGP > iBGP`), before multipath runs. None of the four test prefixes became ECMP because earlier steps broke their ties (`LOCAL_PREF`, `AS_PATH`, `ORIGIN`, `MED`).

<details class="deeper"><summary>Going deeper: SR Linux vs FRR allow-multiple-as defaults</summary>

SR Linux 25.10 defaults `multipath allow-multiple-as` to **`true`** (with `ebgp maximum-paths 1`), so raising `maximum-paths` immediately enables cross-AS ECMP. FRR 10.4 defaults to strict identical-`AS_PATH` matching and requires explicit `bgp bestpath as-path multipath-relax` alongside `maximum-paths`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-best-path-multipath-ecmp
```

## Security lens

- Relaxing `AS_PATH` matching with `multipath-relax` means a hijacker who announces a forged path of the same length as a legitimate provider can siphon roughly half of your outbound flows instead of zero.
- Multipath also splits stateful flows across different providers, which can break strict reverse-path checks or asymmetric firewalls.
- Notice it: audit active ECMP next hops with `show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24`.
- Stop it: pair BGP multipath with Resource Public Key Infrastructure (RPKI) Route Origin Validation (ROV) (`inet-rpki-rov`) and strict inbound prefix filtering so only valid paths compete for ECMP slots.

## Further consideration

1. Under what circumstances is enabling **eiBGP multipath** (load-balancing across eBGP and Internal Border Gateway Protocol (iBGP) together) safe, and what forwarding loop risk arises if `edge1` and `edge2` both send traffic to each other?
2. Standard BGP multipath splits flows 50/50 even if `isp1` is 100 Gigabits per second (Gbps) and `isp2` is 10 Gbps. How does the BGP Link Bandwidth Extended Community enable weighted Unequal-Cost Multi-Path (UCMP)?

## Reference

- [Request for Comments (RFC) 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.1): BGP Decision Process
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `multipath allow-multiple-as` and `ebgp maximum-paths`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp bestpath as-path multipath-relax` and `maximum-paths`
