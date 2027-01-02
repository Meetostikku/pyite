# Option B: VPNv4 between the ASBRs

## Introduction

**The problem.** Option A, in `mpls-inter-as-option-a`, joins one customer's Virtual Private Network (VPN) across two providers by making each border router a customer of the other. It needs no new protocol, but every shared customer costs a routing table, a Virtual LAN (VLAN) and a Border Gateway Protocol (BGP) session on both border routers. A provider with hundreds of shared customers wants one session between the border routers to carry all of them.

**Where it came from.** The three options are from Request for Comments (RFC) 4364 §10, and the previous lab tells how they came to be three. Option B is the oldest of them: the first Layer 3 VPN (L3VPN) specification, RFC 2547 of 1999, had only this one ([RFC 2547 §4.2.2](https://www.rfc-editor.org/rfc/rfc2547.html#section-4.2.2)). Its key ingredient is a label carried inside a BGP route; the Concepts section explains where that method came from.

**Where this lab fits.** This is the second of three labs in the `mpls-inter-as` series of the Multiprotocol Label Switching (MPLS) module, between `mpls-inter-as-option-a` and `mpls-inter-as-option-c`, on the same two providers.

## Before you start

- The previous lab, on option A: the same two providers, why customer routes need an agreed way across the border, and what each new customer costs on the border routers.
- From the earlier labs on Multiprotocol Label Switching (MPLS): Route Distinguishers, Route Targets, the label for each customer's table, and penultimate hop popping (implicit null).
- From the Border Gateway Protocol (BGP) lessons: route reflectors, and what next-hop-self does.

## Scenario

The two providers' Multiprotocol Label Switching (MPLS) Virtual Private Network (VPN) is joined with option A from Request for Comments (RFC) 4364: plain Internet Protocol (IP) packets cross the border. Inside, each provider still runs the Label Distribution Protocol (LDP).

Option A works, but it is expensive. Each shared customer costs a Virtual Routing and Forwarding (VRF) instance, a Virtual LAN (VLAN) and an external Border Gateway Protocol (eBGP) session on both Autonomous System Boundary Routers (ASBRs). The two providers expect hundreds of shared customers. So they move to option B: one eBGP session between `asbr1` and `asbr2` that carries the VPN routes themselves, labels and all.

You take the customer VRF off both ASBRs and bring up that session. Then you fix the one thing option B needs that option A didn't: agreement on Route Targets.

| Node | Role | Loopback | Key interfaces |
|---|---|---|---|
| `pe1` | Provider Edge (PE), AS 65001 | 10.255.0.1 | `eth1` 10.0.1.0/31 toward `asbr1` |
| `rr1` | route reflector, AS 65001 | 10.255.0.2 | `eth1` 10.0.2.1/31 |
| `asbr1` | ASBR, AS 65001 | 10.255.0.3 | `eth1` 10.0.1.1/31, `eth2` 10.0.3.0/31 (global table) |
| `asbr2` | ASBR, AS 65002 | 10.255.0.4 | `eth1` 10.0.5.0/31, `eth2` 10.0.3.1/31 (global table) |
| `rr2` | route reflector, AS 65002 | 10.255.0.5 | `eth1` 10.0.6.1/31 |
| `pe2` | PE, AS 65002 | 10.255.0.6 | `eth1` 10.0.5.1/31 toward `asbr2` |

Sites: `h1` 192.168.1.10 behind `pe1`, `h2` 192.168.2.10 behind `pe2`, both in VRF `cust-a`.

## Concepts for this lab

### What the ASBRs exchange in option B

**The plain idea.** In option B the ASBRs stop acting as customers of each other. They just pass the providers' VPN routes across, the same kind of routes the PEs already exchange inside each AS.

Option B rests on a simple observation: the route already carries everything the far side needs, namely the customer's prefix, what makes it unique, who may import it, and a label. So why unpack it at the border and pack it again?

In option B (RFC 4364 §10 (b)) the ASBRs speak Multiprotocol BGP (MP-BGP) with the VPN-IPv4 (VPNv4) address family. That is the same family the PEs use with their route reflectors. A VPNv4 route is a Route Distinguisher (RD) plus an IP version 4 (IPv4) prefix, with Route Target (RT) extended communities and a VPN label. The ASBR keeps these routes in its BGP table without putting them in any VRF: it has no customer routing table at all.

That changes the state on the ASBR from "one VRF, one VLAN and one session per customer" to "one session, one VPNv4 route per customer prefix, and a label per remote next hop and label".

That is still a lot of routes for one router: every prefix of every shared customer. RFC 4364 offers a way to divide the load. Two ASes can have several ASBR pairs, each holding only the routes of some of the VPNs, so no single ASBR has to hold them all ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)).

On the wire, the label travels inside the route itself. BGP calls the list of destinations in an update its Network Layer Reachability Information (NLRI). Each VPNv4 entry in the `MP_REACH_NLRI` attribute is a labeled prefix: a length, the label, the RD, then the IPv4 prefix. This is the entry `asbr2` sends `asbr1` for `pe2`'s subnet, with the label from the run shown in Part 1:

```figure
type: header
title: "VPNv4 NLRI asbr2 sends: 65002:1:192.168.2.0/24, label 144"
note: "Layout from RFC 8277 §2.2 (one label) and RFC 4364 §4.2 (RD type 0). Label from one run of this lab; yours may differ."
fields:
  - {name: Length, bits: 8, value: "112", about: "bits that follow: 24 for the label field, 64 for the RD, 24 for the prefix"}
  - {name: Label, bits: 20, value: 144, highlight: true, about: "asbr2's own label, bound to this prefix at asbr2"}
  - {name: Reserved, short: Rsrv, bits: 3, value: 1, about: "RFC 8277 says send zero and ignore on receipt; FRR 10.4 sends 001, its internal valid-label bit"}
  - {name: Bottom of stack, short: S, bits: 1, value: 1, about: "set: only one label is bound"}
  - {name: RD Type, bits: 16, value: 0, about: "type 0: a 2-byte AS number and a 4-byte assigned number follow"}
  - {name: RD Administrator, bits: 16, value: 65002}
  - {name: RD Assigned Number, bits: 32, value: 1}
  - {name: Prefix, bits: 24, value: "192.168.2", about: "the /24, padded to whole bytes"}
```

As FRR 10.4 sends it, the whole entry is these 15 bytes: `70 00 09 03 00 00 FD EA 00 00 00 01 C0 A8 02`. The label field `00 09 03` is 144 shifted left by 4 bits, with the S bit as the last bit. FRR 10.4 also sets the lowest reserved bit, so the field ends in 03. With the three reserved bits at zero, as RFC 8277 asks, it would end in 01 ([bgp_mplsvpn.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_mplsvpn.c), read from the source). A receiver ignores the bit.

The next hop in the same attribute is a VPN-IPv4 address with an RD of zero (RFC 4364 §4.3.2): `asbr2`'s `10.0.3.1` sent as 12 bytes.

Why put the label inside the route instead of using a separate protocol, as LDP does? The method comes from RFC 3107, which gives two situations where this helps, and option B uses both. Two neighboring routers that already speak BGP need no other label protocol between them, which is exactly the case on the border link. And route reflectors can pass the labels along with the routes, which improves scalability ([RFC 3107 §2](https://www.rfc-editor.org/rfc/rfc3107.html#section-2)).

Yakov Rekhter of Juniper and Eric Rosen of Cisco wrote RFC 3107, published in May 2001 ([RFC 3107 §2](https://www.rfc-editor.org/rfc/rfc3107.html#section-2)). RFC 8277 replaced it in October 2017 to fix issues that had impeded interoperability, such as unclear rules for sending several labels and for withdrawing a binding ([RFC 8277 §1](https://www.rfc-editor.org/rfc/rfc8277.html#section-1)).

RFC 8277 §3.2.2 states the rule `asbr2` follows. If a router changes the next hop before passing a labeled route on, the label it advertises must be bound to the prefix **at the new next hop**: a label from its own space. The next section explains why.

### Why the ASBR must swap the label

A VPN label only means something to the router that allocated it. `pe2` allocated label 80 for 192.168.2.0/24, so only `pe2` knows "80 means VRF cust-a". When `asbr2` advertises the route to `asbr1`, eBGP makes `asbr2` the next hop. Packets for that prefix will now arrive at `asbr2`, not at `pe2`.

So `asbr2` must hand out a label of its **own**, and install a swap in its Label Forwarding Information Base (LFIB): "my label in, pe2's label 80 out, toward pe2". `asbr1` does the same again when it sets itself as next hop toward its route reflector.

The cost is that the control plane and the forwarding table must now agree on every ASBR. A router that advertises its own label promises to replace it with the one it received, and to get the packet to the original next hop ([RFC 8277 §4](https://www.rfc-editor.org/rfc/rfc8277.html#section-4)). If that swap is missing, BGP still looks healthy on every router, and the packets die at the ASBR. That is why you read the LFIB in Part 1, and not only the BGP table.

```mermaid
sequenceDiagram
  participant pe2
  participant asbr2
  participant asbr1
  participant pe1
  pe2->>asbr2: 65002:1:192.168.2.0/24, label 80, NH pe2 (via rr2)
  Note over asbr2: new local label L2, LFIB L2 → 80
  asbr2->>asbr1: same route, label L2, NH asbr2
  Note over asbr1: new local label L1, LFIB L1 → L2
  asbr1->>pe1: same route, label L1, NH asbr1 (via rr1)
```

In FRRouting (FRR) 10.4 this per-next-hop swap is switched on per interface with `mpls bgp l3vpn-multi-domain-switching`, which goes on both `eth1` (toward the PE) and `eth2` (toward the other ASBR). The border interface `eth2` also needs `mpls bgp forwarding`: it has no LDP session, and FRR describes this command as enabling MPLS forwarding for directly connected eBGP peers (FRR 10.4 source, the help text in bgp_vty.c). `eth1` already accepts them because LDP runs there.

FRR keeps one **label binding per (next hop, remote label) pair**, not per prefix: every route that arrived from `10.0.3.1` with label 144 shares one local label. With per-VRF labels on the PEs, that means, by the lesson's own reasoning, roughly one ASBR label per customer VRF per remote PE, which keeps the border LFIB smaller than one label per prefix.

### Why the RTs must now agree

In option A, AS 65002's route was re-originated by `asbr1`'s VRF with AS 65001's RT. In option B nothing re-originates anything: `pe1` receives `pe2`'s route exactly as `pe2` exported it, with RT `65002:100`. `pe1`'s VRF imports only `65001:100`, so it will ignore the route. The providers must agree on RTs: either both import each other's, or the ASBRs rewrite RTs at the border with a route-map.

RFC 4364 names this price openly. Option B needs agreement among the providers on which border routers should receive routes with which RTs ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)). A technical saving on the routers is paid for with coordination between two companies: a new shared customer now means exchanging RT values instead of VLAN numbers.

```show
title: "The route arrives, and pe1 ignores it"
text: Simulated. What pe1 does with 65002:1:192.168.2.0/24 after Task 1 and before Task 2.
tables:
  "pe1: VRF cust-a import":
    columns: [route, RT, "imported?"]
    rows:
      - [65001:1:192.168.1.0/24, "65001:100", "own route"]
simulate:
  - caption: The route reaches pe1 through asbr1 and rr1 with its RT unchanged, 65002:100, as pe2 exported it.
    send:
      - {path: [asbr1, rr1, asbr1, pe1], label: "RT 65002:100", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "65002:1", NLRI: 192.168.2.0/24, RT: "65002:100", label: 145, next hop: 10.255.0.3}, tag: [RT, label]}
    tables: {"pe1: VRF cust-a import": {set: [[65002:1:192.168.2.0/24, "65002:100", "?"]]}}
  - caption: VRF cust-a imports only RT 65001:100. The route stays in pe1's VPNv4 table but never enters the VRF, so h1's packets to h2 have no route.
    tables: {"pe1: VRF cust-a import": {set: [[65002:1:192.168.2.0/24, "65002:100", "no: RT not imported"]]}}
    send:
      - {from: h1, to: pe1, label: "to 192.168.2.10", color: "#c92a2a", drop: "no route in VRF"}
  - caption: Task 2 adds 65002:100 to the import list (and pe2 adds 65001:100), and the route enters VRF cust-a.
    tables: {"pe1: VRF cust-a import": {set: [[65002:1:192.168.2.0/24, "65002:100", "yes"]]}}
```
```show
title: "What pe1 shows after Task 1, before Task 2"
text: "A real run of this lab on pe1, with Task 1 in place and Task 2 not yet."
scene:
  type: terminal
  host: "pe1 (vtysh)"
  prompt: "pe1#"
  from: "mpls-inter-as-option-b, pe1 after Task 1, before Task 2"
simplifies: "Table headers and some lines of the route detail are trimmed."
simulate:
  - caption: "The route from AS 65002 is in pe1's VPN table, under its own RD 65002:1, with RT 65002:100 and label 145."
    run:
      cmd: show bgp ipv4 vpn
      out: |2
             Network          Next Hop            Metric LocPrf Weight Path
        Route Distinguisher: 65001:1
         *>  192.168.1.0/24   0.0.0.0@2<               0         32768 ?
            UN=0.0.0.0 EC{65001:100} label=80 type=bgp, subtype=5
        Route Distinguisher: 65002:1
         *>i 192.168.2.0/24   10.255.0.3               0    100      0 65002 ?
            UN=10.255.0.3 EC{65002:100} label=145 type=bgp, subtype=0
      hl: {"EC{65002:100}": warn}
  - caption: "The detail says it plainly: valid and best, but not used anywhere, because its RT is 65002:100."
    run:
      cmd: show bgp ipv4 vpn 192.168.2.0/24
      out: |2
        BGP routing table entry for 65002:1:192.168.2.0/24, version 1
        not allocated
        Paths: (1 available, best #1)
          Not advertised to any peer
          65002
            10.255.0.3 (metric 20) from 10.255.0.2 (10.255.0.3)
              Origin incomplete, metric 0, localpref 100, valid, internal, best (First path received)
              Extended Community: RT:65002:100
              Remote label: 145
      hl: {"RT:65002:100": warn}
  - caption: "VRF cust-a imports only 65001:100, so the route never enters it. The VRF has only its own LAN."
    run:
      cmd: show bgp vrf cust-a ipv4 unicast
      out: |2
             Network          Next Hop            Metric LocPrf Weight Path
         *>  192.168.1.0/24   0.0.0.0                  0         32768 ?

        Displayed 1 routes and 1 total paths
  - caption: "So a lookup for 192.168.2.10 in cust-a finds only the VRF's default route, which is unreachable. h1's packets to h2 are dropped at pe1."
    run:
      cmd: show ip route vrf cust-a 192.168.2.10
      out: |
        Routing entry for 0.0.0.0/0
          Known via "kernel", distance 255, metric 8192, vrf cust-a, best
          * unreachable (ICMP unreachable), weight 1
      hl: {"unreachable": bad}
```


<details class="deeper"><summary>Going deeper: the ASBR must keep routes no VRF imports</summary>

RFC 4364 §4.3.2 says a PE should throw away any VPNv4 route whose RTs match none of its VRFs (automatic RT filtering, see `mpls-reading-l3vpn-architecture`). An option B ASBR has no VRFs at all, so with that rule it would discard *every* route it is supposed to pass on. The same section exempts route reflectors and ASBRs from this filtering.

In FRR the matching setting is `bgp retain route-target all`, which the FRR documentation lists as on by default, so this lab works without an extra knob. Other vendors have their own command for it; check the platform's documentation. If the filter stays on, the session comes up and no VPN route crosses it.

A second design choice is the next hop. This lab uses `next-hop-self` towards the route reflector, so each ASBR is the next hop inside its own AS and every packet is label-switched by both ASBRs. A variant redistributes the *other* ASBR's border address into the Interior Gateway Protocol (IGP) instead, so PEs resolve the remote ASBR directly and one swap disappears. It saves a label operation at the cost of leaking a foreign address into your IGP.

</details>

## Part 1 — One session for every VPN

**Predict.** After Task 1, `asbr1` must forward packets for `pe1`'s 192.168.1.0/24 that arrive from `asbr2` with `asbr1`'s own label. What will its `show mpls table` entry for that label send toward `pe1`: `pe1`'s VPN label 80 alone, or 80 under an LDP label?

```show
title: "Option B: the route for 192.168.2.0/24 crossing the border"
text: Simulated control plane after Task 1. Watch the label change at each ASBR while the RD and RT stay as pe2 set them. Label numbers are from one run of the lab; yours may differ.
start:
  ports:
    asbr1:eth2: {text: "VPNv4 eBGP", tone: info}
    asbr2:eth2: {text: "VPNv4 eBGP", tone: info}
tables:
  "Label for 65002:1:192.168.2.0/24":
    columns: [router, label it advertises, next hop it advertises]
    rows:
      - [pe2, "80", pe2]
simulate:
  - caption: pe2 exports 192.168.2.0/24 with RD 65002:1, RT 65002:100 and VPN label 80. rr2 reflects it to asbr2 without changing anything.
    send:
      - {path: [pe2, asbr2, rr2], label: "VPNv4, label 80", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "65002:1", NLRI: 192.168.2.0/24, RT: "65002:100", label: 80, next hop: 10.255.0.6}, tag: [RD, label]}
      - {path: [rr2, asbr2], label: "reflected", color: "#1c7ed6"}
  - caption: asbr2 advertises it over eBGP with itself as next hop, so it allocates its own label (144 in the run below) and installs the swap 144 → 80 toward pe2.
    send:
      - {from: asbr2, to: asbr1, label: "VPNv4, label 144", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "65002:1", NLRI: 192.168.2.0/24, RT: "65002:100", label: 144, next hop: 10.0.3.1, AS path: "65002"}, new: [label, next hop]}
    tables: {"Label for 65002:1:192.168.2.0/24": {set: [[asbr2, "144", asbr2]]}}
  - caption: asbr1 sets next-hop-self toward rr1, so it allocates one more label (145) with the swap 145 → 144 toward asbr2. RD 65002:1 and RT 65002:100 are untouched.
    send:
      - {path: [asbr1, rr1], label: "VPNv4, label 145", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "65002:1", NLRI: 192.168.2.0/24, RT: "65002:100", label: 145, next hop: 10.255.0.3}, new: [label, next hop]}
    tables: {"Label for 65002:1:192.168.2.0/24": {set: [[asbr1, "145", asbr1]]}}
  - caption: rr1 reflects it to pe1. pe1 now has the route in its VPNv4 table, but its VRF imports only RT 65001:100, so the route stays outside VRF cust-a.
    send:
      - {path: [rr1, asbr1, pe1], label: "reflected", color: "#1c7ed6"}
```

**Task 1.** On `asbr1`, turn the ASBR from a PE into a pure VPN route exchanger. The block below does four things, in order:

1. Remove the VRF's BGP instance.
2. Let BGP switch VPN labels on `eth1` and `eth2`.
3. Re-read the VPN routes already learned, so each one is bound to a label.
4. Add `asbr2` as an eBGP VPNv4 neighbor on the untagged link, with next-hop-self toward `rr1`.

```on:asbr1
configure terminal
no router bgp 65001 vrf cust-a
interface eth1
 mpls bgp l3vpn-multi-domain-switching
exit
interface eth2
 mpls bgp forwarding
 mpls bgp l3vpn-multi-domain-switching
exit
end
clear bgp ipv4 vpn * soft in
configure terminal
router bgp 65001
 neighbor 10.0.3.1 remote-as 65002
 neighbor 10.0.3.1 description asbr2 (global table)
 address-family ipv4 vpn
  neighbor 10.255.0.2 next-hop-self
  neighbor 10.0.3.1 activate
 exit-address-family
end
```

Do the mirror image on `asbr2`: `no router bgp 65002 vrf cust-a`, the same two interfaces, then neighbor 10.0.3.0 with `remote-as 65001`, and `neighbor 10.255.0.5 next-hop-self` toward `rr2`.

Then read the labels:

```on:asbr1
show bgp ipv4 vpn
show bgp mplsvpn-nh-label-bind detail
show mpls table
```

```vendors
ios-xe:
  cmd: show bgp vpnv4 unicast all summary
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: show router bgp summary family vpn-ipv4
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```text
Route Distinguisher: 65001:1
 *>i 192.168.1.0/24   10.255.0.1               0    100      0 ?
    UN=10.255.0.1 EC{65001:100} label=80 type=bgp, subtype=0
Route Distinguisher: 65002:1
 *>  192.168.2.0/24   10.0.3.1                               0 65002 ?
    UN=10.0.3.1 EC{65002:100} label=144 type=bgp, subtype=0

 10.255.0.1, label 80, local label 144 #paths 1
  interface eth1
 10.0.3.1, label 144, local label 145 #paths 1
  interface eth2

 Inbound Label  Type  Nexthop   Outbound Label
 16             LDP   10.0.1.0  implicit-null
 17             LDP   10.0.2.1  implicit-null
 144            BGP   10.0.1.0  implicit-null/80
 145            BGP   10.0.3.1  144
```

These numbers are from a run in series order. The ASBRs' BGP label block was handed out in
option A, after LDP's two blocks (`16`–`79`, `80`–`143`), so their labels start at `144`. The PEs'
VPN label is `80`: the lab gives their VRF its VPN label only after `ldpd` holds `16`–`79` (see
"Your label numbers" in option A). `show debugging label-table` lists a router's blocks;
`mpls-l3vpn-rd-rt-labels` explains them ("Why 144?").

### What happened

`asbr1`'s VPNv4 table now holds both customer routes, under the RDs their PEs chose. `show bgp vrf cust-a …` answers `% BGP instance not found`: there is no VRF anywhere on the ASBR. The **nexthop label bind** cache shows FRR's mechanism. For each pair of next hop and remote label (`10.0.3.1`, label 144), `asbr1` allocated one local label (145) and installed a swap. Toward `pe1` the swap is `144 → implicit-null/80`: push `pe1`'s VPN label 80, with no LDP label on top, because `pe1` is one hop away.

`h1` still can't reach `h2`. On `pe1`, `show bgp ipv4 vpn` lists 65002:1:192.168.2.0/24, but `show bgp vrf cust-a ipv4 unicast` doesn't: the RT doesn't match.

```quiz
question: "Why does asbr2 allocate a new label instead of passing on pe2's VPN label?"
choices:
  - text: "Labels must be unique across both ASes"
    why: "Labels are local to each router; pe1 and pe2 can, and in some runs do, pick the same number without conflict."
  - text: "It changed the next hop to itself, so packets arrive at asbr2, which must know what to do with them"
    correct: true
    why: "pe2's label is meaningful only to pe2. A router that becomes the next hop must advertise a label from its own space and swap it to pe2's."
  - text: "eBGP sessions can't carry labels"
    why: "VPNv4 eBGP carries labels in the NLRI exactly as iBGP does; that is what option B relies on."
```

## Part 2 — Agreeing on Route Targets

**Predict.** Once VRF `cust-a` on `pe1` imports RT `65002:100`, which router will `pe1` see as the next hop for 192.168.2.0/24, and whose label will it push: `pe2`'s 80, or a label chosen by an ASBR?

**Task 2.** On `pe1`, make VRF `cust-a` import both providers' RTs, `65001:100` and `65002:100`. Do the mirror image on `pe2`.

```on:pe1
configure terminal
router bgp 65001 vrf cust-a
 address-family ipv4 unicast
  rt vpn import 65001:100 65002:100
 exit-address-family
end
show bgp vrf cust-a ipv4 unicast 192.168.2.0/24
```

```text
  Imported from 65002:1:192.168.2.0/24
  65002
    10.255.0.3 (metric 20) from 0.0.0.0 (10.255.0.1) vrf default(0) announce-nh-self
      Extended Community: RT:65002:100
      Originator: 10.255.0.3, Cluster list: 10.255.0.2
      Remote label: 145
```

Now run **Steady ping h1 → h2 (30 s)** in **Tests** and watch the labels on each link.

```show
title: "One echo request in option B: one label swap per router"
text: Simulated hop by hop; then Live on asbr1:eth2 shows the real labeled packets crossing the border. Label numbers are from one run of the lab; yours may differ.
live: {link: "asbr1:eth2", filter: "mpls", label: "labeled", color: "#e8590c"}
simulate:
  - caption: pe1's VRF route points at asbr1 with label 145. asbr1 is one hop away (implicit null from LDP), so pe1 pushes just 145.
    send:
      - {path: [h1, pe1], label: "IP", color: "#e8590c"}
      - {from: pe1, to: asbr1, label: "[145] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "145, S=1", destination: 192.168.2.10}}
  - caption: asbr1 swaps 145 for 144, asbr2's label, and sends it on the untagged border link. One label crosses between the providers.
    send:
      - {from: asbr1, to: asbr2, label: "[144] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "144, S=1", destination: 192.168.2.10}, new: [label]}
  - caption: asbr2 swaps 144 for pe2's VPN label 80. pe2 pops it, looks up VRF cust-a and delivers to h2.
    send:
      - {from: asbr2, to: pe2, label: "[80] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "80, S=1", destination: 192.168.2.10}, new: [label]}
      - {from: pe2, to: h2, label: "IP", color: "#e8590c"}
```

```bash on:asbr1
timeout 5 tcpdump -enni eth2 -c2 mpls
```

```text
ethertype MPLS unicast (0x8847), length 102: MPLS (label 144, tc 0, [S], ttl 62) 192.168.1.10 > 192.168.2.10: ICMP echo request, id 346, seq 6, length 64
```

```figure
type: stack
title: The echo request sent by h1, hop by hop, in option B
layers:
  - {name: Ethernet, bytes: 14}
  - {name: VPN label, bytes: 4}
  - {name: IPv4, bytes: 20}
hops:
  - {at: "h1 → pe1", values: {IPv4: "TTL 64"}, drop: [VPN label]}
  - {at: "pe1 → asbr1", values: {VPN label: "label 145", IPv4: "TTL 63"}}
  - {at: "asbr1 → asbr2", values: {VPN label: "label 144"}}
  - {at: "asbr2 → pe2", values: {VPN label: "label 80"}}
  - {at: "pe2 → h2", values: {IPv4: "TTL 60"}, drop: [VPN label]}
```

### What happened

The VRF imported the route as soon as RT `65002:100` was on its list: "Imported from 65002:1" proves `pe1` holds `pe2`'s route unchanged, not a copy re-originated at the border as in option A. The next hop is still `asbr1` (10.255.0.3) and the label is `asbr1`'s 145, because next-hop-self rewrote both.

Each router on the path swapped exactly one label: 145 at `asbr1`, 144 at `asbr2`, then `pe2` popped 80. Unlike option A, the packet never left MPLS between the PEs, and no ASBR did an IP lookup. Label numbers can differ in your run; the swaps won't.

Compare the cost with option A. `asbr1` now holds one VPNv4 route and one label binding per remote prefix, for every customer, but no VRFs, no VLANs and no per-customer sessions. The price is trust: `asbr1` accepts labeled packets from AS 65002 and switches them into its network, and both providers must agree on RTs.

How far does that trust go? RFC 4364 wants VPN routes accepted over eBGP only at private peering points, between providers with a trusted arrangement, and never from the public Internet ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)). A security analysis published the same month goes further. It treats all ASes joined this way as one zone of trust, and points out that the customer has to trust every provider in it ([RFC 4381 §4.2](https://www.rfc-editor.org/rfc/rfc4381.html#section-4.2)).

```quiz
question: "After Task 1, pe1 had 65002:1:192.168.2.0/24 in its VPNv4 table, yet h1 couldn't reach h2. Why?"
choices:
  - text: "The ASBRs had no LFIB entry for the route yet"
    why: "The label swaps at both ASBRs were already installed; the route simply wasn't in pe1's VRF."
  - text: "pe1's VRF imported only RT 65001:100, and the route carried RT 65002:100"
    correct: true
    why: "Option B passes the route through unchanged, RT included, so the importing VRF must list the other provider's RT."
  - text: "The RD 65002:1 is unknown to AS 65001"
    why: "An RD only makes the prefix unique in BGP; import into a VRF is decided by RTs, never by the RD."
```

## Implementation notes

<details class="deeper"><summary>Going deeper: what FRR 10.4 needs for the option B swap</summary>

- Without `mpls bgp l3vpn-multi-domain-switching` on the interface toward the next hop, FRR passes the received VPN label on unchanged and installs no swap, and the packet is dropped at the ASBR.
- The bind is made when a route is received. Routes learned before the interface setting existed need `clear bgp ipv4 vpn * soft in`.
- FRR 10.4 swaps to one outgoing VPN label only: it can't swap and also push an LDP label toward a PE several hops away. That is why each PE in this series is one hop from its ASBR (implicit null). Measured on this lab on 2026-12-06.

</details>

## Summary

- In option B the two border routers (ASBRs) exchange the VPN routes themselves over one external BGP session. They have no customer VRFs.
- The label travels inside the route, so no other label protocol is needed on the border link.
- A VPN label means something only to the router that allocated it. A router that makes itself the next hop must advertise a label of its own and swap it for the one it received.
- BGP can look healthy while that swap is missing, so read the label forwarding table as well as the BGP table.
- Nothing re-originates the route at the border, so its Route Targets arrive unchanged and the two providers must agree on them.
- The border router saves VRFs, subinterfaces and sessions, but it still holds every shared customer's routes. The providers also have to trust each other more.
- You replaced option A with one session, then added the other provider's Route Target to each import list. Packets then crossed the border with one label, swapped at each border router.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Option B | One external BGP session between the ASBRs that carries the VPN routes, labels included | What the ASBRs exchange in option B |
| NLRI | The list of destinations in a BGP update; here a label, a Route Distinguisher and a prefix | What the ASBRs exchange in option B |
| VPNv4 route | A Route Distinguisher plus an IPv4 prefix, with Route Targets and a VPN label | What the ASBRs exchange in option B |
| Label swap | Replacing the router's own incoming label with the one the original next hop chose | Why the ASBR must swap the label |
| Label binding | FRR's record that ties one next hop and remote label to one local label | Why the ASBR must swap the label |
| Next-hop-self | The setting that makes the ASBR the next hop inside its own AS | Part 1 — One session for every VPN |
| RT agreement | Both providers importing each other's Route Targets, or rewriting them at the border | Why the RTs must now agree |
| Automatic RT filtering | Discarding VPN routes that no local VRF imports; ASBRs are exempt from it | Why the RTs must now agree |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-inter-as-option-b
```

## Security lens

- An option B ASBR switches any label it allocated for any VPN, so a mistake (or an attacker) in the other AS can push packets into a customer's VPN by guessing labels.
- RFC 4364 sets a rule for this: an ASBR should never accept a labeled packet from an eBGP peer unless it gave that peer the top label ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)). The Linux kernel doesn't check that. It looks the label up in one table for the whole router, whichever MPLS-enabled interface the packet came in on. Even with the check, a provider can insert packets into any VPN whose label it was given ([RFC 4381 §4.2](https://www.rfc-editor.org/rfc/rfc4381.html#section-4.2)).
- RTs cross unchanged: the other AS can attach any RT and have your PEs import routes into the wrong VRF.
- Notice it: `show bgp ipv4 vpn` on `asbr1` lists every RT that arrived; `show mpls table` lists every label the border accepts.
- Stop it: an inbound route-map on the eBGP VPNv4 session that accepts only agreed RTs (`match extcommunity`) and rewrites them, plus a maximum-prefix limit.

## Further consideration

1. Your ASBR holds every VPNv4 route of every shared customer. How does Route Target Constrain (RFC 4684) or `bgp retain route-target` change that?
2. Both providers must agree on RTs in option B. Write the route-map that would let AS 65001 rewrite `65002:100` to `65001:100` at `asbr1` instead.

## Reference

- [RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10): option (b), EBGP redistribution of labeled VPN-IPv4 routes between ASBRs (whole lab)
- [RFC 2547 §4.2.2](https://www.rfc-editor.org/rfc/rfc2547.html#section-4.2.2): E. Rosen and Y. Rekhter, BGP/MPLS VPNs, March 1999: option B as the first inter-AS method (Introduction)
- [RFC 3107 §2](https://www.rfc-editor.org/rfc/rfc3107.html#section-2): Y. Rekhter and E. Rosen, Carrying Label Information in BGP-4, May 2001: why the label travels in the route (Concepts)
- [RFC 8277 §1](https://www.rfc-editor.org/rfc/rfc8277.html#section-1) and [§4](https://www.rfc-editor.org/rfc/rfc8277.html#section-4): why RFC 3107 was replaced; what a router must do with a label it changed (Concepts)
- [RFC 4381 §4.2](https://www.rfc-editor.org/rfc/rfc4381.html#section-4.2): M. Behringer, Analysis of the Security of BGP/MPLS IP VPNs, February 2006: trust between providers in option B (Part 2, Security lens)
- [Linux net/mpls/af_mpls.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c): the label lookup doesn't consider which interface the packet arrived on (Security lens)
- [FRR source, bgpd/bgp_mplsvpn.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_mplsvpn.c): the ASBR's own label is sent with the valid-label bit set (Concepts)
- [FRR 10.4.1 source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_vty.c): the help text of the interface command for eBGP MPLS forwarding (Concepts)
- [RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1): how a PE uses RTs to choose VRFs on import (Part 2)
- [RFC 4684](https://www.rfc-editor.org/rfc/rfc4684.html): Route Target Constrain (Further consideration)
- [RFC 8277 §2.2, §3.2.2](https://www.rfc-editor.org/rfc/rfc8277.html#section-2.2): labeled NLRI with one label (Length, Label, Rsrv, S), and the new label required when the next hop changes (Concepts)
- [RFC 4364 §4.2, §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.2): RD type 0 layout; the BGP next hop encoded as a VPN-IPv4 address with an RD of 0 (Concepts)
- [FRR BGP documentation, L3VPN VRFs](https://docs.frrouting.org/en/latest/bgp.html#l3vpn-vrfs): `mpls bgp forwarding`, `mpls bgp l3vpn-multi-domain-switching`, `show bgp mplsvpn-nh-label-bind` (Part 1); `bgp retain route-target all`, on by default (Going deeper)
- [RFC 4364 §4.3.2–4.3.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2): automatic RT filtering, and why route reflectors and ASBRs keep routes no VRF imports (Going deeper)
