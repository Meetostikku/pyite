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

Spines in a Clos fabric are intentionally stateless: they carry only underlay `/31` links and leaf loopbacks, with zero Virtual Extensible LAN (VXLAN) tunnels, zero tenant IP-VRFs, and zero external routing tables. Plugging a WAN router directly into a spine would break that clean separation in three ways. First, high-radix spine switches are optimized for fast underlay forwarding rather than VXLAN termination and deep external Forwarding Information Base (FIB) tables. Second, external Wide Area Network (WAN) route churn or a misconfigured peering on a spine increases the blast radius across the entire data center. Third, scaling external bandwidth is far simpler with dedicated **border leaves**: you add another pair of border leaves (`border1`, `border2`) without touching spine architecture.

A **border leaf** (`border1`) connects to the spines exactly like a compute leaf, terminates the tenant's **IP-VRF** (`tenant-a`, Layer 3 (L3) VNI `50000`), and hands off plain Internet Protocol version 4 (IPv4) routing over a dedicated link or subinterface (`ethernet-1/3.0`, `10.0.100.0/31`) to `wan1`—a design called **VRF-lite**. In multi-tenant deployments, a border leaf simply uses one Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual LAN (VLAN) subinterface per tenant IP-VRF on the WAN trunk, keeping every tenant isolated end to end. Because `border1` decapsulates VXLAN and routes inside `tenant-a`, `wan1` sees an ordinary IPv4 External Border Gateway Protocol (eBGP) peer and never needs to support VXLAN, EVPN, or Multiprotocol Label Switching (MPLS) VPN signaling.

Compared to MPLS Inter-AS Option B—where the WAN router itself must speak EVPN or VPNv4 and share Route Targets with the data center—VRF-lite draws a clean administrative boundary at the border leaf. Any external router, carrier handoff, or next-generation firewall that speaks plain IPv4 eBGP can connect directly to `border1` without exposing internal EVPN control-plane attributes.

### How `border1` joins `tenant-a` via EVPN Route Type 5

Configuring `vxlan1.500` (`type routed`, L3 VNI `50000`), `ip-vrf tenant-a`, `bgp-evpn` (`evi 500`), and `bgp-vpn` (`target:65500:50000`) joins `border1` into `tenant-a`'s Request for Comments (RFC) 9136 §4.4.1 Interface-less IP-VRF-to-IP-VRF domain. Notice that `border1` does not host `vlan10`, `irb0.10`, or any local servers in `tenant-a`—it participates purely at Layer 3 using the shared L3 VNI `50000`.

Because `border1`'s loopback Internal Border Gateway Protocol (iBGP) EVPN sessions to `spine1` and `spine2` are already established, `border1` already receives `leaf1`'s EVPN Route Type 5 for `192.168.10.0/24` (tagged with Route Target `target:65500:50000`, L3 VNI `50000`, `leaf1`'s Router's MAC (RMAC), and BGP Next Hop `10.255.0.11`). The moment `ip-vrf tenant-a` configures matching `import-rt target:65500:50000`, SR Linux installs `192.168.10.0/24` into `border1`'s `tenant-a` routing table as `indirect/vxlan`, while keeping the WAN link `10.0.100.0/31` strictly inside `tenant-a` and completely isolated from the `default` underlay table.

Once external routing comes up in lab 2, every north-south packet follows a two-stage data-plane path: `leaf1` routes `h1`'s packet inside `ip-vrf tenant-a` and encapsulates it in VXLAN L3 VNI `50000` (outer destination `10.255.0.12`, inner destination `border1`'s RMAC); the spines route the outer IPv4 packet to `border1`; and `border1` strips VXLAN, performs a Layer 3 lookup inside `tenant-a`, and transmits a plain unencapsulated Ethernet and IPv4 packet out `ethernet-1/3.0` to `wan1`.

This same border-leaf pattern scales effortlessly across dozens of tenants in a production fabric. Each tenant gets its own `ip-vrf`, its own L3 VNI and Route Target (for example `target:65500:50000` for `tenant-a` and `target:65500:50001` for `tenant-b`), and its own VLAN-tagged VRF-lite subinterface toward `wan1` or a dedicated security firewall—keeping every tenant's north-south routing table and external peering policy strictly isolated from every other tenant and from the fabric underlay.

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
