# Same-ASN sites (`as-override`) and the two-label data plane

## Scenario

`pe1` and `pe2` have exchanged Customer A's Virtual Private Network version 4 (VPNv4) routes and programmed two-label Multiprotocol Label Switching (MPLS) stacks (`17/144`) in Virtual Routing and Forwarding (VRF) `cust-a`, yet `h1` still cannot ping `h2`. Both Customer Edge (CE) routers (`ce1` and `ce2`) use **Autonomous System Number (ASN) `65100`**, so external Border Gateway Protocol (eBGP) loop prevention drops the remote site's routes. In this lab you enable `as-override` on both Provider Edge (PE) routers and capture the two-label MPLS stack and Penultimate Hop Popping (PHP) on the wire.

| Node | Role | Loopback (`lo`) | Interfaces |
|------|------|-----------------|------------|
| `h1` | Customer A Site 1 host | — | `eth1` `192.168.1.10/24` → `ce1` |
| `ce1` | Customer A Site 1 CE (AS 65100) | `10.255.0.4/32` | `eth1` `10.0.11.1/31` → `pe1` |
| `pe1` | PE 1 (AS 65000) | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → `p1`, `eth2` `10.0.11.0/31` (`cust-a`) |
| `p1` | Core Label Switching Router (LSR) | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `pe1`, `eth2` `10.0.2.0/31` → `pe2` |
| `pe2` | PE 2 (AS 65000) | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `p1`, `eth2` `10.0.12.0/31` (`cust-a`) |
| `ce2` | Customer A Site 2 CE (AS 65100) | `10.255.0.5/32` | `eth1` `10.0.12.1/31` → `pe2` |
| `h2` | Customer A Site 2 host | — | `eth1` `192.168.2.10/24` → `ce2` |

## Concepts for this lab

For the full background on same-ASN sites and two-label forwarding, read `mpls-reading-l3vpn-architecture`. Everything you need for this lab is taught here.

### Solving same-ASN loop prevention

In this lab every branch CE router uses the same private ASN (`AS 65100`), a design you will meet in enterprises with many branches. That collides with BGP's basic loop check: a router that finds its own AS number anywhere in a received `AS_PATH` discards the route, because the route has evidently already passed through it (Request for Comments (RFC) 4271 §9.1.2). FRR drops such a route on receipt, so it never even appears in `ce1`'s BGP table.

Follow `192.168.2.0/24` without a fix: `ce2` sends it with `AS_PATH 65100`; `pe2` carries it to `pe1` over iBGP unchanged (iBGP doesn't add the AS); `pe1` prepends its own AS on the eBGP session to `ce1`: `65000 65100`. `ce1` sees `65100`, its own AS, and discards it.

RFC 4364 §7 allows sites to share a private ASN and says the PE strips it out, but doesn't say how. Two implementation features get past this:

- **`as-override` (PE-side, provider-managed):** Before sending an eBGP Update to a CE in ASN `X`, the PE replaces every `X` in `AS_PATH` with the provider's own ASN (`65000`), turning `65000 65100` into `65000 65000`. The CE needs zero changes.
- **`allowas-in` (CE-side, customer-managed):** The CE relaxes loop detection to accept its own ASN up to `N` times. With `as-override` the provider controls the fix on its own PE instead (paired with BGP **Site of Origin (SoO)**, RFC 4364 §7 and RFC 4360 §5, when a site is dual-homed).

`as-override` replaces the AS rather than deleting it, so the path *length* stays the same (`65000 65000` is still two hops). That matters when the customer also has a backup path, such as an Internet VPN: BGP still compares honest path lengths.

On the wire the change is two numbers in one attribute. `AS_PATH` is a list of segments, each a type byte, a count of AS numbers, then the numbers themselves (RFC 4271 §4.3). Between two FRR speakers that both advertised the four-octet AS capability, each number takes 4 bytes (RFC 6793 §3). Here is the attribute in the Update `pe1` sends `ce1` for `192.168.2.0/24` after Task 1:

```figure
type: header
title: AS_PATH attribute from pe1 to ce1 for 192.168.2.0/24, after as-override
note: "Layout from RFC 4271 §4.3; four-octet AS numbers from RFC 6793 §3."
fields:
  - {name: Attribute Flags, short: Flags, bits: 8, value: "0x50", about: "Transitive (well-known) plus Extended Length, so the length takes 2 bytes"}
  - {name: Type Code, short: Type, bits: 8, value: 2, about: "AS_PATH"}
  - {name: Attribute Length, short: Length, bits: 16, value: 10, about: "bytes of value"}
  - {name: Segment Type, short: Seg type, bits: 8, value: "2 (AS_SEQUENCE)"}
  - {name: Segment Length, short: Seg len, bits: 8, value: 2, about: "number of AS numbers, not bytes"}
  - {name: First AS, bits: 32, value: 65000, about: "added by pe1 on the eBGP session"}
  - {name: Second AS, bits: 32, value: 65000, highlight: true, about: "was 65100; as-override replaced it"}
```

The flags byte says *well-known* (Optional bit 0, Transitive bit 1, as RFC 4271 §4.3 requires for every well-known attribute) and sets the Extended Length bit, so the length field is 2 bytes. A 10-byte value would fit in one, but FRR always encodes `AS_PATH` with the 2-byte length (`bgpd/bgp_attr.c`); a decoder must accept either. Without Task 1 the last field would read `65100`, and `ce1`'s loop check (RFC 4271 §9.1.2) would find its own AS there. The Segment Length is still `2` either way: that is the "honest path length" in the paragraph above.

<details class="deeper"><summary>Going deeper: why dual-homing needs Site of Origin</summary>

Picture Site 1 connected to `pe1` and to a second PE, `pe3`, both with `as-override`. `ce1` advertises `192.168.1.0/24` to both. `pe1` exports it to VPNv4; `pe3` imports it and, as it would for any remote site, advertises it to *its* CE, which is `ce1` again, with `AS_PATH 65000 65000`. `ce1` no longer sees `65100`, so it accepts its own prefix back as a route via the provider. If `ce1`'s own Local Area Network (LAN) route ever flaps, it may now point at the provider for its own subnet: a loop.

**Site of Origin** fixes it without relying on the `AS_PATH`. Each PE tags routes learned from a site with an extended community naming the site (type `0x0003`, Route Origin, for example `SoO:65000:1`), and refuses to advertise a route to a CE whose interface is configured with the same SoO. In FRR the tag can be set with a route-map (`set extcommunity soo 65000:1`) on the inbound PE–CE session, or with `neighbor <address> soo`; the FRR documentation recommends `neighbor soo` together with `as-override` or `allowas-in` to prevent such loops.

</details>

```show
title: "as-override rewrites the AS path towards the CE"
text: Simulated, Task 1. Both sites use AS 65100.
simulate:
  - caption: Without as-override, pe1 sends 192.168.2.0/24 to ce1 with AS path 65000 65100. ce1 finds its own AS 65100 and drops the route (eBGP loop prevention).
    send:
      - {from: pe1, to: ce1, label: "UPDATE", color: "#c92a2a", drop: "own AS 65100", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS path: "65000 65100", next hop: 10.0.11.0}, tag: [AS path]}
  - caption: With `neighbor 10.0.11.1 as-override`, pe1 replaces every 65100 with its own AS before sending. The path is 65000 65000, and ce1 accepts it.
    send:
      - {from: pe1, to: ce1, label: "UPDATE", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS path: "65000 65000", next hop: 10.0.11.0}, new: [AS path], tag: [AS path]}
```

### The two-label MPLS data plane

A Layer 3 Virtual Private Network (L3VPN) packet crossing `pe1–p1` carries **two** 4-byte MPLS headers (`+8 bytes` overhead, RFC 3032 §2.1, RFC 4364 §5): an **outer Label Distribution Protocol (LDP) transport label** (`S=0`, not bottom of stack) and an **inner Virtual Private Network (VPN) service label** (`S=1`, bottom of stack):

```mermaid
block-beta
  columns 4
  a["pe1 → p1 (106 B):"] b["LDP 17 (S=0)"] c["VPN 144 (S=1)"] d["IPv4 192.168.2.10"]
  e["p1 → pe2 (102 B):"] f["(PHP popped 17)"] g["VPN 144 (S=1)"] h["IPv4 192.168.2.10"]
```

1. **`pe1` (Ingress PE):** Looks up `192.168.2.10` in VRF `cust-a`, pushes inner VPN label `144` (`S=1`) and outer LDP label `17` (`S=0`), and sends a **106-byte** frame to `p1`.
2. **`p1` (BGP-free P router):** Reads **only** top label `17`, pops it via PHP, and sends a **102-byte** single-label frame (`Label: 144, S=1`) to `pe2`. PHP never exposes the customer Internet Protocol version 4 (IPv4) packet before VRF demultiplexing.
3. **`pe2` (Egress PE):** Pops label `144` (`144 dev cust-a proto bgp`), does one IPv4 lookup inside VRF `cust-a`, and forwards plain IPv4 to `ce2` → `h2`.

```show
title: "Two labels, hop by hop"
text: Simulated with this lab's labels after Task 1. Label numbers are from one run of the lab; yours may differ.
simulate:
  - caption: pe1 finds 192.168.2.0/24 in VRF cust-a via 10.255.0.3, VPN label 144, and LDP label 17 towards 10.255.0.3. It pushes both; the frame grows by 8 bytes.
    send:
      - {from: pe1, to: p1, label: "[17|144] 106 B", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: "17, S=0", inner label: "144, S=1", frame: 106 bytes}, tag: [outer label, inner label]}
  - caption: p1 reads only the top label. pe2 advertised implicit null for its loopback, so p1 pops 17. Label 144 is now on top, still hiding the customer packet.
    send:
      - {from: p1, to: pe2, label: "[144] 102 B", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "144, S=1", frame: 102 bytes}, new: [label, frame]}
  - caption: pe2's LFIB says 144 means "pop and look up in VRF cust-a". It routes the plain IPv4 packet to ce2.
    send:
      - {path: [pe2, ce2, h2], label: "IPv4", color: "#2b8a3e", pdu: {proto: IPv4, destination: 192.168.2.10, VRF: cust-a}}
```

<details class="deeper"><summary>Going deeper: two-label MTU overhead</summary>

Every Layer 3 Virtual Private Network (L3VPN) packet grows by **8 bytes** (two 4-byte MPLS shims) on PE–P links (`106 bytes` vs `98 bytes` for standard Internet Control Message Protocol (ICMP)). If core links run a strict 1500-byte Maximum Transmission Unit (MTU) without MPLS headroom, full-sized 1500-byte customer Transmission Control Protocol (TCP) segments with the Don't Fragment (DF) bit set (`DF=1`) drop silently — a failure mode explored in `mpls-ldp-mtu-label-stack`.

</details>

## Before you start

- `mpls-l3vpn-rd-rt-labels`: VPNv4 routes exchanged and two-label stacks installed in VRF `cust-a` on `pe1` and `pe2`.

## Same-ASN sites (`as-override`) and the two-label data plane

Enabling `as-override` on `pe1` and `pe2` lets both CEs accept each other's subnets without touching CE configuration, turning up end-to-end forwarding across the BGP-free core.

```show
title: Two-label push at PE, outer-label PHP at P, and VRF demux at egress PE
text: "Step through one echo request from h1 to h2 after Task 1. To see it live, run Steady ping h1 → h2 in Tests and start the card on p1–pe2, then compare the requests with the replies. Label numbers are from one run of the lab; yours may differ."
live: {link: "p1:eth2", filter: "mpls", label: "L3VPN MPLS", color: "#e8590c"}
simulate:
  - caption: h1 sends a ping for 192.168.2.10. ce1 routes it as plain IPv4 to pe1, where it arrives on eth2 in VRF cust-a.
    send:
      - {path: [h1, ce1, pe1], label: "IPv4 192.168.2.10", color: "#e8590c", pdu: {proto: ICMP echo request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}, tag: [Destination IP]}
  - caption: pe1 finds 192.168.2.0/24 in cust-a with next hop 10.255.0.3 and VPN label 144. It pushes two labels, 144 at the bottom (S=1) and LDP's 17 for pe2's loopback on top (S=0).
    send:
      - {from: pe1, to: p1, label: "MPLS [17 (S=0) | 144 (S=1)]", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: "17, S=0", inner label: "144, S=1"}, tag: [outer label, inner label]}
  - caption: p1 reads only the top label. pe2 asked for implicit null on 10.255.0.3, so p1 pops 17 and sends the frame with just label 144.
    send:
      - {from: p1, to: pe2, label: "PHP pop 17 → MPLS [144 (S=1)]", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, label: "144, S=1"}, tag: [label]}
  - caption: Label 144 tells pe2 which VRF the packet belongs to. pe2 pops it, looks up 192.168.2.10 in cust-a and sends plain IPv4 out of eth2 to ce2, which delivers it to h2.
    send:
      - {path: [pe2, ce2, h2], label: "IPv4 192.168.2.10", color: "#2b8a3e", pdu: {proto: ICMP echo request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}, tag: [Destination IP]}
```

**Predict:** On the `p1–pe2` link during a ping from `h1` to `h2`, how many MPLS labels will appear on the ICMP echo **request** (`p1 → pe2`) versus the ICMP echo **reply** (`pe2 → p1`), and what will the `S` (Bottom of Stack) bit be on each label?

**Task 1.** Enable `as-override` toward `ce1` on `pe1` and toward `ce2` on `pe2` inside `router bgp 65000 vrf cust-a`:

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  neighbor 10.0.11.1 as-override
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     address-family ipv4 vrf cust-a
      neighbor 10.0.11.1 as-override
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

```on:pe2
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  neighbor 10.0.12.1 as-override
 exit-address-family
exit
end
```

Verify on `ce1` that `192.168.2.0/24` is accepted with `AS_PATH` rewritten to `65000 65000`, and ping `h2` from `h1`:

```on:ce1
show bgp ipv4 unicast
```

```bash on:h1
ping -c 4 192.168.2.10
```

Start **Steady ping h1 → h2 (30 s)** in **Tests** and open **Capture** on `p1–pe2` with the **MPLS** preset (`mpls`). Both directions appear side by side:

> **Your label numbers may differ.** The labels shown here come from one run of the lab. FRR's `zebra` hands out label blocks in the order the daemons ask for them, and each daemon picks labels from its block in the order it learns prefixes, so the numbers can change between starts (`show debugging label-table` shows which blocks each daemon got). Working through the series in order, LDP already holds `16`–`79` and `80`–`143` by the time BGP asks, so the VPN label is `144`; if BGP asks first, within about a minute of the lab starting, it is `80`. What each label does, push, swap or pop, does not change.

```text
# Forward (p1 → pe2): 102 bytes — p1 popped outer LDP label 17 (PHP), leaving VPN label 144
Frame 1: 102 bytes on wire on interface eth2
MultiProtocol Label Switching Header, Label: 144, Exp: 0, S: 1, TTL: 62
Internet Protocol Version 4, Src: 192.168.1.10, Dst: 192.168.2.10

# Return (pe2 → p1): 106 bytes — pe2 pushed outer LDP label 16 (S=0) + inner VPN label 144 (S=1)
Frame 2: 106 bytes on wire on interface eth2
MultiProtocol Label Switching Header, Label: 16, Exp: 0, S: 0, TTL: 62
MultiProtocol Label Switching Header, Label: 144, Exp: 0, S: 1, TTL: 62
Internet Protocol Version 4, Src: 192.168.2.10, Dst: 192.168.1.10
```

### What if an RT doesn't match?

Try it (exploration, not a graded task): temporarily change `pe1`'s import Route Target (RT) to `65000:999` and compare `show bgp ipv4 vpn` against `show ip route vrf cust-a`:

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  no rt vpn both 65000:100
  rt vpn export 65000:100
  rt vpn import 65000:999
 exit-address-family
exit
end
```

Give `bgpd` a second or two to re-run the import (pasted in the same block, the shows can still list the old route), then compare:

```on:pe1
show bgp ipv4 vpn
show ip route vrf cust-a
```

`192.168.2.0/24` stays in `show bgp ipv4 vpn`, yet vanishes from `show ip route vrf cust-a` because its RT (`65000:100`) no longer matches `pe1`'s import RT. Restore `rt vpn both 65000:100` before running checks:

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  no rt vpn import 65000:999
  rt vpn both 65000:100
 exit-address-family
exit
end
```

### What happened

Adding `as-override` caused `pe1` and `pe2` to rewrite `65100` → `65000` before advertising to each CE, so both CEs accepted the remote Local Area Network (LAN) with `AS_PATH 65000 65000`. In the data plane, `pe1` pushed `[17 | 144]`, `p1` popped outer label `17` via PHP without reading the inner IP header, and `pe2` popped VPN label `144` straight into Linux VRF `cust-a`. Meanwhile `p1` still holds zero customer routes and zero BGP configuration.

> **Think about it:** Suppose Customer A connects Site 1 (`ce1`) to **two** PEs (`pe1` and `pe3`) for redundancy, and both PEs run `as-override`. Trace what happens when `pe1` advertises `192.168.1.0/24` to `pe3`, and `pe3` rewrites `65100` to `65000` and advertises it back to `ce1`! How does the **SoO** extended community (RFC 4364 §7, RFC 4360 §5) stop that loop?

```quiz
question: "What does `as-override` on pe1 change?"
choices:
  - text: "It makes ce1 accept routes containing its own AS"
    why: "That is allowas-in, configured on the CE. as-override acts on the PE."
  - text: "pe1 replaces the CE's AS number in the AS path with its own before advertising to that CE"
    correct: true
    why: "65000 65100 becomes 65000 65000, so ce1's loop check no longer finds 65100."
  - text: "It removes the AS path entirely"
    why: "The path keeps its length; only the matching AS numbers are replaced."
```

```quiz
question: "On the p1–pe2 link, how many labels does an h1 → h2 packet carry, and why?"
choices:
  - text: "Two, the LDP label and the VPN label"
    why: "p1 popped the LDP label as the penultimate hop to pe2."
  - text: "One, the VPN label, because p1 popped the LDP label (PHP)"
    correct: true
    why: "pe2 advertised implicit null for its loopback; the VPN label stays so pe2 knows the VRF."
  - text: "None; p1 delivers plain IPv4"
    why: "PHP only removes the transport label. The VPN label must reach pe2."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-as-override-dataplane
```

## Security lens

- Enabling `as-override` disables standard BGP `AS_PATH` loop detection for that customer's ASN; on a dual-homed site without Site of Origin (`SoO`), a misconfigured or malicious CE can cause persistent routing loops across the provider backbone.
- Because `p1` forwards purely on labels without inspecting customer IP headers, MPLS L3VPN provides logical traffic separation — **not** encryption; an attacker tapping the `pe1–p1` fiber can read plaintext customer IPv4 payloads beneath the two MPLS labels.
- Notice it: `show bgp ipv4 unicast` on `ce1` shows rewritten `65000 65000` AS paths, and packet capture on `p1–pe2` shows unencrypted inner IPv4 packets under the label stack.
- Stop it: pair `as-override` with `SoO` extended communities on dual-homed sites, and use Internet Protocol Security (IPsec) or Transport Layer Security (TLS) inside the VPN when confidentiality over the carrier backbone is required.

## Further consideration

1. **Dual-homed sites with `as-override`:** Why does `allowas-in` on a CE have the same dual-homed loop hazard as `as-override` on a PE, and why is BGP `SoO` (RFC 4360 §5) needed regardless of which side overrides loop detection?
2. **PHP and the two-label stack:** On `p1–pe2`, `p1` popped outer label `17`, leaving inner VPN label `144` (`S=1`). What would happen if `pe2` advertised `imp-null` for the *inner* VPN label too?

## Reference

- [RFC 4271 §4.3](https://www.rfc-editor.org/rfc/rfc4271#section-4.3): path attribute flags and the AS_PATH segment layout; [RFC 6793 §3](https://www.rfc-editor.org/rfc/rfc6793#section-3): four-octet AS numbers in AS_PATH
- [FRR source, `bgpd/bgp_attr.c`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_attr.c): AS_PATH written with the Transitive and Extended Length flags
- [RFC 4364 §5 & §7](https://www.rfc-editor.org/rfc/rfc4364#section-5): Two-label MPLS forwarding and Site of Origin (`SoO`)
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2): routes with the local AS in `AS_PATH` are excluded
- Live capture from this lab (FRR 10.4, Dec 2026, series run in order): `show mpls table` on `pe2` (`144 BGP cust-a`) and the ping on `p1:eth2` (102-byte request with label 144, 106-byte reply with 16/144)
- [RFC 4360 §5](https://www.rfc-editor.org/rfc/rfc4360#section-5): Route Origin Extended Community (`0x0003`)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032#section-2.1): MPLS label stack Bottom-of-Stack (`S`) bit
- [FRR 10.4 BGP L3VPN documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): `neighbor <ip> as-override`
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `neighbor allowas-in`, `neighbor as-override`, `neighbor soo`, `set extcommunity soo` (Concepts, Going deeper)
