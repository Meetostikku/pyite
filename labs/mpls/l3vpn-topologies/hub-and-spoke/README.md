# Two-VRF Hub-and-Spoke L3VPN

## Introduction

**The problem.** In a plain Layer 3 Virtual Private Network (L3VPN), every site of a customer learns every other site's routes, so two branches talk directly across the provider's core. Many companies don't want that: they want each branch-to-branch packet to pass a central security router first. The RFC's own example is inspection: traffic between two sites may need to pass through a firewall that sits at a third ([Request for Comments (RFC) 4364 §1.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.1)).

**Where it came from.** How Route Targets (RTs) decide which routes reach which site, and why one-way RT lists build topologies, is told in `mpls-reading-vpn-topologies-and-ops`; the L3VPN design behind them is the story of `mpls-reading-l3vpn-architecture`. Hub and spoke is as old as that design: Eric Rosen and Yakov Rekhter of Cisco already described a "hub and spoke" VPN with a hub value and a spoke value in March 1999 ([RFC 2547 §4.2.4](https://www.rfc-editor.org/rfc/rfc2547.html#section-4.2.4)).

**Where this lab fits.** This is the second lab of the `mpls-l3vpn-topologies` series in the Multiprotocol Label Switching (MPLS) module. It follows `mpls-l3vpn-topologies-overlapping-prefixes`, which brought up `cust-b`, and builds the hub and spokes that `mpls-l3vpn-topologies-shared-services` and `mpls-l3vpn-topologies-extranet-overlap` then extend.

## Before you start

- `mpls-l3vpn-topologies-overlapping-prefixes`: `cust-b` up on `pe1` and `pe2` with its own Route Distinguisher, `10.255.0.1:200`. You also need what that lab uses: a routing table per customer, Route Targets for import and export, and one label per customer table.

## Scenario

Tenant **`cust-b`** is now up end to end across `pe1` and `pe2`. Next comes tenant **`corp`**, with two branch offices: Spoke 1 (`h1` on `pe1`) and Spoke 2 (`h2` on `pe2`). `corp` wants every branch-to-branch packet to pass through its central security router, **`ce-hub`** (Autonomous System (AS) `65200`), behind `pe3`. The spokes must **never** talk directly.

In this lab you build a **Two-VRF Hub-and-Spoke** Layer 3 Virtual Private Network (L3VPN). The hub Provider Edge (PE) router gets two Virtual Routing and Forwarding (VRF) instances. The design uses *asymmetric* Route Targets (RTs): a VRF exports one RT and imports a different one. Here `65000:101` marks spoke routes and `65000:100` marks hub routes.

| Node | Role | Interfaces (VRF) | Export RT | Import RT |
|------|------|------------------|-----------|-----------|
| `pe1` | Corp Spoke 1 (`corp`) | `eth2` `192.168.1.1/24` → `h1` | `65000:101` | `65000:100` |
| `pe2` | Corp Spoke 2 (`corp`) | `eth2` `192.168.2.1/24` → `h2` | `65000:101` | `65000:100` |
| `pe3` | Hub PE (`hub-in`, `hub-out`) | `eth2` `10.0.13.0/31` (`hub-in`), `eth3` `10.0.14.0/31` (`hub-out`) | `65000:100` (`hub-out`) | `65000:101` (`hub-in`) |
| `ce-hub` | Corp Hub Customer Edge (CE) (AS 65200) | `eth1` `10.0.13.1/31` → `hub-in`, `eth2` `10.0.14.1/31` → `hub-out` | — | — |

## Concepts for this lab

For the full background on asymmetric RT topologies, read `mpls-reading-vpn-topologies-and-ops`. Everything you need for this lab is taught here.

### Why Hub-and-Spoke needs asymmetric RTs and two Hub VRFs

**The problem.** In an any-to-any Virtual Private Network (VPN), every site exports and imports one shared RT (`rt vpn both`). The spokes would learn each other's `/24`s directly and skip the hub.

**The fix.** Make the spokes unable to learn each other's routes, so the only route they have to each other points at the hub. RFC 4364 §4.3.5 gives the first half: **two asymmetric RTs**, one meaning hub and one meaning spoke. The second half, **two VRFs on the hub PE, `pe3`**, isn't spelled out in that section. RFC 4364 does allow it, though: the circuits from one site can use different VRFs that hold different sets of routes ([RFC 4364 §3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-3.1)):

- Spokes (`pe1` and `pe2` `corp`) export `65000:101` (Spoke) and import only `65000:100` (Hub), so spokes never learn each other's `/24`s directly.
- On `pe3`, **`hub-in`** imports `65000:101` and advertises spoke `/24`s to `ce-hub` over `eth2`, while **`hub-out`** learns the summary `192.168.0.0/16` from `ce-hub` over `eth3` and exports it with `65000:100`.
- Why **two** VRFs on `pe3` instead of one? With a single VRF, `pe3` would itself hold `192.168.2.0/24`. It would bounce Spoke 1's packets straight back into the Multiprotocol Label Switching (MPLS) core toward Spoke 2, **without ever touching `ce-hub`**. With `hub-out` and `hub-in` split, every packet must make a U-turn (a *hairpin*) through `ce-hub`:

```mermaid
flowchart TD
  s1["h1 → pe1 (VRF corp)<br/>matches 192.168.0.0/16 via pe3"] --> ho["pe3 (VRF hub-out)<br/>forwards out of eth3 to ce-hub"]
  ho --> hub["ce-hub (AS 65200)<br/>inspects · matches 192.168.2.0/24"]
  hub --> hi["pe3 (VRF hub-in)<br/>forwards via MPLS to pe2"]
  hi --> s2["pe2 (VRF corp) → h2"]
```

**What it buys and what it costs** (this paragraph and the next are the lesson's own reasoning, not the RFC's). The routers need no packet filters and no tunnels between sites: a spoke can't bypass the hub because it has no route that would let it. A new branch gets the same two RTs as the others, and the hub's lists don't change.

In exchange, every branch-to-branch packet crosses the core twice, and the hub becomes a single point of failure. If the hub's summary route disappears, the spokes don't fall back to a direct path. They lose each other. For a security design that is the right way to fail, but the customer should know it before the first outage.

One limit is easy to miss. The method controls routes *between* PEs. Two branches in the same VRF on the same PE would reach each other locally, without the hub (RFC 4364 §5 sends a packet whose next hop is on the same PE straight out the egress circuit, with no labels). The reading lesson covers the usual answer, half-duplex VRFs.

### Each VRF's configuration, and why it is exactly that

Read Task 1's configuration as a set of route flows. A VRF needs a command only for the direction routes actually travel through it:

| VRF | Exports? | Imports? | Needs a VPN label? | Why |
|---|---|---|---|---|
| `corp` on `pe1`, `pe2` | own `/24`, RT `65000:101` | RT `65000:100` | yes | traffic from the hub arrives here labeled |
| `hub-out` on `pe3` | `ce-hub`'s `192.168.0.0/16`, RT `65000:100` | nothing | yes | spokes send their traffic to this VRF |
| `hub-in` on `pe3` | nothing | RT `65000:101` | no | no traffic from the core ever targets it; it only *sends* towards spokes |

RFC 4364 treats the import and export lists as two separate sets that need not match ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)). That is what allows a VRF like the last two in the table, with one of its lists empty.

So `hub-in` has no Route Distinguisher (RD), no `export vpn` and no label. It exists only to hold the spokes' `/24`s and hand them to `ce-hub`. It does that over an external Border Gateway Protocol (eBGP) session on `eth2`. `ce-hub` (AS 65200) learns them with `AS_PATH 65000` and builds the `/16` summary. It advertises the summary over its second link (to `pe3` `eth3`), into `hub-out`.

### A packet from `h1` to `h2`, hop by hop

1. `pe1` (`corp`) has no `/24` for `192.168.2.10`, only `192.168.0.0/16` via `pe3`, so it pushes `hub-out`'s VPN label and the Label Distribution Protocol (LDP) label to `pe3`.
2. `pe3` pops into `hub-out`, whose only route out is towards `ce-hub`: the packet leaves as plain IPv4 on `eth3`.
3. `ce-hub` (the firewall in a real design) looks up `192.168.2.10`, finds the `/24` learned from `hub-in`, and sends it back to `pe3` on the *other* link.
4. `pe3` receives it on `eth2`, which belongs to `hub-in`, finds `192.168.2.0/24` via `pe2` with `pe2`'s `corp` label, and pushes a fresh label stack.
5. `pe2` pops into `corp` and delivers to `h2`.

The reply takes the mirror path, because `pe2`'s `corp` VRF also only knows the `/16` via the hub.

```show
title: "Who imports what in hub-and-spoke"
text: Step through Task 1's route flow. Each VRF takes only the routes whose Route Target (RT) it imports.
simplifies: "Two of the routes: spoke 2's /24 and ce-hub's summary. Spoke 1's /24 takes the mirror path, and ce-hub's /32 router ID is left out."
scene:
  type: table
  from: "mpls-l3vpn-topologies-hub-and-spoke, Task 1 config and show bgp ipv4 vpn (this README)"
  refs: {"VPN routes": {sent by: "VRFs"}}
tables:
  "VRFs":
    columns: [VRF, sends with RT, takes RT, routes it holds]
    rows:
      - [pe1 corp, "65000:101", "65000:100", "own /24"]
      - [pe2 corp, "65000:101", "65000:100", "own /24"]
      - [pe3 hub-in, "-", "65000:101", "-"]
      - [pe3 hub-out, "65000:100", "-", "-"]
  "VPN routes":
    columns: [route, sent by, tagged RT]
    rows: []
simulate:
  - caption: "pe2 sends spoke 2's 192.168.2.0/24 tagged with the spoke RT, 65000:101. pe1's corp takes only 65000:100, the hub RT, so it ignores the route. pe3's hub-in takes 65000:101, so it keeps it."
    tables: {"VPN routes": {set: [["192.168.2.0/24", pe2 corp, "65000:101"]]}, "VRFs": {set: [[pe3 hub-in, "-", "65000:101", "192.168.2.0/24"]]}}
    mark: {"VRFs": {pe3 hub-in: ok, pe1 corp: muted}}
  - caption: "hub-in hands the spoke routes to ce-hub over eth2 (plain eBGP, no RT). ce-hub sends back one summary, 192.168.0.0/16, on its other link, into hub-out."
    tables: {"VRFs": {set: [[pe3 hub-out, "65000:100", "-", "192.168.0.0/16"]]}}
    mark: {"VRFs": {pe3 hub-out: info}}
  - caption: "hub-out sends the summary tagged with the hub RT, 65000:100. Both spokes take it. It is their only route to each other, so every spoke-to-spoke packet goes through ce-hub."
    tables:
      "VPN routes": {set: [["192.168.0.0/16", pe3 hub-out, "65000:100"]]}
      "VRFs": {set: [[pe1 corp, "65000:101", "65000:100", "own /24, 192.168.0.0/16"], [pe2 corp, "65000:101", "65000:100", "own /24, 192.168.0.0/16"]]}
    mark: {"VRFs": {pe1 corp: ok, pe2 corp: ok}}
```

```show
title: "Why pe3 needs two VRFs: one packet, hop by hop"
text: Simulated, after Task 1. h1 pings h2.
simulate:
  - caption: pe1's corp has only 192.168.0.0/16 via pe3, so h1's packet for 192.168.2.10 goes to pe3 with hub-out's VPN label.
    send:
      - {path: [h1, pe1, p1, pe3], label: "[LDP|hub-out] IPv4", color: "#e8590c", pdu: {proto: MPLS + IPv4, VPN label: "pe3 hub-out's", destination: 192.168.2.10}}
  - caption: hub-out has no spoke routes; its only match is ce-hub's summary 192.168.0.0/16, so pe3 must hand the packet to ce-hub on eth3. With a single VRF, pe3 would know 192.168.2.0/24 and send it straight back into the core.
    send:
      - {from: pe3, to: ce-hub, label: "IPv4", color: "#e8590c"}
  - caption: ce-hub (a firewall, say) inspects it and routes it back to pe3 on eth2, into hub-in, which knows 192.168.2.0/24 via pe2.
    send:
      - {from: ce-hub, to: pe3, label: "IPv4", color: "#e8590c"}
  - caption: hub-in pushes pe2's VPN label, and the packet crosses p1 a second time on its way to h2.
    send:
      - {path: [pe3, p1, pe2, h2], label: "[LDP|pe2] IPv4", color: "#e8590c", pdu: {proto: MPLS + IPv4, VPN label: "pe2 corp's", destination: 192.168.2.10}}
```

## Build the hub and the spokes

As an analogy, think of a bank where branch offices cannot wire cash directly to each other: every transfer must pass through the central vault (`ce-hub`) for inspection. Unlike a bank, the network enforces this with routes alone. A spoke simply has no route to the other spoke except the one through the hub.

**Predict:** After Task 1 completes, will `pe1`'s `show ip route vrf corp` contain a `/24` entry for `192.168.2.0/24`? Which prefix will `pe1` match when forwarding `h1 → h2`, and which BGP next hop will it use?

**Task 1.** Configure the Hub-and-Spoke RT policies on `pe1` (`corp`), `pe2` (`corp`), and `pe3` (`hub-in` and `hub-out`):

```on:pe1
configure terminal
router bgp 65000 vrf corp
 bgp router-id 10.255.0.1
 address-family ipv4 unicast
  redistribute connected
  label vpn export auto
  rd vpn export 10.255.0.1:100
  rt vpn export 65000:101
  rt vpn import 65000:100
  export vpn
  import vpn
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    vrf definition corp
     rd 10.255.0.1:100
     address-family ipv4
      route-target export 65000:101
      route-target import 65000:100
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

```on:pe2
configure terminal
router bgp 65000 vrf corp
 bgp router-id 10.255.0.3
 address-family ipv4 unicast
  redistribute connected
  label vpn export auto
  rd vpn export 10.255.0.3:100
  rt vpn export 65000:101
  rt vpn import 65000:100
  export vpn
  import vpn
 exit-address-family
exit
end
```

```on:pe3
configure terminal
router bgp 65000 vrf hub-in
 address-family ipv4 unicast
  rt vpn import 65000:101
  import vpn
 exit-address-family
exit
router bgp 65000 vrf hub-out
 address-family ipv4 unicast
  label vpn export auto
  rd vpn export 10.255.0.4:102
  rt vpn export 65000:100
  export vpn
 exit-address-family
exit
end
```

Inspect the overlapping VPN-IPv4 (VPNv4) entries on `pe1`, the `corp` VRF table on `pe1`, and the learned spoke routes on `ce-hub`, then trace `h1 → h2`:

```on:pe1
show bgp ipv4 vpn 192.168.1.0/24
show ip route vrf corp
```

```on:ce-hub
show ip route bgp
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

You should see `ce-hub` (`10.0.13.1`) and `pe3` `hub-in` (`10.0.13.0`) right in the middle of the path, with two MPLS core transits (`*` = `p1` crossed twice):

```text
 1  192.168.1.1  0.039 ms
 2  *
 3  10.0.13.1  0.047 ms
 4  10.0.13.0  0.020 ms
 5  *
 6  192.168.2.10  0.043 ms
```

Read the trace against the steps above:

| Hop | Router | Why it looks like that |
|---|---|---|
| 1 | `pe1` | the spoke's gateway |
| 2 | `p1` | as a Linux router it drops expired labeled probes without answering: `*` |
| 3 | `ce-hub` (`10.0.13.1`) | the hairpin: the packet reached the hub |
| 4 | `pe3` `hub-in` (`10.0.13.0`) | the packet came back from the hub |
| 5 | `p1` again | `*` for the same reason as hop 2 |
| 6 | `h2` | delivered |

The egress PEs (`pe3` `hub-out` and `pe2`) don't show up as their own lines; a later section shows why, from captures.

### Measured: the routes and labels behind the trace

We ran Task 1 in this lab and read the tables. `pe1`'s `corp` VRF holds no `/24` for spoke 2, only the hub's routes, each with a two-label stack:

```text
B>  192.168.0.0/16 [200/0] via 10.255.0.4 (vrf default) (recursive), label 144, weight 1
  *                          via 10.0.1.1, eth1 (vrf default), label 18/144, weight 1
B>  192.168.10.1/32 [200/0] via 10.255.0.4 (vrf default) (recursive), label 144, weight 1
  *                           via 10.0.1.1, eth1 (vrf default), label 18/144, weight 1
```

`144` is `hub-out`'s VPN label (`Remote label: 144` in `show bgp ipv4 vpn 192.168.0.0/16`, with `Extended Community: RT:65000:100`), and `18` is `p1`'s LDP label for `pe3`'s loopback `10.255.0.4`. The `/32` is `ce-hub`'s own router ID, `192.168.10.1`, which `ce-hub` advertises next to the summary. In the kernel of `pe3` the VPN label is one line, `144 dev hub-out`: pop the label and look the packet up in VRF `hub-out`.

`pe3`'s two VRFs hold exactly the two halves:

```text
hub-in:   C>* 10.0.13.0/31 is directly connected, eth2
          B>  192.168.1.0/24 [200/0] via 10.255.0.1 (vrf default) (recursive), label 145
          B>  192.168.2.0/24 [200/0] via 10.255.0.3 (vrf default) (recursive), label 145
hub-out:  C>* 10.0.14.0/31 is directly connected, eth3
          B>* 192.168.0.0/16 [20/0] via 10.0.14.1, eth3
          B>* 192.168.10.1/32 [20/0] via 10.0.14.1, eth3
```

Both spokes chose VPN label `145` for `corp`. That is no conflict: a VPN label only means something to the PE that allocated it, and the next hop (`10.255.0.1` or `10.255.0.3`) says whose label it is.

Why `144` and `145`? FRRouting (FRR)'s zebra hands labels to each daemon in blocks, and `show debugging label-table` on a PE lists them. In our runs LDP took `16`–`79` at start and a second block, `80`–`143`, about a minute later; BGP asked for its block (`144`–`271`) when you first configured a VRF label, after that. `cust-b` took `144` in the first lab of the series and `corp` `145` here.

The numbers depend on the order the daemons asked: start the lab at this step with the earlier steps pre-applied, and BGP may ask first and get `16` or `80`.

On `ce-hub`, both spoke routes point back at `hub-in` (`via 10.0.13.0 dev eth1`). The summary exists locally as `blackhole 192.168.0.0/16`. That is the static discard route `ip route 192.168.0.0/16 Null0` in `ce-hub`'s configuration. It gives BGP a `/16` to announce, and drops anything inside it that has no more specific route.

### Measured: why `pe3` (`hub-out`) and `pe2` never answer the traceroute

We captured the traceroute probes on `pe1:eth1`, `p1:eth3` and `pe3`'s three ports. `pe1` copies the Time To Live (TTL) from the probe's IPv4 header, after its own decrement, into **both** labels it pushes:

```text
probe sent with TTL 2:  MPLS (label 18, ttl 1) (label 144, [S], ttl 1)
probe sent with TTL 3:  MPLS (label 18, ttl 2) (label 144, [S], ttl 2)
```

`p1` receives the first with TTL 1 and drops it without an answer: hop 2 is `*`. It takes the LDP label off the second (penultimate hop popping) and sends it to `pe3` with the VPN label as `pe1` wrote it, `label 144, ttl 2`. Nothing from `p1`'s decrement survives. `pe3` pops label 144, decrements to 1 and sends the probe out of `eth3` towards `ce-hub` with IPv4 TTL 1, where it expires: hop 3 is `ce-hub`.

So `pe3` on the way in only ever sees a TTL that `p1` saw too. A probe that would expire at `pe3` has already expired at `p1`, silently. The same happens on the way out: `hub-in` pushes `17/145` with the IPv4 TTL in both labels, `p1` drops the probe with TTL 1 (hop 5, `*`), and `pe2` gets nothing it could expire. These are measurements of this lab's Linux MPLS data plane; other implementations handle the TTL of the exposed label in their own way.

```show
title: Hub-and-Spoke asymmetric RTs and data-plane hairpin through ce-hub
text: "Step through the routes after Task 1 and then one packet from h1 to h2. Spokes import only RT 65000:100 (from hub-out), so the packet crosses p1 twice and hairpins through ce-hub. Start the card to watch MPLS traffic on pe3–p1."
live: {link: "pe3:eth1", filter: "mpls", label: "Hub MPLS", color: "#e8590c"}
simulate:
  - caption: Each spoke exports its LAN with RT 65000:101. Only pe3's hub-in VRF imports 65000:101; the other spoke doesn't.
    send:
      - {path: [pe1, p1, pe3], label: "Spoke 192.168.1.0/24 RT:65000:101", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), NLRI: 192.168.1.0/24, RT: "65000:101"}, tag: [RT]}
      - {path: [pe2, p1, pe3], label: "Spoke 192.168.2.0/24 RT:65000:101", at: 0.4, color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), NLRI: 192.168.2.0/24, RT: "65000:101"}, tag: [RT]}
  - caption: ce-hub hears the spoke routes through hub-in and advertises back a summary, 192.168.0.0/16, into hub-out. hub-out exports it with RT 65000:100, the only RT the spokes import.
    send:
      - {path: [pe3, p1, pe1], label: "Hub 192.168.0.0/16 RT:65000:100", color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), NLRI: 192.168.0.0/16, RT: "65000:100"}, tag: [NLRI, RT]}
      - {path: [pe3, p1, pe2], label: "Hub 192.168.0.0/16 RT:65000:100", at: 0.3, color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), NLRI: 192.168.0.0/16, RT: "65000:100"}, tag: [NLRI, RT]}
  - caption: h1 pings h2. pe1's corp VRF has no 192.168.2.0/24, only the /16 from the hub, so the packet goes to pe3 and out to ce-hub, the firewall.
    send:
      - {path: [h1, pe1, p1, pe3, ce-hub], label: "h1 → h2 via hub-out", color: "#e8590c", pdu: {proto: ICMP echo request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Matched: 192.168.0.0/16}, tag: [Matched]}
  - caption: ce-hub inspects it and sends it back to pe3 on the hub-in side, whose VRF holds the real 192.168.2.0/24 from pe2. The packet crosses p1 a second time to reach h2.
    send:
      - {path: [ce-hub, pe3, p1, pe2, h2], label: "ce-hub → h2 via hub-in", color: "#c2255c", pdu: {proto: ICMP echo request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Matched: 192.168.2.0/24}, tag: [Matched]}
```

### What happened

First, `show bgp ipv4 vpn 192.168.1.0/24` on `pe1` now holds **both** `10.255.0.1:100:192.168.1.0/24` (`vrf corp`) and `10.255.0.1:200:192.168.1.0/24` (`vrf cust-b`), with no collision. Second, `pe1`'s `corp` imports only `RT:65000:100`, so it never sees `pe2`'s `192.168.2.0/24` (`RT:65000:101`). It only learns `ce-hub`'s summary `192.168.0.0/16` via `pe3` (`hub-out`). So every `h1 → h2` packet rides MPLS to `pe3` and crosses `ce-hub`. It then re-enters `pe3` (`hub-in`) and rides a fresh MPLS stack to `pe2`.

> **Think about it:** Here `ce-hub` advertised a summary `192.168.0.0/16` so it never re-advertised spoke routes carrying `AS 65000` back into `hub-out`. What BGP loop-prevention rule would have blocked `ce-hub` if it tried to re-advertise the specific spoke `/24`s back into `pe3` (`hub-out`)?

```quiz
question: "Why do spokes export one RT and import a different one?"
choices:
  - text: "So spokes never import each other's routes and must use the hub's summary"
    correct: true
    why: "Spokes export 65000:101 and import only 65000:100, which only the hub exports."
  - text: "Because FRR doesn't allow the same RT for import and export"
    why: "It does: `rt vpn both` is exactly that, for any-to-any VPNs."
  - text: "To save labels"
    why: "By default FRR uses one label per VRF, however many RTs it has. RTs only steer imports."
```

```quiz
question: "What would go wrong with a single VRF on pe3?"
choices:
  - text: "ce-hub couldn't peer with pe3"
    why: "It could peer fine; the issue is forwarding."
  - text: "pe3 would know the spoke routes itself and send spoke-to-spoke traffic straight back into the core, bypassing ce-hub"
    correct: true
    why: "Splitting into hub-in and hub-out means the VRF that receives spoke traffic has no spoke routes, only the way to ce-hub."
  - text: "The spokes would lose the summary route"
    why: "The summary would still be exported; it's the hairpin through ce-hub that would be lost."
```

## Summary

- A hub-and-spoke VPN sends traffic between branches through a central site, for example so that a firewall there can inspect it.
- Spokes export one Route Target (RT) and import a different one, so they never learn each other's routes. Their only route to each other is the hub's summary.
- The hub PE needs two VRFs. With one, it would know the spoke routes itself and send packets straight back into the core, past the hub router.
- One hub VRF only imports the spokes' routes, and the other only exports the hub's summary. A VRF needs a command only for the direction in which routes travel through it.
- Every packet between branches crosses the core twice, and the hub is a single point of failure.
- The method controls routes between PEs. Two branches in the same VRF on one PE would reach each other without the hub.
- You built the topology, found no route to the other spoke's prefix in the first spoke's table, and saw the hub router in the middle of the traceroute.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Asymmetric RTs | A design in which a VRF exports one RT and imports a different one | Why Hub-and-Spoke needs asymmetric RTs and two Hub VRFs |
| Spoke RT | The tag on the branches' routes, imported only by the hub | Why Hub-and-Spoke needs asymmetric RTs and two Hub VRFs |
| Hub RT | The tag on the hub's summary, the only one the spokes import | Why Hub-and-Spoke needs asymmetric RTs and two Hub VRFs |
| Hairpin | A packet's U-turn through the hub router, in on one link and out on another | Why Hub-and-Spoke needs asymmetric RTs and two Hub VRFs |
| hub-in | The hub PE's VRF that holds the spokes' prefixes and hands them to the hub router | Each VRF's configuration, and why it is exactly that |
| hub-out | The hub PE's VRF that learns the hub's summary and exports it to the spokes | Each VRF's configuration, and why it is exactly that |
| Summary route | The one broad prefix the hub router announces in place of the spokes' own | Each VRF's configuration, and why it is exactly that |
| Discard route | A static route to nowhere that gives BGP the summary to announce | Measured: the routes and labels behind the trace |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-topologies-hub-and-spoke
```

## Security lens

- Hub-and-Spoke exists specifically to force branch-to-branch traffic through a central firewall (`ce-hub`); accidentally adding `rt vpn import 65000:101` on a spoke PE immediately creates a direct spoke-to-spoke bypass around the firewall.
- Because all spoke traffic concentrates on `pe3` and `ce-hub`, a compromised branch host flooding east-west traffic can saturate the hub links and starve every other branch.
- Notice it: `show ip route vrf corp` on `pe1` must show only `192.168.0.0/16` (never `192.168.2.0/24`), and `traceroute` from `h1` must show `10.0.13.1`.
- Stop it: lock down spoke import RTs strictly to `65000:100`, audit spoke VRFs for unexpected `/24` routes, and deploy rate limiting and firewall policies on `ce-hub`.

## Further consideration

1. **Two VRFs on one port:** On a real carrier PE, `hub-in` and `hub-out` often share one physical port, as two 802.1Q subinterfaces. What changes on `pe3` and `ce-hub` when the two links become two subinterfaces, and what still keeps the two VRFs apart?
2. **Hairpin bandwidth and latency:** Every spoke-to-spoke packet crossed `p1` twice (`pe1 → p1 → pe3 → ce-hub → pe3 → p1 → pe2`). How do regional hubs advertising regional summaries plus an anycast default balance central security inspection against core latency?

## Reference

- [RFC 4364 §4.3.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.5): Building Hub-and-Spoke VPN topologies with asymmetric Route Targets
- [RFC 4364 §1.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.1): traffic between two sites passed through a firewall at a third
- [RFC 4364 §3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-3.1): circuits from one site can be in different VRFs with different sets of routes
- [RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1): import and export targets are separate sets
- [RFC 4364 §5](https://www.rfc-editor.org/rfc/rfc4364.html#section-5): a next hop on the same PE is reached over the egress circuit without labels
- [RFC 2547 §4.2.4](https://www.rfc-editor.org/rfc/rfc2547.html#section-4.2.4): E. Rosen and Y. Rekhter, "BGP/MPLS VPNs", March 1999: the original hub-and-spoke description
- Live output from this lab (FRR 10.4, Dec 2026, series run in order): `show ip route vrf corp` on `pe1`, `show mpls table` and `show debugging label-table` on the PEs, `pe3`'s VRF tables and `ip -f mpls route`, `ce-hub`'s kernel routes, traceroute probes captured on `pe1:eth1`, `p1:eth3` and `pe3` `eth1`/`eth2`/`eth3`
- [FRR 10.4 BGP L3VPN documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): `rt vpn export` and `rt vpn import`
