# Per-address-family service SIDs: End.DT4 and End.DT6

## Introduction

**Where the series stands.** Segment Routing over IPv6 (SRv6) writes a packet's path as Internet
Protocol version 6 (IPv6) addresses called Segment Identifiers (SIDs); `srv6-primer` tells its full
story, and `srv6-reading-vpn-and-services` the story of its Virtual Private Network
(VPN) service. In
`srv6-l3vpn-mpbgp-locator` the two Provider Edge (PE) routers, `pe1` and `pe2`, brought up their
Border Gateway Protocol (BGP) session and bound BGP to the SRv6 locator. No customer route has
crossed it yet.

**The problem.** When `pe2` advertises `192.168.2.0/24`, it has to tell `pe1` two things: "send it to me" and "when it arrives, look it up in Customer A's table". In a Multiprotocol Label Switching (MPLS) Virtual Private Network (VPN), the second part is the VPN label. In SRv6 both parts are one IPv6 address, the **service SID**. So BGP needs somewhere to carry a 128-bit address with each route.

**Where it came from.** That somewhere is older than SRv6. BGP's Prefix-SID attribute was
defined in December 2019 for segment routing with MPLS labels (Request for Comments (RFC) 8669), and
RFC 9252 added SRv6 records to it. "The new part" below shows what they hold.

**Where this lab fits.** This is the second of three labs in the `srv6-l3vpn` series. It gives each
address family its own service SID, `End.DT4` for IPv4 and `End.DT6` for IPv6. `srv6-l3vpn-end-dt46`
then replaces the pair with one.

## Before you start

- `srv6-l3vpn-mpbgp-locator`: the Internet Protocol version 6 (IPv6) Multiprotocol Border Gateway Protocol (MP-BGP) session for VPNv4 and VPNv6 (customer IPv4 and IPv6 routes) is up, and BGP is bound to the Segment Routing over IPv6 (SRv6) locator `MAIN`.
- From the same lab: a locator is the part of a Segment Identifier (SID) that the core routes on, and a function is the part that only its owner reads.

## Scenario

`pe1` and `pe2` now have an MP-BGP session for VPNv4 and VPNv6 across BGP-free `p1`, and BGP is bound to locator `MAIN`. But Customer A's routes are still stuck inside each Provider Edge (PE) router's Virtual Routing and Forwarding (VRF) instance `cust-a`. In this lab you export `cust-a` into MP-BGP. Each address family gets its own SRv6 service Segment Identifier (SID): `End.DT4` for IPv4 and `End.DT6` for IPv6.

| Node | Role | VRF `cust-a` prefixes | Route Distinguisher | Route Target |
|------|------|-----------------------|---------------------|--------------|
| `pe1` | Site 1 PE | `192.168.1.0/24`, `2001:db8:1::/64` | `10.255.0.1:100` | `65000:100` |
| `p1` | IPv6-only core | none (routes `fc00:0:1::/48`, `fc00:0:3::/48`) | — | — |
| `pe2` | Site 2 PE | `192.168.2.0/24`, `2001:db8:2::/64` | `10.255.0.3:100` | `65000:100` |

## Concepts for this lab

The previous lab brought up the session and bound BGP to Zebra's `MAIN` locator. This lab exports VRF `cust-a` with two service SIDs:

- `End.DT4`: Endpoint with Decapsulation and Specific IPv4 Table Lookup;
- `End.DT6`: Endpoint with Decapsulation and Specific IPv6 Table Lookup, the same for IPv6.

Then it follows `pe1` as it wraps customer traffic toward them. For more on the BGP Prefix-SID attribute, see `srv6-reading-vpn-and-services`.

### What replaces the MPLS VPN label

**The parts that stay the same.** Each VRF still uses a **Route Distinguisher (RD)** (`10.255.0.3:100` on `pe2`) to keep overlapping customer prefixes unique in BGP. A **Route Target (RT)** extended community (`65000:100`) still decides which VRFs import which routes. `rt vpn both 65000:100` tags exported routes with it, and imports any route that carries it (RFC 4364 §4.3.5).

**The new part.** RFC 9252 §2 carries the SID in the **BGP Prefix-SID attribute**, path attribute type 40. RFC 8669 first defined it for Segment Routing over MPLS (SR-MPLS). Inside it sit three nested records, each a Type-Length-Value (TLV) structure:

| Record | Type | What it carries for `192.168.2.0/24` |
|---|---|---|
| SRv6 L3 Service TLV | 5 | "this route is reachable over SRv6"; holds the record below |
| SRv6 SID Information Sub-TLV | 1 | a 16-byte SID value, 1 byte of flags (none defined), a 2-byte **endpoint behavior** codepoint: 19 for `End.DT4`, 18 for `End.DT6` |
| SRv6 SID Structure Sub-Sub-TLV | 1 | six 1-byte lengths: block 32, node 16, function 16, argument 0, transposition length and offset (the fold on transposition explains the last two) |

The behavior codepoint is there because a function value means nothing outside `pe2` (RFC 8986 §3.2). RFC 9252 §5 also adds a condition: `pe1` must check that the Service SID is resolvable, as RFC 4271 defines it, before it considers the route for best-path selection.

**Why reuse BGP's VPN routes at all?** RFC 9252 builds on RFC 4364 ([§1](https://www.rfc-editor.org/rfc/rfc9252.html#section-1)), so everything around the routes carries over: Route Targets, route reflectors, the import rules. The RFC calls the new record the equivalent of the MPLS label that came with a VPN route ([RFC 9252 §2](https://www.rfc-editor.org/rfc/rfc9252.html#section-2)). The new record also acts as a flag. When the ingress PE (the one that wraps the packet, pe1 here) finds it, it knows that the egress PE (the one that unwraps it) wants IPv6 encapsulation, and it must not treat the route as an MPLS one.

**What if the record is damaged?** When a Service TLV is malformed, for example when its lengths are inconsistent, the receiver treats the route as withdrawn. The RFC's reason is that the overlay service requires the Service SID for forwarding ([RFC 9252 §7](https://www.rfc-editor.org/rfc/rfc9252.html#section-7)). The lesson's own gloss is that the customer then sees a missing prefix rather than a silent loss.

FRRouting (FRR) 10.4 differs. In its source (read, not run), a malformed Prefix-SID attribute from an internal BGP (iBGP) peer sends a NOTIFICATION, BGP's error message, and resets the session. From an external BGP (eBGP) peer the attribute is ignored. The reading lesson goes further into this.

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

<details class="deeper"><summary>Going deeper: transposition, or how FRRouting (FRR) splits the SID across two fields</summary>

BGP packs routes into one UPDATE message only when their attributes are identical. In this lab that is no problem: every IPv4 prefix in a VRF shares that VRF's SID, and the RFC itself says such routes already pack well. The trouble comes with services that need a SID of their own for each route. The RFC's example is the Ethernet VPN Virtual Private Wire Service (EVPN VPWS), a point-to-point Ethernet link with one SID per link ([RFC 9252 §4](https://www.rfc-editor.org/rfc/rfc9252.html#section-4)). With the full SID in the attribute, no two of those routes could share an UPDATE.

So RFC 9252 §4 allows the **transposition scheme**, and recommends it wherever the route type has a label field to use. The attribute carries only the common part of the SID: the locator, with the function bits set to zero. The variable part travels in the 3-byte label field that every VPN route already has.

The SID Structure Sub-Sub-TLV says where to put the bits back. FRR 10.4 always transposes the whole function when it exports a VRF: transposition offset = block + node length (32 + 16 = 48), transposition length = function length (16). RFC 9252 §5.1 caps the length at 20 bits, the size of an MPLS label value.

On `pe1` you see both halves in `show bgp ipv4 vpn 192.168.2.0/24`:

- `Remote SID:` prints the value from the attribute. With transposition, that is `pe2`'s locator part.
- `Remote label:` prints the label field. FRR writes the 16 function bits into the top of the 20-bit label value (the function shifted left by 4 bits).

Why the top? The RFC's first text didn't say which end of the field to use. A verified erratum, number 7652, settles it: the bits go into the high-order bits ([RFC 9252 errata](https://www.rfc-editor.org/errata/rfc9252)). So to read a SID by hand, divide the label by 16, write the result as a hexadecimal number, and put it behind the locator. Label 32 is function 2.

That FRR transposes even here, where the RFC sees little to gain, is FRR's choice. Another vendor may send the whole SID in the attribute, and both forms are correct.

FRR rebuilds the full SID only when it installs the route in Zebra. A router that doesn't understand SRv6 could mistake that label for an MPLS label. That is why RFC 9252 §3.2.1 requires control, per neighbor and per service, over sending these routes. We found no such command in the FRR 10.4 documentation. In 10.4 the control is coarser: decide with which neighbors you activate the VPN address families.

</details>

### `End.DT4` and `End.DT6` on the egress PE

**What the behaviors do.** Both mean "decapsulate, then look up in a specific table". Each does the job of an MPLS per-VRF VPN label.

**Why look up again?** In this lesson's reading, a PE might have several Customer Edge (CE) routers in one VRF, and one SID for all of them can't say which one is meant. So the SID picks the table, and the table picks the CE. The alternative is a cross-connect SID, End.DX4 or End.DX6 (Decapsulation and IPv4 Cross-Connect, or Decapsulation and IPv6 Cross-Connect). It names one neighbor and skips the table, which RFC 8986 compares to a per-CE label in MPLS ([§4.5](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.5)). That costs a SID for every CE instead of one for the whole VRF. The labs use table SIDs because those are what FRR 10.4's BGP requests.

| Behavior | RFC 8986 | Accepts a payload of | Upper-layer header |
|---|---|---|---|
| `End.DT4` | §4.7 | IPv4 only | 4 |
| `End.DT6` | §4.6 | IPv6 only | 41 |

Step by step, when a packet reaches `pe2` addressed to its `End.DT4` SID:

1. If a Segment Routing Header (SRH) is present, **Segments Left** must be 0. The service SID must be the last segment.
2. The upper-layer header after the IPv6 header and its extension headers must be IPv4. Anything else is not for this SID.
3. `pe2` removes the outer IPv6 header and every extension header, SRH included.
4. `pe2` looks up the inner destination (`192.168.2.10`) in VRF `cust-a`'s table and forwards it to `ce2`.

The RFC gives no reason for checks 1 and 2. This lesson's reading is that they look fussy, but each stops a real mix-up. If segments were left, somebody wanted the packet to travel on after this point, and unwrapping it here would break their path. And if an IPv6 packet were unwrapped by a SID meant for IPv4, its bytes would be read as an IPv4 header and mean nothing.

**How FRRouting (FRR) builds them.** `sid vpn export auto` asks Zebra for a SID from locator `MAIN`. Under `address-family ipv4 unicast` in VRF `cust-a`, it asks for an `End.DT4` SID. Under `address-family ipv6 unicast`, the same command asks for an `End.DT6` SID.

Zebra installs each SID in the Linux kernel as a `seg6local` route. `ip -6 route` on `pe2` prints them as `action End.DT4 vrftable 100` and `action End.DT6 table 100`.

FRR's documentation says that if SID allocation fails, route export is blocked ([FRR 10.4 BGP documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html#l3vpn-srv6)). The 10.4.1 source agrees, though we only read it and did not run it: a path leaked from the VRF into the VPN table is marked invalid when the VRF holds no SID (is_pi_srv6_valid in [bgp_mplsvpn.h](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_mplsvpn.h), called from leak_update_nexthop_valid in bgp_mplsvpn.c). So if an ingress PE is missing a route that exists on the other PE, look at the SID list on the sending side first.

<details class="deeper"><summary>Going deeper: how the Linux kernel runs End.DT4, and where it differs from the RFC</summary>

The kernel code (`net/ipv6/seg6_local.c`) follows the RFC steps in one helper, `decap_and_validate()`. It:

1. drops the packet if an SRH has Segments Left above 0;
2. checks the SRH's Hash-based Message Authentication Code (HMAC), if one is present;
3. finds the IPv4 or IPv6 header after the extension headers;
4. pulls the outer headers off.

Then it hands the inner packet to the VRF device bound to table 100, so the lookup happens inside the VRF.

Two details differ from what you might expect. First, RFC 8986 §4.7 says a node receiving Segments Left ≠ 0 sends an Internet Control Message Protocol for IPv6 (ICMPv6) Parameter Problem. The kernel helper simply drops the packet. Second, `vrftable` only works with `net.vrf.strict_mode=1`. Strict mode forces a 1:1 binding between a VRF device and its table (`drivers/net/vrf.c`). Without it, the kernel refuses to create the SID with the error "Strict mode for VRF is disabled". This series sets it on both PEs.

Two details in the output now make sense. The IPv6 SID prints a plain table because FRR 10.4 installs the kernel's [older form of it](https://github.com/torvalds/linux/commit/20a081b7984c), which needs no strict mode. The IPv4 SID has only the VRF form. So with strict mode off, IPv6 customers would keep working while the kernel refuses the IPv4 SID, a puzzling half-failure. We conclude that from the source and [the commit that added End.DT4](https://github.com/torvalds/linux/commit/664d6f86868b), and haven't tried it. End.DT4 also needs kernel 5.11 or later: it is not in the [5.10 source](https://github.com/torvalds/linux/blob/v5.10/net/ipv6/seg6_local.c).

</details>

### Encapsulation on the ingress PE

**What `pe1` does.** `pe1` imports `192.168.2.0/24` into VRF `cust-a`. It hands Zebra the route with `pe2`'s rebuilt `End.DT4` SID as an SRv6 next hop. Zebra installs it in table 100 as an `encap seg6` route.

A packet from `h1` to `192.168.2.10` matches that route. The kernel wraps the untouched IPv4 packet in a new outer IPv6 header:

- source `2001:db8:ffff::1`, the `encapsulation source-address` in `pe1`'s config;
- destination `pe2`'s SID.

This is the **`H.Encaps`** headend behavior; the headend is the router that wraps the packet (RFC 8986 §5.1). `p1` then forwards on the outer destination alone.

<details class="deeper"><summary>Going deeper: the policy rule that keeps SIDs in the main table</summary>

A customer packet arrives on `eth2`, a VRF port. The kernel's `l3mdev` rule (preference 1000) sends every lookup for it into table 100. After `pe1` wraps the packet, it still has to route the *outer* destination, `pe2`'s SID. But table 100 holds only Customer A's routes and an unreachable default.

So this series adds `ip -6 rule add pref 999 to fc00::/32 lookup main` on both PEs, ahead of the VRF rule. Any destination in the SID block is then looked up in the main table, where Intermediate System to Intermediate System (IS-IS) installed `fc00:0:3::/48`. Run `ip -6 rule show` on `pe1` to see both rules in order.

No RFC mentions this rule, because it answers a question that only this way of building VRFs raises. Forget it and the symptom misleads: BGP is up, the route is in the VRF with the right SID, and still no encapsulated packet leaves the PE.

</details>


**Is there an SRH?** The RFC allows leaving it out in two ways:

- RFC 8986 §5.1 lets a headend leave the SRH out when the policy (the list of segments it applies) has one segment and needs no flags or TLVs.
- §5.2 defines **`H.Encaps.Red`**, which always leaves the first SID out of the SRH.

What would you lose by dropping it? For this traffic, nothing: the only SID is already the destination address. The 24 bytes matter on every packet, though. For a 100-byte customer packet, 64 bytes of wrapping add 64 percent, and 40 bytes add 40 percent.

But FRR 10.4's BGP defaults to `H.Encaps` (this series doesn't set `encap-behavior`). Zebra installs that as Linux `mode encap`, and that kernel mode always writes an SRH. So each customer packet carries a 40-byte IPv6 header plus a 24-byte SRH (an 8-byte fixed part and one 16-byte SID). The outer `Next Header` is 43 (Routing). The SRH's own `Next Header` is 4 for IPv4 or 41 for IPv6.

| Headend behavior | FRR setting | Linux mode | Outer headers for one SID |
|---|---|---|---|
| `H.Encaps` | default | `encap` | 40 + 24 = 64 bytes, `Next Header` 43 |
| `H.Encaps.Red` | `encap-behavior H_Encaps_Red` under `segment-routing srv6` in `router bgp` | `encap.red` | 40 bytes, `Next Header` 4 or 41 |

### Reading the `show` output in this lab

Your SID values and labels may differ from the ones below.

| Where | Command | What to read |
|---|---|---|
| `pe2` | **`show segment-routing srv6 sid`** | One row per SID, with the columns `SID`, `Behavior`, `Context`, `Daemon/Instance`, `Locator` and `AllocationType` |
| `pe1` | **`show bgp ipv4 vpn 192.168.2.0/24`** | `Extended Community: RT:65000:100`, `Remote label:` and `Remote SID:` (see the transposition fold) |
| `pe1` | **`show ip route vrf cust-a 192.168.2.0/24`** | The route, recursive via `2001:db8:ffff::3`, with the transposed `label 32`. FRR 10.4 prints the label field here, not the SID |
| `pe1` shell | **`ip route show vrf cust-a 192.168.2.0/24`** | The kernel's copy, with the full SID, such as `encap seg6 mode encap segs 1 [ fc00:0:3:1:: ]`. This proves the kernel will wrap IPv4 packets in IPv6 |

## Advertising `End.DT4` and `End.DT6` in BGP

**Predict.** After Task 1, `h1` pings `h2` over IPv4 and then over IPv6. Will both pings leave `pe1` with the same outer destination address? And which route in `p1`'s table will each one match, given that `p1` has no VRF and no route for `192.168.2.0/24`?

Once you have your answer, step through Customer A's IPv4 packet crossing the core after Task 1.

```show
title: SRv6 L3VPN forwarding across BGP-free, MPLS-free p1
text: Step through pe1 wrapping Customer A's IPv4 packet in an outer IPv6 header and a one-SID SRH for pe2's End.DT4 SID. After Task 1, run Steady ping h1 → h2 IPv4 (15 s, capture) in Tests and use Live.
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
      - {from: p1, to: pe2, label: "IPv6 LPM fc00:0:3::/48", color: "#e8590c", pdu: {proto: IPv6 + SRH + IPv4, Outer Dst: "pe2 End.DT4 SID", Matched route: "fc00:0:3::/48"}, tag: [Matched route]}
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
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
junos:
  cmd: |
    # Junos sets the per-VRF End.DT4 and End.DT6 SIDs explicitly
    set routing-instances cust-a protocols bgp source-packet-routing srv6 locator MAIN end-dt4-sid fc00:0:1::4
    set routing-instances cust-a protocols bgp source-packet-routing srv6 locator MAIN end-dt6-sid fc00:0:1::6
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/segment-routing/topics/topic-map/bgp-srv6-network-programming.html
sros:
  cmd: |
    # empty braces: the system allocates the per-VPRN SIDs
    configure service vprn "cust-a" segment-routing-v6 1 { locator "MAIN" { function { end-dt4 { } end-dt6 { } } } }
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1235-srv6-for-vprn-md-cli.html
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

BGP allocated **two** different service SIDs for VRF `cust-a` on `pe2`: one `End.DT4` for IPv4 and one `End.DT6` for IPv6. So the two pings left `pe1` with different outer destinations. `show segment-routing srv6 sid` on `pe2` shows both rows, each with context `VRF 'cust-a'` and daemon `bgp(0)`. Zebra programmed both into Linux as `seg6local` entries bound to table 100 (`vrftable 100` for `End.DT4`, `table 100` for `End.DT6`).

The function numbers themselves are not fixed. Zebra hands them out in the order IS-IS and BGP ask, and the two daemons start at about the same time. Most of our runs gave `End.DT4` `fc00:0:3:1::` and `End.DT6` `fc00:0:3:2::`, but one gave the `End.X` SID function 1 and moved the service SIDs to 2 and 3. Read yours in `show segment-routing srv6 sid`.

`pe1` imported both routes with `pe2`'s SIDs attached: that is the `encap seg6` in the kernel's `ip route show vrf cust-a`. Both SIDs sit inside `pe2`'s locator. So `p1` forwarded both IPv4 and IPv6 customer traffic by matching one route, `fc00:0:3::/48`, in its plain IPv6 Forwarding Information Base (FIB).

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
```show
title: "Route, SID, table: the chain from one run"
text: "This lab's run with the solutions in. Follow each customer prefix from pe1's VRF to the SID it is sent to, and from that SID to the table pe2 looks it up in."
scene:
  type: table
  refs: {"pe1: VRF cust-a": {encap segs: "pe2: show segment-routing srv6 sid"}, "pe2: show segment-routing srv6 sid": {Linux action: "pe2: ip vrf"}}
  from: "srv6-l3vpn-end-dt4-dt6 solved: show bgp vpn, srv6 sid, ip route vrf cust-a, ip vrf"
simplifies: "Values from one run; the function numbers can differ in yours (see above). Only the two routes learned from pe2 are shown. pe2's End and End.X SIDs from IS-IS (fc00:0:3:: and fc00:0:3:3::) are left out."
tables:
  "pe1: VRF cust-a":
    columns: [prefix, BGP remote label, encap segs]
    rows:
      - ["192.168.2.0/24", "16", "fc00:0:3:1::"]
      - ["2001:db8:2::/64", "32", "fc00:0:3:2::"]
  "pe2: show segment-routing srv6 sid":
    columns: [SID, behavior, context, Linux action]
    rows:
      - ["fc00:0:3:1::", End.DT4, "VRF 'cust-a'", "End.DT4 vrftable 100"]
      - ["fc00:0:3:2::", End.DT6, "VRF 'cust-a'", "End.DT6 table 100"]
  "pe2: ip vrf":
    columns: [name, table]
    rows:
      - [cust-a, "100"]
simulate:
  - caption: "pe1 learned both prefixes with Remote SID fc00:0:3:: and a label field of 16 or 32. Transposition: the label carries the function, 16 is function 1 and 32 is function 2. So the kernel route sends IPv4 to fc00:0:3:1:: and IPv6 to fc00:0:3:2::."
    mark: {"pe1: VRF cust-a": {"192.168.2.0/24": {encap segs: info}}}
  - caption: "On pe2 those are the two SIDs bgpd asked for when sid vpn export auto went in: End.DT4 and End.DT6, both in VRF cust-a."
    mark: {"pe2: show segment-routing srv6 sid": {"fc00:0:3:1::": ok, "fc00:0:3:2::": ok}}
  - caption: "In Linux each SID is a seg6local route that decapsulates and looks up in table 100, which ip vrf shows is cust-a. One VRF, one table, one SID per address family."
    mark: {"pe2: ip vrf": {cust-a: ok}}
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

## Summary

- With every VPN route the egress PE has to say "send it to me" and "look it up in this customer's table". In SRv6 one IPv6 address, the service SID, says both.
- Route Distinguishers and Route Targets work as before. What is new is the BGP Prefix-SID attribute, type 40, which carries the SID with the route.
- A function value means nothing outside the router that owns it, so BGP sends the endpoint behavior next to the SID.
- You exported VRF cust-a with one SID per address family, End.DT4 for IPv4 and End.DT6 for IPv6. So the two pings left pe1 with different outer destinations.
- Both SIDs sit inside pe2's locator, so p1 forwarded all customer traffic by matching one route.
- Both behaviors remove the outer headers and look the inner packet up in the VRF's table. The SID must be the last segment, and the payload must be of the right family.
- FRR's default H.Encaps writes a Segment Routing Header even for one SID, which makes 64 extra bytes per packet. H.Encaps.Red leaves it out and adds 40.
- If SID allocation fails, FRR blocks the route export. When a route is missing on the ingress PE, look at the SID list on the sending side first.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Service SID | One IPv6 address that names both the egress PE and the customer's table | What replaces the MPLS VPN label |
| BGP Prefix-SID attribute | Path attribute type 40, which carries the service SID with a VPN route | What replaces the MPLS VPN label |
| Endpoint behavior codepoint | The number sent with a SID that says what it does: 19 for End.DT4, 18 for End.DT6 | What replaces the MPLS VPN label |
| Transposition | Sending the function bits of a SID in the route's label field and only the common part in the attribute | What replaces the MPLS VPN label |
| End.DT4 | Decapsulate, then look the inner IPv4 packet up in a specific table | End.DT4 and End.DT6 on the egress PE |
| End.DT6 | The same for an inner IPv6 packet | End.DT4 and End.DT6 on the egress PE |
| Cross-connect SID | End.DX4 or End.DX6: names one neighbor and skips the table lookup | End.DT4 and End.DT6 on the egress PE |
| Strict mode | The Linux setting that binds each VRF device to one table of its own; vrftable needs it | End.DT4 and End.DT6 on the egress PE |
| H.Encaps | Wraps the packet in a new outer IPv6 header; in Linux always with a Segment Routing Header | Encapsulation on the ingress PE |
| H.Encaps.Red | The reduced form, which leaves the first SID out of the Segment Routing Header | Encapsulation on the ingress PE |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-l3vpn-end-dt4-dt6
```

## Security lens

- A misconfigured Route Target (`rt vpn both`) leaks routes between customer VRFs. An exposed `End.DT4` or `End.DT6` SID lets an outside attacker inject packets straight into VRF `cust-a`.
- Notice it: `show bgp ipv4 vpn` shows unexpected prefixes or Route Targets, and `ip -6 route show | grep seg6local` reveals every VRF decapsulation SID on a PE.
- Filtering at the edge is a requirement, not a tip. RFC 9252 says an operator who deploys SRv6 MUST follow the filtering rules of RFC 8754 ([RFC 9252 §9.3](https://www.rfc-editor.org/rfc/rfc9252.html#section-9.3)). Those have two parts: drop packets for the SID block on every outside interface, and on each node drop packets for its own SIDs that come from outside addresses ([RFC 8754 §5.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1)).
- Stop it: enforce strict Route Target import/export policies per VRF, filter `fc00:0::/32` on all customer-facing PE interfaces, and keep `net.vrf.strict_mode=1` enabled so two VRFs can never share one kernel table.

## Further consideration

1. In this lab, `pe1` sent an outer IPv6 header with a one-SID SRH straight to `pe2`'s `End.DT4` SID along the shortest path. What changes on the wire and in BGP (Color Extended Community, RFC 9012) if Customer A demands a low-latency path through specific transit SIDs?
2. Transposition helps little with the per-VRF SIDs of this lab. For which kind of service would it reduce the number of BGP UPDATE messages, and why?

## Reference

- [RFC 2473](https://www.rfc-editor.org/rfc/rfc2473.html): generic packet tunneling in IPv6 (`Next Header = 4` / `41`)
- [RFC 4364 §4.3.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.5): building VPNs with Route Targets
- [RFC 8669](https://www.rfc-editor.org/rfc/rfc8669.html): Segment Routing Prefix Segment Identifier Extensions for BGP (path attribute type 40), December 2019 (Introduction)
- [RFC 8754 §2](https://www.rfc-editor.org/rfc/rfc8754.html#section-2): SRH format (8-byte fixed part + 16 bytes per SID)
- [RFC 8986 §3.2, §4.6, §4.7, §5.1, §5.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.6): behavior codepoints, `End.DT6`, `End.DT4`, `H.Encaps`, `H.Encaps.Red`
- [RFC 9252 §1, §2, §3.1, §3.2.1, §4, §5, §5.1](https://www.rfc-editor.org/rfc/rfc9252.html#section-2): Prefix-SID TLV types, SID Information and SID Structure records, transposition, SID resolvability
- [RFC 9252 §7, §9.3](https://www.rfc-editor.org/rfc/rfc9252.html#section-7): malformed service TLVs are treated as withdrawn; the filtering an SRv6 operator must follow
- [RFC 9252 errata](https://www.rfc-editor.org/errata/rfc9252): 7652, transposed bits go into the high-order bits of the label field
- [RFC 8986 §4.5](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.5): End.DX4, the per-CE cross-connect
- [RFC 8754 §5.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1): the two levels of filters around the SR domain
- [FRRouting 10.4 BGP SRv6 L3VPN Documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html#l3vpn-srv6): `sid vpn export auto`, `encap-behavior` (default `H.Encaps` adds an SRH)
- [FRR 10.4 source: `bgpd/bgp_mplsvpn.c`, `bgpd/bgp_zebra.c`, `bgpd/bgpd.c`](https://github.com/FRRouting/frr/tree/stable/10.4/bgpd): transposition offset and length on export, label = function shifted into the 20-bit label, default headend behavior `H_ENCAPS`
- [FRR 10.4.1 source, bgpd/bgp_mplsvpn.h and bgp_attr.c](https://github.com/FRRouting/frr/tree/frr-10.4.1/bgpd): the SID check on leaked VPN paths; a malformed Prefix-SID attribute resets an iBGP session and is ignored from an eBGP peer (read, not run)
- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html): resolvability of a BGP next hop, which RFC 9252 §5 applies to the Service SID
- [FRR 10.4 source: `zebra/rt_netlink.c`, `zebra/zebra_srv6_vty.c`](https://github.com/FRRouting/frr/tree/stable/10.4/zebra): `H.Encaps` → `SEG6_IPTUN_MODE_ENCAP`; `show segment-routing srv6 sid` columns
- [FRR topotest `bgp_srv6l3vpn_to_bgp_vrf`](https://github.com/FRRouting/frr/tree/stable/10.4/tests/topotests/bgp_srv6l3vpn_to_bgp_vrf): expected VRF routes with `srv6EncapBehavior` `H.Encaps` by default, `H.Encaps.Red` after `encap-behavior H_Encaps_Red`
- [Linux `net/ipv6/seg6_iptunnel.c`, `net/ipv6/seg6_local.c`, `drivers/net/vrf.c`](https://github.com/torvalds/linux/tree/master/net/ipv6): `mode encap` always pushes an SRH; `decap_and_validate()`; VRF strict mode
- Linux commits [End.DT4](https://github.com/torvalds/linux/commit/664d6f86868b) and [End.DT6 with a VRF](https://github.com/torvalds/linux/commit/20a081b7984c), December 2020: why strict mode is required, and the older table form of End.DT6; [seg6_local.c in 5.10](https://github.com/torvalds/linux/blob/v5.10/net/ipv6/seg6_local.c), which has no End.DT4 code
- [ip-route(8)](https://github.com/iproute2/iproute2/blob/main/man/man8/ip-route.8.in): `encap seg6 mode encap | encap.red`, `seg6local action End.DT4 vrftable`
