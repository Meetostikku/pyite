# Same-ASN sites (`as-override`) and the two-label data plane

## Introduction

**The problem.** In this lab every branch Customer Edge (CE) router uses the same private Autonomous System Number (ASN), Autonomous System (AS) `65100`. You will meet this design in enterprises with many branches. It collides with the basic loop check of the Border Gateway Protocol (BGP). A router that finds its own AS number anywhere in a received `AS_PATH` leaves the route out of its selection: it has evidently passed through that AS already (Request for Comments (RFC) 4271 §9.1.2). FRRouting (FRR) drops such a route on receipt, so it never even appears in `ce1`'s BGP table.

**Where it came from.** `mpls-reading-l3vpn-architecture` tells where the Layer 3 Virtual Private
Network (L3VPN) design came from. BGP's loop check was made for separate networks, and there it does
its job well. It only gets in the way when one customer, whose sites all use
the same number, sits on both sides of the provider. The section after it in Concepts looks at why
a company numbers its sites alike at all.

**Where this lab fits.** This is the fourth lab of the `mpls-l3vpn` series, after
`mpls-l3vpn-rd-rt-labels` sent the customer's routes across the core. Here the last obstacle falls,
the first ping crosses the VPN, and you see its two labels on the wire. The next lab,
`mpls-l3vpn-label-allocation`, looks at the inner of those two labels.

## Before you start

- `mpls-l3vpn-rd-rt-labels`: Route Distinguishers, Route Targets and service labels in a Virtual Private Network (VPN). Customer routes are exchanged and two-label stacks installed for `cust-a` on `pe1` and `pe2`.
- From the label distribution labs: penultimate hop popping, where the last router before the destination removes the top label because it was asked for implicit null.

## Scenario

`pe1` and `pe2` have exchanged Customer A's Virtual Private Network (VPN) routes, in the VPN-IPv4 (VPNv4) address family. They have programmed two-label Multiprotocol Label Switching (MPLS) stacks (`17/144`) in the Virtual Routing and Forwarding (VRF) instance `cust-a`. Yet `h1` still cannot ping `h2`.

The reason: both Customer Edge (CE) routers, `ce1` and `ce2`, use **Autonomous System Number (ASN) `65100`**. External Border Gateway Protocol (eBGP) loop prevention therefore drops the remote site's routes. In this lab you enable `as-override` on both Provider Edge (PE) routers. Then you capture the two-label MPLS stack on the wire, and watch Penultimate Hop Popping (PHP) remove the outer label.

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

**Why number the sites alike in the first place?** The VPN design allows it. As the lesson's own example, a company with 300 branches can put one CE configuration everywhere instead of keeping a register of AS numbers. The supply of private numbers is limited too: the original 16-bit range has 1,023 of them, 64512 to 65534 ([RFC 6996 §5](https://www.rfc-editor.org/rfc/rfc6996.html#section-5)).

The authors of BGP/MPLS VPNs, Eric Rosen and Yakov Rekhter, wrote in their first version in 1999 that every CE outside a transit network can use the same ASN ([RFC 2547 §6](https://www.rfc-editor.org/rfc/rfc2547.html#section-6)). In an ordinary network the loop check is right: seeing your own AS means a loop.

The lesson's own reading of the clash: in a VPN the same number can also mean "another branch of the same company", and BGP can't tell the two apart.

Follow `192.168.2.0/24` without a fix:

1. `ce2` sends it with `AS_PATH 65100`.
2. `pe2` carries it to `pe1` over internal BGP (iBGP). iBGP doesn't add the AS, so the path is unchanged.
3. `pe1` adds its own AS on the eBGP session to `ce1`: `65000 65100`.
4. `ce1` sees `65100`, its own AS, and discards the route.

**The fixes.** RFC 4364 §7 allows sites to share a private ASN, and says the PE strips it out, but not how. Two implementation features get past the check:

- **`as-override` (on the PE, run by the provider).** Before sending an eBGP Update to a CE in ASN `X`, the PE replaces every `X` in `AS_PATH` with the provider's own ASN (`65000`). `65000 65100` becomes `65000 65000`. The CE needs no changes.
- **`allowas-in` (on the CE, run by the customer).** The CE relaxes its loop check to accept its own ASN up to `N` times.

Neither feature is part of the BGP standard. RFC 4271 says that a router set to accept its own AS number is outside its scope ([RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2)). The Internet Engineering Task Force (IETF) working group for BGP lists the override among common features that no RFC describes ([working group wiki](https://wiki.ietf.org/group/idr/DeFactoBGPFeatures)). So read each vendor's documentation for the details.

**What both cost** (the lesson's own reasoning). The loop check worked because the path told the truth about where a route had been. One fix edits that record and the other ignores part of it, so the check no longer protects this customer. With one PE per site nothing can loop back, and the loss does no harm. With two, something else has to do the check's job.

This lab uses `as-override`, so the provider controls the fix on its own PE. When a site connects to two PEs, either fix also needs BGP **Site of Origin (SoO)** (RFC 4364 §7, RFC 4360 §5); the fold below explains why.

`as-override` replaces the AS rather than deleting it. So the path *length* stays the same: `65000 65000` is still two hops. That matters when the customer also has a backup path, such as a VPN over the Internet. BGP still compares honest path lengths.

On the wire the change is two numbers in one attribute. `AS_PATH` is a list of segments. Each segment is a type byte, a count of AS numbers, then the numbers themselves (RFC 4271 §4.3). Between two FRR routers that both advertised the four-octet AS capability, each number takes 4 bytes (RFC 6793 §3). Here is the attribute in the Update `pe1` sends `ce1` for `192.168.2.0/24` after Task 1:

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

The flags byte says *well-known*: Optional bit 0, Transitive bit 1, as RFC 4271 §4.3 requires for every well-known attribute. It also sets the Extended Length bit, so the length field is 2 bytes. A 10-byte value would fit in one, but FRR always encodes `AS_PATH` with the 2-byte length (`bgpd/bgp_attr.c`). A decoder must accept either.

Without Task 1 the last field would read `65100`, and `ce1`'s loop check (RFC 4271 §9.1.2) would find its own AS there. The Segment Length is `2` either way: that is the "honest path length" from above.

<details class="deeper"><summary>Going deeper: why dual-homing needs Site of Origin</summary>

Picture Site 1 connected to `pe1` and to a second PE, `pe3`, both with `as-override`. `ce1` advertises `192.168.1.0/24` to both. `pe1` exports it to VPNv4. `pe3` imports it and, as it would for any remote site, advertises it to *its* CE. That CE is `ce1` again, and the path is `AS_PATH 65000 65000`. `ce1` no longer sees `65100`, so it accepts its own prefix back, as a route via the provider. If `ce1`'s own Local Area Network (LAN) route ever flaps, it may now point at the provider for its own subnet: a loop.

**Site of Origin** fixes it without relying on the `AS_PATH`. The rule behind it is short: a route that carries a site's mark must never be sent to any CE at that site ([RFC 4364 §8](https://www.rfc-editor.org/rfc/rfc4364.html#section-8)). In the lesson's own words, the mark names the *site*, where the AS number had come to name the whole company.

Each PE tags routes learned from a site with an extended community naming the site: type `0x0003`, Route Origin, for example `SoO:65000:1`. A PE then refuses to advertise a route to a CE whose interface has the same SoO. In FRR you can set the tag with a route-map (`set extcommunity soo 65000:1`) on the inbound PE–CE session, or with `neighbor <address> soo`. The FRR documentation recommends `neighbor soo` together with `as-override` or `allowas-in` to prevent such loops.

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

```show
title: "What ce1 sees before and after as-override"
text: "A real run of this lab on ce1: its BGP table before Task 1, the counter that says why it is short, and the table after."
scene:
  type: terminal
  host: "ce1 (vtysh)"
  prompt: "ce1#"
  from: "mpls-l3vpn-as-override-dataplane, ce1 before and after Task 1"
simplifies: "The table headers and most of the neighbor output are trimmed; the lines shown are as printed."
simulate:
  - caption: "Before Task 1, ce1 has only its own two routes. Nothing from site 2 is there."
    run:
      cmd: show bgp ipv4 unicast
      out: |2
             Network          Next Hop            Metric LocPrf Weight Path
         *>  10.255.0.4/32    0.0.0.0                  0         32768 i
         *>  192.168.1.0/24   0.0.0.0                  0         32768 i

        Displayed 2 routes and 2 total paths
  - caption: "The neighbor counters say why: pe1 sent routes, but ce1 accepted none. Four were dropped because ce1 found its own AS, 65100, in the path (AS-PATH loop)."
    run:
      cmd: show bgp neighbors 10.0.11.0
      out: |2
          Prefix statistics:
            AS-PATH loop: 4
            Originator loop: 0
            Cluster loop: 0
          0 accepted, 2 sent prefixes
      hl: {"AS-PATH loop: 4": bad, "0 accepted": bad}
  - caption: "After Task 1, pe1 puts its own AS in place of 65100. The path ce1 receives is 65000 65000, so it accepts site 2's LAN, 192.168.2.0/24."
    run:
      cmd: show bgp ipv4 unicast
      out: |2
             Network          Next Hop            Metric LocPrf Weight Path
         *>  10.255.0.4/32    0.0.0.0                  0         32768 i
         *>  10.255.0.5/32    10.0.11.0                0             0 65000 65000 i
         *>  192.168.1.0/24   0.0.0.0                  0         32768 i
         *                    10.0.11.0                              0 65000 65000 i
         *>  192.168.2.0/24   10.0.11.0                0             0 65000 65000 i

        Displayed 4 routes and 5 total paths
      hl: {"65000 65000": ok}
```

### The two-label MPLS data plane

A Layer 3 Virtual Private Network (L3VPN) packet crossing `pe1–p1` carries **two** 4-byte MPLS headers, 8 bytes of overhead (RFC 3032 §2.1, RFC 4364 §5). Each has a Bottom of Stack bit, `S`:

- the **outer label** comes from the Label Distribution Protocol (LDP) and gets the packet to `pe2` (`S=0`, not bottom of stack);
- the **inner label** is the VPN service label and tells `pe2` which VRF the packet is for (`S=1`, bottom of stack).

**Why two, when one could carry the packet?** The lesson's own analogy: think of a parcel for one person in a large office building. The street address gets it to the building, and only the front desk needs to know the room. With a single label per customer route, the core router would need an entry for every route of every customer. RFC 4364 calls that a severe scalability problem, because the provider's size would be limited by what one router can hold ([RFC 4364 §1.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.5)).

With two labels, the core router needs to know only the way to the PEs, and all the customer detail stays at the edge ([RFC 4364 §5](https://www.rfc-editor.org/rfc/rfc4364.html#section-5)). The price is an extra 4 bytes per packet compared with one label, and, in the lesson's own reading, a core that can't tell you which customer a packet belongs to.

```mermaid
block-beta
  columns 4
  a["pe1 → p1 (106 B):"] b["LDP 17 (S=0)"] c["VPN 144 (S=1)"] d["IPv4 192.168.2.10"]
  e["p1 → pe2 (102 B):"] f["(PHP popped 17)"] g["VPN 144 (S=1)"] h["IPv4 192.168.2.10"]
```

1. **`pe1` (ingress PE)** looks up `192.168.2.10` in VRF `cust-a`. It pushes inner VPN label `144` (`S=1`) and outer LDP label `17` (`S=0`), and sends a **106-byte** frame to `p1`.
2. **`p1` (the BGP-free Provider (P) router)** reads **only** the top label, `17`. It pops it (PHP) and sends a **102-byte** frame with one label (`Label: 144, S=1`) to `pe2`. The VPN label stays on, so the customer's Internet Protocol version 4 (IPv4) packet is never exposed before `pe2` picks the VRF.
3. **`pe2` (egress PE)** pops label `144` (`144 dev cust-a proto bgp`). It does one IPv4 lookup inside VRF `cust-a` and forwards plain IPv4 to `ce2` → `h2`.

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

<details class="deeper"><summary>Going deeper: two-label Maximum Transmission Unit (MTU) overhead</summary>

Every L3VPN packet grows by **8 bytes**, two 4-byte MPLS shims, on PE–P links. A standard Internet Control Message Protocol (ICMP) ping frame is `98 bytes` without labels and `106 bytes` with them. Suppose core links run a strict 1500-byte MTU with no room for MPLS headers. Then full-sized 1500-byte customer Transmission Control Protocol (TCP) segments with the Don't Fragment (DF) bit set (`DF=1`) are dropped silently. `mpls-ldp-mtu-label-stack` explores that failure.

</details>

## Part 1 — Same-ASN sites (`as-override`) and the two-label data plane

Enabling `as-override` on `pe1` and `pe2` lets both CEs accept each other's subnets, with no change to the CE configuration. That turns up end-to-end forwarding across the BGP-free core.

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

**Predict:** The card follows the Internet Control Message Protocol (ICMP) echo **request**. Now think about the echo **reply** on the same `p1–pe2` link, going `pe2 → p1`. How many MPLS labels will it carry, what will the `S` (Bottom of Stack) bit be on each, and how big will the frame be compared with the request?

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

Start **Steady ping h1 → h2 (30 s)** in **Tests** and open **Capture** on `p1–pe2` with the **MPLS** preset (`mpls`). Both directions appear side by side. (Exp is an older name for the label's Traffic Class field, which a later lab in this series covers.)

> **Your label numbers may differ.** The labels shown here come from one run of the lab. FRR's `zebra` hands out label blocks in the order the daemons ask for them. Each daemon picks labels from its block in the order it learns prefixes. So the numbers can change between starts (`show debugging label-table` shows which blocks each daemon got). Working through the series in order, LDP already holds `16`–`79` and `80`–`143` by the time BGP asks, so the VPN label is `144`. If BGP asks first, within about a minute of the lab starting, it is `80`. What each label does, push, swap or pop, does not change.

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

Try it (exploration, not a graded task). Temporarily change `pe1`'s import Route Target (RT) to `65000:999`, then compare `show bgp ipv4 vpn` with `show ip route vrf cust-a`:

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

Give `bgpd` a second or two to re-run the import, then compare. (If you paste the show commands in the same block, they can still list the old route.)

```on:pe1
show bgp ipv4 vpn
show ip route vrf cust-a
```

`192.168.2.0/24` stays in `show bgp ipv4 vpn`, yet vanishes from `show ip route vrf cust-a`. Its RT (`65000:100`) no longer matches `pe1`'s import RT. Restore `rt vpn both 65000:100` before running checks:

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

With `as-override`, `pe1` and `pe2` rewrote `65100` → `65000` before advertising to each CE. So both CEs accepted the remote LAN with `AS_PATH 65000 65000`.

In the data plane, `pe1` pushed `[17 | 144]`. `p1` popped outer label `17` (PHP) without reading the inner IP header. `pe2` popped VPN label `144` straight into the Linux VRF `cust-a`. On the way back, `pe2` pushed its own pair, `[16 | 144]`, which is why the reply is 4 bytes longer on `p1–pe2`. `p1` still holds no customer routes and no BGP configuration.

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

## Summary

- BGP leaves out a route whose AS path contains the router's own AS number. When every branch uses the same private number, that check rejects the other branches' routes.
- With AS override, the provider's PE replaces the customer's AS number with its own before advertising to the customer router. The customer router needs no change.
- The other fix runs on the customer router, which accepts its own AS number a limited number of times. Both fixes weaken the loop check.
- The override replaces numbers and removes none, so the path keeps its length.
- A site connected to two PEs also needs Site of Origin, which stops a PE from sending a route back to the site it came from.
- Two labels keep the core simple: the outer one leads to the egress PE, and the inner one tells that PE which VRF the packet is for.
- You turned the override on at both PEs, and the first ping between the sites worked. In the capture, the core router had removed the outer label and left the VPN label in place.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| AS path loop check | Leaving out a route whose path already contains the router's own AS number | Solving same-ASN loop prevention |
| AS override | The PE replaces the customer's AS number in the path with the provider's | Solving same-ASN loop prevention |
| Allow-AS-in | The customer router accepts its own AS number up to a set number of times | Solving same-ASN loop prevention |
| Site of Origin (SoO) | An extended community that names a site, so routes are never sent back to it | Solving same-ASN loop prevention |
| Outer label | The transport label, from the Label Distribution Protocol, that gets the packet to the egress PE | The two-label MPLS data plane |
| Inner label | The VPN label, which tells the egress PE which VRF the packet is for | The two-label MPLS data plane |
| Bottom of Stack bit (S) | Set to 1 on the last label before the IP header | The two-label MPLS data plane |
| Penultimate Hop Popping (PHP) | The router before the egress PE removes the outer label | The two-label MPLS data plane |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-as-override-dataplane
```

## Security lens

- `as-override` switches off the normal `AS_PATH` loop check for that customer's ASN. On a dual-homed site without `SoO`, a misconfigured or malicious CE can cause lasting routing loops across the provider backbone.
- `p1` forwards on labels without looking at customer IP headers. So an MPLS L3VPN separates traffic logically; it does **not** encrypt it. An attacker tapping the `pe1–p1` fiber can read plain customer IPv4 payloads beneath the two labels.
- Notice it: `show bgp ipv4 unicast` on `ce1` shows rewritten `65000 65000` AS paths, and packet capture on `p1–pe2` shows unencrypted inner IPv4 packets under the label stack.
- Stop it: pair `as-override` with `SoO` extended communities on dual-homed sites, and use Internet Protocol Security (IPsec) or Transport Layer Security (TLS) inside the VPN when confidentiality over the carrier backbone is required.

## Further consideration

1. **Dual-homed sites with `as-override`:** Why does `allowas-in` on a CE have the same dual-homed loop hazard as `as-override` on a PE, and why is BGP `SoO` (RFC 4360 §5) needed regardless of which side overrides loop detection?
2. **PHP and the two-label stack:** On `p1–pe2`, `p1` popped outer label `17`, leaving inner VPN label `144` (`S=1`). What would happen if `pe2` advertised `imp-null` for the *inner* VPN label too?

## Reference

- [RFC 4271 §4.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3) and [§9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): path attribute flags and the AS_PATH segment layout; routes with the local AS in `AS_PATH` are excluded; [accepting your own AS](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2) is outside the standard's scope
- [RFC 6793 §3](https://www.rfc-editor.org/rfc/rfc6793.html#section-3): four-octet AS numbers in AS_PATH
- [FRR source, `bgpd/bgp_attr.c`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_attr.c): AS_PATH written with the Transitive and Extended Length flags
- [RFC 4364 §5 & §7](https://www.rfc-editor.org/rfc/rfc4364.html#section-5): Two-label MPLS forwarding and Site of Origin (`SoO`); [§1.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.5) why the core holds no VPN routes; [§8](https://www.rfc-editor.org/rfc/rfc4364.html#section-8) never sending a route back to its own site
- [RFC 2547 §6](https://www.rfc-editor.org/rfc/rfc2547.html#section-6), E. Rosen and Y. Rekhter, BGP/MPLS VPNs, March 1999: CEs sharing one private ASN
- [RFC 6996 §5](https://www.rfc-editor.org/rfc/rfc6996.html#section-5): the private AS number ranges
- [De Facto BGP Features Needing Documentation](https://wiki.ietf.org/group/idr/DeFactoBGPFeatures), IETF Inter-Domain Routing working group wiki: the override feature has no RFC
- Live capture from this lab (FRR 10.4, Dec 2026, series run in order): `show mpls table` on `pe2` (`144 BGP cust-a`) and the ping on `p1:eth2` (102-byte request with label 144, 106-byte reply with 16/144)
- [RFC 4360 §5](https://www.rfc-editor.org/rfc/rfc4360.html#section-5): Route Origin Extended Community (`0x0003`)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): MPLS label stack Bottom-of-Stack (`S`) bit
- [FRR 10.4 BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `neighbor allowas-in`, `neighbor as-override`, `neighbor soo`, `set extcommunity soo` (Concepts, Going deeper); the [L3VPN section](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn) for VRF export and import
