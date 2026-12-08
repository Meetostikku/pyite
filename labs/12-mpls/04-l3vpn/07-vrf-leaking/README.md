# Local VRF route leaking with `import vrf`

## Scenario

So far, every cross-site route in your Layer 3 Virtual Private Network (L3VPN) crossed Multiprotocol Border Gateway Protocol (MP-BGP) Virtual Private Network version 4 (VPNv4) using Route Distinguishers (RDs) and Route Targets (RTs). Sometimes two Virtual Routing and Forwarding (VRF) instances on the **same** Provider Edge (PE) router — for example, a local tenant VRF (`blue`) and a local shared-services VRF (`shared`) — need to talk directly without touching VPNv4 or Multiprotocol Label Switching (MPLS) at all. In this lab you build local VRF-to-VRF route leaking on `pe1` with FRRouting (FRR)'s `import vrf` and contrast it with RT-based leaking.

| Node | VRF | Linux Table | Dummy Interface | Subnet |
|------|-----|-------------|-----------------|--------|
| `pe1` | `shared` | `200` | `dum0` | `172.16.100.1/24` |
| `pe1` | `blue` | `201` | `dum1` | `172.16.10.1/24` |

VRF `cust-a` (table `100`) stays untouched so your MPLS L3VPN between `h1` and `h2` keeps running.

## Concepts for this lab

For the full background on VRF isolation and RT-based extranets, read `mpls-reading-l3vpn-architecture`. Everything you need for this lab is taught here.

### Local `import vrf` vs RT-based VPNv4 leaking

There are two ways to move routes between VRFs on a PE:

| Mechanism | Scope | Requires MPLS / RD / RT? | How packets cross VRFs |
|---|---|---|---|
| **Local `import vrf`** | One router (`pe1`) only | No — pure local Border Gateway Protocol (BGP) table import | Kernel routes directly into the target VRF device (`dev shared` / `dev blue`) |
| **RT-based VPNv4 leaking** | Across the entire MPLS backbone (`pe1`–`pe2`–`pe3`) | Yes — RD, export/import RTs, and VPN labels | Two-label MPLS stack across P routers (explored in `mpls-l3vpn-topologies-shared-services`) |

```mermaid
flowchart LR
  b["pe1 VRF blue (table 201)<br/>172.16.10.0/24 (dum1)"] -->|"import vrf blue"| s["pe1 VRF shared (table 200)<br/>172.16.100.0/24 (dum0)"]
  s -->|"import vrf shared"| b
```

```show
title: "import vrf: two tables on one router learn each other's routes"
text: Simulated, Task 1 on pe1. Drawn as three boxes; all of it happens inside pe1.
simplifies: The two VRFs are drawn as separate nodes; no packet leaves pe1, and no RD, RT or label is involved.
stage:
  nodes:
    blue: {at: [60, 130], kind: router, label: "VRF blue (table 201)"}
    bgp: {at: [330, 130], kind: router, label: "pe1 bgpd"}
    shared: {at: [600, 130], kind: router, label: "VRF shared (table 200)"}
  links: [blue-bgp, bgp-shared]
tables:
  "pe1 kernel routes":
    columns: [table, route]
    rows:
      - [blue, "172.16.10.0/24 dev dum1"]
      - [shared, "172.16.100.0/24 dev dum0"]
simulate:
  - caption: "`import vrf blue` in VRF shared's BGP copies blue's 172.16.10.0/24 into shared's BGP table and kernel table, pointing into the blue VRF device."
    send:
      - {path: [blue, bgp, shared], label: "172.16.10.0/24", color: "#1c7ed6", pdu: {proto: BGP import vrf, prefix: 172.16.10.0/24, source VRF: blue, target VRF: shared}}
    tables: {"pe1 kernel routes": {set: [[shared + blue, "172.16.10.0/24 via VRF blue"]]}}
  - caption: "`import vrf shared` in VRF blue does the reverse. Both directions exist, so a ping between 172.16.10.1 and 172.16.100.1 gets its answer."
    send:
      - {path: [shared, bgp, blue], label: "172.16.100.0/24", color: "#1c7ed6", pdu: {proto: BGP import vrf, prefix: 172.16.100.0/24, source VRF: shared, target VRF: blue}}
    tables: {"pe1 kernel routes": {set: [[blue + shared, "172.16.100.0/24 via VRF shared"]]}}
```

### How a packet crosses from `blue` to `shared` in Linux

A route can't point at an interface in another VRF directly, because each VRF only sees its own interfaces. Linux solves this by letting a route use **the other VRF's device** as its outgoing interface. FRR installs `172.16.100.0/24 dev shared` in table `201` (VRF `blue`). Step by step, for a ping from `172.16.10.1` to `172.16.100.1`:

1. The packet starts in `blue`, so the kernel looks up `172.16.100.1` in table `201`.
2. The match says "send it to device `shared`". Sending into a VRF device means "look the packet up again in *that* VRF's table".
3. Table `200` has `172.16.100.0/24` connected on `dum0`, so the packet is delivered.
4. The reply, from `172.16.100.1` to `172.16.10.1`, starts in `shared` and needs the mirror route `172.16.10.0/24 dev blue` in table `200`. That is why the leak must go both ways: with only one direction, requests arrive and replies die on the unreachable default.

So the "doorway" is a second routing lookup, not a tunnel or a label. It costs nothing on the wire and is invisible outside `pe1`.

### What FRR copies, and when

`import vrf blue` inside `router bgp 65000 vrf shared` copies every **BGP best path** in `blue` into `shared`. Only BGP routes take part: that's why each VRF needs `redistribute connected`, which turns the `dum` subnets into BGP routes first. Each leaked route keeps a pointer to its source VRF, and FRR shows it as `(vrf shared)` in the other table. Withdraw the route in the source and it disappears from the target. An `import vrf route-map` filters which routes cross.

<details class="deeper"><summary>Going deeper: FRR 10.4 constraint between import vrf and VPNv4</summary>

In FRR 10.4, a single VRF **cannot** run `import vrf` and `import vpn`/`export vpn` at the same time — attempting `import vrf shared` inside VRF `cust-a` returns `% error: Please unconfigure vpn to vrf commands before using import vrf commands`. The reason is in how FRR builds it: `import vrf` reuses the same VRF-to-VPN leaking machinery as L3VPN, with route distinguishers and route targets that FRR derives automatically. The FRR documentation says the two modes are not compatible for the VRFs involved, and the command-line interface (CLI) refuses the mix (the error above comes from `bgpd/bgp_vty.c`). That is why this lab creates two local VRFs (`blue` and `shared`) on `pe1` to demonstrate `import vrf`, whereas multi-PE shared-services leaking uses asymmetric RTs in VPNv4 (`mpls-l3vpn-topologies-shared-services`).

</details>

## Before you start

- `mpls-l3vpn-pe-ce-ospf`: VRF `cust-a` running across `pe1` and `pe2` with external BGP (eBGP) and Open Shortest Path First (OSPF).

## Local VRF route leaking with `import vrf`

Think of two offices on the same floor of one building (`pe1`). RT-based VPNv4 leaking is like mailing a letter through the central post office (`p1`) with an envelope and tracking number; local `import vrf` is simply cutting a controlled doorway directly between the two rooms.

**Predict:** After you create VRFs `shared` (`172.16.100.1/24`) and `blue` (`172.16.10.1/24`) on `pe1` and add `import vrf` in both directions, what next hop will `show ip route vrf blue` print for `172.16.100.0/24` — an MPLS label stack, or a direct cross-VRF interface reference?

**Task 1.** First, create the two Linux VRFs (`shared` and `blue`) and dummy interfaces (`dum0`, `dum1`) in `pe1`'s shell:

```bash on:pe1
ip link show shared >/dev/null 2>&1 || ip link add shared type vrf table 200
ip link set shared up
ip route replace table 200 unreachable default metric 4278198272
ip link show dum0 >/dev/null 2>&1 || ip link add dum0 type dummy
ip link set dum0 master shared up
ip addr replace 172.16.100.1/24 dev dum0

ip link show blue >/dev/null 2>&1 || ip link add blue type vrf table 201
ip link set blue up
ip route replace table 201 unreachable default metric 4278198272
ip link show dum1 >/dev/null 2>&1 || ip link add dum1 type dummy
ip link set dum1 master blue up
ip addr replace 172.16.10.1/24 dev dum1
```

Then configure `router bgp 65000` for VRFs `shared` and `blue` on `pe1` with `redistribute connected` and bidirectional `import vrf`:

```on:pe1
configure terminal
vrf shared
exit-vrf
vrf blue
exit-vrf
router bgp 65000 vrf shared
 bgp router-id 10.255.0.1
 address-family ipv4 unicast
  redistribute connected
  import vrf blue
 exit-address-family
exit
router bgp 65000 vrf blue
 bgp router-id 10.255.0.1
 address-family ipv4 unicast
  redistribute connected
  import vrf shared
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    vrf definition blue
     address-family ipv4
      import ipv4 unicast map SHARED-TO-BLUE
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

Inspect both VRF routing tables on `pe1` and test Internet Control Message Protocol (ICMP) reachability from `blue` to `shared`:

```on:pe1
show ip route vrf blue
show ip route vrf shared
```

```bash on:pe1
ip vrf exec blue ping -c2 -W1 -I 172.16.10.1 172.16.100.1
```

`show ip route vrf blue` installs `172.16.100.0/24` pointing directly at `shared (vrf shared)` with zero MPLS labels:

```text
IPv4 unicast VRF blue:
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1
C>* 172.16.10.0/24 is directly connected, dum1, weight 1
L>* 172.16.10.1/32 is directly connected, dum1, weight 1
B>* 172.16.100.0/24 [20/0] is directly connected, shared (vrf shared), weight 1
```

### What happened

FRR's `import vrf` copied BGP routes directly between `pe1`'s local VRF Routing Information Bases (RIBs) and programmed cross-VRF kernel routes (`dev shared` / `dev blue`). No Route Distinguisher, Route Target or MPLS label ever left `pe1`, and no label is used to forward the packet. `ip vrf exec blue ping -I 172.16.10.1 172.16.100.1` succeeded with `0% packet loss` because both VRFs had symmetric leaked routes for each other's subnet.

> **Think about it:** Local `import vrf` only works on one router (`pe1`). If a second branch of `blue` sits behind `pe2`, why do you need RT-based VPNv4 leaking (`mpls-l3vpn-topologies-shared-services`) instead?

```quiz
question: "What does local `import vrf` on pe1 need?"
choices:
  - text: "A Route Distinguisher and Route Targets"
    why: "import vrf works without either; it copies routes between local BGP tables directly."
  - text: "Nothing beyond BGP on the one router: no RD, RT or MPLS label"
    correct: true
    why: "It is a local copy between VRFs on pe1; RT-based leaking is what you need across PEs."
  - text: "An LDP session between the VRFs"
    why: "LDP runs in the global table only; VRFs on one router don't need labels to reach each other."
```

```quiz
question: "Why did the ping between VRF blue and VRF shared need routes leaked in both directions?"
choices:
  - text: "Because each VRF needs a route for the other's subnet: the request goes one way, the reply the other"
    correct: true
    why: "Leaking only one direction lets the request in, but the reply would find no route in its own VRF."
  - text: "Because FRR refuses one-way import"
    why: "One-way import works; it just isn't enough for a two-way conversation."
  - text: "Because the dummy interfaces need two routes each"
    why: "They need one route each, in the other VRF."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-vrf-leaking
```

## Security lens

- An unfiltered `import vrf <name>` imports **every** route from the source VRF — including management subnets or other tenants' leaked routes if present — collapsing VRF isolation in one line.
- Because local VRF leaking bypasses Route Targets and MPLS labels, an audit that only checks VPNv4 RTs (`show bgp ipv4 vpn`) will completely miss local cross-VRF leaks on a PE.
- Notice it: `show ip route vrf blue` flags cross-VRF routes with `(vrf shared)`, and `show running-config bgpd` lists every `import vrf` statement.
- Stop it: always pair `import vrf` with an explicit `import vrf route-map <map>` matching an approved prefix-list, and enforce stateful firewalling when bridging untrusted VRFs to shared services.

## Further consideration

1. **One-way leaking and return paths:** What happens if `blue` runs `import vrf shared`, but `shared` forgets `import vrf blue`? Why does ping fail even though `blue` has a valid route to `172.16.100.1`?
2. **Overlapping prefixes in `import vrf`:** Just like RT-based shared VRFs, what happens if two local VRFs (`blue` and `red`) both contain `192.168.1.0/24` and `shared` runs `import vrf blue` and `import vrf red`?

## Reference

- [FRR 10.4 BGP VRF route leaking documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-vrf-route-leaking): `import vrf` and `import vrf route-map`
- [Linux kernel VRF documentation](https://docs.kernel.org/networking/vrf.html): VRF devices, `l3mdev` rules, routes through another VRF's device
- [RFC 4364 §4.3.5](https://www.rfc-editor.org/rfc/rfc4364#section-4.3.5): Extranet / shared-services VPN topologies
- [FRR BGP documentation, `import vrf`](https://docs.frrouting.org/en/latest/bgp.html#bgp-l3vpn): RD and RT auto-derived; not compatible with explicit `import vpn`/`export vpn` (What FRR copies)
- [FRR source, bgpd/bgp_vty.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): the "Please unconfigure vpn to vrf commands" error
