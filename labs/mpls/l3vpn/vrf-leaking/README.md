# Local VRF route leaking with `import vrf`

## Introduction

**The problem.** A Virtual Routing and Forwarding (VRF) instance's whole purpose is to keep others out. Yet full isolation is rarely what a business wants. As the lesson's own examples, two departments may need the same file server, or a supplier one application. The Virtual Private Network (VPN) architecture planned for this from the start. It calls a VPN within one company an **intranet** and one that spans several companies an **extranet**, and it allows a site to be in several at once ([Request for Comments (RFC) 4364 §1.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.1)).

**Where it came from.** `mpls-reading-l3vpn-architecture` tells where the Layer 3 VPN (L3VPN) design came from,
and `mpls-l3vpn-vrf-pe-ce` tells where the Linux VRF device came from: David Ahern of Cumulus
Networks proposed the design in 2015, with each routing domain as a network device
([LWN, Proposal for VRF-lite](https://lwn.net/Articles/652949/)). This lab opens a door between two
such devices on one router.

**Where this lab fits.** This is the seventh lab of the `mpls-l3vpn` series, after
`mpls-l3vpn-pe-ce-ospf`. You leak routes between two VRFs on the same Provider Edge (PE) router,
and compare that with leaking by Route Target. The `mpls-l3vpn-topologies` series builds whole
extranets that way. The next lab, `mpls-l3vpn-tc-bits`, marks the labels for quality of service.

## Before you start

- `mpls-l3vpn-pe-ce-ospf`: the last step before this one. `cust-a` works across `pe1` and `pe2`, with a different routing protocol on each customer link.
- From the earlier labs: a separate routing table per customer on Linux, with its unreachable default route, and Route Distinguishers and Route Targets.

## Scenario

So far, every cross-site route in your Layer 3 Virtual Private Network (L3VPN) traveled as a VPN-IPv4 (VPNv4) route over Multiprotocol Border Gateway Protocol (MP-BGP). Route Distinguishers (RDs) and Route Targets (RTs) steered it.

Sometimes two Virtual Routing and Forwarding (VRF) instances on the **same** Provider Edge (PE) router need to talk directly. Take a local tenant VRF (`blue`) and a local shared-services VRF (`shared`). They should reach each other without touching VPNv4 or Multiprotocol Label Switching (MPLS) at all. In this lab you leak routes between them on `pe1` with the `import vrf` command of FRRouting (FRR), and contrast it with RT-based leaking.

| Node | VRF | Linux Table | Dummy Interface | Subnet |
|------|-----|-------------|-----------------|--------|
| `pe1` | `shared` | `200` | `dum0` | `172.16.100.1/24` |
| `pe1` | `blue` | `201` | `dum1` | `172.16.10.1/24` |

The dummy interfaces exist only in software. Each stands in for the network behind one tenant, so the lab needs no extra hosts or cables.

VRF `cust-a` (table `100`) stays untouched so your MPLS L3VPN between `h1` and `h2` keeps running.

## Concepts for this lab

For the full background on VRF isolation and RT-based extranets, read `mpls-reading-l3vpn-architecture`. Everything you need for this lab is taught here.

### Why open a door in a wall you just built?

The cost is that the two sides must now agree on addresses. Separate VPNs may reuse the same address space freely. Once they share a site, that holds only as long as no overlapping address needs to talk to the shared one ([RFC 4364 §1.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.3)). The lesson's own warning: each leaked route is a hole you have to remember, because the VRF no longer guarantees isolation by itself.

### Local `import vrf` vs RT-based VPNv4 leaking

There are two ways to move routes between VRFs on a PE:

| Mechanism | Scope | Requires MPLS / RD / RT? | How packets cross VRFs |
|---|---|---|---|
| **Local `import vrf`** | One router (`pe1`) only | None you configure: a local BGP import; FRR derives an RD and RT internally | Kernel routes directly into the target VRF device (`dev shared` / `dev blue`) |
| **RT-based VPNv4 leaking** | Across the entire MPLS backbone (`pe1`–`pe2`–`pe3`) | Yes — RD, export/import RTs, and VPN labels | Two-label MPLS stack across the core routers (explored in `mpls-l3vpn-topologies-shared-services`) |

The second row can work inside one router too. RFC 4364 says that copying a route between two VRFs on the same PE is "the same decision that would be made if the VRFs were on different PEs": it depends on the route's RT and the other VRF's import list ([RFC 4364 §4.3.6](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.6)). In the lesson's own summary, RTs give you one policy language for the whole network, and the local command gives you something shorter: it names the source VRF directly, and works only where both VRFs live.

```mermaid
flowchart LR
  b["pe1 VRF blue (table 201)<br/>172.16.10.0/24 (dum1)"] -->|"import vrf blue"| s["pe1 VRF shared (table 200)<br/>172.16.100.0/24 (dum0)"]
  s -->|"import vrf shared"| b
```

```show
title: "import vrf: two tables on one router learn each other's routes"
text: Step through Task 1 on pe1. Both tables are inside pe1; nothing crosses a wire.
simplifies: "Two routes per VRF: the unreachable default and the /32 local routes are left out. Routes shown in the kernel form (ip route); FRR route-type codes spelled out."
scene:
  type: table
  from: "mpls-l3vpn-vrf-leaking, show ip route vrf blue and ip route get on pe1 (this README)"
  refs:
    "VRF blue (table 201)": {copy of: "VRF shared (table 200)"}
    "VRF shared (table 200)": {copy of: "VRF blue (table 201)"}
tables:
  "VRF blue (table 201)":
    columns: [prefix, kernel route, learned, copy of]
    rows:
      - ["172.16.10.0/24", dev dum1, connected, "-"]
  "VRF shared (table 200)":
    columns: [prefix, kernel route, learned, copy of]
    rows:
      - ["172.16.100.0/24", dev dum0, connected, "-"]
simulate:
  - caption: "Before Task 1's BGP part, each VRF knows only its own subnet. blue has dum1, shared has dum0, and neither can reach the other."
  - caption: "redistribute connected turns each subnet into a BGP route, and import vrf blue (in VRF shared) copies blue's route into shared. It points out of the VRF device blue, not an interface."
    tables: {"VRF shared (table 200)": {set: [["172.16.10.0/24", "dev blue", BGP copy, "172.16.10.0/24"]]}}
    mark: {"VRF shared (table 200)": {"172.16.10.0/24": info}}
  - caption: "import vrf shared (in VRF blue) does the reverse. show ip route vrf blue now lists B>* 172.16.100.0/24 ... shared (vrf shared), with no MPLS label."
    tables: {"VRF blue (table 201)": {set: [["172.16.100.0/24", "dev shared", BGP copy, "172.16.100.0/24"]]}}
    mark: {"VRF blue (table 201)": {"172.16.100.0/24": ok}}
  - caption: "Both ways exist, so the ping from 172.16.10.1 to 172.16.100.1 gets its reply: a second lookup in the other VRF's table, each way."
    mark: {"VRF blue (table 201)": {"172.16.100.0/24": ok}, "VRF shared (table 200)": {"172.16.10.0/24": ok}}
```

### What FRR copies, and when

`import vrf blue` inside `router bgp 65000 vrf shared` copies every **BGP best path** in `blue` into `shared`. Only BGP routes take part. That's why each VRF needs `redistribute connected`: it turns the `dum` subnets into BGP routes first. Each leaked route keeps a pointer to its source VRF, and FRR shows that as `(vrf shared)` in the other table. Withdraw the route in the source and it disappears from the target. An `import vrf route-map` filters which routes cross.

<details class="deeper"><summary>Going deeper: FRR 10.4 constraint between import vrf and VPNv4</summary>

In FRR 10.4, a single VRF **cannot** run `import vrf` and `import vpn`/`export vpn` at the same time. Trying `import vrf shared` inside VRF `cust-a` returns `% error: Please unconfigure vpn to vrf commands before using import vrf commands`.

The reason is in how FRR builds it. `import vrf` reuses the same VRF-to-VPN leaking machinery as L3VPN, with RDs and RTs that FRR derives automatically. The FRR documentation says the two modes are not compatible for the VRFs involved, and the command-line interface (CLI) refuses the mix (the error above comes from `bgpd/bgp_vty.c`). That is why this lab creates two new local VRFs, `blue` and `shared`, on `pe1` to demonstrate `import vrf`. Shared-services leaking across several PEs uses asymmetric RTs in VPNv4 instead (`mpls-l3vpn-topologies-shared-services`).

</details>

## Part 1 — Local VRF route leaking with `import vrf`

Think of two offices on the same floor of one building (`pe1`). RT-based VPNv4 leaking is like mailing a letter through the central post office (`p1`), with an envelope and a tracking number. Local `import vrf` is like cutting a controlled doorway straight between the two rooms.

**Predict:** Each VRF sees only its own interfaces: `dum1` is in `blue`, `dum0` is in `shared`. So how can a route in `blue`'s table (201) deliver a ping to `172.16.100.1` on `dum0`? Without an MPLS label, what could that route point at?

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

Ask the kernel which way it would send that ping. `ip route get` does one lookup, the same one the packet gets:

```bash on:pe1
ip route get vrf blue 172.16.100.1
```

```text
172.16.100.1 dev shared table 201 src 172.16.10.1 uid 0
    cache
```

Read it left to right. The lookup happened in `table 201` (VRF `blue`). The answer is "out of device `shared`": the VRF device itself, not `dum0`.

#### How a packet crosses from `blue` to `shared` in Linux

A route can't point at an interface in another VRF directly, because each VRF only sees its own interfaces. Linux solves this by letting a route use **the other VRF's device** as its outgoing interface. That is what FRR installed: `172.16.100.0/24 dev shared` in table `201` (VRF `blue`). Step by step, for a ping from `172.16.10.1` to `172.16.100.1`:

1. The packet starts in `blue`, so the kernel looks up `172.16.100.1` in table `201`.
2. The match says "send it to device `shared`". Sending into a VRF device means "look the packet up again in *that* VRF's table".
3. Table `200` has `172.16.100.0/24` connected on `dum0`, so the packet is delivered.
4. The reply, from `172.16.100.1` to `172.16.10.1`, starts in `shared`. It needs the mirror route `172.16.10.0/24 dev blue` in table `200`. That is why the leak must go both ways. With only one direction, requests arrive and replies die on the unreachable default.

So the "doorway" is a second routing lookup, not a tunnel or a label. It costs nothing on the wire and is invisible outside `pe1`.

The kernel can do this because of how Linux builds a VRF. Each routing domain is a network device, "the layer3 equivalent of a vlan device" ([LWN, Proposal for VRF-lite](https://lwn.net/Articles/652949/)). The lesson's own inference: a route can already point at a device, so a route can point at a whole VRF.

The card below walks one request and its reply through both tables.

```show
title: "One ping, two lookups in each direction"
text: Simulated, after Task 1. All of it happens inside pe1; the two VRFs are drawn as separate boxes.
simplifies: The two VRF tables and the two dummy interfaces are drawn as nodes; inside pe1 nothing crosses a wire, and the kernel's local delivery is folded into one hop.
stage:
  nodes:
    dum1: {at: [60, 130], kind: host, label: "dum1 172.16.10.1"}
    blue: {at: [330, 30], kind: router, label: "VRF blue · table 201"}
    shared: {at: [330, 230], kind: router, label: "VRF shared · table 200"}
    dum0: {at: [600, 130], kind: host, label: "dum0 172.16.100.1"}
  links: [dum1-blue, blue-shared, shared-dum0]
tables:
  "table 201 (blue)":
    columns: [prefix, route]
    rows:
      - [172.16.10.0/24, dev dum1]
      - [172.16.100.0/24, dev shared (leaked)]
      - [default, unreachable]
  "table 200 (shared)":
    columns: [prefix, route]
    rows:
      - [172.16.100.0/24, dev dum0]
      - [172.16.10.0/24, dev blue (leaked)]
      - [default, unreachable]
simulate:
  - caption: "The echo request starts in VRF blue. Table 201's best match for 172.16.100.1 is the leaked route, whose egress interface is the VRF device `shared`."
    send:
      - {path: [dum1, blue], label: "echo request", color: "#e8590c", pdu: {proto: ICMP echo request, Source IP: 172.16.10.1, Destination IP: 172.16.100.1, lookup: table 201}, tag: [lookup]}
  - caption: "Sent into device `shared`, the packet is looked up again, now in table 200. 172.16.100.1 is pe1's own address on dum0, so it is delivered."
    send:
      - {path: [blue, shared, dum0], label: "echo request", color: "#e8590c", pdu: {proto: ICMP echo request, Source IP: 172.16.10.1, Destination IP: 172.16.100.1, lookup: table 200}, new: [lookup], tag: [lookup]}
  - caption: "The reply starts in VRF shared. Table 200 needs a route back to 172.16.10.1: the mirror leak `172.16.10.0/24 dev blue` hands it to blue, where dum1 owns the address."
    send:
      - {path: [dum0, shared, blue, dum1], label: "echo reply", color: "#c2255c", pdu: {proto: ICMP echo reply, Source IP: 172.16.100.1, Destination IP: 172.16.10.1, lookup: "table 200, then 201"}, tag: [lookup]}
  - caption: "Remove `import vrf blue` from VRF shared and the mirror route is gone. The request still arrives, but the reply's only match in table 200 is the unreachable default, so it dies there."
    tables: {"table 200 (shared)": {del: [172.16.10.0/24]}}
    send:
      - {path: [dum0, shared, blue], label: "echo reply", color: "#c92a2a", drop: "unreachable default", pdu: {proto: ICMP echo reply, Source IP: 172.16.100.1, Destination IP: 172.16.10.1, lookup: table 200}, tag: [lookup]}
```

FRR builds this through its VPN machinery, even though no VPN peer is involved. The FRR manual calls `import vrf` a "shortcut syntax". It leaks routes through a BGP table, the VPN Routing Information Base (RIB): "using the VPN RIB as intermediary", with the RD and RT derived automatically. You can see the intermediary in the lab:

```on:pe1
show bgp vrf blue ipv4 unicast 172.16.100.0/24
show bgp ipv4 vpn
```

```text
BGP routing table entry for 172.16.100.0/24, version 1
Paths: (1 available, best #1, vrf blue)
  Not advertised to any peer
  Imported from 10.255.0.1:3:172.16.100.0/24
  Local
    0.0.0.0 from 0.0.0.0 (10.255.0.1) vrf shared(3) announce-nh-self
      Origin incomplete, metric 0, weight 32768, valid, sourced, local, best (First path received)
...
Route Distinguisher: 10.255.0.1:3
 *>  172.16.100.0/24  0.0.0.0@3<               0         32768 ?
    UN=0.0.0.0 EC{10.255.0.1:3} label=VRF2VRF type=bgp, subtype=5
Route Distinguisher: 10.255.0.1:4
 *>  172.16.10.0/24   0.0.0.0@5<               0         32768 ?
```

- **`Imported from 10.255.0.1:3:172.16.100.0/24`**: the route came into `blue` from a VPN route with RD `10.255.0.1:3`, pe1's router ID plus a number FRR picked. Nobody configured that RD.
- **`vrf shared(3)`** and **`0.0.0.0@3<`**: the next hop lives in VRF id 3 (`shared`); the table's legend reads `@NNN` as "nexthop's vrf id" and `<` as "announce-nh-self".
- **`EC{10.255.0.1:3}`**: the auto-derived Route Target, and **`label=VRF2VRF`**: no MPLS label, because the route never leaves the router.
- The numbers after the colon, and the VRF ids, belong to this run of the lab: your RDs and VRF ids may differ (another run showed `vrf shared(5)` and `0.0.0.0@5<`).

This is why the FRR 10.4 fold under Concepts holds. `import vrf` and explicit `import vpn`/`export vpn` share the same VPN table, and the command-line interface (CLI) refuses to mix them in one VRF.

**What if: leak one direction only.** Take the leak out of VRF `shared` and ping again:

```on:pe1
configure terminal
router bgp 65000 vrf shared
 address-family ipv4 unicast
  no import vrf blue
end
```

```bash on:pe1
ip vrf exec blue ping -c2 -W1 -I 172.16.10.1 172.16.100.1
ip route get vrf shared 172.16.10.1
```

```text
2 packets transmitted, 0 received, 100% packet loss, time 1060ms

RTNETLINK answers: Host is unreachable
```

`blue` still has its route to `172.16.100.0/24`, so the requests are delivered. The replies are not. Table 200 has nothing for `172.16.10.1` except the `unreachable default` route. Every VRF in this lab gets that catch-all. The Linux VRF documentation ("Setup") recommends it as the VRF's default route, with a metric so high that any routing-protocol route overrides it. With nothing better in table 200, the reply is refused. Put the leak back before you go on, or the Task 1 checks fail:

```on:pe1
configure terminal
router bgp 65000 vrf shared
 address-family ipv4 unicast
  import vrf blue
end
```

### What happened

FRR's `import vrf` copied BGP routes between `pe1`'s local VRF RIBs. It passed them through its own VPN table, with an RD and RT it derived itself, and programmed cross-VRF kernel routes (`dev shared` / `dev blue`). None of that RD, RT or VPN route was advertised to any peer (`Not advertised to any peer`).

No label forwards the packet: each packet simply gets a second lookup in the other VRF's table. `ip vrf exec blue ping -I 172.16.10.1 172.16.100.1` succeeded with `0% packet loss`, because both VRFs had leaked routes for each other's subnet.

> **Think about it:** Local `import vrf` only works on one router (`pe1`). If a second branch of `blue` sits behind `pe2`, why do you need RT-based VPNv4 leaking (`mpls-l3vpn-topologies-shared-services`) instead?

```quiz
question: "What does local `import vrf` on pe1 need?"
choices:
  - text: "A Route Distinguisher and Route Targets"
    why: "You configure neither. FRR derives an RD and RT internally for its own VPN table, and they never leave pe1."
  - text: "Nothing beyond BGP on the one router: no RD, RT or MPLS label for you to configure"
    correct: true
    why: "It is a local copy between VRFs on pe1; RT-based leaking is what you need across PEs."
  - text: "An LDP session between the VRFs"
    why: "LDP runs in the global table only; VRFs on one router don't need labels to reach each other."
```

```quiz
question: "`ip route get vrf blue 172.16.100.1` answers `dev shared table 201`. What does pe1 do with the packet next?"
choices:
  - text: "Looks it up again in table 200, VRF shared's table, and finds 172.16.100.1 on dum0"
    correct: true
    why: "Sending a packet into a VRF device starts a second lookup in that VRF's table; that is the whole doorway."
  - text: "Pushes an MPLS label and sends it to p1"
    why: "No label is involved: the leaked route's next hop is the local VRF device, and FRR marks it VRF2VRF."
  - text: "Drops it, because a route can't leave its own VRF"
    why: "A route can't name another VRF's ordinary interface, but it can name the other VRF's device, which is exactly what import vrf installs."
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

## Summary

- Full isolation is rarely what a business wants. The VPN architecture allows a site to be in several VPNs at once, as long as addresses that need to talk don't overlap.
- Local leaking copies routes between two VRFs on one router. It needs no Route Distinguisher, Route Target or label that you configure.
- RT-based leaking works across the whole backbone, and also inside one router.
- Only BGP best paths are leaked, so each VRF must first redistribute its connected subnets into BGP.
- On Linux, a leaked route points at the other VRF's device. The packet then gets a second lookup in that VRF's table.
- A ping needs routes leaked in both directions. With one direction only, requests arrive and replies die on the unreachable default.
- You created two VRFs on one PE, leaked routes both ways and pinged between them, with no label or cable involved.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Intranet and extranet | A VPN within one company, and one that spans several companies | Why open a door in a wall you just built? |
| Local import | Copying another local VRF's BGP best paths into this VRF, named by its source | Local import vrf vs RT-based VPNv4 leaking |
| RT-based leaking | Copying routes between VRFs by Route Target, on one PE or many | Local import vrf vs RT-based VPNv4 leaking |
| Leaked route | A copied route that keeps a pointer to its source VRF and disappears with the original | What FRR copies, and when |
| Import route map | A filter that decides which routes cross | What FRR copies, and when |
| VRF device as outgoing interface | A route's target that means: look the packet up again in that VRF's table | How a packet crosses from blue to shared in Linux |
| VPN table as intermediary | The BGP table that local leaking passes through, with a derived RD and RT | How a packet crosses from blue to shared in Linux |
| One-way leak | Routes copied in one direction only, so replies have no way back | How a packet crosses from blue to shared in Linux |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-vrf-leaking
```

## Security lens

- An unfiltered `import vrf <name>` imports **every** route from the source VRF. That includes management subnets, or other tenants' leaked routes if present. One line can collapse VRF isolation.
- Local VRF leaking needs no RTs you configure and no MPLS labels. So an audit that only checks the configured RTs will miss local cross-VRF leaks on a PE. (The derived RDs do show in `show bgp ipv4 vpn`, as you saw.)
- Notice it: `show ip route vrf blue` flags cross-VRF routes with `(vrf shared)`, and `show running-config bgpd` lists every `import vrf` statement.
- Stop it: always pair `import vrf` with an explicit `import vrf route-map <map>` matching an approved prefix-list, and enforce stateful firewalling when bridging untrusted VRFs to shared services.

## Further consideration

1. **One-way leaking and return paths:** The What-if showed a one-way leak breaks a ping. Is a one-way leak ever useful on purpose, for example with a firewall or a Network Address Translation (NAT) device between the VRFs? What would the return traffic need?
2. **Overlapping prefixes in `import vrf`:** Just like RT-based shared VRFs, what happens if two local VRFs (`blue` and `red`) both contain `192.168.1.0/24` and `shared` runs `import vrf blue` and `import vrf red`?

## Reference

- [FRR 10.4 BGP VRF route leaking documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-vrf-route-leaking): `import vrf` ("shortcut syntax", "using the VPN RIB as intermediary", RD and RT auto-derived; not compatible with explicit `import vpn`/`export vpn`) and `import vrf route-map`
- [Linux kernel VRF documentation](https://docs.kernel.org/networking/vrf.html): VRF devices, the `l3mdev` rule at preference 1000, the `unreachable default metric 4278198272` route ("Setup"), `ip route get vrf`
- [RFC 4364 §4.3.6](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.6): route distribution among VRFs in a single PE; [§1.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.1) and [§1.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.3): intranets, extranets and overlapping addresses
- [LWN, Proposal for VRF-lite - v3](https://lwn.net/Articles/652949/): David Ahern, Cumulus Networks, July 2015: the VRF as a network device
- [FRR source, bgpd/bgp_vty.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): the "Please unconfigure vpn to vrf commands" error
