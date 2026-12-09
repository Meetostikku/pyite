# Per-address-family service SIDs: End.DT4 and End.DT6

## Scenario

`pe1` and `pe2` now have an established Internet Protocol version 6 (IPv6) Multiprotocol Border Gateway Protocol (MP-BGP) VPNv4 and VPNv6 session across BGP-free `p1`, and BGP is bound to locator `MAIN`. Customer A's routes are still trapped inside each Provider Edge (PE) router's Virtual Routing and Forwarding (VRF) instance `cust-a`. In this lab you export `cust-a` into MP-BGP with per-address-family `End.DT4` and `End.DT6` Segment Routing over IPv6 (SRv6) service Segment Identifiers (SIDs).

| Node | Role | VRF `cust-a` prefixes | Route Distinguisher | Route Target |
|------|------|-----------------------|---------------------|--------------|
| `pe1` | Site 1 PE | `192.168.1.0/24`, `2001:db8:1::/64` | `10.255.0.1:100` | `65000:100` |
| `p1` | IPv6-only core | none (routes `fc00:0:1::/48`, `::3::/48`) | — | — |
| `pe2` | Site 2 PE | `192.168.2.0/24`, `2001:db8:2::/64` | `10.255.0.3:100` | `65000:100` |

## Concepts for this lab

The previous lab brought up IPv6 MP-BGP carrying `VPNv4` and `VPNv6` and bound BGP to Zebra's `MAIN` locator. This lab exports VRF `cust-a` with `End.DT4` (Endpoint with Decapsulation and Specific IPv4 Table Lookup) and `End.DT6` (the IPv6 equivalent) service SIDs and follows `pe1` encapsulating customer traffic toward them. For more on the BGP Prefix-SID attribute, see `srv6-reading-vpn-and-services`.

### What replaces the MPLS VPN label

**The problem.** When `pe2` advertises `192.168.2.0/24`, it has to tell `pe1` two things: "send it to me" and "when it arrives, look it up in Customer A's table". In a Multiprotocol Label Switching (MPLS) Virtual Private Network (VPN), the second part is the VPN label. In SRv6 both parts are one IPv6 address, the **service SID**, so BGP needs somewhere to carry a 128-bit address with each route.

**The parts that stay the same.** Each VRF still uses a **Route Distinguisher (RD)** (`10.255.0.3:100` on `pe2`) to keep overlapping customer prefixes unique in BGP. A **Route Target (RT)** extended community (`65000:100`) still decides which VRFs import which routes: `rt vpn both 65000:100` tags exported routes with it and imports any route that carries it (Request for Comments (RFC) 4364 §4.3.5).

**The new part.** RFC 9252 §2 carries the SID in the **BGP Prefix-SID attribute**, path attribute type 40 (first defined for SR-MPLS in RFC 8669). Inside it sit three nested records, each a Type-Length-Value (TLV) structure:

| Record | Type | What it carries for `192.168.2.0/24` |
|---|---|---|
| SRv6 L3 Service TLV | 5 | "this route is reachable over SRv6"; holds the record below |
| SRv6 SID Information Sub-TLV | 1 | a 16-byte SID value, 1 byte of flags (none defined), a 2-byte **endpoint behavior** codepoint: 19 for `End.DT4`, 18 for `End.DT6` |
| SRv6 SID Structure Sub-Sub-TLV | 1 | six 1-byte lengths: block 32, node 16, function 16, argument 0, transposition length and offset |

The behavior codepoint is there because a function value means nothing outside `pe2` (RFC 8986 §3.2). RFC 9252 §5 also makes the received SID a hard condition: `pe1` must check that the SID is reachable through its routing table before the route can be used.

```mermaid
flowchart LR
  PE2["pe2 (VRF cust-a)<br/>Allocates End.DT4 / DT6"] -->|BGP UPDATE<br/>Attr 40 + RT 65000:100| PE1["pe1 (VRF cust-a)<br/>Imports route + seg6 encap"]
  PE1 -->|Outer IPv6 + 1-SID SRH<br/>dst = pe2 service SID| P1["p1 (IPv6 LPM)<br/>fc00:0:3::/48"]
  P1 --> PE2
```

```figure
type: header
title: SRv6 L3 Service TLV, Type 5, inside the BGP Prefix-SID attribute (Type 40)
note: "Layout from RFC 9252 §2."
fields:
  - {name: Type, bits: 8, value: 5, highlight: true, about: "5 means SRv6 L3 Service"}
  - {name: Length, bits: 16, about: "Length of the rest of the TLV in bytes"}
  - {name: Reserved, bits: 8, about: "Sent as 0, ignored on receipt"}
  - {name: Sub-TLVs, bits: var, about: "One or more SRv6 SID Information sub-TLVs"}
```

<details class="deeper"><summary>Going deeper: transposition, or how FRR splits the SID across two fields</summary>

Per-VRF SIDs are shared by every prefix in the VRF, but BGP packs routes into one UPDATE message only when their attributes are identical. If the full SID sat in the attribute, routes from different VRFs could never share an UPDATE. RFC 9252 §4 therefore allows the **transposition scheme**: the attribute carries only the common part of the SID (the locator, with the function bits set to zero), and the variable part travels in the 3-byte label field that every VPN route already has.

The SID Structure Sub-Sub-TLV says where to put the bits back. FRR 10.4 always transposes the whole function when it exports a VRF: transposition offset = block + node length (32 + 16 = 48), transposition length = function length (16). RFC 9252 §5.1 caps the length at 20 bits, the size of an MPLS label value.

On `pe1` you see both halves in `show bgp ipv4 vpn 192.168.2.0/24`. `Remote SID:` prints the value from the attribute, so with transposition it shows `pe2`'s locator part, and `Remote label:` prints the label field. FRR writes the 16 function bits into the top of the 20-bit label value (the function shifted left by 4 bits) and rebuilds the full SID only when it installs the route in Zebra. A router that doesn't understand SRv6 could mistake that label for an MPLS label, which is why RFC 9252 §3.2.1 requires per-neighbor control over sending these routes.

</details>

### `End.DT4` and `End.DT6` on the egress PE

**What the behaviors do.** Both are "decapsulate, then look up in a specific table". `End.DT4` (RFC 8986 §4.7) accepts only packets whose payload is IPv4 (upper-layer header 4); `End.DT6` (RFC 8986 §4.6) accepts only IPv6 (upper-layer header 41). Each is equivalent to an MPLS per-VRF VPN label. Step by step, when a packet reaches `pe2` addressed to its `End.DT4` SID:

1. If a Segment Routing Header (SRH) is present, **Segments Left** must be 0. The service SID must be the last segment.
2. The upper-layer header after the IPv6 header and its extension headers must be IPv4. Anything else is not for this SID.
3. `pe2` removes the outer IPv6 header and every extension header, SRH included.
4. `pe2` looks up the inner destination (`192.168.2.10`) in VRF `cust-a`'s table and forwards it to `ce2`.

**How FRR builds them.** Under `address-family ipv4 unicast` in VRF `cust-a`, `sid vpn export auto` asks Zebra for an `End.DT4` SID from locator `MAIN`; under `address-family ipv6 unicast` the same command asks for a second SID with `End.DT6`. Zebra installs each in the Linux kernel as a `seg6local` route, `action End.DT4 vrftable 100` and `action End.DT6 table 100` (that is how `ip -6 route` prints them on `pe2`). If SID allocation fails, FRR's documentation says the route export is blocked, so no VPN route leaves without a SID.

<details class="deeper"><summary>Going deeper: how the Linux kernel runs End.DT4, and where it differs from the RFC</summary>

The kernel code (`net/ipv6/seg6_local.c`) follows the RFC steps in one helper, `decap_and_validate()`. It drops the packet if an SRH has Segments Left above 0, checks the SRH's Hash-based Message Authentication Code (HMAC) if one is present, finds the IPv4 or IPv6 header after the extension headers, and pulls the outer headers off. Then it hands the inner packet to the VRF device bound to table 100, so the lookup happens inside the VRF.

Two details differ from what you might expect. First, RFC 8986 §4.7 says a node receiving Segments Left ≠ 0 sends an ICMPv6 Parameter Problem; the kernel helper simply drops the packet. Second, `vrftable` only works with `net.vrf.strict_mode=1`. Strict mode forces a 1:1 binding between a VRF device and its table (`drivers/net/vrf.c`). Without it, the kernel refuses to create the SID with the error "Strict mode for VRF is disabled". This series sets it on both PEs.

</details>

### Encapsulation on the ingress PE

**What `pe1` does.** When `pe1` imports `192.168.2.0/24` into VRF `cust-a`, it hands Zebra the route with `pe2`'s rebuilt `End.DT4` SID as an SRv6 next hop. Zebra installs it in table 100 as an `encap seg6` route. A packet from `h1` to `192.168.2.10` matches it, and the kernel wraps the untouched IPv4 packet in a new outer IPv6 header: source `2001:db8:ffff::1` (the `encapsulation source-address` in `pe1`'s config), destination `pe2`'s SID. This is the **`H.Encaps`** headend behavior (RFC 8986 §5.1). `p1` then forwards on the outer destination alone.

**Is there an SRH?** RFC 8986 §5.1 lets a headend leave the SRH out when the policy has one segment and needs no flags or TLVs, and §5.2 defines **`H.Encaps.Red`**, which always leaves the first SID out of the SRH. FRR 10.4's BGP defaults to `H.Encaps` (`encap-behavior` is not set in this series), which Zebra installs as Linux `mode encap`. That kernel mode always writes an SRH, so each customer packet carries a 40-byte IPv6 header plus a 24-byte SRH (8-byte fixed part + one 16-byte SID). The outer `Next Header` is 43 (Routing) and the SRH's own `Next Header` is 4 for IPv4 or 41 for IPv6.

| Headend behavior | FRR setting | Linux mode | Outer headers for one SID |
|---|---|---|---|
| `H.Encaps` | default | `encap` | 40 + 24 = 64 bytes, `Next Header` 43 |
| `H.Encaps.Red` | `encap-behavior H_Encaps_Red` under `segment-routing srv6` in `router bgp` | `encap.red` | 40 bytes, `Next Header` 4 or 41 |

### Reading the `show` output in this lab

On `pe2`, **`show segment-routing srv6 sid`** prints one row per SID with the columns `SID`, `Behavior`, `Context`, `Daemon/Instance`, `Locator` and `AllocationType`. After Task 1 expect two BGP rows: `End.DT4` and `End.DT6`, each with context `VRF 'cust-a'` and daemon `bgp(0)`. On `pe1`, **`show bgp ipv4 vpn 192.168.2.0/24`** shows `Extended Community: RT:65000:100`, `Remote label:` and `Remote SID:` (see the transposition fold). **`show ip route vrf cust-a 192.168.2.0/24`** shows the route recursive via `2001:db8:ffff::3` with the transposed `label 32` (FRR 10.4 prints the label field here, not the SID). The kernel's copy, `ip route show vrf cust-a 192.168.2.0/24` in `pe1`'s shell, shows the full SID: `encap seg6 mode encap segs 1 [ fc00:0:3:2:: ]`, proof that the kernel will encapsulate IPv4 packets into IPv6. Your SID values and labels may differ.

## Before you start

- `srv6-l3vpn-mpbgp-locator`: IPv6 MP-BGP VPNv4/VPNv6 session up and BGP SRv6 bound to locator `MAIN`.

## Advertising `End.DT4` and `End.DT6` in BGP

<details class="deeper"><summary>Going deeper: the policy rule that keeps SIDs in the main table</summary>

When a customer packet arrives on `eth2`, a VRF port, the kernel's `l3mdev` rule (preference 1000) sends every lookup for it into table 100. After `pe1` encapsulates the packet, it still has to route the *outer* destination, `pe2`'s SID, and table 100 holds only Customer A's routes and an unreachable default. This series therefore adds `ip -6 rule add pref 999 to fc00::/32 lookup main` on both PEs, ahead of the VRF rule, so any destination in the SID block is looked up in the main table, where Intermediate System to Intermediate System (IS-IS) installed `fc00:0:3::/48`. Run `ip -6 rule show` on `pe1` to see both rules in order.

</details>

**Predict.** After you configure `sid vpn export auto` under both `ipv4 unicast` and `ipv6 unicast` in VRF `cust-a`, how many BGP SRv6 SIDs will `pe2` allocate, and will `p1` need any BGP or MPLS configuration to forward Customer A's packets?

Once you have your answer, step through Customer A's IPv4 packet crossing the core after Task 1.

```show
title: SRv6 L3VPN forwarding across BGP-free, MPLS-free p1
text: Step through pe1 wrapping Customer A's IPv4 packet in an outer IPv6 header and a one-SID SRH for pe2's End.DT4 SID. After Task 1, run Steady ping h1 → h2 IPv4 in Tests and use Live.
live: {link: "pe1:eth1", filter: "ip6 proto 43", label: "IPv4-in-IPv6 L3VPN", color: "#e8590c"}
simulate:
  - caption: "h1 sends a plain IPv4 packet for 192.168.2.10. ce1 forwards it to pe1, where its ingress interface belongs to VRF cust-a."
    send:
      - {from: h1, to: ce1, label: "IPv4 192.168.1.10 > .2.10", color: "#1c7ed6", pdu: {proto: IPv4, Src: 192.168.1.10, Dst: 192.168.2.10}, tag: [Src, Dst]}
      - {from: ce1, to: pe1, label: "VRF cust-a", color: "#1c7ed6", at: 0.6, pdu: {proto: IPv4, Src: 192.168.1.10, Dst: 192.168.2.10}, tag: [Src, Dst]}
  - caption: "pe1's route in VRF cust-a came from pe2 over BGP with pe2's End.DT4 SID attached. pe1 wraps the IPv4 packet in one outer IPv6 header whose destination address is that SID. FRR's default H.Encaps also writes a 24-byte SRH listing that one SID."
    send:
      - {from: pe1, to: p1, label: "Outer dst pe2 End.DT4 + SRH", color: "#e8590c", pdu: {proto: IPv6 + SRH + IPv4, Outer Src: "2001:db8:ffff::1", Outer Dst: "pe2 End.DT4 SID", Next Header: 43 (SRH), SRH: "1 SID, SL 0, Next Header 4"}, tag: [Outer Dst, SRH]}
  - caption: "p1 has no BGP, no MPLS and no VRFs. It forwards on the longest match for the outer destination address, pe2's locator fc00:0:3::/48."
    send:
      - {from: p1, to: pe2, label: "IPv6 LPM fc00:0:3::/48", color: "#e8590c", pdu: {proto: IPv6 + IPv4, Outer Dst: "pe2 End.DT4 SID", Matched route: "fc00:0:3::/48"}, tag: [Matched route]}
  - caption: "The destination address is pe2's End.DT4 SID. Segments Left is 0, so pe2 strips the outer header and the SRH, looks up 192.168.2.10 in VRF cust-a's table and forwards it to ce2, which delivers it to h2."
    send:
      - {from: pe2, to: ce2, label: "End.DT4 decap, VRF cust-a", color: "#2b8a3e", pdu: {proto: IPv4, Src: 192.168.1.10, Dst: 192.168.2.10}, tag: [Src, Dst]}
      - {from: ce2, to: h2, label: "IPv4 delivered", color: "#2b8a3e", at: 0.6}
```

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

BGP dynamically allocated **two** distinct service SIDs for VRF `cust-a` on `pe2` — one `End.DT4` for IPv4 and one `End.DT6` for IPv6 — and programmed both into Linux as `seg6local` entries bound to table 100 (`vrftable 100` for `End.DT4`, `table 100` for `End.DT6`). `pe1` imported both routes with `pe2`'s SIDs attached (`encap seg6` in the kernel's `ip route show vrf cust-a`), and `p1` forwarded both IPv4 and IPv6 customer traffic solely by matching `fc00:0:3::/48` in its plain IPv6 Forwarding Information Base (FIB).

Step through Task 1 from allocation to forwarding, both address families.

```show
title: End.DT4 and End.DT6 SIDs travel with the VPN routes
text: Step through pe2 allocating two service SIDs, advertising them, and pe1 using them.
simplifies: SID values are shown by behavior; read the real ones in show segment-routing srv6 sid. Only pe2's routes are followed.
tables:
  "pe1: VRF cust-a":
    columns: [prefix, encapsulation]
    rows: []
simulate:
  - caption: sid vpn export auto under each address family makes bgpd ask Zebra for two SIDs, End.DT4 and End.DT6, both bound to the VRF's table 100 in Linux.
    ports: {pe2:eth2: {text: "DT4 + DT6", tone: info}}
  - caption: pe2 exports both routes with RD 10.255.0.3:100, RT 65000:100 and each family's SID in the Prefix-SID attribute.
    send:
      - path: [pe2, p1, pe1]
        label: UPDATE VPNv4
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE (VPNv4), NLRI: "10.255.0.3:100:192.168.2.0/24", RT: "65000:100", Attr 40 SID: "pe2 End.DT4"}
        tag: [NLRI, Attr 40 SID]
      - path: [pe2, p1, pe1]
        label: UPDATE VPNv6
        color: "#1c7ed6"
        at: 0.4
        pdu: {proto: BGP UPDATE (VPNv6), NLRI: "10.255.0.3:100:2001:db8:2::/64", RT: "65000:100", Attr 40 SID: "pe2 End.DT6"}
        tag: [NLRI, Attr 40 SID]
  - caption: pe1 imports both into cust-a, matching RT 65000:100, and installs them as encap seg6 mode encap routes toward each SID.
    tables: {"pe1: VRF cust-a": {set: [["192.168.2.0/24", "encap pe2 End.DT4"], ["2001:db8:2::/64", "encap pe2 End.DT6"]]}}
  - caption: h1's IPv4 ping crosses the core in one outer IPv6 header plus a one-SID SRH. p1 routes on fc00:0:3::/48 and needs no BGP or MPLS.
    send:
      - path: [h1, ce1, pe1, p1, pe2, ce2, h2]
        label: "IPv4 in IPv6"
        color: "#2b8a3e"
        pdu: {proto: IPv6 + SRH + IPv4, Outer Src: "2001:db8:ffff::1", Outer Dst: "pe2 End.DT4", Next Header: 43 (SRH), SRH: "1 SID, Next Header 4 (IPv4)", Inner: "192.168.1.10 > 192.168.2.10"}
        tag: [Outer Dst, SRH]
  - caption: The IPv6 ping uses the other SID, End.DT6, and the SRH's Next Header is 41.
    send:
      - path: [h1, ce1, pe1, p1, pe2, ce2, h2]
        label: "IPv6 in IPv6"
        color: "#2b8a3e"
        pdu: {proto: IPv6 + SRH + IPv6, Outer Dst: "pe2 End.DT6", Next Header: 43 (SRH), SRH: "1 SID, Next Header 41 (IPv6)", Inner: "2001:db8:1::10 > 2001:db8:2::10"}
        tag: [Outer Dst, SRH]
```

```quiz
question: "How many service SIDs did pe2 allocate for VRF cust-a, and why?"
choices:
  - text: "Two: sid vpn export auto under each address family gives one End.DT4 and one End.DT6"
    correct: true
    why: "Per-address-family allocation means one SID per family per VRF; the next lab halves that with End.DT46."
  - text: "One, shared by both families"
    why: "That's End.DT46 with per-VRF allocation, the next lab."
  - text: "One per customer prefix"
    why: "Service SIDs are per VRF (and family here), not per prefix."
```

```quiz
question: "The SRH on pe1–p1–pe2 lists only pe2's service SID. How would you remove it?"
choices:
  - text: "Configure H.Encaps.Red (encap-behavior H_Encaps_Red) so pe1 puts the single SID only in the outer destination"
    correct: true
    why: "FRR's default H.Encaps maps to Linux mode encap, which always writes an SRH; the reduced form drops it when there is one segment, saving 24 bytes."
  - text: "Configure p1 to strip it"
    why: "p1 only forwards on the destination address; transit routers don't remove headers."
  - text: "Remove the SID from BGP"
    why: "Without a SID the route can't be used at all: the SID is the destination address."
```

```quiz
question: "What does the Route Target 65000:100 decide on pe1?"
choices:
  - text: "Which VRF imports pe2's routes: cust-a imports routes carrying 65000:100"
    correct: true
    why: "RTs control import and export; the RD only keeps overlapping prefixes distinct."
  - text: "Which SID pe1 uses"
    why: "The SID comes from the Prefix-SID attribute, attribute 40."
  - text: "Which interface the route leaves"
    why: "Forwarding follows the SID's locator route; the RT acts only on import."
```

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

1. In this lab, `pe1` sent an outer IPv6 header with a one-SID SRH straight to `pe2`'s `End.DT4` SID along the shortest path. What changes on the wire and in BGP (Color Extended Community, RFC 9012) if Customer A demands a low-latency path through specific transit SIDs?
2. How does RFC 9252 Transposition prevent BGP UPDATE explosion when hundreds of VRFs share one PE?

## Reference

- [RFC 2473](https://www.rfc-editor.org/rfc/rfc2473): generic packet tunneling in IPv6 (`Next Header = 4` / `41`)
- [RFC 4364 §4.3.5](https://www.rfc-editor.org/rfc/rfc4364#section-4.3.5): building VPNs with Route Targets
- [RFC 8669](https://www.rfc-editor.org/rfc/rfc8669): Segment Routing Prefix Segment Identifier Extensions for BGP (path attribute type 40)
- [RFC 8754 §2](https://www.rfc-editor.org/rfc/rfc8754#section-2): SRH format (8-byte fixed part + 16 bytes per SID)
- [RFC 8986 §3.2, §4.6, §4.7, §5.1, §5.2](https://www.rfc-editor.org/rfc/rfc8986#section-4.6): behavior codepoints, `End.DT6`, `End.DT4`, `H.Encaps`, `H.Encaps.Red`
- [RFC 9252 §2, §3.1, §3.2.1, §4, §5, §5.1](https://www.rfc-editor.org/rfc/rfc9252#section-2): Prefix-SID TLV types, SID Information and SID Structure records, transposition, SID resolvability
- [FRRouting 10.4 BGP SRv6 L3VPN Documentation](https://docs.frrouting.org/en/latest/bgp.html#srv6-l3vpn): `sid vpn export auto`, `encap-behavior` (default `H.Encaps` adds an SRH)
- [FRR 10.4 source: `bgpd/bgp_mplsvpn.c`, `bgpd/bgp_zebra.c`, `bgpd/bgpd.c`](https://github.com/FRRouting/frr/tree/stable/10.4/bgpd): transposition offset and length on export, label = function shifted into the 20-bit label, default headend behavior `H_ENCAPS`
- [FRR 10.4 source: `zebra/rt_netlink.c`, `zebra/zebra_srv6_vty.c`](https://github.com/FRRouting/frr/tree/stable/10.4/zebra): `H.Encaps` → `SEG6_IPTUN_MODE_ENCAP`; `show segment-routing srv6 sid` columns
- [FRR topotest `bgp_srv6l3vpn_to_bgp_vrf`](https://github.com/FRRouting/frr/tree/stable/10.4/tests/topotests/bgp_srv6l3vpn_to_bgp_vrf): expected VRF routes with `srv6EncapBehavior` `H.Encaps` by default, `H.Encaps.Red` after `encap-behavior H_Encaps_Red`
- [Linux `net/ipv6/seg6_iptunnel.c`, `net/ipv6/seg6_local.c`, `drivers/net/vrf.c`](https://github.com/torvalds/linux/tree/master/net/ipv6): `mode encap` always pushes an SRH; `decap_and_validate()`; VRF strict mode
- [ip-route(8)](https://github.com/iproute2/iproute2/blob/main/man/man8/ip-route.8.in): `encap seg6 mode encap | encap.red`, `seg6local action End.DT4 vrftable`
