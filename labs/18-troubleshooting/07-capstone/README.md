# Putting it together: a multi-protocol incident

## Before you start

Finish `tshoot-method`, `tshoot-mtu-blackholes`, and `tshoot-asymmetry-ecmp` first (along with
their reading lessons). This final lab combines an Interior Gateway Protocol (IGP) underlay,
Internal and External Border Gateway Protocol (iBGP and eBGP) routing, a Generic Routing
Encapsulation (GRE) overlay, and a constrained Maximum Transmission Unit (MTU) core in one
incident—with nothing given away.

## Scenario

After a core maintenance window, headquarters (`site1`) lost connectivity to both the external
partner service (`ext` in Autonomous System (AS) `65002`) and the data center (`site2`). The
enterprise backbone (`AS 65001`) runs Open Shortest Path First (OSPF) area 0 across two edge
routers (`pe1` and `pe2`) and two core routers (`p1` and `p2`). `p1` and `p2` also act as iBGP
Route Reflectors (RRs) for `pe1` and `pe2`, while `pe2` peers over eBGP with `isp` (`AS 65002`).
Site-to-site traffic from `site1` to `site2` rides over a GRE overlay tunnel (`gre1`) anchored on
`pe1` and `pe2`'s loopbacks.

The core links `p1`–`pe2` and `p2`–`pe2` have a **fixed 1420-byte MTU** that you cannot raise.
Everything else in `AS 65001` is yours to inspect and repair. Work from the bottom of the protocol
stack upward until `site1` reaches both `ext` (Hypertext Transfer Protocol (HTTP)) and `site2`
(ping and bulk Transmission Control Protocol (TCP) transfers).

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `site1` | Headquarters host | — | eth1 `192.168.1.10/24` (gw `192.168.1.1`) |
| `pe1` | AS 65001 edge (FRR) | `10.255.0.1/32` | eth1 `192.168.1.1/24`; eth2 `10.0.1.0/31` → p1; eth3 `10.0.2.0/31` → p2; gre1 `10.0.10.0/31` → pe2 |
| `p1` | AS 65001 core / RR (FRR) | `10.255.0.2/32` | eth1 `10.0.1.1/31` → pe1; eth2 `10.0.3.0/31` → pe2 (**MTU 1420**) |
| `p2` | AS 65001 core / RR (FRR) | `10.255.0.3/32` | eth1 `10.0.2.1/31` → pe1; eth2 `10.0.4.0/31` → pe2 (**MTU 1420**) |
| `pe2` | AS 65001 border (FRR) | `10.255.0.4/32` | eth1 `10.0.3.1/31` → p1 (**MTU 1420**); eth2 `10.0.4.1/31` → p2 (**MTU 1420**); eth3 `192.168.2.1/24` → site2; eth4 `10.0.5.0/31` → isp; gre1 `10.0.10.1/31` → pe1 |
| `isp` | AS 65002 upstream (FRR) | `10.255.0.5/32` | eth1 `10.0.5.1/31` → pe2; eth2 `192.168.4.1/24` → ext |
| `site2` | Data center host | — | eth1 `192.168.2.10/24` (gw `192.168.2.1`) |
| `ext` | External partner server | — | eth1 `192.168.4.10/24` (gw `192.168.4.1`) |

## Concepts for this lab

### Layered protocol dependencies

In a multi-protocol network, higher layers cannot converge while a lower layer is broken. Trying to
debug BGP or a GRE tunnel before the IGP underlay carries loopbacks wastes time on downstream
symptoms. Always triage a multi-protocol outage in dependency order, confirming each layer before
moving up:

```mermaid
flowchart TD
  U["1. IGP Underlay (OSPF)<br/>Loopback reachability & ECMP"] --> B["2. BGP Control Plane<br/>iBGP RRs, eBGP & route installation"]
  B --> O["3. Overlay Tunnel (GRE)<br/>Encapsulation & end-to-end reachability"]
  O --> D["4. Data Plane & MTU<br/>PMTUD & bulk TCP transfers"]
```

1. **IGP underlay (OSPF, Request for Comments (RFC) 2328):** carries router loopbacks
   (`10.255.0.1/32` through `10.255.0.4/32`) and builds Equal-Cost Multi-Path (ECMP) routes across
   `p1` and `p2`. Two OSPF routers form a `Full` adjacency only when both ends of a link are active
   (not passive) and send and receive Hellos. A Hello is accepted only if area ID and
   authentication match (RFC 2328 §8.2), and the subnet mask (except on point-to-point links),
   Hello and Dead intervals and stub flag all agree (§10.5). Interface MTU is compared later, in the
   Database Description exchange (§10.6). Network type isn't checked, but a mismatch still breaks
   the adjacency or the routes it produces.
2. **BGP control plane (RFC 4271, RFC 4456):** `pe1` and `pe2` peer over iBGP with route
   reflectors `p1` and `p2` using their loopbacks, while `pe2` peers over eBGP with `isp`. For a
   BGP-learned prefix to enter a router's Routing Information Base (RIB) and Forwarding Information
   Base (FIB), the session must be `Established`, policy must accept the prefix (RFC 8212 on eBGP),
   the `AS_PATH` must be loop-free, and the route's `NEXT_HOP` attribute must be **recursively
   reachable** in the local routing table (RFC 4271 §9.1.2.1). A BGP route whose next hop cannot be
   resolved stays in the BGP table marked `inaccessible` and is never selected as best (`*>`).
3. **GRE overlay (RFC 2784):** wraps inner Internet Protocol version 4 (IPv4) packets inside outer
   IPv4 + GRE headers (IP protocol `47`, adding 24 bytes for standard GRE). Because GRE has no
   built-in keepalive handshake, a Linux GRE interface reports `UP` even when traffic is blackholed
   due to missing underlay routes, mismatched tunnel parameters, missing inner routes, or a packet
   filter blocking protocol `47`.
4. **Data plane and Path MTU Discovery (PMTUD, RFC 1191):** once small Internet Control Message
   Protocol (ICMP) pings cross the overlay, bulk TCP transfers send full-sized segments with the
   Don't Fragment (DF) bit set. Encapsulation overhead shrinks the inner packet budget below the
   smallest underlay MTU along the path; senders rely on ICMP Type 3 Code 4 (Fragmentation Needed)
   reaching them—unless the path MTU or TCP Maximum Segment Size (MSS) is sized to fit cleanly.

### Key diagnostic commands across the stack

Know what each tool tells you at every layer on FRRouting (FRR) and Linux:

- **Underlay:** `show ip ospf neighbor` (State `Full/-` means converged), `show ip ospf interface
  [<name>]` (shows area, network type, state, cost, MTU and neighbor counts per interface), and `show ip route <prefix>`
  (checks whether multiple `*` ECMP next hops are installed in the kernel FIB).
- **BGP:** `show bgp ipv4 unicast summary` (`State/PfxRcd` numeric means `Established`) and `show
  bgp ipv4 unicast <prefix>` (inspects `AS_PATH`, `NEXT_HOP`, and whether the prefix is marked
  `valid`/`best` or `inaccessible`).
- **Overlay:** `ip tunnel show` (lists tunnel mode, local/remote endpoints, and Time to Live (TTL)), `ip link
  show` (shows interface state and MTU), and `tcpdump -lni <iface> "proto 47"` (captures GRE
  packets on the underlay).
- **MTU and data plane:** `ip route flush cache && ping -M do -s <size> -c3 -W1 <dst>` (probes
  Path MTU with DF set), `ip route get <dst>` (shows any cached PMTU), `nft list ruleset` (shows
  active firewall tables, hooks, and counters), and `tcpdump -lni <iface> "icmp"`.

<details class="deeper"><summary>Going deeper: what a GRE interface can and can't tell you</summary>

A GRE header is only 4 bytes: a flags field saying whether optional checksum, key and sequence
fields follow, a version (always 0), and the protocol type of the inner packet, `0x0800` for IPv4
(RFC 2784 §2, with the key and sequence fields from RFC 2890). Nothing in it carries state, so
neither end knows whether the other exists. That's why the interface stays up whatever happens to
the path.

Some vendors add **GRE keepalives**: the router sends a GRE packet whose inner packet is addressed
back to itself, so the far end decapsulates it and routes it home. If enough of them go missing,
the tunnel is marked down. Linux has no such feature; use a routing protocol or Bidirectional
Forwarding Detection (BFD) inside the tunnel instead.

Counters still help. `ip -s link show <tunnel>` shows packets and errors in each direction. If the
outer route to the far endpoint points back into the tunnel itself (**recursive routing**), Linux
refuses to send and counts the drops as transmit errors (and collisions) rather than looping the
packet.

</details>

```on:pe1
show ip ospf neighbor
show bgp ipv4 unicast summary
```

```vendors
ios-xe:
  cmd: show ip ospf neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
junos:
  cmd: show ospf neighbor
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: show router ospf neighbor
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html#ai9j784lwf
```

```on:pe1
show ip route
```

```vendors
ios-xe:
  cmd: show ip route
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_pi/command/iri-cr-book/iri-cr-s1.html
```

## Part 1 — HQ can reach neither the partner nor the data center

### Why you start at the underlay

Both iBGP and `gre1` depend on `pe1` (`10.255.0.1/32`) and `pe2` (`10.255.0.4/32`) reaching each
other across the OSPF core (`p1` and `p2`). When the underlay is healthy, OSPF reaches `Full` on
all four core links and installs two equal-cost next hops on `pe1` for `10.255.0.4/32`.

```show
title: Healthy OSPF underlay with ECMP across p1 and p2
text: "Simulated. OSPF adjacencies on all four core links give pe1 two equal-cost paths to pe2's loopback."
simulate:
  - {from: pe1, to: p1, label: "OSPF Full", color: "#1c7ed6"}
  - {from: pe1, to: p2, label: "OSPF Full", color: "#1c7ed6", at: 0.4}
  - {from: p1, to: pe2, label: "OSPF Full", color: "#2b8a3e", at: 1.0}
  - {from: p2, to: pe2, label: "OSPF Full", color: "#2b8a3e", at: 1.4}
```

Reproduce the outage symptoms with **Symptom 1: site1 → ext (ICMP + HTTP)** and **Underlay check:
pe1 OSPF route to pe2 loopback** in **Tests**, or run directly on `pe1`:

```on:pe1
show ip ospf neighbor
show ip route 10.255.0.4/32
```

**Predict:** If `pe1` forms OSPF adjacencies with `p1` and `p2` yet has no route to `10.255.0.4/32`,
which links in the core must be missing OSPF adjacencies, and which commands let you compare OSPF
interface parameters on both ends of each link?

Inspect OSPF neighbors, interfaces, and running configuration across `p1`, `p2`, and `pe2` to find
every underlay fault preventing full ECMP convergence.

**Task 1.** Restore OSPF across the core so `pe1` has two equal-cost OSPF paths (`p1` and `p2`) to
`pe2`'s loopback (`10.255.0.4/32`).

Verify on `pe1` with `show ip route 10.255.0.4/32` (two OSPF next hops) and `ping 10.255.0.4` from
the Linux shell.

### What happened

Checking the underlay first avoided chasing downstream BGP and GRE alarms that could never recover
without loopback reachability. Comparing OSPF interface state across both ends of the broken core
links isolated each adjacency mismatch and restored redundant ECMP paths across `p1` and `p2`.

## Part 2 — HQ still can't reach the partner server

### Why BGP sessions can be Established while routes stay unusable

Once `pe1` and `pe2` reach each other's loopbacks, the iBGP sessions to route reflectors `p1` and
`p2` come up automatically. Even with every BGP session `Established`, `site1` still cannot reach
`ext` (`192.168.4.10`) if a prefix is filtered, never reflected, or fails BGP's best-path
validity checks (such as next-hop reachability).

```show
title: BGP route propagation from AS 65002 to pe1
text: "Simulated. isp advertises 192.168.4.0/24 to pe2, which propagates it through RRs p1 and p2 to pe1."
simulate:
  - {from: isp, to: pe2, label: "eBGP UPDATE 192.168.4.0/24", color: "#1c7ed6"}
  - {path: [pe2, p1, pe1], label: "iBGP UPDATE (via RR p1)", color: "#2b8a3e", at: 1.2}
  - {path: [pe2, p2, pe1], label: "iBGP UPDATE (via RR p2)", color: "#2b8a3e", at: 1.5}
```

Test `site1` → `ext` with **Symptom 1: site1 → ext (ICMP + HTTP)** and **BGP check: pe1 BGP table**
in **Tests**, or inspect the prefix on `pe1`:

```on:pe1
show bgp ipv4 unicast 192.168.4.0/24
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 192.168.4.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 192.168.4.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

**Predict:** When `pe1` receives a BGP prefix from a route reflector, what conditions must that
prefix satisfy in `show bgp ipv4 unicast 192.168.4.0/24` before FRR marks it best (`*>`) and
installs it into `show ip route`?

Inspect the BGP tables on `pe1`, `p1`, `p2`, and `pe2`—and check both directions (`site1` → `ext`
and `ext` → `site1`)—to find why `192.168.4.0/24` is not usable across `AS 65001`.

**Task 2.** Resolve the BGP routing fault so `site1` can reach `ext` (`192.168.4.10`) over both
ICMP and HTTP (`200`), without redistributing external transit links into OSPF.

Verify on `pe1` with `show bgp ipv4 unicast 192.168.4.0/24` (now marked `best` and installed in
`show ip route`) and on `site1` with `ping -c3 -W1 192.168.4.10` and
`curl -s -o /dev/null -w "%{http_code}\n" -m 3 http://192.168.4.10/`.

### What happened

Following the prefix past `show bgp summary` explained why `Established` sessions were not enough:
`pe1` had no entry for `192.168.4.0/24` at all, and the route reflectors held it as `invalid` with
an `inaccessible` next hop, so they reflected nothing. Fixing the BGP
next-hop handling at the AS border allowed `pe1`, `p1`, and `p2` to resolve the route through OSPF
and restored headquarters access to `ext`.

## Part 3 — HQ still can't ping the data center

### Why an overlay can fail over a healthy underlay

With OSPF and BGP healthy, `pe1` and `pe2` can ping each other's loopbacks cleanly—yet `site1`
still cannot ping `site2` (`192.168.2.10`) across the `gre1` overlay. Because GRE is stateless on
the wire, `ip -br link` shows `gre1` in state `UNKNOWN` with the `UP` and `LOWER_UP` flags set regardless of whether encapsulated packets actually
reach and decapsulate at the far end.

```show
title: Healthy GRE encapsulation between pe1 and pe2
text: "Simulated. pe1 wraps site1→site2 packets in GRE (10.255.0.1 → 10.255.0.4) and pe2 decapsulates them."
simulate:
  - {from: site1, to: pe1, label: "ICMP to 192.168.2.10", color: "#e8590c"}
  - {path: [pe1, p1, pe2], label: "GRE (10.255.0.1 → 10.255.0.4)", color: "#1c7ed6", at: 0.9}
  - {from: pe2, to: site2, label: "decapsulated ICMP", color: "#2b8a3e", at: 2.3}
```

Test `site1` → `site2` with a ping from `site1`:

```bash on:site1
ping -c2 -W1 192.168.2.10
```

**Predict:** If you capture GRE (`proto 47`) on the core links and inspect the tunnel configuration
and routing tables on both `pe1` and `pe2`, how will you tell whether packets are never
encapsulated, dropped in transit, or rejected on arrival at the far tunnel endpoint?

Compare `ip tunnel show`, `ip route`, and `tcpdump -lni <iface> "proto 47"` across `pe1` and `pe2`
to isolate where the encapsulated packets stop.

**Task 3.** Repair the `gre1` overlay tunnel so `site1` (`192.168.1.10`) can ping `site2`
(`192.168.2.10`) with 0% packet loss.

Verify on `site1` with `ping -c3 -W1 192.168.2.10`.

### What happened

Because GRE has no keepalive or session handshake, an overlay interface can appear `UP` while
silently discarding traffic. Comparing tunnel configuration and `proto 47` captures across both
head-ends against the underlay loopback plan isolated the overlay fault immediately.

## Part 4 — Pings to the data center work, but bulk transfers stall

### Why ping works while bulk transfers still stall

Even after `site1` pings `site2` with 0% loss, a bulk TCP transfer across `gre1` stalls completely.
Remember that the core links `p1`–`pe2` and `p2`–`pe2` have a fixed **1420-byte MTU**, and GRE adds
24 bytes of outer IPv4 + GRE header. Any inner packet too large to fit inside that encapsulated
budget cannot cross the core unfragmented when `DF = 1`.

```show
title: Healthy overlay PMTUD across the 1420-byte core
text: "Simulated. In a healthy overlay, pe1 itself answers an oversized DF packet with ICMP Frag Needed, so TCP shrinks to fit the overlay."
simulate:
  - {from: site1, to: pe1, label: "Oversized packet (DF=1)", color: "#e8590c"}
  - {from: pe1, to: site1, label: "ICMP Frag Needed", color: "#c92a2a", at: 1.0}
  - {path: [site1, pe1, p1, pe2, site2], label: "Sized GRE (<=1420 B)", color: "#2b8a3e", at: 2.8}
```

Reproduce the remaining symptom with **Symptom 2: site1 → site2 (ping + bulk transfer)** in
**Tests**, or test directly with a DF ping from `site1`:

```bash on:site1
ip route flush cache
ping -M do -s 1450 -c3 -W1 192.168.2.10
```

**Predict:** When `site1` sends a 1478-byte DF packet toward `site2` over `gre1`, what must happen
at each hop along the forward and return paths for `site1` to discover the true overlay Path MTU?
Where could the ICMP Fragmentation Needed message be blocked or miscalculated?

Trace the DF ping and ICMP errors hop by hop with `tcpdump`, check the tunnel MTU on `gre1`, and
inspect `nftables` rules along the path.

**Task 4.** Restore bulk TCP transfers from `site1` to `site2` over `gre1` (`iperf3 -c 192.168.2.10
-t 3 -b 5M`) while keeping the core links `p1`–`pe2` and `p2`–`pe2` at MTU `1420`.

Verify on `site1` with `ip route flush cache && iperf3 -c 192.168.2.10 -t 3 -b 5M` and confirm
`ip route get 192.168.2.10` caches the smaller Path MTU.

### What happened

Even with the underlay, BGP, and GRE tunnel all up, a data-plane MTU fault prevented Path MTU
Discovery from informing `site1` of the overlay's true payload budget across the 1420-byte core.
Restoring the ICMP feedback loop and aligning the overlay MTU let TCP resize its segments and
completed the incident recovery. Write a full six-part post-incident report (symptom, timeline,
root causes, evidence, fixes, and prevention) covering all four layers.

## Implementation notes

- **Recursive BGP next-hop resolution in FRR:** When a BGP route's next hop resolves to an internal
  loopback reachable via OSPF ECMP, FRR installs all equal-cost underlay next hops into the Linux
  kernel Forwarding Information Base (FIB).
- **Stateless GRE interfaces in Linux:** `ip tunnel` GRE interfaces report `UNKNOWN`/`UP` state
  regardless of whether the remote peer is reachable or configured identically; verifying
  end-to-end overlay health requires testing data-plane traffic or running an overlay routing
  protocol or Bidirectional Forwarding Detection (BFD) inside the tunnel.
- **Router-originated versus forwarded ICMP errors:** On a Linux router, ICMP errors forwarded from
  another router traverse the `forward` hook in `nftables`, whereas ICMP errors locally originated
  by the router itself traverse the `output` hook.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tshoot-capstone
```

The **Baseline** check must remain green alongside Tasks 1–4.

## Further consideration

1. For each fault you found, what automated pre-change and post-change verification check would
   have caught it before the maintenance window closed?
2. The fault in Part 2 had more than one possible fix. Which fixes did you consider, and why is the
   one you chose generally preferred in a production AS?
3. If `pe1` and `pe2` ran an IGP or BFD inside `gre1`, how would that change both fault detection
   and the risk of recursive routing loops?
4. When a post-incident review finds four independent mistakes from one maintenance window, what
   operational changes prevent the same class of multi-layer outage from happening again?

## Reference

- [RFC 792](https://www.rfc-editor.org/rfc/rfc792): Internet Control Message Protocol (ICMP)
- [RFC 1191 §3–§4](https://www.rfc-editor.org/rfc/rfc1191#section-3): Path MTU Discovery (IPv4)
- [RFC 2328 §10](https://www.rfc-editor.org/rfc/rfc2328#section-10): OSPF Version 2 neighbor state machine and interface matching
- [RFC 2784 §2](https://www.rfc-editor.org/rfc/rfc2784#section-2): Generic Routing Encapsulation (GRE)
- [RFC 2890](https://www.rfc-editor.org/rfc/rfc2890): key and sequence number extensions to GRE
- [RFC 4271 §9.1.2.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2.1): BGP-4 route resolvability condition
- [RFC 4456](https://www.rfc-editor.org/rfc/rfc4456): BGP Route Reflection
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212): Default External BGP (EBGP) Route Propagation Behavior without Policies
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): BGP route reflection and next-hop resolution
- [FRR OSPF documentation](https://docs.frrouting.org/en/latest/ospfd.html): OSPF neighbor and interface diagnostics
- [RFC 2784 §2](https://www.rfc-editor.org/rfc/rfc2784#section-2): the GRE header
- [RFC 2328 §8.2, §10.5, §10.6](https://www.rfc-editor.org/rfc/rfc2328#section-10.5): Hello and Database Description checks
- [Linux ip_tunnel.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/ip_tunnel.c): a tunnel route that points into itself is dropped and counted
