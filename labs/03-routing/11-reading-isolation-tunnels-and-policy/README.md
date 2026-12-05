# VRFs, tunnels and policy-based routing

Standard Internet Protocol (IP) forwarding makes two strong assumptions: every router keeps **one** routing table for all interfaces, and every forwarding decision depends **only** on the packet's destination IP address. Real networks break both assumptions regularly—when two tenants reuse the same private addresses, when private traffic must cross an unaware transit network, or when business policy requires steering traffic by source or protocol. This lesson explains Virtual Routing and Forwarding (VRF), IP tunneling, and Policy-Based Routing (PBR) before you build them in the next three labs.

## Multiple routing tables: VRFs and VRF-lite

Private IPv4 address blocks (Request for Comments (RFC) 1918: `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`) are reused everywhere. When a service provider connects two customers—or a company acquires a partner—both frequently use `192.168.1.0/24`. A single routing table cannot hold two conflicting destinations for `192.168.1.0/24`; the router would have no way to know which customer owns `192.168.1.10`.

A **Virtual Routing and Forwarding (VRF)** instance solves this by slicing one physical router into multiple independent virtual routers. Each VRF has its own Routing Information Base (RIB), its own Forwarding Information Base (FIB), and a dedicated set of interfaces (and subinterfaces). When a packet arrives on an interface bound to VRF `blue`, the router looks up the destination *only* inside `blue`'s FIB. Traffic can never cross into VRF `red`, even if both use identical IP addresses.

### Extending VRFs across routers: VRF-lite

Because a VRF is local to one router and the IP header carries no VRF identifier, carrying multiple VRFs across a shared router-to-router cable requires tagging each VRF on the wire. **VRF-lite** uses **Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual Local Area Network (VLAN)** tags on subinterfaces: for example, VLAN `10` carries VRF `red` and VLAN `20` carries VRF `blue`. Each router binds subinterface `.10` to VRF `red` and `.20` to VRF `blue`.

```mermaid
flowchart LR
  R1R["r1 VRF red"] ---|"VLAN 10"| R2R["r2 VRF red"]
  R1B["r1 VRF blue"] ---|"VLAN 20"| R2B["r2 VRF blue"]
```

VRF-lite requires no extra control-plane protocol—just VRFs, VLANs, and normal routing inside each VRF. Its limitation is scale: `N` tenants across `M` hops require `N × M` subinterfaces and routing configurations on every transit link. Large service providers solve that scaling wall with Border Gateway Protocol / Multiprotocol Label Switching (BGP/MPLS) Layer 3 Virtual Private Networks (L3VPNs, RFC 4364), which keep VRFs only at the edges and carry a label across an unaware core.

### Management VRFs and route leaking

- **Management VRF:** keeping the router's management interface (Secure Shell (SSH), monitoring, Dynamic Host Configuration Protocol (DHCP) default route) in its own `mgmt` VRF ensures tenant traffic can never leak into management networks and a broken tenant routing table can never lock operators out of the router.
- **Route leaking:** when a tenant in VRF `red` must reach a shared service (such as an update server) in VRF `shared`, operators explicitly **leak** routes in *both* directions: `red` installs a route to `shared`'s prefix with a next hop in `shared`, and `shared` installs a return route to `red`'s prefix with a next hop in `red`.
- **The overlap limit:** route leaking works only for non-overlapping prefixes. If both `red` and `blue` use `192.168.1.0/24` and both are leaked into `shared`, `shared` now has two identical routes for `192.168.1.0/24` pointing to different VRFs. Return packets from the shared server cannot tell `red`'s `192.168.1.10` from `blue`'s `192.168.1.10`. Solving that requires renumbering or **Network Address Translation (NAT)** at the VRF boundary.

## Tunnels: encapsulation across an unaware core

Sometimes two sites need to exchange private IPv4—or IPv6—packets across an Internet Service Provider (ISP) that only forwards public IPv4. A **tunnel** solves this by **encapsulation**: the ingress tunnel endpoint wraps the entire original packet inside a new **outer** IP packet addressed from the local endpoint's public IP to the remote endpoint's public IP. Transit routers read only the outer header and forward it normally. The egress endpoint strips the outer header and forwards the original **inner** packet.

### GRE versus IP-in-IP

Two classic IP tunneling protocols illustrate the design trade-off:

- **Generic Routing Encapsulation (GRE)** (RFC 2784): prepends a 20-byte outer IPv4 header with IP protocol `47`, followed by a 4-byte GRE header whose 16-bit **Protocol Type** field uses standard EtherTypes (`0x0800` for IPv4, `0x86DD` for IPv6, `0x8847` for MPLS). Because it identifies the inner payload, a single GRE tunnel can carry IPv4, IPv6, and multicast simultaneously across an IPv4-only core. Optional RFC 2890 extensions add 4 bytes each for a checksum, a 32-bit key (a tunnel identifier, not encryption), or a sequence number.
- **IP-in-IP** (RFC 2003): prepends only a 20-byte outer IPv4 header with IP protocol `4` ("IPv4 inside"), with no extra tunnel header. It saves 4 bytes per packet, but can carry *only* IPv4.

```figure
type: stack
title: A packet inside a GRE tunnel (RFC 2784), outermost header first
layers:
  - {name: Outer IPv4, bytes: 20, note: "protocol 47", about: "Added by the tunnel entrance; source and destination are the tunnel endpoints"}
  - {name: GRE, bytes: 4, note: "Protocol Type 0x0800", about: "Generic Routing Encapsulation header: names the inner protocol"}
  - {name: Inner packet, note: "the original packet", about: "The packet that entered the tunnel, unchanged", highlight: true}
```

| Protocol | Outer IP protocol | Header overhead | Inner Maximum Transmission Unit (MTU) on 1,500-byte link | Supported payloads |
|---|---|---|---|---|
| **GRE** (RFC 2784) | `47` | 20 + 4 = 24 bytes | 1,476 bytes | IPv4, IPv6, MPLS, Ethernet |
| **IP-in-IP** (RFC 2003) | `4` | 20 bytes | 1,480 bytes | IPv4 only |

Because the ingress router sets a fresh outer **Time to Live (TTL)** (typically `64`), transit ISP hops decrement only the outer TTL. To the inner packet—and to `traceroute` between the two offices—the entire ISP collapses into a single logical hop.

### Two classic tunnel failures: MTU overhead and recursive routing

1. **MTU shrinkage and Path MTU Discovery (PMTUD) black holes (RFC 4459):** every encapsulating header reduces the available payload size. Over a 1,500-byte Ethernet path, GRE leaves only 1,476 bytes; if any transit link along the ISP path has a 1,400-byte MTU, the effective GRE inner MTU drops to `1,400 − 24 = 1,376` bytes. If a router drops oversized outer packets and its Internet Control Message Protocol (ICMP) Fragmentation Needed (Type `3`, Code `4`, RFC 1191) or IPv6 Packet Too Big (Type `2`) error is filtered, large Transmission Control Protocol (TCP) transfers hang silently while small pings succeed.
2. **Recursive routing failure:** a tunnel's outer destination must *always* be reachable via the physical underlay (the ISP). If a summary static route or a routing protocol running over the tunnel advertises the remote endpoint's public IP *through the tunnel itself*, the router encapsulates a packet, looks up the outer destination, finds the tunnel again, and loops. Modern kernels detect this loop and immediately drop the packets.

Modern data-center and service-provider overlays—such as Virtual Extensible LAN (VXLAN, RFC 7348) and Segment Routing over IPv6 (SRv6, RFC 8986)—are built on the exact same encapsulation foundation and inherit both the MTU cost and the underlay-separation rule.

## Policy-Based Routing (PBR): overriding the routing table

Even with VRFs and tunnels, normal forwarding still asks only: "where is this packet going?" **Policy-Based Routing (PBR)** intercepts packets **as they arrive on an ingress interface** and evaluates an ordered list of match/set rules *before* consulting the main FIB.

```mermaid
flowchart TD
  P["Packet arrives on ingress interface"] --> R1{"Matches rule 1<br/>(e.g., local destination)?"}
  R1 -->|yes| M["Lookup main routing table"]
  R1 -->|no| R2{"Matches rule 2<br/>(e.g., src prefix or UDP)?"}
  R2 -->|yes| N["Forward via policy next hop<br/>(separate policy table)"]
  R2 -->|no| M
```

Rules can match source IP prefix, destination IP prefix, IP protocol (such as User Datagram Protocol (UDP) versus TCP), or Differentiated Services Code Point (DSCP) markings, and steer matching traffic to a specific next hop—for example, sending Customer B's traffic out ISP B while Customer A uses ISP A, or routing real-time UDP traffic over a low-latency link.

### Why operators treat PBR with caution

PBR is powerful, yet notoriously difficult to operate for four reasons:

- **The routing table no longer tells the whole truth:** checking the main RIB shows the default exit, hiding the policy rule and separate forwarding table that actually steer matching packets.
- **Tromboning:** a broad rule matching `src-ip 192.168.3.0/24` without first exempting local subnets catches east-west traffic destined for another local customer, sending it out to an ISP and back again. Operators must place explicit exemption rules (lowest sequence numbers first) ahead of the steering rule.
- **Next-hop failure and return-path asymmetry:** good PBR implementations track the policy next hop and fall back to the main table if it dies, but if return traffic from the Internet still arrives via the failed ISP, failover remains broken.
- **Protocol-dependent troubleshooting:** when a policy steers UDP differently from ICMP, `ping` and default UDP `traceroute` take completely different paths, misleading anyone who does not check which protocol their diagnostic tool sent.

## What goes wrong and how you'd see it

- **Overlapping subnets in one VRF:** routers reject configuring two interfaces with the same subnet in one VRF, or leaking two identical tenant subnets into one shared VRF creates random Equal-Cost Multi-Path (ECMP) blackholing of return traffic.
- **Unencrypted tunnels:** GRE and IP-in-IP provide **zero** confidentiality or authentication; any on-path observer can read inner packets and spoofed outer headers can inject traffic unless wrapped in IPsec/WireGuard and protected by ingress filtering.
- **Recursive tunnel loop:** adding a prefix that covers the tunnel's remote public IP causes tunnel transmit error/collision counters to climb and all tunnel traffic to stop immediately.
- **PBR source spoofing:** because PBR trusts the packet's source IP, a host in Customer A spoofing Customer B's IP gains Customer B's exit unless ingress source-address filtering is enforced.

## Check your understanding

1. Two tenants both use `192.168.1.0/24` and connect through one router to a shared update server in VRF `shared`. Why does leaking both tenants into `shared` break connectivity?

   <details class="deeper"><summary>Answer</summary>

   VRF `shared` receives two routes for `192.168.1.0/24` pointing to different tenant VRFs. When the server replies to `192.168.1.10`, the router cannot tell which tenant sent the request and hashes return traffic inconsistently, breaking at least one tenant.

   </details>

2. A GRE tunnel runs between two routers across an ISP path whose narrowest link has an MTU of 1,400 bytes. What is the largest inner IPv4 packet that crosses the tunnel without fragmentation?

   <details class="deeper"><summary>Answer</summary>

   1,376 bytes: 1,400 bytes minus 20 bytes for the outer IPv4 header and 4 bytes for the GRE header.

   </details>

3. Why does adding `10.0.2.0/24` routed via `gre1` immediately kill a GRE tunnel whose remote endpoint is `10.0.2.1`?

   <details class="deeper"><summary>Answer</summary>

   Longest-prefix match selects the `/24` over the underlay route to the ISP, pointing the tunnel's outer destination (`10.0.2.1`) back into `gre1` itself—a recursive routing loop.

   </details>

4. Customer A has a PBR rule sending UDP traffic out ISP B while TCP and ICMP use ISP A. An engineer runs `ping` (which succeeds via ISP A) and default Linux `traceroute` (which takes ISP B). Why did the two tools disagree?

   <details class="deeper"><summary>Answer</summary>

   `ping` sends ICMP Echo packets, which miss the UDP PBR rule and follow the main routing table (ISP A). Default Linux `traceroute` sends UDP probes, which match the PBR rule and exit via ISP B.

   </details>

## Where you'll see this

- `routing-vrf-lite`: creating VRFs, 802.1Q VRF-lite subinterfaces, management VRFs, and route leaking.
- `routing-tunnels`: GRE for IPv4 and IPv6, IP-in-IP MTU comparison, and recursive routing failure.
- `routing-pbr`: source-based and protocol-based PBR, tromboning, and next-hop tracking.
- `routing-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
