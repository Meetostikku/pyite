# Consolidating with End.DT46: one SID per dual-stack VRF

## Introduction

**Where the series stands.** Segment Routing over IPv6 (SRv6) writes a packet's path as Internet
Protocol version 6 (IPv6) addresses called Segment Identifiers (SIDs); `srv6-primer` tells its full
story, and `srv6-reading-vpn-and-services` the story of its Virtual Private Network (VPN) service.
In `srv6-l3vpn-end-dt4-dt6` each Provider Edge (PE) router gave its customer Virtual Routing and
Forwarding (VRF) table two service SIDs, one for Internet Protocol version 4 (IPv4) and one for
IPv6.

**The cost.** With per-address-family allocation (`sid vpn export auto` under each address family), every dual-stack VRF uses, on every PE:

- **two** local `seg6local` entries (the Linux routes that run a SID's behavior);
- **two** Function values from the router's locator;
- two different Border Gateway Protocol (BGP) Prefix-SID values.

The cost grows in step with the VRF count. A PE hosting 4,000 dual-stack VRFs would hold 8,000 local service SIDs instead of 4,000.

**Where it came from.** The combined behavior, `End.DT46`, is one of the instruction set's
behaviors (Request for Comments (RFC) 8986 §4.8). Linux had a behavior for each
family first; "Why did Linux need a new behavior for this?" below tells why it added this one.

**Where this lab fits.** This is the last of three labs in the `srv6-l3vpn` series: one SID per
VRF in place of two. `srv6-reading-usid-compression` and the `srv6-usid-*` labs come next, and turn
to the other cost of SRv6, the size of its SIDs.

## Before you start

- `srv6-l3vpn-end-dt4-dt6`: one Segment Routing over IPv6 (SRv6) service Segment Identifier (SID) per address family, `End.DT4` and `End.DT6`, advertised in Multiprotocol Border Gateway Protocol (MP-BGP).
- From the same lab: transposition, which sends the function part of a SID in the route's label field, and the one-SID Segment Routing Header (SRH) that the default encapsulation writes.

## Scenario

Customer A's dual-stack Layer 3 Virtual Private Network (L3VPN) between `h1` and `h2` works. But `pe1` and `pe2` each allocate **two** SRv6 service SIDs for the Virtual Routing and Forwarding (VRF) instance `cust-a`. One is `End.DT4` (decapsulation and specific IPv4 table lookup), for Internet Protocol version 4 (IPv4). The other is `End.DT6`, for Internet Protocol version 6 (IPv6). In this lab you replace both with a single per-VRF **`End.DT46`** SID. Then you check what the encapsulation looks like on `p1`.

| Node | Role | Current service SIDs | Target service SID |
|------|------|----------------------|--------------------|
| `pe1` | Site 1 Provider Edge (PE) | `End.DT4` + `End.DT6` | single `End.DT46` (`vrftable 100`) |
| `p1` | IPv6-only core | none | forwards `fc00:0:1::/48`, `fc00:0:3::/48` |
| `pe2` | Site 2 PE | `End.DT4` + `End.DT6` | single `End.DT46` (`vrftable 100`) |

## Concepts for this lab

The previous labs brought up IPv6 MP-BGP and exported VRF `cust-a` with separate `End.DT4` and `End.DT6` service SIDs. This lab halves the SIDs each VRF needs by using `End.DT46`, and checks what crosses `p1`. For the full comparison of service SIDs, see `srv6-reading-vpn-and-services`.

### Why dual-stack VRFs double SID state

**The real limit is the Function field.** This lab's locator has `func-bits 16`. So each PE has at most 2¹⁶ = 65,536 function values. It shares them between its Intermediate System to Intermediate System (IS-IS) adjacency SIDs and every VPN service SID. Halving the count per VRF doubles how many VRFs fit before the pool runs out.

**What you give up.** With two SIDs, an operator can treat a customer's IPv4 and IPv6 traffic differently inside the core, because the destination addresses differ. With one SID the core sees a single address. There is also one entry to lose instead of two, so a fault in it takes down both families together.

The number of SIDs is up to the egress PE, the one that unwraps the packet ([RFC 9252 §5](https://www.rfc-editor.org/rfc/rfc9252.html#section-5)). RFC 9252 accepts one shared SID for both kinds of VPN route (§5.1, §5.2).

### How `End.DT46` works, step by step

**The idea.** One SID per VRF serves both address families. **`End.DT46`** means "Endpoint with Decapsulation and Specific IP Table Lookup" (RFC 8986 §4.8). It is bound to two tables at once, an IPv4 table and an IPv6 table. On Linux both are table 100 of VRF `cust-a`. It is the SRv6 counterpart of one per-VRF Multiprotocol Label Switching (MPLS) VPN label shared by IPv4 and IPv6.

**In BGP.** `pe2` attaches that one `End.DT46` SID to *both* its `VPNv4` and `VPNv6` updates for VRF `cust-a`. It travels in the Prefix-SID attribute (type 40, [RFC 8669 §3](https://www.rfc-editor.org/rfc/rfc8669.html#section-3)), as before. So `pe1` sends Customer A's IPv4 and IPv6 traffic to the exact same outer IPv6 destination address.

**On arrival.** How does `pe2` tell the two families apart on one SID? The RFC and the Linux kernel decide it the same way: by the **upper-layer header type**. That is the `Next Header` value found after the outer IPv6 header and all its extension headers. The kernel (`input_action_end_dt46()` in `net/ipv6/seg6_local.c`) walks the header chain and branches:

1. Upper-layer header `4` (IPv4): run the `End.DT4` code with table 100. Upper-layer header `41` (IPv6): run the `End.DT6` code with table 100. Anything else: drop.
2. That code drops the packet if a Segment Routing Header (SRH) is present with `Segments Left` above 0: the service SID must be the last segment.
3. It removes the 40-byte outer IPv6 header and the SRH.
4. It looks up the inner destination in VRF `cust-a`'s table. Forwarding the inner packet toward `ce2` then decrements its Time to Live (TTL) or Hop Limit, as for any routed packet.

For well-formed traffic, the upper-layer header type and the inner packet's own version field agree. But the code reads the header chain, not the inner version nibble.

**Why not look inside the packet?** RFC 8986 doesn't explain the choice, but its steps show what follows from it. The type is known before anything is removed, so the router can still refuse the packet while the outer header is in place ([RFC 8986 §4.8](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.8)). The refusal is where the two part ways. The RFC sends an Internet Control Message Protocol (ICMP) error for a type that isn't allowed, and Linux just drops the packet.

**Why did Linux need a new behavior for this?** It already had a behavior for each family, but one tunnel couldn't carry both. The combined one simplifies setting up and running SRv6 VPNs. The price is one more decision for every packet (see the fold below).

<details class="deeper"><summary>Going deeper: who added it to Linux</summary>

Andrea Mayer of the University of Rome Tor Vergata added the combined behavior to Linux in June 2021, to simplify setting up and running SRv6 VPNs. The commit's author tested the cost of the extra decision on one machine and called the slowdown minimal ([the commit](https://github.com/torvalds/linux/commit/8b532109bf88)).

</details>

**What it needs.** Kernel 5.14 or later (the [5.13 source](https://github.com/torvalds/linux/blob/v5.13/net/ipv6/seg6_local.c) doesn't have it), a VRF device for the table, and strict mode for VRFs (each VRF device has a table of its own). Unlike the IPv6-only behavior, it has no older form that works without strict mode. If the kernel refuses the SID, look for the VRF setting before you suspect BGP.

Step through `pe2`'s checks for an IPv4 and an IPv6 packet arriving on the same SID.

```show
title: One SID, two families, chosen by the payload type
text: Step through End.DT46 on pe2 for an IPv4 then an IPv6 packet.
simplifies: "The one-SID SRH (Segments Left 0) is left out. fc00:0:3:2:: is the SID pe2 allocated in our run (fc00:0:3:1:: is its End.X); read yours with show segment-routing srv6 sid."
tables:
  "pe2: End.DT46 fc00:0:3:2:: (vrftable 100)":
    columns: [upper-layer header, looked up in]
    rows: []
simulate:
  - caption: An IPv4 packet arrives for fc00:0:3:2::. pe2 finds upper-layer header 4 after the outer IPv6 header and SRH, strips them and uses the IPv4 table.
    send: [{path: [pe1, p1, pe2], label: "NH 4", color: "#2b8a3e", pdu: {proto: IPv6 + SRH + IPv4, Outer Dst: "fc00:0:3:2::", Payload type: 4 (IPv4), Inner: "192.168.1.10 > 192.168.2.10"}, tag: [Outer Dst, Payload type]}]
    tables: {"pe2: End.DT46 fc00:0:3:2:: (vrftable 100)": {set: [["4 (IPv4)", "cust-a IPv4 table"]]}}
  - caption: An IPv6 packet arrives for the same SID. Upper-layer header 41 sends it to cust-a's IPv6 table.
    send: [{path: [pe1, p1, pe2], label: "NH 41", color: "#2b8a3e", pdu: {proto: IPv6 + SRH + IPv6, Outer Dst: "fc00:0:3:2::", Payload type: 41 (IPv6), Inner: "2001:db8:1::10 > 2001:db8:2::10"}, tag: [Outer Dst, Payload type]}]
    tables: {"pe2: End.DT46 fc00:0:3:2:: (vrftable 100)": {set: [["41 (IPv6)", "cust-a IPv6 table"]]}}
  - caption: Both are delivered toward ce2. One seg6local entry and one Function value now serve the whole dual-stack VRF.
    send: [{path: [pe2, ce2, h2], label: "IPv4 / IPv6", color: "#e8590c"}]
```

```mermaid
flowchart TD
  P["Packet arrives at pe2<br/>dst = End.DT46 SID"] --> D["If there is an SRH:<br/>Segments Left must be 0"]
  D --> V{"Upper-layer header?"}
  V -->|4: IPv4| T4["Strip outer IPv6 + SRH<br/>Lookup IPv4 in VRF cust-a (table 100)"]
  V -->|41: IPv6| T6["Strip outer IPv6 + SRH<br/>Lookup IPv6 in VRF cust-a (table 100)"]
  T4 --> CE["Forward to ce2 → h2"]
  T6 --> CE
```

### FRRouting (FRR): one SID mode per VRF

In FRRouting (FRR), two forms of the command can't live in the same VRF:

- per-address-family `sid vpn export auto`;
- per-VRF `sid vpn per-vrf export auto`.

The documentation doesn't say why. The lesson's own reading is that each route of the VRF then has exactly one possible source for its SID.

If the per-address-family SIDs are still configured, FRR 10.4 rejects `sid vpn per-vrf export auto` with `per-vrf sid and per-af sid are mutually exclusive` and `Failed: per-af sid is configured. Remove per-af sid before configuring per-vrf sid`. That is why Task 1 removes them first. FRR's documentation describes the per-VRF form as "a single SID is used for both IPv4 and IPv6 address families".

This rule belongs to FRR. In the RFCs a VRF may well have several SIDs at once. It also has a practical side: between removing the old SIDs and getting the new one, the VRF has no SID to advertise. FRR withdraws and re-exports the VPN routes around the change (read in the source, [bgpd/bgp_zebra.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_zebra.c)). On a live network, treat the switch as a short outage for that customer and plan it.

## Halving service SID state with End.DT46

**Predict.** After Task 1, how many service `seg6local` entries will `pe2`'s kernel hold for VRF `cust-a`? And on `pe1`, will the `Remote label` of the VPNv4 route `192.168.2.0/24` match the one of the VPNv6 route `2001:db8:2::/64`? Why?

**Task 1.** Switch `pe1` and `pe2` from per-address-family `End.DT4` / `End.DT6` SIDs to a single per-VRF **`End.DT46`** SID (`sid vpn per-vrf export auto`) for VRF `cust-a`. Remove the per-address-family SIDs first, then add the per-VRF one.

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  no sid vpn export auto
 exit-address-family
 !
 address-family ipv6 unicast
  no sid vpn export auto
 exit-address-family
 sid vpn per-vrf export auto
exit
end
```

```vendors
ios-xr:
  cmd: |
    router bgp 65000
     vrf cust-a
      address-family ipv4 unicast
       segment-routing srv6 alloc mode per-vrf
      address-family ipv6 unicast
       segment-routing srv6 alloc mode per-vrf
    # IOS-XR allocates separate per-AF DT4/DT6 or unified DT46 depending on release.
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
```

```on:pe2
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  no sid vpn export auto
 exit-address-family
 !
 address-family ipv6 unicast
  no sid vpn export auto
 exit-address-family
 sid vpn per-vrf export auto
exit
end
```

Verify that `pe2` now holds a single `End.DT46` SID in Zebra and Linux, that both VPNv4 and VPNv6 advertise that same SID on `pe1`, and that dual-stack traffic passes cleanly:

```on:pe2
show segment-routing srv6 sid
```

```bash on:pe2
ip -6 route show | grep seg6local
```

```on:pe1
show bgp ipv4 vpn 192.168.2.0/24
show bgp ipv6 vpn 2001:db8:2::/64
```

```bash on:h1
ping -c3 -W1 192.168.2.10
ping -6 -c3 -W1 2001:db8:2::10
```

After the switch, `ip -6 route show | grep seg6local` on `pe2` drops from two service entries (`End.DT4` and `End.DT6`) to a single `action End.DT46 vrftable 100` entry. In BGP, FRR now attaches behavior code 20 (`End.DT46`) to both the VPNv4 and the VPNv6 route, with the same function transposed into the label field.

On `pe1`, `show bgp ipv4 vpn 192.168.2.0/24` and `show bgp ipv6 vpn 2001:db8:2::/64` now show the same `Remote SID` and the same `Remote label`. Both halves of the SID are identical for the two families. On the wire nothing else changes. FRR's default `H.Encaps` still writes a one-SID SRH (outer `Next Header` 43), and there are no MPLS labels anywhere in the core.

Capture on `p1` while running **Ping h1 → h2 IPv4 (SRv6 L3VPN)** in **Tests** to see the SRv6 encapsulation (no MPLS labels, one outer IPv6 header and a one-SID SRH):

```bash on:p1
tcpdump -ni any -c 2 ip6 proto 43
```

`ip6 proto 43` matches packets whose outer IPv6 `Next Header` is 43, a Routing Header: here, the SRH. Each echo request should appear twice, `eth1 In` and `eth2 Out`, with:

- outer source `2001:db8:ffff::1`;
- outer destination `pe2`'s `End.DT46` SID;
- an SRH with `segleft=0`;
- the inner IPv4 packet `192.168.1.10 > 192.168.2.10`.

The destination is the same in and out. `p1` is a transit router and never processes the SRH (RFC 8754 §4.2).

Hop by hop, the customer's IPv4 packet is wrapped once at `pe1` and unwrapped once at `pe2`. The
SID `fc00:0:3:2::` is the one from our run; yours may differ.

```figure
type: stack
title: h1's IPv4 ping to h2 across the SRv6 core, hop by hop
note: "Encapsulation from RFC 8986 §5.1 (H.Encaps) and §4.8 (End.DT46); SRH layout from RFC 8754 §2."
layers:
  - {name: Ethernet, bytes: 14}
  - {name: Outer IPv6, bytes: 40, about: "added by pe1; its destination is the service SID"}
  - {name: SRH, bytes: 24, about: "8 fixed bytes plus one 16-byte segment"}
  - {name: Inner IPv4, bytes: 20, group: "the customer's packet"}
  - {name: ICMP echo, group: "the customer's packet"}
hops:
  - {at: "ce1 → pe1", values: {Inner IPv4: "192.168.1.10 → .2.10", ICMP echo: "request"}, drop: [Outer IPv6, SRH]}
  - {at: "pe1 → p1", values: {Outer IPv6: "dst fc00:0:3:2::", SRH: "SL 0, NH 4", Inner IPv4: "192.168.1.10 → .2.10", ICMP echo: "request"}}
  - {at: "p1 → pe2", values: {Outer IPv6: "dst fc00:0:3:2::", SRH: "SL 0, NH 4", Inner IPv4: "192.168.1.10 → .2.10", ICMP echo: "request"}}
  - {at: "pe2 → ce2", values: {Inner IPv4: "192.168.1.10 → .2.10", ICMP echo: "request"}, drop: [Outer IPv6, SRH]}
```

The SRH's own Next Header (`NH 4`) is the "upper-layer header" `End.DT46` reads at `pe2`: `4` here,
`41` for the IPv6 ping. The SRH is 24 bytes because its Hdr Ext Len counts 8-byte units after the
first 8 bytes (RFC 8200 §4.4): one 16-byte SID gives `2`. Together with the 40-byte outer header,
every customer packet grows by 64 bytes inside the core. For a full-size customer packet to cross
unchanged, the core links' maximum transmission unit (MTU) must be at least 64 bytes larger than
the customer's.

If it isn't, the core router drops the packet, since only the source of an IPv6 packet may fragment it. The customer then sees small pings succeed and large transfers hang. RFC 8754 recommends a larger MTU inside the domain than at its edges ([RFC 8754 §5.3](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.3)).

<details class="deeper"><summary>Going deeper: dropping the one-SID SRH</summary>

With one segment the SRH says nothing the outer destination address doesn't already say: Segments
Left is 0 and the only SID is the destination. RFC 8986 §5.2 defines **H.Encaps.Red** (reduced
encapsulation), which leaves the first SID out of the SRH, and says the SRH "MAY be omitted" when
the policy has one segment and needs no flag, tag or type-length-value (TLV) field. The outer IPv6 header's own Next Header
is then `4` or `41` directly, and the overhead drops to 40 bytes. `End.DT46` handles both shapes,
because it reads the upper-layer header after whatever extension headers are present. This lab
keeps FRR's default `H.Encaps`, so `p1`'s capture filter `ip6 proto 43` finds the SRH.

</details>

### What happened

`pe2` released its separate `End.DT4` and `End.DT6` SIDs and allocated one `End.DT46` SID bound to `vrftable 100`. So its kernel holds one service entry for the VRF. Both `192.168.2.0/24` (VPNv4) and `2001:db8:2::/64` (VPNv6) now carry that identical `fc00:0:3:...` SID in their BGP Prefix-SID attribute. The function part of the SID is the same, so the transposed `Remote label` is the same too.

On `p1`, `tcpdump` shows the outer IPv6 header (`src = 2001:db8:ffff::1`, `dst = pe2 End.DT46`) and a one-SID SRH in front of the IPv4 packet. There is no MPLS state anywhere in the core.

Step through Task 1's changes and the capture on `p1`.

```show
title: From two SIDs to one
text: Step through pe2 swapping its per-family SIDs for one End.DT46 SID, and the routes on pe1.
simplifies: Withdraw and re-advertise are shown as single UPDATEs.
tables:
  "pe1: Remote SID in BGP":
    columns: [route, SID]
    rows:
      - ["192.168.2.0/24 (VPNv4)", "pe2 End.DT4"]
      - ["2001:db8:2::/64 (VPNv6)", "pe2 End.DT6"]
simulate:
  - caption: pe2 removes the per-family SIDs and enables sid vpn per-vrf export auto. Zebra frees two SIDs and allocates one End.DT46, fc00:0:3:2::.
    ports: {pe2:eth2: {text: DT46 only, tone: ok}}
  - caption: pe2 re-advertises both routes with the same SID in attribute 40.
    send:
      - path: [pe2, p1, pe1]
        label: UPDATE x2
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE, VPNv4 NLRI: "192.168.2.0/24", VPNv6 NLRI: "2001:db8:2::/64", Attr 40 SID: "fc00:0:3:2::", Behavior: End.DT46}
        tag: [Attr 40 SID]
    tables: {"pe1: Remote SID in BGP": {set: [["192.168.2.0/24 (VPNv4)", "fc00:0:3:2::"], ["2001:db8:2::/64 (VPNv6)", "fc00:0:3:2::"]]}}
  - caption: On p1, tcpdump ip6 proto 43 shows the IPv4 packet inside one outer IPv6 header and a one-SID SRH, no MPLS, sent to fc00:0:3:2::.
    send:
      - path: [h1, ce1, pe1, p1, pe2, ce2, h2]
        label: "IPv4 in IPv6"
        color: "#2b8a3e"
        pdu: {proto: IPv6 + SRH + IPv4, Outer Src: "2001:db8:ffff::1", Outer Dst: "fc00:0:3:2::", Next Header: 43 (SRH), SRH: "1 SID, SL 0, Next Header 4"}
        tag: [Outer Dst, SRH]
```
```show
title: "Before and after Task 1, as pe2 and pe1 printed them"
text: "This lab's run: the same commands before labctl solve and 20 seconds after it."
scene:
  - {type: terminal, host: "pe2 (vtysh)", prompt: "pe2#", from: "srv6-l3vpn-end-dt46 run: show segment-routing srv6 sid, before and after Task 1"}
  - type: table
    from: "srv6-l3vpn-end-dt46 run: show bgp ipv4 vpn / ipv6 vpn on pe1, before and after Task 1"
simplifies: "The SID table is trimmed to its first three columns, and pe1's BGP entries to their Remote label and Remote SID lines."
tables:
  "pe1: what pe2 advertised":
    columns: [route, Remote SID, Remote label, means SID]
    rows:
      - ["192.168.2.0/24", "fc00:0:3::", "16", "fc00:0:3:1::"]
      - ["2001:db8:2::/64", "fc00:0:3::", "32", "fc00:0:3:2::"]
simulate:
  - caption: "Before Task 1 pe2 holds two service SIDs for cust-a, one per address family. Each prefix arrives at pe1 with its own label field, so its own SID."
    run:
      cmd: show segment-routing srv6 sid
      out: |2
         SID           Behavior    Context
         fc00:0:3::    End         -
         fc00:0:3:1::  End.DT4     VRF 'cust-a'
         fc00:0:3:2::  End.DT6     VRF 'cust-a'
         fc00:0:3:3::  End.X       Interface 'eth1'
      hl: {"End.DT4": info, "End.DT6": info}
  - caption: "After Task 1 the two are gone and one End.DT46 SID, fc00:0:3:2::, serves the VRF. In Linux it is one seg6local route, action End.DT46 vrftable 100."
    run:
      cmd: show segment-routing srv6 sid
      out: |2
         SID           Behavior    Context
         fc00:0:3::    End         -
         fc00:0:3:3::  End.X       Interface 'eth1'
         fc00:0:3:2::  End.DT46    VRF 'cust-a'
      hl: {"End.DT46": ok}
    tables: {"pe1: what pe2 advertised": {set: [["192.168.2.0/24", "fc00:0:3::", "32", "fc00:0:3:2::"], ["2001:db8:2::/64", "fc00:0:3::", "32", "fc00:0:3:2::"]]}}
    mark: {"pe1: what pe2 advertised": {"192.168.2.0/24": {Remote label: ok}}}
  - caption: "pe1 now sees label 32 on both routes: the same function, so the same SID. pe2 tells IPv4 from IPv6 by the upper-layer header type, 4 or 41."
```


```quiz
question: "After Task 1, how does pe1's VPNv4 SID for 192.168.2.0/24 compare with its VPNv6 SID for 2001:db8:2::/64?"
choices:
  - text: "They are identical: one End.DT46 SID, fc00:0:3:2::, serves the whole VRF"
    correct: true
    why: "Per-VRF allocation attaches the same SID to both families; pe2 picks the table from the upper-layer header type (4 or 41)."
  - text: "They differ by one function value"
    why: "That was the per-family End.DT4 and End.DT6 setup of the previous lab."
  - text: "VPNv6 no longer has a SID"
    why: "Both families still carry a SID, the same one."
```

```quiz
question: "How does pe2 know whether a packet on fc00:0:3:2:: holds IPv4 or IPv6?"
choices:
  - text: "From the upper-layer header type after the outer headers: 4 for IPv4, 41 for IPv6"
    correct: true
    why: "End.DT46 (RFC 8986 §4.8, and Linux's seg6_local.c) branches on that Next Header value and picks the VRF's IPv4 or IPv6 table."
  - text: "From the SID's argument bits"
    why: "The SID has no argument here; one SID serves both families."
  - text: "From a separate BGP attribute in each packet"
    why: "BGP attributes never travel in data packets."
```

```quiz
question: "You enter sid vpn per-vrf export auto while the per-address-family SIDs are still configured. What does FRR 10.4 do?"
choices:
  - text: "It rejects the command: the two forms are mutually exclusive, so the per-family SIDs must be removed first"
    correct: true
    why: "The error says so: Remove per-af sid before configuring per-vrf sid. FRR's documentation gives no reason for the rule."
  - text: "It accepts the command and removes the per-family SIDs itself"
    why: "It changes nothing and prints an error. Task 1 removes the old SIDs by hand."
  - text: "It accepts the command, and the VRF then has three service SIDs"
    why: "In the RFCs a VRF may have several SIDs at once, but FRR allows only one of the two forms per VRF."
```

## Summary

- With one SID per address family, every dual-stack VRF uses two seg6local entries, two function values and two BGP Prefix-SID values on every PE.
- End.DT46 serves both families with one SID per VRF. It is bound to an IPv4 table and an IPv6 table at once.
- The egress PE tells the families apart by the upper-layer header type, 4 for IPv4 and 41 for IPv6, and it knows that type before it removes anything.
- You replaced pe2's two service SIDs with one. Its kernel now holds one service entry for cust-a, and on pe1 both routes show the same Remote SID and the same Remote label.
- FRR allows one SID mode per VRF, so the old SIDs have to go before the new one comes. On a live network, plan the switch as a short outage for that customer.
- On the wire nothing else changes. The outer header and the one-SID SRH add 64 bytes, so the core links need an MTU at least 64 bytes larger than the customer's.
- The core now sees a single address for both families, so it can't treat them differently, and one faulty entry takes down both.
- End.DT46 needs Linux 5.14 or later, a VRF device for the table, and strict mode for VRFs.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Per-address-family allocation | One SID for each address family of a VRF, so two for a dual-stack VRF | Why dual-stack VRFs double SID state |
| Function field | The 16 bits after the locator here, which give each PE at most 65,536 function values | Why dual-stack VRFs double SID state |
| End.DT46 | Decapsulate, then look the packet up in the VRF's IPv4 or IPv6 table | How End.DT46 works, step by step |
| Upper-layer header type | The Next Header value after the outer IPv6 header and all its extension headers: 4 or 41 here | How End.DT46 works, step by step |
| Strict mode | The Linux setting in which each VRF device has a table of its own; End.DT46 needs it | How End.DT46 works, step by step |
| Per-VRF allocation | One SID for both address families of a VRF, set with the per-vrf form of the command | FRRouting (FRR): one SID mode per VRF |
| H.Encaps | FRR's default encapsulation: an outer IPv6 header plus an SRH, 64 bytes for one SID | Halving service SID state with End.DT46 |
| H.Encaps.Red | Reduced encapsulation, which leaves the first SID out of the SRH | Halving service SID state with End.DT46 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-l3vpn-end-dt46
```

## Security lens

- `End.DT46` accepts **both** IPv4 and IPv6 inner packets on a single SID. So enabling IPv6 on a VRF that only had IPv4 firewall rules can open an unfiltered IPv6 path through the same SID.
- Notice it: `show segment-routing srv6 sid` shows `End.DT46` instead of `End.DT4`, and `ip -6 route show table 100` reveals whether IPv6 routes exist inside the VRF.
- An outsider who can reach this SID gets into both of the customer's networks with one address. The filters on the SID block at the edge, and on each node, are what stops that ([RFC 8754 §5.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1)).
- Stop it: apply matching IPv4 and IPv6 filters inside every dual-stack VRF, or use separate `End.DT4` / `End.DT6` SIDs when a customer only subscribes to one address family.

## Further consideration

1. If two Linux VRF interfaces accidentally shared routing table `100`, an `End.DT46 vrftable 100` lookup would be ambiguous. How does `net.vrf.strict_mode=1` prevent cross-VRF leakage?
2. When would a service provider choose `End.DX4` SIDs (decapsulation and IPv4 cross-connect), one per Customer Edge (CE) router, instead of per-VRF `End.DT46` SIDs?

## Reference

- [RFC 8754 §4.2](https://www.rfc-editor.org/rfc/rfc8754.html#section-4.2): transit nodes don't process the SRH
- [RFC 8754 §2](https://www.rfc-editor.org/rfc/rfc8754.html#section-2) and [RFC 8200 §4.4](https://www.rfc-editor.org/rfc/rfc8200.html#section-4.4): SRH layout; Hdr Ext Len in 8-octet units, not counting the first 8
- [RFC 8986 §5.1, §5.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-5.2): H.Encaps, and H.Encaps.Red, which may omit a one-segment SRH (Going deeper)
- [RFC 8986 §4.8](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.8): `End.DT46` endpoint behavior (branch on upper-layer header 4 or 41)
- [RFC 8754 §5.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1) and [§5.3](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.3): filters around the SR domain, and a larger MTU inside it
- [RFC 8669 §3](https://www.rfc-editor.org/rfc/rfc8669.html#section-3): the BGP Prefix-SID attribute is path attribute type code 40
- [RFC 9252 §5, §5.1, §5.2](https://www.rfc-editor.org/rfc/rfc9252.html#section-5): SRv6 L3VPN service SIDs; `End.DT46` allowed for both VPNv4 and VPNv6
- [FRRouting 10.4 BGP SRv6 L3VPN Documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html#l3vpn-srv6): `sid vpn per-vrf export auto`, one SID for both families
- [FRR 10.4 source: `bgpd/bgp_vty.c`, `bgpd/bgp_mplsvpn.c`](https://github.com/FRRouting/frr/tree/stable/10.4/bgpd): the mutual-exclusion error messages; per-VRF export advertises `End.DT46`
- [Linux `net/ipv6/seg6_local.c`](https://github.com/torvalds/linux/blob/master/net/ipv6/seg6_local.c): `input_action_end_dt46()` and `decap_and_validate()`
- [Linux commit 8b532109bf88](https://github.com/torvalds/linux/commit/8b532109bf88), Andrea Mayer, June 2021: why the combined behavior was added, the strict-mode requirement and the author's own speed test; [seg6_local.c in 5.13](https://github.com/torvalds/linux/blob/v5.13/net/ipv6/seg6_local.c), which doesn't have it yet (Concepts, Background)
- [FRR 10.4 source, bgpd/bgp_zebra.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_zebra.c): VPN routes are withdrawn and exported again when Zebra releases or assigns a SID
