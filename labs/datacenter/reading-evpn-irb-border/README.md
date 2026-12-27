# EVPN routing, symmetric IRB and border leaves

Virtual Extensible LAN (VXLAN) can stretch one Layer 2 (L2) subnet across racks, so servers in the same subnet can talk. But a real tenant runs many subnets. Its web servers sit in `192.168.10.0/24`, its databases in `192.168.20.0/24`, and some services it needs live outside the data center. Something has to route between them.

This lesson covers four ideas, one per section:

- **Distributed anycast gateways:** every leaf is the local first-hop router for its servers.
- **Symmetric Integrated Routing and Bridging (IRB):** leaves route between subnets without stretching every Virtual LAN (VLAN) to every leaf.
- **Route Type 5:** how leaves tell each other about whole Internet Protocol (IP) subnets.
- **The border leaf:** how tenant traffic leaves the fabric for the outside world.

## Distributed anycast gateways

**The problem.** In older data centers, VLANs stretched up to one central pair of routers running Virtual Router Redundancy Protocol (VRRP). Picture a web server and a database in the same rack but in different subnets. Every packet between them had to climb up to the central router and come straight back down. This wasteful detour is called **tromboning**.

That detour is the problem the EVPN routing standard opens with. EVPN's first specification, RFC 7432 (February 2015), handled bridging inside one subnet. Between subnets, traffic typically went to a centralized gateway. RFC 9135 (October 2021), by authors from Cisco, Juniper and Nokia, says in its §1 that sending two servers on the same leaf through a central gateway and back is "very inefficient and sometimes impractical" in large multi-tenant data centers. **Its decision was to put routing on every leaf, packet by packet, and keep bridging for traffic inside a subnet.**

**The fix.** An Ethernet Virtual Private Network (EVPN) fabric puts the gateway on every leaf instead. This is a **distributed anycast gateway** (Request for Comments (RFC) 9135 §4.1). "Anycast" means many devices share one address. Here every leaf owns the gateway address, and each server uses the copy on its own leaf.

Every leaf that hosts subnet `192.168.10.0/24` gets an **IRB interface** with:

- the **same gateway IP address**, `192.168.10.1/24`, and
- the **same virtual Media Access Control (MAC) address**, for example `00:00:5e:00:01:01`. That value borrows the VRRP virtual MAC format from RFC 9568.

An IRB interface has two sides:

- Its **Layer 2 side** plugs into the subnet's **MAC Virtual Routing and Forwarding (MAC-VRF)** bridge domain (`vlan10`).
- Its **Layer 3 (L3) side** plugs into the tenant's private **IP Virtual Routing and Forwarding (IP-VRF)** routing table (`tenant-a`).

Both sides must be attached before the gateway comes up and answers Address Resolution Protocol (ARP) requests.

The gateway lives inside a tenant IP-VRF, never in the `default` underlay table. That keeps customer traffic apart from the fabric loopbacks (`10.255.0.x`). It also lets two different tenants both use `192.168.10.0/24` on the same leaf without colliding.

Because every leaf shares the same gateway IP and virtual MAC, a server is always routed by the leaf it plugs into. If a virtual machine (VM) live-migrates from `leaf1` to `leaf2`, its cached ARP entry for `192.168.10.1` is still right on the new leaf.

One catch: leaves must not mistake the shared gateway MAC for a duplicate host MAC. RFC 9135 §4.1 recommends the shared-MAC option partly because it needs no **Default Gateway Extended Community** (RFC 7432 §7.8). That community is for the other option, where each leaf keeps its own gateway MAC. Some implementations simply don't advertise the anycast MAC as a host route at all.

```show
title: Tromboning versus a gateway on every leaf
text: A web server and a database in different subnets, both in leaf1's rack.
simplifies: The central router stands for a VRRP pair; ARP is skipped and both servers already know their gateway MAC.
stage:
  nodes:
    agg: {at: [500, 40], label: central router}
    leaf1: [250, 200]
    leaf2: [750, 200]
    web: {at: [150, 360], kind: host, label: 192.168.10.10}
    db: {at: [350, 360], kind: host, label: 192.168.20.10}
  links: [agg-leaf1, agg-leaf2, web-leaf1, db-leaf1]
simulate:
  - caption: The old way. Only the central router has the gateway, so the packet climbs up and comes straight back down to the same rack, tromboning.
    send: [{path: [web, leaf1, agg, leaf1, db], label: "web → db via center", color: "#c92a2a"}]
    ports: {agg:leaf1: {text: busy both ways, tone: bad}}
  - caption: With a distributed anycast gateway, leaf1 owns 192.168.10.1 and 192.168.20.1 with the shared virtual MAC 00:00:5e:00:01:01, and routes the packet itself in ip-vrf tenant-a.
    ports: {agg:leaf1: null, leaf1:web: {text: "gw .10.1", tone: ok}, leaf1:db: {text: "gw .20.1", tone: ok}}
    send: [{path: [web, leaf1, db], label: "routed on leaf1", color: "#e8590c"}]
  - caption: leaf2 has the very same gateway address and MAC, so a virtual machine that moves there keeps a valid ARP entry for its gateway.
    ports: {leaf2:agg: {text: "gw .10.1 too", tone: ok}}
```

```quiz
question: "A virtual machine (VM) live-migrates from leaf1 to leaf2. Why can it keep sending to its gateway at once, without a new ARP?"
choices:
  - text: "leaf2 has the same gateway IP 192.168.10.1 and the same virtual MAC, so the cached ARP entry is still right"
    correct: true
    why: "An anycast gateway is identical on every leaf, so the VM's first hop is simply its new leaf."
  - text: "leaf1 forwards the VM's gateway traffic to leaf2 over VXLAN"
    why: "That would be tromboning across the fabric; with anycast gateways each leaf routes for its own servers."
  - text: "The VM sends a gratuitous ARP that updates every leaf"
    why: "A gratuitous ARP helps others find the VM; its own gateway entry needs no update, because nothing changed."
```

```quiz
question: "An IRB interface is in mac-vrf vlan10 but has not been bound to ip-vrf tenant-a. What does a server in vlan10 see?"
choices:
  - text: "It can't ping its gateway 192.168.10.1, because the gateway isn't up"
    correct: true
    why: "Both sides of the IRB must be attached before the gateway comes up and answers ARP."
  - text: "Its gateway works, but traffic is routed in the default underlay table"
    why: "The gateway never comes up without its IP-VRF; and tenant traffic must not enter the underlay table."
  - text: "Everything works; the IP-VRF is only needed for Type 5 routes"
    why: "The IP-VRF is where the routing happens; without it, there is no gateway at all."
```

<details class="deeper"><summary>Going deeper: how a leaf answers for a gateway address every leaf owns</summary>

The trick works because the gateway's MAC and IP never need to be unique *between* leaves: no frame addressed to the gateway MAC ever leaves a rack. A host's frame to `00:00:5e:00:01:01` is consumed by its own leaf's IRB and routed there. Three things must hold for that:

- **No leaf may learn the gateway MAC as a remote host.** If `leaf2` advertised the anycast MAC in a Type 2 route as a normal host, `leaf1` would see the same MAC behind two VXLAN Tunnel Endpoints (VTEPs) and its MAC mobility logic would see endless moves. So gateway MACs are either not advertised, or advertised as static (the sticky bit in MAC Mobility, RFC 7432 §15.2), which other leaves never treat as a move. The Default Gateway community marks gateway MACs in the other design, where each leaf has its own.
- **ARP for the gateway is answered locally.** The leaf replies to ARP requests for `192.168.10.1` on its access ports and does not flood them into VXLAN, so every host hears exactly one answer, from its own leaf.
- **Gratuitous ARP from the gateway stays local.** A leaf may send gratuitous ARPs so hosts refresh the gateway's MAC; those too are kept off the tunnels.

The alternative, used by some designs, is to give each leaf's IRB its own MAC and IP and run a first-hop redundancy protocol such as VRRP. Anycast is simpler for a moving virtual machine: nothing in its ARP cache ever becomes wrong.

</details>

## Asymmetric vs symmetric IRB

Suppose `h1` (`192.168.10.10` in `vlan10` on `leaf1`) sends a packet to `h2` (`192.168.20.20` in `vlan20` on `leaf2`). The two hosts are in different subnets on different leaves. RFC 9135 §4 defines two ways an EVPN fabric can route between them, and §5 and §6 give the procedures for each. The difference is which leaf does the routing.

### Asymmetric IRB (route-bridge)

In **asymmetric IRB**, the ingress leaf (`leaf1`, where the packet enters the fabric) does all the routing. It routes the packet from `vlan10` into `vlan20` itself and resolves `h2`'s MAC address. Then it bridges the packet across the **Layer 2 VXLAN Network Identifier (VNI) `10020`**, the tunnel ID of `vlan20`, to `leaf2`. `leaf2` only does a Layer 2 lookup.

The catch is scale. `leaf1` must carry `vlan20` and hold every MAC and ARP entry in it, even though no `vlan20` server is plugged into `leaf1`. Picture a fabric with 2,000 VLANs across 100 leaves: every leaf's MAC and ARP tables fill up with entries for subnets it does not even host.

```show
title: Asymmetric IRB, route at the ingress and bridge across
text: h1 (192.168.10.10, vlan10 on leaf1) sends to h2 (192.168.20.20, vlan20 on leaf2).
simplifies: One packet; leaf1 is assumed to have h2's MAC already in its vlan20 table.
stage:
  nodes:
    spine1: [500, 40]
    leaf1: {at: [250, 200], label: "VTEP .11"}
    leaf2: {at: [750, 200], label: "VTEP .12"}
    h1: {at: [250, 360], kind: host, label: 192.168.10.10}
    h2: {at: [750, 360], kind: host, label: 192.168.20.20}
  links: [leaf1-spine1, leaf2-spine1, h1-leaf1, h2-leaf2]
tables:
  "leaf1 must hold":
    columns: [table, why]
    rows:
      - [vlan10, h1 is local]
simulate:
  - caption: h1 sends the packet to its gateway MAC. leaf1 routes it from vlan10 into vlan20 itself.
    send: [{from: h1, to: leaf1, label: "dst 192.168.20.20", color: "#e8590c"}]
  - caption: To finish the job leaf1 needs h2's MAC, so it must carry vlan20 and its MAC and ARP entries even though no vlan20 server is plugged into leaf1.
    tables: {"leaf1 must hold": {set: [[vlan20, "to bridge to h2"]]}}
  - caption: leaf1 bridges the routed frame across L2 VNI 10020 with h2's MAC as the inner destination. leaf2 only does a Layer 2 lookup.
    send: [{path: [leaf1, spine1, leaf2, h2], label: "VNI 10020 · dst MAC h2", color: "#1c7ed6"}]
```

### Symmetric IRB (route-route)

In **symmetric IRB**, **both** leaves route. The ingress leaf and the egress leaf (where the packet leaves the fabric) each do a Layer 3 lookup inside `ip-vrf tenant-a`. Between them runs one transit tunnel per tenant, the **L3 VNI** (here `50000`).

Because `leaf1` routes into a tunnel instead of into `vlan20`, it doesn't know `h2`'s MAC. It addresses the inner frame to `leaf2` itself, using `leaf2`'s **Router's MAC (RMAC)**. The next section explains where that MAC comes from.

```mermaid
flowchart LR
  H1["h1<br/>192.168.10.10"] --> L1["leaf1<br/>route in tenant-a"]
  L1 -->|"VXLAN L3 VNI 50000<br/>inner dst = leaf2 RMAC"| L2["leaf2<br/>route in tenant-a"]
  L2 --> H2["h2<br/>192.168.20.20"]
```

| Model | Ingress leaf | Egress leaf | Transit VNI | Must every leaf hold every tenant VLAN? |
|---|---|---|---|---|
| **Asymmetric IRB** | Bridge + Route | Bridge only | Destination L2 VNI (`10020`) | Yes |
| **Symmetric IRB** | Bridge + Route | Route + Bridge | Shared tenant L3 VNI (`50000`) | No (only local VLANs) |

With symmetric IRB, `leaf1` never needs `vlan20` and `leaf2` never needs `vlan10`. Each tenant needs only **one** L3 VNI across the whole fabric, however many subnets that tenant creates.

```show
title: Symmetric IRB, route, tunnel, route
text: The same packet with symmetric IRB and L3 VNI 50000.
simplifies: The Type 5 route and Router's MAC (RMAC) that leaf1 needs are assumed learned; the Time to Live (TTL) of the packet is shown on the labels.
stage:
  nodes:
    spine1: [500, 40]
    leaf1: {at: [250, 200], label: "VTEP .11"}
    leaf2: {at: [750, 200], label: "VTEP .12"}
    h1: {at: [250, 360], kind: host, label: 192.168.10.10}
    h2: {at: [750, 360], kind: host, label: 192.168.20.20}
  links: [leaf1-spine1, leaf2-spine1, h1-leaf1, h2-leaf2]
tables:
  "leaf1 must hold":
    columns: [table, why]
    rows:
      - [vlan10, h1 is local]
      - [ip-vrf tenant-a, "routes, one L3 VNI"]
simulate:
  - caption: h1 sends 192.168.10.10 to 192.168.20.20, TTL 64, destination MAC the anycast gateway 00:00:5e:00:01:01.
    send: [{from: h1, to: leaf1, label: "TTL 64 · dst gw MAC", color: "#e8590c"}]
  - caption: leaf1 routes in ip-vrf tenant-a, so the TTL drops to 63. The route points at leaf2 over L3 VNI 50000, so the inner frame gets leaf1's RMAC as source MAC and leaf2's RMAC as destination MAC.
    send: [{from: leaf1, to: spine1, label: "VNI 50000 · inner TTL 63", color: "#1c7ed6"}]
  - caption: spine1 routes on the outer header and decrements only the outer TTL. The inner packet is untouched.
    send: [{from: spine1, to: leaf2, label: "outer dst 10.255.0.12", color: "#1c7ed6"}]
  - caption: leaf2 sees its own RMAC, routes again in tenant-a, resolves h2's MAC on irb0.20 and delivers. leaf1 never needed vlan20.
    send: [{from: leaf2, to: h2, label: "dst MAC h2", color: "#e8590c"}]
```

<details class="deeper"><summary>Going deeper: how a leaf tells which kind of IRB a route asks for</summary>

The two models leave different fingerprints in the Type 2 route for a host (RFC 9135 §4.2):

| Field | Asymmetric IRB | Symmetric IRB |
|---|---|---|
| Label1 | L2 VNI (`10020`) | L2 VNI (`10020`) |
| Label2 | absent | L3 VNI (`50000`) |
| Route Targets | the MAC-VRF's RT | the MAC-VRF's RT **and** the IP-VRF's RT |
| Router's MAC community | absent | the advertising leaf's RMAC |

A receiving leaf with only the MAC-VRF imports the MAC for bridging. A leaf with the IP-VRF also imports the IP as a `/32` host route pointing at L3 VNI `50000` and the RMAC. That route sends traffic straight to the host's leaf.

Asymmetric IRB has one real advantage: the egress leaf only bridges, so there is no second lookup and no L3 VNI to configure. Its cost is state. Take a tenant with *S* subnets spread over *L* leaves. In asymmetric mode every leaf holds all *S* subnets and every host's ARP entry. In symmetric mode it holds only its own subnets, plus the host routes and prefixes it learns from Border Gateway Protocol (BGP) routes.

</details>

## The Router's MAC and inner packet fields

**The problem.** VXLAN always carries a whole Ethernet frame inside it (RFC 7348 §5), so the inner frame needs a destination MAC. When `leaf1` routes `h1`'s packet into L3 VNI `50000`, it can't use `h2`'s MAC. `leaf1` doesn't host `vlan20` and doesn't know `h2`'s MAC.

**The fix.** Each leaf advertises its own unique system MAC address in its EVPN routes, in the **Router's MAC Extended Community** (RFC 9135 §8.1). Other leaves put that MAC in the inner frame when they route to it. Trace the packet step by step:

1. `h1` sends an IP packet (`192.168.10.10 → 192.168.20.20`, Time to Live (TTL) `64`). Its Ethernet destination is the anycast gateway MAC (`00:00:5e:00:01:01`).
2. `leaf1` sees the anycast MAC and knows the packet is for it to route. It strips `h1`'s Ethernet header and lowers the inner IP TTL from `64` to `63`. Then it looks up `192.168.20.20` in `ip-vrf tenant-a`.
3. The route points to `leaf2` (`10.255.0.12`) over L3 VNI `50000`, with `leaf2`'s RMAC. `leaf1` builds an inner Ethernet frame with `src = leaf1 RMAC` and `dst = leaf2 RMAC`. It wraps that in VXLAN (`VNI 50000`, `outer src = 10.255.0.11`, `outer dst = 10.255.0.12`) and sends it to a spine.
4. The spine routes only on the outer IP header. It lowers the *outer* TTL and leaves the inner packet untouched.
5. `leaf2` removes the VXLAN wrapper of VNI `50000` and sees its own RMAC as the inner destination MAC. So it does a Layer 3 lookup in `ip-vrf tenant-a`, resolves `h2`'s MAC on `irb0.20`, and delivers the frame to `h2`. RFC 9135 §5.5 says the egress leaf lowers the inner TTL again (63 to 62). Not every implementation does, as the traceroute below shows.

The Router's MAC Extended Community (RFC 9135 §8.1) is 8 bytes: type `0x06` (EVPN), sub-type `0x03`, then the 6-byte MAC. Each leaf attaches it to the routes it advertises for its IP-VRF. The receiving leaf remembers it per remote VXLAN Tunnel Endpoint (VTEP), the address where a leaf's tunnels start and end: "to route to `10.255.0.12` in this tenant, address the inner frame to this MAC".

```figure
type: stack
title: Symmetric IRB packet from leaf1 to leaf2 (h1 to h2)
layers:
  - {name: Outer Ethernet, bytes: 14, note: "hop-by-hop framing", group: "VXLAN wrapper added by leaf1"}
  - {name: Outer IPv4, bytes: 20, note: "10.255.0.11 → 10.255.0.12", group: "VXLAN wrapper added by leaf1"}
  - {name: Outer UDP, bytes: 8, note: "destination port 4789", group: "VXLAN wrapper added by leaf1"}
  - {name: VXLAN, bytes: 8, note: "L3 VNI 50000", highlight: true, group: "VXLAN wrapper added by leaf1"}
  - {name: Inner Ethernet, bytes: 14, note: "leaf1 RMAC → leaf2 RMAC", highlight: true, group: "Routed packet from h1"}
  - {name: Inner IPv4, bytes: 20, note: "192.168.10.10 → 192.168.20.20, TTL 63", group: "Routed packet from h1"}
```

Because the spines never lower the inner IP TTL, `traceroute` from `h1` to `h2` never shows a spine. What it does show depends on the leaves. RFC 9135 §4 says the TTL "is decremented by both ingress and egress PEs (once by each)". Provider Edge (PE) is the RFC's word for a leaf.

| Leaf behavior | Example | `traceroute` from `h1` shows |
|---|---|---|
| Lowers the TTL at both leaves, as the RFC says | FRRouting (FRR) on Linux | `192.168.10.1` (ingress gateway), `192.168.20.1` (egress leaf), `h2` |
| Lowers it only at the ingress leaf | SR Linux | `192.168.10.1`, `h2`: the whole fabric looks like one router |

Either way the spines are invisible.

```quiz
question: "In symmetric IRB, what destination MAC does leaf1 put in the inner frame of h1's packet for h2?"
choices:
  - text: "leaf2's Router's MAC, learned from the RMAC extended community"
    correct: true
    why: "leaf1 doesn't host vlan20 or know h2's MAC; it addresses the inner frame to the router that will route it next, leaf2."
  - text: "h2's MAC"
    why: "That's asymmetric IRB, which needs leaf1 to carry vlan20 and learn h2's MAC."
  - text: "The anycast gateway MAC 00:00:5e:00:01:01"
    why: "Every leaf owns that MAC, so it can't name leaf2 in particular; it's only used between a server and its own leaf."
```

```quiz
question: "h1 runs traceroute to 192.168.20.20 across symmetric IRB. Which hops appear?"
choices:
  - text: "The gateway 192.168.10.1 and h2, but no spines"
    correct: true
    why: "The spines only touch the outer header and never decrement the inner TTL, so they're invisible to the tenant."
  - text: "leaf1, spine1, leaf2, then h2"
    why: "The spines forward the VXLAN packet by its outer header; the inner TTL that traceroute uses never reaches them."
  - text: "Only h2, because VXLAN hides all routers"
    why: "Both leaves route and decrement the inner TTL, so the ingress gateway does show up."
```

```quiz
question: "A tenant adds a 40th subnet behind leaf7. How many new L3 VNIs does symmetric IRB need for it?"
choices:
  - text: "None; the tenant's one L3 VNI 50000 carries routed traffic for every subnet"
    correct: true
    why: "The L3 VNI belongs to the IP-VRF, not to a subnet, so new subnets reuse it."
  - text: "One per subnet, so 40 in all"
    why: "L2 VNIs are per subnet; the routed L3 VNI is per tenant."
  - text: "One per leaf that has the subnet"
    why: "Every leaf in the tenant shares the same L3 VNI; leaves are told apart by VTEP address and RMAC."
```

## EVPN Route Type 5 (IP Prefix Route)

**The problem.** EVPN Route Type 2 advertises one host at a time: its MAC address, and optionally its `/32` host IP address. A leaf only sends one for a host it has heard from. That can't describe a whole subnet (`/24`), a summary, or an outside Wide Area Network (WAN) route such as `0.0.0.0/0`.

**The fix.** **RFC 9136** defines **EVPN Route Type 5 (IP Prefix Route)**, which carries a prefix between tenant IP-VRFs.

VXLAN fabrics use the **Interface-less IP-VRF-to-IP-VRF** model (RFC 9136 §4.4.1). In it, each leaf's IP-VRF sends a Type 5 route for every subnet on its `irb0` interfaces, and for any external route it learned. Each route carries:

- **Route Distinguisher (RD):** `<vtep-ip>:<l3-evi>` (for example, `10.255.0.12:500`).
- **IP Prefix Length and IP Prefix:** `192.168.20.0/24`.
- **Multiprotocol Label Switching (MPLS) Label field:** carries the 24-bit **L3 VNI `50000`** (RFC 9136 §4.4.1).
- **BGP Next Hop:** the advertising leaf's VTEP loopback (`10.255.0.12`).
- **Extended Communities:** the IP-VRF's **Route Target (RT)** (`target:65500:50000`), the **Router's MAC** of the advertising leaf, and the **BGP Encapsulation Extended Community** (Tunnel Type 8, VXLAN).

```figure
type: header
title: EVPN Route Type 5, IP Prefix, IPv4 variant, from leaf2
note: "Layout from RFC 9136 §3.1."
fields:
  - {name: Route Type, bits: 8, value: 5, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 34, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.12:500", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:00:00:00:00:00:00:00:00:00", about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: IP Prefix Length, bytes: 1, value: 24, about: "Prefix length in bits"}
  - {name: IP Prefix, bytes: 4, value: "192.168.20.0", highlight: true, about: "The IPv4 subnet being advertised"}
  - {name: Gateway IP Address, short: Gateway IP, bytes: 4, value: "0.0.0.0", about: "Overlay next hop; all zeros in the interface-less model"}
  - {name: MPLS Label, bytes: 3, value: 50000, highlight: true, about: "Carries the Layer 3 VNI of the IP-VRF"}
```

<details class="deeper"><summary>Going deeper: overlay indexes and the Type 5 route key</summary>

Two fields in the figure are zero in this fabric and worth knowing anyway: the Ethernet Segment Identifier (ESI) and the Gateway IP Address. They exist for prefixes that sit *behind* something, such as a firewall or a virtual appliance. There the route should resolve through that thing rather than straight to a VTEP.

RFC 9136 calls them **overlay indexes**. A Type 5 route with a Gateway IP says "send traffic for this prefix to whichever VTEP currently hosts this IP". When the appliance moves, only its Type 2 route changes, and every prefix behind it follows. In the interface-less model used here both are zero, and the route resolves through its BGP next hop and Router's MAC alone.

The route key is the RD, Ethernet Tag, prefix length and prefix. Two border leaves advertising `0.0.0.0/0` with different RDs are therefore two routes, and a compute leaf can use both as Equal-Cost Multi-Path (ECMP) next hops.

</details>

When `leaf1`'s `ip-vrf tenant-a` imports `target:65500:50000`, it installs `192.168.20.0/24` as a `bgp-evpn` route. The next hop is `10.255.0.12`, over VXLAN L3 VNI `50000`.

A subnet can also be stretched across several leaves. Then symmetric IRB uses both route types together:

- Type 2 `/32` host routes, carrying both the L2 VNI and the L3 VNI, send traffic straight to whichever leaf hosts that server now.
- The Type 5 `/24` route is the fallback for silent hosts, servers that haven't sent anything yet, so no leaf has a Type 2 route for them.

```show
title: Type 5 carries a whole subnet, then the leaves route to it
text: leaf2 serves 192.168.20.0/24 in ip-vrf tenant-a; leaf1 does not.
simplifies: One route through one spine; the route reflector passes it on unchanged.
stage:
  nodes:
    spine1: [500, 40]
    leaf1: {at: [250, 200], label: "VTEP .11"}
    leaf2: {at: [750, 200], label: "VTEP .12"}
    h1: {at: [250, 360], kind: host, label: 192.168.10.10}
    h2: {at: [750, 360], kind: host, label: 192.168.20.20}
  links: [leaf1-spine1, leaf2-spine1, h1-leaf1, h2-leaf2]
tables:
  "leaf1: ip-vrf tenant-a":
    columns: [prefix, next hop, VNI]
    rows:
      - [192.168.10.0/24, irb0.10, local]
simulate:
  - caption: leaf2 originates a Type 5 route for its irb0 subnet, RD 10.255.0.12:500, prefix 192.168.20.0/24, label L3 VNI 50000, next hop 10.255.0.12, RT target:65500:50000 and its RMAC.
    send: [{path: [leaf2, spine1, leaf1], label: "Type 5 · 192.168.20.0/24", color: "#1c7ed6"}]
  - caption: leaf1's tenant-a imports target:65500:50000 and installs the prefix as a bgp-evpn route.
    tables: {"leaf1: ip-vrf tenant-a": {set: [[192.168.20.0/24, "10.255.0.12", "50000"]]}}
  - caption: h1 sends to h2, a silent host leaf1 has never heard of. The /24 matches, and leaf1 routes it over L3 VNI 50000 to leaf2, which can ARP for h2 locally.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "dst 192.168.20.20", color: "#e8590c"}]
```

```quiz
question: "Why does a fabric need Type 5 routes when Type 2 routes can already carry host IPs?"
choices:
  - text: "Type 5 carries whole prefixes such as 192.168.20.0/24 or 0.0.0.0/0, including subnets with silent hosts and external routes"
    correct: true
    why: "Type 2 only covers hosts a leaf has actually learned; a prefix route reaches every address in the subnet."
  - text: "Type 2 routes can't carry an L3 VNI"
    why: "Type 2 can carry both an L2 and an L3 VNI; the gap is prefixes, not VNIs."
  - text: "Type 5 replaces Type 3 for flooding"
    why: "Type 3 still builds flood lists; Type 5 is purely for IP prefixes."
```

## Border leaves, VRF-lite, and default-route injection

**The problem.** Tenants need to reach the outside world, but the spines should stay simple. A spine holds only the underlay `/31` links and the leaf loopbacks. It has no VXLAN tunnels, no tenant IP-VRFs and no external WAN routes. Plugging the WAN routers into the spines would force every spine to carry every tenant's routes. Every flap of a WAN route would then hit the core of the fabric.

**The fix.** A dedicated **border leaf** (`border1`) connects to the spines just like any compute leaf. Like any leaf, it holds each tenant's IP-VRF (`tenant-a`, L3 VNI `50000`). On its outside, it hands plain IPv4 routing to an external WAN router (`wan1`), over one interface or subinterface per tenant. This design is called **VRF-lite**.

```mermaid
flowchart LR
  H1["h1<br/>192.168.10.10"] --> L1["leaf1<br/>ip-vrf tenant-a"]
  L1 -->|"EVPN Type 5<br/>L3 VNI 50000"| B1["border1<br/>ip-vrf tenant-a"]
  B1 -->|"VRF-lite eBGP<br/>10.0.100.0/31"| W1["wan1<br/>AS 65200"]
  W1 --> E1["ext1<br/>203.0.113.10"]
```

The border leaf runs two completely separate BGP instances:

1. **Fabric BGP (in `default`):** the `/31` external BGP (eBGP) underlay, plus internal BGP (iBGP) EVPN sessions between loopbacks to the spines.
2. **External eBGP (inside `ip-vrf tenant-a`):** plain IPv4 eBGP to `wan1`. `wan1` sees only standard IPv4 eBGP, so it never needs to speak VXLAN or EVPN.

`border1` learns an external prefix (`203.0.113.0/24`) from `wan1` inside `tenant-a`. It then **re-originates** it into the fabric: it sends it out again, as its own EVPN Route Type 5, carrying L3 VNI `50000` and `border1`'s VTEP loopback (`10.255.0.12`) as next hop. Compute leaves never need to know `wan1`'s IP address or Autonomous System Number (ASN).

**Just send a default.** The Internet, or a large enterprise network, carries hundreds of thousands of prefixes. Copying every one into every compute leaf wastes the leaf's Forwarding Information Base (FIB) memory, the table its hardware forwards from. Instead:

1. `wan1` sends a single **default route (`0.0.0.0/0`)** over eBGP.
2. `border1`'s inbound policy accepts `0.0.0.0/0`.
3. `border1` re-originates `0.0.0.0/0` as one EVPN Route Type 5 into `tenant-a`.

Why learn the default from `wan1` rather than configure a static default route on `border1`? Because a learned route follows the session. If the WAN link fails, `border1` withdraws `0.0.0.0/0` from EVPN at once, instead of blackholing tenant traffic. A static route would stay.

```show
title: The border leaf re-originates the outside world
text: wan1 speaks plain IPv4 eBGP in VRF tenant-a; the fabric speaks EVPN.
simplifies: One tenant and one spine; the fabric BGP and the VRF-lite session run in separate instances on border1.
stage:
  nodes:
    h1: {at: [60, 360], kind: host, label: 192.168.10.10}
    leaf1: [60, 180]
    spine1: [330, 40]
    border1: {at: [600, 180], label: "VTEP .12"}
    wan1: {at: [850, 180], label: AS65200}
    ext1: {at: [850, 360], kind: host, label: 203.0.113.10}
  links: [h1-leaf1, leaf1-spine1, border1-spine1, border1-wan1, wan1-ext1]
tables:
  "leaf1: ip-vrf tenant-a":
    columns: [prefix, next hop]
    rows:
      - [192.168.10.0/24, local]
simulate:
  - caption: wan1 originates a default route over VRF-lite eBGP inside tenant-a. border1's inbound policy accepts 0.0.0.0/0.
    send: [{from: wan1, to: border1, label: "eBGP · 0.0.0.0/0", color: "#1c7ed6"}]
  - caption: border1 re-originates it into the fabric as one EVPN Type 5 route, L3 VNI 50000, next hop its VTEP 10.255.0.12. leaf1 never learns wan1's address or ASN.
    send: [{path: [border1, spine1, leaf1], label: "Type 5 · 0.0.0.0/0", color: "#1c7ed6"}]
    tables: {"leaf1: ip-vrf tenant-a": {set: [[0.0.0.0/0, "border1 · VNI 50000"]]}}
  - caption: h1 sends to ext1, 203.0.113.10. leaf1 follows the default to border1, which routes it out its VRF-lite interface to wan1.
    send: [{path: [h1, leaf1, spine1, border1, wan1, ext1], label: "dst 203.0.113.10", color: "#e8590c"}]
  - caption: The WAN link fails. border1's eBGP session drops, the learned default is gone, and border1 withdraws its Type 5 route, so leaf1 stops sending traffic into a dead end. A static default would have stayed.
    links: {border1:wan1: down}
    send: [{path: [border1, spine1, leaf1], label: "WITHDRAW 0.0.0.0/0", color: "#c92a2a"}]
    tables: {"leaf1: ip-vrf tenant-a": {del: [0.0.0.0/0]}}
```

```quiz
question: "Why does border1 learn 0.0.0.0/0 from wan1 by eBGP instead of using a static default route?"
choices:
  - text: "If the WAN link fails, the learned route disappears and border1 withdraws it from the fabric"
    correct: true
    why: "A learned route follows the session, so the fabric stops sending traffic toward a dead exit; a static route would stay and blackhole it."
  - text: "Static routes can't be re-originated as Type 5"
    why: "They can be; the problem is that a static route doesn't notice when the WAN is down."
  - text: "eBGP gives the default route a shorter AS path"
    why: "There's only one way out here; the reason is failure handling, not path selection."
```

```quiz
question: "Why connect wan1 to a border leaf rather than directly to the spines?"
choices:
  - text: "So spines stay stateless, with no tenant VRFs or external tables"
    correct: true
    why: "The border leaf terminates tenant IP-VRFs like any leaf, keeping WAN routes and their churn off the spines."
  - text: "Because spines can't run eBGP"
    why: "Spines run eBGP in the underlay; the point is keeping tenant routing off them."
  - text: "Because wan1 must speak VXLAN to reach the fabric"
    why: "wan1 speaks plain IPv4 eBGP; the border leaf does the VXLAN and EVPN part."
```

<details class="deeper"><summary>Going deeper: border leaf design choices</summary>

- **Why not peer with the WAN in the default table?** Tenant routes and fabric loopbacks would share one table, and any route from outside could collide with or hijack an underlay address. VRF-lite keeps each tenant's external routes inside that tenant's IP-VRF.
- **Two border leaves, always.** Production fabrics use a pair, each with its own WAN session. Both originate `0.0.0.0/0` as Type 5, compute leaves install both as ECMP, and losing one border withdraws only its route.
- **AS_PATH through the fabric.** When a border leaf re-originates the WAN's routes as EVPN, implementations differ on whether the external AS_PATH is kept on the Type 5 route. Keeping it lets the loop check reject routes that leave through one border and return through another; dropping it can create a loop between two sites. Check what your platform does before connecting two fabrics through the same WAN.
- **Scale of VRF-lite.** Each tenant needs its own subinterface and BGP session on the border and the WAN router. At hundreds of tenants, operators move to an MPLS or EVPN handoff instead, where one session carries every tenant, separated by RDs and RTs.

</details>

## Seen in a running lab

In `dc-evpn-irb-route-type-5-forwarding`, `leaf2` advertises its subnet `192.168.20.0/24` as a
Route Type 5. `leaf1` receives it from both route reflectors; the one it uses (trimmed):

```text
A:leaf1# show network-instance default protocols bgp routes evpn route-type 5 detail
...
Route Distinguisher: 10.255.0.12:500
Tag-ID             : 0
ip-prefix-len      : 24
ip-prefix          : 192.168.20.0/24
neighbor           : 10.255.0.1
path-id            : 0
Gateway IP         : 0.0.0.0
Received paths     : 1
  Path 1: <Best,Valid,Used,>
    ESI               : 00:00:00:00:00:00:00:00:00:00
    Label             : 50000
...
    BGP next-hop      : 10.255.0.12
...
    Communities       : [target:65500:50000, mac-nh:1a:e5:03:ff:00:00, bgp-tunnel-encap:VXLAN]
    RR Attributes     : Originator-ID 10.255.0.12, Cluster-List is [10.255.0.1]
...
A:leaf2# info from state /platform chassis hw-mac-address
    hw-mac-address 1A:E5:03:FF:00:00
```

The prefix and its length are in the route itself. `Gateway IP 0.0.0.0` with an all-zero
Ethernet Segment Identifier (ESI) means "route straight to the next hop", the interface-less model. `Label 50000` is the L3 VNI.
`mac-nh` is SR Linux's name for the Router's MAC community, and its value is `leaf2`'s chassis
MAC. `target:65500:50000` imports the route into `tenant-a`, and `bgp-tunnel-encap:VXLAN` says
the tunnel type. In `tenant-a` the prefix becomes a `bgp-evpn` route to `10.255.0.12/32`
`(indirect/vxlan)`.

Then `h1` pings `h2`. `h1`'s gateway is the anycast address, and a capture on `spine1`'s link to
`leaf1` shows the routed packet:

```text
h1$ ip neigh
192.168.10.1 dev eth1 lladdr 00:00:5e:00:01:01 REACHABLE

$ labctl capture -c 1 dc-evpn-irb-route-type-5-forwarding spine1 e1-1 "udp port 4789"
...
22:34:57.550828 1a:98:02:ff:00:02 > 1a:9b:05:ff:00:01, ethertype IPv4 (0x0800), length 148: (tos 0x0, ttl 255, id 8, offset 0, flags [DF], proto UDP (17), length 134)
    10.255.0.11.49210 > 10.255.0.12.4789: VXLAN, flags [I] (0x08), vni 50000
1a:98:02:ff:00:00 > 1a:e5:03:ff:00:00, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 63, id 59110, offset 0, flags [DF], proto ICMP (1), length 84)
    192.168.10.10 > 192.168.20.20: ICMP echo request, id 5249, seq 1, length 64
```

This is the trace from this lesson, measured:

- `h1` resolved its gateway to the shared virtual MAC `00:00:5e:00:01:01`.
- On the wire the packet travels in VNI `50000`, not a VLAN's VNI.
- The inner frame runs from `leaf1`'s chassis MAC (`1a:98:02:ff:00:00`, which the same
  `hw-mac-address` command shows on `leaf1`) to `leaf2`'s Router's MAC from the route above.
- The inner TTL is `63`: `leaf1` has already routed it once.

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| Host cannot ping its local anycast gateway (`192.168.10.1`) | `irb0` subinterface is bound to `mac-vrf` only, missing from `ip-vrf` (or admin down) | `irb0` operational state and `ip-vrf` interface bindings |
| Local gateways work, but inter-subnet pings across leaves fail | Missing routed L3 VNI (`type routed`), L3 VNI mismatch, or IP-VRF Route Target mismatch | Routed `vxlan-interface` state, EVPN Route Type 5 table, and `ip-vrf` route table |
| Border leaf learns `0.0.0.0/0` from `wan1`, yet compute leaves do not | Border leaf inbound eBGP policy (RFC 8212) rejects `0.0.0.0/0` before it enters the IP-VRF | Border leaf `prefix-set` and IP-VRF BGP `received-routes` |
| External WAN router cannot reach fabric hosts even though `leaf1` has the external route | Border leaf `export-policy` toward `wan1` is missing the tenant subnet | Border leaf `sent-routes` to `wan1` and `wan1` BGP table |

## Check your understanding

1. Why must an `irb0` subinterface be bound to *both* a `mac-vrf` and an `ip-vrf` before a server can ping its default gateway?

   <details class="deeper"><summary>Answer</summary>

   The `mac-vrf` attaches the gateway to the Layer 2 broadcast domain, so ARP requests and frames from the host can reach it. The `ip-vrf` gives the gateway a Layer 3 IP stack and routing table. Without both bindings, the IRB answers no ARP and routes nothing. (SR Linux still shows it oper `up` with only the `mac-vrf`.)

   </details>

2. In symmetric IRB, `leaf1` hosts `vlan10` and `leaf2` hosts `vlan20`, both inside `ip-vrf tenant-a` (L3 VNI `50000`). What destination MAC address does `leaf1` put in the **inner** Ethernet header of a VXLAN packet routed from `h1` to `h2`?

   <details class="deeper"><summary>Answer</summary>

   `leaf2`'s **RMAC**, learned from the Router's MAC Extended Community on `leaf2`'s EVPN Route Type 5. `leaf1` does not know `h2`'s MAC. Seeing its own RMAC tells `leaf2` to do a Layer 3 lookup inside `ip-vrf tenant-a`.

   </details>

3. When `h1` runs `traceroute` to `h2` across a symmetric IRB fabric, why do `spine1` and `spine2` not appear as hops?

   <details class="deeper"><summary>Answer</summary>

   Spines route only on the outer IP header and lower only the outer TTL. They never touch the inner TTL, so `traceroute` sees only the leaves and the destination host. It shows the ingress gateway, then the egress leaf too where that leaf lowers the TTL (as RFC 9135 says and FRR does), then `h2`.

   </details>

4. Why is it safer for a border leaf to learn `0.0.0.0/0` dynamically via eBGP from `wan1` than to redistribute a local static default route into EVPN?

   <details class="deeper"><summary>Answer</summary>

   A learned `0.0.0.0/0` disappears by itself if the `border1–wan1` session fails. `border1` then withdraws its EVPN Route Type 5, so traffic can shift to a redundant border leaf instead of blackholing.

   </details>

## Where you'll see this

- `dc-evpn-irb-anycast-gateways`: building distributed anycast gateways `irb0.10` and `irb0.20`.
- `dc-evpn-irb-tenant-ip-vrf`: creating `ip-vrf tenant-a` and bringing local gateways up.
- `dc-evpn-irb-symmetric-irb-l3vni`: attaching routed `vxlan1.500` (L3 VNI `50000`) to `ip-vrf tenant-a`.
- `dc-evpn-irb-route-type-5-forwarding`: exchanging EVPN Route Type 5 prefixes and capturing L3 VNI `50000` with Router's MACs.
- `dc-border-leaf-vrf-lite-handoff`, `dc-border-leaf-external-ebgp-type-5`, `dc-border-leaf-default-route-injection`: terminating `tenant-a` on `border1`, peering over VRF-lite eBGP with `wan1`, and injecting `0.0.0.0/0`.
- `dc-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Sajassi et al., ["Integrated Routing and Bridging in Ethernet VPN (EVPN)"](https://www.rfc-editor.org/rfc/rfc9135), RFC 9135, October 2021, §1: the centralized gateway, backhauling and hairpinning called "very inefficient and sometimes impractical", routing moved onto the PEs; authors' affiliations (Distributed anycast gateways)
- Sajassi et al., ["BGP MPLS-Based Ethernet VPN"](https://www.rfc-editor.org/rfc/rfc7432), RFC 7432, February 2015: the first EVPN specification, its date (Distributed anycast gateways)
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): Virtual eXtensible Local Area Network (VXLAN), the inner Ethernet frame every VXLAN packet carries (The Router's MAC)
- [RFC 7432 §7.8](https://www.rfc-editor.org/rfc/rfc7432#section-7.8): BGP MPLS-Based Ethernet VPN, the Default Gateway Extended Community (Distributed anycast gateways)
- [RFC 7432 §15.2](https://www.rfc-editor.org/rfc/rfc7432#section-15.2): BGP MPLS-Based Ethernet VPN, sticky (static) MAC addresses (anycast gateway fold)
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212): Default External BGP (EBGP) Route Propagation Behavior without Policies (What goes wrong)
- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135#section-4): Integrated Routing and Bridging in EVPN, the asymmetric and symmetric models and the TTL decrement by both PEs
- [RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135#section-4.1): the distributed anycast gateway and the shared gateway MAC option
- [RFC 9135 §4.2](https://www.rfc-editor.org/rfc/rfc9135#section-4.2): how Type 2 routes differ between asymmetric and symmetric IRB (symmetric IRB fold)
- [RFC 9135 §5.5](https://www.rfc-editor.org/rfc/rfc9135#section-5.5): the egress leaf decrements the inner TTL again
- [RFC 9135 §8.1](https://www.rfc-editor.org/rfc/rfc9135#section-8.1): the Router's MAC Extended Community and its encoding
- [RFC 9136 §3.1](https://www.rfc-editor.org/rfc/rfc9136#section-3.1): IP Prefix Advertisement in EVPN, the Route Type 5 encoding (figure)
- [RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136#section-4.4.1): the interface-less IP-VRF-to-IP-VRF model and the L3 VNI in the label field
- [RFC 9568](https://www.rfc-editor.org/rfc/rfc9568): Virtual Router Redundancy Protocol (VRRP) Version 3, the virtual MAC format the anycast gateway MAC borrows
