# L3VPN topologies, RT policy, and MPLS operations

## Introduction

**The problem.** A symmetric Route Target (RT), where every Virtual Routing and Forwarding (VRF) instance exports and imports the same tag, builds a flat, any-to-any Virtual Private Network (VPN). Real enterprise and service-provider networks rarely stop there:

- Security teams want branch-to-branch traffic inspected at a central firewall.
- Managed-service teams want one shared Domain Name System (DNS) or monitoring platform that many isolated customers can reach.
- On-call engineers need a disciplined way to find the broken layer when a network built from labels stops passing traffic.

This lesson explains:

- how **asymmetric Route Targets** (Request for Comments (RFC) 4364 §4.3.5) build hub-and-spoke and shared-services topologies;
- where overlapping addresses hit a hard boundary;
- how **Route Target Constrain (RTC)** (RFC 4684) keeps RT policy affordable in a large network;
- how to troubleshoot a Multiprotocol Label Switching (MPLS) Layer 3 Virtual Private Network (L3VPN) layer by layer.

The examples use the addresses, Route Targets and labels of the `mpls-l3vpn-topologies` labs, where they were read from the running routers (FRRouting (FRR) 10.4). Labels are allocated at run time, so yours may differ.

**Where it came from.** The L3VPN design itself, and why it keeps customer routes out of the provider's core, is told in `mpls-reading-l3vpn-architecture`. Topologies other than any-to-any are as old as that design. Eric Rosen and Yakov Rekhter of Cisco published it in March 1999, and their text already built a "hub and spoke" VPN from two values, one meaning hub and one meaning spoke ([RFC 2547 §4.2.4](https://www.rfc-editor.org/rfc/rfc2547.html#section-4.2.4)). That version only described spoke routes reaching the hub. Its 2006 successor spelled out both lists on both sides, which is the form used below ([RFC 4364 §4.3.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.5)).

**Where this lesson fits.** This is the reading for the L3VPN topologies part of the MPLS module. It comes after the `mpls-l3vpn` series, where one customer's VPN is any-to-any, and before the `mpls-l3vpn-topologies` labs, which build each topology here on running routers, starting with `mpls-l3vpn-topologies-overlapping-prefixes`. The troubleshooting method at its end is the one `mpls-troubleshooting` puts to work.

## Before you start

This lesson assumes you can already read a simple any-to-any L3VPN:

- **MPLS basics, and the lesson on MPLS forwarding and Label Distribution Protocol (LDP):** the Label Information
  Base (LIB) and the Label Forwarding Information Base (LFIB), penultimate hop popping, and synchronization of LDP
  with the Interior Gateway Protocol (IGP).
- **MPLS L3VPN architecture:** VRFs, VPN-IPv4 (VPNv4) routes, Route Distinguishers, Route Targets, and the stack of a
  transport label over a VPN label.
- **BGP basics:** in the Border Gateway Protocol (BGP), the Autonomous System (AS) path and its loop check,
  communities, multipath, and what a route reflector does.
- **Packet size:** what a link's Maximum Transmission Unit (MTU) is, and what the Internet Protocol version 4 (IPv4)
  Don't Fragment bit does.

## Asymmetric Route Targets: one route, multiple topologies

Think of a Route Target as a sticker on an envelope. Every Provider Edge (PE) router receives the envelopes, and each VRF has a list of stickers it collects. A VRF that exports puts stickers *on*; a VRF that imports *picks up* envelopes with a sticker on its list. Nothing says the two lists must match.

That freedom is the whole trick. A Multiprotocol Border Gateway Protocol (MP-BGP) VPN-IPv4 (VPNv4) route can carry **several** RT Extended Communities at once. And a VRF's **export** list and **import** list are configured independently. So RTs act like arrows in a directed graph of route flow:

- If VRF A exports `RT X` and VRF B imports `RT X`, routes flow from **A to B**.
- Routes do **not** flow back from B to A unless some RT that B exports is on A's import list.

Routes and packets travel in opposite directions. If A's routes reach B, then B can send packets *to* A. Two-way traffic needs routes in both directions, so every useful topology below is a pair of arrows, not one.

**Why a sticker, and not the route's own name?** A VPN route already carries a Route Distinguisher (RD), an 8-byte number that keeps equal customer prefixes apart. It would be tempting to let the RD also decide who gets the route. The designers kept the two jobs separate. An RD only makes a route distinct, and a route can have just one. A route can carry many RTs. They note that RTs could be dropped by announcing the same prefix several times under different RDs, but that BGP scales better with one route holding several attributes than with several routes ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)).

**What it buys, and what it costs.** One announcement can serve several topologies, and joining a new one means editing a list rather than building circuits. The price is that a router can't tell a mistake from a policy. An RT missing from a list hides a route, which someone soon reports. An extra RT on a list lets a route *in*, and nobody complains, because everything still works. That second kind of error is the one to audit for. (This paragraph is the lesson's own reasoning.)

FRR adds one more rule, which this lesson calls a **VPN re-export split horizon** (the name is ours): a route that a VRF imported from the VPN table is never exported back into the VPN table. In the FRR source this is `is_route_injectable_into_vpn()` (`bgpd/bgp_mplsvpn.h`), which returns false for a path whose parent sits in a VPN table.

So a VRF exports what it learned locally: connected and static routes, and routes from its Customer Edge (CE) router. It never exports a route that arrived over MP-BGP. The rule stops one VRF from quietly passing tenant A's routes on to tenant B, and it shapes how hub-and-spoke networks must be built.

Routes leaked between two VRFs on the *same* router with the shortcut syntax fall under the rule too, because FRR passes them through its VPN table on the way ([FRR user guide, VRF Route Leaking](https://docs.frrouting.org/en/latest/bgp.html#vrf-route-leaking)). The practical consequence is that sharing never chains. If VRF B should see A's routes and C should see them too, then C must import A's own RT. It can't pick them up second-hand from B.

```show
title: "One lab's RT lists, and the routes they let through"
text: "The RT lists of mpls-l3vpn-topologies-shared-services after Task 1, from its configs, and what two of the VRFs held in a real run."
scene:
  type: table
  from: "mpls-l3vpn-topologies-shared-services Task 1 configs, show bgp vrf on pe2 and pe3"
simplifies: "Only the RTs are shown, not the RDs; the hub VRFs' learned routes were not captured."
tables:
  "RT lists":
    columns: [VRF, exports, imports]
    rows:
      - [pe1 corp, "65000:101, 65000:901", "65000:100, 65000:900"]
      - [pe2 corp, "65000:101, 65000:901", "65000:100, 65000:900"]
      - [pe3 hub-in, "—", "65000:101"]
      - [pe3 hub-out, "65000:100", "—"]
      - [pe3 shared, "65000:900", "65000:901"]
simulate:
  - caption: "Spoke routes go out with 65000:101, and only hub-in imports 101: spokes to hub, one way."
    mark: {"RT lists": {pe1 corp: {exports: info}, pe3 hub-in: {imports: info}}}
  - caption: "The hub's summary goes out of hub-out with 65000:100, which both spokes import. In the run, pe2's corp held 192.168.0.0/16 from pe3, but no route to spoke 1's 192.168.1.0/24: the spokes never import each other's 101."
    mark: {"RT lists": {pe3 hub-out: {exports: ok}, pe2 corp: {imports: ok}}}
  - caption: "The second pair is for shared services: spokes export 65000:901, which only shared imports, and shared exports 65000:900, which the spokes import. In the run, pe3's shared held both spokes' LANs, and both spokes held 172.16.100.0/24."
    mark: {"RT lists": {pe3 shared: ok}}
```

## Two-VRF Hub-and-Spoke L3VPN

Many enterprises forbid direct branch-to-branch traffic. Every packet from Spoke 1 to Spoke 2 must pass through a central headquarters firewall or Intrusion Detection System (IDS) behind the **Hub CE**. Think of a bank where local branches can't wire cash directly to one another: every transfer passes through the central vault for inspection.

The specification has this customer in mind. It says traffic between two sites can be forced through a third, for example because the firewall is there ([RFC 4364 §1.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.1)). The lesson's own comparison: the alternative is a firewall at every branch, each with its own rules to keep in step, and a hub trades that for one inspection point and a longer path.

To force that detour across an MPLS core, operators split the Route Target into an **asymmetric pair**:

- **Spoke RT** (`65000:101` in the lab): exported by every spoke VRF, imported only by the hub.
- **Hub RT** (`65000:100`): exported only by the hub, imported by every spoke VRF.

| VRF | Export RT | Import RT | What it holds in the lab |
|---|---|---|---|
| **`corp`** on each spoke PE (`pe1`, `pe2`) | `65000:101` (Spoke) | `65000:100` (Hub) | Its own Local Area Network (LAN), plus the hub's `192.168.0.0/16` summary. Never the other spoke's `/24` |
| **`hub-in`** on the hub PE (`pe3`) | none | `65000:101` (Spoke) | Both spoke `/24`s, which it advertises to the Hub CE |
| **`hub-out`** on `pe3` | `65000:100` (Hub) | none | The `192.168.0.0/16` summary learned from the Hub CE, which it exports to every spoke |

Why does the hub PE need **two** VRFs and two links (or two 802.1Q subinterfaces) to the Hub CE?

Suppose `pe3` put the spoke routes and the Hub CE into a **single** VRF. A packet from Spoke 1 (`192.168.1.10`) to Spoke 2 (`192.168.2.10`) arrives at `pe3`. That one VRF already holds the more specific `192.168.2.0/24` via `pe2`. Longest-prefix match sends the packet straight back into the core towards `pe2`, **past the firewall, not through it**.

Splitting `pe3` into `hub-out` and `hub-in` forces the detour. `hub-out` knows only one way to `192.168.0.0/16`: the Hub CE. `hub-in` knows the spokes, but packets only enter it after the Hub CE has seen them. RFC 4364 describes the two RTs but doesn't prescribe this pair of VRFs. It does provide the building block: two circuits from one site may map to different forwarding tables when policy asks for it, and its example has a firewall on one of them ([RFC 4364 §3.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-3.3)). The result is this path:

```mermaid
flowchart TD
  S1["pe1 (VRF corp)<br/>matches 192.168.0.0/16 via pe3"] -->|"MPLS (VPN label of hub-out)"| HO["pe3 (VRF hub-out)<br/>only knows the Hub CE"]
  HO -->|"plain IPv4"| CE["Hub CE / firewall<br/>inspects · matches 192.168.2.0/24"]
  CE -->|"plain IPv4"| HI["pe3 (VRF hub-in)<br/>holds both spoke /24 routes"]
  HI -->|"MPLS (VPN label of pe2's corp)"| S2["pe2 (VRF corp)"]
```

Step through one packet with the labels the lab used. Two kinds of label ride on it:

- an outer **transport label**, handed out by the Label Distribution Protocol (LDP), which carries the packet across the core to the right PE;
- an inner **VPN label**, handed out by MP-BGP, which tells that PE which VRF to look in.

```show
title: "One packet from Spoke 1 to Spoke 2, through the hub"
text: Step through h1's packet to 192.168.2.10 with the routes and labels read from the hub-and-spoke lab.
simplifies: pe3 is drawn as its two VRFs, hub-out and hub-in, one box each; in the lab they are one router with two links to ce-hub. Return traffic and the LDP and BGP sessions are not shown.
stage:
  nodes:
    h1: {at: [40, 250], kind: host, label: 192.168.1.10}
    pe1: {at: [190, 250], label: "corp"}
    p1: {at: [400, 250], label: "P router"}
    pe2: {at: [610, 250], label: "corp"}
    h2: {at: [760, 250], kind: host, label: 192.168.2.10}
    hubout: {at: [250, 100], label: "pe3 hub-out"}
    hubin: {at: [550, 100], label: "pe3 hub-in"}
    ce: {at: [400, 20], label: "ce-hub firewall"}
  links:
    - h1-pe1
    - pe1-p1
    - p1-pe2
    - pe2-h2
    - p1-hubout
    - p1-hubin
    - hubout-ce
    - hubin-ce
tables:
  "lookups for 192.168.2.10":
    columns: [where, best match, action]
    rows:
      - [pe1 corp, "—", "—"]
simulate:
  - caption: "h1 sends to 192.168.2.10. pe1's VRF corp has no route for 192.168.2.0/24, because spokes never import each other's routes. The longest match is the hub's summary 192.168.0.0/16, via pe3 with VPN label 80."
    send:
      - {from: h1, to: pe1, label: "IPv4 → 192.168.2.10", color: "#1c7ed6", pdu: {proto: IPv4, source: 192.168.1.10, destination: 192.168.2.10}}
    tables: {"lookups for 192.168.2.10": {set: [[pe1 corp, 192.168.0.0/16, "push 80, then 18 (to pe3)"]]}}
  - caption: "pe1 pushes two labels: 80 for hub-out, then transport label 18 for pe3's loopback 10.255.0.4. p1 is the last hop before pe3, so pe3 asked for Penultimate Hop Popping (PHP): p1 pops 18 and forwards with only 80 left."
    send:
      - {from: pe1, to: p1, label: "[18 | 80] IPv4", color: "#1c7ed6", pdu: {proto: MPLS + IPv4, outer label: 18, VPN label: 80, destination: 192.168.2.10}, tag: [outer label, VPN label]}
      - {from: p1, to: hubout, label: "[80] IPv4", color: "#1c7ed6", pdu: {proto: MPLS + IPv4, VPN label: 80, destination: 192.168.2.10}, tag: [VPN label]}
  - caption: "pe3 maps label 80 to VRF hub-out. hub-out holds only what the Hub CE told it: 192.168.0.0/16 via 10.0.14.1. The packet leaves as plain IPv4 towards the firewall."
    send:
      - {from: hubout, to: ce, label: "IPv4 → 192.168.2.10", color: "#1c7ed6"}
    tables: {"lookups for 192.168.2.10": {set: [[pe3 hub-out, 192.168.0.0/16, "to ce-hub 10.0.14.1"]]}}
  - caption: "The firewall inspects the packet. ce-hub learned 192.168.2.0/24 from hub-in (its AS_PATH is 65000), so it sends the packet back to pe3 on the other link, 10.0.13.0."
    send:
      - {from: ce, to: hubin, label: "IPv4 → 192.168.2.10", color: "#2b8a3e"}
    ports: {ce:hubin: {text: inspected, tone: ok}}
    tables: {"lookups for 192.168.2.10": {set: [[ce-hub, 192.168.2.0/24, "to pe3 hub-in 10.0.13.0"]]}}
  - caption: "hub-in imported pe2's 192.168.2.0/24 with VPN label 81. pe3 pushes 81, then transport label 17 for pe2's loopback 10.255.0.3. p1 pops 17 (PHP again)."
    send:
      - {from: hubin, to: p1, label: "[17 | 81] IPv4", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, outer label: 17, VPN label: 81, destination: 192.168.2.10}, tag: [outer label, VPN label]}
      - {from: p1, to: pe2, label: "[81] IPv4", color: "#2b8a3e"}
    tables: {"lookups for 192.168.2.10": {set: [[pe3 hub-in, 192.168.2.0/24, "push 81, then 17 (to pe2)"]]}}
  - caption: "pe2 maps label 81 to its VRF corp, where 192.168.2.0/24 is connected, and delivers the packet to h2. Every spoke-to-spoke packet crosses the core twice."
    send:
      - {from: pe2, to: h2, label: "IPv4 → 192.168.2.10", color: "#2b8a3e"}
    tables: {"lookups for 192.168.2.10": {set: [[pe2 corp, 192.168.2.0/24, "connected, to h2"]]}}
```

Two costs come with the design. Spoke-to-spoke traffic crosses the core **twice** and uses the hub's capacity and adds its latency: that's the price of inspection. And the hub must be reachable. If `pe3` or the Hub CE fails, the spokes lose each other too, because they never held each other's routes. The lesson's own view: for a security design that is usually the better way to fail, because when inspection is down, traffic stops instead of slipping past it. If the business can't accept that, the answer is a second hub, not a direct spoke route.

In return, the policy lives entirely in routing. Adding a tenth spoke means giving its VRF the same two RTs as the others. Nothing changes on the hub's lists or on the existing spokes.

You can see the detour from a host. A traceroute from `h1` to `h2` in the lab lists `ce-hub` (`10.0.13.1`) and then `pe3`'s `hub-in` address (`10.0.13.0`) among its hops. The silent hops (`*`) are the P router, a core-only label switching router, which drops MPLS packets whose Time to Live (TTL) ran out.

<details class="deeper"><summary>Going deeper: why the Hub CE must not hand the spoke routes back</summary>

The Hub CE learns both spoke `/24`s from `hub-in`, with `AS_PATH 65000`. What stops it from advertising them back to `hub-out`, which would put specific spoke routes into every spoke VRF and let spokes bypass the hub?

Two things, one from BGP and one from the lab's policy.

First, BGP loop detection. `pe3` is in Autonomous System (AS) `65000`, and a route whose `AS_PATH` already contains the receiver's own AS is treated as a loop and not used (RFC 4271 §9.1.2). The Hub CE would pass the routes on as `65200 65000`, so `hub-out` would ignore them unless `allowas-in` were configured there.

Second, the lab doesn't rely on that alone. `ce-hub`'s configuration sends `hub-in` nothing at all (a deny-everything route map outbound) and accepts nothing from `hub-out`. Towards `hub-out` it permits only `192.168.0.0/16` and its own loopback `192.168.10.1/32`. It originates both itself, so their `AS_PATH` is just `65200`.

That is why every spoke sees `192.168.0.0/16` with path `65200`: a fresh summary, not a relayed spoke route.

</details>

<details class="deeper"><summary>Going deeper: two spokes on the same PE, and half-duplex VRFs</summary>

The two-VRF hub works because the spoke PE's VRF holds only its own site and the hub's summary. But what if Spoke 1 and Spoke 3 are both attached to the *same* spoke PE, in the same VRF `corp`? That VRF now holds both sites' `/24`s as local routes. Spoke 1 reaches Spoke 3 inside the PE without ever visiting the hub. RTs can't help, because no route crosses MP-BGP.

The fix mirrors the hub: split the spoke PE too. A **half-duplex VRF** design gives the spoke PE two VRFs:

- an *upstream* VRF that forwards traffic from the spokes towards the hub, typically holding little more than a default route;
- a *downstream* VRF that forwards traffic from the hub back to the spokes.

Each spoke interface receives traffic into the upstream VRF but is reached through the downstream VRF. So the PE has no single table in which one spoke can see another. Cisco documents this as the "MPLS VPN Half-Duplex VRF" feature, configured on the spoke PE, and notes that it removes the earlier requirement of one VRF per spoke. Its reason is practical: a VRF per spoke is complex to manage and uses much more memory.

</details>

<details class="deeper"><summary>Going deeper: the same shape used for scale, not security</summary>

Hub-and-spoke also solves a different problem. In an any-to-any VPN, every PE with a site in that VPN holds all of the VPN's routes, even a small PE with one branch behind it. RFC 7024 calls its answer *Virtual Hub-and-Spoke* ([RFC 7024 §1](https://www.rfc-editor.org/rfc/rfc7024.html#section-1)).

A few PEs act as virtual hubs and keep every route. The rest act as virtual spokes. A virtual spoke keeps only its own sites' routes plus a default route from its hub, tagged with an RT that only that hub's spokes import. Traffic to a distant site goes to the hub PE, which looks it up and sends it on.

Compare the two designs:

- In the lab, the hub's VRFs are split so that packets must leave the PE and visit a firewall.
- In RFC 7024, the hub PE itself forwards the packet, because nothing needs inspecting. The aim is smaller tables on the spoke PEs.

The tool is identical in both: different import and export lists. Only the goal differs, so ask which one a network is after before you "simplify" its RTs.

RFC 7024, on Virtual Hub-and-Spoke, was written in 2013 by engineers from AT&T, Verizon, Orange, Juniper and Arktan ([RFC 7024](https://www.rfc-editor.org/rfc/rfc7024.html)).

</details>

```quiz
question: "pe1's VRF corp holds 192.168.1.0/24 (its own LAN) and 192.168.0.0/16 via pe3. Why does a packet for 192.168.2.10 go to the hub instead of straight to pe2?"
choices:
  - text: "Because pe1 has no route for 192.168.2.0/24: corp never imports the spoke RT, so the hub's summary is the only match"
    correct: true
    why: "pe2's corp exports 192.168.2.0/24 with 65000:101, which only hub-in imports. pe1's corp imports 65000:100 and sees just the summary, so longest-prefix match picks it."
  - text: "Because the summary has a better BGP local preference than the /24"
    why: "pe1 never receives the /24, so there is nothing to compare. Longest-prefix match would prefer a /24 over a /16 anyway."
  - text: "Because the P router forces all VPN traffic through pe3"
    why: "p1 only switches labels; it knows nothing about VPNs. The choice is made by pe1's VRF table."
  - text: "Because pe1 and pe2 have no MP-BGP session"
    why: "In the lab they do (every PE peers with every other). The routes simply aren't imported, because of the RT lists."
```

## Multi-tenant Shared Services and the overlapping-address boundary

A **Shared Services** (or **extranet**) VRF hosts central infrastructure that several independent customer VPNs must reach, such as DNS, Network Time Protocol (NTP) or monitoring servers on `172.16.100.0/24`. The customers must still stay strictly apart from one another.

The word *extranet* comes from the ownership of the sites. If one enterprise owns every site in a VPN, it's an intranet; if different enterprises do, it's an extranet, and one site may belong to several VPNs at once ([RFC 4364 §1.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.1)). The lesson's own reasoning: without that option, the provider would have to place a copy of the server inside every customer's VPN.

Using one symmetric RT (`65000:900`) on `shared` and every customer VRF would destroy that isolation. Tenant A would export `65000:900`, tenant B would import `65000:900`, and every tenant would see every other one.

Instead, shared services uses a second **asymmetric RT pair**:

- **`vrf shared`** exports **`65000:900`** (its own `172.16.100.0/24` only) and imports **`65000:901`**.
- **Each subscriber VRF** adds **`export 65000:901`** and **`import 65000:900`** alongside its existing VPN RTs.

This pattern is in the specification too, for a job the provider has itself. Its management system must reach the CE routers of many customers, and those routers must not reach each other. RFC 4364 solves it with two RTs: one on the management system's address, which every managed VRF imports, and one on the CE addresses, which only the management VRF imports ([RFC 4364 §12](https://www.rfc-editor.org/rfc/rfc4364.html#section-12)). Replace "management system" with "DNS server" and you have this section.

```mermaid
flowchart LR
  A["Tenant A VRF<br/>export 65000:901<br/>import 65000:900"] -->|"Tenant A prefixes (RT 65000:901)"| SH["Shared Services VRF<br/>export 65000:900<br/>import 65000:901"]
  SH -->|"172.16.100.0/24 (RT 65000:900)"| A
  SH -->|"172.16.100.0/24 (RT 65000:900)"| B["Tenant B VRF<br/>export 65000:901<br/>import 65000:900"]
  B -->|"Tenant B prefixes (RT 65000:901)"| SH
```

Tenant A never imports tenant B's routes: B exports `65000:901`, and A's import list doesn't contain it. And `vrf shared` never passes tenant A's routes on to tenant B, because of the re-export split horizon. The card below follows the routes, not the packets, through the `shared-services` and `extranet-overlap` labs: `corp` on `pe1` and `cust-b` on `pe2` both subscribe to `shared` on `pe3`.

```show
title: "Who imports what: routes into and out of vrf shared"
text: Step through the BGP updates between three VRFs, with the RDs and RTs from the labs.
simplifies: The three PEs' VRFs are drawn as boxes around one MP-BGP cloud; in the lab each PE peers directly with the others. Only one prefix per VRF is shown.
stage:
  nodes:
    corp: {at: [60, 60], label: "pe1 VRF corp"}
    custb: {at: [60, 240], label: "pe2 VRF cust-b"}
    bgp: {at: [320, 150], kind: switch, label: "MP-BGP VPNv4"}
    shared: {at: [580, 150], label: "pe3 VRF shared"}
  links:
    - corp-bgp
    - custb-bgp
    - bgp-shared
tables:
  "pe3 VRF shared":
    columns: [prefix, learned from]
    rows:
      - [172.16.100.0/24, connected (srv)]
  "pe2 VRF cust-b":
    columns: [prefix, learned from]
    rows:
      - [192.168.20.0/24, connected (h4)]
simulate:
  - caption: "pe1 exports corp's 192.168.1.0/24 with RD 10.255.0.1:100 and two RTs: 65000:101 for the hub-and-spoke VPN and 65000:901 for shared services."
    send:
      - {path: [corp, bgp, shared], label: "192.168.1.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.1:100", NLRI: 192.168.1.0/24, RT: ["65000:101", "65000:901"]}, tag: [NLRI, RT]}
    tables: {"pe3 VRF shared": {set: [[192.168.1.0/24, "pe1 (RT 901)"]]}}
  - caption: "pe2 exports cust-b's 192.168.20.0/24 with RD 10.255.0.3:200 and RTs 65000:200 and 65000:901. shared imports it too."
    send:
      - {path: [custb, bgp, shared], label: "192.168.20.0/24", color: "#e8590c", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.3:200", NLRI: 192.168.20.0/24, RT: ["65000:200", "65000:901"]}, tag: [NLRI, RT]}
    tables: {"pe3 VRF shared": {set: [[192.168.20.0/24, "pe2 (RT 901)"]]}}
  - caption: "pe3 exports shared's own prefix with RT 65000:900. Both corp and cust-b import 900, so both learn a way to srv."
    send:
      - {path: [shared, bgp, corp], label: "172.16.100.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.4:300", NLRI: 172.16.100.0/24, RT: "65000:900"}, tag: [NLRI, RT]}
      - {path: [shared, bgp, custb], label: "172.16.100.0/24", color: "#2b8a3e"}
    tables: {"pe2 VRF cust-b": {set: [[172.16.100.0/24, "pe3 (RT 900)"]]}}
  - caption: "shared does not re-export the two tenant routes it imported: they came from the VPN table, so FRR's split horizon keeps them out. pe3's only route with RD 10.255.0.4:300 is 172.16.100.0/24."
    send:
      - {path: [shared, bgp], label: "192.168.1.0/24?", color: "#c92a2a", drop: "imported, not re-exported"}
  - caption: "cust-b does see corp's update on pe2, because BGP sends every VPN route to every PE. But it carries 65000:101 and 65000:901, and cust-b imports only 65000:200 and 65000:900, so it is ignored. The tenants stay apart."
    send:
      - {path: [bgp, custb], label: "192.168.1.0/24", color: "#c92a2a", drop: "no matching RT"}
```

A tenant can take part in **both** topologies at once. In the lab, `corp`'s spoke routes carry `RT:65000:101` and `RT:65000:901`. `hub-in` imports them for the hub-and-spoke VPN, `shared` imports them for the shared services, and the other spoke ignores both tags.

Remember what RTs do and don't control (the lesson's own reasoning). They decide who has a *route*. They don't look at packets, so every host in the shared network can be reached by every subscriber on every port unless a firewall or an access list says otherwise. And the shared server has routes to all of them, which makes it a valuable target. Isolation between tenants is only as good as the hardening of the one place they meet.

### Where overlapping addresses break

Unique **Route Distinguishers (RDs)** let two customers on the same PE both use `192.168.1.0/24` inside MP-BGP. On `pe1`, `corp` exports `10.255.0.1:100:192.168.1.0/24` and `cust-b` exports `10.255.0.1:200:192.168.1.0/24`. To BGP these are two different 12-byte prefixes. **That protection ends the moment a route is imported into a VRF.**

Overlap is normal, not a sign of bad planning. Private addresses can be used by any enterprise without asking anyone, and are only unique inside that enterprise ([RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3)). Two unrelated companies picking the same block is to be expected.

The VPN design draws its limit exactly here. Two VPNs that share a site may still overlap, but only as long as systems with the duplicated addresses don't need to talk to the shared site ([RFC 4364 §1.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.3)). An extranet server is such a shared site.

Importing strips the 8-byte RD, because a VRF's table is an ordinary Internet Protocol version 4 (IPv4) Routing Information Base (RIB). Say both tenants export `192.168.1.0/24` with `RT 65000:901`. Both land as plain `192.168.1.0/24` inside `vrf shared`: two paths to one destination. Nothing in a reply from the server says which tenant it was meant for.

The `extranet-overlap` lab runs exactly this what-if. With both tenants exporting `65000:901`, `pe3`'s `shared` table held two paths for `192.168.1.0/24`. They had the same next hop (`pe1`), the same metric and different VPN labels (`80` for `corp`, `81` for `cust-b` in one run). FRR found them equal on everything it compares and marked both `multipath`: it installed **both** labels as an equal-cost pair.

FRR turns on BGP multipath by default, up to the compiled limit (`bgpd.c` sets `maximum-paths` to `multipath_num` for internal and external BGP). With multipath at 1 it would pick one winner instead.

Either way one tenant loses. In that run `h1` (`corp`) got its replies from the server, and `h3` (`cust-b`) lost every ping without an error: its replies were sent on `corp`'s label, to the other `192.168.1.10`. Which tenant loses can change from run to run. That one of them does, doesn't.

So every prefix imported into a shared VRF must be **unique inside that VRF**. Operators enforce that in one of three ways:

1. **Scope the extranet RT export** to sites or prefixes that don't overlap, using per-site RTs or an export route map that matches a prefix list. The `extranet-overlap` lab does this: only `cust-b`'s site on `pe2` (`192.168.20.0/24`) exports `65000:901`.
2. **Assign non-overlapping subnets** to the hosts that need shared services.
3. **Translate** the overlapping site with Network Address Translation (NAT) at its edge, so it appears under a unique address inside `vrf shared`.

```quiz
question: "corp on pe1 and cust-b on pe1 both use 192.168.1.0/24 with different RDs. Why is that fine in their own VPNs but broken if both export RT 65000:901 to shared?"
choices:
  - text: "The RD keeps them apart only inside VPNv4; importing into shared strips it, and one IPv4 table can't tell the two 192.168.1.0/24 routes apart"
    correct: true
    why: "Inside MP-BGP the RD makes two different prefixes. In vrf shared they are two paths to one prefix, so replies go to one tenant (or are split between them), never reliably to both."
  - text: "Two PEs may not export the same RT"
    why: "Many PEs export the same RT all the time; that's how a VPN with many sites works. The problem is the duplicate prefix inside one VRF."
  - text: "BGP rejects the second route as a loop"
    why: "Nothing loops: both routes arrive normally and are both imported. The lab's what-if shows two paths in shared."
  - text: "Giving cust-b a different RD would fix it"
    why: "They already have different RDs (10.255.0.1:100 and :200). The RD never reaches the VRF table, so changing it changes nothing there."
```

## Scaling RT policy: Route Target Constrain (RFC 4684)

In the labs, every PE peers with every other PE. A large network uses **Route Reflectors (RRs)** instead. Each PE peers with one or two RRs, and an RR reflects each VPNv4 route it receives to all its other clients. So every PE receives every VPN route and throws away the ones whose RTs match none of its VRFs. RFC 4364 asks a PE to discard them on arrival ([RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2)). FRR keeps them by default, and has a setting to turn that off ([FRR user guide](https://docs.frrouting.org/en/latest/bgp.html#clicmd-bgp-retain-route-target-all)). That is why the labs can show you, on one PE, VPN routes that none of its VRFs import.

Picture what that means at scale (an illustration, not a measured network). A provider has a few thousand VRFs, and one PE hosts ten of them. Almost every update that PE receives is parsed, checked against its import lists and discarded. The RR sends all of them, and the PE spends memory and Central Processing Unit (CPU) time on routes it can never use.

The reflector has the bigger problem. By default it must be sized for *all* VPN routes in the network, because it can't know which ones its clients need ([RFC 4684 §7](https://www.rfc-editor.org/rfc/rfc4684.html#section-7)). Splitting VPNs across several reflectors by hand is possible, but then every new VPN on a PE raises the question of which reflector serves it.

**Route Target Constrain (RTC)** moves the filter to the sender. It defines a BGP address family for RT membership (**Address Family Identifier (AFI) 1, Subsequent Address Family Identifier (SAFI) 132**). Each PE advertises the RTs it imports as RTC routes. A BGP speaker then sends a VPN route to a peer only if that peer has advertised one of the route's RTs, or the default RTC route, which means "send me everything" (RFC 4684 §6). So membership flows one way and VPN routes flow back the other way.

**Why use BGP for this?** An earlier idea, cooperative route filtering, had a router hand its neighbor a filter list. That works between two neighbors. The authors of RFC 4684 wanted the information to travel further, across reflectors and even between providers, and to handle asymmetric designs such as hub-and-spoke. They could have extended the filter format. They chose routes instead, because BGP already spreads information without loops, inside one network and between networks ([RFC 4684 §1](https://www.rfc-editor.org/rfc/rfc4684.html#section-1)).

**What it costs.** RTC pays off only when membership is sparse: if every PE imports nearly every RT, there is little left to filter ([RFC 4684 §7](https://www.rfc-editor.org/rfc/rfc4684.html#section-7)). It also adds a dependency. A PE whose membership route is missing doesn't get an error. It simply never hears the VPN routes, so on an RTC network an empty VPN table is a reason to check the membership routes too. And it isn't a security boundary: the RFC says these filters aren't meant for that purpose ([RFC 4684 §8](https://www.rfc-editor.org/rfc/rfc4684.html#section-8)).

The labs don't run RTC, and FRR 10.4 has no address family for it ([FRR source, address family list](https://github.com/FRRouting/frr/blob/stable/10.4/lib/iana_afi.h)). The next card is therefore a thought experiment.

```show
title: "Route Target Constrain: a PE tells the RR what it wants"
text: Suppose the lab's three PEs used a route reflector. Step through the RTC routes and one VPN route.
simplifies: A made-up route reflector added to the lab's PEs and RTs; the BGP OPEN with its capabilities, keepalives and withdrawals are not shown.
stage:
  nodes:
    rr: {at: [320, 40], label: "route reflector"}
    pe1: {at: [80, 220], label: "imports 100, 200, 900"}
    pe2: {at: [320, 220], label: "exports 101"}
    pe3: {at: [560, 220], label: "imports 101, 901"}
  links:
    - rr-pe1
    - rr-pe2
    - rr-pe3
tables:
  "rr: RTC routes received":
    columns: [from, wants RTs]
    rows:
      - [pe1, "—"]
      - [pe3, "—"]
simulate:
  - caption: "The RR advertises the default RTC route (prefix length 0) to its clients: send me every VPN route. RFC 4684 §4 names this case: a route reflector talking to its PE clients."
    send:
      - {from: rr, to: pe1, label: "RTC default /0", color: "#868e96"}
      - {from: rr, to: pe2, label: "RTC default /0", color: "#868e96"}
      - {from: rr, to: pe3, label: "RTC default /0", color: "#868e96"}
  - caption: "pe1 advertises one RTC route per RT its VRFs import: 65000:100 and 65000:900 for corp, 65000:200 for cust-b. Then an End-of-RIB marker for SAFI 132: that's all of them."
    send:
      - {from: pe1, to: rr, label: "RTC 65000:100 …", color: "#1c7ed6", pdu: {proto: BGP UPDATE (RTC), AFI/SAFI: 1/132, origin AS: 65000, RTs: ["65000:100", "65000:200", "65000:900"]}, tag: [RTs]}
    tables: {"rr: RTC routes received": {set: [[pe1, "100, 200, 900"]]}}
  - caption: "pe3 does the same for hub-in and shared: 65000:101 and 65000:901."
    send:
      - {from: pe3, to: rr, label: "RTC 65000:101 …", color: "#1c7ed6", pdu: {proto: BGP UPDATE (RTC), AFI/SAFI: 1/132, origin AS: 65000, RTs: ["65000:101", "65000:901"]}, tag: [RTs]}
    tables: {"rr: RTC routes received": {set: [[pe3, "101, 901"]]}}
  - caption: "pe2 sends its spoke route, 192.168.2.0/24 with RT 65000:101. The RR checks each client's RTC routes: only pe3 asked for 101."
    send:
      - {from: pe2, to: rr, label: "VPNv4 192.168.2.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.3:100", NLRI: 192.168.2.0/24, RT: "65000:101"}, tag: [NLRI, RT]}
  - caption: "The RR reflects the route to pe3 only. pe1 never receives it, so there is nothing for pe1 to parse and discard."
    send:
      - {from: rr, to: pe3, label: "VPNv4 192.168.2.0/24", color: "#2b8a3e"}
    ports: {rr:pe1: {text: "filtered: no 101", tone: muted}, rr:pe3: {text: "wants 101", tone: ok}}
```

An RTC route is small. Its Network Layer Reachability Information (NLRI) is the advertising network's Autonomous System (AS) number, 4 bytes, followed by the 8-byte Route Target: a prefix of up to 96 bits. A shorter prefix length acts as a wildcard. Every length other than 0 must be at least 32 bits, because the origin AS can't be cut short (RFC 4684 §4).

Why carry the AS number at all, when the filter only needs the RT? Between providers, several networks may ask for the same RT. With the AS in the key those requests stay separate routes, so BGP can pick a best path towards each network and prune the rest ([RFC 4684 §3.1](https://www.rfc-editor.org/rfc/rfc4684.html#section-3.1)).

```figure
type: header
title: One RTC route in an MP_REACH_NLRI attribute, for pe1's RT 65000:100
note: "Layout from RFC 4684 §4."
fields:
  - {name: Length, bits: 8, value: 96, about: "Prefix length in bits: 96 is one exact RT; 0 is the default route target"}
  - {name: Origin AS, bits: 32, value: 65000, about: "The AS of the speaker that advertises the membership"}
  - {name: Route Target, bits: 64, value: "65000:100", highlight: true, about: "The 8-byte Route Target extended community the PE imports"}
```

<details class="deeper"><summary>Going deeper: how an RR uses RTC routes, and the start-up order</summary>

The RR treats the RTC routes it receives from each client as that client's **outbound filter**. When a membership route arrives or is withdrawn, the speaker re-examines what it has sent that peer. It sends only the minimum set of VPN updates and withdrawals to move from the old state to the new (RFC 4684 §6). So when a new VRF appears on a PE, the PE advertises one new RTC route, and the RR sends it exactly the matching VPN routes.

The order matters during start-up. If a PE sent its VPN routes before the RR knew which RTs each client wanted, the RR would have to send everything and then withdraw. So RFC 4684 §6 says speakers SHOULD send an End-of-RIB marker for the RTC address family (AFI 1, SAFI 132) once their initial membership routes are out, whether or not graceful restart is on. The VPN route exchange should follow it. A speaker that holds back VPN routes until that marker arrives MUST limit the wait; the RFC's default is 60 seconds.

A route target written as a shorter prefix can match a whole family. A prefix that covers only the origin AS and the first part of the RT can ask for, say, every RT one administrator assigns. The default route target (length 0) is the extreme case.

RFC 4684 appeared in November 2006, with Pedro Marques of Juniper Networks as its first author and colleagues from Juniper and Cisco ([RFC 4684](https://www.rfc-editor.org/rfc/rfc4684.html)).

</details>

```quiz
question: "With RTC, a new VRF that imports RT 65000:777 is created on pe1. What does pe1 have to do so the route reflector starts sending it those routes?"
choices:
  - text: "Advertise an RTC route for 65000:777 to the RR"
    correct: true
    why: "The RR sends a client only VPN routes whose RTs the client has asked for. One new membership route makes the RR re-check and send the matching routes."
  - text: "Nothing: the RR already sends every VPN route to every client"
    why: "That is the behavior without RTC. With RTC, a route goes to a client only if the client advertised one of its RTs (or the default RTC route)."
  - text: "Reset its BGP session so the RR re-sends the full table"
    why: "RFC 4684 §6 makes the RR re-evaluate when membership changes, so no reset is needed; a reset would also drop all of pe1's other VPN routes for a while."
```

## Operating and troubleshooting MPLS L3VPNs layer by layer

An MPLS L3VPN stacks three layers that fail independently: the **underlay**, the **overlay control plane**, and the **MPLS data plane**. A symptom such as "Site 1 can't reach Site 2" can come from any of them. A useful habit is to check from the bottom up, and in **both directions**: a VPN is two one-way paths that can break separately.

The layering that makes this hard to debug is there on purpose. If every router had to know every customer's routes, the size of one router's table would limit the whole service. So core routers carry no VPN routes at all, only routes to the PEs ([RFC 4364 §1.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.5)). The lesson's own reading: the price is paid by whoever is on call. The core router in the middle of the broken path can't tell you anything about the customer: it has never heard of the prefix. You have to learn the customer's side from the two PEs, and only the label path from the core.

Going bottom up saves time because each layer rests on the one below. A dead label path makes a perfectly good VPN route useless, while a wrong RT never harms the label path.

```mermaid
flowchart TD
  L1["Layer 1: Underlay IGP & LDP<br/>Links up · IS-IS adjacencies · metrics · LDP Operational · loopback bindings"] --> L2["Layer 2: Overlay MP-BGP VPNv4 & VRF<br/>Session Established · RD/RT match · valid VPN label >= 16 · both PEs"]
  L2 --> L3["Layer 3: Data Plane & MTU<br/>2-label ingress FIB · core LFIB swap/PHP · egress LFIB → VRF · MTU headroom"]
```

```show
title: "Bottom up, and in both directions"
text: "The order to check an L3VPN in, one layer at a time. Each step names what to look at; the command for it is in the caption."
scene:
  type: lanes
  from: "method of this section; FRR commands as used in the mpls-l3vpn labs"
  lanes: [{under: "1 underlay"}, {over: "2 overlay"}, {data: "3 data plane"}]
  slots: [{a: "first"}, {b: "then"}, {c: "then"}]
simplifies: "A method, not a capture: no output is shown. Run each step on both PEs, since a VPN is two one-way paths."
simulate:
  - caption: "Underlay first: are the IGP neighbors up (show isis neighbor) and is there a path between the PE loopbacks (show ip route 10.255.0.3)?"
    pins: {now: a}
    mark: {under.a: {text: "IGP neighbors, path", tone: info}}
  - caption: "Is LDP up (show mpls ldp neighbor), and does every PE loopback have a label that is in use (show mpls ldp binding)?"
    pins: {now: b}
    mark: {under.b: {text: "LDP sessions, labels", tone: info}}
  - caption: "Any link costed out at 16777214 while its neighbor is up? That is LDP–IGP sync at work (show isis mpls ldp-sync)."
    pins: {now: c}
    mark: {under.c: {text: "max-metric links", tone: info}}
  - caption: "Overlay: is the BGP session between the PEs Established (show bgp summary)?"
    pins: {now: a}
    mark: {over.a: {text: "PE-PE session", tone: info}}
  - caption: "Is the route in the VPN table on both PEs, with its RD, RT and a label of 16 or more (show bgp ipv4 vpn)?"
    pins: {now: b}
    mark: {over.b: {text: "VPN table, both PEs", tone: info}}
  - caption: "Did it reach the VRF (show bgp vrf <name> ipv4 unicast)? In the VPN table but not in the VRF means an import RT does not match."
    pins: {now: c}
    mark: {over.c: {text: "in the VRF?", tone: info}}
  - caption: "Data plane: the ingress PE's VRF route should carry two labels, transport then VPN (show ip route vrf <name>)."
    pins: {now: a}
    mark: {data.a: {text: "two labels at ingress", tone: info}}
  - caption: "The core swaps or pops the outer label (show mpls table), and the egress PE maps the VPN label to the VRF."
    pins: {now: b}
    mark: {data.b: {text: "swap, pop, VRF", tone: info}}
  - caption: "Last, the size: a ping with the don't-fragment bit set at the largest size (ping -M do -s) finds a link whose MTU is too small for the labels."
    pins: {now: c}
    mark: {data.c: {text: "MTU headroom", tone: info}}
```

### Layer 1: Underlay routing and label distribution

1. Verify physical links and Interior Gateway Protocol (IGP) adjacencies (for example, Intermediate System to Intermediate System (IS-IS)).
2. Check IGP metrics and the shortest path between PE loopbacks. A path's metric adds up every link on the way **plus** the remote PE's loopback, which is advertised as a prefix with its own metric. FRR's default IS-IS interface metric is `10`. In the lab, `pe3` reaches `pe1`'s loopback at metric `30`: `pe3`–`p1` `10`, `p1`–`pe1` `10`, and the loopback `10`.
3. Look for a link that suddenly costs the maximum while its adjacency is up.

   **LDP–IGP Synchronization (RFC 5443)** advertises a link at maximum cost while LDP isn't fully operational on it, so traffic avoids a link where labels can't flow yet. For IS-IS that cost is `2^24-2` (`16,777,214`, `0xFFFFFE`), one below the value that would remove the link from the topology altogether. For Open Shortest Path First (OSPF) it is `LSInfinity`, `0xFFFF` (RFC 5443 §2). The link stays in the topology, so it can still carry traffic as a last resort.

   The reason for the trick: LDP follows the routing protocol's shortest path but can't steer traffic away from a link by itself. If the routing protocol is up on a link and LDP isn't, plain IP still works there while VPN traffic vanishes. Raising the cost fixes that without changing either protocol ([RFC 5443 §2](https://www.rfc-editor.org/rfc/rfc5443.html#section-2)).
4. Verify LDP discovery and `Operational` sessions. Then check that every PE loopback `/32` has a label in both tables: the Label Information Base (LIB, every label learned) and the Label Forwarding Information Base (LFIB, the labels actually used for forwarding).

### Layer 2: Overlay control plane (MP-BGP VPNv4 and VRFs)

1. Confirm the MP-BGP VPNv4 session between PE loopbacks is `Established`.
2. Inspect the VPNv4 table on **both** PEs. Where the route stops tells you where to look:
   - **Missing from the VPNv4 table entirely**: look at the originating PE (missing redistribution, missing PE–CE route, or no VPN export).
   - **In the VPNv4 table with a valid next hop, but not in the target VRF**: the receiving VRF's **import** list doesn't match any of the route's RTs.
3. Check the VPN label advertised with the route. A label allocated for a VPN is never in the reserved range `0`–`15` (RFC 3032 §2.1), so a working route shows a label of **16 or more**. Without one, the ingress PE can't build its two-label stack, and the egress PE has no LFIB entry that leads into the VRF.

<details class="deeper"><summary>Going deeper: one label per VRF, per CE or per route</summary>

The labs show one VPN label for each VRF. That's a choice of the egress PE, not a rule. RFC 4364 leaves the scheme entirely to that PE and lists three ([RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2)):

- **One label per VRF.** It uses the fewest labels, but the egress PE must look up the destination address in the VRF after popping the label.
- **One label per attachment circuit** (roughly, per CE). The label already names the exit, so the VRF lookup can be skipped.
- **One label per route.** It uses the most labels. If a route moves to another circuit on the same PE, no new label has to be sent out.

FRR uses one label per VRF by default and can be set to one per next hop ([FRR user guide](https://docs.frrouting.org/en/latest/bgp.html#clicmd-label-vpn-export-allocation-mode-per-vrf-per-nexthop)). When you troubleshoot another vendor's PE, don't be surprised to see two prefixes of one customer with different labels. Both ends only need to agree on the label for each route.

</details>

```quiz
question: "On pe2, Site 1's prefix is in the VPNv4 table with next hop pe1 and a VPN label of 80, but it is missing from pe2's VRF. Which layer is at fault?"
choices:
  - text: "The overlay: pe2's VRF doesn't import any of the route's RTs"
    correct: true
    why: "The route crossed the core and MP-BGP intact, label and all. It stopped at the import step, which only the RT lists decide."
  - text: "The underlay: LDP has no label for pe1's loopback"
    why: "A missing transport label breaks forwarding to pe1, and you'd check it first if the VPNv4 route looked unhealthy. Here it arrived intact with a valid next hop, so the step that failed is the import."
  - text: "The data plane: the MTU is too small"
    why: "An MTU problem drops large packets; it can't remove a route from a table."
  - text: "pe1 forgot to export the route"
    why: "Then it wouldn't be in pe2's VPNv4 table at all."
```

### Layer 3: Data plane, encapsulation overhead, and path probes

1. On the ingress PE, confirm the VRF Forwarding Information Base (FIB) installs a **two-label stack**, outer transport label first. In the lab, `pe1`'s route to the hub summary reads `label 18/80`.
2. On the egress PE, confirm the LFIB maps the inbound VPN label straight to the destination VRF (`80 dev hub-out` on `pe3`).
3. Watch for **Maximum Transmission Unit (MTU)** trouble, described next.
4. Use **MPLS Label Switched Path (LSP) Ping and Traceroute** (RFC 8029) where the platform supports it, to test the labels themselves; see the fold below.

#### Labels make packets bigger

Each MPLS label adds a **4-byte** shim header, so a two-label L3VPN packet is 8 bytes bigger than the IPv4 packet inside it. A 1,500-byte customer packet is 1,508 bytes on the first core link. With Penultimate Hop Popping, the last core link carries one label (1,504 bytes), and the PE–CE link carries none.

```figure
type: stack
title: h1's 1,496-byte IPv4 packet to 192.168.10.1 behind the hub, hop by hop
layers:
  - {name: Ethernet, bytes: 14}
  - {name: Transport label, bytes: 4}
  - {name: VPN label, bytes: 4}
  - {name: IPv4 + ICMP, bytes: 1496}
hops:
  - {at: "h1 → pe1", values: {IPv4 + ICMP: "1496 B"}, drop: [Transport label, VPN label]}
  - {at: "pe1 → p1", values: {Transport label: "18", VPN label: "80", IPv4 + ICMP: "1504 B on wire"}}
  - {at: "p1 → pe3", values: {VPN label: "80", IPv4 + ICMP: "1500 B on wire"}, drop: [Transport label]}
  - {at: "pe3 → ce-hub", values: {IPv4 + ICMP: "1496 B"}, drop: [Transport label, VPN label]}
```

The "on wire" sizes count the MPLS payload, the labels plus the IP packet, which is what an interface's MTU limits. Where the too-small link sits decides what the sender sees. Two runs in the hub-and-spoke lab, which normally has 9,500-byte links, show the difference:

- **The ingress PE's own core link is too small.** With `pe1`'s link to `p1` set to an MTU of 1,500, `h1` sent a 1,500-byte ping with Don't Fragment (DF) set. `pe1` itself answered: "Frag needed and DF set (mtu = 1492)". Linux subtracts the label bytes it is about to push from the route's MTU. So the ingress PE can answer in plain IP, and Path MTU Discovery (PMTUD, RFC 1191) works.
- **A link inside the core is too small.** With `p1`'s link to `pe3` set to 1,500 instead, a 1,496-byte packet (1,500 bytes with its one remaining label) got through. A 1,497-byte packet was lost without any error. `p1` only switches labels. The Linux kernel's MPLS forwarding code checks the outgoing MTU; when the packet is too big, it counts a transmit error and drops it (`mpls_forward()` in `net/mpls/af_mpls.c`). No Internet Control Message Protocol (ICMP) message goes back, so the sender never learns a smaller size.

That second case is the classic **MTU black hole**: small pings and Transmission Control Protocol (TCP) handshakes work, but large transfers stall. The failure has its own document, RFC 2923, which calls it especially hard to debug because pings and some interactive sessions work ([RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html)). To find the largest packet the path carries, ping with the IPv4 DF bit set and step the size (`total IPv4 bytes = ICMP payload + 28`).

**Why does the internet rely on an error message for this?** Before RFC 1191, the current practice for a sender with no better information was packets of at most 576 bytes for distant networks, which wasted capacity on most paths. The RFC's answer was to send full-size packets marked "don't fragment" and let routers complain. Only one change was needed in routers: put the size that would fit into the complaint ([RFC 1191 §2](https://www.rfc-editor.org/rfc/rfc1191.html#section-2)). The design is cheap, and it depends completely on that message getting back to the sender.

MPLS strains that assumption. The label standard says Path MTU Discovery works only if the point where the packet is too big can get an error routed back to the source. Otherwise the router at the start of the label path must learn the path's MTU and send the error itself ([RFC 3032 §3.6](https://www.rfc-editor.org/rfc/rfc3032.html#section-3.6)). The simplest cure is not to need the message: give every core link room for the labels, as the labs do with their 9,500-byte links.

<details class="deeper"><summary>Going deeper: how a P router could send "Fragmentation Needed"</summary>

A P router has no route back to a customer's address. It carries no VPN routes at all, and the customer's addresses may overlap with other customers'. RFC 3032 §2.3.2 describes a way around it:

1. The P router builds the ICMP error and copies the **label stack** of the too-big packet onto it.
2. It label-switches the error *onwards*, in the direction of the original packet's destination.
3. At the egress PE, the error pops out into the customer's VRF, which does know the way back to the source, and turns around.

The RFC names "Destination Unreachable because fragmentation needed and DF set" as a message this technique suits.

The Linux kernel in the lab doesn't do this: in the run above, the too-big packet was simply dropped. The standard tells a label switching router to build this error for a too-big packet with DF set, but to send it only "if possible" ([RFC 3032 §3.4](https://www.rfc-editor.org/rfc/rfc3032.html#section-3.4)). The lesson's own reading: that leaves room for the black hole to appear on some networks and not on others.

Path MTU Discovery, RFC 1191, is the work of Jeffrey Mogul and Steve Deering, from November 1990 ([RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html)). Kevin Lahey wrote RFC 2923, on the MTU black hole, in September 2000 ([RFC 2923](https://www.rfc-editor.org/rfc/rfc2923.html)).

</details>

<details class="deeper"><summary>Going deeper: MPLS LSP Ping and Traceroute (RFC 8029)</summary>

An ordinary ping tests whether IP packets get through. It can't tell you whether the *labels* are right. If a core router's LFIB disagrees with what the control plane advertised, IP might still find a way, or fail somewhere unhelpful. RFC 8029 defines a probe that is forwarded on labels alone.

The need came from operations: when a label path stops delivering traffic, the control plane can't always notice ([RFC 8029 §2](https://www.rfc-editor.org/rfc/rfc8029.html#section-2)). Everything looks established while packets disappear. The tool is modeled on ping and traceroute.

An **MPLS echo request** is a User Datagram Protocol (UDP) packet to destination port `3503`. It is sent with the label stack of the Forwarding Equivalence Class (FEC) being tested, for example the LDP label for a PE's loopback. Its IP header is chosen so that ordinary IP forwarding can never deliver it by mistake (RFC 8029 §2.1, §4.3):

- the IP destination is a random address from `127/8`, which routers don't forward by default;
- the IP TTL is 1.

RFC 8029 also required the IP Router Alert option. RFC 9570 removed it in May 2024: either of the two measures above is enough on its own, and the option carries security risks outside a controlled network ([RFC 9570 §1, §2.1](https://www.rfc-editor.org/rfc/rfc9570.html#section-1)). Older routers may still set it.

Why such an odd destination? The authors looked at private addresses first, and rejected them because VPN customers use them: a stray probe could reach a customer's host. Link-local addresses were better, but the first router to receive a stray probe might own that address. An address from the loopback range is dropped by hosts and routers by default, and the range is large enough to vary the address on purpose ([RFC 8029 §2.1](https://www.rfc-editor.org/rfc/rfc8029.html#section-2.1)).

If the LSP is broken and pops the packet out early, the probe dies there instead of being routed onwards. The router where the probe leaves the LSP answers with a **return code** saying what it found (RFC 8029 §3.1). For example: `3` "Replying router is an egress for the FEC", `4` "has no mapping for the FEC", or `8` "Label switched".

The traceroute mode sets the label TTL to 1, 2, 3… so each router along the path answers in turn. Varying the destination address within `127/8` lets the probe walk each Equal-Cost Multi-Path (ECMP) branch.

Kireeti Kompella of Juniper and George Swallow of Cisco are the authors of the first standard, RFC 4379, from February 2006 ([RFC 4379](https://www.rfc-editor.org/rfc/rfc4379.html)). RFC 8029 replaced it in 2017.

</details>

```quiz
question: "Across the hub-and-spoke VPN, small pings work but large transfers stall. A DF ping from h1 gets no error at all; it just times out above a certain size. Where is the too-small MTU most likely?"
choices:
  - text: "On a link inside the core, where a router switching labels drops the big packet without sending ICMP"
    correct: true
    why: "In the lab, a 1,500-byte MTU on p1's link to pe3 lost 1,497-byte packets silently. p1 has no IP route back to h1 and Linux doesn't send the error."
  - text: "On pe1's own link into the core"
    why: "Then pe1 answers in plain IP with 'Frag needed (mtu = 1492)', as the lab showed, so h1 would see an error rather than a timeout."
  - text: "On h1's own interface"
    why: "Then h1's ping would refuse to send at all, with a local 'message too long' error."
```

## Seen in a running lab

In `mpls-l3vpn-topologies-hub-and-spoke`, with the asymmetric Route Targets in place, the three
VRFs hold exactly what the table in this lesson predicts (legend lines trimmed):

```text
pe1# show ip route vrf corp
...
B>  192.168.0.0/16 [200/0] via 10.255.0.4 (vrf default) (recursive), label 80, weight 1, 00:00:24
  *                          via 10.0.1.1, eth1 (vrf default), label 18/80, weight 1, 00:00:24
C>* 192.168.1.0/24 is directly connected, eth2, weight 1, 00:00:58
...
B>  192.168.10.1/32 [200/0] via 10.255.0.4 (vrf default) (recursive), label 80, weight 1, 00:00:24
  *                           via 10.0.1.1, eth1 (vrf default), label 18/80, weight 1, 00:00:24

pe3# show ip route vrf hub-in
...
B>  192.168.1.0/24 [200/0] via 10.255.0.1 (vrf default) (recursive), label 80, weight 1, 00:00:25
  *                          via 10.0.3.0, eth1 (vrf default), label 16/80, weight 1, 00:00:25
B>  192.168.2.0/24 [200/0] via 10.255.0.3 (vrf default) (recursive), label 16, weight 1, 00:00:28
  *                          via 10.0.3.0, eth1 (vrf default), label 17/16, weight 1, 00:00:28

pe3# show ip route vrf hub-out
...
B>* 192.168.0.0/16 [20/0] via 10.0.14.1, eth3, weight 1, 00:00:54
B>* 192.168.10.1/32 [20/0] via 10.0.14.1, eth3, weight 1, 00:00:54
```

Spoke VRF `corp` on `pe1` has no `/24` for the other spoke, only the hub's `192.168.0.0/16`
summary through `pe3` (`10.255.0.4`). `hub-in` holds both spoke subnets and `hub-out` only the
summary from the Hub CE, so no single VRF on `pe3` can short-cut spoke to spoke. The trace from
`h1` to `h2` proves the detour through the hub:

```text
h1$ traceroute -n -q1 -w1 192.168.2.10
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.058 ms
 2  *
 3  10.0.13.1  0.058 ms
 4  10.0.13.0  0.020 ms
 5  *
 6  192.168.2.10  0.042 ms
```

Hop 3 is the Hub CE and hop 4 is `pe3`'s `hub-in` interface: the packet went to the hub and came
back. The `*` hops are `p1`, a Linux router that drops expired labeled probes without answering,
which the hub-and-spoke lab measures in detail. Both PEs show `label 80` for different VRFs: VPN
labels are local to the PE that allocates them.

## Reference

- [RFC 4364 §4.3.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.5): building VPN topologies with Route Targets
- [RFC 4364 §1.1, §1.3, §1.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.1): intranets and extranets, traffic forced through a third site, the limit on overlapping addresses, no VPN routes in the core
- [RFC 4364 §3.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-3.3): two circuits of one site in different VRFs, with a firewall as the example
- [RFC 4364 §4.3.1, §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1): why RTs exist next to RDs, inbound filtering of unwanted routes, label allocation choices
- [RFC 4364 §12](https://www.rfc-editor.org/rfc/rfc4364.html#section-12): Management VPNs, one central system and many isolated sites with two RTs
- [RFC 2547 §4.2.4](https://www.rfc-editor.org/rfc/rfc2547.html#section-4.2.4): E. Rosen and Y. Rekhter, "BGP/MPLS VPNs", March 1999: the first hub-and-spoke description
- [RFC 7024 §1](https://www.rfc-editor.org/rfc/rfc7024.html#section-1): Virtual Hub-and-Spoke, October 2013: fewer PEs holding all routes
- [RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3): private addresses need no coordination and are unique only within an enterprise
- [RFC 4684 §1, §3.1, §7, §8](https://www.rfc-editor.org/rfc/rfc4684.html#section-1): why RTC uses BGP routes, the origin AS, reflector scaling, not a security mechanism
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): a route whose `AS_PATH` contains the local AS is not used (loop detection)
- [RFC 4684 §4, §6](https://www.rfc-editor.org/rfc/rfc4684.html#section-4): Route Target Constrain: NLRI format, AFI 1 / SAFI 132, the default route target, outbound filtering, End-of-RIB and the 60 s default
- [RFC 3032 §2.1, §2.3.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.3.2): reserved labels 0–15; sending ICMP from inside an LSP by copying the label stack
- [RFC 3032 §3.4, §3.6](https://www.rfc-editor.org/rfc/rfc3032.html#section-3.4): handling a labeled packet that is too big, and what Path MTU Discovery needs
- [RFC 8029 §2.1, §3.1, §4.3](https://www.rfc-editor.org/rfc/rfc8029.html#section-4.3): MPLS echo request: why the tool exists, 127/8 destination and why, TTL 1, UDP port 3503, return codes
- [RFC 4379](https://www.rfc-editor.org/rfc/rfc4379.html): the first LSP Ping standard, February 2006
- [RFC 9570 §1, §2.1](https://www.rfc-editor.org/rfc/rfc9570.html#section-1): Router Alert removed from LSP Ping, May 2024
- [RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html): K. Lahey, "TCP Problems with Path MTU Discovery", September 2000: the black hole
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html): Path MTU Discovery, by J. Mogul and S. Deering, November 1990: the 576-byte practice before it, and the one change in routers
- [RFC 5443 §2](https://www.rfc-editor.org/rfc/rfc5443.html#section-2): LDP–IGP synchronization, maximum cost `0xFFFFFE` (IS-IS) and `0xFFFF` (OSPF), and why the cost is raised
- [FRR source bgpd/bgp_mplsvpn.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_mplsvpn.h): `is_route_injectable_into_vpn()`, no re-export of VPN-imported routes
- [FRR user guide: BGP, L3VPN VRFs and VRF Route Leaking](https://docs.frrouting.org/en/latest/bgp.html#vrf-route-leaking): the VPN table as the go-between for local leaks, unwanted VPN routes kept by default, label allocation modes
- [FRR source lib/iana_afi.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/lib/iana_afi.h): the address families FRR knows; SAFI 132 isn't among them
- [FRR source bgpd/bgpd.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.c): `maximum-paths` defaults to `multipath_num` for internal and external BGP
- [FRR source isisd/isis_constants.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): `DEFAULT_CIRCUIT_METRIC` 10
- [Linux net/mpls/mpls_iptunnel.c](https://elixir.bootlin.com/linux/v6.8/source/net/mpls/mpls_iptunnel.c): the ingress push sets the route's headroom to the label bytes, which is why `pe1` reported `mtu = 1492`
- [Linux net/mpls/af_mpls.c](https://elixir.bootlin.com/linux/v6.8/source/net/mpls/af_mpls.c): `mpls_forward()` drops a too-big packet (`tx_err`) without an ICMP error
- [Cisco: MPLS VPN Half-Duplex VRF](https://www.cisco.com/en/US/docs/ios-xml/ios/mp_l3_vpns/configuration/15-2mt/mp-vpn-half-dup-vrf.html): upstream and downstream VRFs on the spoke PE, and the memory cost of one VRF per spoke
- Live output from the `mpls-l3vpn-topologies` labs (FRR 10.4, Dec 2026): `pe1`, `pe3` and `ce-hub` tables and labels, the `h1` traceroute through the hub, the two MTU runs, and the overlapping-prefix what-if in `shared`

## Summary

- A VRF's export list and import list are independent. Each match between them is an arrow that lets routes
  flow one way, and two-way traffic needs two arrows.
- FRR never exports a route back into the VPN table that it imported from there, so sharing between VRFs
  doesn't chain.
- Hub-and-spoke uses one Route Target for spoke routes and one for hub routes. The hub PE needs two VRFs;
  with one, the spokes' specific routes would send traffic past the firewall.
- Shared services adds a second pair of Route Targets, so every customer reaches the shared VRF and none
  reaches another customer.
- A Route Distinguisher protects overlapping addresses only inside BGP. Every prefix imported into a
  shared VRF must be unique there.
- Route Target Constrain lets each PE tell its peers which Route Targets it imports, so they send only
  the matching VPN routes.
- Check an L3VPN from the bottom up and in both directions: underlay and labels, then the VPN routes and
  VRFs, then the data plane and the packet size.
- Two labels add 8 bytes. A core link that is too small drops large packets, and the sender may never get
  an error.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Asymmetric Route Targets | Export and import lists that differ, so routes flow one way for each tag | Asymmetric Route Targets: one route, multiple topologies |
| VPN re-export split horizon | This lesson's name for FRR's rule that a VPN-imported route is never exported to the VPN again | Asymmetric Route Targets: one route, multiple topologies |
| Hub-and-spoke | A VPN where traffic between branches must pass through a central site | Two-VRF Hub-and-Spoke L3VPN |
| Half-duplex VRF | Separate upstream and downstream VRFs on a spoke PE, so spokes on one PE can't short-cut | Two-VRF Hub-and-Spoke L3VPN |
| Extranet | A VPN whose sites belong to different enterprises | Multi-tenant Shared Services and the overlapping-address boundary |
| Shared services VRF | A VRF with central servers that several separate customer VPNs may reach | Multi-tenant Shared Services and the overlapping-address boundary |
| Route Reflector (RR) | A BGP speaker that passes each PE's VPN routes on to its other clients | Scaling RT policy: Route Target Constrain (RFC 4684) |
| Route Target Constrain (RTC) | A BGP address family in which a PE advertises the Route Targets it imports | Scaling RT policy: Route Target Constrain (RFC 4684) |
| MTU black hole | Small packets pass but large ones vanish without an error | Labels make packets bigger |
| Path MTU Discovery | Sending with Don't Fragment set, and learning the size that fits from the error that comes back | Labels make packets bigger |
| LSP ping | A probe forwarded on labels alone that asks the far end whether the label path is right | Layer 3: Data plane, encapsulation overhead, and path probes |

## Check your understanding

1. Why does a Hub-and-Spoke L3VPN require **two** VRFs (`hub-in` and `hub-out`) on the Hub PE rather than a single VRF?

   <details class="deeper"><summary>Answer</summary>

   If the Hub PE held all spoke `/24` routes in a single VRF, packets arriving from Spoke 1 for Spoke 2 would match Spoke 2's `/24` directly inside that VRF and go straight back into the MPLS core, past the Hub CE firewall. With `hub-out` (spokes → Hub CE, only the summary) and `hub-in` (Hub CE → spokes, the specific routes), every spoke-to-spoke packet has to pass through the Hub CE.

   </details>

2. Tenant A and Tenant B both use `192.168.1.0/24` with different RDs (`10.255.0.1:100` and `10.255.0.1:200`). Why can't both sites export `192.168.1.0/24` into the same `vrf shared`?

   <details class="deeper"><summary>Answer</summary>

   RDs keep overlapping prefixes apart only inside MP-BGP VPNv4. Importing into one IPv4 VRF (`vrf shared`) strips the RD, so the two `192.168.1.0/24` routes become two paths to one prefix. FRR installed both as multipath in the lab; with one path it would pick a single winner. Either way the server's replies can't reliably reach both tenants.

   </details>

3. A customer reports one-way failure between Site 1 (`pe1`) and Site 2 (`pe2`). On `pe2`, the prefix from Site 1 appears in the MP-BGP VPNv4 table with a valid next hop and label `80`, but it does not appear in `pe2`'s VRF routing table. What class of fault is this?

   <details class="deeper"><summary>Answer</summary>

   A Route Target import mismatch. Because the route reached `pe2`'s VPNv4 table intact, the underlay and MP-BGP session are healthy; the route simply matched none of `pe2`'s VRF import RTs.

   </details>

4. Small pings succeed across a two-label MPLS L3VPN, and TCP handshakes complete, yet bulk file transfers stall. If the first core link has a strict 1,500-byte MTU, what is the largest IPv4 packet that can cross it?

   <details class="deeper"><summary>Answer</summary>

   1,492 bytes (1,500 minus 8 bytes for the two 4-byte labels). In an IPv4 DF ping (20-byte IP header + 8-byte ICMP header = 28 bytes), that is an ICMP payload of 1,464 bytes. On the last core link, after PHP has removed the transport label, 1,496 bytes fit.

   </details>

5. With Route Target Constrain, why does a PE that imports only a few RTs receive far fewer VPN updates from its route reflector?

   <details class="deeper"><summary>Answer</summary>

   It advertises one RTC route per RT it imports, and the RR sends it only VPN routes carrying one of those RTs (RFC 4684 §6). Routes for other VPNs are filtered at the RR instead of being sent and discarded.

   </details>

## Where you'll see this

- `mpls-l3vpn-topologies-overlapping-prefixes` (and the `mpls-l3vpn-topologies` series): overlapping `192.168.1.0/24` isolation, two-VRF hub-and-spoke (`mpls-l3vpn-topologies-hub-and-spoke`), Shared Services (`mpls-l3vpn-topologies-shared-services`) and the overlapping-prefix boundary (`mpls-l3vpn-topologies-extranet-overlap`).
- `mpls-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.
- `srmpls-traffic-engineering-color-steering`: steering L3VPN traffic onto explicit Segment Routing paths using Color Extended Communities.
