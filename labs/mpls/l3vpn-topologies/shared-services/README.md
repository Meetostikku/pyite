# Shared Services VRF with asymmetric extranet RTs

## Introduction

**The problem.** A provider wants to run one platform, such as the Domain Name System (DNS) or monitoring, for many customers who must stay isolated from each other. The lesson's own reasoning: a provider that runs one DNS or monitoring platform for many customers has two poor options without an extranet: build a copy inside every customer's Virtual Private Network (VPN), or put the customers into one VPN and give up isolation. Request for Comments (RFC) 4364 allows a third: a site can belong to several VPNs at once ([RFC 4364 §1.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.1)).

**Where it came from.** The Route Target (RT) lists behind this, and the hub-and-spoke shape they were first used for, are told in `mpls-reading-vpn-topologies-and-ops`. RFC 4364 itself gives the pattern this lab uses, for the provider's own management system, which has to reach many customers' routers that must not reach each other; the first Part shows it.

**Where this lab fits.** This is the third lab of the `mpls-l3vpn-topologies` series in the Multiprotocol Label Switching (MPLS) module. It keeps the hub and spokes of `mpls-l3vpn-topologies-hub-and-spoke` and adds a shared site next to them. `mpls-l3vpn-topologies-extranet-overlap` then brings in a second tenant whose addresses overlap.

## Before you start

- `mpls-l3vpn-topologies-hub-and-spoke`: Hub-and-Spoke Layer 3 Virtual Private Network (L3VPN) working for `corp` via `ce-hub`. That lab's two hub tables, hub-in and hub-out, and its pair of asymmetric Route Targets are used here without a new introduction.

## Scenario

Tenant **`corp`** now runs Hub-and-Spoke through `ce-hub`, while **`cust-b`** runs its own isolated Virtual Private Network (VPN). Next, the provider offers a central **Shared Services** platform: services many customers use, such as the Domain Name System (DNS) or monitoring. It is `srv` at `172.16.100.10/24`, in the Virtual Routing and Forwarding (VRF) instance `shared` on `pe3`. A VPN that lets several customers reach one shared site like this is called an *extranet*.

In this lab you connect both `corp` spokes (`h1` and `h2`) to `vrf shared`. You use a **second asymmetric Route Target (RT) pair**, `65000:900` and `65000:901`, and `corp`'s Hub-and-Spoke hairpin through `ce-hub` keeps working.

| Node | VRF | Export RTs | Import RTs |
|------|-----|------------|------------|
| `pe3` | `shared` | `65000:900` | `65000:901` |
| `pe1` | `corp` | `65000:101`, `65000:901` | `65000:100`, `65000:900` |
| `pe2` | `corp` | `65000:101`, `65000:901` | `65000:100`, `65000:900` |

## Concepts for this lab

For the full background on extranet RT policy, read `mpls-reading-vpn-topologies-and-ops`. Everything you need for this lab is taught here.

### Why a shared service needs asymmetric RTs

**The problem.** The obvious design gives `shared` and every subscriber VRF one common RT. The card shows what that did to `corp` in a real run:

```show
title: "What a symmetric RT would do"
text: "Two real runs of this lab: first with Task 1's RTs, then with every VRF changed to use 65000:900 both ways. Watch where pe2's corp learns spoke 1's LAN, 192.168.1.0/24."
scene:
  type: table
  from: "mpls-l3vpn-topologies-shared-services, Task 1, then RTs set to 65000:900 (throwaway)"
simplifies: "Only the shared-services RTs are shown; corp's hub RTs (65000:100 in, 65000:101 out) stay the same in both runs."
tables:
  "who learns 192.168.1.0/24":
    columns: [VRF, exports, imports, has 192.168.1.0/24]
    rows:
      - [pe1 corp, "65000:901", "65000:900", "own LAN"]
      - [pe2 corp, "65000:901", "65000:900", "no (via ce-hub)"]
      - [pe3 shared, "65000:900", "65000:901", "from pe1"]
simulate:
  - caption: "With Task 1's asymmetric RTs, pe2's corp has no route to 192.168.1.0/24 of its own: spoke 2 reaches spoke 1 through the hub's summary. h1's traceroute to h2 took 6 hops, through ce-hub."
    mark: {"who learns 192.168.1.0/24": {pe2 corp: ok}}
  - caption: "Now one RT for everything: every corp VRF exports 65000:900 and shared imports 65000:900. shared still learns both spokes."
    tables: {"who learns 192.168.1.0/24": {set: [[pe1 corp, "65000:900", "65000:900", "own LAN"], [pe3 shared, "65000:900", "65000:900", "from pe1"]]}}
  - caption: "But pe2's corp also imports 65000:900, so it now learns spoke 1's route straight from pe1 (next hop 10.255.0.1, labels 16/144). h1's traceroute to h2 took 3 hops: ce-hub is skipped, and the hub-and-spoke design is broken."
    tables: {"who learns 192.168.1.0/24": {set: [[pe2 corp, "65000:900", "65000:900", "from pe1 directly"]]}}
    mark: {"who learns 192.168.1.0/24": {pe2 corp: {has 192.168.1.0/24: bad}}}
```

With one symmetric RT (`rt vpn both 65000:900`) everywhere, **isolation collapses**. Every subscriber exports `65000:900`, and every subscriber imports `65000:900`. So each subscriber imports every other subscriber's routes. That breaks Hub-and-Spoke inside `corp` and leaks routes between tenants.

**The fix.** RFC 4364 §12 describes the same situation for a provider's own management system, which must reach many customers' routers that must not reach each other. Its answer is a pair of RTs, one for each direction ([RFC 4364 §12](https://www.rfc-editor.org/rfc/rfc4364.html#section-12)). Here the pair is `65000:900` for routes going out from `shared`, `65000:901` for routes coming in from subscribers:

```mermaid
flowchart LR
  c1["pe1 VRF corp<br/>export 65000:901<br/>import 65000:900"] -->|"192.168.1.0/24<br/>RT 65000:901"| sh["pe3 VRF shared<br/>export 65000:900<br/>import 65000:901"]
  sh -->|"172.16.100.0/24<br/>RT 65000:900"| c1
  sh -->|"172.16.100.0/24<br/>RT 65000:900"| c2["pe2 VRF corp<br/>export 65000:901<br/>import 65000:900"]
  c2 -->|"192.168.2.0/24<br/>RT 65000:901"| sh
```

- Subscribers export `65000:901` and import only `65000:900`, so no subscriber ever imports another subscriber's `65000:901` route.
- `vrf shared` never passes one subscriber's route on to another. FRRouting (FRR) enforces a rule this lesson calls the **VPN re-export split-horizon rule** (the name is ours; the check is in `bgpd/bgp_mplsvpn.h`): routes a VRF imported from VPN-IPv4 (VPNv4) are never exported back into Multiprotocol Border Gateway Protocol (MP-BGP). So `shared` only ever exports its own `172.16.100.0/24`.

Compare this with the hub-and-spoke pair from the last lab. The two RTs are arranged the same way, with many sites around one center. What differs is the center: the hub passes traffic between the spokes, while the shared VRF is a dead end that answers its clients and connects none of them to each other.

**What it buys and what it costs.** (In this paragraph and the next, everything except the point with a citation is the lesson's own reasoning from the RT design.) A new subscriber needs two RTs on its own VRF, and nothing changes on the shared VRF or on the other subscribers. One route with several RTs is also what the designers wanted: they judged that BGP scales better with one route carrying several attributes than with several copies of the route ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)).

The cost is concentration. Every subscriber depends on one VRF, one provider router and one server, and RTs don't filter packets: a subscriber that has the route can reach every port that the server leaves open.

### Both directions, step by step

A shared service only works if routes flow **both ways**, because the server must answer:

1. **Server route out.** `pe3`'s `shared` VRF exports `172.16.100.0/24` with RT `65000:900`. `pe1` and `pe2` (`corp`) import `65000:900`, so each spoke VRF now has a direct route to the server via `pe3`, with `shared`'s VPN label.
2. **Client routes in.** `pe1` exports `192.168.1.0/24` with *both* `65000:101` (for the hub) and `65000:901` (for shared services). `shared` on `pe3` imports `65000:901`, so it learns how to reach `h1`, via `pe1` with `corp`'s label.
3. **The ping.** `h1` → `pe1` (`corp`, longest match `172.16.100.0/24` beats the hub's `/16`) → labeled to `pe3` → `shared` → `srv`. The reply from `srv` is looked up in `shared`, matches `192.168.1.0/24` via `pe1`, and returns labeled straight to `pe1`'s `corp`.

Two consequences follow. Spoke-to-server traffic goes **direct**, not through `ce-hub`, because the `/24` to the server is more specific than the hub's summary. That also means the traffic is *not* inspected by the hub's firewall, a side effect worth telling the customer about. And `shared` holds every subscriber's prefixes in **one** table, so subscribers must not overlap, which is the boundary the next lab explores.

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

In FRR 10.4, typing `rt vpn export 65000:101 65000:901` sets the **full** export RT list in one command rather than appending to a previous `rt vpn export` line. Always include all desired RTs on the `rt vpn export` / `rt vpn import` line and verify with `show running-config bgpd`.

The command describes the whole list, so it behaves like an assignment and not like an "add". The user guide documents the command ([FRR user guide](https://docs.frrouting.org/en/latest/bgp.html#vrf-route-leaking)) but does not say this; we read it in the 10.4 source, where the handler frees the old list and stores the new one ([bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c)), and did not measure it. Other platforms differ: the Cisco example in Task 1 has one line per RT. If you move between the two, this is an easy way to delete a policy by accident.

</details>

## Connect the spokes to shared services

As an analogy (ours, not from a source), think of an office park with a shared cafeteria (`srv`). Every tenant can walk to the cafeteria, and the cafeteria can deliver back to each tenant. But tenants still cannot walk into each other's offices.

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

Before you change anything, see where `h1` stands. The spoke can reach the other spoke, the long way:

```bash on:h1
traceroute -n -w 1 -q 1 192.168.2.10
ping -c 2 -W 1 172.16.100.10
```

```text
 1  192.168.1.1  0.079 ms
 2  *
 3  10.0.13.1  0.072 ms
 4  10.0.13.0  0.035 ms
 5  *
 6  192.168.2.10  0.069 ms
From 192.168.1.1 icmp_seq=1 Destination Host Unreachable
From 192.168.1.1 icmp_seq=2 Destination Host Unreachable
```

Six hops to `h2`. Hop 1 is `pe1`. Hop 2 is silent: `p1` is a Linux router switching labels, and
it drops an expired labeled probe without creating a "time exceeded" reply, so `192.168.1.10` hears nothing. Hops 3 and 4, `10.0.13.1` and
`10.0.13.0`, are the two ends of the `pe3`–`ce-hub` link, where the traffic turns round at the hub.
Hop 5 is `p1` again, silent, and hop 6 is `h2`.

And `srv` is unreachable: `pe1`'s `corp` has no
route to `172.16.100.0/24`. The lookup ends at the VRF's `unreachable default`, and `pe1` answers
with an error.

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

After Task 1, the RTs on `pe1`'s spoke route and the tables on both ends:

```on:pe1
show bgp ipv4 vpn 192.168.1.0/24
show ip route vrf corp
```

```text
BGP routing table entry for 10.255.0.1:100:192.168.1.0/24, version 3
      Extended Community: RT:65000:101 RT:65000:901
      Remote label: 145
BGP routing table entry for 10.255.0.1:200:192.168.1.0/24, version 3
      Extended Community: RT:65000:200
      Remote label: 144
...
IPv4 unicast VRF corp:
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:03:24
B>  172.16.100.0/24 [200/0] via 10.255.0.4 (vrf default) (recursive), label 145, weight 1, 00:00:13
  *                           via 10.0.1.1, eth1 (vrf default), label 18/145, weight 1, 00:00:13
B>  192.168.0.0/16 [200/0] via 10.255.0.4 (vrf default) (recursive), label 144, weight 1, 00:00:13
  *                          via 10.0.1.1, eth1 (vrf default), label 18/144, weight 1, 00:00:13
C>* 192.168.1.0/24 is directly connected, eth2, weight 1, 00:03:24
```

(Lines cut.) `pe1` holds two `192.168.1.0/24` routes, told apart by RD: `corp`'s now carries both
`RT:65000:101` and `RT:65000:901`, `cust-b`'s only its own `65000:200`. In `corp`'s table, two
routes lead to `pe3` (`10.255.0.4`) with two different labels: `172.16.100.0/24` with label `145`,
`shared`'s, and the hub's `192.168.0.0/16` with label `144`, `hub-out`'s. The labels are what make
`pe3` deliver one packet into `shared` and the other to `ce-hub`.

On `pe3`, `show bgp vrf shared ipv4
unicast` lists exactly three routes: its own `172.16.100.0/24` and the two spoke Local Area Networks (LANs). Their
next hops are `10.255.0.1@0` and `10.255.0.3@0`; the `@0` is the default VRF, where the VPN next hop lives.

Label values are per run. In our runs `pe3`'s two labels were always `145` (`shared`) and `144`
(`hub-out`). `pe1`'s own two depended on how the lab was reached:

| How the lab was reached | `corp` | `cust-b` |
|---|---|---|
| step by step from the first lab of the series (as above) | `145` | `144` |
| started directly at this step | `144` | `145` |

```text
h1$ traceroute -n -w 1 -q 1 172.16.100.10
 1  192.168.1.1  0.056 ms
 2  *
 3  172.16.100.10  0.449 ms
h1$ traceroute -n -w 1 -q 1 192.168.2.10
 ...
 3  10.0.13.1  0.224 ms
 ...
 6  192.168.2.10  0.259 ms
```

Three hops to `srv`, straight through `pe3`; still six to `h2`, through `ce-hub`. Longest match
decides per destination: `172.16.100.10` matches the `/24` from `shared`, `192.168.2.10` only
the hub's `/16`.

```show
title: "Task 1: one RT added each way"
text: Simulated, Task 1. RTs, routes and labels from this lab's outputs; label values vary per run.
tables:
  "pe1: corp table":
    columns: [prefix, via, label]
    rows:
      - [192.168.0.0/16, "pe3 hub-out", "144"]
  "pe3: shared table":
    columns: [prefix, via]
    rows:
      - [172.16.100.0/24, "eth4 (srv)"]
simulate:
  - caption: "Before Task 1, h1 reaches h2 only through ce-hub (6 hops), and srv not at all: pe1's corp has no 172.16.100.0/24."
    send:
      - {from: h1, to: pe1, label: "→ 172.16.100.10", color: "#e8590c", drop: "unreachable default"}
  - caption: "pe3's new shared VRF exports 172.16.100.0/24 with RD 10.255.0.4:300 and RT 65000:900. corp on pe1 and pe2 now import 65000:900."
    send:
      - {path: [pe3, p1, pe1], label: "172.16.100.0/24 RT :900", color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.4:300", NLRI: 172.16.100.0/24, RT: "65000:900"}, tag: [RT]}
      - {path: [pe3, p1, pe2], label: "172.16.100.0/24 RT :900", color: "#2b8a3e"}
    tables: {"pe1: corp table": {set: [[172.16.100.0/24, "pe3 shared", "145"]]}}
  - caption: "corp now exports with RT 65000:101 and 65000:901. shared imports 901, so it learns both spoke LANs; pe2's corp imports neither."
    send:
      - {path: [pe1, p1, pe3], label: "192.168.1.0/24 RT :101 :901", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.1:100", NLRI: 192.168.1.0/24, RT: "65000:101, 65000:901"}, tag: [RT]}
      - {path: [pe2, p1, pe3], label: "192.168.2.0/24 RT :101 :901", color: "#1c7ed6"}
    tables: {"pe3: shared table": {set: [[192.168.1.0/24, "pe1 corp"], [192.168.2.0/24, "pe2 corp"]]}}
  - caption: "h1 → srv matches the /24 and goes direct, 3 hops. h1 → h2 still matches only the /16 and goes through ce-hub, 6 hops."
    send:
      - {path: [h1, pe1, p1, pe3, srv], label: "→ srv · 3 hops", color: "#e8590c"}
      - {path: [h1, pe1, p1, pe3, ce-hub], label: "→ h2 via hub", color: "#c2255c", at: 0.6}
```

```show
title: VPNv4 updates on the pe3–p1 link
text: Live. Apply Task 1 (or clear BGP) while the card is active to see the shared VRF's routes leave pe3.
live:
  link: pe3:eth1
  filter: tcp port 179
  match: UPDATE
```

**What if a spoke imported `65000:901` too?** It looks harmless: one more RT for shared services.
Try it on `pe2`, then trace from `h2` to `h1`:

```on:pe2
configure terminal
router bgp 65000 vrf corp
 address-family ipv4 unicast
  rt vpn import 65000:100 65000:900 65000:901
end
```

```text
h2$ traceroute -n -w 1 -q 1 192.168.1.10
 1  192.168.2.1  0.542 ms
 2  *
 3  192.168.1.10  0.088 ms
```

Three hops: spoke to spoke, directly, past the hub and whatever it inspects. `show ip route vrf corp
192.168.1.0/24` on `pe2` now shows `pe1`'s route via `10.255.0.1` with label `145`, imported
because it carries `65000:901`. Every subscriber exports `65000:901`, so a subscriber that imports
it learns every other subscriber. That's why only `shared` may import it. Put the list back
(`rt vpn import 65000:100 65000:900`; the command replaces the whole list) and the trace returns to
six hops.

### What happened

`pe1` and `pe2` stamped their spoke routes with **two** RTs at once (`RT:65000:101 RT:65000:901`). `pe3`'s `hub-in` imported them because of `65000:101`, and `pe3`'s `shared` because of `65000:901`. Neither spoke Provider Edge (PE) router imported the other's spoke route: both import only `65000:100` (Hub) and `65000:900` (Shared). One route with two RTs takes part in two different VPN topologies at once.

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
    why: "A route that a VRF imported from the VPN table is not exported back into it, so here shared only ever advertises its own 172.16.100.0/24."
  - text: "Because ce-hub filters it"
    why: "ce-hub isn't involved in the shared-services path."
```

## Summary

- An extranet lets several customers reach one shared site without joining their VPNs together.
- One common Route Target (RT) for everybody breaks isolation, because each subscriber would then import every other subscriber's routes.
- The fix is a pair of RTs, one for each direction: subscribers import the service's RT and export another that only the shared VRF imports.
- The shared VRF never passes one subscriber's route on to another, because FRR doesn't export a route that a VRF imported from the VPN table.
- Routes must flow both ways, because the server has to answer.
- Longest match sends traffic for the server straight to it, while traffic between spokes still goes through the hub. The hub's firewall therefore doesn't see the server traffic.
- You gave the spoke routes two RTs, so one route took part in two topologies at once: three hops to the server, still six to the other spoke.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Extranet | A VPN that lets several customers reach one shared site | Scenario |
| Shared VRF | The VRF that holds the server's network and every subscriber's prefixes | Why a shared service needs asymmetric RTs |
| Subscriber | A customer VRF that imports the service's route and exports its own to the shared VRF | Why a shared service needs asymmetric RTs |
| Asymmetric RT pair | One RT for routes out of the shared VRF and another for routes into it | Why a shared service needs asymmetric RTs |
| VPN re-export split-horizon rule | This lesson's name for FRR's rule that routes imported from the VPN aren't exported back | Why a shared service needs asymmetric RTs |
| Multi-RT route | One route that carries several RTs and so takes part in several topologies | What happened |
| Longest match | The most specific route wins, here the server's /24 over the hub's /16 | Both directions, step by step |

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
2. **VPN re-export split-horizon:** FRR will not let `vrf shared` re-export `192.168.1.0/24` (imported via `65000:901`) back out with `RT:65000:900`. What would break if a PE did re-export it?

## Reference

- Live output from this lab (FRR 10.4): traceroutes before and after Task 1, `pe1`'s RTs and VRF table, `pe3`'s `shared` BGP table, and the spoke-imports-901 what-if
- [RFC 4364 §12](https://www.rfc-editor.org/rfc/rfc4364.html#section-12): Management VPNs, one central system reaching many sites that stay apart, with two Route Targets
- [RFC 4364 §1.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.1): intranets, extranets, and a site in several VPNs
- [RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1): separate import and export targets, and why one route carries several of them
- [RFC 4364 §4.3.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.5): the hub-and-spoke Route Target pair
- [Linux net/mpls/af_mpls.c](https://elixir.bootlin.com/linux/v6.8/source/net/mpls/af_mpls.c): an expired labeled packet is dropped without a reply
- [FRR 10.4 BGP L3VPN documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): Multi-RT `rt vpn export` and `rt vpn import`
- [FRR source bgpd/bgp_vty.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): the rt vpn export and rt vpn import handler replaces the stored list
- [FRR source bgpd/bgp_mplsvpn.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_mplsvpn.h): routes imported from VPN are not exported back to VPN
