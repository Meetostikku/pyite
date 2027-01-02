# Option C: multihop VPNv4 between route reflectors

## Introduction

**The problem.** Options A and B, in `mpls-inter-as-option-a` and `mpls-inter-as-option-b`, join a customer's Virtual Private Network (VPN) across two providers at their border routers, and in both those routers know about every shared customer. Option B dropped the per-customer routing tables, but its border routers still hold every VPN route of every shared customer and swap a label for each. The last option takes the VPNs off the border routers altogether.

**Where it came from.** All three options are in Request for Comments (RFC) 4364 §10, and `mpls-inter-as-option-a` tells how there came to be three. Option C leans on the same tool as option B, labels carried in Border Gateway Protocol (BGP) routes (RFC 3107, now RFC 8277), but uses it for the providers' own loopbacks instead of customer routes. What it asks in return is trust between the two providers; the Concepts section explains why, and where the same layering is used.

**Where this lab fits.** This is the last of three labs in the `mpls-inter-as` series of the Multiprotocol Label Switching (MPLS) module, after `mpls-inter-as-option-b`, and it ends by comparing all three options. The reading `mpls-reading-carrier-supporting-carrier` follows.

## Before you start

- The previous two labs, on options A and B: the same two providers, and why a border router that becomes the next hop must swap the label.
- From the label distribution labs: labeled paths between loopbacks, and implicit null, the request to remove the top label one hop early.
- From the Border Gateway Protocol (BGP) lessons: route reflectors, and how a router resolves a next hop through another route.

## Scenario

Option B removed the customer Virtual Routing and Forwarding instances (VRFs) from the Autonomous System Boundary Routers (ASBRs). But the ASBRs still hold every Virtual Private Network (VPN) route of every shared customer, and swap a label for each. The providers now want ASBRs that know nothing about VPNs at all: no VRF instances, no Route Distinguishers (RDs), no Route Targets (RTs). Request for Comments (RFC) 4364 calls this option C.

In option C the route reflectors exchange the VPN routes directly, end to end. The ASBRs carry only labeled routes to the other autonomous system's (AS's) loopbacks. The Border Gateway Protocol (BGP) does all of this, while Intermediate System to Intermediate System (IS-IS) still routes inside each AS. Internet Protocol (IP) packets cross the border under two labels, where option A used a Virtual LAN (VLAN) tag. You build it in two steps, then compare all three options.

| Node | Role | Loopback | Link addresses used in this lab |
|---|---|---|---|
| `pe1` | Provider Edge (PE), AS 65001 | 10.255.0.1 | `eth1` 10.0.1.0 ↔ `asbr1` 10.0.1.1 |
| `rr1` | route reflector, AS 65001 | 10.255.0.2 | `eth1` 10.0.2.1 ↔ `asbr1` 10.0.2.0 |
| `asbr1` | ASBR, AS 65001 | 10.255.0.3 | `eth2` 10.0.3.0 ↔ `asbr2` 10.0.3.1 |
| `asbr2` | ASBR, AS 65002 | 10.255.0.4 | `eth1` 10.0.5.0 ↔ `pe2` 10.0.5.1, `eth3` 10.0.6.0 ↔ `rr2` 10.0.6.1 |
| `rr2` | route reflector, AS 65002 | 10.255.0.5 | |
| `pe2` | PE, AS 65002 | 10.255.0.6 | |

Both PEs already import RTs `65001:100` and `65002:100` (last lab).

## Concepts for this lab

### Three sessions with three jobs

**The plain idea.** As an analogy (ours, not the RFC's), an ASBR in option B works like a border office that keeps a file on every customer's parcels. In option C the office only reads the outer address, "for that PE over there", and never learns whose parcel it is.

RFC 4364 puts it this way: the ASBRs neither keep nor distribute VPN routes, only labeled routes to the PEs ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)). That gives a label-switched path from the ingress PE all the way to the egress PE, and the two ends can deal with each other directly.

The price is that the two providers' insides are no longer hidden from each other. Each has to show the other its PE loopbacks and make them reachable ([RFC 4381 §4.2](https://www.rfc-editor.org/rfc/rfc4381.html#section-4.2)).

Option C (RFC 4364 §10 (c)) splits the work:

1. **VPN routes**: a multihop external BGP (eBGP) VPN-IPv4 (VPNv4) session between `rr1` and `rr2`, loopback to loopback, with the next hop left unchanged. *Multihop* means the two peers are not on a shared link; their session crosses the ASBRs. `pe1` then sees `pe2`'s route with `pe2` (10.255.0.6) as next hop, as if both were in one AS.
2. **Labeled loopbacks**: for that to work, `pe1` needs a Label Switched Path (LSP) to 10.255.0.6, a loopback in another AS. The ASBRs advertise PE and route reflector loopbacks to each other with **BGP labeled unicast (BGP-LU)**, defined in RFC 8277. A BGP-LU route is an IP version 4 (IPv4) route carrying a label, as VPNv4 does, but with no RD and no VRF.
3. **Inside each AS**, the ASBR passes those labeled loopbacks to its PE and route reflector, again with BGP-LU. These sessions stay inside one AS, so they are internal BGP (iBGP).

```mermaid
flowchart TB
  rr1 <-. "eBGP VPNv4, multihop, NH unchanged" .-> rr2
  asbr1 <-- "eBGP labeled unicast: loopbacks" --> asbr2
  pe1 <-- "iBGP LU" --> asbr1
  rr1 <-- "iBGP LU" --> asbr1
  asbr2 <-- "iBGP LU" --> pe2
  asbr2 <-- "iBGP LU" --> rr2
```

```show
title: "Option C: building the three kinds of session"
text: Simulated. In order, labeled loopbacks across the border, labeled loopbacks inward, then the VPN session between the route reflectors that needs them.
simulate:
  - caption: asbr2 advertises pe2's and rr2's loopbacks to asbr1 over eBGP labeled unicast, each with a label of its own. No VPN route crosses here.
    send:
      - {from: asbr2, to: asbr1, label: "LU 10.255.0.6/32, 10.255.0.5/32", color: "#1c7ed6", pdu: {proto: BGP UPDATE (labeled unicast), NLRI: "10.255.0.6/32, 10.255.0.5/32", next hop: 10.0.3.1, AS path: "65002"}}
  - caption: asbr1 passes them inward, to pe1 and rr1, over iBGP labeled unicast, with itself as next hop and new labels. pe1 and rr1 now have labeled routes to AS 65002's loopbacks.
    send:
      - {from: asbr1, to: pe1, label: "LU, NH asbr1", color: "#1c7ed6", pdu: {proto: BGP UPDATE (labeled unicast), NLRI: 10.255.0.6/32, next hop: 10.0.1.1, label: 147}}
      - {from: asbr1, to: rr1, label: "LU, NH asbr1", color: "#1c7ed6"}
  - caption: With rr2's loopback reachable, rr1 opens a multihop eBGP VPNv4 session to it, through the ASBRs, which just forward the packets.
    send:
      - {path: [rr1, asbr1, asbr2, rr2], label: "eBGP VPNv4 multihop", color: "#2b8a3e", pdu: {proto: BGP OPEN, source address: 10.255.0.2, destination: 10.255.0.5, AS: 65001, AFI/SAFI: VPNv4}}
  - caption: rr2 sends pe2's VPN route with pe2 as next hop; rr1 keeps it unchanged and reflects it to pe1. pe1 resolves pe2 through labeled unicast.
    send:
      - {path: [rr2, asbr2, asbr1, rr1], label: "VPNv4, NH pe2", color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), RD: "65002:1", NLRI: 192.168.2.0/24, label: 80, next hop: 10.255.0.6}, tag: [label, next hop]}
      - {path: [rr1, asbr1, pe1], label: "reflected, NH pe2", color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), RD: "65002:1", NLRI: 192.168.2.0/24, label: 80, next hop: "10.255.0.6 (unchanged)"}}
```

### Labeled unicast, field by field

A BGP-LU route (Subsequent Address Family Identifier 4) says "this prefix, reached through me, with this label". `asbr1` receives `pe2`'s loopback 10.255.0.6/32 with `asbr2`'s label. It allocates a local label for it and advertises that inward, with itself as next hop. That is the same swap logic as option B's VPN labels, but for loopbacks instead of customer prefixes. So the number of labeled routes on an ASBR grows with the number of **PEs**, not customer prefixes.

Why use BGP for this and not the Label Distribution Protocol (LDP), which already hands out labels for loopbacks inside each AS? BGP is the protocol the two providers already run between them. RFC 3107 (May 2001), which defined how to carry labels in BGP routes and which RFC 8277 later replaced, lists this as a use: two adjacent routers that are BGP peers need no other label protocol ([RFC 3107 §2](https://www.rfc-editor.org/rfc/rfc3107.html#section-2)).

### Two labels on the wire

The ingress PE pushes two labels: the VPN label chosen by the far PE (inner), and the BGP-LU label for the far PE's loopback (outer). In a bigger AS there would be a third: the LDP label to reach the ASBR. Here each PE is one hop from its ASBR, so LDP's Penultimate Hop Popping (PHP) leaves it off.

### Following the packet, label by label

With this lab's labels, an echo request from `h1` to `h2`:

1. `pe1` looks up `192.168.2.10` in VRF `cust-a`: next hop `pe2` (10.255.0.6), VPN label 80. To reach 10.255.0.6 it uses the BGP-LU route from `asbr1`, label 147. It pushes **80, then 147 on top**, and sends to `asbr1`.
2. `asbr1` looks up 147: swap to 145, the label `asbr2` advertised for 10.255.0.6, out of `eth2`. The VPN label underneath is not touched.
3. `asbr2` looks up 145: `pe2` advertised implicit null for its own loopback, so `asbr2` **pops** and sends the packet, now carrying only label 80, to `pe2`.
4. `pe2` looks up 80: its VRF `cust-a`. Pop, IP lookup, deliver to `h2`.

In a larger AS, where `pe1` is several hops from `asbr1`, step 1 adds a third label on top: the LDP label to reach `asbr1`. The core Provider (P) routers swap that one and never see the other two. The stack grows by one label per level of hierarchy. So every link on the path needs Multiprotocol Label Switching (MPLS) Maximum Transmission Unit (MTU) headroom for the deepest stack, 4 bytes per label (RFC 3032 §2.1).

The third label is a choice, not a law. If the P routers also learned the other AS's PE loopbacks, two labels would be enough. RFC 4364 describes both designs, and the three-label stack is what you need when only the ASBRs know those loopbacks ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)). The deeper stack buys smaller tables in the core (our reasoning).

<details class="deeper"><summary>Going deeper: why option C needs the most trust, and where it is used</summary>

In option C, `pe1` pushes a label that `pe2` allocated and sends it to a router in another AS, and each AS must accept labeled packets for any of the other AS's PE loopbacks. So each provider must let the other's PE and route reflector loopbacks into its routing (as BGP-LU routes here, sometimes into the Interior Gateway Protocol (IGP)), and trust that the VPN labels arriving inside are the ones its PEs advertised.

An ASBR in option C forwards on the outer label alone; it can't check which VPN the inner label belongs to.

The standard is frank about this. RFC 4364 left the security of option C for further study ([RFC 4364 §13.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-13.1)). RFC 4381, an analysis from the same month, spells out the risk. A malicious provider only needs a valid path to a PE, and can then guess VPN labels to push one-way traffic into a VPN. The analysis concludes that such a border belongs on a private link to a trusted party ([RFC 4381 §4.2](https://www.rfc-editor.org/rfc/rfc4381.html#section-4.2)).

That is why option C suits ASes that trust each other, such as several ASes run by **one organization** (for example after a merger, or a large network split into regions; these examples are ours). The same layering, BGP-LU loopbacks stitched across IGP domains with VPN routes exchanged between route reflectors, is the basis of the "Seamless MPLS" architecture, an expired Internet-Draft (`draft-ietf-mpls-seamless-mpls`) that integrates access and aggregation networks into one MPLS domain without putting every router in one IGP domain.

That draft came from operators as well as vendors: its June 2014 version has authors from Deutsche Telekom, Orange and Cisco. The problem they describe is size. Several providers were planning networks of 10,000 to 100,000 MPLS nodes, at least ten times larger than was usual then ([draft-ietf-mpls-seamless-mpls-07 §2.1](https://www.ietf.org/archive/id/draft-ietf-mpls-seamless-mpls-07.txt)).

</details>

## Part 1 — Labeled routes to the other AS's loopbacks

First take VPN routes off the ASBRs and give each AS labeled loopbacks. In the lab's FRRouting (FRR) 10.4, two details shape the configuration (see Implementation notes):

- The BGP-LU sessions run on **link addresses**, one hop each.
- The ASBR prefers BGP routes over IS-IS for loopbacks (`distance bgp 20 110 200`), so it installs the label swaps.

**Predict.** As soon as the ASBRs stop exchanging VPNv4 routes, what happens to `h1`'s ping to `h2`, and why?

**Task 1.** On `asbr1`: add labeled-unicast neighbors `pe1` (10.0.1.0) and `rr1` (10.0.2.1) with next-hop-self, activate labeled unicast on the existing `asbr2` session, and deactivate VPNv4 toward `rr1` and `asbr2`:

```on:asbr1
configure terminal
router bgp 65001
 neighbor 10.0.1.0 remote-as 65001
 neighbor 10.0.1.0 description pe1 (link, labeled unicast)
 neighbor 10.0.2.1 remote-as 65001
 neighbor 10.0.2.1 description rr1 (link, labeled unicast)
 address-family ipv4 unicast
  distance bgp 20 110 200
 exit-address-family
 address-family ipv4 vpn
  no neighbor 10.255.0.2 activate
  no neighbor 10.0.3.1 activate
 exit-address-family
 address-family ipv4 labeled-unicast
  neighbor 10.0.1.0 activate
  neighbor 10.0.1.0 next-hop-self
  neighbor 10.0.2.1 activate
  neighbor 10.0.2.1 next-hop-self
  neighbor 10.0.3.1 activate
 exit-address-family
end
```

On `pe1` (and the same on `rr1` with its own loopback 10.255.0.2 and neighbor 10.0.2.0), originate the loopback and peer `asbr1` on the link:

```on:pe1
configure terminal
router bgp 65001
 neighbor 10.0.1.1 remote-as 65001
 neighbor 10.0.1.1 description asbr1 (link, labeled unicast)
 address-family ipv4 unicast
  network 10.255.0.1/32
 exit-address-family
 address-family ipv4 labeled-unicast
  neighbor 10.0.1.1 activate
 exit-address-family
end
```

Do the mirror image in AS 65002: `asbr2` (neighbors 10.0.5.1 and 10.0.6.1, eBGP peer 10.0.3.0, route reflector 10.255.0.5), `pe2` (network 10.255.0.6/32, neighbor 10.0.5.0) and `rr2` (network 10.255.0.5/32, neighbor 10.0.6.0).

```show
title: "pe2's loopback travels as a labeled route"
text: Simulated. The same steps carry rr2's loopback, and AS 65001's loopbacks the other way. Label numbers are from one run of the lab; yours may differ.
tables:
  "Labels for 10.255.0.6/32":
    columns: [router, local label, swaps to]
    rows:
      - [pe2, "implicit null", "—"]
simulate:
  - caption: pe2 originates its loopback 10.255.0.6/32 into labeled unicast with implicit null ("pop, it's me") and sends it to asbr2 over their link.
    send:
      - {from: pe2, to: asbr2, label: "LU 10.255.0.6, label 3", color: "#1c7ed6", pdu: {proto: BGP UPDATE (labeled unicast), NLRI: 10.255.0.6/32, label: "3 (implicit null)", next hop: 10.0.5.1}}
  - caption: asbr2 advertises it over eBGP, so it is the next hop and allocates a local label, 145, that pops toward pe2.
    send:
      - {from: asbr2, to: asbr1, label: "LU 10.255.0.6, label 145", color: "#1c7ed6", pdu: {proto: BGP UPDATE (labeled unicast), NLRI: 10.255.0.6/32, label: 145, next hop: 10.0.3.1}, new: [label, next hop]}
    tables: {"Labels for 10.255.0.6/32": {set: [[asbr2, "145", "pop → pe2"]]}}
  - caption: asbr1 sets next-hop-self toward pe1 and rr1 and allocates 147, swapping to 145 toward asbr2. pe1 now has a labeled path to pe2's loopback.
    send:
      - {from: asbr1, to: pe1, label: "LU 10.255.0.6, label 147", color: "#1c7ed6", pdu: {proto: BGP UPDATE (labeled unicast), NLRI: 10.255.0.6/32, label: 147, next hop: 10.0.1.1}, new: [label, next hop]}
      - {from: asbr1, to: rr1, label: "LU 10.255.0.6, label 147", color: "#1c7ed6"}
    tables: {"Labels for 10.255.0.6/32": {set: [[asbr1, "147", "145 → asbr2"]]}}
```

```on:asbr1
show bgp ipv4 labeled-unicast
show mpls table
show bgp ipv4 vpn
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>i 10.255.0.1/32    10.0.1.0                 0    100      0 i
 *>i 10.255.0.2/32    10.0.2.1                 0    100      0 i
 *>  10.255.0.5/32    10.0.3.1                               0 65002 i
 *>  10.255.0.6/32    10.0.3.1                               0 65002 i

 Inbound Label  Type  Nexthop   Outbound Label
 16             LDP   10.0.1.0  implicit-null
 17             LDP   10.0.2.1  implicit-null
 144            BGP   10.0.2.1  implicit-null
 145            BGP   10.0.1.0  implicit-null
 146            BGP   10.0.3.1  144
 147            BGP   10.0.3.1  145

No BGP prefixes displayed, 0 exist
```

### What happened

`asbr1` now holds four labeled routes, one per PE or route reflector loopback, and no VPN routes at all. Its Label Forwarding Information Base (LFIB) has one BGP entry per loopback: 146 and 147 swap toward `asbr2`, 144 and 145 pop toward `rr1` and `pe1`. The ping stopped. With VPNv4 deactivated on the ASBRs, nothing carries the customer routes between the ASes any more, so `pe1`'s VRF lost 192.168.2.0/24. `rr1`'s old VPNv4 session to `asbr1` shows `Active`: it has no address family left in common, which is expected.

```quiz
question: "On an option C ASBR, what does the number of labeled BGP routes grow with?"
choices:
  - text: "The number of customer prefixes in all shared VPNs"
    why: "That is option B, where the ASBR holds every VPNv4 route. In option C it holds no VPN routes."
  - text: "The number of PE and route reflector loopbacks that must be reachable across the border"
    correct: true
    why: "Labeled unicast carries only loopbacks; the VPN routes travel between the route reflectors."
  - text: "The number of VRFs on the ASBR"
    why: "An option C ASBR has no customer VRFs at all, as in option B."
```

## Part 2 — The route reflectors talk directly

**Predict.** `rr1` will learn `pe2`'s VPNv4 route over a multihop eBGP session. eBGP normally sets the next hop to itself. Which next hop must `pe1` see, and what would break if it saw `rr2` instead?

**Task 2.** On `rr1`, add `rr2` as a multihop eBGP VPNv4 neighbor, loopback to loopback, and keep the next hop unchanged. Mirror it on `rr2` (neighbor 10.255.0.2, AS 65001).

```on:rr1
configure terminal
router bgp 65001
 neighbor 10.255.0.5 remote-as 65002
 neighbor 10.255.0.5 description rr2 (route reflector, AS 65002)
 neighbor 10.255.0.5 ebgp-multihop 5
 neighbor 10.255.0.5 update-source lo
 address-family ipv4 vpn
  neighbor 10.255.0.5 activate
  neighbor 10.255.0.5 attribute-unchanged next-hop
 exit-address-family
end
show bgp ipv4 vpn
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
 *>  192.168.2.0/24   10.255.0.6                             0 65002 ?
    UN=10.255.0.6 EC{65002:100} label=80 type=bgp, subtype=0
```

On `pe1`, see how the route resolves:

```on:pe1
show ip route vrf cust-a 192.168.2.0/24
show ip route 10.255.0.6
```

```text
    10.255.0.6(vrf default) (recursive), label 80, weight 1
  *   10.0.1.1, via eth1(vrf default), label 147/80, weight 1
Routing entry for 10.255.0.6/32
  Known via "bgp", distance 200, metric 0, best
  * 10.0.1.1, via eth1, label 147, weight 1
```

Run **Steady ping h1 → h2 (30 s)** and capture the border:

```show
title: "One echo request in option C: two labels across the border"
text: Simulated hop by hop; Live on asbr1:eth2 shows the real two-label packets. Label numbers are from one run of the lab; yours may differ.
live: {link: "asbr1:eth2", filter: "mpls", label: "[outer|VPN]", color: "#e8590c"}
simulate:
  - caption: pe1's VRF route points at pe2 (10.255.0.6) with pe2's VPN label 80. To reach 10.255.0.6 it pushes asbr1's labeled-unicast label 147 on top.
    send:
      - {path: [h1, pe1], label: "IP", color: "#e8590c"}
      - {from: pe1, to: asbr1, label: "[147|80] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: 147, inner label: "80, S=1", destination: 192.168.2.10}, tag: [outer label, inner label]}
  - caption: asbr1 swaps only the outer label, 147 for 145. The VPN label underneath is pe2's and means nothing to either ASBR.
    send:
      - {from: asbr1, to: asbr2, label: "[145|80] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: 145, inner label: "80, S=1", destination: 192.168.2.10}, new: [outer label]}
  - caption: asbr2's 145 means "pop, next hop pe2". pe2 receives just its VPN label 80, pops it and delivers in VRF cust-a.
    send:
      - {from: asbr2, to: pe2, label: "[80] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "80, S=1", destination: 192.168.2.10}}
      - {from: pe2, to: h2, label: "IP", color: "#e8590c"}
```

```bash on:asbr1
timeout 5 tcpdump -enni eth2 -c2 mpls
```

```text
ethertype MPLS unicast (0x8847), length 106: MPLS (label 145, tc 0, ttl 62) (label 80, tc 0, [S], ttl 63) 192.168.1.10 > 192.168.2.10: ICMP echo request, id 324, seq 7, length 64
```

Your label numbers can differ from these, in two ways:

- **The blocks.** Each router's `zebra` hands out label blocks in the order its daemons ask
  (`show debugging label-table`; see "Why 144?" in `mpls-l3vpn-rd-rt-labels`). The PEs' VPN label
  is `80` in every start: the lab gives their VRF its VPN label only after `ldpd` holds its first
  block (see "Your label numbers" in option A).
- **The order inside a block.** The ASBRs number the labeled-unicast routes `144`–`147` in the
  order the routes arrive. In another run `asbr2` gave `pe2`'s loopback `146`, so `asbr1` swapped
  147 for 146 and the border carried `[146 | 80]`.

The shape doesn't change: one swapped outer label over a VPN label that crosses untouched.

```figure
type: stack
title: The echo request sent by h1, hop by hop, in option C
layers:
  - {name: Ethernet, bytes: 14}
  - {name: LU label, bytes: 4, about: "BGP labeled unicast label for pe2's loopback"}
  - {name: VPN label, bytes: 4, about: "pe2's label for VRF cust-a"}
  - {name: IPv4, bytes: 20}
hops:
  - {at: "h1 → pe1", values: {IPv4: "TTL 64"}, drop: [LU label, VPN label]}
  - {at: "pe1 → asbr1", values: {LU label: "label 147", VPN label: "label 80"}}
  - {at: "asbr1 → asbr2", values: {LU label: "label 145", VPN label: "label 80"}}
  - {at: "asbr2 → pe2", values: {VPN label: "label 80"}, drop: [LU label]}
  - {at: "pe2 → h2", values: {IPv4: "TTL 60"}, drop: [LU label, VPN label]}
```

### What happened

`rr1` holds `pe2`'s route with next hop 10.255.0.6, kept by `attribute-unchanged next-hop`, and reflects it to `pe1`. `pe1` resolves 10.255.0.6 through the labeled-unicast route and builds a two-label stack: 147 (reach `pe2`) over 80 (`pe2`'s VRF). The ASBRs only swapped the outer label. The VPN label 80 traveled end to end untouched. That is why the inner label's Time to Live (TTL) stayed 63 while the outer one dropped to 62.

Had `rr1` let eBGP set `rr2` as next hop, `pe1` would send customer traffic to a route reflector, which has no VRF and no label 80.

RFC 4364 builds this exception into option C. In its basic form, PEs in different ASes would peer with each other directly. To cut the number of sessions, it lets only the route reflectors peer, and says that they don't modify the next hop when they do ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)). A route reflector is there to spread routes, not to carry traffic.

Now the comparison, from this series' own output:

| | Option A | Option B | Option C |
|---|---|---|---|
| ASBR holds | VRF, VLAN, eBGP session and routes per customer | every VPNv4 route + a label per remote next hop and label | labeled loopbacks only |
| VPN routes exchanged by | ASBR VRFs (plain IPv4) | ASBRs (VPNv4) | route reflectors (VPNv4, multihop) |
| Border link carries | IP on VLAN 100 | `[144]` | `[145 \| 80]` |
| pe1's next hop for site 2 | asbr1 | asbr1 | pe2 |
| Trust between providers | lowest | labels + RTs | labels, RTs and loopbacks: highest |

```show
title: "What asbr1 has to hold as customers are added, in each option"
text: Simulated. The same growth, one row per option; "per customer" means each new VPN customer adds to it.
tables:
  "asbr1 state":
    columns: [option, grows with, after 1 customer, "after 1,000 customers"]
    rows: []
simulate:
  - caption: "Option A: a VRF, a VLAN subinterface and an eBGP session per customer, plus the customer's routes."
    tables: {"asbr1 state": {set: [[A, customers, "1 VRF, 1 session", "1,000 VRFs, 1,000 sessions"]]}}
  - caption: "Option B: one session, but every VPNv4 route of every customer and a label for each."
    tables: {"asbr1 state": {set: [[B, customer prefixes, "1 route, 1 label", "every customer prefix"]]}}
  - caption: "Option C: only the PE and route reflector loopbacks of both ASes, whatever the number of customers."
    tables: {"asbr1 state": {set: [[C, PEs, "a few loopbacks", "the same few loopbacks"]]}}
```

```quiz
question: "Why must rr1 keep pe2 as the next hop on its session with rr2?"
choices:
  - text: "So that eBGP loop detection still works"
    why: "Loop detection uses the AS path, not the next hop."
  - text: "Because the VPN label belongs to pe2, and only pe2 can pop it into VRF cust-a"
    correct: true
    why: "The ingress PE must build an LSP all the way to the router that allocated the VPN label; a route reflector is not in the forwarding path."
  - text: "Because multihop sessions can't change the next hop"
    why: "They can, and by default eBGP does; that is why the setting is needed."
```

## Implementation notes

<details class="deeper"><summary>Going deeper: why this lab runs labeled unicast one hop at a time</summary>

Measured on FRR 10.4.1, kernel 6.8, 2026-12-06:

- An ASBR installs the swap for a labeled-unicast route only when the route's BGP next hop is directly connected **and** BGP is the best route for that prefix in the routing table. A route learned over iBGP from a loopback (next hop resolved through LDP) gets a local label that is advertised but never installed, so traffic is dropped. Hence the link-address sessions and `distance bgp 20 110 200` (iBGP at 110, below IS-IS's 115).
- A labeled-unicast route whose prefix equals its own next hop (a PE advertising its loopback with itself as next hop over a loopback session) is rejected as "prefix loops through itself" unless `no bgp network import-check` is set.
- Real networks run the PE-to-ASBR part over LDP or an iBGP-LU session between loopbacks, and the ingress PE pushes three labels.

</details>

## Summary

- In option C the route reflectors exchange the VPN routes directly, over a multihop external BGP session that leaves the next hop unchanged.
- The border routers (ASBRs) hold no VPN routes. They exchange only labeled routes to the edge routers' and route reflectors' loopbacks.
- The labeled routes on an ASBR therefore grow with the number of edge routers and not with customer prefixes.
- The ingress router pushes two labels: the far edge router's VPN label underneath and the label for its loopback on top. The ASBRs touch only the outer one.
- In a larger network a third label, to reach the local ASBR, goes on top. Every link needs room for the deepest stack.
- If the route reflector set itself as next hop, customer traffic would go to a router that has no VRF and no VPN label for it.
- Option C puts the least state on the ASBR and needs the most trust, because each provider must make its edge loopbacks reachable from the other.
- You built it in two steps and saw a packet cross the border with two labels, the VPN label unchanged from end to end.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Option C | VPN routes between the route reflectors, and only labeled loopbacks between the ASBRs | Three sessions with three jobs |
| Multihop session | A BGP session between peers that don't share a link | Three sessions with three jobs |
| BGP labeled unicast (BGP-LU) | An IPv4 route that carries a label, with no Route Distinguisher and no VRF | Three sessions with three jobs |
| Next hop unchanged | The far edge router stays the next hop as the route crosses the reflectors | Three sessions with three jobs |
| Outer label | The BGP-LU label for the far edge router's loopback, swapped at the ASBR | Two labels on the wire |
| Inner label | The VPN label chosen by the far edge router, untouched on the way | Two labels on the wire |
| Three-label stack | The stack in a larger network, with a label to reach the ASBR on top | Following the packet, label by label |
| Label headroom | The spare packet size each link needs, 4 bytes for every label | Following the packet, label by label |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-inter-as-option-c
```

## Security lens

- Option C makes each provider's PE loopbacks reachable, with labels, from the other provider's network: anyone in AS 65002 can push a labeled packet at `pe1`.
- A route reflector session across the border means the other provider's route reflector injects VPN routes straight into all your PEs.
- Notice it: `show bgp ipv4 labeled-unicast` on `asbr1` lists every loopback the border accepts; `show bgp ipv4 vpn summary` on `rr1` shows the prefix count from `rr2`.
- Stop it: accept only the agreed loopbacks with a prefix-list on the labeled-unicast session, filter RTs on the route reflector session, and use option C only between networks that fully trust each other, ideally under one administration.

## Further consideration

1. With 500 PEs per AS, option C carries 500 loopbacks across the border and into every PE. How would you limit which loopbacks each PE learns?
2. A big AS puts several hops between PE and ASBR. Draw the three-label stack the ingress PE would push, and name the protocol that allocated each label.

## Reference

- [RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10): option (c), multihop EBGP redistribution of VPN-IPv4 routes between source and destination ASes (whole lab)
- [RFC 4364 §13.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-13.1): data-plane security, with option (c) left for further study (Going deeper)
- [RFC 4381 §4.2](https://www.rfc-editor.org/rfc/rfc4381.html#section-4.2): M. Behringer, Analysis of the Security of BGP/MPLS IP VPNs, February 2006: what an option C border can and can't check (Going deeper)
- [RFC 3107 §2](https://www.rfc-editor.org/rfc/rfc3107.html#section-2): Y. Rekhter and E. Rosen, Carrying Label Information in BGP-4, May 2001: BGP peers need no other label protocol (Concepts)
- [RFC 8277](https://www.rfc-editor.org/rfc/rfc8277.html): using BGP to bind MPLS labels to address prefixes, labeled unicast (Part 1)
- [RFC 4456](https://www.rfc-editor.org/rfc/rfc4456.html): BGP route reflection (Part 2)
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `address-family ipv4 labeled-unicast`, `attribute-unchanged next-hop`, `ebgp-multihop` (Tasks 1 and 2)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): each label stack entry is 4 bytes (Following the packet)
- [draft-ietf-mpls-seamless-mpls](https://datatracker.ietf.org/doc/draft-ietf-mpls-seamless-mpls/): Seamless MPLS Architecture, expired Internet-Draft; [version 07, June 2014](https://www.ietf.org/archive/id/draft-ietf-mpls-seamless-mpls-07.txt), §2.1 for the motivation (Going deeper)
