# The border leaf and VRF-lite handoff

## Before you start

- `dc-evpn-irb-route-type-5-forwarding`: symmetric Integrated Routing and Bridging (IRB), tenant IP-VRFs, Layer 3 Virtual Extensible LAN Network Identifiers (L3 VNIs), and Ethernet Virtual Private Network (EVPN) Route Type 5. You should know that a Virtual Routing and Forwarding (VRF) instance is a separate routing table for one tenant, and how a leaf routes a packet to another leaf through the shared L3 VNI.
- From the underlay and overlay lessons: the spines are Border Gateway Protocol (BGP) route reflectors, and a route target decides which leaves import a route.

## Scenario

Your Tenant A server `h1` (`192.168.10.10/24`) on `leaf1` needs to reach external networks. They sit behind `wan1`, an FRRouting (FRR) Wide Area Network (WAN) router in Autonomous System Number (ASN) `65200`. Inside the fabric, everything is already up across `spine1`, `spine2`, `leaf1` and a dedicated **border leaf**, `border1`: the External Border Gateway Protocol (eBGP) underlay and the Internal Border Gateway Protocol (iBGP) EVPN overlay. In this lab you build Tenant A's Internet Protocol Virtual Routing and Forwarding (IP-VRF) instance on `border1` and put its WAN handoff interface in it.

| Node | Platform | Role | Loopback | Key interfaces |
|------|----------|------|----------|----------------|
| `leaf1` | SR Linux | Compute Leaf | `10.255.0.11/32` | `irb0.10` `192.168.10.1/24` (`tenant-a`, L3 VNI `50000`) |
| `border1` | SR Linux | Border Leaf | `10.255.0.12/32` | `e1-3` `10.0.100.0/31` → `wan1` |
| `wan1` | FRRouting | External WAN Router (AS `65200`) | `10.255.0.20/32` | `eth1` `10.0.100.1/31`, `eth2` `203.0.113.1/24` → `ext1` |

## Concepts for this lab

For the full background on symmetric IRB, EVPN Route Type 5, and border leaf architecture, read `dc-reading-evpn-irb-border`. Everything you need to build and understand this lab is taught here.

### Why external links attach to a border leaf, never the spines

Spines in a Clos fabric are kept simple on purpose. They forward using only the underlay `/31` links and the leaf loopbacks: no Virtual Extensible LAN (VXLAN) tunnels, no tenant IP-VRFs, no external routes to forward by. As the fabric's route reflectors they do keep the tenants' EVPN routes in Border Gateway Protocol (BGP) memory, and pass them on ([Request for Comments (RFC) 4456 §6](https://www.rfc-editor.org/rfc/rfc4456.html#section-6)). They just never forward a packet with them. Plugging a WAN router straight into a spine would break that separation in three ways:

- **Hardware.** A spine is usually chosen for port count and plain Internet Protocol (IP) forwarding. Whether a given model also has the tunnel and Forwarding Information Base (FIB) resources for VXLAN termination and large external tables depends on that model and its forwarding profile.
- **Blast radius.** External route churn, or a misconfigured peering on a spine, would hit the whole data center.
- **Scaling.** With dedicated **border leaves**, you add external bandwidth by adding another pair (`border1`, `border2`), without touching the spines.

The design has a price, too. The border leaf becomes the one door for all **north-south** traffic, the traffic between the data center and the outside world. This lab has a single one, so if it fails, every tenant loses the outside world. The framework for overlay networks therefore speaks of two or more gateways ([RFC 7365 §3.2](https://www.rfc-editor.org/rfc/rfc7365.html#section-3.2)).

A **border leaf** connects to the spines exactly like a compute leaf. It terminates the tenant's IP-VRF (`tenant-a`, L3 VNI `50000`). Toward `wan1` it hands off plain Internet Protocol version 4 (IPv4) routing over a dedicated link or subinterface (`ethernet-1/3.0`, `10.0.100.0/31`). This design is called **VRF-lite**. With many tenants, the border leaf uses one Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual LAN (VLAN) subinterface per tenant IP-VRF on the WAN trunk, so every tenant stays isolated end to end.

Because `border1` removes the VXLAN headers and routes inside `tenant-a`, `wan1` sees an ordinary IPv4 eBGP peer. It never needs VXLAN, EVPN, or Multiprotocol Label Switching (MPLS) Virtual Private Network (VPN) signaling.

Compare MPLS Inter-AS Option B, where the WAN router itself must speak EVPN or VPN version 4 (VPNv4) and share Route Targets with the data center. VRF-lite instead draws a clean administrative boundary at the border leaf. Any external router, carrier handoff, or firewall that speaks plain IPv4 eBGP can connect to `border1` without seeing the fabric's EVPN attributes.

VRF-lite is the plainest of these handoffs. The standard for provider VPNs lists it first, says it "just works", and adds that it doesn't scale as well as the others ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)). With one tenant, as here, you only see the good side. With 200 tenants you would have 200 subinterfaces and 200 BGP sessions, and the router at the other end would need the same.

### How `border1` joins `tenant-a` via EVPN Route Type 5

Task 1 configures four things on `border1`: `vxlan1.500` (`type routed`, L3 VNI `50000`), `ip-vrf tenant-a`, `bgp-evpn` (`evi 500`), and `bgp-vpn` (`target:65500:50000`). Together they put `border1` in `tenant-a`'s interface-less IP-VRF-to-IP-VRF domain (RFC 9136 §4.4.1). `border1` does not host `vlan10`, `irb0.10`, or any servers in `tenant-a`. It takes part purely at Layer 3, through the shared L3 VNI `50000`.

`border1`'s iBGP EVPN sessions to `spine1` and `spine2` are already up, and the spines already send it `leaf1`'s EVPN routes. One of them is the Route Type 5 for `192.168.10.0/24`. It carries:

- Route Target `target:65500:50000` and L3 VNI `50000`;
- `leaf1`'s Router's MAC (RMAC), the Media Access Control (MAC) address `leaf1` uses for routed traffic;
- BGP Next Hop `10.255.0.11`.

But before Task 1, `border1` **keeps none of them**. We measured it.

On `border1`, `show network-instance default protocols bgp neighbor` lists both EVPN sessions as `[0/0/0]` (received/active/sent), while `spine1` lists `[0/0/4]` toward `border1`. The neighbor detail on `border1` counts `4` UPDATE messages received but `Received routes: None`.

No local IP-VRF or MAC-VRF imports `target:65500:50000`, so SR Linux drops the routes as they arrive instead of storing them. This is a setting, not a fault. SR Linux has an option to keep all EVPN routes, and it is off by default ([SR Linux 25.10.1 BGP data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang)).

**Why throw away a route you may need later?** A leaf in a big fabric receives routes for every tenant but serves only some of them. Keeping the rest costs memory for nothing. The standard for provider VPNs gives the same advice: discard the routes that none of your VRFs import, and fetch them again when a VRF starts to import them ([RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2)).

That matters the moment Task 1 adds `import-rt target:65500:50000`: `border1` now wants routes it no longer has. So it asks for them again. A capture on `border1` during the commit shows it, a few seconds after the commit, sending a BGP **`ROUTE-REFRESH`** (message type 5, RFC 2918) to both spines. That message asks a neighbor to send its routes again.

RFC 4364 names the same mechanism for a VRF that starts importing a new route target (§4.3.2). The request is for Address Family Identifier (AFI) 25 / Subsequent Address Family Identifier (SAFI) 70, which RFC 7432 §7 assigns to EVPN. Each spine answers at once with UPDATEs.

```text
10.255.0.12.35659 > 10.255.0.1.179: ... length 23: BGP
	Route Refresh Message (5), length: 23
	  AFI VPLS (25), SAFI EVPN (70)
10.255.0.1.179 > 10.255.0.12.35659: ... length 424: BGP
	Update Message (2), length: 171
	  Multi-Protocol Reach NLRI (14), length: 83, Flags [OE]:
	    AFI: VPLS (25), SAFI: EVPN (70)
```

(`tcpdump` names AFI 25 `VPLS`. RFC 7432 calls it Layer 2 Virtual Private Network (L2VPN), the family EVPN shares with Virtual Private LAN Service (VPLS).)

```show
title: The route refresh after Task 1
text: Live. Keep this card active while you commit Task 1 on border1. A few seconds later border1 sends a route refresh request over its EVPN session through spine1, and spine1 replies with the EVPN routes as UPDATEs. Afterwards only KEEPALIVEs cross.
live:
  link: border1:e1-1
  filter: tcp port 179
  match: "REFRESH|UPDATE"
  label: EVPN
  color: "#1c7ed6"
```

### The north-south data path

Once lab 2 brings up external routing, every north-south packet takes this path:

1. `leaf1` routes `h1`'s packet inside `ip-vrf tenant-a` and puts it in VXLAN with L3 VNI `50000`. The outer destination is `10.255.0.12`; the inner destination MAC is `border1`'s RMAC.
2. The spines route the outer IPv4 packet to `border1`, like any underlay packet.
3. `border1` strips the VXLAN headers, routes the inner packet in `tenant-a`, and sends a plain Ethernet and IPv4 packet out `ethernet-1/3.0` to `wan1`.

```show
title: North-south in two stages, VXLAN inside, plain IPv4 outside
text: Simulated, as it will work once lab 2 brings up the eBGP session with wan1.
simulate:
  - caption: h1 sends a packet for ext1, 203.0.113.10, to its anycast gateway on leaf1.
    send: [{from: h1, to: leaf1, label: "dst 203.0.113.10", color: "#e8590c"}]
  - caption: leaf1 routes in ip-vrf tenant-a and sends it in L3 VNI 50000, outer destination 10.255.0.12, inner destination MAC border1's Router's MAC (RMAC).
    send: [{path: [leaf1, spine1, border1], label: "VNI 50000 · dst .12", color: "#1c7ed6"}]
  - caption: border1 strips the VXLAN headers, routes in its own tenant-a, and sends a plain Ethernet and IPv4 packet out ethernet-1/3.0. wan1 never sees VXLAN or EVPN.
    send: [{path: [border1, wan1, ext1], label: "plain IPv4", color: "#e8590c"}]
    ports: {border1:e1-3: {text: "VRF-lite · tenant-a", tone: info}}
```

The same packet, header by header. The VXLAN layers exist only between the two VXLAN Tunnel Endpoints (VTEPs); `wan1` never sees them (VXLAN encapsulation from RFC 7348 §5):

```figure
type: stack
title: h1's packet for ext1, from leaf1 to wan1
note: "Encapsulation from RFC 7348 §5; the routed L3 VNI and Router's MAC from RFC 9136."
layers:
  - {name: Outer Ethernet, bytes: 14}
  - {name: Outer IPv4, bytes: 20}
  - {name: UDP, bytes: 8}
  - {name: VXLAN, bytes: 8}
  - {name: Inner Ethernet, bytes: 14}
  - {name: Inner IPv4, bytes: 20}
hops:
  - {at: "leaf1 → spine", values: {Outer IPv4: "10.255.0.11 → 10.255.0.12", UDP: "dst port 4789", VXLAN: "VNI 50000", Inner Ethernet: "dst border1's RMAC", Inner IPv4: "192.168.10.10 → 203.0.113.10"}}
  - {at: "spine → border1", values: {Outer IPv4: "10.255.0.11 → 10.255.0.12, TTL − 1", UDP: "dst port 4789", VXLAN: "VNI 50000", Inner Ethernet: "dst border1's RMAC", Inner IPv4: "192.168.10.10 → 203.0.113.10"}}
  - {at: "border1 → wan1", values: {Inner Ethernet: "dst wan1's MAC", Inner IPv4: "192.168.10.10 → 203.0.113.10, TTL − 1"}, drop: [Outer Ethernet, Outer IPv4, UDP, VXLAN]}
```

The spine reads only the outer IPv4 header: it routes `10.255.0.12` like any underlay address and needs no tenant state at all. `border1` uses the VNI to pick `tenant-a`, removes the 50 bytes of outer headers, routes the inner packet in that VRF, and sends it out as an ordinary Ethernet frame. On the last hop, the frame's Ethernet header is a new one that `border1` builds for its WAN link.

The same pattern repeats for every tenant in a production fabric. Each tenant gets its own `ip-vrf` and its own L3 VNI and Route Target (for example `target:65500:50000` for `tenant-a` and `target:65500:50001` for `tenant-b`). It also gets its own VLAN-tagged VRF-lite subinterface toward `wan1` or a firewall. That keeps each tenant's north-south routing table and external peering policy isolated from every other tenant and from the fabric underlay.

<details class="deeper"><summary>Going deeper: VRF-lite is Inter-AS Option A, and what it costs</summary>

Connecting a VPN to another network always comes down to one question: what does the other side have to understand? RFC 4364 §10 lists three answers for MPLS VPNs, "in order of increasing scalability"; this lesson borrows the same three names for an EVPN border. The more the other side understands, the less you configure per tenant. The RFC adds that the labeled options need trust and agreement between the two networks:

| Option | What crosses the boundary | The other side must run | Cost |
|---|---|---|---|
| A, VRF-to-VRF connections (often called back-to-back VRFs) | Plain IP packets on one subinterface per VRF, one routing session per VRF, no labels | Ordinary IP routing, one VRF per tenant | Configuration grows with the number of tenants; RFC 4364 calls it the least scalable option |
| B | Labeled VPN routes, redistributed by eBGP between the border routers of the two networks; labeled packets | MPLS and VPN address families | Routes and route targets are shared across the boundary |
| C | Labeled `/32` routes for the provider edge loopbacks; VPN routes exchanged by multihop eBGP between the provider edges or their route reflectors | MPLS end to end | Like B, it needs a label-switched path from the ingress to the egress edge router across both networks |

VRF-lite is Option A. Each tenant's border VRF meets a matching VRF (or a separate router, or a firewall zone) on the WAN side over its own 802.1Q subinterface, and each pair runs its own eBGP session. Nothing about EVPN leaks out: route targets, Route Distinguishers (RDs), the RMAC and the VNI all stop at `border1`.

**What the border leaf does to each packet.** Inbound from the fabric it removes the outer Ethernet, IP, User Datagram Protocol (UDP) and VXLAN headers (50 bytes for an IPv4 underlay without a VLAN tag), routes the inner packet and sends it untagged or with the tenant's 802.1Q tag. Outbound it does the reverse. So the WAN link only has to carry the tenant's packet size, while the fabric links must carry that size plus the 50 bytes.

If the tenant-facing Maximum Transmission Unit (MTU) is larger than the fabric can carry once the 50 bytes are added, the largest packets cannot be relied on to cross the fabric. RFC 7348 forbids the tunnel endpoint to fragment a VXLAN packet. A router in between may do it, but the receiving endpoint may then silently drop the pieces ([RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3)).

**Things that go wrong.**
- The handoff interface ends up in the default VRF (see Security lens): the WAN can now reach underlay loopbacks.
- Two tenants use overlapping addresses. That is fine inside the fabric (separate VRFs) and on the handoff (separate subinterfaces), but anything beyond the WAN router that merges them needs its own separation or address translation.
- The filter toward the WAN is too loose. RFC 8212 says an eBGP session should pass no routes in either direction until a policy allows them ([RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3)), and SR Linux's data model rejects both ways by default; lab 2 sets those policies.

  In this design that is the only gate. Whatever the tenant's VRF accepts from the WAN, SR Linux advertises into the fabric with no further policy ([Nokia SR Linux 25.10, symmetric IRB](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)).

</details>

## Part 1 — Terminate tenant-a on border1

`border1` sits at the edge of the EVPN fabric. It translates between VXLAN L3 VNI `50000` inside the data center and plain IPv4 VRF-lite on `ethernet-1/3.0` toward `wan1`:

```mermaid
flowchart LR
  H1["h1<br/>192.168.10.10"] --> L1["leaf1<br/>ip-vrf tenant-a"]
  L1 -->|"VXLAN L3 VNI 50000<br/>(EVPN Type 5)"| B1["border1<br/>ip-vrf tenant-a"]
  B1 -->|"VRF-lite eBGP<br/>10.0.100.0/31"| W1["wan1 (FRR)<br/>AS 65200"]
  W1 --> E1["ext1<br/>203.0.113.10"]
```

**Predict.** Task 1 makes `border1`'s `tenant-a` import `target:65500:50000`, so `border1` will learn `leaf1`'s subnet. Does it work the other way too? Will `leaf1`'s `tenant-a` table gain `border1`'s WAN link `10.0.100.0/31`, and what would that let `h1` reach?

**Task 1.** On `border1`, create routed VXLAN interface `vxlan1.500` (L3 VNI `50000`). Create `ip-vrf tenant-a` with `ethernet-1/3.0` and `vxlan1.500` in it. Then bind `bgp-evpn` (EVPN Instance (EVI) `500`) and `bgp-vpn` (`target:65500:50000`).

```on:border1
enter candidate
set / tunnel-interface vxlan1 vxlan-interface 500 type routed
set / tunnel-interface vxlan1 vxlan-interface 500 ingress vni 50000
set / network-instance tenant-a type ip-vrf
set / network-instance tenant-a admin-state enable
set / network-instance tenant-a interface ethernet-1/3.0
set / network-instance tenant-a vxlan-interface vxlan1.500
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 admin-state enable
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 vxlan-interface vxlan1.500
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 evi 500
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target export-rt target:65500:50000
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target import-rt target:65500:50000
commit now
```

Check that `border1` imported `192.168.10.0/24` into `tenant-a` via `bgp-evpn`, pointing at `leaf1` (`10.255.0.11`):

```on:border1
show network-instance tenant-a route-table ipv4-unicast summary
```

```vendors
eos:
  cmd: show ip route vrf tenant-a
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

### Reading the `show` output in this lab

In `show network-instance tenant-a route-table ipv4-unicast summary` on `border1`:

| Prefix | `Route Type` | `Next-hop (Type)` | Meaning |
|---|---|---|---|
| `10.0.100.0/31` | `local` | `ethernet-1/3.0 (direct)` | VRF-lite handoff link to `wan1`, isolated from `default` |
| `192.168.10.0/24` | `bgp-evpn` | `10.255.0.11/32 (indirect/vxlan)` | Tenant A's subnet learned via EVPN Type 5 over L3 VNI `50000`; preference `170` |

The table also lists `10.0.100.0/32` as a `host` route: `border1`'s own address on the link, which it answers itself.

### The Type 5 route, field by field

`show network-instance default protocols bgp routes evpn route-type 5 prefix 192.168.10.0/24 detail` on `border1` prints one copy per spine (both reflect it). The best one, trimmed:

```text
Route Distinguisher: 10.255.0.11:500
Tag-ID             : 0
ip-prefix-len      : 24
ip-prefix          : 192.168.10.0/24
neighbor           : 10.255.0.1
Gateway IP         : 0.0.0.0
  Path 1: <Best,Valid,Used,>
    ESI               : 00:00:00:00:00:00:00:00:00:00
    Label             : 50000
    BGP next-hop      : 10.255.0.11
    Communities       : [target:65500:50000, mac-nh:1a:a5:03:ff:00:00, bgp-tunnel-encap:VXLAN]
    RR Attributes     : Originator-ID 10.255.0.11, Cluster-List is [10.255.0.1]
```

The route's Network Layer Reachability Information (NLRI) for IPv4 is always 34 bytes (RFC 9136 §3.1), and the output shows every field of it:

| Field | Size | Here | Meaning |
|---|---|---|---|
| Route Distinguisher (RD) | 8 bytes | `10.255.0.11:500` | `leaf1`'s loopback and the EVI number; makes the prefix unique per VRF |
| Ethernet Segment Identifier (ESI) | 10 bytes | all zero | no multihomed segment is used as an overlay index |
| Ethernet Tag ID | 4 bytes | `0` | always 0 in the interface-less model (RFC 9136 §4.4.1) |
| IP prefix length, IP prefix | 1 + 4 bytes | `24`, `192.168.10.0` | the subnet itself |
| Gateway IP address | 4 bytes | `0.0.0.0` | no gateway overlay index |
| MPLS Label | 3 bytes | `50000` | in VXLAN, this field carries the L3 VNI |

Three extended communities ride along, as RFC 9136 §4.4.1 lists them:

- the **Route Target**, which decides which VRFs import the route;
- **`mac-nh`**, the EVPN Router's MAC extended community (RFC 9135), carrying `leaf1`'s RMAC `1a:a5:03:ff:00:00`;
- **`bgp-tunnel-encap:VXLAN`**, the encapsulation extended community (RFC 9012), saying "send it in VXLAN".

`Originator-ID` and `Cluster-List` show that the spines reflected the route without changing it.

### What happened

Because `border1`'s `ip-vrf tenant-a` imports `target:65500:50000`, `border1` asked the spines for the EVPN routes again (route refresh). Seconds later it installed `leaf1`'s EVPN Route Type 5 for `192.168.10.0/24` (`indirect/vxlan` via `10.255.0.11`). Meanwhile `ethernet-1/3.0` (`10.0.100.0/31`) lives only inside `tenant-a`, isolated from the fabric underlay in `default`.

It works the other way too. `border1` now exports its own `tenant-a` routes, so `leaf1`'s `tenant-a` table gains the WAN link: `10.0.100.0/31 | bgp-evpn | ... | 170 | 10.255.0.12/32` (preference 170 is what SR Linux gives `bgp-evpn` routes here). You configured no export policy for that. In this model SR Linux advertises all of the tenant's interface and local routes by itself ([Nokia SR Linux 25.10, symmetric IRB](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)).

That saves work, and it helps with troubleshooting, as the next ping shows. The cost is that every leaf in the tenant also learns the border's link addresses, whether anyone needs them or not. `h1` can already ping `border1`'s WAN address `10.0.100.0`, and a capture on `border1`'s `e1-1` shows that ping crossing the fabric in VXLAN:

```text
1a:69:04:ff:00:02 > ...: 10.255.0.11.61195 > 10.255.0.12.4789: VXLAN, flags [I] (0x08), vni 50000
1a:a5:03:ff:00:00 > 1a:f2:00:ff:00:00, ethertype IPv4 (0x0800), length 98: 192.168.10.10 > 10.0.100.0: ICMP echo request
10.255.0.12.62203 > 10.255.0.11.4789: VXLAN, flags [I] (0x08), vni 50000
1a:f2:00:ff:00:00 > 1a:a5:03:ff:00:00, ethertype IPv4 (0x0800), length 98: 10.0.100.0 > 192.168.10.10: ICMP echo reply
```

The outer packet goes from VTEP `10.255.0.11` (`leaf1`) to VTEP `10.255.0.12` (`border1`) on UDP port 4789 with VNI `50000`. The inner Ethernet frame is addressed router to router. Its source is `leaf1`'s RMAC `1a:a5:03:ff:00:00` (the value in `mac-nh`); its destination is `border1`'s RMAC `1a:f2:00:ff:00:00`. That is symmetric IRB: neither leaf needs the MAC of a host behind the other one, only the other router's. leaf1 still needs `h1`'s MAC, but only for the last step, on its own port.

```show
title: border1 joins tenant-a and imports leaf1's subnet
text: Simulated. What Task 1 set in motion on border1.
tables:
  "border1: tenant-a route table":
    columns: [prefix, type, next hop]
    rows: []
simulate:
  - caption: Task 1 attaches ethernet-1/3.0 and vxlan1.500 to ip-vrf tenant-a. The WAN link's /31 appears as a local route in tenant-a, not in default.
    tables: {"border1: tenant-a route table": {set: [[10.0.100.0/31, local, ethernet-1/3.0]]}}
    ports: {border1:e1-3: {text: tenant-a, tone: info}}
  - caption: border1's EVPN sessions were already up, but it had discarded leaf1's Type 5 for 192.168.10.0/24 because no VRF imported its route target. The new import-rt target:65500:50000 makes border1 send a route refresh request. The spines send the routes again, and this time the Type 5 enters tenant-a.
    send: [{path: [border1, spine1], label: "route refresh (EVPN)", color: "#868e96"}, {path: [leaf1, spine1, border1], label: "type 5 · 192.168.10.0/24", color: "#1c7ed6", at: 0.8}]
    tables: {"border1: tenant-a route table": {set: [[192.168.10.0/24, bgp-evpn, "10.255.0.11 (vxlan)"]]}}
  - caption: border1 has no vlan10 and no servers. It takes part in tenant-a purely at Layer 3, through L3 VNI 50000.
```

```quiz
question: "After Task 1, why does 192.168.10.0/24 appear in border1's tenant-a table even though border1 has no vlan10?"
choices:
  - text: "tenant-a imports target:65500:50000, so leaf1's Type 5 route for the subnet is installed over L3 VNI 50000"
    correct: true
    why: "Type 5 carries the whole prefix; border1 only needs the IP-VRF and the Layer 3 VNI, not the subnet's VLAN."
  - text: "border1 learns it from wan1"
    why: "There's no session to wan1 yet; the route came from leaf1 through EVPN."
  - text: "The spines advertise it in the underlay"
    why: "The underlay carries no tenant routes; this one arrived in an EVPN session that the spines merely reflect."
```

```quiz
question: "Why can wan1 peer with border1 without supporting VXLAN or EVPN?"
choices:
  - text: "border1 removes VXLAN and talks plain IPv4 eBGP to wan1 inside tenant-a (VRF-lite)"
    correct: true
    why: "The border leaf is the translation point: EVPN and VXLAN on the fabric side, ordinary IPv4 routing on the WAN side."
  - text: "The spines translate VXLAN for wan1"
    why: "Spines don't terminate VXLAN; the border leaf does."
  - text: "wan1 joins the fabric as a VXLAN Tunnel Endpoint (VTEP)"
    why: "That would require VXLAN on wan1, which VRF-lite avoids."
```

## Summary

- External links go to a border leaf. The spines hold tenant routes only to pass them on, and they never forward a packet with them.
- The border leaf takes off the VXLAN headers and hands plain IPv4 to the outside router, so that router never sees VXLAN or EVPN.
- This handoff is VRF-lite: one interface or VLAN subinterface per tenant. It is simple, but the configuration grows with every tenant.
- You put the WAN port into the tenant's own routing table. The link now lives only there, apart from the fabric underlay.
- The border leaf hosts no tenant servers. It joins the tenant at Layer 3 through the shared L3 VNI and the route target.
- Before the task, border1 kept none of the tenant's routes. Once it imported the route target, it asked the spines for them again with a route refresh.
- SR Linux also advertises the WAN link into the fabric by itself, so the server could ping the border leaf's WAN address at once.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Border leaf | A leaf that connects to the spines like any other and hands the tenants' traffic to external routers | Why external links attach to a border leaf, never the spines |
| VRF-lite | Handing plain IPv4 to an external router over one interface or subinterface per tenant, with no tunnels or labels | Why external links attach to a border leaf, never the spines |
| North-south traffic | Traffic between the data center and the outside world | Why external links attach to a border leaf, never the spines |
| L3 VNI | The VXLAN number that all leaves of one tenant share for routed traffic | How border1 joins tenant-a via EVPN Route Type 5 |
| Route Type 5 | The EVPN route that carries an IP prefix; here the tenant's subnet | How border1 joins tenant-a via EVPN Route Type 5 |
| Route target | The tag on a route that decides which VRFs import it | The Type 5 route, field by field |
| Router's MAC (RMAC) | The MAC address a leaf uses for routed traffic | How border1 joins tenant-a via EVPN Route Type 5 |
| Route refresh | The BGP message that asks a neighbor to send its routes again | How border1 joins tenant-a via EVPN Route Type 5 |
| Inter-AS Option A | The name in the provider VPN standard for a VRF-to-VRF handoff; VRF-lite is the same thing | The north-south data path |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-border-leaf-vrf-lite-handoff
```

## Security lens

- Placing the WAN handoff interface `ethernet-1/3.0` in `default` instead of `ip-vrf tenant-a` would expose the fabric's underlay loopbacks and VTEPs directly to external WAN traffic.
- Notice it: `show network-instance default interfaces` lists `ethernet-1/3.0`. Don't rely on a ping to check it: `wan1` has no route through border1 to `10.255.0.1`, so that ping fails here either way. An attacker on the WAN side wouldn't wait for one, and could add such a route by hand.
- Stop it: bind every external handoff to its tenant `ip-vrf`, and verify that `default` holds only fabric links and loopbacks.

## Further consideration

1. Some small fabrics put the border role on the spines ("border spine"). Why might a larger fabric keep dedicated border leaves instead? Think about hardware FIB profiles, VXLAN termination, and the blast radius of WAN route churn.
2. How would you share a common Domain Name System (DNS) subnet from a `shared-services` IP-VRF into both `tenant-a` and `tenant-b` using Route Targets, without letting `tenant-a` talk directly to `tenant-b`?

## Background

This section is history. The lab doesn't depend on it.

**The border leaf.** The idea has a history. RFC 7938, the 2016 description of BGP in large data centers, already suggests a dedicated cluster for WAN connections and gives its "Border Routers" special duties, such as handing the default route to the rest of the data center ([RFC 7938 §5.2.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.4)).

**VRF-lite.** The per-tenant handoff is older. RFC 4364, the standard for provider VPNs that lists it first, dates from 2006.

**Route refresh.** The message was added to BGP in September 2000, for when a router's inbound policy changes and it needs the routes again. Before it, a common way out was to store an unmodified copy of everything a neighbor sent, at the cost of extra memory and processing ([RFC 2918 §1](https://www.rfc-editor.org/rfc/rfc2918.html#section-1)).

## Reference

- [RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): Virtual eXtensible Local Area Network (VXLAN). §5 the frame format and UDP destination port 4789 (the packet figure); §4.3 no fragmentation of VXLAN packets (Going deeper fold)
- [RFC 9136](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4): IP Prefix Advertisement in EVPN. §3.1 the 34-byte IPv4 IP Prefix route and its fields; §4.4 and §4.4.1 interface-less IP-VRF-to-IP-VRF forwarding and the communities sent with the route
- [RFC 9135 §8.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-8.1): EVPN Router's MAC extended community
- [RFC 9012](https://www.rfc-editor.org/rfc/rfc9012.html): the encapsulation extended community
- [RFC 2918](https://www.rfc-editor.org/rfc/rfc2918.html): BGP route refresh, message type 5
- [RFC 7432 §7](https://www.rfc-editor.org/rfc/rfc7432.html#section-7): EVPN NLRI, AFI 25 (L2VPN) and SAFI 70
- [RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10): BGP/MPLS IP Virtual Private Networks (VPNs), the three Inter-AS options (Going deeper fold)
- [Nokia SR Linux 25.10 VPN Services Guide, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html): Border leaf `ip-vrf` and `vxlan-interface` configuration, and tenant routes advertised as Type 5 without an export policy
- [SR Linux 25.10.1 data model, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): the option to keep all EVPN routes, off by default, and the route refresh when a policy changes, and the default rejection of eBGP routes without a policy
- [RFC 2918 §1](https://www.rfc-editor.org/rfc/rfc2918.html#section-1): why BGP got a route refresh message (September 2000)
- [RFC 4456 §6](https://www.rfc-editor.org/rfc/rfc4456.html#section-6): BGP Route Reflection, what a route reflector receives and passes on
- [RFC 7938 §5.2.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.4): Use of BGP for Routing in Large-Scale Data Centers (August 2016), the dedicated cluster and border routers for WAN connections
- [RFC 7365 §3.2](https://www.rfc-editor.org/rfc/rfc7365.html#section-3.2): Framework for Data Center Network Virtualization (October 2014), two or more gateways to the outside
- [RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10): one subinterface and one eBGP session per VPN, what the standard says for and against it; [§4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2): discarding routes that no VRF imports, and getting them back later
- [RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3): who may fragment a VXLAN packet, and what the receiver may do with the pieces
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): Default External BGP Route Propagation Behavior without Policies, no routes in or out of an eBGP session without a policy
- Live output from this lab (SR Linux 25.10.1): BGP neighbor counters on `border1` and `spine1` before Task 1, a `tcpdump` of `border1`'s BGP sessions during the commit, the Type 5 detail and both route tables after, and a VXLAN capture of `h1`'s ping
