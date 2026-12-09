# Route Distinguishers, Route Targets, and VPNv4 label export

## Scenario

`pe1` and `pe2` now hold Customer A's local prefixes (`192.168.1.0/24` on `pe1`, `192.168.2.0/24` on `pe2`) inside Virtual Routing and Forwarding (VRF) `cust-a`, and have an `Established` Multiprotocol Border Gateway Protocol (MP-BGP) Virtual Private Network version 4 (VPNv4) session across `p1`. Nothing crosses the core yet because neither PE knows how to tag or export VRF `cust-a` routes. In this lab you configure unique per-Provider Edge (PE) **Route Distinguishers (RDs)**, shared **Route Targets (RTs)**, and per-VRF **Virtual Private Network (VPN) service labels**.

| Node | Role | Loopback (`lo`) | VRF `cust-a` RD | VRF `cust-a` RT |
|------|------|-----------------|-----------------|-----------------|
| `pe1` | PE 1 (Autonomous System (AS) 65000) | `10.255.0.1/32` | `10.255.0.1:100` | `65000:100` (both) |
| `pe2` | PE 2 (AS 65000) | `10.255.0.3/32` | `10.255.0.3:100` | `65000:100` (both) |

## Concepts for this lab

For the full background on VPNv4 encoding, read `mpls-reading-l3vpn-architecture`. Everything you need for this lab is taught here.

### RD vs RT vs VPN service label

Request for Comments (RFC) 4364 splits multi-tenant route distribution into three distinct fields carried inside every VPNv4 `MP_REACH_NLRI` update (RFC 4760 §4, RFC 8277 §2):

```figure
type: header
title: "VPNv4 route in MP_REACH_NLRI, as pe2 sends 192.168.2.0/24"
note: "Layout from RFC 4364 §4.3.4 and RFC 8277 §2."
fields:
  - {name: "Length", bits: 8, value: 112, about: "length of everything after this byte, in bits: 24 label + 64 RD + prefix length"}
  - {name: "Label", bits: 20, value: 144, highlight: true, about: "VPN service label the egress PE uses to pick the VRF"}
  - {name: "Reserved", bits: 3, value: 0, short: Rsv, about: "reserved bits, sent as zero (the Traffic Class field in RFC 3107)"}
  - {name: "Bottom of Stack", bits: 1, value: 1, short: S, about: "1 because this is the last label"}
  - {name: "RD Type", bits: 16, value: 1, short: Type, about: "Route Distinguisher format; 1 means IPv4 address plus number"}
  - {name: "RD Value", bits: 48, value: "10.255.0.3:100", highlight: true, about: "Route Distinguisher: makes identical customer prefixes unique in BGP"}
  - {name: "IPv4 Prefix", bits: "0-32", value: "192.168.2.0/24", about: "customer prefix; only as many bits as the prefix length"}
```

- **Route Distinguisher (RD) — uniqueness only (RFC 4364 §4.1–§4.2):** An 8-byte value prepended to the 4-byte Internet Protocol version 4 (IPv4) prefix to create a **12-byte VPN-IPv4 Network Layer Reachability Information (NLRI)** prefix (e.g., `10.255.0.3:100:192.168.2.0/24`). Best practice: **unique per PE per VRF** (`<loopback>:<vrf-id>`) so a Route Reflector (RR) never hides dual-homed paths. An RD never decides which VRF imports a route.
- **Route Target (RT) — import/export policy (RFC 4360 §4, RFC 4364 §4.3):** An 8-byte BGP Extended Community (`0x0002` for Two-Octet Autonomous System (AS)-Specific RT, e.g., `RT:65000:100`). Export RTs stamp outgoing routes; import RTs decide which remote routes enter a local VRF.
- **VPN service label (RFC 8277 §2):** A 20-bit Multiprotocol Label Switching (MPLS) label advertised with the VPNv4 route. FRRouting (FRR)'s `label vpn export auto` allocates one **per-VRF** inbound label (such as `144`) and installs `144 dev cust-a proto bgp` in the egress PE's Label Forwarding Information Base (LFIB). Why 144? `zebra` hands each daemon its own blocks of labels, in the order the daemons ask for them. In the run shown here `ldpd` held 16–143 and `bgpd`'s block started at 144; the order can change from one lab start to the next, so your VPN label may be a different number (`show debugging label-table` on a PE lists the blocks). The examples in this series use 144.

| Field | Wire encoding | Job | In this lab |
|---|---|---|---|
| **RD** | 8-byte prefix + 4-byte IPv4 → 12-byte VPNv4 NLRI | Keeps overlapping prefixes unique in BGP | `10.255.0.1:100` (`pe1`), `10.255.0.3:100` (`pe2`) |
| **RT** | 8-byte BGP Extended Community (`0x0002`) | Controls which VRFs import/export a route | `65000:100` (both PEs) |
| **VPN label** | 3 bytes in front of the RD in the NLRI | Tells the egress PE which VRF a packet is for | one per VRF, chosen by each PE (`144` on `pe2` in the examples) |

### How FRR moves a route from a VRF into VPNv4 and back

FRR builds a Layer 3 Virtual Private Network (L3VPN) out of **route leaking** between two BGP instances: the VRF instance (`router bgp 65000 vrf cust-a`) and the default instance, which owns the `ipv4 vpn` table and the session to the other PE. The five commands in Task 1 each control one step:

1. **`export vpn`** — copy the VRF's best IPv4 routes (from `ce1`, and connected routes) into the default instance's `ipv4 vpn` table.
2. **`rd vpn export 10.255.0.1:100`** — on the way, prefix each one with this RD, so `192.168.1.0/24` becomes `10.255.0.1:100:192.168.1.0/24`.
3. **`rt vpn both 65000:100`** — attach `RT:65000:100` as an extended community (export), and accept VPN routes carrying it (import).
4. **`label vpn export auto`** — allocate one local label for the VRF from a pool kept by zebra and attach it as the route's VPN label. The FRR documentation notes that without this command the export is blocked.
5. **`import vpn`** — copy every VPN route whose RTs match the import list into the VRF, stripping the RD and remembering the label.

From there the default instance advertises the VPNv4 routes to `pe2` over the session from the last lab, with the next hop set to `pe1`'s loopback.

### What the egress PE does with label 144

On `pe2`, `label vpn export auto` installs one kernel MPLS route: "label 144 → pop, and hand the packet to the VRF device `cust-a`". A packet that arrives with label 144 is popped and then looked up as IPv4 in table `100`, which finds the route to `ce2`. That's why one label per VRF is enough: the IP lookup after the pop does the rest. The cost is a second lookup at the egress for every packet; `mpls-l3vpn-label-allocation` compares the per-next-hop alternative.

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

## Before you start

- `mpls-l3vpn-vrf-pe-ce`: PE–CE external BGP (eBGP) established in VRF `cust-a` on `pe1` and `pe2`.

## Route Distinguishers, Route Targets, and VPNv4 label export

Once `pe2` exports `192.168.2.0/24` with RD `10.255.0.3:100`, RT `65000:100`, and VPN label `144`, `pe1` imports it into VRF `cust-a` and recurses `10.255.0.3` onto Label Distribution Protocol (LDP) transport label `17` to build the two-label stack `17/144`.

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

**Predict:** Once `pe1` and `pe2` exchange VPNv4 routes and install them in `vrf cust-a`, `pe1` will advertise `192.168.2.0/24` to Customer Edge (CE) router `ce1` with `AS_PATH: 65000 65100`. Will `ce1` accept it, and will `h1` be able to ping `h2` yet? Why or why not?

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

> **Your label numbers may differ.** The labels shown here come from one run of the lab. FRR's `zebra` hands out label blocks in the order the daemons ask for them, and each daemon picks labels from its block in the order it learns prefixes, so the numbers can change between starts (`show debugging label-table` shows which blocks each daemon got). What each label does, push, swap or pop, does not change.

```text
B>  192.168.2.0/24 [200/0] via 10.255.0.3 (vrf default) (recursive), label 144, weight 1
  *                          via 10.0.1.1, eth1 (vrf default), label 17/144, weight 1
```

Read the first line as "the BGP route via `10.255.0.3`, which is resolved recursively, needs VPN label 144". The indented line is the result of the recursion: to reach `10.255.0.3`, use the Intermediate System to Intermediate System (IS-IS) next hop `10.0.1.1` on `eth1` with LDP label 17. Combined, the packet leaves with **17 on top, 144 underneath**. `(vrf default)` reminds you that the next hop lives in the provider's global table, not in `cust-a`.

In `show bgp ipv4 vpn detail`, each route is grouped under its `Route Distinguisher:` heading; look for the `Extended Community: RT:65000:100` line and the route's label line to see all three fields of the table above on one real route.

On `pe2`, `show mpls table` confirms the inbound per-VRF label (`144 BGP cust-a`). Yet on `ce1`, `show bgp ipv4 unicast` **still does not contain `192.168.2.0/24`**!

### What happened

The VPNv4 control plane and PE MPLS label stack are completely up: `pe2` exported `192.168.2.0/24` with RD `10.255.0.3:100`, RT `65000:100`, and VPN label `144`; `pe1` matched `RT:65000:100`, imported it into VRF `cust-a`, and programmed `encap mpls 17/144` into Linux routing table `100`.

However, when `pe1` advertised `192.168.2.0/24` over eBGP to `ce1`, the `AS_PATH` was `65000 65100`. Because `ce1` itself is **AS 65100**, RFC 4271 §9 eBGP loop prevention rejected the Update immediately — which you will fix in the next lab.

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-rd-rt-labels
```

## Security lens

- A single typo in an `rt vpn import` or `rt vpn export` command leaks one customer's routes directly into another customer's VRF — breaking tenant isolation silently across the backbone.
- If a PE accepts unstripped Extended Communities from a CE over eBGP without inbound filtering, a malicious CE could attach another customer's Route Target (`RT:65000:200`) to its routes to inject them into a victim VRF.
- Notice it: `show bgp ipv4 vpn detail` displays the exact `Extended Community: RT:...` attached to every VPNv4 route, and `show ip route vrf cust-a` shows which routes actually entered the VRF.
- Stop it: strip or overwrite BGP Extended Communities on PE–CE inbound route-maps, enforce strict RT allocation conventions in automation, and use Route Target Constrain (RFC 4684) at scale.

## Further consideration

1. **Per-PE unique RD vs shared RD with Route Reflectors:** Why does sharing the same RD (`65000:100`) across two PEs serving a dual-homed customer site break BGP path diversity at a VPNv4 Route Reflector, and how does unique-RD-per-PE (`<loopback>:<vrf>`) interact with BGP Add-Path (RFC 7911)?
2. **Route Target Constrain (RFC 4684):** In a 500-PE network with 2,000 VRFs, a Route Reflector normally reflects *every* VPNv4 route to *every* PE, and each PE discards 99% of them. How does Route Target Constrain (Address Family Identifier (AFI) 1 / Subsequent Address Family Identifier (SAFI) 132) push RT import filtering back to the Route Reflectors?

## Reference

- [RFC 4364 §4.1–§4.3](https://www.rfc-editor.org/rfc/rfc4364#section-4.1): VPN-IPv4 prefixes, Route Distinguishers, and Route Targets
- [RFC 4360 §4](https://www.rfc-editor.org/rfc/rfc4360#section-4): Two-Octet AS-Specific Route Target Extended Community (`0x0002`)
- [RFC 8277 §2](https://www.rfc-editor.org/rfc/rfc8277#section-2): Using BGP to Bind MPLS Labels to Address Prefixes
- [FRR 10.4 BGP L3VPN documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): `rd vpn export`, `rt vpn`, `label vpn export auto`, `import vpn`, `export vpn`
- [FRR BGP documentation, `label vpn export`](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): `auto` takes a label from zebra's pool; without the command, route export is blocked (How FRR moves a route)
