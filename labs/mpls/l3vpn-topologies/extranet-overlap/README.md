# Multi-tenant Extranet and the overlapping-prefix boundary

## Introduction

**The problem.** Two tenants with the same private addresses can live side by side on one provider's Layer 3 Virtual Private Network (L3VPN), each in its own Virtual Routing and Forwarding (VRF) table. Trouble starts when both want to reach one shared site: that site has a single table, and a single route per address. The designers knew this limit and wrote it down. Two Virtual Private Networks (VPNs) that share a site may have overlapping addresses only as long as systems with those addresses don't need to communicate with the shared site ([Request for Comments (RFC) 4364 §1.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.3)). So the collision in this lab isn't a bug in the router. It's a request that the VPN model says it can't serve without help.

**Where it came from.** Why overlapping addresses are normal, and how Route Distinguishers keep them apart in the Border Gateway Protocol (BGP), is the subject of `mpls-l3vpn-topologies-overlapping-prefixes`; the shared-services pattern is from `mpls-l3vpn-topologies-shared-services`, and the reading `mpls-reading-vpn-topologies-and-ops` covers both. This lab is about the boundary the designers wrote down above.

**Where this lab fits.** This is the last of the four labs in the `mpls-l3vpn-topologies` series of the Multiprotocol Label Switching (MPLS) module. It adds `cust-b` to the shared services of the previous lab without letting it collide with `corp`. After it, `mpls-troubleshooting` puts the module's L3VPN labs to work.

## Before you start

- `mpls-l3vpn-topologies-shared-services`: `vrf shared` serving `corp` spokes via asymmetric Route Targets `65000:900` / `65000:901`.
- The first lab of this series, on overlapping customer prefixes: why two tenants can use the same addresses, and what a Route Distinguisher does.

## Scenario

Both `corp` spokes (`h1` and `h2`) now reach Shared Services: `srv`, `172.16.100.10`, in the Virtual Routing and Forwarding (VRF) instance `shared` on `pe3`. Next, tenant **`cust-b`** also subscribes to Shared Services. But `cust-b` Site 1 (`h3` on `pe1`) uses **`192.168.1.0/24`**. That is **identical** to `corp` Spoke 1 (`h1`), which `vrf shared` already imports.

In this lab you give the extranet Route Target (RT) only to `cust-b`'s Site 2 (`h4`, `192.168.20.0/24` on `pe2`), which overlaps with nobody. Then you verify that `corp` and `cust-b` still cannot reach each other.

| Node | VRF | Subnet | Joins `vrf shared`? |
|------|-----|--------|---------------------|
| `pe1` | `corp` | `192.168.1.0/24` (`h1`) | Yes (already imported) |
| `pe2` | `corp` | `192.168.2.0/24` (`h2`) | Yes (already imported) |
| `pe2` | `cust-b` | `192.168.20.0/24` (`h4`) | **Yes (Task 1)** |
| `pe1` | `cust-b` | `192.168.1.0/24` (`h3`) | **No (would collide in table `300`)** |

## Concepts for this lab

For the full background on overlapping prefixes in extranets, read `mpls-reading-vpn-topologies-and-ops`. Everything you need for this lab is taught here.

### Where Route Distinguishers stop protecting you

**The plain idea.** A Route Distinguisher (RD) is a tag in front of a route's prefix while it travels through the provider's Border Gateway Protocol (BGP) tables. When the route is imported into a VRF, the tag comes off, and what is left is the customer's own address.

Why not keep the RD on, and let the shared table hold both? Because the packets don't carry it. A server's reply holds an ordinary destination address, and an ordinary address is all the VRF has to match on. The RD exists only to let BGP carry distinct routes to the same prefix ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)).

Unique RDs keep overlapping prefixes separate **only inside Multiprotocol BGP (MP-BGP)**. The moment a route is imported into an Internet Protocol version 4 (IPv4) VRF (`vrf shared`, table `300`), its RD is stripped. Suppose `pe1`'s `cust-b` also exported `65000:901`. Then two `192.168.1.0/24` routes would land in `vrf shared` as one prefix. Replies from `srv` to `192.168.1.10` could no longer tell the tenants apart, so the losing tenant's return traffic is lost or delivered to the wrong customer:

```mermaid
flowchart TD
  a["pe1 corp (192.168.1.0/24)"] -->|"RT 65000:901 → imported"| sh["pe3 VRF shared (table 300)"]
  b["pe2 cust-b (192.168.20.0/24)"] -->|"RT 65000:901 → imported"| sh
  c["pe1 cust-b (192.168.1.0/24)"] -.->|"NOT exported to 65000:901<br/>(would collide in table 300)"| sh
```

```show
title: "Where the RD stops helping"
text: Simulated. What would happen if pe1's cust-b also exported RT 65000:901 (it does not in this lab).
simplifies: The second export is hypothetical; Task 1 deliberately avoids it.
tables:
  "pe3 VRF shared (table 300)":
    columns: [prefix, via]
    rows:
      - [192.168.1.0/24, "pe1 corp"]
simulate:
  - caption: "In VPNv4 the two 192.168.1.0/24s are different routes: 10.255.0.1:100:192.168.1.0/24 (corp) and 10.255.0.1:200:192.168.1.0/24 (cust-b)."
    send:
      - {path: [pe1, p1, pe3], label: "RD :200, RT :901", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.1:200", NLRI: 192.168.1.0/24, RT: "65000:901"}, tag: [RD, NLRI]}
  - caption: Importing into shared strips the RD. In table 300 both routes are for the one prefix 192.168.1.0/24, so nothing in srv's replies tells the two tenants apart; one tenant's replies go to the wrong customer or nowhere.
    tables: {"pe3 VRF shared (table 300)": {set: [[192.168.1.0/24, "corp and cust-b, one prefix"]]}}
```

So every prefix imported into a shared VRF must be unique inside that VRF. There are two ways to get there. Either give the extranet RT only to sites that overlap with nobody, or translate the addresses with Network Address Translation (NAT) at the extranet edge.

Each has a price (the lesson's own assessment). Scoping the RT adds little to run, but the overlapping site gets no service, as cust-b's first site finds out in this lab. NAT serves everyone, but adds state, a device to manage and addresses that no longer match the logs on the other side.

Scoping can also be finer than a whole VRF. FRRouting (FRR) can run a route map on export and choose the RT by prefix, so one VRF can offer some of its networks to the extranet and keep the rest private ([FRR user guide](https://docs.frrouting.org/en/latest/bgp.html#vrf-route-leaking)).

### What the collision would actually do

It helps to play it through. Suppose `pe1`'s `cust-b` *did* export `192.168.1.0/24` with `65000:901`:

1. `pe3` receives two different VPN-IPv4 (VPNv4) routes, `10.255.0.1:100:192.168.1.0/24` (`corp`) and `10.255.0.1:200:192.168.1.0/24` (`cust-b`). Both carry `65000:901`, so both are imported into `shared`.
2. Inside `shared` they are two paths to the *same* prefix, `192.168.1.0/24`. BGP compares them like any two paths. Say replies for `192.168.1.10` end up following `corp`'s path. (The what-if at the end of the lab shows what FRR really does with the two.)
3. `h3` (`cust-b`) sends a request to `srv`. It arrives fine: the forward direction uses `shared`'s `/24` route, which both tenants have.
4. `srv` replies to `192.168.1.10`. `shared` sends the reply with `corp`'s label to `pe1`'s `corp` VRF, which delivers it to **`h1`**, a host in a different company.

So the failure isn't just "it doesn't work". One tenant's replies land in another tenant's network, which is a data leak. And which path wins is decided by BGP's tie-breakers, not by anything either customer controls. That's why the overlap must be stopped at export, before it ever reaches a shared table.

<details class="deeper"><summary>Going deeper: solving overlap with NAT</summary>

When an overlapping site really must reach a shared service, one answer is to translate it into an address space that is unique inside the shared VRF. One candidate is the Shared Address Space `100.64.0.0/10` (RFC 6598 §4): IPv4 space for Service Provider use, designated for Carrier-Grade NAT but also usable as non-globally-routable space where a router translates between identical addresses on different interfaces. Packets using it must not cross Service Provider boundaries.

It was set aside in April 2012 because providers couldn't be sure that a private block they picked wasn't also in use behind the customer's router, and there weren't enough public addresses left to give each provider its own ([RFC 6598 §3](https://www.rfc-editor.org/rfc/rfc6598.html#section-3)).

For example, `cust-b` Site 1's `192.168.1.0/24` could appear to `shared` as `100.64.2.0/24`:

- The translation must sit **between** the overlapping site and the shared VRF: on the site's Customer Edge (CE) router, or on the Provider Edge (PE) router as a VRF-aware NAT function. Doing it on the PE means the PE keeps a per-VRF translation table, since `192.168.1.10` in `corp` and in `cust-b` are different hosts.
- `cust-b` then exports `100.64.2.0/24` with `65000:901`, never its real `/24`.
- Replies from `srv` go to `100.64.2.10`, which exists only in `cust-b`'s translation, so they can only return to `h3`.

The cost is the usual NAT cost: the server sees translated addresses, and protocols that carry addresses inside their payload need extra help, usually from an application level gateway that rewrites the payload ([RFC 2663 §2.9](https://www.rfc-editor.org/rfc/rfc2663.html#section-2.9)).

</details>

```show
title: "Scoped extranet: h4 in, everyone else still apart"
text: Simulated, Task 1 on pe2's cust-b.
simulate:
  - caption: pe2's cust-b exports 192.168.20.0/24 with its own RT 65000:200 and the extranet RT 65000:901. shared imports it, because 192.168.20.0/24 is unique in table 300.
    send:
      - {path: [pe2, p1, pe3], label: "RT :200 + :901", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.3:200", NLRI: 192.168.20.0/24, RT: "65000:200, 65000:901"}, tag: [NLRI, RT]}
  - caption: h4 reaches srv. h4 has no route for corp's 192.168.2.0/24, so the VRF's unreachable default drops that attempt.
    send:
      - {path: [h4, pe2, p1, pe3, srv], label: "h4 → srv", color: "#2b8a3e"}
      - {from: h4, to: pe2, label: "h4 → h2", color: "#c92a2a", drop: "no route in cust-b"}
```

## Add cust-b Site 2 to shared services

You add `65000:901` and `65000:900` **only** to `pe2`'s `vrf cust-b`. Then `h4` (`192.168.20.10`) reaches `srv`, while `pe1`'s overlapping `192.168.1.0/24` stays out of `vrf shared`. `corp` and `cust-b` stay completely isolated from each other.

```show
title: Scoped Extranet — Cust-B Site 2 joins Shared Services without overlap or tenant transit
text: Step through Task 1. Only pe2's cust-b (192.168.20.0/24) exports RT 65000:901 to vrf shared. h4 reaches srv, while h4 → h2 and h3 → srv stay blocked.
simulate:
  - caption: pe2 adds RT 65000:901 to cust-b's site 2, 192.168.20.0/24, and imports 65000:900. shared on pe3 imports the route. pe1's overlapping 192.168.1.0/24 in cust-b gets no 901, so it never enters shared.
    send:
      - {path: [pe2, p1, pe3], label: "192.168.20.0/24 RT:65000:200,901", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), NLRI: 192.168.20.0/24, RT: "65000:200, 65000:901"}, tag: [RT]}
  - caption: h4 pings srv. cust-b on pe2 now holds 172.16.100.0/24, so the ping crosses the core to pe3 and srv, and srv can answer because shared holds 192.168.20.0/24.
    send:
      - {path: [h4, pe2, p1, pe3, srv], label: "Cust-B S2 → Shared Svc (OK)", color: "#2b8a3e", pdu: {proto: ICMP echo request, Source IP: 192.168.20.10, Destination IP: 172.16.100.10}, tag: [Destination IP]}
  - caption: h4 pings h2 in corp. cust-b imports nothing from corp, and shared never passes routes on between subscribers, so pe2 has no route and drops it. Tenants stay apart.
    send:
      - {from: h4, to: pe2, label: "h4 → h2 (no route — isolated)", color: "#c92a2a", drop: "no route in cust-b", pdu: {proto: ICMP echo request, Source IP: 192.168.20.10, Destination IP: 192.168.2.10}, tag: [Destination IP]}
```

**Predict:** After Task 1 updates `pe2` `vrf cust-b` with `rt vpn export 65000:200 65000:901` and `rt vpn import 65000:200 65000:900`, predict the outcome of three pings: `h4 → srv (172.16.100.10)`, `h4 → h2 (192.168.2.10)`, and `h3 → srv (172.16.100.10)`.

**Task 1.** Add the Shared Services extranet RTs (`export 65000:901`, `import 65000:900`) to `pe2`'s `vrf cust-b` **only** (leaving `pe1`'s overlapping `vrf cust-b` untouched):

```on:pe2
configure terminal
router bgp 65000 vrf cust-b
 address-family ipv4 unicast
  rt vpn export 65000:200 65000:901
  rt vpn import 65000:200 65000:900
 exit-address-family
exit
end
```

Inspect `pe3`'s `vrf shared` table and `pe2`'s `vrf cust-b` table:

```on:pe3
show ip route vrf shared
```

```vendors
ios-xe:
  cmd: show ip route vrf shared
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: show router 300 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```on:pe2
show ip route vrf cust-b
```

On `pe3`, `vrf shared` now holds all three subscriber subnets, none overlapping, each with its tenant's Virtual Private Network (VPN) label. The run shown here was walked step by step from the first lab of the series: `corp` uses `145` and `cust-b` uses `144` on each Provider Edge (PE) router.

When we started the lab directly at this step (`labctl start mpls-l3vpn-topologies-extranet-overlap`), every run had them the other way round: `corp` `144`, `cust-b` `145`. Label numbers depend on the order the routers' daemons asked for label blocks, so yours may differ. The comments on the right are added:

```text
IPv4 unicast VRF shared:
C>* 172.16.100.0/24 is directly connected, eth4, weight 1
L>* 172.16.100.1/32 is directly connected, eth4, weight 1
B>  192.168.1.0/24 [200/0] via 10.255.0.1 (vrf default) (recursive), label 145, weight 1     # pe1 corp
  *                          via 10.0.3.0, eth1 (vrf default), label 16/145, weight 1
B>  192.168.2.0/24 [200/0] via 10.255.0.3 (vrf default) (recursive), label 145, weight 1     # pe2 corp
  *                          via 10.0.3.0, eth1 (vrf default), label 17/145, weight 1
B>  192.168.20.0/24 [200/0] via 10.255.0.3 (vrf default) (recursive), label 144, weight 1    # pe2 cust-b
  *                           via 10.0.3.0, eth1 (vrf default), label 17/144, weight 1
```

Test all three predictions from the host shells:

```bash on:h4
ping -c 3 172.16.100.10
ping -c 2 -W 1 192.168.2.10
```

```bash on:h3
ping -c 2 -W 1 192.168.20.10
ping -c 2 -W 1 172.16.100.10
```

### What if you check `pe3`'s VPNv4 table directly?

Try it (exploration, not a graded task): inspect `show bgp ipv4 vpn 192.168.1.0/24` on `pe3`. You will see **both** `10.255.0.1:100` (`corp`, `RT:65000:101 65000:901`) and `10.255.0.1:200` (`cust-b`, `RT:65000:200`) side by side in `pe3`'s VPNv4 table. Yet only `corp`'s route enters `vrf shared`, because `cust-b` on `pe1` did not attach `65000:901`:

```on:pe3
show bgp ipv4 vpn 192.168.1.0/24
```

### What happened

`h4 → srv` succeeded (`0% packet loss`). `h4 → h2` and `h3 → srv` came back with errors from the PE: they hit the Linux VRF's unreachable default route. And `h3 → h4` inside `cust-b` still works:

```text
h4 → 172.16.100.10:  2 packets transmitted, 2 received, 0% packet loss
h4 → 192.168.2.10:   From 192.168.20.1 icmp_seq=1 Destination Host Unreachable
h3 → 172.16.100.10:  From 192.168.1.1 icmp_seq=1 Destination Host Unreachable
h3 → 192.168.20.10:  2 packets transmitted, 2 received, 0% packet loss
```

The errors come from each host's own gateway: `pe2`'s `cust-b` has no route to `192.168.2.0/24`, and `pe1`'s `cust-b` has none to `172.16.100.0/24`, so both lookups end at the `unreachable default`. The packet never enters the core.

Notice why `pe2` did not leak `pe1`'s `192.168.1.0/24` (`cust-b`) into `vrf shared`: `export vpn` does not export a route that was imported from VPNv4 (FRR 10.4.1 source, is_route_injectable_into_vpn in bgp_mplsvpn.h). Likewise, `pe3`'s `vrf shared` never re-exports `corp`'s routes with `RT:65000:900`, so `cust-b` and `corp` share `srv` with zero visibility into each other.

```show
title: "Task 1 result: who can reach whom"
text: Simulated, from this lab's four pings after Task 1.
simulate:
  - caption: "h4 (cust-b, pe2) → srv: pe2's cust-b imported 172.16.100.0/24 with RT 65000:900, so the ping crosses to pe3's shared VRF and back."
    send:
      - {path: [h4, pe2, p1, pe3, srv], label: "→ srv", color: "#e8590c"}
      - {path: [srv, pe3, p1, pe2, h4], label: "reply", color: "#c2255c", at: 1.4}
  - caption: "h4 → h2 (corp): pe2's cust-b has no route to 192.168.2.0/24. shared never re-exports corp's routes, so the unreachable default answers."
    send:
      - {from: h4, to: pe2, label: "→ 192.168.2.10", color: "#e8590c", drop: "Host Unreachable"}
  - caption: "h3 (cust-b, pe1) → srv: pe1's cust-b doesn't import 65000:900, so it has no route to srv either."
    send:
      - {from: h3, to: pe1, label: "→ 172.16.100.10", color: "#e8590c", drop: "Host Unreachable"}
  - caption: "h3 → h4 inside cust-b still works over RT 65000:200: the extranet RTs were added next to it, not instead of it."
    send:
      - {path: [h3, pe1, p1, pe2, h4], label: "cust-b", color: "#2b8a3e"}
```

The same four pings as a grid:

```show
title: "Task 1 result as a grid"
text: Step through the four pings, one row each, as they came back in this lab's run.
simplifies: "Each ping's result trimmed to its summary or its first error line."
scene:
  type: table
  from: "mpls-l3vpn-topologies-extranet-overlap, the four pings after Task 1 (this README)"
tables:
  "pings after Task 1":
    columns: [ping, answer, from]
    rows:
      - ["h4 → srv 172.16.100.10", "2 received, 0% packet loss", srv]
      - ["h4 → h2 192.168.2.10", "Destination Host Unreachable", "192.168.20.1 (pe2)"]
      - ["h3 → srv 172.16.100.10", "Destination Host Unreachable", "192.168.1.1 (pe1)"]
      - ["h3 → h4 192.168.20.10", "2 received, 0% packet loss", h4]
simulate:
  - caption: "h4 reaches the shared server: pe2's cust-b takes the server's route, tagged 65000:900."
    mark: {"pings after Task 1": {"h4 → srv 172.16.100.10": ok}}
  - caption: "h4 can't reach corp's h2. The shared VRF never passes corp's routes on, so pe2's cust-b has no route and its own gateway answers Host Unreachable. Nothing enters the core."
    mark: {"pings after Task 1": {"h4 → h2 192.168.2.10": bad}}
  - caption: "h3, the cust-b site on pe1, can't reach the server: pe1's cust-b doesn't take 65000:900, so it has no route either."
    mark: {"pings after Task 1": {"h3 → srv 172.16.100.10": bad}}
  - caption: "h3 to h4 inside cust-b still works over 65000:200. The extranet tags were added next to it, not instead of it."
    mark: {"pings after Task 1": {"h3 → h4 192.168.20.10": ok}}
```

**What if `pe1`'s `cust-b` joined too?** Add the same two RTs to `pe1`'s
`cust-b`, the overlapping site, and look at `shared` on `pe3`:

```on:pe1
configure terminal
router bgp 65000 vrf cust-b
 address-family ipv4 unicast
  rt vpn export 65000:200 65000:901
  rt vpn import 65000:200 65000:900
end
```

```on:pe3
show bgp vrf shared ipv4 unicast 192.168.1.0/24
```

```text
BGP routing table entry for 192.168.1.0/24, version 9
Paths: (2 available, best #1, vrf shared)
  Imported from 10.255.0.1:200:192.168.1.0/24
    10.255.0.1 (metric 30) from 0.0.0.0 (10.255.0.4) vrf default(0) announce-nh-self
      Origin incomplete, metric 0, localpref 100, valid, sourced, local, multipath, best (Nothing left to compare)
      Extended Community: RT:65000:200 RT:65000:901
      Remote label: 144
  Imported from 10.255.0.1:100:192.168.1.0/24
    10.255.0.1 (metric 30) from 0.0.0.0 (10.255.0.4) vrf default(0) announce-nh-self
      Origin incomplete, metric 0, localpref 100, valid, sourced, local, multipath
      Extended Community: RT:65000:101 RT:65000:901
      Remote label: 145
```

(Some lines cut.) In the VPNv4 table the two routes were different prefixes, `10.255.0.1:200:...`
and `10.255.0.1:100:...`. Imported into `shared`, the RD is gone and both are plain
`192.168.1.0/24`: two paths to one destination. They are equal on everything BGP compares (same
next hop `pe1`, same metric), so they even count as `multipath`. `show ip route vrf shared
192.168.1.0/24` lists both labels: `144` (`cust-b`) and `145` (`corp`) in the run shown, the other
way round if you started the lab at this step.

Nothing in a reply from
`srv` to `192.168.1.10` says which tenant it is for. In our run `h1` (`corp`) kept getting answers
and `h3`'s pings were lost without an error: the replies went to the other `192.168.1.10`. Which
tenant wins can change with the run; that one of them loses doesn't.

Undo it (`rt vpn export 65000:200` and `rt vpn import 65000:200` in the same place, each replacing
its whole list); `shared` drops back to `1 available` and `h1` keeps working. Routing policy can't
fix an overlap inside one table: one side has to appear under a different address. That is what
NAT does, the subject of the Think about it below.

```show
title: VPN traffic from pe3 towards pe1
text: Live. Ping srv from h1 (and, in the what-if, from h3) while the card is active; the inner VPN label shows which tenant's VRF the reply is sent to.
live:
  link: p1:eth1
  filter: mpls
  label: "MPLS · VPN label"
  color: "#c2255c"
```

> **Think about it:** What if `cust-b` Site 1 (`h3`, `192.168.1.10`) *also* had a business requirement to access `srv` (`172.16.100.10`) without renumbering either `corp` or `cust-b`? Where would you place stateful NAT, and why can't pure BGP RT policy solve an IP overlap inside a single shared VRF?

```quiz
question: "Why can't unique RDs protect two overlapping prefixes imported into the same shared VRF?"
choices:
  - text: "Because RDs are stripped on import, so inside the VRF both become the same prefix"
    correct: true
    why: "RDs keep routes apart only inside VPNv4; inside the VRF, two 192.168.1.0/24s collide."
  - text: "Because shared ignores RDs from other PEs"
    why: "It doesn't ignore them; it drops them on import, as every VRF does."
  - text: "Because RTs override RDs"
    why: "RTs and RDs do different jobs; neither overrides the other."
```

```quiz
question: "h3 (cust-b, 192.168.1.10) must reach srv too. What is the usual fix?"
choices:
  - text: "Give cust-b on pe1 a different RD"
    why: "It already has its own RD; the collision happens inside shared's table, after the RD is gone."
  - text: "Translate h3's addresses with NAT at the extranet edge so they are unique inside shared"
    correct: true
    why: "Only a different address can coexist in table 300; BGP policy alone can't make two equal prefixes unique."
  - text: "Export cust-b with RT 65000:900"
    why: "That is shared's export RT; it would import srv's route into others, not solve the overlap."
```

## Summary

- A Route Distinguisher (RD) keeps overlapping prefixes apart only inside BGP. On import into a VRF it is stripped, and only the customer's own address is left.
- Packets don't carry an RD, so a server's reply can't say which tenant it is for.
- Two VPNs that share a site may overlap only as long as the overlapping systems don't need to communicate with that site.
- If two tenants export the same prefix to a shared VRF, one tenant's replies can land in the other tenant's network. BGP's tie-breakers decide which.
- There are two ways out: give the extranet Route Target only to sites that overlap with nobody, or translate the addresses with NAT.
- Scoping by Route Target leaves the overlapping site without the service. NAT serves everyone but adds state and hides the original addresses.
- You added one site of the second tenant to shared services. It reached the server, the tenants still couldn't reach each other, and the overlapping site stayed out.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Overlap boundary | The point where an RD stops helping: import into a single VRF | Where Route Distinguishers stop protecting you |
| Shared VRF | One table that holds several tenants' prefixes, so each must be unique in it | Where Route Distinguishers stop protecting you |
| Scoped Route Target (RT) | The extranet RT attached only to sites or prefixes that don't overlap | Where Route Distinguishers stop protecting you |
| Cross-tenant leak | Replies meant for one tenant delivered into another tenant's network | What the collision would actually do |
| Network Address Translation (NAT) | Showing an overlapping site to the shared VRF under addresses that are unique there | What the collision would actually do |
| Shared Address Space | The block 100.64.0.0/10, one candidate for the translated addresses | What the collision would actually do |
| Multipath | Paths that are equal on everything BGP compares; here both tenants' routes at once | What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-topologies-extranet-overlap
```

## Security lens

- If two tenants accidentally export overlapping `192.168.1.0/24` prefixes into `vrf shared`, return traffic from `srv` meant for `corp` (`h1`) can be delivered straight into `cust-b` (`h3`) — a severe cross-tenant data leak!
- An extranet subscriber exporting a prefix it doesn't own with `RT:65000:901` can take over return traffic in `vrf shared`. The same prefix competes with the real owner under the normal BGP tie-breakers, and a more specific one wins outright. A broader one (`0.0.0.0/0` or `192.168.0.0/16`) loses to the owner's more specific route, but catches everything that has none, including a tenant whose route is withdrawn ([RFC 4271 §9.1.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.4)).
- Notice it: `show ip route vrf shared` on `pe3` shows the exact VPN label and PE next hop for every imported prefix, and `show bgp ipv4 vpn 192.168.1.0/24` reveals overlapping RDs.
- Stop it: enforce export route-maps matching explicit non-overlapping prefix-lists before attaching `RT:65000:901`, apply import prefix-lists on `vrf shared`, and use NAT for overlapping extranet tenants.

## Further consideration

1. **Export route-maps for granular extranets:** What if a single PE served a `cust-b` site advertising *both* `192.168.1.0/24` (private) and `192.168.20.0/24` (extranet-eligible)? How would an export route-map attach `RT:65000:901` only to `192.168.20.0/24`?
2. **RT allocation at carrier scale:** At 10,000 VPNs and 50 extranets, how do 4-octet Autonomous System Number (ASN) extended communities (Request for Comments (RFC) 5668) and Route Target Constrain (RFC 4684) prevent human RT typos and control-plane bloat?

## Reference

- Live output from this lab (FRR 10.4): the four pings after Task 1, `pe3`'s `shared` table, and the overlapping-site what-if (`show bgp vrf shared ipv4 unicast 192.168.1.0/24`, two multipath paths with labels 144 and 145)
- [RFC 6598 §4](https://www.rfc-editor.org/rfc/rfc6598.html#section-4): Shared Address Space `100.64.0.0/10`, its intended uses and boundary rules (Going deeper)
- [RFC 6598 §3](https://www.rfc-editor.org/rfc/rfc6598.html#section-3): why a new block instead of private or public addresses
- [RFC 4364 §1.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.3): overlapping address spaces, and the limit when VPNs share a site
- [RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1): the RD's only purpose is to make routes distinct
- [RFC 4364 §12](https://www.rfc-editor.org/rfc/rfc4364.html#section-12): one central system, many isolated sites, two Route Targets
- [RFC 4271 §9.1.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.4): more specific and less specific routes, and what happens on withdrawal
- [RFC 2663 §2.9](https://www.rfc-editor.org/rfc/rfc2663.html#section-2.9): application level gateways for protocols that carry addresses in the payload
- [RFC 5668](https://www.rfc-editor.org/rfc/rfc5668.html): 4-Octet AS Specific BGP Extended Community (Further consideration)
- [RFC 4684](https://www.rfc-editor.org/rfc/rfc4684.html): Route Target Constrain, constrained route distribution for BGP/MPLS IP VPNs (Further consideration)
- [FRR 10.4 BGP L3VPN documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): Per-VRF label export, and export route maps that set the RT by prefix
- [FRR source bgpd/bgp_mplsvpn.h (frr-10.4.1)](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_mplsvpn.h): is_route_injectable_into_vpn, routes imported from the VPN table are not exported again
