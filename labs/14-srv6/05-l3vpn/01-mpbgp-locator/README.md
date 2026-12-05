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

The top 48 bits (`fc00:0:3::/48`) are `pe2`'s **Locator**, which `p1` already routes using plain IPv6 Longest-Prefix Match (LPM) learned from IS-IS. The next 16 bits (`:1::`, `:2::`, and so on) are `pe2`'s **Function**, which tells `pe2` both which VRF table to search and which decapsulation behavior (`End.DT4`, `End.DT6`, or `End.DT46`) to run. Core router `p1` never looks past the `/48` prefix, so it needs zero MPLS, zero IPv4, and zero BGP — a true BGP-free, IPv6-only core.

### MP-BGP over IPv6 carrying VPNv4 and VPNv6

Multi-Protocol BGP (MP-BGP, RFC 4760) decouples the Transmission Control Protocol (TCP) port 179 transport session from the Network Layer Reachability Information (NLRI) carried inside `MP_REACH_NLRI` and `MP_UNREACH_NLRI` updates. During the BGP `OPEN` handshake, `pe1` and `pe2` advertise Multiprotocol Extensions Capabilities (Capability Code 1, RFC 4760 §8) over a single Internal BGP (iBGP) session between their IPv6 loopbacks (`2001:db8:ffff::1` ↔ `2001:db8:ffff::3`). Using `update-source lo` keeps the session pinned to IS-IS-reachable loopbacks rather than a single physical interface.

Over that one IPv6 TCP session, `pe1` and `pe2` activate two VPN address families: **`ipv4 vpn`** (`VPNv4`, Address Family Identifier 1 / Subsequent Address Family Identifier 128) for IPv4 customer prefixes, and **`ipv6 vpn`** (`VPNv6`, AFI 2 / SAFI 128) for IPv6 customer prefixes. Each customer route is tagged with an 8-byte **Route Distinguisher (RD)** so overlapping RFC 1918 addresses from different tenants stay unique inside BGP, and one or more **Route Target (RT)** extended communities that control which VRFs import the route.

On both `pe1` and `pe2`, the customer-facing interface (`eth2` toward `ce1` or `ce2`) lives inside Linux VRF `cust-a` (routing table `100`), completely isolated from the `default` routing table that holds IS-IS core links and SRv6 locators. Until MP-BGP exports VRF `cust-a` into `VPNv4` and `VPNv6` in the next lab, `ce1`'s routes stay confined to `pe1`'s local VRF table and never cross the backbone.

### Binding BGP to Zebra's `MAIN` locator

Configuring `segment-routing srv6` → `locator MAIN` inside `router bgp 65000` connects BGP to FRRouting's (FRR's) central locator manager, Zebra. BGP requests a dedicated SID **chunk** out of `MAIN` (`fc00:0:1::/48` on `pe1`, `fc00:0:3::/48` on `pe2`) over the Zebra Application Programming Interface (ZAPI). Because Zebra tracks every chunk, BGP's future VPN service SIDs can never collide with IS-IS's `End` or `End.X` SIDs. Binding the locator does not yet export any VRF routes; it simply gives BGP an address pool to draw from in the next lab.

### Reading the `show` output in this lab

In **`show bgp ipv4 vpn summary`** and **`show bgp ipv6 vpn summary`**, check the rightmost `State/PfxRcd` column: a number (such as `0`, because no VRF has exported routes yet) proves the IPv6 TCP session is `Established` and negotiated that VPN address family, whereas `Idle`, `Connect`, or `Active` means the session is not up. In **`show bgp segment-routing srv6`**, confirm `Locator: MAIN` appears with the router's `/48` prefix and an allocated SID chunk from Zebra.

## Before you start

- `srv6-locators-sids-srh-forwarding`: SRv6 locators and SIDs.
- `mpls-l3vpn`: L3VPN concepts, Route Distinguishers, and Route Targets.

## Establishing MP-BGP and binding locator `MAIN`

Watch the iBGP `OPEN` and `KEEPALIVE` exchange cross BGP-free `p1` over the IPv6 loopbacks before applying Task 1:

```show
title: MP-BGP VPNv4 and VPNv6 session over IPv6 loopbacks
text: Simulate shows pe1 and pe2 establishing iBGP over IPv6 loopbacks across BGP-free p1. After Task 1, Live mode shows BGP KEEPALIVEs on pe1–p1.
live: {link: "pe1:eth1", filter: "tcp port 179", match: "KEEPALIVE", label: "BGP KEEPALIVE", color: "#1c7ed6"}
simulate:
  - {path: [pe1, p1, pe2], label: "BGP OPEN (VPNv4 + VPNv6)", at: 0, color: "#1c7ed6"}
  - {path: [pe2, p1, pe1], label: "BGP OPEN (VPNv4 + VPNv6)", at: 0.9, color: "#1c7ed6"}
  - {path: [pe1, p1, pe2], label: "KEEPALIVE (Established)", at: 1.8, color: "#2b8a3e"}
```

**Predict.** Even though `pe1` and `pe2` peer over **IPv6** loopbacks (`2001:db8:ffff::1` ↔ `2001:db8:ffff::3`), can that single TCP session carry **IPv4** VPN (`ipv4 vpn`) customer prefixes? Why?

**Task 1.** On `pe1` and `pe2`, establish the iBGP session between `2001:db8:ffff::1` and `2001:db8:ffff::3` (using `update-source lo`), activate both `ipv4 vpn` and `ipv6 vpn`, and bind BGP SRv6 to locator `MAIN`.

```on:pe1
configure terminal
router bgp 65000
 neighbor 2001:db8:ffff::3 remote-as 65000
 neighbor 2001:db8:ffff::3 update-source lo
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

MP-BGP decoupled the TCP transport address family (IPv6) from the NLRI carried inside BGP `MP_REACH_NLRI` updates (RFC 4760). One IPv6 TCP session now carries both `VPNv4` and `VPNv6` routes across BGP-free `p1`, and `show bgp segment-routing srv6` confirms BGP has leased a SID chunk from Zebra's `MAIN` locator (`fc00:0:1::/48` on `pe1`, `fc00:0:3::/48` on `pe2`). No customer routes cross yet because VRF `cust-a` has not been exported into VPNv4/VPNv6.

<details class="deeper"><summary>Going deeper: BGP next hop for VPNv4 over IPv6 iBGP on FRR 10.4</summary>

Over an IPv6 iBGP session, FRRouting (FRR) still sets VPNv4 routes' BGP next hop to `pe2`'s IPv4 router identifier (`10.255.0.3`, visible in `show bgp ipv4 vpn`). Nothing in the core routes `10.255.0.3`, and forwarding does not need it: the kernel route encapsulates straight to the SRv6 SID (`encap seg6`). RFC 8950 extended next hop carries an IPv6 next hop instead, which RFC 9252 §4 explicitly supports for IPv4 VPN services over SRv6.

</details>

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

1. MPLS L3VPN adds only 8 bytes of overhead (two 4-byte labels), whereas SRv6 L3VPN adds 40 bytes (an outer IPv6 header) before any Traffic Engineering (TE) segments. What operational simplifications motivate carriers to choose SRv6 despite that 32-byte tax?
2. Because `p1` runs no BGP and has no customer routes, how does `p1` know where to forward packets carrying `pe2`'s future service SIDs?

## Reference

- [RFC 4760](https://www.rfc-editor.org/rfc/rfc4760): Multiprotocol Extensions for BGP-4
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950): Advertising IPv4 Network Layer Reachability Information (NLRI) with an IPv6 Next Hop
- [RFC 9252 §1, §4](https://www.rfc-editor.org/rfc/rfc9252#section-1): BGP Overlay Services over SRv6
- [FRRouting 10.4 BGP SRv6 L3VPN Documentation](https://docs.frrouting.org/en/latest/bgp.html#srv6-l3vpn): `segment-routing srv6` and `locator`
