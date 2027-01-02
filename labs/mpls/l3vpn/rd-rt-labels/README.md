# Route Distinguishers, Route Targets, and VPNv4 label export

## Introduction

**The problem.** Customer A and some other customer may both use `192.168.2.0/24`. Both routes now travel over the same PE-to-PE session. So each VPNv4 route has to answer three questions: which prefix is this, *exactly*? Which customers' tables may take it in? And when a packet for it arrives, which table does it belong to?

**Where it came from.** `mpls-reading-l3vpn-architecture` tells where the Layer 3 Virtual Private
Network (L3VPN) design came from, and why its authors gave each question its own field. Concepts
explains the reasons for each field from the standard itself, Request for Comments (RFC) 4364.

**Where this lab fits.** This is the third lab of the `mpls-l3vpn` series, after
`mpls-l3vpn-vrf-pe-ce`. You give the customer's table a Route Distinguisher, a Route Target and a
label, and its routes cross the core for the first time. The next lab,
`mpls-l3vpn-as-override-dataplane`, gets the first ping through.

## Before you start

- `mpls-l3vpn-vrf-pe-ce`: a separate routing table per customer on each edge router. `pe1` and `pe2` each have a customer session to `ce1` and `ce2`, inside the `cust-a` table.
- The lab before that one, on the core without the Border Gateway Protocol (BGP): the session between the two edge routers, and the labeled path that carries it.

## Scenario

Each Provider Edge (PE) router already holds the prefix of the Customer A site behind it: `192.168.1.0/24` on `pe1`, `192.168.2.0/24` on `pe2`. It learned that prefix from its Customer Edge (CE) router, `ce1` or `ce2`. The routes sit in the Virtual Routing and Forwarding (VRF) instance `cust-a`. The two PEs also share an `Established` Multiprotocol Border Gateway Protocol (MP-BGP) session for VPN-IPv4 (VPNv4) routes, across `p1`.

Nothing crosses the core yet. Neither PE knows how to tag VRF `cust-a` routes or export them. In this lab you configure three things on each PE: a unique **Route Distinguisher (RD)**, a shared **Route Target (RT)**, and a **Virtual Private Network (VPN) service label** for the VRF.

| Node | Role | Loopback (`lo`) | VRF `cust-a` RD | VRF `cust-a` RT |
|------|------|-----------------|-----------------|-----------------|
| `pe1` | PE 1 (Autonomous System (AS) 65000) | `10.255.0.1/32` | `10.255.0.1:100` | `65000:100` (both) |
| `pe2` | PE 2 (AS 65000) | `10.255.0.3/32` | `10.255.0.3:100` | `65000:100` (both) |

## Concepts for this lab

For the full background on VPNv4 encoding, read `mpls-reading-l3vpn-architecture`. Everything you need for this lab is taught here.

### RD vs RT vs VPN service label

**The answer.** Request for Comments (RFC) 4364 gives each question its own field. All three travel in every VPNv4 update (RFC 4760 §3, RFC 8277 §2):

- **Route Distinguisher (RD): "which prefix, exactly?"** (RFC 4364 §4.1–§4.2). An 8-byte value placed in front of the 4-byte Internet Protocol version 4 (IPv4) prefix. Together they make a **12-byte VPN-IPv4 prefix**, written like `10.255.0.3:100:192.168.2.0/24`. In BGP this is the route's Network Layer Reachability Information (NLRI). Two customers' identical prefixes now differ. An RD never decides which VRF imports a route.
- **Route Target (RT): "who may take it in?"** (RFC 4360 §4, RFC 4364 §4.3). An 8-byte BGP Extended Community, such as `RT:65000:100`. A PE stamps its export RTs on the routes it sends. Its import RTs decide which remote routes enter a local VRF.
- **VPN service label: "which table on arrival?"** (RFC 8277 §2). A 20-bit Multiprotocol Label Switching (MPLS) label sent with the route. Packets for the prefix will carry it. In FRRouting (FRR), `label vpn export auto` allocates one inbound label **per VRF**, such as `144`. It installs `144 dev cust-a proto bgp` in the Label Forwarding Information Base (LFIB) of the egress PE, the PE where the packet leaves the core.

**One RD per PE.** Common practice is an RD **unique per PE per VRF**, such as `<loopback>:<vrf-id>`, so a Route Reflector (RR) never hides one path of a site that connects to two PEs. Cisco's documentation says routes from multihomed sites are not advertised through a route reflector unless each VRF has its own RD ([Cisco Nexus 9000 guide](https://www.cisco.com/c/en/us/td/docs/dcn/nx-os/nexus9000/101x/configuration/label-switching/cisco-nexus-9000-series-nx-os-label-switching-configuration-guide-101x/m-configuring-mpls-layer-3-vpn-load-balancing.html)).

**Why three fields and not one?** The RD is part of the prefix, so a route can have only one. If it also decided who may import the route, sharing one server with five customers would mean advertising it five times (the lesson's own example). An RT is an attribute, and a route can carry several. RFC 4364 weighs up the two and prefers one route with many attributes, because that scales better in BGP ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)).

The label is separate again because it is not about routing at all: it is an instruction for one router, the egress PE, about packets that arrive later.

Here is how the RD and the label sit in the route itself, as `pe2` sends `192.168.2.0/24`:

```figure
type: header
title: "VPNv4 route in MP_REACH_NLRI, as pe2 sends 192.168.2.0/24"
note: "Layout from RFC 4364 §4.3.4 and RFC 8277 §2."
fields:
  - {name: "Length", bits: 8, value: 112, about: "length of everything after this byte, in bits: 24 label + 64 RD + prefix length"}
  - {name: "Label", bits: 20, value: 144, highlight: true, about: "VPN service label the egress PE uses to pick the VRF"}
  - {name: "Reserved", bits: 3, value: 1, short: Rsv, about: "RFC 8277 says send zero and ignore on receipt; FRR 10.4 sends 001, its internal valid-label bit"}
  - {name: "Bottom of Stack", bits: 1, value: 1, short: S, about: "1 because this is the last label"}
  - {name: "RD Type", bits: 16, value: 1, short: Type, about: "Route Distinguisher format; 1 means IPv4 address plus number"}
  - {name: "RD Value", bits: 48, value: "10.255.0.3:100", highlight: true, about: "Route Distinguisher: makes identical customer prefixes unique in BGP"}
  - {name: "IPv4 Prefix", bits: "0-32", value: "192.168.2.0/24", about: "customer prefix; only as many bits as the prefix length"}
```

<details class="deeper"><summary>Going deeper: decoding the label bytes by hand</summary>

On the wire the label takes three bytes. We captured `pe1`'s VPNv4 `UPDATE` on `p1:eth2`. Its route `10.255.0.1:100:192.168.1.0/24` starts `70 00 09 03`: length `0x70` (112 bits), then `00 09 03`. The top 20 bits, `0x00090`, are label 144. The last four bits are `0011`: the three reserved bits read `001`, and S is `1`.

RFC 8277 §2.2 says a sender should set the reserved bits to zero and a receiver must ignore them. So this is harmless, but it surprises anyone decoding by hand. FRR uses that bit internally to mark a label as valid (`bgp_set_valid_label()` in `bgpd/bgp_label.h`), and it goes out with the label.

</details>

**Why the RD starts with a router's address.** Providers need RDs that never clash, even with another provider's. So an RD starts with something its owner already holds, an IP address or an AS number, followed by a number of the owner's choice. BGP doesn't read any meaning into it; it just compares the 8 bytes ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)).

RFC 4364 strongly discourages private addresses there ([RFC 4364 §4.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.2)). It doesn't say why. The lesson's own reading is that anyone may use a private address, so it no longer guarantees a unique RD. This lab gets away with a private loopback because its backbone meets no other provider's.

The RT doesn't travel in the NLRI at all. It is one 8-byte entry in a separate path attribute, EXTENDED_COMMUNITIES (type code 16, RFC 4360 §2). That attribute can hold many entries, so one route can carry several RTs and other extended communities side by side:

```figure
type: header
title: "Route Target 65000:100, one entry in pe2's EXTENDED_COMMUNITIES attribute"
note: "Layout from RFC 4360 §3.1; Route Target sub-type from RFC 4360 §4."
fields:
  - {name: Type high, bits: 8, value: "0x00", about: "two-octet AS specific; I and T bits 0, so IANA-assigned and transitive"}
  - {name: Sub-Type, bits: 8, value: "0x02", highlight: true, about: "Route Target"}
  - {name: Global Administrator, bits: 16, value: 65000, about: "an AS number"}
  - {name: Local Administrator, bits: 32, value: 100, about: "a number the owner of AS 65000 assigns"}
```

The first byte also carries the **T** (Transitive) bit. It is `0` here, so the RT survives crossing an AS boundary, which inter-AS VPNs rely on. This format puts a 2-byte AS number next to a 4-byte local number. RFC 4360 §4 allows two other first bytes for a Route Target: `0x01`, where the Global Administrator is an IPv4 address (§3.2), and `0x02`. The sub-type is always `0x02`. So `RT:65000:100` and `RT:10.255.0.3:100` are different RTs. They never match each other, even if an operator meant them to.

Why an *extended* community? The ordinary BGP community does a similar job but leaves only a 2-byte numbering space, which RFC 4364 calls inadequate for this purpose ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)). The extended form is longer and starts with a type. So a router can tell a Route Target from any other tag, and can filter by kind ([RFC 4360 §1](https://www.rfc-editor.org/rfc/rfc4360.html#section-1)).

| Field | Wire encoding | Job | In this lab |
|---|---|---|---|
| **RD** | 8-byte prefix + 4-byte IPv4 → 12-byte VPNv4 NLRI | Keeps overlapping prefixes unique in BGP | `10.255.0.1:100` (`pe1`), `10.255.0.3:100` (`pe2`) |
| **RT** | 8-byte BGP Extended Community (`0x0002`) | Controls which VRFs import/export a route | `65000:100` (both PEs) |
| **VPN label** | 3 bytes in front of the RD in the NLRI | Tells the egress PE which VRF a packet is for | one per VRF, chosen by each PE (`144` on `pe2` in the examples) |

**Why 144?** Label numbers come from a pool. `zebra`, FRR's route manager, hands each daemon its own blocks of labels, in the order the daemons ask for them. (`show debugging label-table` on a PE lists the blocks.) In our runs the Label Distribution Protocol (LDP) daemon, `ldpd`, took `16`–`79` at start. It took a second block, `80`–`143`, about a minute later. Working through the series, you configure the VRF labels after that. So `bgpd` gets `144`–`271`, and `cust-a` gets `144`.

If `bgpd` asks before LDP's second block, its block starts at `80`, and so does the VPN label. That happens, for example, when the solution is applied within a minute of the lab starting. The examples in this series use 144.

### How FRR moves a route from a VRF into VPNv4 and back

FRR builds a Layer 3 Virtual Private Network (L3VPN) by copying routes between two BGP instances. This copying is called **route leaking**. One instance is the VRF instance (`router bgp 65000 vrf cust-a`). The other is the default instance, which owns the `ipv4 vpn` table and the session to the other PE. The five commands in Task 1 each control one step:

1. **`export vpn`** — copy the VRF's best IPv4 routes (from `ce1`, and connected routes) into the default instance's `ipv4 vpn` table.
2. **`rd vpn export 10.255.0.1:100`** — on the way, prefix each one with this RD, so `192.168.1.0/24` becomes `10.255.0.1:100:192.168.1.0/24`.
3. **`rt vpn both 65000:100`** — attach `RT:65000:100` as an extended community (export), and accept VPN routes carrying it (import).
4. **`label vpn export auto`** — allocate one local label for the VRF from a pool kept by zebra and attach it as the route's VPN label. The FRR documentation notes that without this command the export is blocked.
5. **`import vpn`** — copy every VPN route whose RTs match the import list into the VRF, stripping the RD and remembering the label.

Step 5 is the one that fails quietly. If the import list matches none of a route's RTs, nothing is wrong as far as BGP is concerned. FRR even keeps the route in its VPN table by default ([FRR 10.4 user docs](https://github.com/FRRouting/frr/blob/stable/10.4/doc/user/bgp.rst)). The session is up, the route is there, and the customer's table is empty. So when a customer route is missing, compare the two tables first, then the RTs.

From there the default instance advertises the VPNv4 routes to `pe2` over the session from the last lab, with the next hop set to `pe1`'s loopback.

### What the egress PE does with label 144

On `pe2`, `label vpn export auto` installs one kernel MPLS route: "label 144 → pop, and hand the packet to the VRF device `cust-a`". A packet that arrives with label 144 is popped. Then it is looked up as IPv4 in table `100`, which finds the route to `ce2`. That's why one label per VRF is enough: the IP lookup after the pop does the rest. The cost, in the lesson's own reasoning, is a second lookup at the egress for every packet. `mpls-l3vpn-label-allocation` compares the per-next-hop alternative.

## Part 1 — Route Distinguishers, Route Targets, and VPNv4 label export

`pe2` will export `192.168.2.0/24` with RD `10.255.0.3:100`, RT `65000:100` and VPN label `144`. `pe1` imports it into VRF `cust-a`. To reach the next hop `10.255.0.3`, it uses LDP transport label `17`. Together that gives the two-label stack `17/144`.

```show
title: VRF export → MP-BGP VPNv4 UPDATE → remote VRF import
text: Step through pe2 exporting 192.168.2.0/24 with RD 10.255.0.3:100, RT 65000:100 and VPN label 144, pe1 doing the same the other way, and pe1 offering the route to ce1. Label numbers are from one run of the lab; yours may differ.
simulate:
  - caption: pe2 exports its VRF route as VPNv4. The RD 10.255.0.3:100 makes the prefix unique in BGP, the RT 65000:100 says which VRFs should import it, and label 144 is what pe2 wants on packets for it. pe1 has a VRF importing 65000:100, so the route enters cust-a.
    send:
      - {path: [pe2, p1, pe1], label: "VPNv4 10.255.0.3:100:192.168.2.0/24 RT:65000:100 L144", color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.3:100", NLRI: 192.168.2.0/24, RT: "65000:100", label: 144}, tag: [RD, RT, label]}
  - caption: pe1 exports ce1's LAN the same way, with its own RD 10.255.0.1:100 and the same RT, and pe2 imports it.
    send:
      - {path: [pe1, p1, pe2], label: "VPNv4 10.255.0.1:100:192.168.1.0/24 RT:65000:100 L144", color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.1:100", NLRI: 192.168.1.0/24, RT: "65000:100", label: 144}, tag: [RD, RT, label]}
  - caption: pe1 advertises 192.168.2.0/24 to ce1 with AS path 65000 65100. Whether ce1 keeps it is this lab's Predict, below.
    send:
      - {from: pe1, to: ce1, label: "eBGP 192.168.2.0/24 AS_PATH [65000 65100]", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS path: "65000 65100"}, tag: [AS path]}
```

**Predict:** Once the PEs exchange VPNv4 routes and install them in `vrf cust-a`, `pe1` will advertise `192.168.2.0/24` to `ce1` with `AS_PATH: 65000 65100`. Will `ce1` accept it, and will `h1` be able to ping `h2` yet? Why or why not?

**Task 1.** Under `router bgp 65000 vrf cust-a` `address-family ipv4 unicast`, configure unique per-PE RDs (`10.255.0.1:100` on `pe1`, `10.255.0.3:100` on `pe2`), shared Route Target `65000:100` (`rt vpn both 65000:100`), `label vpn export auto`, `export vpn`, and `import vpn`:

```on:pe1
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  label vpn export auto
  rd vpn export 10.255.0.1:100
  rt vpn both 65000:100
  export vpn
  import vpn
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    vrf definition cust-a
     rd 10.255.0.1:100
     address-family ipv4
      route-target export 65000:100
      route-target import 65000:100
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

```on:pe2
configure terminal
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  label vpn export auto
  rd vpn export 10.255.0.3:100
  rt vpn both 65000:100
  export vpn
  import vpn
 exit-address-family
exit
end
```

Inspect the VPNv4 BGP table and VRF `cust-a` Routing Information Base (RIB) on `pe1`, the LFIB on `pe2`, and the BGP table on `ce1`:

```on:pe1
show bgp ipv4 vpn detail
show ip route vrf cust-a
```

```vendors
ios-xe:
  cmd: |
    show bgp vpnv4 unicast all
    show ip route vrf cust-a
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: |
    show router bgp routes vpn-ipv4 detail
    show router 100 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```on:ce1
show bgp ipv4 unicast
```

On `pe1`, `show ip route vrf cust-a` shows FRR recursing `10.255.0.3` onto LDP transport label `17` to build the **two-label stack `17/144`**:

> **Your label numbers may differ.** The labels shown here come from one run of the lab. `zebra` hands out label blocks in the order the daemons ask for them. Each daemon picks labels from its block in the order it learns prefixes. So the numbers can change between starts (`show debugging label-table` shows which blocks each daemon got). What each label does, push, swap or pop, does not change.

```text
B>  192.168.2.0/24 [200/0] via 10.255.0.3 (vrf default) (recursive), label 144, weight 1
  *                          via 10.0.1.1, eth1 (vrf default), label 17/144, weight 1
```

Read the first line as "the BGP route via `10.255.0.3`, which is resolved recursively, needs VPN label 144". The indented line is the result of the recursion: to reach `10.255.0.3`, use the Intermediate System to Intermediate System (IS-IS) next hop `10.0.1.1` on `eth1` with LDP label 17. Combined, the packet leaves with **17 on top, 144 underneath**. `(vrf default)` reminds you that the next hop lives in the provider's global table, not in `cust-a`.

In `show bgp ipv4 vpn detail`, each route is grouped under its `Route Distinguisher:` heading. Look for the `Extended Community: RT:65000:100` line and the route's label line. Together they show all three fields on one real route.

On `pe2`, `show mpls table` confirms the inbound per-VRF label (`144 BGP cust-a`). Yet on `ce1`, `show bgp ipv4 unicast` **still does not contain `192.168.2.0/24`**!

### What happened

The VPNv4 control plane and the PEs' label stacks are fully up. `pe2` exported `192.168.2.0/24` with RD `10.255.0.3:100`, RT `65000:100` and VPN label `144`. `pe1` matched `RT:65000:100` and imported the route into VRF `cust-a`. It then programmed `encap mpls 17/144` into Linux routing table `100`.

But when `pe1` advertised `192.168.2.0/24` over external BGP (eBGP) to `ce1`, the `AS_PATH` was `65000 65100`. `ce1` itself is **AS 65100**. So eBGP loop prevention (RFC 4271 §9.1.2) rejected the Update at once. You fix that in the next lab.

The card below replays the whole chain with this lab's values, from `pe2`'s VRF to `ce1`:

```show
title: "RD, RT and VPN label, each doing its own job"
text: Simulated with this lab's values after Task 1. Follow 192.168.2.0/24 from pe2's VRF into pe1's. Label numbers are from one run of the lab; yours may differ.
simulate:
  - caption: "pe2 exports 192.168.2.0/24 from VRF cust-a. The RD 10.255.0.3:100 makes it a unique VPNv4 prefix; the RT 65000:100 says which VRFs may import it; label 144 is what pe2 wants to see on packets for it."
    send:
      - {path: [pe2, p1, pe1], label: "VPNv4 UPDATE", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.3:100", NLRI: 192.168.2.0/24, RT: "65000:100", label: 144, next hop: 10.255.0.3}, tag: [RD, RT, label]}
  - caption: pe1 doesn't look at the RD to decide. Its VRF cust-a imports RT 65000:100, so the route is copied in, with the RD stripped, as 192.168.2.0/24 via 10.255.0.3, label 144.
  - caption: pe1 resolves next hop 10.255.0.3 through LDP (label 17) and installs encap mpls 17/144 in table 100. A packet for h2 will carry both.
    send:
      - {from: pe1, to: p1, label: "[17|144] IPv4", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: "17 (LDP)", inner label: "144 (VPN), S=1", destination: 192.168.2.10}, tag: [outer label, inner label]}
  - caption: pe1 then advertises the route to ce1 over eBGP, with AS path 65000 65100. ce1 is AS 65100, sees its own AS and rejects it, the problem of the next lab.
    send:
      - {from: pe1, to: ce1, label: "UPDATE (rejected)", color: "#c92a2a", drop: "own AS in path", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS path: "65000 65100"}}
```

The same route as three tables, each pointing at the one it came from:

```show
title: "One route, three tables"
text: Step through 192.168.2.0/24 from pe2's VRF, through the VPN table, into pe1's VRF, after Task 1.
simplifies: "One route; the reverse direction and ce1's rejection are left out. Label numbers are from one run of the lab."
scene:
  type: table
  from: "mpls-l3vpn-rd-rt-labels, show bgp ipv4 vpn detail and show ip route vrf cust-a on pe1 (this README)"
  refs:
    "VPN table (VPNv4)": {came from: "pe2 VRF cust-a"}
    "pe1 VRF cust-a": {came from: "VPN table (VPNv4)"}
tables:
  "pe2 VRF cust-a":
    columns: [prefix, learned from]
    rows:
      - ["192.168.2.0/24", ce2]
  "VPN table (VPNv4)":
    columns: [RD, prefix, RT, label, came from]
    rows: []
  "pe1 VRF cust-a":
    columns: [prefix, via, labels, came from]
    rows: []
simulate:
  - caption: "pe2 holds ce2's network in its customer table, VRF cust-a. Task 1 lets it send the route into the provider's VPN table."
    mark: {"pe2 VRF cust-a": {"192.168.2.0/24": info}}
  - caption: "pe2 sends it with three extras. The Route Distinguisher (RD) 10.255.0.3:100 makes the route unique in BGP (10.255.0.3:100:192.168.2.0/24); the Route Target (RT) 65000:100 tags which VRFs may take it; label 144 is what pe2 wants on packets for it."
    tables: {"VPN table (VPNv4)": {set: [["10.255.0.3:100", "192.168.2.0/24", "RT:65000:100", "144", "192.168.2.0/24"]]}}
    mark: {"VPN table (VPNv4)": {"10.255.0.3:100": {RT: info, label: info}}}
  - caption: "pe1's cust-a takes routes tagged 65000:100, so the route is copied in. The RD is dropped: in the VRF it is plain 192.168.2.0/24 via 10.255.0.3, label 144."
    tables: {"pe1 VRF cust-a": {set: [["192.168.2.0/24", "10.255.0.3", "144", "10.255.0.3:100"]]}}
    mark: {"pe1 VRF cust-a": {"192.168.2.0/24": ok}}
  - caption: "To reach 10.255.0.3, pe1 uses LDP's label 17 via 10.0.1.1 on eth1. Packets for h2 leave with 17 on top and 144 underneath: label 17/144."
    tables: {"pe1 VRF cust-a": {set: [["192.168.2.0/24", "10.0.1.1, eth1", "17/144", "10.255.0.3:100"]]}}
    mark: {"pe1 VRF cust-a": {"192.168.2.0/24": {labels: ok}}}
```

> **Think about it:** Suppose `pe1` and `pe2` had been configured with the *same* RD `65000:100` instead of unique per-PE RDs. Everything would still work in this two-PE lab — so when does sharing an RD across two PEs break? (Hint: imagine Site 1 is dual-homed to `pe1` and `pe3`, both peering with a Route Reflector.)

```quiz
question: "Which field decides whether pe1's VRF cust-a imports pe2's route?"
choices:
  - text: "The Route Distinguisher 10.255.0.3:100"
    why: "The RD only makes the prefix unique in BGP; it never decides imports."
  - text: "The Route Target 65000:100"
    correct: true
    why: "VRFs import routes whose RT matches their import list; cust-a imports 65000:100."
  - text: "The VPN label"
    why: "The label is for the data plane at pe2; it has nothing to do with import."
```

```quiz
question: "Why should each PE use its own RD for the same VRF?"
choices:
  - text: "Because BGP refuses two routes with the same RD"
    why: "BGP accepts them; it just treats them as the same prefix."
  - text: "So a route reflector sees two different prefixes for a dual-homed site and keeps both paths, instead of choosing one"
    correct: true
    why: "With one shared RD, two PEs' routes to the same site are the same VPNv4 prefix, and the RR reflects only its best path."
  - text: "Because the RD sets the VPN label"
    why: "Labels are allocated separately, per VRF here."
```

## Summary

- Every VPN-IPv4 (VPNv4) route answers three questions with three fields: the Route Distinguisher (RD) says which prefix it is, the Route Target (RT) says which tables may import it, and the VPN label says which table a packet belongs to on arrival.
- The RD is part of the prefix and only makes it unique in BGP. It never decides which VRF imports a route.
- The RT is an extended community. A PE stamps its export RTs on the routes it sends and compares received RTs with its import list.
- A route has one RD but can carry several RTs, which is why sharing a route doesn't mean advertising it several times.
- A mismatch in the RTs fails quietly: the session is up and the route is in the VPN table, but the customer's table stays empty.
- The egress PE pops the VPN label and looks the packet up in the VRF that the label names. One label per VRF is therefore enough.
- You exported and imported Customer A's routes on both PEs and saw a two-label stack, 17 over 144, in the VRF's table. The customer router still rejected the route, because its own AS number was in the path.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Route Distinguisher (RD) | Eight bytes in front of a customer prefix that make it unique in BGP | RD vs RT vs VPN service label |
| Route Target (RT) | An extended community that decides which VRFs may import a route | RD vs RT vs VPN service label |
| VPN service label | The label the egress PE wants on packets for a route, so it can pick the VRF | RD vs RT vs VPN service label |
| VPN-IPv4 prefix | The 12-byte combination of an RD and an IPv4 prefix | RD vs RT vs VPN service label |
| Extended community | An 8-byte route tag that starts with a type, so a router can tell an RT from other tags | RD vs RT vs VPN service label |
| Label block | A range of labels that FRRouting's route manager hands to one daemon | RD vs RT vs VPN service label |
| Route leaking | Copying routes between two BGP instances, here the VRF's and the default one | How FRR moves a route from a VRF into VPNv4 and back |
| Two-label stack | The transport label on top and the VPN label underneath | Part 1 — Route Distinguishers, Route Targets, and VPNv4 label export |
| Recursion | Resolving the BGP next hop through another route, which adds the transport label | Part 1 — Route Distinguishers, Route Targets, and VPNv4 label export |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-rd-rt-labels
```

## Security lens

- A single typo in an `rt vpn import` or `rt vpn export` command can leak one customer's routes into another customer's VRF. Tenant isolation breaks silently, across the whole backbone.
- Suppose a PE accepts Extended Communities from a CE over eBGP without inbound filtering. A malicious CE could then attach another customer's Route Target (`RT:65000:200`) to its routes, to inject them into a victim VRF.
- Notice it: `show bgp ipv4 vpn detail` displays the exact `Extended Community: RT:...` attached to every VPNv4 route, and `show ip route vrf cust-a` shows which routes actually entered the VRF.
- Stop it: strip or overwrite BGP Extended Communities on PE–CE inbound route-maps, and enforce strict RT allocation conventions in automation. RFC 4364 makes the first part a duty: a PE MUST filter out routes with RTs the customer isn't allowed to use ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)). Route Target Constrain (RFC 4684) is no substitute. It saves routers from routes they don't need, and its filters "are not intended for security purposes" ([RFC 4684 §8](https://www.rfc-editor.org/rfc/rfc4684.html#section-8)).

## Further consideration

1. **Per-PE unique RD vs shared RD with Route Reflectors:** Why does sharing the same RD (`65000:100`) across two PEs serving a dual-homed customer site break BGP path diversity at a VPNv4 Route Reflector, and how does unique-RD-per-PE (`<loopback>:<vrf>`) interact with BGP Add-Path (RFC 7911)?
2. **Route Target Constrain (RFC 4684):** In a 500-PE network with 2,000 VRFs, a Route Reflector normally reflects *every* VPNv4 route to *every* PE, and each PE discards most of them. How does Route Target Constrain (Address Family Identifier (AFI) 1 / Subsequent Address Family Identifier (SAFI) 132) push RT import filtering back to the Route Reflectors?

## Reference

- [RFC 4360 §2, §3.1, §3.2, §4](https://www.rfc-editor.org/rfc/rfc4360.html#section-3.1): EXTENDED_COMMUNITIES attribute (type code 16), the I and T bits, the two-octet AS specific layout, and the Route Target sub-type 0x02 with type high octet 0x00, 0x01 or 0x02 (Two-Octet AS-Specific Route Target `0x0002`)
- [RFC 4364 §4.1–§4.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1): VPN-IPv4 prefixes, Route Distinguishers, and Route Targets
- [RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1): one RD but several RTs per route and why, why ordinary communities were inadequate, and the PE's duty to filter a customer's RTs
- [RFC 4760 §3](https://www.rfc-editor.org/rfc/rfc4760.html#section-3): MP_REACH_NLRI, the attribute that carries advertised VPNv4 routes
- [RFC 4360 §1](https://www.rfc-editor.org/rfc/rfc4360.html#section-1): what extended communities add over ordinary ones
- [RFC 4684 §8](https://www.rfc-editor.org/rfc/rfc4684.html#section-8): Route Target membership filters are not a security tool
- [Cisco Nexus 9000 NX-OS Label Switching guide, Configuring MPLS Layer 3 VPN Load Balancing](https://www.cisco.com/c/en/us/td/docs/dcn/nx-os/nexus9000/101x/configuration/label-switching/cisco-nexus-9000-series-nx-os-label-switching-configuration-guide-101x/m-configuring-mpls-layer-3-vpn-load-balancing.html): multihomed sites need a different RD per VRF behind a route reflector
- [FRR 10.4 user docs, bgp.rst](https://github.com/FRRouting/frr/blob/stable/10.4/doc/user/bgp.rst): VPN routes that no VRF imports are retained by default
- [RFC 8277 §2](https://www.rfc-editor.org/rfc/rfc8277.html#section-2) and [§2.2](https://www.rfc-editor.org/rfc/rfc8277.html#section-2.2): Using BGP to Bind MPLS Labels to Address Prefixes; the 3-bit Rsrv field, zero on transmission and ignored on reception
- [FRR 10.4 `bgpd/bgp_label.h`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_label.h): `bgp_set_valid_label()` sets bit `0x02` of the label's third byte
- Live capture from this lab (Dec 2026, FRR 10.4): `pe1`'s VPNv4 `UPDATE` on `p1:eth2` and `show debugging label-table` on both PEs (series run in order: label blocks ldp `16`–`79` and `80`–`143`, bgp `144`–`271`; the NLRI starts `70 00 09 03`)
- [FRR 10.4 BGP L3VPN documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): `rd vpn export`, `rt vpn`, `label vpn export auto` (`auto` takes a label from zebra's pool; without the command, route export is blocked), `import vpn`, `export vpn`
