# Per-address-family service SIDs: End.DT4 and End.DT6

## Scenario

`pe1` and `pe2` now have an established Internet Protocol version 6 (IPv6) Multiprotocol Border Gateway Protocol (MP-BGP) VPNv4 and VPNv6 session across BGP-free `p1`, and BGP is bound to locator `MAIN`. Customer A's routes are still trapped inside each Provider Edge (PE) router's Virtual Routing and Forwarding (VRF) instance `cust-a`. In this lab you export `cust-a` into MP-BGP with per-address-family `End.DT4` and `End.DT6` Segment Routing over IPv6 (SRv6) service Segment Identifiers (SIDs).

| Node | Role | VRF `cust-a` prefixes | Route Distinguisher | Route Target |
|------|------|-----------------------|---------------------|--------------|
| `pe1` | Site 1 PE | `192.168.1.0/24`, `2001:db8:1::/64` | `10.255.0.1:100` | `65000:100` |
| `p1` | IPv6-only core | none (routes `fc00:0:1::/48`, `::3::/48`) | — | — |
| `pe2` | Site 2 PE | `192.168.2.0/24`, `2001:db8:2::/64` | `10.255.0.3:100` | `65000:100` |

## Concepts for this lab

The previous lab brought up IPv6 MP-BGP carrying `VPNv4` and `VPNv6` and bound BGP to Zebra's `MAIN` locator. This lab exports VRF `cust-a` with `End.DT4` and `End.DT6` service SIDs and watches `pe1` encapsulate customer traffic with zero Segment Routing Header (SRH); for the full BGP Prefix-SID and Transposition walkthrough, see `srv6-reading-vpn-and-services`.

### BGP Prefix-SID Attribute Type 40 and SRv6 L3 Service records (RFC 9252)

Each VRF still uses a **Route Distinguisher (RD)** (`10.255.0.3:100`) to keep overlapping customer prefixes unique in BGP and a **Route Target (RT)** extended community (`65000:100`) to decide which VRFs import which routes. What replaces the Multiprotocol Label Switching (MPLS) Virtual Private Network (VPN) label is **Request for Comments (RFC) 9252 §3**: when `pe2` exports `192.168.2.0/24` or `2001:db8:2::/64`, BGP attaches **Path Attribute Type 40 (BGP Prefix-SID, RFC 8669)**.

Inside Attribute Type 40 sits an **SRv6 L3 Service Type-Length-Value (TLV) record (Type 5)**, which carries two nested records: an **SRv6 SID Information Sub-TLV (Type 1)** containing the 128-bit service SID and its RFC 8986 endpoint behavior codepoint (`End.DT4` or `End.DT6`), and an **SRv6 SID Structure Sub-Sub-TLV (Type 1)** announcing the `32/16/16/0` bit split plus transposition offsets so `pe1` can reconstruct the full SID.

```mermaid
flowchart LR
  PE2["pe2 (VRF cust-a)<br/>Allocates End.DT4 / DT6"] -->|BGP UPDATE<br/>Attr 40 + RT 65000:100| PE1["pe1 (VRF cust-a)<br/>Imports route + seg6 encap"]
  PE1 -->|Outer IPv6 only<br/>NH=4 or 41| P1["p1 (IPv6 LPM)<br/>fc00:0:3::/48"]
  P1 --> PE2
```

```figure
type: header
title: SRv6 L3 Service TLV, Type 5 (RFC 9252 §2), inside the BGP Prefix-SID attribute (Type 40)
fields:
  - {name: Type, bits: 8, value: 5, highlight: true, about: "5 means SRv6 L3 Service"}
  - {name: Length, bits: 16, about: "Length of the rest of the TLV in bytes"}
  - {name: Reserved, bits: 8, about: "Sent as 0, ignored on receipt"}
  - {name: Sub-TLVs, bits: var, about: "One or more SRv6 SID Information sub-TLVs"}
```

### `End.DT4`, `End.DT6`, and reduced encapsulation

Under `address-family ipv4 unicast` in VRF `cust-a`, `sid vpn export auto` asks Zebra for an **`End.DT4`** (**Decapsulation and Specific IPv4 Table Lookup**, RFC 8986 §4.7) SID and programs `seg6local action End.DT4 vrftable 100` in Linux. Under `address-family ipv6 unicast`, the same command allocates a second SID with **`End.DT6`** (RFC 8986 §4.8) bound to `vrftable 100`. When an encapsulated packet arrives at either SID, `pe2` strips the outer IPv6 header and looks up the inner Internet Protocol version 4 (IPv4) or IPv6 destination strictly inside VRF `cust-a`'s routing table.

Because `pe1` encapsulates straight to `pe2`'s single service SID with no intermediate traffic-engineering waypoints, it uses **reduced encapsulation (`H.Encaps.Red`, RFC 8986 §5.2)** and inserts **no SRH at all**. On `pe1–p1–pe2`, each customer packet rides inside a bare 40-byte outer IPv6 header (`Next Header = 4` for IPv4 or `41` for IPv6, RFC 2473), saving 24 bytes per packet compared to full `H.Encaps`.

When `pe1` imports `192.168.2.0/24` into VRF `cust-a`, Zebra programs the route with `encap seg6 mode encap.red segs <pe2 End.DT4 SID>`. That lets `pe1` forward IPv4 customer traffic across an IPv6-only core without needing any IPv4 route to `pe2` in the underlay.

### Reading the `show` output in this lab

On `pe2`, **`show segment-routing srv6 sid`** lists both dynamically allocated service SIDs with `Daemon/Instance: bgp(0)` and `Context: VRF 'cust-a'`. On `pe1`, **`show bgp ipv4 vpn 192.168.2.0/24`** confirms `Extended Community: RT:65000:100` and `Remote SID: fc00:0:3:...` reconstructed from Attribute Type 40, while **`show ip route vrf cust-a 192.168.2.0/24`** shows `seg6 <pe2 End.DT4 SID>` attached to the imported route — proving the kernel will encapsulate IPv4 packets directly into IPv6.

## Before you start

- `srv6-l3vpn-mpbgp-locator`: IPv6 MP-BGP VPNv4/VPNv6 session up and BGP SRv6 bound to locator `MAIN`.

## Advertising `End.DT4` and `End.DT6` in BGP

<details class="deeper"><summary>Going deeper: RFC 9252 Transposition and Linux VRF rules</summary>

- **RFC 9252 §4.1 Transposition:** Instead of repeating a full 128-bit SID in the Prefix-SID attribute for every VRF, BGP can advertise the shared Locator prefix in the Prefix-SID attribute (function bits zeroed) and splice the 16-bit Function value into the existing VPNv4 Network Layer Reachability Information (NLRI) Label field. That packs routes from different VRFs into fewer UPDATE messages.
- **Linux `net.vrf.strict_mode=1`:** The Linux kernel refuses to install `End.DT4`, `End.DT6`, or `End.DT46` with `vrftable` unless `net.vrf.strict_mode=1` is set on the PE (pre-set in `series.yaml`).
- **Outer lookup rule on Linux 6.8:** When a customer packet arrives on a VRF port, Linux looks up the *outer* SRv6 destination in the VRF table, which only has an unreachable default. This series adds `ip -6 rule add pref 999 to fc00::/32 lookup main` ahead of the VRF rule (pref 1000) so the SID block always uses the main table.

</details>

```show
title: SRv6 L3VPN forwarding across BGP-free, MPLS-free p1
text: pe1 wraps Customer A IPv4 packets in a single 40-byte IPv6 header targeting pe2's End.DT4 SID. After Task 1, run Steady ping h1 → h2 IPv4 in Tests and click Live.
live: {link: "pe1:eth1", filter: "ip6 proto 4", label: "IPv4-in-IPv6 L3VPN", color: "#e8590c"}
simulate:
  - {from: h1, to: ce1, label: "IPv4 192.168.1.10 → .2.10", at: 0, color: "#1c7ed6"}
  - {from: ce1, to: pe1, label: "VRF cust-a", at: 0.6, color: "#1c7ed6"}
  - {from: pe1, to: p1, label: "Outer dst=pe2 End.DT4 (no SRH)", at: 1.2, color: "#e8590c"}
  - {from: p1, to: pe2, label: "IPv6 LPM fc00:0:3::/48", at: 1.8, color: "#e8590c"}
  - {from: pe2, to: ce2, label: "End.DT4 decap → VRF cust-a", at: 2.4, color: "#2b8a3e"}
  - {from: ce2, to: h2, label: "IPv4 delivered", at: 3.0, color: "#2b8a3e"}
```

**Predict.** After you configure `sid vpn export auto` under both `ipv4 unicast` and `ipv6 unicast` in VRF `cust-a`, how many BGP SRv6 SIDs will `pe2` allocate, and will `p1` need any BGP or MPLS configuration to forward Customer A's packets?

**Task 1.** Inside `router bgp 65000 vrf cust-a` on `pe1` and `pe2`, configure `rd vpn export`, `rt vpn both 65000:100`, `export vpn`, `import vpn`, and per-address-family `sid vpn export auto` for both IPv4 and IPv6 unicast.

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  rd vpn export 10.255.0.1:100
  rt vpn both 65000:100
  export vpn
  import vpn
  sid vpn export auto
 exit-address-family
 !
 address-family ipv6 unicast
  rd vpn export 10.255.0.1:100
  rt vpn both 65000:100
  export vpn
  import vpn
  sid vpn export auto
 exit-address-family
exit
end
```

```vendors
ios-xr:
  cmd: |
    router bgp 65000
     vrf cust-a
      rd 10.255.0.1:100
      address-family ipv4 unicast
       segment-routing srv6 alloc mode per-vrf
      address-family ipv6 unicast
       segment-routing srv6 alloc mode per-vrf
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
```

```on:pe2
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  rd vpn export 10.255.0.3:100
  rt vpn both 65000:100
  export vpn
  import vpn
  sid vpn export auto
 exit-address-family
 !
 address-family ipv6 unicast
  rd vpn export 10.255.0.3:100
  rt vpn both 65000:100
  export vpn
  import vpn
  sid vpn export auto
 exit-address-family
exit
end
```

Inspect the allocated `End.DT4` and `End.DT6` SIDs on `pe2`, the BGP VPN routes on `pe1`, and test both IPv4 and IPv6 from `h1`:

```on:pe2
show segment-routing srv6 sid
```

```on:pe1
show bgp ipv4 vpn 192.168.2.0/24
show bgp ipv6 vpn 2001:db8:2::/64
show ip route vrf cust-a 192.168.2.0/24
```

```bash on:h1
ping -c3 -W1 192.168.2.10
ping -6 -c3 -W1 2001:db8:2::10
```

### What happened

BGP dynamically allocated **two** distinct service SIDs for VRF `cust-a` on `pe2` — one `End.DT4` for IPv4 and one `End.DT6` for IPv6 — and programmed both into Linux as `seg6local` entries bound to `vrftable 100`. `pe1` imported both routes with `pe2`'s SIDs attached (`seg6` in `show ip route vrf cust-a`), and `p1` forwarded both IPv4 and IPv6 customer traffic solely by matching `fc00:0:3::/48` in its plain IPv6 Forwarding Information Base (FIB).

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-l3vpn-end-dt4-dt6
```

## Security lens

- A misconfigured Route Target (`rt vpn both`) leaks routes between customer VRFs, and an exposed `End.DT4`/`End.DT6` SID lets an external attacker inject packets straight into VRF `cust-a`.
- Notice it: `show bgp ipv4 vpn` shows unexpected prefixes or Route Targets, and `ip -6 route show | grep seg6local` reveals every VRF decapsulation SID on a PE.
- Stop it: enforce strict Route Target import/export policies per VRF, filter `fc00:0::/32` on all customer-facing PE interfaces, and keep `net.vrf.strict_mode=1` enabled so two VRFs can never share one kernel table.

## Further consideration

1. In this lab, `pe1` sent a bare outer IPv6 header (no SRH) straight to `pe2`'s `End.DT4` SID along the shortest path. What changes on the wire and in BGP (Color Extended Community, RFC 9012) if Customer A demands a low-latency path through specific transit SIDs?
2. How does RFC 9252 Transposition prevent BGP UPDATE explosion when hundreds of VRFs share one PE?

## Reference

- [RFC 2473](https://www.rfc-editor.org/rfc/rfc2473): generic packet tunneling in IPv6 (`Next Header = 4` / `41`)
- [RFC 8669](https://www.rfc-editor.org/rfc/rfc8669): Segment Routing Prefix Segment Identifier Extensions for BGP (Path Attribute Type 40)
- [RFC 8986 §4.7–§4.8, §5.2](https://www.rfc-editor.org/rfc/rfc8986#section-4.7): `End.DT4`, `End.DT6`, and `H.Encaps.Red`
- [RFC 9252 §3–§4](https://www.rfc-editor.org/rfc/rfc9252#section-3): BGP Prefix-SID attribute Type 40, SRv6 L3 Service TLV Type 5, and Transposition
- [FRRouting 10.4 BGP SRv6 L3VPN Documentation](https://docs.frrouting.org/en/latest/bgp.html#srv6-l3vpn): `sid vpn export auto`
