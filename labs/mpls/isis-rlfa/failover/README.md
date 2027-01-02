# Failover: protect both directions and measure

## Introduction

**Where the series stands.** `mpls-isis-rlfa-lfa-gap` told the fast reroute story: a router computes a backup next hop before anything fails, so a cut link costs only the time to notice it. `mpls-isis-rlfa-remote-lfa` gave `r1` such a backup for `h2`'s network, a Multiprotocol Label Switching (MPLS) tunnel to a router further round the ring.

**The problem this lab takes on.** A backup lives in one router's forwarding table and protects only the packets that router sends. A conversation has packets in both directions, so the far end of the link needs its own repair. And a backup is only as fast as the signal that triggers it. When a link fails without taking its interfaces down, the routing protocol's hellos are far too slow to notice, which is why Bidirectional Forwarding Detection (BFD) exists ([Request for Comments (RFC) 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)). The customer's target, under 50 milliseconds (ms), is a figure from transport networks; the fold in Concepts says where it comes from.

**Where it came from.** D. Katz and D. Ward of Juniper Networks wrote up BFD in RFC 5880, June 2010. The way to stop the short loops that can follow a repair came later: RFC 8333 was published in March 2018 by Stephane Litkowski, Bruno Decraene, Clarence Filsfils and Pierre Francois.

**Where this lab fits.** This is the third of four labs in the Remote Loop-Free Alternate (LFA) series of the MPLS module. You protect the replies on `r2`, then measure the outage of a fiber cut with a probe. `mpls-isis-rlfa-session-protection` comes next and keeps the Label Distribution Protocol (LDP) session between `r1` and `r2` alive through the same cut.

## Before you start

- The first two labs of this series: the loop-free alternate rule, and Remote LFA with its P-space and Q-space intersection (PQ) node, its targeted session and its two-label repair stack. This lab starts with r1 already protected that way.
- Label switching basics: how a label is pushed, swapped and popped, and what penultimate hop popping does.

## Scenario

`r1` now protects everything beyond its link to `r2`. Classic loop-free alternates (LFA) cover two routes. Remote Loop-Free Alternate (RLFA) covers the rest, including `h2`'s network 192.168.2.0/24, through `r4`, the P-space and Q-space intersection (PQ) node. The repair tunnels to `r4` are Multiprotocol Label Switching (MPLS) label-switched paths. The customer's complaint was about a 2-second outage when the `r1–r2` fiber is cut. Time to measure whether it is fixed.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `h1` | customer site, source of the probe | — | `eth1` 192.168.1.10/24 |
| `r1` | Point of Local Repair (PLR) for traffic towards `r2` | 10.255.0.1 | `eth1` 10.0.1.0/31 (to `r2`), `eth2` 10.0.6.1/31 (to `r6`), `eth3` 192.168.1.1/24 |
| `r2` | PLR for traffic towards `r1` | 10.255.0.2 | `eth1` 10.0.1.1/31 (to `r1`), `eth2` 10.0.2.0/31 (to `r3`), `eth3` 192.168.2.1/24 |
| `r3` | ring router | 10.255.0.3 | `eth1` 10.0.2.1/31, `eth2` 10.0.3.0/31 |
| `r4` | ring router, `r1`'s PQ node | 10.255.0.4 | `eth1` 10.0.3.1/31, `eth2` 10.0.4.0/31 |
| `r5` | ring router | 10.255.0.5 | `eth1` 10.0.4.1/31, `eth2` 10.0.5.0/31 |
| `r6` | ring router | 10.255.0.6 | `eth1` 10.0.5.1/31, `eth2` 10.0.6.0/31 |
| `h2` | customer site, destination of the probe | — | `eth1` 192.168.2.10/24 |

The ring runs Intermediate System to Intermediate System (IS-IS) and the Label Distribution Protocol (LDP) with metric 10 on every link and a 2-second Shortest Path First (SPF) delay on every router.

## Concepts for this lab

### Fast reroute is one-way

A backup next hop lives in one router's Internet Protocol (IP) forwarding table. It protects only the packets that router forwards. `r1`'s backup protects packets traveling **towards** `r2`.

A ping, a voice call or a Transmission Control Protocol (TCP) session has packets in both directions. The replies, with source 192.168.2.10 and destination 192.168.1.10, leave `r2` on its `eth1`, the other end of the same cable. When the cable is cut, `r2` is the PLR for those replies. What `r2` does with them is what Part 1 measures.

This follows from the design that made fast reroute easy to deploy: classic LFAs need no protocol change and no network-wide upgrade, so they can be deployed router by router ([Request for Comments (RFC) 6571 §6](https://www.rfc-editor.org/rfc/rfc6571.html#section-6)). The PLR decides alone and tells nobody, so (the lesson's own reasoning from that design) nobody else can know that a matching repair is needed on the other side. The same independence that lets you switch it on one router at a time also lets you stop halfway. Protection is set per router and per link, and for a two-way conversation it only counts when both ends have it.

### r2's PQ node

`r2` can protect the same link, looking the other way.

- Its extended P-space is what its other neighbor, `r3`, reaches without the link: `r3`, `r4`, and `r5` (20 via `r4`). `r6` is 30 both ways, so it is out.
- The Q-space is the routers whose shortest path to `r1` avoids the link: `r6` and `r5`.

The only router in both is `r5`: the mirror image of `r1`'s choice, `r4`.

```show
title: "r2's PQ node is r5, the mirror of r1's"
text: Simulated. The same computation as in the last lab, from the other end of the link.
start:
  links: {r2:eth1: down}
  ports:
    r2:eth1: {text: "assumed down", tone: warn}
tables:
  "r2: repair candidates":
    columns: [router, extended P-space, Q-space]
    rows:
      - [r3, "?", "?"]
      - [r4, "?", "?"]
      - [r5, "?", "?"]
      - [r6, "?", "?"]
simulate:
  - caption: "P-space through r3: r3, r4 and r5 are reached without the r1–r2 link; r6 is 30 either way, a tie that includes the link."
    send:
      - {path: [r2, r3, r4, r5], label: "P-space", color: "#1c7ed6"}
    tables: {"r2: repair candidates": {set: [[r3, "yes", "?"], [r4, "yes", "?"], [r5, "yes", "?"], [r6, "no", "?"]]}}
  - caption: "Q-space towards r1: r6 and r5 reach r1 without the link; r4 has a tie, and r3 needs the link."
    send:
      - {path: [r1, r6, r5], label: "Q-space", color: "#2b8a3e"}
    tables: {"r2: repair candidates": {set: [[r3, "yes", "no"], [r4, "yes", "no"], [r5, "yes", "yes"], [r6, "no", "yes"]]}}
  - caption: r5 is in both. r2 will open a targeted LDP session to 10.255.0.5 and tunnel the replies there.
    ports: {r5:eth1: {text: "PQ node", tone: ok}}
```

### After the repair: the Interior Gateway Protocol (IGP) still converges

The repair path is a stopgap. Two seconds later SPF runs everywhere, and every router learns the link is gone. `r1` replaces the backup with its new shortest path: out `eth2` to `r6`, with `r6`'s own LDP label for 192.168.2.0/24. One label now, not two: the new path goes round the ring anyway, with no need to tunnel past anyone. The backup for the dead link is gone, and protection for the new primary path is computed afresh.

That moment is delicate. Suppose `r1` installs its new route before `r6` has run SPF. `r1` sends packets to `r6` with `r6`'s label for 192.168.2.0/24. `r6`, still using its old route, switches them straight back to `r1`. That is a **micro-loop**, and it lasts until `r6` catches up. Request for Comments (RFC) 8333 avoids it by making the PLR wait a little longer than everyone else before moving off its repair path, since the repair is safe to keep.

Why bother about a loop that lasts a fraction of a second? Because it can undo the repair. The packets were safe on the backup path, and then the PLR itself moves them into a loop. It also hurts traffic that has nothing to do with the failure: a looping packet crosses the same link again and again until its hop count runs out, which can load that link with up to 128 times the traffic ([RFC 5715 §2](https://www.rfc-editor.org/rfc/rfc5715.html#section-2)).

RFC 8333 is deliberately small. Only the router next to the failure changes its behavior, no message is added, and it acts only when a link goes down. In return it stops only the loops next to the failure; a loop between two routers further away can still form.

The authors' simulations found that the local kind makes up more than half of all such loops. The delay is only acceptable when a repair carries the traffic meanwhile, or when the link is taken down on purpose ([RFC 8333 §5.4](https://www.rfc-editor.org/rfc/rfc8333.html#section-5.4)).

This lab doesn't configure RFC 8333. Every router has the same SPF delay, but equal delays don't mean equal finishing times. In one run, a capture on `r1`'s `eth2` caught a micro-loop for real, around the moment SPF ran. TCP acknowledgments from `r5` to `r2`'s loopback carried `r6`'s label `21` for `10.255.0.2`. (They were part of the targeted LDP session you build in Task 1.)

The capture held 186 crossings of the `r1`–`r6` link in about 0.6 seconds, with the Time to Live (TTL) counting down. A packet first seen with TTL 62 can cross at most 62 times, so at least three packets were caught in the loop:

```text
16:00:28.892593 MPLS (label 21, tc 0, [S], ttl 62) IP 10.255.0.5.57201 > 10.255.0.2.646: Flags [.], ack 304, ...
16:00:28.892594 MPLS (label 21, tc 0, [S], ttl 60) IP 10.255.0.5.57201 > 10.255.0.2.646: Flags [.], ack 304, ...
...
```

The probe's own packets weren't caught in that run, but nothing guarantees it. That is the gap RFC 8333 closes.

```show
title: "From repair path to the post-convergence path"
text: Simulated. What changes on r1 when SPF finally runs, and the micro-loop that a PLR converging first could cause.
start:
  links: {r1:eth1: down}
  ports:
    r1:eth1: {text: "down", tone: muted}
    r1:eth2: {text: "repair 23/26", tone: warn}
tables:
  "r1: route for 192.168.2.0/24":
    columns: [state, next hop, labels]
    rows:
      - [active, "r6 (eth2), repair", "23/26"]
simulate:
  - caption: For the first 2 seconds, r1 uses the repair tunnel to r4. Nothing else in the ring has changed its routes.
    send:
      - {path: [r1, r6, r5], label: "[23|26] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: 23, inner label: "26, S=1", destination: 192.168.2.10}}
      - {from: r5, to: r4, label: "[26] IP", color: "#e8590c"}
  - caption: SPF runs on every router. r1's new shortest path is out eth2 to r6, with r6's label 26 for 192.168.2.0/24. One label is enough now.
    tables: {"r1: route for 192.168.2.0/24": {set: [[active, "r6 (eth2), new primary", "26"]]}}
    ports: {r1:eth2: {text: "primary", tone: ok}}
    send:
      - {path: [r1, r6, r5, r4, r3], label: "one label · IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "26 (r6's), S=1", destination: 192.168.2.10, r1 metric: 60}, new: [label]}
      - {from: r3, to: r2, label: "IP", color: "#e8590c"}
  - caption: "The risk, had r1 converged first: r6, still on its old route, maps label 26 back towards r1, and the packet bounces between them until r6's SPF runs. That is a micro-loop."
    send:
      - {from: r1, to: r6, label: "[26] IP", color: "#c92a2a", pdu: {proto: MPLS + IPv4, label: "26 (r6's)", r6 route: "via r1 (not yet updated)"}}
      - {from: r6, to: r1, label: "back to r1", color: "#c92a2a", drop: "micro-loop"}
```

### Who flips to the backup, and what triggers it

The repair is only as fast as the trigger. In FRRouting (FRR), the routing software on these routers, two processes share the work. IS-IS computes the backups before anything fails, and hands them over with the routes. `zebra`, the process that programs the kernel, holds them ready. `zebra` keeps each route's backup next hop alongside the primary (`zebra_nhg.c` keeps a backup nexthop group per route, and can install only the backups when no primary is usable).

When the kernel reports `eth1` down, `zebra` passes that on to IS-IS, and IS-IS starts the switch at once. It goes through its routes, takes each one whose primary used `eth1` and that has a backup, and sends it down again with the backup as the next hop ([FRR's isis_route.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_route.c)). It doesn't flood, delay or run SPF first. That's why the switch happens as soon as the kernel reports the failure, while reconvergence still waits for the 2,000 ms SPF delay this lab configures.

The trigger in this lab is **loss of carrier**: pulling the cable takes the interface down on both ends. Many real failures don't. A fault in a transmission system between two routers can leave both interfaces up while no traffic passes. Then nothing tells `zebra`, and the backup sits unused until the IS-IS hold time expires (hello interval × hello multiplier). Only then does IS-IS declare the neighbor down and start the same switch.

That's what **Bidirectional Forwarding Detection (BFD)** is for. It sends lightweight hellos at an interval you set independently of the routing protocol. When they stop, it declares the path down and gives fast reroute a trigger (`srmpls-ti-lfa-bfd-failover` combines the two).

BFD is defined in RFC 5880, and its starting point was exactly this gap. Some links, Ethernet among them, have no signal that reports every failure, and the hellos of the routing protocols could do no better than about a second, "far too long for some applications" ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)).

The price is one more session per link, and a new way to be wrong: with timers set too tight, a short burst of lost BFD packets takes a healthy link out of service.

<details class="deeper"><summary>Going deeper: the 50 ms target, and where it comes from</summary>

The "50 ms" figure comes from transport networks. RFC 7347 (§1), describing MPLS Transport Profile protection, says protection-switching time in a transport network is generally required to be less than 50 ms to meet the strict requirements of services such as voice and private line. IP fast reroute (RFC 5714) is the routing world's way to approach such targets.

The outage splits into detection and the local switch, and neither has a fixed value. Detection by loss of carrier depends on the interface type and how quickly the driver reports it. BFD detection is the negotiated transmit interval times the detect multiplier (RFC 5880 §6.8.4), both configured.

The switch depends on how many routes must be moved and on the forwarding plane. FRR, as here, goes through its routes one by one, so more routes mean a longer switch. Routers whose hardware keeps a shared, pre-programmed backup can repoint many prefixes in one update. RFC 6571 calls that a prefix-independent implementation: the repair takes the same time however many routes there are ([RFC 6571 §6](https://www.rfc-editor.org/rfc/rfc6571.html#section-6)). Measure it, as this lab does with the probe, rather than assume it. SPF and flooding are deliberately *not* in the budget: they happen afterwards, while traffic is already on the repair path.

</details>

## Part 1 — Protect the replies

**Predict.** With only `r1` protected, the requests are repaired and only the replies die. Will the probe lose about half as many replies as in the first lab (41 there, 2.05 seconds), or about as many again?

You can test the first half. Start **Probe: 20 pings a second for 20 s** in **Tests**. While it runs, take the `r1–r2` link down (right-click it, or `labctl link mpls-isis-rlfa-failover r1:eth1 down`). Then bring it back up and wait 10 seconds. A run while writing this lab:

```text
no answer yet for icmp_seq=87
...
no answer yet for icmp_seq=123
400 packets transmitted, 363 received, 9.25% packet loss, time 22127ms
```

37 lost, sequence numbers 87 to 123 in a row: about the same as with no protection at all. (The count varies by a few from run to run; the first lab's run lost 41.) The requests were repaired, and the replies died at `r2`:

```show
title: "Only one direction is protected"
text: Simulated. r1 has its Remote LFA backup; r2 has nothing yet.
start:
  ports:
    r1:eth2: {text: "backup 23/26", tone: info}
simulate:
  - caption: The r1–r2 link fails. Both ends lose carrier at the same moment.
    links: {r1:eth1: down}
    ports: {r1:eth1: {text: "down", tone: bad}, r2:eth1: {text: "down", tone: bad}}
  - caption: h1's echo request (source 192.168.1.10, destination 192.168.2.10) is repaired by r1 through the tunnel to r4, and reaches h2 without waiting for SPF.
    send:
      - {path: [h1, r1, r6, r5, r4, r3, r2, h2], label: "echo request", color: "#e8590c", pdu: {proto: ICMP echo request, source address: 192.168.1.10, destination: 192.168.2.10, r1 repair: "[23|26] via r6"}}
  - caption: h2's echo reply (source 192.168.2.10, destination 192.168.1.10) reaches r2, whose only route for 192.168.1.0/24 points out the dead eth1. r2 drops it until SPF runs, about 2 seconds later.
    send:
      - {from: h2, to: r2, label: "echo reply", color: "#c2255c"}
      - {from: r2, to: r1, label: "echo reply", color: "#c2255c", drop: "link down", pdu: {proto: ICMP echo reply, source address: 192.168.2.10, destination: 192.168.1.10, r2 next hop: "10.0.1.0 (eth1, down)"}}
  - caption: For h1 the ping fails just as before. A one-way repair saves nothing for any traffic that needs answers.
```

**Task 1.** Protect the reverse direction. On `r2`, enable classic LFA and Remote LFA on `eth1`, its link to `r1`. On `r2`'s PQ node, accept targeted LDP hellos.

```on:r2
configure terminal
interface eth1
 isis fast-reroute lfa level-2
 isis fast-reroute remote-lfa tunnel mpls-ldp level-2
exit
end
```

```on:r5
configure terminal
mpls ldp
 address-family ipv4
  discovery targeted-hello accept
 exit-address-family
exit
end
```

```on:r2
show ip route 192.168.1.0/24
```

```text
Routing entry for 192.168.1.0/24
  Known via "isis", distance 115, metric 20, best
  * 10.0.1.0, via eth1, label implicit-null, weight 1, backup 0
      b 10.0.2.1, via eth2, label 23/25, weight 1
```

```on:r3
show mpls ldp binding 10.255.0.5/32
```

```text
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 10.255.0.5/32        10.255.0.2      23          23                no
ipv4 10.255.0.5/32        10.255.0.4      23          23               yes
```

```on:r5
show mpls ldp binding 192.168.1.0/24
```

```text
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 192.168.1.0/24       10.255.0.2      25          25                no
ipv4 192.168.1.0/24       10.255.0.4      25          25                no
ipv4 192.168.1.0/24       10.255.0.6      25          25               yes
```

How did `r2` get that second label? Step through what Task 1 set off:

```show
title: "r2 builds its repair tunnel to r5"
text: Simulated, with the labels from one run. The targeted session is what lets r2 learn r5's own label for h1's network.
simplifies: Hello timers, the session's Initialization and KeepAlive messages and every other label mapping are left out. r5 has two equal-cost paths to r2 (via r4 and via r6, metric 40); its packets are drawn on one.
start:
  ports:
    r2:eth1: {text: "no backup", tone: warn}
simulate:
  - caption: "With remote-lfa on eth1, r2 runs the PQ computation and picks r5. It sends a targeted LDP Hello, unicast to r5's loopback 10.255.0.5 (UDP port 646), instead of the usual multicast on a link. It travels inside r3's label 23 for r5."
    send:
      - {path: [r2, r3, r4, r5], label: "targeted Hello", color: "#1c7ed6", pdu: {proto: LDP Targeted Hello, source: 10.255.0.2, destination: 10.255.0.5, port: "UDP 646", carried in: "label 23"}, tag: [destination, carried in]}
  - caption: "r5 accepts targeted hellos (Task 1's other half) and answers. The two routers open an LDP session over TCP port 646, loopback to loopback, though they share no link."
    send:
      - {path: [r5, r4, r3, r2], label: "Hello + TCP 646", color: "#1c7ed6"}
    ports: {r5:eth1: {text: "tLDP to r2", tone: ok}}
  - caption: "Over that session r5 sends its own label for 192.168.1.0/24: 25. Before, r2 had only its neighbors' labels; r5's label is what lets a packet that reaches r5 carry on towards h1."
    send:
      - {path: [r5, r4, r3, r2], label: "Mapping 192.168.1.0/24 → 25", color: "#2b8a3e", pdu: {proto: LDP Label Mapping, LDP ID: "10.255.0.5:0", FEC: 192.168.1.0/24, label: 25}, tag: [FEC, label]}
  - caption: "r2 installs the backup next hop for 192.168.1.0/24: out eth2 to r3 with labels 23/25. 23 takes the packet to r5, 25 tells r5 where it goes next."
    ports: {r2:eth1: {text: "backup 23/25", tone: ok}}
```

Here is one echo reply on that backup path, hop by hop, with the labels from this run's forwarding tables (`ip -f mpls route` on each router). Every router that switches it uses the label its next hop asked for, so the numbers repeat or vanish rather than change:

```figure
type: stack
title: h2's echo reply on r2's repair path while the r1–r2 link is down
layers:
  - {name: Outer label, bytes: 4, about: "The tunnel to the PQ node r5"}
  - {name: Inner label, bytes: 4, about: "r5's label for 192.168.1.0/24, learned over the targeted session"}
  - {name: IPv4, bytes: 20}
  - {name: ICMP echo reply, bytes: 64}
hops:
  - {at: "h2 → r2", values: {IPv4: "to 192.168.1.10"}, drop: [Outer label, Inner label]}
  - {at: "r2 → r3", values: {Outer label: "23", Inner label: "25", IPv4: "to 192.168.1.10"}}
  - {at: "r3 → r4", values: {Outer label: "23 (r4's)", Inner label: "25", IPv4: "to 192.168.1.10"}}
  - {at: "r4 → r5", values: {Inner label: "25", IPv4: "to 192.168.1.10"}, drop: [Outer label]}
  - {at: "r5 → r6", values: {Inner label: "25 (r6's)", IPv4: "to 192.168.1.10"}, drop: [Outer label]}
  - {at: "r6 → r1", values: {IPv4: "to 192.168.1.10"}, drop: [Outer label, Inner label]}
```

Hop by hop:

- `r3` swaps 23 for `r4`'s label for `r5`, which happens to be 23 too.
- `r4` is the hop before `r5`, so it pops the outer label (Penultimate Hop Popping).
- `r5` swaps 25 for `r6`'s label for `192.168.1.0/24`, also 25.
- `r6` pops the last label, because `r1`, the next hop, owns the network.

The repair costs four extra hops and 8 bytes of labels, for about 2 seconds.

### What happened

`r2`'s route to `h1`'s network now has a `b` line: out `eth2` to `r3` (10.0.2.1), labels `23/25`.

- 23 is `r3`'s label for `r5`'s loopback, the outer tunnel label.
- 25 is `r5`'s own label for 192.168.1.0/24, learned over the new targeted session to 10.255.0.5.

It is the exact mirror of `r1`'s `23/26` through `r4`. That the two outer labels are both 23 is a coincidence of the order in which the routers allocated labels. Each router picks its own numbers, and in your run they can differ (another run gave `r1` the stack `22/26`).

```quiz
question: "With only r1 protected, the probe still lost about as many replies as with no protection (37 in the run above). Why?"
choices:
  - text: "r1's backup takes as long to activate as SPF"
    why: "r1 switched at once; the captures in Part 2 show requests on the repair path within milliseconds."
  - text: "The echo replies leave r2 on its link to r1, and r2 had no backup for that direction"
    correct: true
    why: "Fast reroute protects the packets the PLR forwards. The replies' PLR is r2, which waited for SPF like before."
  - text: "h2 stopped replying while the link was down"
    why: "h2 answered every request it received; its replies were dropped at r2, whose route pointed at the dead link."
```

## Part 2 — Measure the failover

**Predict.** With both ends protected, how many of the 400 echo requests will go unanswered when you pull the cable? And when IS-IS has converged, will `r1`'s route for 192.168.2.0/24 still have two labels?

**Try it.** Run the probe again and take the `r1–r2` link down while it runs. Before you bring the link back up, look at `r1`'s route and a traceroute. A run while writing this lab, with `tcpdump -nl -i eth2 mpls` running on `r1` and on `r2`:

```text
400 packets transmitted, 400 received, 0% packet loss, time 21717ms
rtt min/avg/max/mdev = 0.030/0.115/0.500/0.095 ms
```

```text
r1: 16:00:28.716406 MPLS (label 23, tc 0, ttl 63) (label 26, tc 0, [S], ttl 63) IP 192.168.1.10 > 192.168.2.10: ICMP echo request, id 2919, seq 93, length 64
r2: 16:00:28.716444 MPLS (label 23, tc 0, ttl 63) (label 25, tc 0, [S], ttl 63) IP 192.168.2.10 > 192.168.1.10: ICMP echo reply, id 2919, seq 93, length 64
```

The same ping, `seq 93`, on both repair paths 38 microseconds apart: the request in `r1`'s tunnel to `r4`, the reply in `r2`'s tunnel to `r5`.

```on:r1
show ip route 192.168.2.0/24
```

```text
Routing entry for 192.168.2.0/24
  Known via "isis", distance 115, metric 60, best
  Last update 00:00:13 ago
  * 10.0.6.0, via eth2, label 26, weight 1
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

```text
 1  192.168.1.1  0.043 ms
 2  *
 3  *
 4  *
 5  *
 6  10.0.2.0  0.032 ms
 7  192.168.2.10  0.024 ms
```

Bring the link back up when you are done (**Bring link up**, or `labctl link mpls-isis-rlfa-failover r1:eth1 up`).

The evidence from that run, one command at a time:

```show
title: "The cut, as the probe and the captures saw it"
text: Step through our run with both ends protected. Each step names the shell it ran in.
simplifies: "One run while writing this lab; the tcpdump lines are wrapped after the label stack, and the route's Last update line is left out."
scene: {type: terminal, host: "h1, r1 and r2", prompt: "#", from: "mpls-isis-rlfa-failover, our run while writing this lab (this README)"}
simulate:
  - caption: "On h1, the probe: 400 pings at 20 a second while the r1–r2 link is pulled. Every one is answered."
    run:
      cmd: ping -i0.05 -c400 -W1 192.168.2.10 | tail -3
      out: |
        400 packets transmitted, 400 received, 0% packet loss, time 21717ms
        rtt min/avg/max/mdev = 0.030/0.115/0.500/0.095 ms
      hl: {"0% packet loss": ok}
  - caption: "tcpdump on r1 and on r2 caught the same ping, seq 93, in two repair tunnels 38 microseconds apart: the request with two labels (23 to reach r4, then 26), the reply with 23 to reach r5, then 25."
    run:
      cmd: tcpdump -nl -i eth2 mpls
      out: |
        r1: 16:00:28.716406 MPLS (label 23, tc 0, ttl 63) (label 26, tc 0, [S], ttl 63)
            IP 192.168.1.10 > 192.168.2.10: ICMP echo request, id 2919, seq 93, length 64
        r2: 16:00:28.716444 MPLS (label 23, tc 0, ttl 63) (label 25, tc 0, [S], ttl 63)
            IP 192.168.2.10 > 192.168.1.10: ICMP echo reply, id 2919, seq 93, length 64
      hl: {"(label 26, tc 0, [S], ttl 63)": warn, "(label 25, tc 0, [S], ttl 63)": warn}
  - caption: "On r1, about ten seconds later: IS-IS has converged, so the normal path itself goes the long way round, via r6 with one label, 26 (r6's label for h2's network)."
    run:
      cmd: show ip route 192.168.2.0/24
      out: |
        Routing entry for 192.168.2.0/24
          Known via "isis", distance 115, metric 60, best
          * 10.0.6.0, via eth2, label 26, weight 1
      hl: {"via eth2, label 26": ok}
  - caption: "On h1, a traceroute on the new path. r6, r5, r4 and r3 switch labels, and Linux drops an expired labeled packet without an answer, so hops 2 to 5 print a star."
    run:
      cmd: traceroute -n -q1 -w1 192.168.2.10
      out: |
         1  192.168.1.1  0.043 ms
         2  *
         3  *
         4  *
         5  *
         6  10.0.2.0  0.032 ms
         7  192.168.2.10  0.024 ms
      hl: {"7  192.168.2.10": ok}
```

```show
title: "The repaired echo request, live on r1's eth2"
text: Start the Probe test, take the r1–r2 link down, and watch. The first packets carry two labels (the repair); after about 2 seconds they carry one (the post-convergence path). Bring the link back up afterwards.
live: {link: "r1:eth2", filter: "mpls", color: "#e8590c"}
simulate:
  - caption: "Repair: r1 pushes [23|26]: 23 to reach r4, 26 for r4 to reach 192.168.2.0/24."
    links: {r1:eth1: down}
    send:
      - {from: h1, to: r1, label: "IP", color: "#e8590c"}
      - {path: [r1, r6, r5], label: "[23|26] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: "23, TTL 63", inner label: "26, S=1, TTL 63", source address: 192.168.1.10, destination: 192.168.2.10}, tag: [outer label, inner label]}
      - {from: r5, to: r4, label: "[26] IP", color: "#e8590c"}
  - caption: "Reply repair: r2 pushes [23|25]: 23 to reach r5, 25 for r5 to reach 192.168.1.0/24."
    send:
      - {from: h2, to: r2, label: "IP", color: "#c2255c"}
      - {path: [r2, r3, r4], label: "[23|25] IP", color: "#c2255c", pdu: {proto: MPLS + IPv4, outer label: "23 (r3's for r5)", inner label: "25, S=1", source address: 192.168.2.10, destination: 192.168.1.10}, tag: [outer label, inner label]}
      - {from: r4, to: r5, label: "[25] IP", color: "#c2255c"}
  - caption: After SPF, both routers use the long way round as their normal path, with a single label each.
    send:
      - {path: [r1, r6, r5, r4, r3], label: "one label · IP", color: "#e8590c"}
      - {from: r3, to: r2, label: "IP", color: "#e8590c"}
      - {path: [r2, r3, r4, r5, r6], label: "one label · IP", color: "#c2255c"}
      - {from: r6, to: r1, label: "IP", color: "#c2255c"}
```

### What happened

Not a single echo request went unanswered: 400 sent, 400 received. The 2.05-second outage from the first lab is gone, although the IS-IS timers are unchanged. Both ends switched to their pre-computed backups as soon as they lost carrier. The capture on `r1`'s `eth2` shows the repair packets with the stack predicted in the last lab: label 23 on top, label 26 with the Bottom of Stack bit `[S]` under it.

Other runs lost 1, a 50 ms gap. In two of them a capture on `r1`'s `eth2` showed where it went. At the moment of the cut, that one echo request left `r1` with `r6`'s label `26` alone instead of the repair stack. `r6` switched it straight back with `r1`'s label `18`.

It bounced between the two (TTL 63, 62, 61 … 6) until it expired: a micro-loop of well under a millisecond.

By the time the route was read, about ten seconds after the cut, `r1`'s route was the post-convergence one: metric 60, via `r6`, a single label 26 (`r6`'s label for 192.168.2.0/24). The repair tunnel was only needed for the 2 seconds between the cut and SPF.

The traceroute has four silent hops in the middle. `r6`, `r5`, `r4` and `r3` are switching labels there. When a labeled packet's TTL expires, the Linux MPLS data plane drops it without sending an Internet Control Message Protocol (ICMP) time-exceeded message. Only `r1` (routing IP) and `r2`'s egress side answer.

RFC 3032 §2.3.2 describes how a label-switching router can answer anyway. It builds the ICMP message, gives it the expired packet's label stack, and sends it on along the label-switched path until it pops out somewhere that can route it back. Whether a router does that is an implementation choice.

```quiz
question: "The probe lost no replies with both ends protected, yet the IGP still took about 2 seconds to converge. How?"
choices:
  - text: "Remote LFA made SPF run faster"
    why: "SPF waited its 2 seconds as before; RLFA adds extra computations, it doesn't speed up the normal one."
  - text: "Each PLR switched to a backup it had computed before the failure, so no packet waited for SPF"
    correct: true
    why: "The repair is local and pre-computed. In FRR the backup waits in zebra; when the interface goes down, IS-IS sends the route again with the backup as its next hop, and the kernel is reprogrammed without waiting for SPF."
  - text: "LDP rerouted the traffic"
    why: "LDP only distributes labels. It supplied the labels for the backups in advance, but it took no part in the switch."
```

```quiz
question: "After IS-IS converges, r1's route for 192.168.2.0/24 has one label (26 in the run shown above). Whose label is it?"
choices:
  - text: "r4's label, the same inner label as in the repair stack"
    why: "The numbers match by coincidence. After convergence r1 pushes the label of its new next hop, r6, as for any LDP route."
  - text: "r6's label for 192.168.2.0/24"
    correct: true
    why: "The new primary next hop is r6, and LDP gives r1 r6's binding for the prefix. No tunnel is needed when the shortest path itself goes the long way."
  - text: "r2's label for its own network"
    why: "r2 advertises implicit null for 192.168.2.0/24, so its label is never pushed; the router before it pops."
```

## Security lens

- A backup path carries the full load of the primary for as long as the repair lasts, through routers and links that normally see none of it. Here, all `r1–r2` traffic suddenly runs four hops round the ring.
- What can go wrong: links on the far side of the ring become congested during a failure, and traffic you filter or monitor on the `r1–r2` link runs unfiltered elsewhere.
- Notice it: watch the backup links' load in a failure drill, as you did here; `show isis route level-2 backup` lists every repair path prepared in advance.
- Stop it: plan capacity for the repair paths, and apply the same policy (filters, monitoring) on every link a repair can use, not only on the primary path.

## Summary

- Fast reroute works in one direction. A backup protects only the packets that its own router forwards, so a two-way conversation needs protection at both ends of the link.
- With only r1 protected, the probe lost about as many replies as with no protection, because the replies died at r2.
- r2's PQ node is r5, the mirror image of r1's choice, r4. Each end needs its own targeted LDP session.
- The switch needs a trigger. Losing carrier is the fastest; where a failure leaves the interface up, BFD can report it.
- In FRR, IS-IS computes the backups in advance and zebra holds them. When an interface goes down, the affected routes are sent to the kernel again with the backup as the next hop.
- The repair is a stopgap. When SPF has run, the route takes the new shortest path with one label, and routers that finish at different moments can cause a micro-loop.
- You protected both ends and pulled the cable. All 400 echo requests were answered in the run shown, although the 2-second SPF delay had not changed; other runs lost one.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Point of Local Repair (PLR) | The router that repairs the packets it forwards itself; r1 for requests, r2 for replies | Fast reroute is one-way |
| PQ node | The router in both P-space and Q-space, where the repair tunnel ends | r2's PQ node |
| Post-convergence path | The new shortest path that replaces the repair once SPF has run | After the repair: the Interior Gateway Protocol (IGP) still converges |
| Micro-loop | Packets bouncing between routers that have not all updated their routes yet | After the repair: the Interior Gateway Protocol (IGP) still converges |
| Local convergence delay | RFC 8333's fix: the PLR stays on its repair path a little longer than everyone else | After the repair: the Interior Gateway Protocol (IGP) still converges |
| Loss of carrier | The interface goes down on both ends; the trigger for the switch in this lab | Who flips to the backup, and what triggers it |
| Bidirectional Forwarding Detection (BFD) | Lightweight hellos, independent of the routing protocol, that detect a dead path | Who flips to the backup, and what triggers it |
| 50 ms target | The protection-switching time generally required in transport networks | Who flips to the backup, and what triggers it |

## Verify

```console
labctl check mpls-isis-rlfa-failover
```

## Further consideration

1. Remote LFA protects the link. If `r2` itself fails, `r1` still tunnels to `r4`, and `r4` forwards towards `r2`. What happens to packets for 192.168.2.0/24, and does that matter?
2. Topology Independent Loop-Free Alternate (TI-LFA) uses Segment Routing to steer the repair along the exact post-convergence path, and needs no targeted sessions. What would its repair stack for 192.168.2.0/24 on `r1` look like on this ring?
3. Why would a real provider still keep the SPF delay short even with full RLFA coverage?

## Reference

- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): Bidirectional Forwarding Detection, June 2010, §1 for why it exists, §6.8.4 for the detection time (Introduction, Concepts, Going deeper)
- [RFC 7490](https://www.rfc-editor.org/rfc/rfc7490.html): Remote Loop-Free Alternate (LFA) Fast Reroute, the PQ node and the repair tunnel (Concepts, Part 1)
- [RFC 5714](https://www.rfc-editor.org/rfc/rfc5714.html): IP Fast Reroute Framework, the repair and micro-loops during convergence (Concepts, Going deeper)
- [RFC 8333](https://www.rfc-editor.org/rfc/rfc8333.html): Micro-loop Prevention by Introducing a Local Convergence Delay, March 2018; abstract for the share of local loops, §5.4 for the delay and when it is allowed (Introduction, Concepts)
- [RFC 5715 §2](https://www.rfc-editor.org/rfc/rfc5715.html#section-2): A Framework for Loop-Free Convergence, what micro-loops do to other traffic (Concepts)
- [RFC 6571 §6](https://www.rfc-editor.org/rfc/rfc6571.html#section-6): LFA applicability, repair time independent of the number of prefixes, and deployment router by router with no protocol change (Concepts, Going deeper)
- [RFC 3032 §2.3.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.3.2): sending ICMP from inside an LSP by copying the label stack (Part 2)
- [FRR source zebra/zebra_nhg.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_nhg.c): backup nexthop groups; routes with only backups installed (Concepts)
- FRR source, IS-IS side (stable/10.4): [isis_circuit.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_circuit.c) and [isis_adjacency.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_adjacency.c) start the switch when the interface or the adjacency goes down, [isis_route.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_route.c) moves each route to its backup (Concepts)
- Live output from this lab (Dec 2026): the 400-ping probes before and after Task 1, the repair captures on `r1` and `r2`, `ip -f mpls route` on `r3`–`r6`, the micro-loop capture on `r1`'s `eth2`
- [RFC 4950](https://www.rfc-editor.org/rfc/rfc4950.html): ICMP extensions for MPLS, how label-switching routers answer traceroute (Part 2)
- [FRR IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis fast-reroute remote-lfa`, `show isis route backup` (Part 1)
- [RFC 7347 §1](https://www.rfc-editor.org/rfc/rfc7347.html#section-1): protection-switching time generally required to be under 50 ms for voice and private line (Introduction, Going deeper)
