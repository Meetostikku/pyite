# EVPN routing, symmetric IRB and border leaves

Stretching a Layer 2 (L2) subnet across racks with Virtual Extensible LAN (VXLAN) solves same-subnet communication, yet real tenants run dozens of subnets—web servers in `192.168.10.0/24`, databases in `192.168.20.0/24`, and external services beyond the data center. This lesson explains how every leaf acts as a local first-hop router using **distributed anycast gateways**, how **symmetric Integrated Routing and Bridging (IRB)** routes between subnets without stretching every Virtual LAN (VLAN) everywhere, how **Route Type 5** carries Internet Protocol (IP) prefixes, and how a **border leaf** hands tenant traffic off to the outside world.

## Distributed anycast gateways

In legacy data centers, VLANs stretched up to a central pair of aggregation routers running Virtual Router Redundancy Protocol (VRRP). Even when a web server and a database sat in the exact same rack, every packet between their subnets had to climb up to the central router and come right back down—a wasteful detour called **tromboning**.

An Ethernet Virtual Private Network (EVPN) fabric eliminates tromboning with a **distributed anycast gateway** (Request for Comments (RFC) 9135 §4). Every leaf that hosts subnet `192.168.10.0/24` configures an **Integrated Routing and Bridging (IRB)** interface with the **exact same gateway IP address** (`192.168.10.1/24`) and the **exact same virtual Media Access Control (MAC) address** (for example, `00:00:5e:00:01:01`, borrowed from the VRRP virtual MAC format in RFC 9568).

An IRB interface has two sides:

- Its **Layer 2 side** plugs into the subnet's **MAC Virtual Routing and Forwarding (MAC-VRF)** bridge domain (`vlan10`).
- Its **Layer 3 (L3) side** plugs into the tenant's private **IP Virtual Routing and Forwarding (IP-VRF)** routing table (`tenant-a`).

Both sides must be attached before the gateway comes up and answers Address Resolution Protocol (ARP) requests. Keeping the gateway inside a tenant IP-VRF (never the `default` underlay table) isolates customer traffic from fabric loopbacks (`10.255.0.x`) and allows two different tenants to reuse `192.168.10.0/24` on the exact same leaf without colliding.

Because every leaf shares the same gateway IP and virtual MAC, a server always routes at its directly attached leaf. If a virtual machine live-migrates from `leaf1` to `leaf2`, its cached ARP entry for `192.168.10.1` remains valid immediately. To prevent leaves from mistaking the shared gateway MAC for a duplicate host MAC, RFC 9135 §4 tags gateway announcements with the **Default Gateway Extended Community** (or suppresses advertising the anycast MAC as a normal host route).

## Asymmetric vs symmetric IRB

Suppose `h1` (`192.168.10.10` in `vlan10` on `leaf1`) sends a packet to `h2` (`192.168.20.20` in `vlan20` on `leaf2`). RFC 9135 §5 defines two ways an EVPN fabric can route between them.

### Asymmetric IRB (route-bridge)

In **asymmetric IRB**, the ingress leaf (`leaf1`) does all the routing: it routes the packet from `vlan10` into `vlan20` locally, resolves `h2`'s MAC address, and bridges the packet across **Layer 2 VXLAN Network Identifier (VNI) `10020`** to `leaf2`, which only performs a Layer 2 lookup.

The catch is scale: `leaf1` must configure `vlan20` (and hold every MAC and ARP entry in `vlan20`) even though zero `vlan20` servers are plugged into `leaf1`. In a fabric with 2,000 VLANs across 100 leaves, every leaf's MAC and ARP tables fill up with entries for subnets it does not even host.

### Symmetric IRB (route-route)

In **symmetric IRB**, **both** the ingress leaf and the egress leaf perform a Layer 3 lookup inside `ip-vrf tenant-a`, connected by a single per-tenant transit tunnel called the **Layer 3 VXLAN Network Identifier (L3 VNI)** (here `50000`):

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

With symmetric IRB, `leaf1` never needs `vlan20` and `leaf2` never needs `vlan10`. Each tenant needs only **one** L3 VNI across the entire fabric regardless of how many subnets that tenant creates.

## The Router's MAC and inner packet fields

VXLAN always carries an inner Ethernet frame (RFC 7348 §5). When `leaf1` routes `h1`'s packet into L3 VNI `50000`, `leaf1` cannot put `h2`'s MAC address in the inner destination MAC field because `leaf1` does not even host `vlan20` or know `h2`'s MAC.

Instead, each leaf advertises its own unique system MAC address inside its EVPN routes using the **Router's MAC (RMAC) Extended Community** (RFC 9135 §8.1). Trace the packet step by step:

1. `h1` sends an IP packet (`192.168.10.10 → 192.168.20.20`, TTL `64`) with Ethernet destination set to the anycast gateway MAC (`00:00:5e:00:01:01`).
2. `leaf1` matches the anycast MAC, strips `h1`'s Ethernet header, decrements the inner IP Time to Live (TTL) from `64` to `63`, and looks up `192.168.20.20` in `ip-vrf tenant-a`.
3. The route points to `leaf2` (`10.255.0.12`) via L3 VNI `50000` with `leaf2`'s RMAC. `leaf1` builds an inner Ethernet frame with `src = leaf1 RMAC` and `dst = leaf2 RMAC`, wraps it in VXLAN (`VNI 50000`, `outer src = 10.255.0.11`, `outer dst = 10.255.0.12`), and forwards it to a spine.
4. The spine routes only on the outer IP header, decrementing the *outer* TTL while leaving the inner packet untouched.
5. `leaf2` decapsulates VNI `50000`, sees its own RMAC as the inner destination MAC, performs a Layer 3 lookup in `ip-vrf tenant-a`, resolves `h2`'s MAC on `irb0.20`, and delivers the frame to `h2`.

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

Because the spines never decrement the inner IP TTL, `traceroute` from `h1` to `h2` hides the spines completely and shows only the ingress gateway (`192.168.10.1`) and `h2` (`192.168.20.20`)—making the entire symmetric IRB fabric look like a single distributed Layer 3 router.

## EVPN Route Type 5 (IP Prefix Route)

EVPN Route Type 2 advertises individual host MAC addresses (and optionally `/32` host IP addresses). To exchange whole subnets (`/24`), summaries, or external Wide Area Network (WAN) routes—including `0.0.0.0/0`—between tenant IP-VRFs, **RFC 9136** defines **EVPN Route Type 5 (IP Prefix Route)**.

Under the RFC 9136 §4.4.1 **Interface-less IP-VRF-to-IP-VRF** model used in VXLAN fabrics, each leaf's IP-VRF originates a Type 5 route for every connected `irb0` subnet (and any learned external route) carrying:

- **Route Distinguisher (RD):** `<vtep-ip>:<l3-evi>` (for example, `10.255.0.12:500`).
- **IP Prefix Length and IP Prefix:** `192.168.20.0/24`.
- **Multiprotocol Label Switching (MPLS) Label field:** carries the 24-bit **L3 VNI `50000`** (RFC 9136 §4.4.1).
- **Border Gateway Protocol (BGP) Next Hop:** the advertising leaf's VXLAN Tunnel Endpoint (VTEP) loopback (`10.255.0.12`).
- **Extended Communities:** the IP-VRF's **Route Target (RT)** (`target:65500:50000`), the **Router's MAC** of the advertising leaf, and the **BGP Encapsulation Extended Community** (Tunnel Type 8, VXLAN).

```figure
type: header
title: EVPN Route Type 5, IP Prefix (RFC 9136 §3.1), IPv4 variant, from leaf2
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

When `leaf1`'s `ip-vrf tenant-a` imports `target:65500:50000`, it installs `192.168.20.0/24` as a `bgp-evpn` route with next hop `10.255.0.12` over VXLAN L3 VNI `50000`. Note that if a subnet *is* stretched across multiple leaves, symmetric IRB pairs Type 5 `/24` routes (as a fallback for silent hosts) with Type 2 `/32` host routes (carrying both L2 VNI and L3 VNI) so traffic goes directly to whichever leaf currently hosts a specific server.

## Border leaves, VRF-lite, and default-route injection

Spines remain stateless: they hold only underlay `/31` links and leaf loopbacks, with no VXLAN tunnels, no tenant IP-VRFs, and no external WAN routing tables. Connecting external routers directly to spines would force every spine to carry every tenant's routing table and widen the blast radius of WAN route churn.

Instead, a dedicated **border leaf** (`border1`) connects to the spines just like any compute leaf, terminates each tenant's IP-VRF (`tenant-a`, L3 VNI `50000`), and hands off plain IPv4 routing to an external WAN router (`wan1`) over a dedicated interface or subinterface—a design called **VRF-lite**.

```mermaid
flowchart LR
  H1["h1<br/>192.168.10.10"] --> L1["leaf1<br/>ip-vrf tenant-a"]
  L1 -->|"EVPN Type 5<br/>L3 VNI 50000"| B1["border1<br/>ip-vrf tenant-a"]
  B1 -->|"VRF-lite eBGP<br/>10.0.100.0/31"| W1["wan1<br/>AS 65200"]
  W1 --> E1["ext1<br/>203.0.113.10"]
```

The border leaf runs two completely separate Border Gateway Protocol (BGP) instances:

1. **Fabric BGP (in `default`):** `/31` eBGP underlay plus loopback iBGP EVPN to the spines.
2. **External eBGP (inside `ip-vrf tenant-a`):** plain IPv4 eBGP to `wan1`. Because `wan1` sees only standard IPv4 eBGP, `wan1` never needs to speak VXLAN or EVPN.

When `border1` learns an external prefix (`203.0.113.0/24`) from `wan1` inside `tenant-a`, `border1` automatically **re-originates** it into the fabric as an EVPN Route Type 5 carrying L3 VNI `50000` and `border1`'s VTEP loopback (`10.255.0.12`) as next hop. Compute leaves never need to know `wan1`'s IP address or Autonomous System Number (ASN).

For Internet or large enterprise networks carrying hundreds of thousands of prefixes, flooding every external route into every compute leaf wastes switch Forwarding Information Base (FIB) memory. Instead, `wan1` dynamically originates a single **default route (`0.0.0.0/0`)** over eBGP, `border1`'s inbound policy accepts `0.0.0.0/0`, and `border1` re-originates `0.0.0.0/0` as one EVPN Route Type 5 into `tenant-a`. Learning `0.0.0.0/0` dynamically (rather than configuring a static default route on `border1`) ensures that if the WAN link fails, `border1` immediately withdraws `0.0.0.0/0` from EVPN instead of blackholing tenant traffic.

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

   The `mac-vrf` attaches the gateway to the Layer 2 broadcast domain so ARP requests and frames from the host can reach it; the `ip-vrf` gives the gateway a Layer 3 IP stack and routing table. Without both bindings, the IRB stays operationally down.

   </details>

2. In symmetric IRB, `leaf1` hosts `vlan10` and `leaf2` hosts `vlan20`, both inside `ip-vrf tenant-a` (L3 VNI `50000`). What destination MAC address does `leaf1` put in the **inner** Ethernet header of a VXLAN packet routed from `h1` to `h2`?

   <details class="deeper"><summary>Answer</summary>

   `leaf2`'s **Router's MAC (RMAC)**, learned from `leaf2`'s EVPN Route Type 5 RMAC Extended Community. `leaf1` does not know `h2`'s MAC; seeing its own RMAC tells `leaf2` to perform a Layer 3 lookup inside `ip-vrf tenant-a`.

   </details>

3. When `h1` runs `traceroute` to `h2` across a symmetric IRB fabric, why do `spine1` and `spine2` not appear as hops?

   <details class="deeper"><summary>Answer</summary>

   Spines route solely on the outer IP header and decrement only the outer IP TTL. The inner IP TTL is never touched by the spines, so `traceroute` sees only the ingress leaf gateway and the destination host.

   </details>

4. Why is it safer for a border leaf to learn `0.0.0.0/0` dynamically via eBGP from `wan1` than to redistribute a local static default route into EVPN?

   <details class="deeper"><summary>Answer</summary>

   A dynamically learned `0.0.0.0/0` disappears automatically if the `border1–wan1` session fails, causing `border1` to withdraw the EVPN Route Type 5 so traffic can shift to a redundant border leaf instead of blackholing.

   </details>

## Where you'll see this

- `dc-evpn-irb-anycast-gateways`: building distributed anycast gateways `irb0.10` and `irb0.20`.
- `dc-evpn-irb-tenant-ip-vrf`: creating `ip-vrf tenant-a` and bringing local gateways up.
- `dc-evpn-irb-symmetric-irb-l3vni`: attaching routed `vxlan1.500` (L3 VNI `50000`) to `ip-vrf tenant-a`.
- `dc-evpn-irb-route-type-5-forwarding`: exchanging EVPN Route Type 5 prefixes and capturing L3 VNI `50000` with Router's MACs.
- `dc-border-leaf-vrf-lite-handoff`, `dc-border-leaf-external-ebgp-type-5`, `dc-border-leaf-default-route-injection`: terminating `tenant-a` on `border1`, peering over VRF-lite eBGP with `wan1`, and injecting `0.0.0.0/0`.
- `dc-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
