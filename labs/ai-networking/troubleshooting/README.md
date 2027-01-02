# AI fabric troubleshooting

## Introduction

**What this lab is about.** This is the troubleshooting lab of the module on Artificial
Intelligence (AI) cluster networking. An AI back-end fabric like the ones you built earlier has come back from
maintenance, and training is slower. Four tickets describe what people see. Nothing tells you what
broke: you find each cause from the symptoms and the live state, and fix it.

**The problem it solves.** In an AI fabric a collective waits for its slowest flow, so a fault that
slows one path slows the whole job, and a ping that works proves little. Finding such faults is a
skill of its own: reproduce the symptom, compare the fabric with its design, check every hop, and
change one thing at a time. The Concepts section sets out the method, layer by layer.

**Where it came from.** The tools are the ones the module taught, each with its history in the
lesson that introduced it: `ai-primer` for the module as a whole, and the readings and labs after
it. The design table below names the standards involved. Bidirectional Forwarding Detection (BFD),
for example, was standardized in 2010, in Request for Comments (RFC) 5880 ([RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html)).

**Where this lab fits.** It is the last lab of the module, after `ai-cluster-fabrics`,
`ai-ecmp-elephant-flows`, `ai-congestion-ecn` and `ai-fabric-failover`. Each ticket draws on what
one or more of them taught.

## Before you start

Finish these four labs first:

- `ai-cluster-fabrics`: rails, the leaf-spine back-end fabric, and Border Gateway Protocol (BGP) routing between its switches.
- `ai-ecmp-elephant-flows`: how equal-cost paths are shared between flows, and why a few large flows are hard to balance.
- `ai-congestion-ecn`: congestion marks, marking thresholds, and reading queue counters.
- `ai-fabric-failover`: routing sessions without per-link addresses, and fast failure detection.

You should also be able to read an interface list and a routing table on Linux and in FRRouting (FRR), the routing software on the leaves and spines.

This lab combines the same leaf-spine architecture, unnumbered peering, multipath hashing, and queue diagnostics without telling you what broke.

## Scenario

You operate a two-spine, two-leaf Artificial Intelligence (AI) back-end fabric carrying Graphics Processing Unit (GPU) training traffic between `gpu1` and `gpu2`. After a maintenance window, training step times jumped and four tickets landed in your queue:

1. **Ticket 1 (Platform team):** "Cross-rail redundancy dropped in half after spine maintenance, and failover protection is degraded."
2. **Ticket 2 (Training team):** "Even when both spines are up, parallel multi-stream transfers from `gpu1` to `gpu2` all funnel through one spine instead of spreading across both."
3. **Ticket 3 (Storage & collectives team):** "Small health-check pings between `gpu1` and `gpu2` succeed every time, yet full-size 1,500-byte unfragmented frames fail to arrive."
4. **Ticket 4 (Performance team):** "Under burst load toward `gpu2`, telemetry shows early packet drops and Transmission Control Protocol (TCP) retransmissions instead of congestion marks. Both GPU hosts have congestion notification enabled."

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
| Congestion signaling | Explicit Congestion Notification (ECN) enabled on both GPU hosts, and Random Early Detection (RED) with ECN marking under the 8 megabits per second (Mbit/s) Hierarchy Token Bucket (HTB) shaper on `leaf2` `eth3` |

## Concepts for this lab

**Isolating AI fabric faults by layer.** On an AI back-end network, "ping works" never proves the fabric is healthy. Synchronized collectives, exchanges in which every GPU takes part (all-reduce is one), wait at a global barrier for the slowest GPU. So one slow flow holds up the whole cluster: it becomes a straggler. Many things can slow one flow: a missing route, an early packet drop, a flapping optic (one that keeps going up and down), an unbalanced hash, a host with the wrong gateway, a narrowed path, or a degraded uplink.

Work each ticket the same way:

1. Reproduce the symptom in **Tests**.
2. Compare live state against the signed-off design table.
3. Check *both* ends of every link and *every* hop along the path before changing anything.
4. Fix one cause at a time.
5. Re-run the test to confirm recovery.

The order saves time. Each layer relies on the ones below it, so one low fault can produce several symptoms higher up. Starting at the top means chasing those one by one. Changing one thing at a time matters for the same reason: if you change two and the symptom goes, you don't know which was the cause, and you may leave a needless change behind.

For protocol deep dives, see `ai-reading-collectives-and-rails`, `ai-reading-ecmp-and-load-balancing`, and `ai-reading-lossless-ethernet-ecn-dcqcn`.

**Link and control plane (BGP unnumbered and BFD).** Four layers stack on every fabric cable:

1. The Layer 1/Layer 2 link must be up on both ends.
2. Routers exchange IPv6 Neighbor Discovery Router Advertisements (RFC 4861) to learn each peer's `fe80::` link-local address.
3. BGP unnumbered (RFC 8950) opens a TCP port `179` session over those link-local addresses. It advertises Internet Protocol version 4 (IPv4) prefixes with IPv6 link-local next hops.
4. BFD (RFC 5880) exchanges User Datagram Protocol (UDP) port `3784` probes every 100 ms (`detect-multiplier 3`, 300 ms detection) to verify live forwarding.

BGP and BFD overlap on purpose, because they answer different questions. A BGP keepalive proves that two routing processes can talk, and it can take a long time to notice silence. BFD was designed as one fast check that any protocol can share. It aims at the path the packets take rather than at the routing process ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)).

In `show bgp ipv4 unicast summary`, a healthy peer shows a number in `State/PfxRcd`: the count of prefixes received. A word such as `Active`, `Connect`, or `Idle` means the session is not Established. In `show bfd peers brief`, every fabric uplink should report `up`. A link has two ends, and each end reports its own view. So always inspect `show interface brief` on both devices.

**Multipath forwarding (Routing Information Base (RIB) vs Forwarding Information Base (FIB)).** Installing ECMP routes and spreading flows across them are two separate steps. The RIB holds the routes the routing software knows. The FIB is the table that packets are actually forwarded with.

Two active `*` next hops in `show ip route` prove that the control plane installed both spines in the RIB and FIB. They do *not* prove that the data plane spreads parallel flows between two hosts across both uplinks.

Under per-flow hashing (RFC 2991), a router hashes selected packet header fields. Every packet of one stream gets the same answer, so the stream stays in order. Several things decide how streams spread:

- How many next hops are actually in the FIB.
- Which header fields feed the hash. Streams between the same two IP addresses differ only in their ports.
- How many streams there are. With only a few, two can land on the same uplink by chance.

Why not send each packet down whichever link is free? Balance would be better, but the packets of one stream would arrive out of order. It would also spoil your tools: a ping or a traceroute that takes a different path each time gives answers you can't trust ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)).

Per-flow hashing gives up some balance to keep order. The price is that one stream can never use more than one path, however idle the others are. AI traffic pays more of that price than most, because it consists of few, very large streams.

You can ask the Linux forwarding plane directly. `ip route get <dst> from <src> iif <in-iface> ipproto tcp sport <p> dport 5201` returns the egress device it would pick for that 5-tuple. Try several source ports. The answers show whether the flows really spread across the installed next hops.

**Path frame size, Don't Fragment (DF) probing, and Path MTU Discovery (PMTUD) (RFC 1191).** A default ping is 84 bytes: `56` bytes payload + `8` bytes Internet Control Message Protocol (ICMP) header + `20` bytes IPv4 header. It crosses any link whose MTU is at least 84 bytes, so it can completely hide a narrowed interface. `ping -M do -s 1472` sends a full 1,500-byte packet (`1,472` + `8` + `20` = `1,500` bytes) with the IPv4 DF bit set.

Any hop whose egress MTU is smaller than 1,500 bytes drops that packet. It returns **ICMP Type 3 Code 4** (`Fragmentation Needed and DF Set`). The message comes from the router that could not forward the packet, so its source address names that router. RFC 1191 §4 adds a Next-Hop MTU field that carries the smaller MTU. `ip -br link show` on each hop along the path shows each interface's configured MTU.

Before this method existed, a host used the lesser of 576 bytes and its first-hop MTU toward any destination off its own network, which wasted capacity on paths that could carry more and was still no guarantee ([RFC 1191 §1](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)). The method needed almost nothing new: send full-size packets with DF set and let the network object.

<details class="deeper"><summary>Going deeper: who wrote Path MTU Discovery down</summary>

J. Mogul and S. Deering wrote this method up in RFC 1191 in November 1990. Its acknowledgements credit Geof Cooper, whose two short paragraphs set out the basics that the working group then took months to reinvent ([RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html)).

</details>

The weak point is that the sender depends on that objection reaching it. ICMP errors can be rate-limited or filtered on the way back, and then large packets vanish with no explanation ([RFC 8900 §3.8](https://www.rfc-editor.org/rfc/rfc8900.html#section-3.8)). So a silent timeout and an ICMP error are both useful results. Note which one you get.

Linux remembers a learned path MTU for 10 minutes by default (`net.ipv4.route.mtu_expires`, 600 seconds, in line with the 10 minutes RFC 1191 §6.3 suggests). So always run `ip route flush cache` before retesting.

**Queue behavior and congestion signaling (ECN and RED, RFC 3168).** ECN is a two-sided contract between endpoints and switches. During the TCP handshake, both hosts agree on ECN using the ECN-Echo (`ECE`) and Congestion Window Reduced (`CWR`) flags. They then mark outgoing data packets ECN-Capable Transport (`ECT(0)` or `ECT(1)`) in the IP header's 2-bit ECN field.

What does a mark buy over a drop? The packet still arrives. After a drop, everything behind the gap has to wait at the receiver until the missing data is sent again, which takes at least one more round trip ([RFC 8087 §2.2](https://www.rfc-editor.org/rfc/rfc8087.html#section-2.2)). In a collective, every other GPU waits too.

The sender slows down in both cases, because RFC 3168 asks for essentially the same congestion response to a mark as to a dropped packet ([RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5)). So marks are a sign of a loaded queue doing its job, not of a fault.

At a congested egress queue, an Active Queue Management (AQM) algorithm such as RED tracks the average queue depth against a minimum and a maximum threshold:

- Below the minimum, it forwards packets untouched.
- Between the thresholds, it acts on a random share of packets.
- Above the maximum, it acts on every packet.
- When the real queue reaches its hard limit, it drops whatever arrives.

`tc -s qdisc show` reports what the queue did:

- `Sent`: total bytes and packets forwarded.
- `marked`: `ECT` packets forwarded with Congestion Experienced (`CE`) set, so the receiver tells the sender to slow down.
- `early`: packets RED chose to drop rather than mark (random and forced together).
- `pdrop`: drops at the hard limit.

Compare `marked` against `early` and `pdrop` under load. That shows at once whether congestion signaling works end to end.

**Interface counters.** A link can be up and still lose packets. `ip -s link show` prints receive and transmit counters for every interface, including `errors` and `dropped`. Counters that keep rising while you test point at the interface they belong to.

```mermaid
flowchart TD
  S["Reproduce ticket in Tests"] --> A["Link state and interface counters"]
  A --> B["BGP and BFD sessions"]
  B --> C["Routes advertised and installed"]
  C --> D["ECMP next hops and hash lookup"]
  D --> E["End-to-end 1500 B DF probe"]
  E --> G["Queue counters under load"]
  G --> F["Fix one cause, retest"]
```

| What to check | Where to look | Diagnostic command |
|---|---|---|
| Path frame size | hosts, leaves, spines | `ping -M do -s 1472`, `ip -br link show` |
| Host addressing and default route | hosts | `ip -br addr show`, `ip route show` |
| Congestion signaling | hosts, `leaf2` | `sysctl net.ipv4.tcp_ecn`, `tc -s qdisc show dev eth3 parent 1:10` |
| Routes advertised and received | leaves and spines | `show bgp ipv4 unicast neighbors <peer> advertised-routes`, `show bgp ipv4 unicast` |
| Link and control plane | leaves and spines | `show interface brief`, `show bgp ipv4 unicast summary`, `show bfd peers brief` |
| Interface errors and drops | every node on the path | `ip -s link show` |
| ECMP and hashing | `leaf1`, `leaf2` | `show ip route`, `ip route get ... sport ...` (vary the source port) |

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

Make sure Ticket 1 is fixed first, so both spines are in `leaf1`'s FIB. Then run **Ticket 2 test: four parallel flows gpu1 → gpu2 (6 s)** in **Tests** and probe how `leaf1` maps different TCP source ports across its uplinks:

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
title: Expected lossless congestion signaling under load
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

**Task 4.** The training team reports that jobs on `gpu2` stall whenever the link toward it is busy. The senders see losses rather than congestion signals. Find out why and fix it. Keep the 8 Mbit/s shaper and its thresholds in place.

**Close the ticket:** Confirm that `marked` increments under load. Explain which devices on the path each have to do their part for congestion marks to reach the sender.

## Implementation notes

- **PMTU cache on Linux hosts.** Always run `ip route flush cache` on `gpu1` before retesting `ping -M do -s 1472`. Linux keeps Path MTU Discovery results for 10 minutes by default (`mtu_expires`). A stale result can make a fixed path look broken, or hide a broken one.
- **Independent checks.** Ticket 2 needs both spines in `leaf1`'s FIB first (Ticket 1). Tickets 3 and 4 can be investigated and fixed in any order.

## Summary

- A working ping never proves an AI fabric is healthy. A collective waits for its slowest flow, so one slow path holds up the whole job.
- Each ticket gets the same treatment: reproduce the symptom, compare live state with the signed-off design, check both ends of every link and every hop, fix one cause, then retest.
- Work from the lower layers up. One low fault can cause several symptoms higher up.
- Many different faults can slow one flow, so the method is to isolate the layer first and only then change something.
- Change one thing at a time. If you change two and the symptom goes, you don't know which was the cause.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Straggler | One slow flow that holds up the whole cluster at the barrier | Concepts for this lab |
| BGP unnumbered | BGP sessions over each link's IPv6 link-local addresses, carrying IPv4 routes | Concepts for this lab |
| BFD | Bidirectional Forwarding Detection: fast probes that verify live forwarding | Concepts for this lab |
| RIB and FIB | The routes the routing software knows, and the table packets are forwarded with | Concepts for this lab |
| Per-flow hashing | Choosing a path from header fields, so that one stream stays on one path and in order | Concepts for this lab |
| DF bit | The IPv4 Don't Fragment flag: a hop that can't carry the packet whole must drop it | Concepts for this lab |
| Path MTU Discovery (PMTUD) | Finding the largest packet a path carries from the ICMP errors that DF packets cause | Concepts for this lab |
| ECN | Marks in the IP header that signal congestion without losing the packet | Concepts for this lab |
| RED | Random Early Detection: acts on packets according to the average queue depth | Concepts for this lab |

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

- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950.html): Advertising IPv4 Network Layer Reachability Information (NLRI) with an IPv6 Next Hop
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): Bidirectional Forwarding Detection, June 2010 (Introduction)
- [RFC 2991](https://www.rfc-editor.org/rfc/rfc2991.html): Multipath issues in unicast next-hop selection
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html), J. Mogul and S. Deering, November 1990, Acknowledgements: Geof Cooper's first suggestion (Concepts, Path MTU Discovery fold)
- [RFC 1191 §4, §6.3](https://www.rfc-editor.org/rfc/rfc1191.html#section-4): Path MTU Discovery, the Next-Hop MTU field in ICMP Type 3 Code 4 (§4) and the 10-minute timer suggestion (§6.3)
- [RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1), [RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2), [RFC 1191 §1](https://www.rfc-editor.org/rfc/rfc1191.html#section-1): why BFD, per-flow forwarding and Path MTU Discovery were designed the way they are (Concepts)
- [RFC 8900 §3.8](https://www.rfc-editor.org/rfc/rfc8900.html#section-3.8): how ICMP errors get lost, and what that does to Path MTU Discovery (Concepts)
- [RFC 8087 §2.2](https://www.rfc-editor.org/rfc/rfc8087.html#section-2.2): what an ECN mark saves compared with a drop (Concepts)
- [Linux ip-sysctl.rst, `mtu_expires`](https://docs.kernel.org/networking/ip-sysctl.html) and [net/ipv4/route.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/route.c): cached PMTU lifetime, `DEFAULT_MTU_EXPIRES` 10 minutes
- [iproute2 ip/iproute.c](https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/tree/ip/iproute.c): `ip route flush cache` writes `/proc/sys/net/ipv4/route/flush`, which in `net/ipv4/route.c` (`ipv4_sysctl_rtcache_flush()`) also invalidates learned PMTU exceptions
- [Linux net/sched/sch_red.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/sched/sch_red.c): how `marked`, `early` and `pdrop` are counted
- [RFC 3168](https://www.rfc-editor.org/rfc/rfc3168.html), [§5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5): The Addition of Explicit Congestion Notification (ECN) to IP; the congestion response to a mark matches the response to a drop
- [ip(8)](https://man7.org/linux/man-pages/man8/ip.8.html), [ip-address(8)](https://man7.org/linux/man-pages/man8/ip-address.8.html), [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `-s` interface statistics, `ip -br addr show`, `ip route show` and `ip route get` (Concepts)
- [FRRouting BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `show bgp ipv4 unicast`, `show bgp ... neighbors PEER advertised-routes` (Concepts)
- [Cisco Internetwork Operating System XE (IOS XE) BGP Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html): `show bgp ipv4 unicast summary`
- [Cisco IOS XE Cisco Express Forwarding (CEF) Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipswitch/command/isw-cr-book/isw-s1.html): `show ip cef exact-route`
- [Cisco IOS QoS Command Reference, S–Z](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html): `show policy-map interface`
- [Juniper Junos BGP Documentation](https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html): `show bgp summary`, `show bfd session`
- [Arista Extensible Operating System (EOS) BGP User Manual](https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp): `show bgp ipv4 unicast summary`, `show bfd peers`
