# Shared Services VRF with asymmetric extranet RTs

## Scenario

Tenant **`corp`** now runs Hub-and-Spoke through `ce-hub`, while **`cust-b`** runs its own isolated Virtual Private Network (VPN). Next, the provider offers a central **Shared Services** platform (`srv` at `172.16.100.10/24` in Virtual Routing and Forwarding (VRF) `shared` on `pe3` — such as Domain Name System (DNS) or monitoring). In this lab you connect both `corp` spokes (`h1` and `h2`) to `vrf shared` using a **second asymmetric Route Target (RT) pair** (`65000:900` / `65000:901`) without breaking `corp`'s Hub-and-Spoke hairpin.

| Node | VRF | Export RTs | Import RTs |
|------|-----|------------|------------|
| `pe3` | `shared` | `65000:900` | `65000:901` |
| `pe1` | `corp` | `65000:101`, `65000:901` | `65000:100`, `65000:900` |
| `pe2` | `corp` | `65000:101`, `65000:901` | `65000:100`, `65000:900` |

## Concepts for this lab

For the full background on extranet RT policy, read `mpls-reading-vpn-topologies-and-ops`. Everything you need for this lab is taught here.

### Why a shared service needs asymmetric RTs

```show
title: "What a symmetric RT would do"
text: Simulated. Suppose shared and both spokes all used `rt vpn both 65000:900`.
simulate:
  - caption: pe1's corp exports 192.168.1.0/24 with RT 65000:900, meaning it for the shared VRF.
    send:
      - {path: [pe1, p1, pe3], label: "RT 65000:900", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), NLRI: 192.168.1.0/24, RT: "65000:900"}}
  - caption: But pe2's corp imports 65000:900 too, so it learns spoke 1's route directly. Spoke-to-spoke traffic now skips ce-hub, and the hub-and-spoke design is broken.
    send:
      - {path: [pe1, p1, pe2], label: "RT 65000:900", color: "#c92a2a", pdu: {proto: BGP UPDATE (VPNv4), NLRI: 192.168.1.0/24, RT: "65000:900", imported by: "pe2 corp (wrongly)"}}
```


If you lazily used one symmetric RT (`rt vpn both 65000:900`) on `shared` and on every subscriber VRF, **isolation would collapse**: every subscriber exporting `65000:900` would import every other subscriber's `65000:900` routes — breaking Hub-and-Spoke inside `corp` and leaking routes across tenants.

Request for Comments (RFC) 4364 §4.3.5 solves this with an asymmetric RT pair (`65000:900` out from `shared`, `65000:901` in from subscribers):

```mermaid
flowchart LR
  c1["pe1 VRF corp<br/>export 65000:901<br/>import 65000:900"] -->|"192.168.1.0/24<br/>RT 65000:901"| sh["pe3 VRF shared<br/>export 65000:900<br/>import 65000:901"]
  sh -->|"172.16.100.0/24<br/>RT 65000:900"| c1
  sh -->|"172.16.100.0/24<br/>RT 65000:900"| c2["pe2 VRF corp<br/>export 65000:901<br/>import 65000:900"]
  c2 -->|"192.168.2.0/24<br/>RT 65000:901"| sh
```

- Subscribers export `65000:901` and import only `65000:900`, so no subscriber ever imports another subscriber's `65000:901` route.
- Because of the **VPN re-export split-horizon rule** that FRR enforces (`bgpd/bgp_mplsvpn.h`), `vrf shared` never re-exports the Virtual Private Network version 4 (VPNv4) routes it imported back into Multiprotocol Border Gateway Protocol (MP-BGP); it only ever exports its own `172.16.100.0/24`.

### Both directions, step by step

A shared service only works if routes flow **both ways**, because the server must answer:

1. **Server route out.** `pe3`'s `shared` VRF exports `172.16.100.0/24` with RT `65000:900`. `pe1` and `pe2` (`corp`) import `65000:900`, so each spoke VRF now has a direct route to the server via `pe3`, with `shared`'s VPN label.
2. **Client routes in.** `pe1` exports `192.168.1.0/24` with *both* `65000:101` (for the hub) and `65000:901` (for shared services). `shared` on `pe3` imports `65000:901`, so it learns how to reach `h1`, via `pe1` with `corp`'s label.
3. **The ping.** `h1` → `pe1` (`corp`, longest match `172.16.100.0/24` beats the hub's `/16`) → labelled to `pe3` → `shared` → `srv`. The reply from `srv` is looked up in `shared`, matches `192.168.1.0/24` via `pe1`, and returns labelled straight to `pe1`'s `corp`.

Two consequences follow. Spoke-to-server traffic goes **direct**, not through `ce-hub`, because the `/24` to the server is more specific than the hub's summary. And `shared` holds every subscriber's prefixes in **one** table, so subscribers must not overlap, which is the boundary the next lab explores.

```show
title: "One route, two RTs, two topologies"
text: Simulated with this lab's RTs after Task 1.
simulate:
  - caption: pe1 exports spoke 1's 192.168.1.0/24 with two RTs, 65000:101 for the hub-and-spoke VPN and 65000:901 for shared services.
    send:
      - {path: [pe1, p1, pe3], label: "RT :101 + :901", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), NLRI: 192.168.1.0/24, RT: "65000:101, 65000:901"}, tag: [RT]}
  - caption: On pe3, hub-in imports it because of 65000:101, and shared imports it because of 65000:901. pe2's corp imports neither, so the spokes stay apart.
  - caption: shared exports only its own 172.16.100.0/24, with RT 65000:900. Both spokes import it, and h1 reaches srv directly, without the hub.
    send:
      - {path: [pe3, p1, pe1], label: "RT 65000:900", color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.4:300", NLRI: 172.16.100.0/24, RT: "65000:900"}, tag: [NLRI, RT]}
      - {path: [h1, pe1, p1, pe3, srv], label: "h1 → srv", color: "#e8590c"}
```

<details class="deeper"><summary>Going deeper: FRR multi-RT configuration replaces the list</summary>

In FRRouting (FRR) 10.4, typing `rt vpn export 65000:101 65000:901` sets the **full** export RT list in one command rather than appending to a previous `rt vpn export` line. Always include all desired RTs on the `rt vpn export` / `rt vpn import` line and verify with `show running-config bgpd`.

</details>

## Before you start

- `mpls-l3vpn-topologies-hub-and-spoke`: Hub-and-Spoke Layer 3 Virtual Private Network (L3VPN) working for `corp` via `ce-hub`.

## Shared Services VRF with asymmetric extranet RTs

Think of an office park with a shared cafeteria (`srv`): every tenant can walk to the cafeteria and the cafeteria can deliver back to each tenant, but tenants still cannot walk into each other's offices.

```show
title: Asymmetric Shared Services RTs preserve Hub-and-Spoke and tenant isolation
text: "Step through Task 1. vrf shared exports 172.16.100.0/24 with RT 65000:900 and imports subscriber routes with RT 65000:901. Spokes reach srv directly, while spoke-to-spoke traffic still hairpins via ce-hub."
simulate:
  - caption: pe3's shared VRF exports srv's network, 172.16.100.0/24, with RT 65000:900. The corp VRFs on pe1 and pe2 now import 65000:900, so both spokes learn it.
    send:
      - {path: [pe3, p1, pe1], label: "172.16.100.0/24 RT:65000:900", color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), NLRI: 172.16.100.0/24, RT: "65000:900"}, tag: [RT]}
      - {path: [pe3, p1, pe2], label: "172.16.100.0/24 RT:65000:900", at: 0.3, color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), NLRI: 172.16.100.0/24, RT: "65000:900"}, tag: [RT]}
  - caption: pe1 exports its spoke LAN with two RTs, 65000:101 for the hub and 65000:901 for shared. shared imports 901, so srv can answer. The other spoke imports neither, so spokes still can't reach each other directly.
    send:
      - {path: [pe1, p1, pe3], label: "192.168.1.0/24 RT:65000:101,901", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), NLRI: 192.168.1.0/24, RT: "65000:101, 65000:901"}, tag: [RT]}
  - caption: h1 reaches srv at 172.16.100.10 through pe3 directly, with no detour through ce-hub.
    send:
      - {path: [h1, pe1, p1, pe3, srv], label: "h1 → srv (172.16.100.10)", color: "#e8590c", pdu: {proto: ICMP echo request, Source IP: 192.168.1.10, Destination IP: 172.16.100.10}, tag: [Destination IP]}
```

**Predict:** After adding `65000:901` (export) and `65000:900` (import) to `vrf corp` on `pe1` and `pe2`, will `h1 → h2` still hairpin through `ce-hub`? Why won't `pe1` import `pe2`'s `192.168.2.0/24` directly?

**Task 1.** Configure `router bgp 65000 vrf shared` on `pe3` (Route Distinguisher (RD) `10.255.0.4:300`, export `65000:900`, import `65000:901`), and add the shared-services RTs to `vrf corp` on `pe1` and `pe2`:

```on:pe3
configure terminal
router bgp 65000 vrf shared
 bgp router-id 10.255.0.4
 address-family ipv4 unicast
  redistribute connected
  label vpn export auto
  rd vpn export 10.255.0.4:300
  rt vpn export 65000:900
  rt vpn import 65000:901
  export vpn
  import vpn
 exit-address-family
exit
end
```

```on:pe1
configure terminal
router bgp 65000 vrf corp
 address-family ipv4 unicast
  rt vpn export 65000:101 65000:901
  rt vpn import 65000:100 65000:900
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    vrf definition corp
     address-family ipv4
      route-target export 65000:101
      route-target export 65000:901
      route-target import 65000:100
      route-target import 65000:900
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

```on:pe2
configure terminal
router bgp 65000 vrf corp
 address-family ipv4 unicast
  rt vpn export 65000:101 65000:901
  rt vpn import 65000:100 65000:900
 exit-address-family
exit
end
```

Verify `vrf shared` on `pe3` and ping `172.16.100.10` from both `h1` and `h2`:

```on:pe3
show ip route vrf shared
```

```bash on:h1
ping -c 3 172.16.100.10
```

```bash on:h2
ping -c 3 172.16.100.10
```

### What happened

`pe1` and `pe2` stamped their spoke routes with **two** RTs at once (`RT:65000:101 RT:65000:901`). `pe3`'s `hub-in` imported them via `65000:101`, `pe3`'s `shared` imported them via `65000:901`, and neither spoke Provider Edge (PE) imported the other's spoke route because both only import `65000:100` (Hub) and `65000:900` (Shared). A single route carrying multiple RTs participates cleanly in two completely different overlay topologies at once.

> **Think about it:** Suppose `corp` security policy required even traffic from `h1` to `srv` (`172.16.100.10`) to be inspected by `ce-hub` first. Which VRF on `pe3` would import `65000:900` and export `65000:901` instead of `pe1`/`pe2`?

```quiz
question: "Why does shared export 65000:900 but import 65000:901?"
choices:
  - text: "So subscribers can import shared's route without importing each other's"
    correct: true
    why: "Subscribers export :901 (only shared imports it) and import :900 (only shared exports it)."
  - text: "Because a VRF can't import and export the same RT"
    why: "It can; any-to-any VPNs do exactly that."
  - text: "To make shared's routes preferred"
    why: "RTs decide which VRFs import a route, not which path wins."
```

```quiz
question: "Why doesn't pe3's shared VRF pass spoke 1's route on to spoke 2?"
choices:
  - text: "Because spoke 2 doesn't import 65000:901"
    why: "True, but even with matching RTs, shared would not re-export it."
  - text: "Because routes imported from VPNv4 into a VRF are not exported back into VPNv4"
    correct: true
    why: "Only locally originated or CE-learned routes are exported, so shared only ever advertises its own 172.16.100.0/24."
  - text: "Because ce-hub filters it"
    why: "ce-hub isn't involved in the shared-services path."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-topologies-shared-services
```

## Security lens

- Accidentally configuring `rt vpn both 65000:900` on subscribers turns a shared-services extranet into a full mesh across every subscribed tenant — silently leaking internal routes between companies.
- Because `srv` (`172.16.100.10`) has routes to every subscribed tenant inside `vrf shared`, compromising `srv` gives an attacker a pivot point into every connected customer VPN.
- Notice it: `show bgp ipv4 vpn detail` verifies which RTs are stamped on each route, and `show ip route vrf corp` confirms `pe1` holds `172.16.100.0/24` without importing `192.168.2.0/24`.
- Stop it: always use asymmetric RTs (`900` vs `901`), harden and firewall `vrf shared` hosts tightly, and restrict `vrf shared` to specific service ports with Access Control Lists (ACLs).

## Further consideration

1. **Multi-RT replacement hazard:** In FRR, typing `rt vpn export 65000:901` alone would *erase* `65000:101` and break Hub-and-Spoke. How do automated configuration templates and pre-commit diff checks prevent accidental RT overwrites?
2. **VPN re-export split-horizon:** Why does RFC 4364 forbid `vrf shared` from re-exporting `192.168.1.0/24` (imported via `65000:901`) back out with `RT:65000:900`, and what would break if a PE violated that rule?

## Reference

- [RFC 4364 §4.3.5](https://www.rfc-editor.org/rfc/rfc4364#section-4.3.5): Shared Services / Extranet VPNs with asymmetric Route Targets
- [FRR 10.4 BGP L3VPN documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): Multi-RT `rt vpn export` and `rt vpn import`
- [FRR source bgpd/bgp_mplsvpn.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_mplsvpn.h): routes imported from VPN are not exported back to VPN
