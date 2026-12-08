# The border leaf and VRF-lite handoff

## Scenario

Your Tenant A server `h1` (`192.168.10.10/24`) on `leaf1` needs to reach external networks behind an FRRouting Wide Area Network (WAN) router (`wan1`, Autonomous System Number (ASN) `65200`). Inside the fabric, the External Border Gateway Protocol (eBGP) underlay and Internal Border Gateway Protocol (iBGP) Ethernet Virtual Private Network (EVPN) overlay are already up across `spine1`, `spine2`, `leaf1`, and a dedicated **border leaf** (`border1`). In this lab you terminate Tenant A's Internet Protocol Virtual Routing and Forwarding (IP-VRF) instance on `border1` and bind its WAN handoff interface.

| Node | Platform | Role | Loopback | Key interfaces |
|------|----------|------|----------|----------------|
| `leaf1` | SR Linux | Compute Leaf | `10.255.0.11/32` | `irb0.10` `192.168.10.1/24` (`tenant-a`, Layer 3 Virtual Extensible LAN Network Identifier (VNI) `50000`) |
| `border1` | SR Linux | Border Leaf | `10.255.0.12/32` | `e1-3` `10.0.100.0/31` → `wan1` |
| `wan1` | FRRouting | External WAN Router (AS `65200`) | `10.255.0.20/32` | `eth1` `10.0.100.1/31`, `eth2` `203.0.113.1/24` → `ext1` |

## Concepts for this lab

For the full background on symmetric Integrated Routing and Bridging (IRB), EVPN Route Type 5, and border leaf architecture, read `dc-reading-evpn-irb-border`. Everything you need to build and understand this lab is taught here.

### Why external links attach to a border leaf, never the spines

Spines in a Clos fabric are intentionally stateless: they carry only underlay `/31` links and leaf loopbacks, with zero Virtual Extensible LAN (VXLAN) tunnels, zero tenant IP-VRFs, and zero external routing tables. Plugging a WAN router directly into a spine would break that clean separation in three ways. First, a spine is usually chosen for port count and plain IP forwarding; whether a given model also has the tunnel and Forwarding Information Base (FIB) resources for VXLAN termination and large external tables depends on that model and its forwarding profile. Second, external Wide Area Network (WAN) route churn or a misconfigured peering on a spine increases the blast radius across the entire data center. Third, scaling external bandwidth is far simpler with dedicated **border leaves**: you add another pair of border leaves (`border1`, `border2`) without touching spine architecture.

A **border leaf** (`border1`) connects to the spines exactly like a compute leaf, terminates the tenant's **IP-VRF** (`tenant-a`, Layer 3 (L3) VNI `50000`), and hands off plain Internet Protocol version 4 (IPv4) routing over a dedicated link or subinterface (`ethernet-1/3.0`, `10.0.100.0/31`) to `wan1`—a design called **VRF-lite**. In multi-tenant deployments, a border leaf simply uses one Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual LAN (VLAN) subinterface per tenant IP-VRF on the WAN trunk, keeping every tenant isolated end to end. Because `border1` decapsulates VXLAN and routes inside `tenant-a`, `wan1` sees an ordinary IPv4 External Border Gateway Protocol (eBGP) peer and never needs to support VXLAN, EVPN, or Multiprotocol Label Switching (MPLS) VPN signaling.

Compared to MPLS Inter-AS Option B—where the WAN router itself must speak EVPN or VPNv4 and share Route Targets with the data center—VRF-lite draws a clean administrative boundary at the border leaf. Any external router, carrier handoff, or next-generation firewall that speaks plain IPv4 eBGP can connect directly to `border1` without exposing internal EVPN control-plane attributes.

### How `border1` joins `tenant-a` via EVPN Route Type 5

Configuring `vxlan1.500` (`type routed`, L3 VNI `50000`), `ip-vrf tenant-a`, `bgp-evpn` (`evi 500`), and `bgp-vpn` (`target:65500:50000`) joins `border1` into `tenant-a`'s Request for Comments (RFC) 9136 §4.4.1 Interface-less IP-VRF-to-IP-VRF domain. Notice that `border1` does not host `vlan10`, `irb0.10`, or any local servers in `tenant-a`—it participates purely at Layer 3 using the shared L3 VNI `50000`.

Because `border1`'s loopback Internal Border Gateway Protocol (iBGP) EVPN sessions to `spine1` and `spine2` are already established, `border1` already receives `leaf1`'s EVPN Route Type 5 for `192.168.10.0/24` (tagged with Route Target `target:65500:50000`, L3 VNI `50000`, `leaf1`'s Router's MAC (RMAC), and BGP Next Hop `10.255.0.11`). The moment `ip-vrf tenant-a` configures matching `import-rt target:65500:50000`, SR Linux installs `192.168.10.0/24` into `border1`'s `tenant-a` routing table as `indirect/vxlan`, while keeping the WAN link `10.0.100.0/31` strictly inside `tenant-a` and completely isolated from the `default` underlay table.

Once external routing comes up in lab 2, every north-south packet follows a two-stage data-plane path: `leaf1` routes `h1`'s packet inside `ip-vrf tenant-a` and encapsulates it in VXLAN L3 VNI `50000` (outer destination `10.255.0.12`, inner destination `border1`'s RMAC); the spines route the outer IPv4 packet to `border1`; and `border1` strips VXLAN, performs a Layer 3 lookup inside `tenant-a`, and transmits a plain unencapsulated Ethernet and IPv4 packet out `ethernet-1/3.0` to `wan1`.

```show
title: North-south in two stages, VXLAN inside, plain IPv4 outside
text: Simulated, as it will work once lab 2 brings up the eBGP session with wan1.
simulate:
  - caption: h1 sends a packet for ext1, 203.0.113.10, to its anycast gateway on leaf1.
    send: [{from: h1, to: leaf1, label: "dst 203.0.113.10", color: "#e8590c"}]
  - caption: leaf1 routes in ip-vrf tenant-a and sends it in L3 VNI 50000, outer destination 10.255.0.12, inner destination MAC border1's RMAC.
    send: [{path: [leaf1, spine1, border1], label: "VNI 50000 · dst .12", color: "#1c7ed6"}]
  - caption: border1 strips the VXLAN headers, routes in its own tenant-a, and sends a plain Ethernet and IPv4 packet out ethernet-1/3.0. wan1 never sees VXLAN or EVPN.
    send: [{path: [border1, wan1, ext1], label: "plain IPv4", color: "#e8590c"}]
    ports: {border1:e1-3: {text: "VRF-lite · tenant-a", tone: info}}
```

The same border-leaf pattern repeats for every tenant in a production fabric. Each tenant gets its own `ip-vrf`, its own L3 VNI and Route Target (for example `target:65500:50000` for `tenant-a` and `target:65500:50001` for `tenant-b`), and its own VLAN-tagged VRF-lite subinterface toward `wan1` or a dedicated security firewall—keeping every tenant's north-south routing table and external peering policy strictly isolated from every other tenant and from the fabric underlay.

<details class="deeper"><summary>Going deeper: VRF-lite is Inter-AS Option A, and what it costs</summary>

Connecting a VPN to another network always comes down to one question: what does the other side have to understand? RFC 4364 §10 lists three answers for MPLS VPNs, and the same three show up at an EVPN border:

| Option | What crosses the boundary | The other side must run | Cost |
|---|---|---|---|
| A, "back-to-back VRFs" | Plain IP packets on one subinterface per VRF, one routing session per VRF, no labels | Ordinary IP routing, one VRF per tenant | Configuration grows with the number of tenants; RFC 4364 calls it the least scalable option |
| B | Labelled VPN routes over one session; labelled packets on one link | MPLS and VPN address families | Routes and route targets are shared across the boundary |
| C | Labelled `/32` routes for the provider edge loopbacks; VPN routes exchanged by multihop eBGP between the provider edges or their route reflectors | MPLS end to end | Tightest coupling between the two networks |

VRF-lite is Option A. Each tenant's border VRF meets a matching VRF (or a separate router, or a firewall zone) on the WAN side over its own 802.1Q subinterface, and each pair runs its own eBGP session. Nothing about EVPN leaks out: route targets, Route Distinguishers (RDs), the RMAC and the VNI all stop at `border1`.

**What the border leaf does to each packet.** Inbound from the fabric it removes the outer Ethernet, Internet Protocol (IP), User Datagram Protocol (UDP) and VXLAN headers (50 bytes for an IPv4 underlay without a VLAN tag), routes the inner packet and sends it untagged or with the tenant's 802.1Q tag. Outbound it does the reverse. So the WAN link only has to carry the tenant's packet size, while the fabric links must carry that size plus the 50 bytes. If the tenant-facing Maximum Transmission Unit (MTU) is larger than the fabric can carry once the 50 bytes are added, the largest packets cannot cross the fabric (RFC 7348 §4.3 forbids fragmenting the VXLAN packet).

**Things that go wrong.**
- The handoff interface ends up in the default VRF (see Security lens): the WAN can now reach underlay loopbacks.
- Two tenants use overlapping addresses. That is fine inside the fabric (separate VRFs) and on the handoff (separate subinterfaces), but anything beyond the WAN router that merges them needs its own separation or address translation.
- Routes received from the WAN are not automatically advertised into the fabric, nor fabric routes to the WAN. Each direction is policy on the border's VRF; lab 2 sets it up.

</details>

### Reading the `show` output in this lab

In `show network-instance tenant-a route-table ipv4-unicast summary` on `border1`:

| Prefix | `Route Type` | `Next-hop (Type)` | Meaning |
|---|---|---|---|
| `10.0.100.0/31` | `local` | `ethernet-1/3.0 (direct)` | VRF-lite handoff link to `wan1`, isolated from `default` |
| `192.168.10.0/24` | `bgp-evpn` | `10.255.0.11/32 (indirect/vxlan)` | Tenant A's subnet learned via EVPN Type 5 over L3 VNI `50000` |

## Before you start

- `dc-evpn-irb-route-type-5-forwarding`: symmetric IRB, tenant IP-VRFs, Layer 3 Virtual Extensible LAN Network Identifiers (L3 VNIs), and EVPN Route Type 5.

## Why external links attach to a border leaf, never the spines

`border1` sits at the edge of the EVPN fabric, translating between VXLAN L3 VNI `50000` inside the data center and plain IPv4 VRF-lite on `ethernet-1/3.0` toward `wan1`:

```mermaid
flowchart LR
  H1["h1<br/>192.168.10.10"] --> L1["leaf1<br/>ip-vrf tenant-a"]
  L1 -->|"VXLAN L3 VNI 50000<br/>(EVPN Type 5)"| B1["border1<br/>ip-vrf tenant-a"]
  B1 -->|"VRF-lite eBGP<br/>10.0.100.0/31"| W1["wan1 (FRR)<br/>AS 65200"]
  W1 --> E1["ext1<br/>203.0.113.10"]
```

**Predict.** Once you configure `ip-vrf tenant-a` (with L3 VNI `50000`, Ethernet VPN Instance (`evi`) `500`, and Route Target `target:65500:50000`) on `border1`, which prefix from `leaf1` will immediately appear in `border1`'s `tenant-a` route table?

**Task 1.** On `border1`, create routed VXLAN interface `vxlan1.500` (L3 VNI `50000`), create `ip-vrf tenant-a` attaching `ethernet-1/3.0` and `vxlan1.500`, and bind `bgp-evpn` (`evi 500`) and `bgp-vpn` (`target:65500:50000`).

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

Verify `border1` imported `192.168.10.0/24` into `tenant-a` via `bgp-evpn` pointing at `leaf1` (`10.255.0.11`):

```on:border1
show network-instance tenant-a route-table ipv4-unicast summary
```

```vendors
eos:
  cmd: show ip route vrf tenant-a
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

### What happened

Because `border1`'s `ip-vrf tenant-a` imports `target:65500:50000`, it immediately installed `leaf1`'s EVPN Route Type 5 for `192.168.10.0/24` (`indirect/vxlan` via `10.255.0.11`). Meanwhile, `ethernet-1/3.0` (`10.0.100.0/31`) lives strictly inside `tenant-a`—completely isolated from the fabric underlay in `default`.

```show
title: border1 joins tenant-a and learns leaf1's subnet
text: Simulated. What Task 1 set in motion on border1.
tables:
  "border1: tenant-a route table":
    columns: [prefix, type, next hop]
    rows: []
simulate:
  - caption: Task 1 attaches ethernet-1/3.0 and vxlan1.500 to ip-vrf tenant-a. The WAN link's /31 appears as a local route in tenant-a, not in default.
    tables: {"border1: tenant-a route table": {set: [[10.0.100.0/31, local, ethernet-1/3.0]]}}
    ports: {border1:e1-3: {text: tenant-a, tone: info}}
  - caption: border1's EVPN sessions were already up, so leaf1's Type 5 for 192.168.10.0/24 was already in its BGP table. The new import-rt target:65500:50000 lets it into tenant-a.
    send: [{path: [leaf1, spine2, border1], label: "type 5 · 192.168.10.0/24", color: "#1c7ed6"}]
    tables: {"border1: tenant-a route table": {set: [[192.168.10.0/24, bgp-evpn, "10.255.0.11 (vxlan)"]]}}
  - caption: border1 has no vlan10 and no servers. It takes part in tenant-a purely at layer 3, through L3 VNI 50000.
```

```quiz
question: "After Task 1, why does 192.168.10.0/24 appear in border1's tenant-a table even though border1 has no vlan10?"
choices:
  - text: "tenant-a imports target:65500:50000, so leaf1's Type 5 route for the subnet is installed over L3 VNI 50000"
    correct: true
    why: "Type 5 carries the whole prefix; border1 only needs the IP-VRF and L3 VNI, not the subnet's VLAN."
  - text: "border1 learns it from wan1"
    why: "There's no session to wan1 yet; the route came from leaf1 through EVPN."
  - text: "The spines advertise it in the underlay"
    why: "Spines carry no tenant routes; this one arrived in an EVPN session that the spines merely reflect."
```

```quiz
question: "Why can wan1 peer with border1 without supporting VXLAN or EVPN?"
choices:
  - text: "border1 removes VXLAN and talks plain IPv4 eBGP to wan1 inside tenant-a (VRF-lite)"
    correct: true
    why: "The border leaf is the translation point: EVPN and VXLAN on the fabric side, ordinary IPv4 routing on the WAN side."
  - text: "The spines translate VXLAN for wan1"
    why: "Spines don't terminate VXLAN; the border leaf does."
  - text: "wan1 joins the fabric as a VTEP"
    why: "That would require VXLAN on wan1, which VRF-lite avoids."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-border-leaf-vrf-lite-handoff
```

## Security lens

- Placing the WAN handoff interface `ethernet-1/3.0` in `default` instead of `ip-vrf tenant-a` would expose fabric underlay loopbacks and VXLAN Tunnel Endpoints (VTEPs) directly to external WAN traffic.
- Notice it: `show network-instance default interface` lists `ethernet-1/3.0`, or `wan1` can ping `10.255.0.1`.
- Stop it: bind every external handoff strictly to its tenant `ip-vrf` and verify `default` holds only fabric links and loopbacks.

## Further consideration

1. Some small fabrics collapse the border role onto the spines ("border spine"). Why do medium and large fabrics almost always keep dedicated border leaves instead, especially regarding hardware Forwarding Information Base (FIB) profiles, VXLAN termination, and blast radius during WAN route churn?
2. How would you share a common Domain Name System (DNS) subnet from a `shared-services` IP-VRF into both `tenant-a` and `tenant-b` using Route Targets without letting `tenant-a` talk directly to `tenant-b`?

## Reference

- [RFC 9136 §3 & §4.4](https://www.rfc-editor.org/rfc/rfc9136#section-4.4): Interface-less IP-VRF-to-IP-VRF forwarding in EVPN
- [Nokia SR Linux 25.10 EVPN Configuration Guide](https://documentation.nokia.com/srlinux/): Border leaf `ip-vrf` and `vxlan-interface` configuration
- [RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364#section-10): BGP/MPLS IP Virtual Private Networks (VPNs)
- [RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348#section-4.3): Virtual eXtensible Local Area Network (VXLAN)
