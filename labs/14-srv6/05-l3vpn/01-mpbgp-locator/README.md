# MP-BGP over IPv6 and binding BGP to an SRv6 locator

## Scenario

Customer A connects two dual-stack sites (`h1` behind `ce1`, and `h2` behind `ce2`) across a service provider backbone (`pe1–p1–pe2`). The provider core runs Internet Protocol version 6 (IPv6)-only Intermediate System to Intermediate System (IS-IS) with Segment Routing over IPv6 (SRv6) locators — there is no Multiprotocol Label Switching (MPLS), no Internet Protocol version 4 (IPv4), and no Border Gateway Protocol (BGP) on `p1`. The edge sessions to `ce1` and `ce2` inside Virtual Routing and Forwarding (VRF) instance `cust-a` are already up; in this lab you bring up Multiprotocol BGP (MP-BGP) between `pe1` and `pe2` and bind BGP to Zebra's `MAIN` locator.

| Node | Role | Loopback | SRv6 locator |
|------|------|----------|--------------|
| `pe1` | Provider Edge 1 (Autonomous System 65000) | `2001:db8:ffff::1/128` | `fc00:0:1::/48` |
| `p1` | BGP-free core | `2001:db8:ffff::2/128` | `fc00:0:2::/48` |
| `pe2` | Provider Edge 2 (Autonomous System 65000) | `2001:db8:ffff::3/128` | `fc00:0:3::/48` |
| `ce1`, `ce2` | Customer Edge (Autonomous System 65101 / 65102) | `10.255.0.4`, `.5` | — |

## Concepts for this lab

For the full walkthrough of SRv6 Layer 3 Virtual Private Networks (L3VPNs), BGP Prefix Segment Identifier (SID) Attribute Type 40, Transposition, and decapsulation behaviors, read `srv6-reading-vpn-and-services`. Everything you need for this series' first step is taught here.

### Collapsing two MPLS labels into one IPv6 address

In a classic MPLS L3VPN, carrying a customer packet from `pe1` to `pe2` requires **two** 4-byte labels stacked in front of the customer packet: an outer transport label (learned from Label Distribution Protocol, LDP, or Segment Routing over MPLS, SR-MPLS) so core router `p1` can switch the packet to `pe2`, and an inner Virtual Private Network (VPN) label (learned from MP-BGP) so `pe2` knows which VRF table (`cust-a`) to consult after popping the outer label. Every core router must run an MPLS control plane and maintain a Label Forwarding Information Base (LFIB).

SRv6 collapses both jobs into **one 128-bit IPv6 destination address** (Request for Comments, RFC 9252 §1):

```mermaid
block-beta
  columns 3
  M1["MPLS L3VPN:"]:1 M2["Outer Label (p1 transport) + Inner Label (VRF)"]:1 M3["Customer IP packet"]:1
  S1["SRv6 L3VPN:"]:1 S2["Outer IPv6 dst = fc00:0:3:1:: (Locator + VRF Func)"]:1 S3["Customer IP packet"]:1
```

The top 48 bits (`fc00:0:3::/48`) are `pe2`'s **Locator**, which `p1` already routes using plain IPv6 Longest-Prefix Match (LPM) learned from IS-IS. The locator itself has two parts: a 32-bit **Block** (`fc00:0000`, shared by every router in the domain) and a 16-bit **Node** (`0003`, `pe2`). The configuration line `prefix fc00:0:3::/48 block-len 32 node-len 16 func-bits 16` on `pe2` sets exactly that split.

The next 16 bits (`:1::`, `:2::`, and so on) are `pe2`'s **Function**. A function value is only a local index: `pe2` binds it to a behavior (`End.DT4`, `End.DT6` or `End.DT46`) and a VRF table in its own forwarding table. Nobody else can work out the behavior by looking at the bits, so the behavior's number travels next to the SID in BGP (RFC 8986 §3.2). Core router `p1` never looks past the `/48` prefix, so it needs no MPLS, no IPv4 and no BGP: a BGP-free, IPv6-only core.

| Bits | Part | Example in `fc00:0:3:1::` | Who reads it |
|---|---|---|---|
| 0–31 | Block | `fc00:0000` | nobody separately: part of the locator route |
| 32–47 | Node | `0003` (`pe2`) | `p1`, by LPM on `fc00:0:3::/48` |
| 48–63 | Function | `0001` | `pe2` only, in its local SID table |
| 64–127 | unused | zeros | must be zero (RFC 8986 §3.1) |

### MP-BGP over IPv6 carrying VPNv4 and VPNv6

**The idea.** Plain BGP-4 carried only IPv4 unicast prefixes. Multiprotocol BGP (MP-BGP, RFC 4760) lets one session carry many kinds of routes, each kind called an **address family**. The Transmission Control Protocol (TCP) session on port 179 is only the pipe: the IP version of the pipe says nothing about what flows through it.

**How the two routers agree.** During the `OPEN` exchange, each router lists what it can carry as **capabilities** (RFC 5492). The Multiprotocol capability has Capability Code 1 and a 4-byte value: a 2-byte Address Family Identifier (AFI), a reserved byte and a 1-byte Subsequent Address Family Identifier (SAFI) (RFC 4760 §8). `pe1` and `pe2` each send two of them over one Internal BGP (iBGP) session between their IPv6 loopbacks (`2001:db8:ffff::1` ↔ `2001:db8:ffff::3`). A family is usable only if both sides listed it. `update-source lo` makes the session start from the loopback, which IS-IS keeps reachable over any surviving link.

| `vtysh` name | Common name | AFI / SAFI | Carries |
|---|---|---|---|
| `ipv4 vpn` | VPNv4 | 1 / 128 | Customer IPv4 prefixes with an RD (RFC 4364 §4.3.4) |
| `ipv6 vpn` | VPNv6 | 2 / 128 | Customer IPv6 prefixes with an RD (RFC 4659 §3.2) |

**How routes travel.** VPN routes don't fit in the classic fields of the BGP UPDATE message, so their Network Layer Reachability Information (NLRI) rides in two path attributes: `MP_REACH_NLRI` (type 14) to announce and `MP_UNREACH_NLRI` (type 15) to withdraw (RFC 4760 §3–§4). Each customer route is prefixed with an 8-byte **Route Distinguisher (RD)** so overlapping private addresses from different tenants stay unique inside BGP. One or more **Route Target (RT)** extended communities decide which VRFs import the route. The next lab sets both.

<details class="deeper"><summary>Going deeper: what a VPNv4 route looks like inside MP_REACH_NLRI</summary>

A VPN route is a normal prefix with two things glued in front of it. Reading one field by field:

| Field | Size | In the next lab's route `10.255.0.3:100:192.168.2.0/24` |
|---|---|---|
| Length (bits) | 1 byte | 24 label bits + 64 RD bits + 24 prefix bits = 112 |
| Label | 3 bytes | an MPLS label field; with SRv6 it carries part of the SID instead (next lab) |
| Route Distinguisher | 8 bytes | Type 1: 2-byte type, 4-byte IPv4 administrator `10.255.0.3`, 2-byte number `100` |
| Prefix | 0–4 bytes | `192.168.2` (only the bytes the prefix length needs) |

RFC 4364 §4.2 defines three RD types: Type 0 (2-byte AS number : 4-byte number), Type 1 (IPv4 address : 2-byte number) and Type 2 (4-byte AS number : 2-byte number). The RD has no routing meaning of its own: it only makes `192.168.2.0/24` from tenant A a different BGP route from `192.168.2.0/24` from tenant B.

The same attribute also carries the BGP next hop. RFC 9252 §5 says the egress PE sets it to one of its IPv6 addresses, and §5.1 points to RFC 8950 for carrying an IPv6 next hop with IPv4 VPN routes. In FRR that takes `neighbor … capability extended-nexthop` on the session. Without it, FRR advertises VPNv4 routes with the PE's IPv4 router ID (`10.255.0.3`) as the next hop. Nothing in this IPv6-only core routes that address, so the receiving PE marks the route invalid and never installs it, even though the packet itself would be sent to the SID: BGP still requires a resolvable next hop (RFC 4271 §9.1.2). With the capability, the VPNv4 next hop is `pe2`'s IPv6 loopback, which IS-IS carries. You can see the difference in `show bgp ipv4 vpn` once routes flow in the next lab.

</details>

On both `pe1` and `pe2`, the customer-facing interface (`eth2` toward `ce1` or `ce2`) lives inside Linux VRF `cust-a`. A Linux **VRF device** is a virtual interface bound to one routing table (`100` here). Any interface enslaved to it (`ip link set eth2 master cust-a` in this series' setup) has its packets looked up in table 100 instead of the main table, through an `l3mdev` policy rule the kernel adds at preference 1000. The main table holds the IS-IS core links and SRv6 locators; table 100 holds only Customer A.

Each VRF table starts with `unreachable default metric 4278198272`, the default route the kernel VRF documentation sets up for every VRF. Without it, a lookup that finds nothing in table 100 would move on to the next policy rule (`ip-rule(8)`) and end up in the main table; the unreachable route stops it inside the VRF. The documentation explains the huge metric: it lets any route from FRR override it, because FRR reads the top byte as administrative distance and the rest as metric, `[255/8192]`. Until MP-BGP exports VRF `cust-a` into VPNv4 and VPNv6 in the next lab, `ce1`'s routes stay confined to `pe1`'s table 100 and never cross the backbone.

Step through what VRF isolation means for `h1`'s traffic right now.

```show
title: VRF cust-a starts empty
text: Step through h1's ping arriving at pe1 inside VRF cust-a before any VPN routes exist.
simplifies: ce1's eBGP route exchange with pe1 is assumed up; only pe1's two tables are shown.
tables:
  "pe1 routing tables":
    columns: [table, has]
    rows:
      - ["main (default)", "IS-IS core links, fc00:0:3::/48"]
      - ["100 (cust-a)", "192.168.1.0/24 via ce1, unreachable default"]
simulate:
  - caption: h1's packet for 192.168.2.10 reaches pe1 on eth2, which belongs to VRF cust-a, so pe1 looks only in table 100.
    send: [{path: [h1, ce1, pe1], label: "IPv4 to 192.168.2.10", color: "#e8590c"}]
  - caption: Table 100 has no route for 192.168.2.0/24, only the unreachable default, so pe1 drops it. The core routes in main are invisible to the VRF.
    ports: {pe1:eth2: {text: VRF cust-a, tone: info}}
    send: [{path: [pe1, p1], label: "IPv4", color: "#e8590c", drop: "unreachable in table 100"}]
```

### Binding BGP to Zebra's `MAIN` locator

**Why a manager is needed.** Two daemons on `pe2` want SIDs from the same `/48`: `isisd` for its `End` and `End.X` SIDs, and `bgpd` for the VPN service SIDs it will create in the next lab. If each picked function values on its own, both could choose `fc00:0:3:1::` and the kernel could install only one behavior for it.

**How FRRouting (FRR) solves it.** The locator is defined once, in Zebra (`segment-routing` → `srv6` → `locators` → `locator MAIN`, already in this lab's start config). Zebra is FRR's central daemon that owns the kernel routing table. Configuring `segment-routing srv6` → `locator MAIN` inside `router bgp 65000` makes `bgpd` ask Zebra for the locator over the Zebra Application Programming Interface (ZAPI). Zebra hands out every SID itself, so `bgpd` and `isisd` can never collide. In FRR 10.4 neither daemon leases a block of its own: each receives the locator's prefix and lengths, then asks Zebra's SID manager for one SID at a time when it needs one (`bgp_zebra_request_srv6_sid()` in `bgpd/bgp_zebra.c`).

Binding the locator does not export any VRF routes and creates no SIDs yet; it only tells `bgpd` which pool to draw from in the next lab. FRR's documentation notes the locator name must exist in Zebra, but the two pieces can be configured in any order.

Step through BGP joining the locator that IS-IS already uses.

```show
title: bgpd joins locator MAIN
text: Step through pe2's locator pool as isisd and then bgpd take SIDs from it.
simplifies: Simplified to who uses the locator; Zebra allocates each SID on request.
tables:
  "pe2: locator MAIN (fc00:0:3::/48)":
    columns: [daemon, uses]
    rows:
      - [isisd, "End, End.X SIDs"]
simulate:
  - caption: Task 1 binds BGP to locator MAIN. bgpd asks Zebra for the locator over the Zebra API.
    tables: {"pe2: locator MAIN (fc00:0:3::/48)": {set: [[bgpd, "locator bound, no SIDs yet"]]}}
  - caption: No VRF exports routes yet, so bgpd allocates no service SIDs. The next lab's sid vpn export auto will ask Zebra for End.DT4 and End.DT6 SIDs from this locator.
```

### Reading the `show` output in this lab

In **`show bgp ipv4 vpn summary`** and **`show bgp ipv6 vpn summary`**, check the `State/PfxRcd` column. A number (such as `0`, because no VRF has exported routes yet) proves the IPv6 TCP session is `Established` and negotiated that VPN address family. A state name means it is not (RFC 4271 §8.2.2): `Idle` (refusing connections, no resources allocated), `Connect` (waiting for its own TCP connection to complete) or `Active` (listening for, and accepting, a TCP connection from the peer after an attempt failed).

**`show bgp segment-routing srv6`** prints four blocks in FRR 10.4:

| Line | Meaning after Task 1 |
|---|---|
| `locator_name: MAIN` | `bgpd` is bound to the locator; the indented lines below it show the prefix Zebra sent (`fc00:0:1::/48` on `pe1`) and its block, node, function and argument lengths |
| `locator_chunks:` | empty: FRR 10.4's `bgpd` no longer requests chunks, it asks Zebra for single SIDs |
| `functions:` | SIDs `bgpd` has allocated: none yet |
| `bgps:` | one entry per BGP instance (`default` and `cust-a`); the `tovpn_sid` lines print `(null)` until a VRF exports with a SID |

## Before you start

- `srv6-locators-sids-srh-forwarding`: SRv6 locators and SIDs.
- `mpls-l3vpn`: L3VPN concepts, Route Distinguishers, and Route Targets.

## Establishing MP-BGP and binding locator `MAIN`

In this lab `pe1` and `pe2` peer over their IPv6 loopbacks across BGP-free `p1`, and BGP takes its service SIDs from locator `MAIN`.

**Predict.** Even though `pe1` and `pe2` peer over **IPv6** loopbacks (`2001:db8:ffff::1` ↔ `2001:db8:ffff::3`), can that single TCP session carry **IPv4** VPN (`ipv4 vpn`) customer prefixes? Why?

Once you have your answer, watch the iBGP `OPEN` and `KEEPALIVE` exchange cross BGP-free `p1` over the IPv6 loopbacks before applying Task 1.

```show
title: MP-BGP VPNv4 and VPNv6 session over IPv6 loopbacks
text: Step through pe1 and pe2 establishing iBGP over IPv6 loopbacks across BGP-free p1. After Task 1, Live shows BGP KEEPALIVEs on pe1–p1.
live: {link: "pe1:eth1", filter: "tcp port 179", match: "KEEPALIVE", label: "BGP KEEPALIVE", color: "#1c7ed6"}
simulate:
  - caption: "pe1 opens a TCP session on port 179 with source address 2001:db8:ffff::1, its loopback, and sends an OPEN listing two Multiprotocol capabilities, VPNv4 and VPNv6. p1 just routes the IPv6 packet; it runs no BGP."
    send:
      - {path: [pe1, p1, pe2], label: "BGP OPEN (VPNv4 + VPNv6)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65000", Source: "2001:db8:ffff::1", Destination: "2001:db8:ffff::3", MP cap 1: "AFI 1 / SAFI 128 (VPNv4)", MP cap 2: "AFI 2 / SAFI 128 (VPNv6)"}, tag: [MP cap 1, MP cap 2]}
  - caption: "pe2 answers with its own OPEN, listing the same two families. The address family a session carries is set by these capabilities, not by the IP version of the TCP session underneath."
    send:
      - {path: [pe2, p1, pe1], label: "BGP OPEN (VPNv4 + VPNv6)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65000", Source: "2001:db8:ffff::3", Destination: "2001:db8:ffff::1", MP cap 1: "AFI 1 / SAFI 128 (VPNv4)", MP cap 2: "AFI 2 / SAFI 128 (VPNv6)"}, tag: [MP cap 1, MP cap 2]}
  - caption: "A KEEPALIVE confirms the OPEN and the session is Established, ready to carry both VPN families."
    send:
      - {path: [pe1, p1, pe2], label: "KEEPALIVE (Established)", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Source: "2001:db8:ffff::1", Destination: "2001:db8:ffff::3"}}
```

**Task 1.** On `pe1` and `pe2`, establish the iBGP session between `2001:db8:ffff::1` and `2001:db8:ffff::3` (using `update-source lo` and `capability extended-nexthop`), activate both `ipv4 vpn` and `ipv6 vpn`, and bind BGP SRv6 to locator `MAIN`.

```on:pe1
configure terminal
router bgp 65000
 neighbor 2001:db8:ffff::3 remote-as 65000
 neighbor 2001:db8:ffff::3 update-source lo
 neighbor 2001:db8:ffff::3 capability extended-nexthop
 !
 address-family ipv4 vpn
  neighbor 2001:db8:ffff::3 activate
 exit-address-family
 !
 address-family ipv6 vpn
  neighbor 2001:db8:ffff::3 activate
 exit-address-family
 !
 segment-routing srv6
  locator MAIN
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    router bgp 65000
     address-family vpnv4 unicast
      segment-routing srv6
       locator MAIN
     address-family vpnv6 unicast
      segment-routing srv6
       locator MAIN
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
```

```on:pe2
configure terminal
router bgp 65000
 neighbor 2001:db8:ffff::1 remote-as 65000
 neighbor 2001:db8:ffff::1 update-source lo
 neighbor 2001:db8:ffff::1 capability extended-nexthop
 !
 address-family ipv4 vpn
  neighbor 2001:db8:ffff::1 activate
 exit-address-family
 !
 address-family ipv6 vpn
  neighbor 2001:db8:ffff::1 activate
 exit-address-family
 !
 segment-routing srv6
  locator MAIN
 exit
exit
end
```

Verify the MP-BGP session and BGP's SRv6 locator binding on `pe1`:

```on:pe1
show bgp ipv4 vpn summary
show bgp ipv6 vpn summary
show bgp segment-routing srv6
```

### What happened

MP-BGP decoupled the TCP transport address family (IPv6) from the NLRI carried inside BGP `MP_REACH_NLRI` updates (RFC 4760). One IPv6 TCP session now carries both `VPNv4` and `VPNv6` routes across BGP-free `p1`, and `show bgp segment-routing srv6` confirms BGP is bound to Zebra's `MAIN` locator (`fc00:0:1::/48` on `pe1`, `fc00:0:3::/48` on `pe2`). No customer routes cross yet because VRF `cust-a` has not been exported into VPNv4/VPNv6.

Step through the session you just brought up, with the capabilities that made it carry both VPN families.

```show
title: One IPv6 TCP session, two VPN address families
text: Step through pe1 and pe2 exchanging OPENs over their IPv6 loopbacks across BGP-free p1.
simplifies: The TCP handshake and KEEPALIVE timers are not shown.
simulate:
  - caption: pe1 opens TCP port 179 to 2001:db8:ffff::3 and sends OPEN with two Multiprotocol capabilities.
    send:
      - path: [pe1, p1, pe2]
        label: OPEN
        color: "#1c7ed6"
        pdu: {proto: BGP OPEN, My AS: 65000, Source: "2001:db8:ffff::1", MP cap 1: "AFI 1 / SAFI 128 (VPNv4)", MP cap 2: "AFI 2 / SAFI 128 (VPNv6)"}
        tag: [MP cap 1, MP cap 2]
  - caption: pe2 answers with the same two capabilities. Both families are negotiated on one session; the transport being IPv6 doesn't matter.
    send:
      - path: [pe2, p1, pe1]
        label: OPEN
        color: "#1c7ed6"
        pdu: {proto: BGP OPEN, My AS: 65000, Source: "2001:db8:ffff::3", MP cap 1: "AFI 1 / SAFI 128 (VPNv4)", MP cap 2: "AFI 2 / SAFI 128 (VPNv6)"}
        tag: [MP cap 1, MP cap 2]
  - caption: KEEPALIVEs confirm the session is Established. p1 forwarded every packet by plain IPv6 and runs no BGP.
    send:
      - {path: [pe1, p1, pe2], label: KEEPALIVE, color: "#1c7ed6"}
      - {path: [pe2, p1, pe1], label: KEEPALIVE, color: "#1c7ed6"}
```

<details class="deeper"><summary>Going deeper: what the ingress PE checks before it uses a VPN route</summary>

Once routes flow, a received VPN route is only usable if the packet can actually reach the SID it names. RFC 9252 §5 makes this a rule: the ingress PE MUST check that the SRv6 service SID resolves (some route in its table covers it) before the route can win the best-path selection. On `pe1`, the covering route for any `pe2` SID is the IS-IS route `fc00:0:3::/48`.

FRR tracks this in its next-hop cache. FRR's documentation shows `show bgp nexthop detail` listing a SID (such as `2001:db8:2:2::`) as `valid` with the interface and the VPN paths that depend on it. If the locator route disappears, for example because IS-IS on `pe2` stops advertising it, the SID becomes invalid and the VPN routes that use it are not installed. That is the SRv6 version of the MPLS rule that a VPN route needs a labelled path to its next hop.

**Scale.** This lab uses a direct iBGP session because there are only two PEs. iBGP doesn't pass routes learned from one iBGP peer to another, so *n* PEs need *n*(*n*−1)/2 sessions. Production networks use route reflectors instead (RFC 4456), which RFC 9252 §5 names as part of the standard propagation. The SRv6 parts of the route pass through a reflector unchanged as long as the next hop is unchanged (RFC 9252 §2).

</details>

```quiz
question: "Can the IPv6 iBGP session between 2001:db8:ffff::1 and ::3 carry IPv4 VPN routes?"
choices:
  - text: "Yes: MP-BGP negotiates address families in OPEN, independent of the transport's IP version"
    correct: true
    why: "VPNv4 (AFI 1 / SAFI 128) is just another capability on the session; the NLRI travels inside MP_REACH_NLRI."
  - text: "No: IPv4 routes need an IPv4 session"
    why: "That was true before MP-BGP; RFC 4760 decouples the session from what it carries."
  - text: "Only if p1 runs BGP too"
    why: "p1 just forwards the TCP packets; it takes no part in BGP."
```

```quiz
question: "`show bgp ipv4 vpn summary` shows `0` under State/PfxRcd. What does that tell you?"
choices:
  - text: "The session is Established with VPNv4 negotiated, but no routes have been exported yet"
    correct: true
    why: "A number means the family is up; Idle, Connect or Active would mean the session isn't."
  - text: "The session failed"
    why: "A failed session shows a state name, not a number."
  - text: "VPNv4 isn't negotiated"
    why: "A family that wasn't negotiated wouldn't show a received count at all."
```

```quiz
question: "Why does h1 still fail to reach h2 after Task 1?"
choices:
  - text: "VRF cust-a hasn't exported or imported any routes, so pe1's table 100 has no route for 192.168.2.0/24"
    correct: true
    why: "The session and the locator binding are plumbing; routes and service SIDs come in the next lab."
  - text: "p1 has no route to pe2's locator"
    why: "IS-IS already installed fc00:0:3::/48 on p1."
  - text: "The BGP session isn't up"
    why: "It is Established; it just carries no VPN routes yet."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-l3vpn-mpbgp-locator
```

## Security lens

- An unauthenticated iBGP session between `pe1` and `pe2` lets an on-path attacker reset the session or inject forged VPN routes pointing to an attacker-controlled SRv6 SID.
- Notice it: `show bgp ipv4 vpn summary` shows unexpected session resets (`PfxRcd` drops) or unknown next-hop/SID prefixes in `show bgp ipv4 vpn`.
- Stop it: protect the iBGP session with TCP Authentication Option (TCP-AO) or Message Digest 5 (MD5) passwords, enable Generalized Time to Live (TTL) Security Mechanism (GTSM) where applicable, and filter TCP port 179 to loopback prefixes only.

## Further consideration

1. MPLS L3VPN adds 8 bytes of overhead (two 4-byte labels), whereas SRv6 L3VPN adds at least 40 bytes (an outer IPv6 header), and 64 if the headend also writes a one-SID Segment Routing Header (SRH), before any Traffic Engineering (TE) segments. What operational simplifications motivate carriers to choose SRv6 despite that tax?
2. Because `p1` runs no BGP and has no customer routes, how does `p1` know where to forward packets carrying `pe2`'s future service SIDs?

## Reference

- [RFC 4271 §8.2.2](https://www.rfc-editor.org/rfc/rfc4271#section-8.2.2): BGP finite state machine (`Idle`, `Connect`, `Active`)
- [RFC 4364 §4.2, §4.3.4](https://www.rfc-editor.org/rfc/rfc4364#section-4.2): Route Distinguisher types and VPN-IPv4 NLRI (AFI 1 / SAFI 128)
- [RFC 4456 §1](https://www.rfc-editor.org/rfc/rfc4456#section-1): the iBGP full-mesh rule and route reflection
- [RFC 4659 §3.2](https://www.rfc-editor.org/rfc/rfc4659#section-3.2): VPN-IPv6 (AFI 2 / SAFI 128)
- [RFC 4760 §3, §4, §8](https://www.rfc-editor.org/rfc/rfc4760#section-8): Multiprotocol Extensions for BGP-4: `MP_REACH_NLRI` (14), `MP_UNREACH_NLRI` (15), Capability Code 1
- [RFC 5492](https://www.rfc-editor.org/rfc/rfc5492): Capabilities Advertisement with BGP-4
- [RFC 8277 §2.2](https://www.rfc-editor.org/rfc/rfc8277#section-2.2): labeled NLRI encoding (Length counts label bits plus prefix bits)
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950): Advertising IPv4 Network Layer Reachability Information (NLRI) with an IPv6 Next Hop
- [RFC 8986 §3.1, §3.2](https://www.rfc-editor.org/rfc/rfc8986#section-3.1): SID format (locator, function, argument) and why behaviors are advertised with the SID
- [RFC 9252 §1, §2, §5, §5.1](https://www.rfc-editor.org/rfc/rfc9252#section-5): BGP Overlay Services over SRv6: next hop, SID resolvability check, IPv4 VPN over an SRv6 core
- [FRRouting 10.4 BGP SRv6 L3VPN Documentation](https://docs.frrouting.org/en/latest/bgp.html#srv6-l3vpn): `segment-routing srv6`, `locator`, `show bgp nexthop detail`
- [FRR 10.4 source, `bgpd/bgp_vty.c`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): the `show bgp segment-routing srv6` output lines (`locator_name`, `locator_chunks`, `functions`, `bgps`)
- [FRR 10.4 source, `bgpd/bgp_zebra.c`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_zebra.c): `bgpd` requests the locator, then single SIDs from Zebra's SID manager (`bgp_zebra_srv6_manager_get_locator()`, `bgp_zebra_request_srv6_sid()`)
- [FRR 10.4 source, `lib/prefix.c`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/prefix.c): `%pI6` prints `(null)` for an unset SID
- [Linux kernel VRF documentation](https://docs.kernel.org/networking/vrf.html): VRF devices, the `l3mdev` rule at preference 1000, and the `unreachable default metric 4278198272` route
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): a rule whose lookup returns nothing lets the next rule run
