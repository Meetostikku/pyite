# VPN label allocation modes: per-VRF vs per-nexthop

## Introduction

**The problem.** Every Virtual Private Network (VPN) route a Provider Edge (PE) router sends
across the core carries a label, and packets for the route come back carrying it. The label tells
the PE what to do with the packet when it arrives. One label for a whole customer table means a
second lookup in that table for every packet; more labels save the lookup but cost label space and
state. How many labels to hand out is the PE's own choice, and this lab compares two answers.

**Where it came from.** `mpls-reading-l3vpn-architecture` tells where the Layer 3 VPN (L3VPN)
design came from. Its standard, Request for Comments (RFC) 4364, describes all the allocation modes
and leaves the choice "entirely at the discretion of the egress PE"
([RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2)). The first section
of Concepts explains what each mode is good for.

**Where this lab fits.** This is the fifth lab of the `mpls-l3vpn` series, after
`mpls-l3vpn-as-override-dataplane` showed the two-label stack. You switch one PE to one label per
next hop and compare the forwarding tables. The next lab, `mpls-l3vpn-pe-ce-ospf`, changes the
routing protocol between the customer and the provider.

## Before you start

- `mpls-l3vpn-as-override-dataplane`: the two-label stack, and what the inner label tells the egress router. Customer A's two sites reach each other end to end, over label `144` on `pe2`.

## Scenario

Customer A's Layer 3 Virtual Private Network (L3VPN) is up end to end between `h1` and `h2`. The Provider Edge (PE) routers `pe1` and `pe2` run `label vpn export auto`. By default that allocates **one** Multiprotocol Label Switching (MPLS) VPN label per Virtual Routing and Forwarding (VRF) instance: `144 dev cust-a proto bgp`. So for every arriving packet, `pe2` pops label `144` and then does an Internet Protocol version 4 (IPv4) lookup in VRF `cust-a`.

In this lab you switch `pe2` to **per-nexthop** allocation. Then you compare the Label Forwarding Information Base (LFIB) entries for the Customer Edge (CE) router's prefixes.

| Node | Role | Loopback (`lo`) | PE–CE Interface (VRF `cust-a`) |
|------|------|-----------------|-------------------------------|
| `pe1` | Ingress PE (Autonomous System (AS) 65000) | `10.255.0.1/32` | `eth2` `10.0.11.0/31` → `ce1` |
| `pe2` | Egress PE (AS 65000) | `10.255.0.3/32` | `eth2` `10.0.12.0/31` → `ce2` (`10.0.12.1`) |
| `ce2` | Site 2 CE (AS 65100) | `10.255.0.5/32` | `eth1` `10.0.12.1/31` → `pe2` (advertises `192.168.2.0/24`, `10.255.0.5/32`) |

## Concepts for this lab

For the full background on VPN service labels, read `mpls-reading-l3vpn-architecture`. Everything you need for this lab is taught here.

### Three VPN label allocation modes

A PE exports its VRF routes into Multiprotocol Border Gateway Protocol (MP-BGP) as VPN-IPv4 (VPNv4) routes. Each route goes out with a VPN label, and packets for that route come back carrying it. How many different labels should the PE hand out? When it exports the routes (Request for Comments (RFC) 4364 §4.3.2), it can allocate inbound VPN labels at three granularities:

| Mode | Labels per VRF | Egress PE action | Trade-off |
|---|---|---|---|
| **Per-VRF** (`label vpn export auto`, FRR default) | 1 | Pop label → IPv4 lookup in VRF table | Smallest LFIB; extra IP lookup; during a CE failure the lookup can send packets back into the core |
| **Per-nexthop / Per-CE** (`allocation-mode per-nexthop`) | 1 per CE next hop | Pop label → forward straight to CE next hop (`10.0.12.1`) | Skips the VRF IP lookup; forwards on the label alone; scales with CE count |
| **Per-prefix** | 1 per prefix | Pop label → forward straight to prefix's next hop | Largest LFIB; a prefix can move to another CE link without a new label |

**Why there is a choice at all.** RFC 4364 leaves it "entirely at the discretion of the egress PE" ([RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2)). The other routers don't notice: the ingress PE pushes whatever number it was sent. The RFC describes all three modes and what each is good for. One label per VRF needs a lookup at the exit. One per attachment circuit (the RFC's name for a customer's connection to the PE) avoids that lookup, though the router may still have to find the neighbor's hardware address. One per route lets the PE switch a route from one customer link to another without telling anyone.

**Vendors picked different defaults.** FRR starts with one label per VRF. Cisco Internetwork Operating System (IOS) XE ("XE" is part of the product name; Cisco's guides don't expand it) gives routes learned from a CE one label *each*, and offers per-VRF labels as a feature for routers with many VRFs and routes, where the per-prefix labels' memory becomes an issue ([Cisco, MPLS VPN Per VRF Label](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-per-vrf-label.html)). So check the mode before you read anything into the number of labels on a PE.

### A label names an action, not a prefix

The key idea: a VPN label is a promise about *what the egress PE will do* with the packet.

- Under per-VRF, label 144 means "look it up in `cust-a`". That is the same action for every route in the VRF, so one label serves them all.
- Under per-nexthop, a label means "send it to this CE address, out of this interface". There is no lookup after the pop.

A new label is only needed for a *different* action. This is the same idea as the Forwarding Equivalence Class in the Label Distribution Protocol (LDP): packets that get the same treatment share a label.

Some routes can't get a per-nexthop label, because no single next hop describes their action. In the source of FRRouting (FRR), the routing software here (`bgpd/bgp_mplsvpn.c`), these fall back to the per-VRF label:

- blackhole routes;
- routes with several equal-cost next hops;
- `network` routes whose next hop is only an interface.

A route whose next hop is not (yet) reachable gets no label at all. FRR waits until the next hop resolves, so it doesn't advertise the route twice with two different labels.

The per-VRF label 144 therefore stays allocated after the change: the fallback routes still need it.

### Why operators care

- **Lookup cost.** (The three bullets here are the lesson's own reasoning, not a vendor measurement.) "Pop then IP lookup" is two lookups for one packet. What that costs depends on the platform's forwarding hardware or software; on some designs the second lookup means another pass through the forwarding pipeline. Per-nexthop forwards on the label alone.
- **Failure behavior.** Suppose the `pe2–ce2` link fails. A per-VRF lookup on `pe2` finds whatever backup route the VRF has, possibly through another PE, and sends the packet back across the core. That can be useful. But while BGP is still converging, two PEs can point at each other and loop the packet until its Time to Live (TTL) expires. A per-nexthop label has no lookup, so `pe2` simply can't forward until `pe1` learns the change.
- **Label space.** Per-nexthop grows with the number of CE next hops, not with the number of prefixes. Per-prefix grows with the routing table.

```mermaid
flowchart LR
  pkt["MPLS Label 144 / 145<br/>arrives at pe2"] --> mode{"Allocation mode?"}
  mode -->|"per-VRF (Label 144)"| vrf["Pop 144 → IP lookup in VRF cust-a<br/>→ forward to 10.0.12.1"]
  mode -->|"per-nexthop (Label 145)"| nh["Pop 145 → direct to 10.0.12.1 dev eth2<br/>(no VRF IP lookup)"]
```

## Part 1 — VPN label allocation modes: per-VRF vs per-nexthop

Think of a hotel front desk (`pe2`). Per-VRF labeling puts only the floor number on the parcel (`cust-a`). The bellhop goes to the floor and checks the room directory to find the door. Per-nexthop labeling puts the exact door on the parcel, the CE address `10.0.12.1`. It goes straight out `eth2` without anyone consulting the VRF table.

```show
title: "Per-VRF vs per-nexthop: what pe2 does with each label"
text: Step through pe2 after Task 1, once you have made your Predict below. Per-nexthop mode gives routes with the same next-hop address one label. Routes without a single next hop to name, such as connected and aggregate VRF routes, keep label 144. Label numbers are from one run of the lab; yours may differ.
simulate:
  - caption: Both prefixes ce2 advertises, 192.168.2.0/24 and 10.255.0.5/32, share the next hop 10.0.12.1, so per-nexthop gives them one label, 145. pe2 sends them to pe1 with that label.
    send:
      - {path: [pe2, p1, pe1], label: "VPNv4 192.168.2.0/24 & 10.255.0.5/32 → L145", color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), NLRI: "192.168.2.0/24, 10.255.0.5/32", label: 145}, tag: [label]}
  - caption: A packet for h2 now arrives at pe2 carrying label 145. That label already names the exit, so pe2 pops it and sends the packet straight out eth2 to 10.0.12.1, with no lookup in the VRF table.
    send:
      - {path: [pe1, p1, pe2], label: "Data [LDP 17 | VPN 145] → direct to 10.0.12.1", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: 17, inner label: "145, S=1"}, tag: [inner label]}
      - {path: [pe2, ce2], label: "IPv4 to 10.0.12.1", at: 1.6, color: "#2b8a3e", pdu: {proto: IPv4, Destination IP: 192.168.2.10, Next hop: 10.0.12.1}}
```

First inspect `pe2`'s current LFIB with `show mpls table`. It holds just **one** BGP label, `144` → `cust-a`:

```on:pe2
show mpls table
```

```text
 Inbound Label  Type  Nexthop   Outbound Label
 -----------------------------------------------
 16             LDP   10.0.2.0  16
 17             LDP   10.0.2.0  implicit-null
 144            BGP   cust-a    -
```

**Predict:** The card shows what `pe2` does with label 145 once it exists. But how does `pe2` get there? When you change the mode, `pe2` must tell `pe1` about the new label for `192.168.2.0/24`. Will `pe1` keep a working route to `h2`'s network the whole time, or will there be a short gap? What would make the difference?

**Task 1.** On `pe2`, switch VRF `cust-a` to per-nexthop VPN label allocation (`label vpn export allocation-mode per-nexthop`):

```on:pe2
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  label vpn export allocation-mode per-nexthop
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: mpls label mode vrf cust-a protocol bgp-vpnv4 per-ce
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

Inspect `pe2`'s FRR LFIB and its Linux kernel MPLS table, then the VPNv4 labels `pe1` received:

```on:pe2
show mpls table
```

```bash on:pe2
ip -f mpls route
```

```on:pe1
show bgp ipv4 vpn detail
```

`pe2` now shows a second BGP LFIB entry (`145`) pointing straight to `10.0.12.1` on `eth2`:

```text
# show mpls table on pe2
 144            BGP   cust-a     -
 145            BGP   10.0.12.1  -

# ip -f mpls route on pe2
144 dev cust-a proto bgp
145 via inet 10.0.12.1 dev eth2 proto bgp
```

And on `pe1`, `show bgp ipv4 vpn detail` shows **both** `10.255.0.5/32` and `192.168.2.0/24` carrying `Remote label: 145`.

### What happened

After the switch to `per-nexthop`, FRR's `bgpd` allocated one inbound label, `145`, for next hop `10.0.12.1`. It re-advertised both of `ce2`'s prefixes with label `145`. It kept the per-VRF label `144` for local and connected VRF routes. `192.168.2.0/24` and `10.255.0.5/32` share next hop `10.0.12.1`, so they share one per-nexthop label, rather than using one LFIB slot per prefix. The card below shows both labels at work.

```show
title: "What pe2 does with its per-VRF label and its per-nexthop label"
text: Simulated, after Task 1. Two packets arrive at pe2 with different VPN labels. Label numbers are from one run of the lab; yours may differ.
tables:
  "pe2 LFIB (BGP labels)":
    columns: [label, allocated for, action]
    rows:
      - ["144", "VRF cust-a", "pop, IP lookup in table 100"]
simulate:
  - caption: Task 1 switches pe2 to per-nexthop allocation. bgpd allocates label 145 for next hop 10.0.12.1 (ce2) and re-advertises the prefixes learned from ce2 with it.
    send:
      - {path: [pe2, p1, pe1], label: "VPNv4 UPDATE", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), NLRI: "192.168.2.0/24, 10.255.0.5/32", label: 145, next hop: 10.255.0.3}, tag: [NLRI, label]}
    tables: {"pe2 LFIB (BGP labels)": {set: [["145", "next hop 10.0.12.1", "pop, send to 10.0.12.1 on eth2"]]}}
  - caption: A packet for h2 arrives with label 145. pe2 pops it and sends it straight to ce2, with no IP lookup in the VRF.
    send:
      - {from: p1, to: pe2, label: "[145] IPv4", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "145, S=1", destination: 192.168.2.10}}
      - {from: pe2, to: ce2, label: "IPv4", color: "#e8590c"}
  - caption: A packet for a connected VRF route, such as pe2's own PE–CE link, still carries per-VRF label 144 and gets the VRF lookup.
    send:
      - {from: p1, to: pe2, label: "[144] IPv4", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "144, S=1", destination: 10.0.12.1}}
```

The same two labels as rows of `pe2`'s label table, each pointing where it sends a packet:

```show
title: "pe2's two VPN labels and where each one leads"
text: Step through pe2's label table before and after Task 1.
simplifies: "Only pe2's BGP labels; its LDP labels are left out. Label numbers are from one run of the lab."
scene:
  type: table
  from: "mpls-l3vpn-label-allocation, show mpls table and ip -f mpls route on pe2 (this README)"
  refs: {"pe2 VPN labels": {sends to: "where it goes"}}
tables:
  "pe2 VPN labels":
    columns: [label, kernel route, sends to]
    rows:
      - ["144", "144 dev cust-a proto bgp", "VRF cust-a"]
  "where it goes":
    columns: [target, what pe2 does next]
    rows:
      - ["VRF cust-a", "looks up the IP address there"]
      - ["10.0.12.1 (ce2)", "nothing: out of eth2"]
simulate:
  - caption: "Before Task 1 (one label per VRF, per-VRF): every VPN packet for cust-a carries label 144. pe2 removes it and looks the address up in cust-a's table."
    mark: {"pe2 VPN labels": {"144": info}}
  - caption: "Task 1 switches to one label per next hop (per-nexthop). bgpd makes label 145 for ce2, 10.0.12.1. Both of ce2's prefixes share it, so pe1 now sees Remote label: 145 on both."
    tables: {"pe2 VPN labels": {set: [["145", "145 via inet 10.0.12.1 dev eth2", "10.0.12.1 (ce2)"]]}}
    mark: {"pe2 VPN labels": {"145": ok}}
  - caption: "A packet with 145 needs no lookup: the label already names the exit. Label 144 stays for routes with no CE next hop, such as pe2's own connected link."
    mark: {"pe2 VPN labels": {"145": ok, "144": muted}, "where it goes": {"10.0.12.1 (ce2)": ok}}
```

How did `pe1` learn the new label, and was there a gap? The fold has the capture.

<details class="deeper"><summary>Going deeper: the BGP updates pe2 sends when you switch modes</summary>

We captured `pe2`'s BGP session to `pe1` on `eth1` while switching `cust-a` to per-VRF and back to per-nexthop. The filter was `tcpdump -ni eth1 -vv "mpls and tcp port 179"`. The session runs between loopbacks, so its packets leave `pe2` inside an LDP label, and a plain `tcp port 179` filter misses them. In this run the labels were `80` (per-VRF) and `81` (per-nexthop), not 144 and 145.

```text
MPLS (label 16, tc 0, [S], ttl 255)
	Update Message (2), length: 114
	    nexthop: RD: 0:0 (= 0.0.0.0), 10.255.0.3, nh-length: 12, no SNPA
	      RD: 10.255.0.3:100, 10.255.0.5/32, label:80 (bottom)
	      RD: 10.255.0.3:100, 192.168.2.0/24, label:80 (bottom)
...6.1 s later, the switch to per-nexthop...
	Update Message (2), length: 61
	  Multi-Protocol Unreach NLRI (15), length: 34, Flags [OE]:
	      RD: 10.255.0.3:100, 10.255.0.5/32, label:524288 (BOGUS: Bottom of Stack NOT set!)
	      RD: 10.255.0.3:100, 192.168.2.0/24, label:524288 (BOGUS: Bottom of Stack NOT set!)
...50 ms later...
	Update Message (2), length: 114
	    nexthop: RD: 0:0 (= 0.0.0.0), 10.255.0.3, nh-length: 12, no SNPA
	      RD: 10.255.0.3:100, 192.168.2.0/24, label:81 (bottom)
	      RD: 10.255.0.3:100, 10.255.0.5/32, label:81 (bottom)
```

(Shortened.) What to read in it:

- **Each route carries its label in the Network Layer Reachability Information (NLRI).** A labeled route's NLRI starts with a 3-byte label field: 20 bits of label, 3 reserved bits and the S bit, which "MUST be set to one" (RFC 8277 §2.2). The 8-byte Route Distinguisher and the prefix follow; RFC 4364 §4.1 calls this VPN-IPv4 address "a 12-byte quantity". One `UPDATE` carries both of `ce2`'s prefixes because they share every attribute, label included.
- **The next hop is 12 bytes too**: a Route Distinguisher of zero and `pe2`'s loopback, `10.255.0.3`.
- **Going to per-VRF, `pe2` just re-advertised.** A new advertisement of the same route replaces the old one at `pe1`, label and all.
- **Going to per-nexthop, `pe2` withdrew first.** The withdrawal names the routes in an `MP_UNREACH_NLRI` whose label field is `0x800000`. tcpdump prints that as `label:524288` and calls it bogus, because the S bit is clear. The value is correct: RFC 8277 §2.4 calls the field "Compatibility" and says it "SHOULD be set to 0x800000" and "MUST be ignored" on receipt. 50 milliseconds later came the advertisement with label `81`. For those 50 ms, `pe1` had no route to `h2`'s network.

The gap is FRR's doing, not the protocol's. RFC 8277 says that a new update with a different label replaces the old binding by itself, with no withdrawal needed ([RFC 8277 §2.5](https://www.rfc-editor.org/rfc/rfc8277.html#section-2.5)). But as we read its source, on a mode change FRR first takes all of the VRF's routes out of the VPN table, then exports them again.

A per-VRF label was already at hand, which would explain why the routes were back with no withdrawal sent. A new per-nexthop label must first be requested, and until it is granted FRR skips the export ([bgp_mplsvpn.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_mplsvpn.c), [bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c)).

FRR isn't alone in this. Cisco warns that turning on per-VRF labels makes BGP reconverge and can lose traffic, and suggests doing it in a maintenance window. Treat the allocation mode as something to choose before customers arrive.

</details>

> **Think about it:** Suppose `pe2` had **three** CEs in VRF `cust-a` advertising 500 prefixes each (1,500 prefixes total). How many BGP LFIB entries would `pe2` allocate under per-VRF, per-nexthop, and per-prefix modes?

```quiz
question: "pe2 has one CE advertising 500 prefixes. How many BGP labels does it allocate for them in per-nexthop mode?"
choices:
  - text: "500"
    why: "That is per-prefix allocation."
  - text: "1"
    correct: true
    why: "All 500 prefixes share the one next hop, so they share one label."
  - text: "0, it reuses the LDP label"
    why: "VPN labels are allocated by BGP, separately from LDP's transport labels."
```

```quiz
question: "What does per-nexthop allocation save at the egress PE compared with per-VRF?"
choices:
  - text: "A label lookup"
    why: "Both modes do one label lookup; the difference is what comes after."
  - text: "The IP lookup in the VRF: the label already says which CE to send to"
    correct: true
    why: "Per-VRF pops and looks up the destination in the VRF table; per-nexthop pops and forwards straight to the CE."
  - text: "The LDP session to the core"
    why: "LDP is unaffected; it carries the outer label either way."
```

## Summary

- The egress PE alone decides how to share out its VPN labels. The other routers push whatever number they were sent.
- With one label per VRF, the PE pops the label and looks the packet up in the VRF. This uses the fewest labels.
- With one label per next hop, the label already names the customer router, so the PE pops it and forwards without a second lookup.
- With one label per prefix, the table is largest, but a prefix can move to another customer link without a new label.
- A label names an action, not a prefix. Routes that get the same treatment share a label.
- Routes with no single next hop to name, such as blackhole and equal-cost multipath routes, fall back to the per-VRF label, so that label stays allocated.
- You switched one PE to per-nexthop labels and saw both of the customer's prefixes move to one new label. The capture shows the change also withdrew the routes for about 50 milliseconds in our run.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Per-VRF label | One label for the whole VRF; the PE pops it and does an IP lookup | Three VPN label allocation modes |
| Per-nexthop label | One label per customer next hop; the PE pops it and forwards straight there | Three VPN label allocation modes |
| Per-prefix label | One label per route, which gives the largest table | Three VPN label allocation modes |
| Attachment circuit | RFC 4364's name for a customer's connection to the PE | Three VPN label allocation modes |
| Label as an action | The idea that a label is a promise about what the egress PE will do with the packet | A label names an action, not a prefix |
| Fallback route | A route that keeps the per-VRF label because no single next hop describes its action | A label names an action, not a prefix |
| Label space | The pool of labels, which grows with next hops or with prefixes depending on the mode | Why operators care |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-label-allocation
```

## Security lens

- Under per-prefix label allocation, every prefix a CE advertises uses one local label and one LFIB entry on the PE. All VRFs on the PE share that label space. How many prefixes fit depends on the platform: the label range configured, and on hardware routers the size of the forwarding table in the chip (the vendor's data sheet gives it). A customer that sends a large table can use up space every other customer on that PE needs.
- Under per-VRF allocation, an attacker or a misconfiguration might put a more-specific or backup route into VRF `cust-a` that points back into the core. The egress IP lookup can then bounce packets back across the MPLS core in a forwarding loop.
- Notice it: `show mpls table` and `ip -f mpls route` show the exact count and next-hop target (`cust-a` vs `10.0.12.1`) of every allocated BGP label.
- Stop it: use per-nexthop (`per-ce`) allocation on multi-CE PEs to avoid the egress lookup that can loop (routes that fall back to the per-VRF label keep it) while capping LFIB growth, and always enforce `maximum-prefix` on PE–CE sessions.

## Further consideration

1. **Per-VRF egress loop scenario:** Imagine `ce2`'s link to `pe2` fails while `pe1` still has in-flight packets tagged with `pe2`'s per-VRF label `144`. If `pe2` already installed a backup VPNv4 route to `192.168.2.0/24` via a third PE (`pe3`), what happens under per-VRF vs per-nexthop allocation?
2. **Label space sizing:** MPLS labels are 20 bits (`1,048,576` values total, minus `0–15` reserved). On a PE serving 4,000 VRFs with 2 CEs each and 500 prefixes per VRF, which allocation modes fit comfortably in hardware and which would overflow?

## Reference

- [RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1), [§4.3.4](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.4): a VPN-IPv4 address is 12 bytes, an 8-byte RD and an IPv4 address; [§4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2): label binding granularity (per-route vs per-attachment-circuit vs per-VRF)
- [FRR 10.4 BGP L3VPN documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): `label vpn export allocation-mode per-nexthop`
- [FRR source, bgpd/bgp_mplsvpn.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_mplsvpn.c): fallback to the per-VRF label for blackhole, ECMP and interface-only `network` routes; no label while the next hop is unresolved (A label names an action)
- [RFC 8277 §2.2 and §2.4](https://www.rfc-editor.org/rfc/rfc8277.html#section-2.2): the 3-byte label field with the S bit, and the 0x800000 Compatibility field in withdrawals
- [RFC 8277 §2.5](https://www.rfc-editor.org/rfc/rfc8277.html#section-2.5): an update with a new label implicitly replaces the old one
- [RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2): the three ways to share labels, what each is good for, and the egress PE's free choice
- [Cisco IOS XE 17, MPLS VPN Per VRF Label](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-per-vrf-label.html): per-prefix labels by default for routes learned from CEs, their memory cost, and the traffic loss when the mode changes
- [FRR source, bgpd/bgp_vty.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): changing the allocation mode un-exports the VPN routes, then exports them again
- Live output from this lab (FRR 10.4): capture of `pe2`'s VPNv4 UPDATEs while switching between per-VRF and per-nexthop
