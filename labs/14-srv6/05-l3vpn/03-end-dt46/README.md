# Consolidating with End.DT46: one SID per dual-stack VRF

## Scenario

Customer A now has working dual-stack Layer 3 Virtual Private Network (L3VPN) connectivity between `h1` and `h2`, but `pe1` and `pe2` each allocate **two** Segment Routing over IPv6 (SRv6) service Segment Identifiers (SIDs) for Virtual Routing and Forwarding (VRF) instance `cust-a`: one `End.DT4` for Internet Protocol version 4 (IPv4) and one `End.DT6` for Internet Protocol version 6 (IPv6). In this lab you consolidate both onto a single per-VRF **`End.DT46`** SID and confirm single-header encapsulation on `p1`.

| Node | Role | Current service SIDs | Target service SID |
|------|------|----------------------|--------------------|
| `pe1` | Site 1 Provider Edge (PE) | `End.DT4` + `End.DT6` | single `End.DT46` (`vrftable 100`) |
| `p1` | IPv6-only core | none | forwards `fc00:0:1::/48`, `fc00:0:3::/48` |
| `pe2` | Site 2 PE | `End.DT4` + `End.DT6` | single `End.DT46` (`vrftable 100`) |

## Concepts for this lab

The previous labs brought up IPv6 Multiprotocol Border Gateway Protocol (MP-BGP) and exported VRF `cust-a` with separate `End.DT4` and `End.DT6` service SIDs. This lab halves per-VRF SID state using `End.DT46` and verifies bare IPv6-only encapsulation across `p1`; for the full service-SID comparison, see `srv6-reading-vpn-and-services`.

### Why dual-stack VRFs double SID state

With per-address-family allocation (`sid vpn export auto` under each address family), every dual-stack VRF consumes **two** local `seg6local` entries on every PE, **two** Function values from the router's locator chunk, and two distinct Border Gateway Protocol (BGP) Prefix-SID values. On a service provider PE hosting 4,000 dual-stack enterprise VRFs, that means 8,000 local SID entries and twice as many unique Prefix-SID attributes to advertise and track across the backbone.

### How `End.DT46` works step by step (RFC 8986 §4.9)

**`End.DT46`** (**Endpoint with Decapsulation and Specific IP Table Lookup**, Request for Comments, RFC 8986 §4.9) collapses both address families onto **one** SID per VRF. In BGP, `pe2` attaches that single `End.DT46` SID inside Prefix-SID Attribute Type 40 to *both* its `VPNv4` and `VPNv6` updates for VRF `cust-a`, so `pe1` encapsulates IPv4 and IPv6 traffic for Customer A toward the exact same outer IPv6 destination address.

When an encapsulated packet arrives at `pe2`'s `End.DT46` SID, the Linux kernel runs four checks in order. First, if a Segment Routing Header (SRH) is present, it verifies `Segments Left == 0` (otherwise it drops the packet). Second, it strips the 40-byte outer IPv6 header (and any SRH). Third, it inspects the 4-bit Internet Protocol (IP) Version nibble at the start of the exposed inner header — `4` routes the packet into VRF `cust-a`'s IPv4 table (`100`), `6` routes it into VRF `cust-a`'s IPv6 table (`100`), and any other value is dropped. Fourth, it decrements the inner Time to Live (TTL) or Hop Limit and forwards toward `ce2`.

```mermaid
flowchart TD
  P["Packet arrives at pe2<br/>dst = End.DT46 SID"] --> D["Strip outer IPv6 header"]
  D --> V{"Inner IP version?"}
  V -->|Version 4| T4["Lookup IPv4 in VRF cust-a (table 100)"]
  V -->|Version 6| T6["Lookup IPv6 in VRF cust-a (table 100)"]
  T4 --> CE["Forward to ce2 → h2"]
  T6 --> CE
```

### FRR mutual exclusivity and reading `p1`'s capture

In FRRouting (FRR), per-address-family `sid vpn export auto` and per-VRF `sid vpn per-vrf export auto` are mutually exclusive inside the same VRF so BGP can never advertise conflicting SIDs for one tenant; you must remove the per-AF commands before enabling `per-vrf`. After switching, `ip -6 route show | grep seg6local` on `pe2` drops from two entries (`End.DT4` and `End.DT6`) to a single `action End.DT46 vrftable 100` entry.

On `pe1`, checking `show bgp ipv4 vpn 192.168.2.0/24` alongside `show bgp ipv6 vpn 2001:db8:2::/64` confirms both address families now resolve to that identical `Remote SID`. On `p1`, `tcpdump -ni any ip6 proto 4` matches packets whose outer IPv6 `Next Header` is `4` (IPv4-in-IPv6 directly), confirming zero SRH and zero Multiprotocol Label Switching (MPLS) labels in the core.

## Before you start

- `srv6-l3vpn-end-dt4-dt6`: per-address-family `End.DT4` and `End.DT6` service SIDs advertised in MP-BGP.

## Halving service SID state with End.DT46

**Predict.** After replacing per-address-family `sid vpn export auto` with `sid vpn per-vrf export auto` on `pe1` and `pe2`, how will `pe1`'s VPNv4 SID for `192.168.2.0/24` compare to its VPNv6 SID for `2001:db8:2::/64`?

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
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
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

Capture on `p1` while running **Ping h1 → h2 IPv4 (SRv6 L3VPN)** in **Tests** to see the single-header SRv6 encapsulation (zero MPLS labels and zero SRH):

```bash on:p1
tcpdump -ni any -c 2 ip6 proto 4
```

```text
eth1 In  IP6 2001:db8:ffff::1 > fc00:0:3:1::: IP 192.168.1.10 > 192.168.2.10: ICMP echo request, id 42, seq 1, length 64
eth2 Out IP6 2001:db8:ffff::1 > fc00:0:3:1::: IP 192.168.1.10 > 192.168.2.10: ICMP echo request, id 42, seq 1, length 64
```

### What happened

`pe2` released its separate `End.DT4` and `End.DT6` SIDs and allocated one `End.DT46` SID bound to `vrftable 100`. Both `192.168.2.0/24` (VPNv4) and `2001:db8:2::/64` (VPNv6) now carry that identical `fc00:0:3:...` SID in their BGP Prefix-SID attribute. On `p1`, `tcpdump` confirms the core sees only a 40-byte IPv6 header (`src = 2001:db8:ffff::1`, `dst = pe2 End.DT46`, `Next Header = 4`), with no SRH and no MPLS state anywhere in the core.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-l3vpn-end-dt46
```

## Security lens

- Because `End.DT46` accepts **both** IPv4 and IPv6 inner packets on a single SID, enabling IPv6 on a VRF that only had IPv4 firewall rules can expose an unfiltered IPv6 attack surface through the same SID.
- Notice it: `show segment-routing srv6 sid` shows `End.DT46` instead of `End.DT4`, and `ip -6 route show table 100` reveals whether IPv6 routes exist inside the VRF.
- Stop it: apply matching IPv4 and IPv6 filters inside every dual-stack VRF, or use separate `End.DT4` / `End.DT6` SIDs when a customer only subscribes to one address family.

## Further consideration

1. If two Linux VRF interfaces accidentally shared routing table `100`, an `End.DT46 vrftable 100` lookup would be ambiguous. How does `net.vrf.strict_mode=1` prevent cross-VRF leakage?
2. When would a service provider choose per-CE `End.DX4` SIDs instead of per-VRF `End.DT46` SIDs?

## Reference

- [RFC 8986 §4.9](https://www.rfc-editor.org/rfc/rfc8986#section-4.9): `End.DT46` endpoint behavior
- [RFC 9252 §5](https://www.rfc-editor.org/rfc/rfc9252#section-5): SRv6 L3VPN service SIDs
- [FRRouting 10.4 BGP SRv6 L3VPN Documentation](https://docs.frrouting.org/en/latest/bgp.html#srv6-l3vpn): `sid vpn per-vrf export auto`
