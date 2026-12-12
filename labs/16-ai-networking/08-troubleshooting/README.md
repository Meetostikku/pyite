# AI fabric troubleshooting

## Before you start

Finish `ai-cluster-fabrics`, `ai-ecmp-elephant-flows`, `ai-congestion-ecn` and `ai-fabric-failover`. This lab combines the same leaf-spine architecture, unnumbered peering, multipath hashing, and queue diagnostics without telling you what broke.

## Scenario

You operate a two-spine, two-leaf Artificial Intelligence (AI) back-end fabric carrying Graphics Processing Unit (GPU) training traffic between `gpu1` and `gpu2`. After a maintenance window, training step times jumped and four tickets landed in your queue:

1. **Ticket 1 (Platform team):** "Cross-rail redundancy dropped in half after spine maintenance, and failover protection is degraded."
2. **Ticket 2 (Training team):** "Even when both spines are up, parallel multi-stream transfers from `gpu1` to `gpu2` all funnel through one spine instead of spreading across both."
3. **Ticket 3 (Storage & collectives team):** "Small health-check pings between `gpu1` and `gpu2` succeed every time, yet full-size 1,500-byte unfragmented frames fail to arrive."
4. **Ticket 4 (Performance team):** "Under burst load toward `gpu2`, telemetry shows early packet drops and Transmission Control Protocol (TCP) retransmissions instead of congestion marks, even though both GPU hosts have congestion notification enabled."

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `spine1` | Spine 1 (Autonomous System (AS) 65100) | `10.255.0.101/32` | eth1 unnumbered → `leaf1`; eth2 unnumbered → `leaf2` |
| `spine2` | Spine 2 (AS 65100) | `10.255.0.102/32` | eth1 unnumbered → `leaf1`; eth2 unnumbered → `leaf2` |
| `leaf1` | Rail 0 leaf (AS 65001) | `10.255.0.1/32` | eth1 unnumbered → `spine1`; eth2 unnumbered → `spine2`; eth3 `192.168.1.1/24` → `gpu1` |
| `leaf2` | Rail 1 leaf (AS 65002) | `10.255.0.2/32` | eth1 unnumbered → `spine1`; eth2 unnumbered → `spine2`; eth3 `192.168.2.1/24` → `gpu2` |
| `gpu1` | GPU server 1 (host) | — | eth1 `192.168.1.10/24` → `leaf1` |
| `gpu2` | GPU server 2 (host) | — | eth1 `192.168.2.10/24` → `leaf2` |

The signed-off fabric design:

| Requirement | Expected state |
|---|---|
| Underlay routing | Border Gateway Protocol (BGP) unnumbered over Internet Protocol version 6 (IPv6) link-local (Request for Comments (RFC) 8950) on all four leaf-to-spine links, with `maximum-paths 2` |
| Fast failover | Bidirectional Forwarding Detection (BFD) (`fabric`, 100 milliseconds (ms) × 3) Up on every fabric link |
| Load distribution | Equal-Cost Multi-Path (ECMP) 5-tuple hashing across both spines on both leaves |
| Frame size | 1,500-byte Maximum Transmission Unit (MTU) on both GPU hosts; every interface on the path carries a full 1,500-byte packet (the leaf–spine links and leaf ports run at 9,500 bytes) |
| Congestion signalling | Explicit Congestion Notification (ECN) enabled on both GPU hosts, and Random Early Detection (RED) with ECN marking under the 8 megabits per second (Mbit/s) Hierarchy Token Bucket (HTB) shaper on `leaf2` `eth3` |

## Concepts for this lab

**Isolating AI fabric faults by layer.** On an AI back-end network, "ping works" never proves the fabric is healthy. Because synchronized collectives such as all-reduce wait at a global barrier for the slowest GPU, a single degraded uplink, unbalanced hash, narrowed path, or early packet drop turns one flow into a cluster-wide straggler. Work each ticket systematically: reproduce the symptom in **Tests**, compare live state against the signed-off design table, check *both* ends of every link and *every* hop along the path before changing anything, fix one cause at a time, and re-run the test to confirm recovery. For protocol deep dives, refer to `ai-reading-collectives-and-rails`, `ai-reading-ecmp-and-load-balancing`, and `ai-reading-lossless-ethernet-ecn-dcqcn`.

**1. Link and control plane (BGP unnumbered + BFD).** Four layers stack on every fabric cable. First, the Layer 1/Layer 2 link must be up on both ends. Second, routers exchange IPv6 Neighbor Discovery Router Advertisements (RFC 4861) to learn each peer's `fe80::` link-local address. Third, BGP unnumbered (RFC 8950) opens a TCP port `179` session over those link-local addresses and advertises Internet Protocol version 4 (IPv4) prefixes with IPv6 link-local next hops. Fourth, BFD (RFC 5880) exchanges User Datagram Protocol (UDP) port `3784` probes every 100 ms (`detect-multiplier 3`, 300 ms detection) to verify live forwarding.

In `show bgp ipv4 unicast summary`, a healthy peer shows a numeric prefix count in `State/PfxRcd`; a word such as `Active`, `Connect`, or `Idle` means the session is not Established. In `show bfd peers brief`, every fabric uplink should report `up`. Because a link has two ends and each reports its own view, always inspect `show interface brief` on both devices.

**2. Multipath forwarding (Routing Information Base (RIB) vs Forwarding Information Base (FIB) hashing).** Installing ECMP routes and spreading flows across them are two distinct steps. Seeing two active `*` nexthops in `show ip route` proves the control plane installed both spines in the RIB and FIB, but it does *not* prove the data plane distributes parallel flows between two hosts across both uplinks.

Under per-flow hashing (RFC 2991), a router hashes selected packet header fields so every packet of a stream stays in order; which fields feed that hash determines whether parallel streams between the same two IP addresses share one uplink or spread across all of them. Probing `ip route get <dst> from <src> iif <in-iface> ipproto tcp sport <p> dport 5201` across several source ports asks the Linux forwarding plane which egress device it would actually pick for each 5-tuple, exposing any mismatch between installed nexthops and actual flow spread.

**3. Path frame size, DF probing, and Path MTU Discovery (PMTUD) (RFC 1191).** A default 84-byte ping (`56` bytes payload + `8` bytes Internet Control Message Protocol (ICMP) header + `20` bytes IPv4 header) crosses any link whose MTU is at least 84 bytes, completely hiding a narrowed interface. Testing with `ping -M do -s 1472` sets the IPv4 Don't Fragment (DF) bit on a full 1,500-byte packet (`1,472` + `8` + `20` = `1,500` bytes).

Any hop whose egress MTU is smaller than 1,500 bytes drops the frame and returns **ICMP Type 3 Code 4** (`Fragmentation Needed and DF Set`). The message comes from the router that could not forward the packet, so its source address names that router, and RFC 1191 §4 adds a Next-Hop MTU field carrying the smaller MTU. Checking `ip -br link show` on every hop along the path confirms each interface's configured MTU. Linux remembers a learned path MTU for 10 minutes by default (`net.ipv4.route.mtu_expires`, 600 seconds, in line with RFC 1191 §3's recommendation), so always run `ip route flush cache` before retesting.

**4. Queue behaviour and congestion signalling (ECN + RED, RFC 3168).** ECN is a two-sided contract between endpoints and switches. During the TCP handshake, both hosts negotiate ECN capability using the ECN-Echo (`ECE`) and Congestion Window Reduced (`CWR`) flags, then mark outgoing data packets ECN-Capable Transport (`ECT(0)` or `ECT(1)`) in the IP header's 2-bit ECN field.

At a congested egress queue, an Active Queue Management (AQM) algorithm such as RED tracks average queue depth against its minimum and maximum thresholds: below the minimum it forwards packets untouched, between the thresholds it acts on a random share of packets, and above the maximum it acts on every packet; when the real queue reaches its hard limit, it drops whatever arrives. In `tc -s qdisc show`, `Sent` tracks total bytes and packets forwarded, `marked` counts `ECT` packets forwarded with Congestion Experienced (`CE`) set so the receiver signals the sender to slow down, `early` counts packets RED chose to drop rather than mark (random and forced together), and `pdrop` counts drops at the hard limit. Comparing `marked` against `early` and `pdrop` under load shows immediately whether congestion signalling is operating end to end.

```mermaid
flowchart TD
  S["Reproduce ticket in Tests"] --> L1["1. Link, BGP & BFD state"]
  L1 --> L2["2. ECMP nexthops & hash lookup"]
  L2 --> L3["3. End-to-end 1500 B DF probe"]
  L3 --> L4["4. Queue counters under load"]
  L4 --> F["Fix one cause, retest"]
```

| Layer | Where to look | Diagnostic command |
|---|---|---|
| Link & control plane | leaves and spines | `show interface brief`, `show bgp ipv4 unicast summary`, `show bfd peers brief` |
| ECMP & hashing | `leaf1`, `leaf2` | `show ip route`, `ip route get ... sport ...` (vary the source port) |
| Path frame size | hosts, leaves, spines | `ping -M do -s 1472`, `ip -br link show` |
| Congestion signalling | hosts, `leaf2` | `sysctl net.ipv4.tcp_ecn`, `tc -s qdisc show dev eth3 parent 1:10` |

## Part 1 — Ticket 1: degraded fabric redundancy

### Restoring full leaf-spine capacity and BFD protection

```show
title: Healthy dual-spine unnumbered fabric
text: Simulated. The design expects both leaf1 uplinks Established in BGP with BFD Up.
start:
  ports:
    leaf1:eth1: {text: "BGP + BFD Up", tone: ok}
    leaf1:eth2: {text: "BGP + BFD Up", tone: ok}
simulate:
  - caption: Both spines maintain unnumbered eBGP sessions and 100 ms BFD probes with leaf1.
    send:
      - {from: leaf1, to: spine1, label: "BFD Up", color: "#1c7ed6"}
      - {from: leaf1, to: spine2, label: "BFD Up", color: "#1c7ed6"}
  - caption: leaf1 installs both spines in its FIB for 192.168.2.0/24.
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "ECMP path 1", color: "#2b8a3e"}
      - {path: [gpu1, leaf1, spine2, leaf2, gpu2], label: "ECMP path 2", color: "#2b8a3e", at: 0.2}
```

Reproduce the ticket with **Ticket 1 check: leaf1 BGP & BFD state** in **Tests**, then inspect interfaces and neighbors on both ends of any unhealthy link:

```on:leaf1
show bgp ipv4 unicast summary
show bfd peers brief
show interface brief
```

```vendors
ios-xe:
  cmd: |
    show bgp ipv4 unicast summary
    show bfd neighbors
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: |
    show bgp summary
    show bfd session
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
eos:
  cmd: |
    show bgp ipv4 unicast summary
    show bfd peers
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

**Predict:** `leaf1` has two uplinks. What should `show interface brief` and `show bgp ipv4 unicast summary` report for each on a healthy fabric, and what would you check next if one of them differs?

**Task 1.** Find why `leaf1` is missing full dual-spine peering and BFD protection, and restore both sessions to Established / Up.

**Close the ticket:** Record which node and interface caused the loss of redundancy, and how you verified both BGP and BFD recovered.

## Part 2 — Ticket 2: parallel flows pin to one spine

### Verifying multi-stream load distribution

```show
title: Expected multi-stream ECMP spread
text: Simulated. Parallel TCP streams with different ports should distribute across both spines.
simulate:
  - caption: Parallel streams from gpu1 to gpu2 carry distinct TCP source ports into leaf1.
    send:
      - {from: gpu1, to: leaf1, label: "4 parallel streams", color: "#1c7ed6"}
  - caption: leaf1 hashes each 5-tuple across both equal-cost spines so traffic shares both uplinks.
    send:
      - {path: [leaf1, spine1, leaf2, gpu2], label: "stream 1 → spine1", color: "#2b8a3e"}
      - {path: [leaf1, spine2, leaf2, gpu2], label: "stream 2 → spine2", color: "#1c7ed6", at: 0.2}
```

Make sure Ticket 1 is fixed first so both spines are in `leaf1`'s Forwarding Information Base (FIB). Then run **Ticket 2 test: four parallel flows gpu1 → gpu2 (6 s)** in **Tests** and probe how `leaf1` maps different TCP source ports across its uplinks:

```bash on:leaf1
for p in 41001 41002 41003 41004 41005 41006; do
  ip route get 192.168.2.10 from 192.168.1.10 iif eth3 ipproto tcp sport $p dport 5201
done
```

```vendors
ios-xe:
  cmd: show ip cef exact-route 192.168.1.10 192.168.2.10
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipswitch/command/isw-cr-book/isw-s1.html
junos:
  cmd: show route forwarding-table destination 192.168.2.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```

**Predict:** `show ip route 192.168.2.0/24` lists the nexthops the control plane installed. How do the `ip route get` answers for different source ports tell you whether the forwarding plane uses all of them?

**Task 2.** Diagnose why parallel flows from `gpu1` to `gpu2` do not spread across both spines on `leaf1`, and fix it so varying source ports distribute across both uplinks.

**Close the ticket:** Note the before/after `ip route get` output and why single-host multi-stream collectives depend on it.

## Part 3 — Ticket 3: full-size frames fail to arrive

### Tracing path frame size hop by hop

```show
title: Expected 1,500-byte unfragmented forwarding
text: Simulated. Every interface along the path should carry 1,500-byte frames without dropping.
simulate:
  - caption: gpu1 sends a 1,500-byte DF probe (1,472 bytes payload + 28 bytes IP/ICMP headers) toward gpu2.
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "1500 B DF", color: "#2b8a3e"}
    ports:
      gpu1:eth1: {text: "1500 B DF", tone: info}
      gpu2:eth1: {text: "1500 B ok", tone: ok}
  - caption: gpu2 receives the unfragmented frame and returns an ICMP echo reply across the fabric.
    send:
      - {path: [gpu2, leaf2, spine1, leaf1, gpu1], label: "1500 B reply", color: "#c2255c"}
```

Reproduce the symptom with **Ticket 3 test: full-size DF ping gpu1 → gpu2** in **Tests**:

```bash on:gpu1
ip route flush cache
ping -c 4 -W 1 -M do -s 1472 192.168.2.10
```

**Predict:** When a 1,500-byte DF probe fails while a standard 84-byte ping succeeds, what ICMP message (and what hop's IP address) tells you where the path narrows?

Inspect interface parameters along the path (`ip -br link show` on the hosts, leaves, and spines) to locate the hop that breaks the design.

**Task 3.** Locate the hop causing 1,500-byte unfragmented frames between `gpu1` and `gpu2` to fail, and restore uniform 1,500-byte forwarding end to end.

**Close the ticket:** Record the offending interface and why small health checks never caught the issue.

## Part 4 — Ticket 4: drops instead of congestion marks

### Checking endpoints and the busy egress queue

```show
title: Expected lossless congestion signalling under load
text: Simulated. Under congestion toward gpu2, the busy egress queue should mark CE rather than drop early.
simulate:
  - caption: gpu1 sends ECN-capable traffic toward gpu2 across the 8 Mbit/s egress port on leaf2.
    send:
      - {path: [gpu1, leaf1, spine1, leaf2], label: "data · ECT(0)", color: "#1c7ed6"}
  - caption: When the queue crosses its threshold, leaf2 marks CE and forwards the packet instead of dropping.
    send:
      - {from: leaf2, to: gpu2, label: "data · CE", color: "#e8590c"}
    ports:
      leaf2:eth3: {text: "CE marked", tone: ok}
```

Reproduce the ticket by running **Ticket 4 test: congestion load toward gpu2 (6 s)** in **Tests**, then inspect **Ticket 4 check: leaf2 egress queue counters**:

```bash on:leaf2
tc -s qdisc show dev eth3 parent 1:10
```

```vendors
ios-xe:
  cmd: show policy-map interface GigabitEthernet0/0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html
```

**Predict:** During the load test, which counters in `tc -s qdisc` tell a packet the queue dropped apart from a packet it let through with a congestion signal? Which would you expect to rise on a healthy AI fabric?

**Task 4.** The training team reports that jobs on `gpu2` stall whenever the link toward it is busy, and the senders see losses rather than congestion signals. Find out why and fix it, keeping the 8 Mbit/s shaper and its thresholds in place.

**Close the ticket:** Confirm that `marked` increments under load and explain why an endpoint check alone cannot guarantee lossless signalling.

## Implementation notes

- **PMTU cache on Linux hosts.** Always run `ip route flush cache` on `gpu1` before retesting `ping -M do -s 1472`: Linux keeps Path MTU Discovery results for 10 minutes by default (`mtu_expires`), which can make a fixed path look broken or mask a broken path.
- **Independent checks.** Ticket 2 requires both spines to be up in `leaf1`'s FIB first (Ticket 1), while Tickets 3 and 4 can be investigated and fixed in any order.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ai-troubleshooting
```

## Further consideration

1. Why do AI training clusters run automated pre-flight fabric checks (all-reduce microbenchmarks, link-state audits, and DF probes) before launching a multi-week training job instead of waiting for user tickets?
2. Which of the four symptoms in this lab would be hardest to spot from a basic `ping` monitoring script, and what telemetry counter would catch it within seconds?
3. If an AI fabric uses 16 spines and a single leaf-to-spine link degrades quietly, how does the impact on a synchronized collective compare to a traditional web-serving cluster?

## Reference

- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950): Advertising IPv4 NLRI with an IPv6 Next Hop
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880): Bidirectional Forwarding Detection
- [RFC 2991](https://www.rfc-editor.org/rfc/rfc2991): Multipath issues in unicast next-hop selection
- [RFC 1191 §3, §4](https://www.rfc-editor.org/rfc/rfc1191#section-4): Path MTU Discovery, the 10-minute timer recommendation (§3) and the Next-Hop MTU field in ICMP Type 3 Code 4 (§4)
- [Linux ip-sysctl.rst, `mtu_expires`](https://docs.kernel.org/networking/ip-sysctl.html) and [net/ipv4/route.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/route.c): cached PMTU lifetime, `DEFAULT_MTU_EXPIRES` 10 minutes
- [iproute2 ip/iproute.c](https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/tree/ip/iproute.c): `ip route flush cache` writes `/proc/sys/net/ipv4/route/flush`, which in `net/ipv4/route.c` (`ipv4_sysctl_rtcache_flush()`) also invalidates learned PMTU exceptions
- [Linux net/sched/sch_red.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/sched/sch_red.c): how `marked`, `early` and `pdrop` are counted
- [RFC 3168](https://www.rfc-editor.org/rfc/rfc3168): The Addition of Explicit Congestion Notification (ECN) to IP
- [Cisco IOS-XE BGP Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html): `show bgp ipv4 unicast summary`
- [Cisco IOS-XE CEF Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipswitch/command/isw-cr-book/isw-s1.html): `show ip cef exact-route`
- [Cisco IOS QoS Command Reference, S–Z](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html): `show policy-map interface`
- [Juniper Junos BGP Documentation](https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html): `show bgp summary`, `show bfd session`
- [Arista EOS BGP User Manual](https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp): `show bgp ipv4 unicast summary`, `show bfd peers`
