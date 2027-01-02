# BGP-free core and MP-BGP VPNv4 peering

## Introduction

**The old way.** A company with many sites once rented a circuit or a tunnel between every pair of sites. These were Layer 2 circuits, such as Frame Relay or Asynchronous Transfer Mode (ATM) Permanent Virtual Circuits (PVCs), or Generic Routing Encapsulation (GRE) tunnels. Adding a new site meant touching every existing site. This is the "overlay" model.

**The fix.** Request for Comments (RFC) 4364 replaces that mesh with a **peer-to-peer Virtual Private Network (VPN)**. The RFC itself contrasts this "peer model" with an "overlay" ([RFC 4364 §2](https://www.rfc-editor.org/rfc/rfc4364.html#section-2)). Each site talks only to its nearest provider router, and the provider routers carry the customer's routes between them.

**Where it came from.** Eric Rosen and Yakov Rekhter of Cisco described the method in RFC 2547, published in March 1999 ([RFC 2547 §1.6](https://www.rfc-editor.org/rfc/rfc2547.html#section-1.6)). `mpls-reading-l3vpn-architecture` tells the full story. Two older pieces of the Border Gateway Protocol (BGP) make this lab's session possible. The extension that lets BGP carry other address families was published in February 1998 by T. Bates, R. Chandra, D. Katz and Y. Rekhter ([RFC 2283 §3](https://www.rfc-editor.org/rfc/rfc2283.html#section-3)). Route reflection dates from June 1996, when T. Bates and R. Chandra of Cisco described it as the way out of the full mesh ([RFC 1966 §1](https://www.rfc-editor.org/rfc/rfc1966.html#section-1)).

**Where this lab fits.** This is the first of nine labs in the `mpls-l3vpn` series. It runs on the
label-switched core the `mpls-ldp` series built, and it sets up the one thing every later lab needs:
the session that carries VPN routes between the two edge routers, straight across a core router that
runs no BGP. The next lab, `mpls-l3vpn-vrf-pe-ce`, connects the customer to it.

## Before you start

- `mpls-ldp-label-filtering`: labels from the Label Distribution Protocol (LDP) for the `/32` loopbacks only, over a link-state backbone.
- `bgp-ibgp-route-reflection-route-reflection`: internal Border Gateway Protocol (iBGP) sessions between loopbacks, and route reflection.

## Scenario

A service provider (**Autonomous System (AS) 65000**) runs a small Multiprotocol Label Switching (MPLS) backbone of three routers: `pe1 — p1 — pe2`. Level 2 Intermediate System to Intermediate System (IS-IS) carries the routes inside the backbone. Label Distribution Protocol (LDP) hands out the labels, with `ordered-control` and `label local allocate host-routes`.

That last setting means LDP gives labels only to the three `/32` loopbacks (`10.255.0.1/32`–`10.255.0.3/32`). So the core router `p1` has Label Forwarding Information Base (LFIB) entries for those loopbacks and nothing else. `p1` is a Label Switching Router (LSR); in service-provider terms it is a Provider (P) router, one that only switches labels. It runs **no Border Gateway Protocol (BGP) at all**.

In this lab you connect the two Provider Edge (PE) routers, `pe1` and `pe2`, with a Multiprotocol BGP (MP-BGP) session for VPN-IPv4 (VPNv4) routes. The session runs straight across the BGP-free core.

| Node | Role | Loopback (`lo`) | Core Interface |
|------|------|-----------------|----------------|
| `pe1` | PE 1 (AS 65000) | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → `p1` |
| `p1` | Core LSR (BGP-free) | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `pe1`, `eth2` `10.0.2.0/31` → `pe2` |
| `pe2` | PE 2 (AS 65000) | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `p1` |

Customer A's routers (`ce1`, `ce2`) and hosts (`h1`, `h2`) are already connected to `pe1` and `pe2` and will join in the next lab.

## Concepts for this lab

For the full background on BGP/MPLS Layer 3 Virtual Private Network (L3VPN) architecture, read `mpls-reading-l3vpn-architecture`. Everything you need for this lab is taught here.

### Why a BGP-free core works

The obvious version of the peer model would fail. If every backbone router had to know every customer's routes, the number of sites a provider could serve would be limited by what fits in a single router. So the design requires that the core routers need no customer routing information at all ([RFC 2547 §1.6](https://www.rfc-editor.org/rfc/rfc2547.html#section-1.6)).

This is the lesson's own analogy, not one from the RFCs. Think of a shipping carrier. The highway trucks (`p1`) read only the depot label on each box (`pe2`). They never read the street address inside. Only the edge depots (`pe1` and `pe2`) know which customers live behind them. The analogy stops at routing: the edge routers swap customer prefixes with each other, and the core routers never see them.

**What it costs.** The core now depends on labels completely. A packet for a customer address means nothing to a router that has no customer routes, so it must stay inside a label from one edge to the other. That is why each PE's loopback is advertised as a route of its own: every router on the way needs a label that means exactly that PE ([RFC 4364 §5](https://www.rfc-editor.org/rfc/rfc4364.html#section-5)). If the label path breaks, customer traffic stops, even while a plain ping between the loopbacks may still work.

```show
title: "The core reads the depot label, never the address inside"
text: Simulated, the goal of this series. Only the PEs know customer routes; p1 switches on one transport label.
simulate:
  - caption: ce1 hands pe1 a packet for 192.168.2.10. pe1 knows the customer route (learned from pe2 over BGP) and that it lives behind pe2, 10.255.0.3.
    send:
      - {path: [h1, ce1, pe1], label: "IPv4", color: "#e8590c", pdu: {proto: IPv4, source address: 192.168.1.10, destination: 192.168.2.10}}
  - caption: pe1 pushes two labels, the VPN label pe2 chose and the LDP label towards pe2. p1 has no BGP and no customer routes; it switches on the outer label alone.
    send:
      - {from: pe1, to: p1, label: "[LDP|VPN] IPv4", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: "LDP, to 10.255.0.3", inner label: "VPN, pe2's", destination: 192.168.2.10}, tag: [outer label, inner label]}
  - caption: p1 is the penultimate hop to pe2 and pops the outer label. pe2 uses the VPN label to pick the customer's table and delivers the packet towards ce2.
    send:
      - {from: p1, to: pe2, label: "[VPN] IPv4", color: "#e8590c"}
      - {path: [pe2, ce2, h2], label: "IPv4", color: "#e8590c"}
```

### MP-BGP VPNv4 (AFI 1 / SAFI 128)

The two PEs swap customer routes over one BGP session between their `/32` loopbacks (`10.255.0.1 ↔ 10.255.0.3`). Both PEs are in AS 65000, so it is an internal BGP (iBGP) session. It is multi-hop, because `p1` sits between them.

Plain BGP carries only IPv4 routes. **MP-BGP** (RFC 4760) lets one session carry other kinds of routes, each tagged with two numbers:

| Number | Value here | Meaning |
|---|---|---|
| Address Family Identifier (AFI) | 1 | Internet Protocol version 4 (IPv4) |
| Subsequent Address Family Identifier (SAFI) | 128 | MPLS-labeled VPN routes |

AFI 1 / SAFI 128 together is called **VPNv4**.

```mermaid
flowchart LR
  pe1["pe1 (PE)<br/>MP-BGP VPNv4"] <-->|"LDP LSP (outer label)"| p1["p1 (Core LSR)<br/>No BGP · 3 loopbacks"]
  p1 <-->|"LDP LSP"| pe2["pe2 (PE)<br/>MP-BGP VPNv4"]
```

Why a separate family, and not just more IPv4 routes? BGP compares routes to the same prefix and may keep only the best one. Two customers with the same private subnet must never be compared like that. VPN routes are a family of their own, so BGP never weighs them against ordinary IPv4 routes. Inside that family, an extra field you meet two labs from now keeps the customers apart ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)).

BGP could grow this way because only a few pieces of BGP-4 were specific to IPv4. The extension put the new information into optional attributes. A router that doesn't understand them ignores them, so nobody had to upgrade a whole network at once ([RFC 2283 §3](https://www.rfc-editor.org/rfc/rfc2283.html#section-3)).

Later, `pe1` will learn VPNv4 routes whose BGP next hop is `10.255.0.3`. To reach that next hop it uses the LDP transport Label Switched Path (LSP) through `p1`. The setting `no bgp default ipv4-unicast` makes this PE-to-PE session carry **only** `ipv4 vpn`, not plain IPv4 unicast.

### How the session comes up, and what it negotiates

The session is ordinary BGP (RFC 4271) over Transmission Control Protocol (TCP) port 179, between loopbacks:

1. **TCP.** `pe1` connects from `10.255.0.1` (that's what `update-source lo` sets) to `10.255.0.3:179`. The loopbacks are reachable through IS-IS, and because LDP has a label for each `/32`, even these BGP packets cross `p1` labeled. `p1` sees only labels, not port 179.
2. **Open.** Each side sends an Open message. It carries its AS (`65000`), its BGP identifier (`router-id`), a hold time and a list of **capabilities**. The hold time is 180 s, the default in FRRouting (FRR), the routing software in this lab. One capability is **Multiprotocol Extensions** (code 1, RFC 4760 §8), 4 bytes long: AFI (2 bytes), a reserved byte, SAFI (1 byte). `address-family ipv4 vpn` plus `activate` makes FRR send `AFI 1 / SAFI 128`.
3. **Agreement.** An address family is usable only if *both* sides advertised it. `show bgp neighbors` reports that as `IPv4 VPN: advertised and received`. With `no bgp default ipv4-unicast`, neither side offers `AFI 1 / SAFI 1`. So plain IPv4 routes can never cross this session.
4. **Established.** After a KEEPALIVE each way, the session is `Established` and UPDATE messages can flow. No customer table exports routes yet, so there is nothing to send. (Those tables are Virtual Routing and Forwarding (VRF) instances, the topic of the next lab.)

Step 2's capability is small enough to read whole. It is one entry in the Open message's capability list, a code, a length and four bytes of value:

```figure
type: header
title: Multiprotocol Extensions capability in pe1's Open, offering VPNv4
note: "Layout from RFC 4760 §8 (capability) and RFC 5492 §4 (code and length)."
fields:
  - {name: Capability Code, short: Code, bits: 8, value: 1, about: "1 Multiprotocol Extensions"}
  - {name: Capability Length, short: Length, bits: 8, value: 4}
  - {name: AFI, bits: 16, value: "1 (IPv4)", highlight: true}
  - {name: Reserved, short: Res, bits: 8, value: 0}
  - {name: SAFI, bits: 8, value: "128 (MPLS-labeled VPN)", highlight: true}
```

A router that wants several address families sends one such capability per family (RFC 4760 §8). `pe1` sends exactly one, because `ipv4 vpn` is the only family it activated. Later, every VPNv4 route travels in an `MP_REACH_NLRI` attribute tagged with the same AFI 1 / SAFI 128.

The session itself is carried the way step 1 describes. Here is one of `pe1`'s BGP packets as `p1` sees it, and as it leaves `p1`:

```figure
type: stack
title: A BGP packet from pe1's loopback to pe2's, crossing p1
note: "Encapsulation from RFC 3032; p1 pops because it is the penultimate hop for 10.255.0.3/32."
layers:
  - {name: Ethernet, bytes: 14}
  - {name: MPLS label, bytes: 4}
  - {name: IPv4, bytes: 20}
  - {name: TCP, bytes: 20}
  - {name: BGP message, bytes: "19-4096"}
hops:
  - {at: "pe1 → p1", values: {MPLS label: "p1's LDP label for 10.255.0.3/32", IPv4: "10.255.0.1 → 10.255.0.3", TCP: "dst port 179"}}
  - {at: "p1 → pe2", values: {IPv4: "10.255.0.1 → 10.255.0.3", TCP: "dst port 179"}, drop: [MPLS label]}
```

`p1` forwards on the label alone: it looks up the top label in its LFIB and pops it, because it is the last hop before the far PE (penultimate hop popping). It never reads the TCP port, so it needs no BGP and no knowledge of the session it is carrying.

One iBGP rule matters as the network grows. A router doesn't pass a route learned from one iBGP peer on to another iBGP peer. This split-horizon rule prevents loops inside an AS. Two PEs can simply peer with each other. A network with many PEs needs a full mesh of sessions, or a route reflector that is allowed to pass routes on. The full mesh "clearly does not scale" ([RFC 1966 §1](https://www.rfc-editor.org/rfc/rfc1966.html#section-1)).

### Reading `show bgp ipv4 vpn summary`

Each row is one neighbor:

| Column | What it tells you |
|---|---|
| `V` | BGP version (4) |
| `AS` | the neighbor's AS |
| `MsgRcvd` / `MsgSent` | messages received and sent |
| `Up/Down` | how long the session has been in its current state |
| `State/PfxRcd` | a state name while the session is down; a number once it is `Established` |

The last column is the one to read. While the session is not up, it shows a state name: `Idle`, `Connect`, `Active`, `OpenSent` or `OpenConfirm`. A word like `Active` means the router is still trying to connect. Once the session is `Established`, it shows the **number of prefixes received** for this address family instead. Any number, even `0`, means the session is up.

```show
title: "A BGP session that the core carries but never sees"
text: Simulated, Task 1. The iBGP session between loopbacks crosses p1 inside LDP labels.
simulate:
  - caption: pe1 opens TCP port 179 to pe2's loopback 10.255.0.3. Its route to 10.255.0.3 is an LDP LSP, so even the BGP packets are labeled across p1.
    send:
      - {path: [pe1, p1, pe2], label: "[LDP] BGP OPEN", color: "#1c7ed6", pdu: {proto: BGP OPEN, source address: 10.255.0.1, destination: 10.255.0.3, AS: 65000, MP capability: "AFI 1 / SAFI 128 only"}, tag: [MP capability]}
  - caption: pe2 answers with its own OPEN, also offering only VPNv4, because `no bgp default ipv4-unicast` keeps plain IPv4 unicast out of the session.
    send:
      - {path: [pe2, p1, pe1], label: "[LDP] BGP OPEN", color: "#1c7ed6", pdu: {proto: BGP OPEN, source address: 10.255.0.3, destination: 10.255.0.1, AS: 65000, MP capability: "AFI 1 / SAFI 128 only"}, tag: [MP capability]}
  - caption: KEEPALIVEs confirm the session; it is Established for the VPNv4 family. p1 forwarded every packet on LDP labels (17 and 16 in this lab) without knowing BGP was involved.
    send:
      - {path: [pe1, p1, pe2], label: "KEEPALIVE", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, state: Established}}
```

<details class="deeper"><summary>Going deeper: FRR frr.conf stanza termination</summary>

In FRRouting (FRR) 10.4, `router isis core` accepts an `mpls ldp-sync` subcommand; omitting `exit` before a top-level `mpls ldp` stanza can make FRR interpret `mpls ldp` as `mpls ldp-sync` inside IS-IS. Always close FRR stanzas with explicit `exit`.

</details>

## Part 1 — BGP-free core and MP-BGP VPNv4 peering

Before you configure BGP, look at the starting state. Run `show mpls ldp ipv4 binding` on `pe1` and `show ip route` on `p1`. The first command lists `pe1`'s Label Information Base (LIB), every label LDP knows. LDP runs `label local allocate host-routes`, so the LIB lists exactly the three `/32` loopbacks.

```show
title: MP-BGP VPNv4 peering rides over the LDP loopback LSP
text: Step through the PE-to-PE session coming up after Task 1. Start the card to see the real packets on pe1–p1, carried inside LDP transport label 17. Label numbers are from one run of the lab; yours may differ.
live: {link: "pe1:eth1", filter: "mpls", label: "MPLS (BGP/VPNv4)", color: "#1c7ed6"}
simulate:
  - caption: pe1 opens iBGP to pe2's loopback 10.255.0.3 from its own loopback. Its OPEN offers the VPNv4 family, AFI 1 / SAFI 128. The packet rides the LDP LSP to 10.255.0.3, so p1 switches it on a label and never sees a BGP message.
    send:
      - {path: [pe1, p1, pe2], label: "BGP Open (AFI 1 / SAFI 128)", color: "#1c7ed6", pdu: {proto: BGP OPEN, Source IP: 10.255.0.1, My AS: 65000, MP capability: "AFI 1 / SAFI 128"}, tag: [MP capability]}
  - caption: pe2 answers with its own OPEN offering the same family, back across the LSP towards 10.255.0.1.
    send:
      - {path: [pe2, p1, pe1], label: "BGP Open (AFI 1 / SAFI 128)", color: "#1c7ed6", pdu: {proto: BGP OPEN, Source IP: 10.255.0.3, My AS: 65000, MP capability: "AFI 1 / SAFI 128"}, tag: [MP capability]}
  - caption: KEEPALIVEs confirm both OPENs and the session is Established. Customer routes will travel between the PEs only; p1 runs no BGP and never learns 192.168.1.0/24 or 192.168.2.0/24.
    send:
      - {path: [pe1, p1, pe2], label: "KEEPALIVE (Established)", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, state: Established}}
    ports: {p1:eth1: {text: no BGP, tone: muted}}
```

**Predict:** How many prefixes does `p1` hold in its LFIB with `label local allocate host-routes` enabled? And once the session is up, what will `State/PfxRcd` show for `10.255.0.3`, and why?

**Task 1.** Configure iBGP AS 65000 on `pe1` and `pe2` with loopback peerings (`update-source lo`), disable default IPv4 unicast, and activate `address-family ipv4 vpn`:

```on:pe1
configure terminal
router bgp 65000
 bgp router-id 10.255.0.1
 no bgp default ipv4-unicast
 neighbor 10.255.0.3 remote-as 65000
 neighbor 10.255.0.3 update-source lo
 address-family ipv4 vpn
  neighbor 10.255.0.3 activate
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     bgp router-id 10.255.0.1
     no bgp default ipv4-unicast
     neighbor 10.255.0.3 remote-as 65000
     neighbor 10.255.0.3 update-source Loopback0
     address-family vpnv4
      neighbor 10.255.0.3 activate
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
```

```on:pe2
configure terminal
router bgp 65000
 bgp router-id 10.255.0.3
 no bgp default ipv4-unicast
 neighbor 10.255.0.1 remote-as 65000
 neighbor 10.255.0.1 update-source lo
 address-family ipv4 vpn
  neighbor 10.255.0.1 activate
 exit-address-family
exit
end
```

Verify the MP-BGP VPNv4 session and negotiated capabilities on `pe1`, and confirm `p1` remains BGP-free:

```on:pe1
show bgp ipv4 vpn summary
show bgp neighbors 10.255.0.3
```

```vendors
ios-xe:
  cmd: show bgp vpnv4 unicast all summary
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: show router bgp summary family vpn-ipv4
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```on:p1
show ip route
```

What you should see:

- `show bgp ipv4 vpn summary`: `10.255.0.3` shows `State/PfxRcd` of `0`. The session is `Established`; no VPN prefixes are exported yet.
- `show bgp neighbors 10.255.0.3`: `IPv4 VPN: advertised and received`. `IPv4 Unicast` is not negotiated.
- `show ip route` on `p1`: no BGP routes and no `192.168.x.x` routes.

### What happened

`pe1` and `pe2` brought up a multi-hop iBGP session between their `/32` loopbacks. It crosses `p1` inside LDP transport labels `17` and `16`. Because you set `no bgp default ipv4-unicast`, the Multiprotocol Extensions capability in each Open offered only AFI 1 / SAFI 128 (`ipv4 vpn`, RFC 4760 §8). `p1` forwarded every packet on its outer label. It knows nothing about BGP or customer networks.

> **Think about it:** In a real service provider with 200 PE routers, why wouldn't you build a full mesh of VPNv4 iBGP sessions between every pair of PEs? When you add a VPNv4 **Route Reflector (RR)**, does the RR need to sit in the MPLS data path or run LDP?

```quiz
question: "Why can p1 forward VPN traffic without running BGP?"
choices:
  - text: "Because p1 learns customer routes from IS-IS"
    why: "Customer routes never enter IS-IS; they live in the PEs' VRFs and in VPNv4."
  - text: "Because packets cross p1 with an LDP label for pe2's loopback, which is all p1 has to read"
    correct: true
    why: "The ingress PE does the customer lookup and pushes labels; the core only switches the outer one."
  - text: "Because p1 copies the BGP table from pe1"
    why: "p1 has no BGP at all, which is the point of a BGP-free core."
```

```quiz
question: "What does `no bgp default ipv4-unicast` change on the pe1–pe2 session?"
choices:
  - text: "It stops the session from coming up"
    why: "The session comes up; it just carries a different family."
  - text: "The session negotiates only the families activated by hand, here VPNv4 (AFI 1 / SAFI 128)"
    correct: true
    why: "Without it, FRR would also activate plain IPv4 unicast for the neighbor by default."
  - text: "It makes the session eBGP"
    why: "Both PEs are in AS 65000, so it is iBGP either way."
```

## Summary

- In the peer model, each customer site talks only to its nearest provider router, and the provider's edge routers carry the customer's routes between them.
- The core router holds labels for the three loopbacks and nothing about customers. If it had to know every customer's routes, one router's capacity would limit the whole provider.
- The core therefore depends on labels completely. If the label path breaks, customer traffic stops, even while a ping between loopbacks may still work.
- Customer routes travel in an address family of their own, VPN-IPv4 (VPNv4), so BGP never weighs them against ordinary IPv4 routes.
- An address family is usable on a session only if both sides advertised it in their Open messages.
- In the summary output, a number in the last column means the session is up, even if it is 0. A word such as Active means it is not.
- You brought up an internal BGP session between the two PE loopbacks that carries only VPNv4, across a core router that runs no BGP and never saw a BGP message.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Peer model | The provider's routers exchange routes with each site, instead of the customer building circuits between sites | Why a BGP-free core works |
| Overlay model | A mesh of circuits or tunnels between customer sites | Why a BGP-free core works |
| BGP-free core | A backbone whose inner routers switch labels and hold no customer routes | Why a BGP-free core works |
| Multiprotocol BGP (MP-BGP) | BGP extended to carry kinds of routes other than plain IPv4 | MP-BGP VPNv4 (AFI 1 / SAFI 128) |
| Address Family Identifier (AFI) and Subsequent AFI (SAFI) | The two numbers that tag which kind of route a session or update carries | MP-BGP VPNv4 (AFI 1 / SAFI 128) |
| VPNv4 | The family AFI 1 with SAFI 128: MPLS-labeled VPN routes for IPv4 | MP-BGP VPNv4 (AFI 1 / SAFI 128) |
| Capability | An entry in the BGP Open message that offers a feature, such as one address family | How the session comes up, and what it negotiates |
| Split horizon (iBGP) | A route learned from one internal peer isn't passed on to another internal peer | How the session comes up, and what it negotiates |
| Route reflector | A router that is allowed to pass internal routes on, which avoids a full mesh | How the session comes up, and what it negotiates |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-bgp-free-core
```

## Security lens

- The PE-to-PE VPNv4 session carries every customer's routes in one TCP connection. Resetting or hijacking that iBGP session disrupts all tenants on both PEs at once.
- A BGP-free core shrinks the attack surface on P routers (`p1` does not even listen on TCP/179), but P routers still forward all tenants' traffic over shared links.
- Notice it: `show bgp ipv4 vpn summary` shows unexpected flaps or peer states, and `show bgp neighbors 10.255.0.3` reveals missing TCP authentication.
- Stop it: protect PE-to-PE iBGP sessions with TCP Message Digest 5 (MD5) or TCP Authentication Option (TCP-AO). RFC 4364 asks for MD5 on both BGP and LDP sessions ([RFC 4364 §13.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-13.2)); TCP-AO, from June 2010, is its replacement and can change keys without dropping the session ([RFC 5925 §1](https://www.rfc-editor.org/rfc/rfc5925.html#section-1)). Use edge Access Control Lists (ACLs) so customer traffic can't reach PE loopback `/32`s. Keep infrastructure loopbacks out of customer VRFs.

## Further consideration

1. **VPNv4 Route Reflectors and next-hop preservation:** When a VPNv4 Route Reflector reflects a prefix from `pe2` to `pe1`, why must it leave the BGP `NEXT_HOP` set to `pe2`'s loopback (`10.255.0.3`) instead of rewriting it to itself?
2. **Control-plane vs data-plane blast radius:** A BGP-free core keeps customer routes off `p1`, yet all customers share the same `pe1–p1` link and LDP transport labels. What happens if one customer saturates `pe1–p1`, and how does Quality of Service (QoS) protect other tenants?

## Reference

- [RFC 4760 §3](https://www.rfc-editor.org/rfc/rfc4760.html#section-3) and [§8](https://www.rfc-editor.org/rfc/rfc4760.html#section-8): Multiprotocol Extensions for BGP-4: `MP_REACH_NLRI`, the capability layout, one capability per AFI/SAFI, and both sides must advertise it
- [RFC 5492 §4](https://www.rfc-editor.org/rfc/rfc5492.html#section-4): capability code and length
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): the label stack entry between the Ethernet and IPv4 headers
- [RFC 4364 §2](https://www.rfc-editor.org/rfc/rfc4364.html#section-2): the peer model against the overlay model
- [RFC 4364 §3–§4](https://www.rfc-editor.org/rfc/rfc4364.html#section-3): BGP/MPLS IP Virtual Private Networks architecture and BGP-free core
- [RFC 4364 §4.1, §5, §13.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-5): VPN routes as their own address family; the PE host routes that the label path needs; protecting BGP and LDP sessions
- [RFC 2547 §1.6](https://www.rfc-editor.org/rfc/rfc2547.html#section-1.6): BGP/MPLS VPNs, Rosen and Rekhter, Cisco, March 1999: why core routers should hold no VPN routes
- [RFC 2283 §3](https://www.rfc-editor.org/rfc/rfc2283.html#section-3): Multiprotocol Extensions for BGP-4, February 1998: the IPv4-specific parts of BGP-4 and why the new attributes are optional
- [RFC 1966 §1](https://www.rfc-editor.org/rfc/rfc1966.html#section-1): BGP Route Reflection, June 1996
- [RFC 5925 §1](https://www.rfc-editor.org/rfc/rfc5925.html#section-1): The TCP Authentication Option, June 2010, obsoletes TCP MD5 (RFC 2385)
- [RFC 4271 §4.2, §8](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2): BGP OPEN message and the session state machine
- [FRR 10.4 BGP L3VPN documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): `address-family ipv4 vpn`
