# Congestion signalling with ECN

## Before you start

- `ai-ecmp-elephant-flows`: why Artificial Intelligence (AI) collectives create elephant flows and sudden bursts on switch ports.
- `ai-reading-lossless-ethernet-ecn-dcqcn`: Internet Protocol (IP) Explicit Congestion Notification (ECN) codepoints, Transmission Control Protocol (TCP) ECN-Echo (ECE) and Congestion Window Reduced (CWR) feedback, RED marking curves, Data Center Quantized Congestion Notification (DCQCN), and Priority Flow Control (PFC) trade-offs.
- `qos-queuing-aqm` (recommended): Active Queue Management (AQM), Random Early Detection (RED), and Linux `tc`.

## Scenario

Two Graphics Processing Unit (GPU) senders (`gpu1` and `gpu2`) transmit to one GPU receiver (`gpu3`) through `leaf1` and `leaf2` — a classic **incast** fan-in where multiple senders converge on a single egress port (`leaf1` `eth3`). That bottleneck link is shaped to 6 megabits per second (Mbit/s) with a 100-packet tail-drop queue, and `leaf2` adds 5 milliseconds (ms) of propagation delay.

Right now Explicit Congestion Notification (ECN) is disabled on every host and `leaf1` drops packets only when its buffer overflows, spiking queuing delay to ~200 ms and triggering Transmission Control Protocol (TCP) retransmissions. Your job is to enable ECN on the endpoints, configure RED with ECN marking thresholds on `leaf1`, watch congestion signalling happen with zero drops for ECN-capable flows, and compare how Data Center Quantized Congestion Notification (DCQCN) and Priority Flow Control (PFC) operate on real Remote Direct Memory Access (RDMA) fabrics.

| Node | Role | Interfaces |
|---|---|---|
| `gpu1` | GPU sender 1 (host) | eth1 `192.168.1.10/24` → `leaf1` |
| `gpu2` | GPU sender 2 (host) | eth1 `192.168.2.10/24` → `leaf1` |
| `leaf1` | Bottleneck leaf (FRR) | eth1 `192.168.1.1/24` → `gpu1`; eth2 `192.168.2.1/24` → `gpu2`; eth3 `10.0.1.0/31` → `leaf2` (shaped 6 Mbit/s) |
| `leaf2` | Receiver leaf (FRR) | eth1 `10.0.1.1/31` → `leaf1` (5 ms delay); eth2 `192.168.3.1/24` → `gpu3` |
| `gpu3` | GPU receiver (host) | eth1 `192.168.3.10/24` → `leaf2`; iperf3 on ports 5201 and 5202 |

## Concepts for this lab

This section teaches every mechanism the tasks use so you can complete the lab even if you skipped the reading lessons. For deeper background on DCQCN and PFC, see `ai-reading-lossless-ethernet-ecn-dcqcn`.

**Why AI fabrics cannot rely on tail drop.** Ordinary TCP discovers congestion by letting a switch buffer fill completely (**bufferbloat**) and drop a packet at the tail. On a 6 Mbit/s link, a 100-packet queue of 1,500-byte frames holds `150,000 bytes = 1.2 Mbits`, which adds `200 ms` of queuing delay before a single packet drops. Worse, in an AI cluster running RDMA over Converged Ethernet (RoCE) version 2, a single dropped packet forces classic RDMA hardware to discard everything after the gap and retransmit from that sequence number onward (**go-back-N**), stalling an entire training step. AI fabrics therefore signal congestion **before** the buffer fills.

- **IP ECN codepoints (RFC 3168 §5).** Request for Comments (RFC) 3168 repurposes the two least-significant bits of the IP header's Differentiated Services (DS) byte (right after the 6-bit Differentiated Services Code Point (DSCP)) into four values:

```figure
type: header
title: The IP header's Differentiated Services byte (RFC 2474 §3, ECN bits from RFC 3168 §5)
fields:
  - {name: Differentiated Services Code Point, short: DSCP, bits: 6, about: "Traffic class: which queue the packet gets"}
  - {name: Explicit Congestion Notification, short: ECN, bits: 2, highlight: true, about: "00 Not-ECT, 10 ECT(0), 01 ECT(1), 11 CE (congestion experienced)"}
```

| Bits | Name | Meaning |
|---|---|---|
| `00` | `Not-ECT` | Endpoint does not support ECN; a congested switch must drop, never mark. |
| `10` | `ECT(0)` | ECN-Capable Transport (default set by Linux TCP and RoCEv2 senders). |
| `01` | `ECT(1)` | Alternative ECN-Capable Transport codepoint (used by newer low-latency schemes). |
| `11` | `CE` | Congestion Experienced — overwritten by a switch when its queue crosses the marking threshold. |

Notice the safety rule: if a packet arrives with `Not-ECT` (`00`) — such as an Internet Control Message Protocol (ICMP) ping or a host with `tcp_ecn=0` — RED **cannot** mark it `CE` and must drop it instead.

**TCP ECN handshake and feedback loop (RFC 3168 §6).** During the TCP three-way handshake, an ECN-capable sender sets both **ECN-Echo (ECE)** and **Congestion Window Reduced (CWR)** on its `SYN`, and an ECN-capable receiver replies with `ECE=1` on its `SYN-ACK`. Once negotiated, the sender marks data packets `ECT(0)`. When `leaf1` overwrites `ECT(0)` to `CE`, `gpu3` sets `ECE=1` on its next Acknowledgement (ACK). `gpu1` cuts its congestion window (without losing or retransmitting a packet) and sets `CWR=1` on its next data segment so `gpu3` stops echoing `ECE`.

**RED marking thresholds (`Kmin`, `Kmax`, `Pmax`).** A switch running RED with ECN tracks an exponentially weighted moving average (EWMA) of its queue depth against two byte thresholds:
- Below `min` ($K_{min}$, `6,000` bytes here — ~4 packets): marking probability is **0%**, letting brief bursts pass untouched.
- Between `min` and `max` ($K_{max}$, `18,000` bytes — ~12 packets): marking probability rises linearly from `0%` to `probability` ($P_{max}$, `0.1` = 10%). For example, at `12,000` bytes (halfway), `leaf1` marks `5%` of arriving `ECT` packets `CE`.
- Above `max` up to the hard `limit` (`60,000` bytes): RED marks aggressively (or drops `Not-ECT` packets) and tail-drops only if the queue hits `limit`.

```mermaid
flowchart LR
  A["Average queue below Kmin<br/>(6,000 bytes)<br/>mark 0%"] --> B["Between Kmin and Kmax<br/>(6,000 to 18,000 bytes)<br/>mark probability rises linearly<br/>0% to Pmax (10%)"]
  B --> C["Above Kmax<br/>(18,000 bytes)<br/>mark aggressively;<br/>tail drop only at the hard limit"]
```

**DCQCN and PFC on hardware RoCEv2 fabrics.** Because RoCEv2 runs over User Datagram Protocol (UDP) with no TCP `ECE`/`CWR` flags, **DCQCN** (Zhu et al., 2015) uses the exact same switch ECN thresholds (`Kmin`, `Kmax`, `Pmax`), except the receiving Network Interface Card (NIC) sends a dedicated Layer 3 **Congestion Notification Packet (CNP)** (rate-limited to about one per flow every 50 microseconds) back to the sender, which reduces its hardware pacing rate and gradually recovers once CNPs stop. **PFC** (Institute of Electrical and Electronics Engineers (IEEE) 802.1Qbb) is a separate Layer 2 pause frame per priority class that halts an upstream port when an ingress buffer approaches overflow; it prevents drops, but causes head-of-line blocking and can trigger fabric-wide pause storms, so operators always tune `Kmax` well below the PFC pause threshold.

<details class="deeper"><summary>Going deeper: Linux tcp_ecn values (0, 1, 2)</summary>

Linux's `net.ipv4.tcp_ecn` accepts three values: `0` disables ECN completely; `2` (the modern Linux default) accepts ECN on incoming connections when the peer asks for it, but does not request ECN on outbound connections; `1` both requests ECN on outbound Synchronise (SYN) packets and accepts it on inbound connections. In this lab all three hosts start at `0` so you can see tail-drop behaviour first.

</details>

## Part 1 — ECN codepoints on the wire

### Baseline: tail drop and bufferbloat without ECN

Before changing anything, run **Ping during load: gpu1 → gpu3** and **Single flow: gpu1 → gpu3, 8 Mbit/s (6 s)** in **Tests**, then check `leaf1`'s egress queue:

```bash on:leaf1
tc -s qdisc show dev eth3 parent 1:10
```

Before Task 1, `leaf1` prints:

```text
qdisc pfifo 10: parent 1:10 limit 100p
 Sent 3254585 bytes 2177 pkt (dropped 6, overlimits 0 requeues 0) 
 backlog 0b 0p requeues 0
```

Reading the fields:
- `qdisc pfifo 10: parent 1:10 limit 100p`: a 100-packet first-in-first-out tail-drop queue attached under the 6 Mbit/s Hierarchy Token Bucket (HTB) class `1:10`.
- `Sent 3254585 bytes 2177 pkt`: cumulative traffic dequeued out `eth3`.
- `dropped 6`: tail drops once the 100-packet buffer filled up — matching the TCP retransmits you saw in `iperf3`.

Without ECN, `gpu1` sends `Not-ECT` (`00`) packets and `leaf1` lets its 100-packet `pfifo` fill completely (~200 ms of queuing delay) before dropping packets at the tail. TCP reacts only after losing packets and retransmitting them.

```mermaid
sequenceDiagram
  participant S as gpu1 (sender)
  participant L as leaf1 (6 Mbit/s)
  participant R as gpu3 (receiver)
  S->>L: SYN (ECE, CWR)
  L->>R: SYN (ECE, CWR)
  R->>S: SYN-ACK (ECE)
  S->>L: Data (IP ECN = ECT(0))
  Note over L: Queue > Kmin (6 KB)
  L->>R: Data (IP ECN = CE)
  R->>S: ACK (TCP ECE = 1)
  Note over S: Cuts cwnd, zero drops
  S->>R: Data (TCP CWR = 1)
```

```show
title: ECN handshake and congestion feedback loop
text: Simulated. Both endpoints negotiate ECN first, then leaf1 marks CE instead of dropping.
start:
  ports:
    leaf1:eth3: {text: "6 Mbit/s · queue", tone: info}
simulate:
  - caption: With tcp_ecn=1, gpu1 and gpu3 negotiate ECN during the TCP handshake and send data marked ECT(0).
    send:
      - {path: [gpu1, leaf1, leaf2, gpu3], label: "data · ECT(0)", color: "#1c7ed6"}
  - caption: When leaf1's queue crosses Kmin, leaf1 rewrites ECT(0) to CE instead of dropping the packet.
    ports:
      leaf1:eth3: {text: "queue > Kmin · CE", tone: warn}
    send:
      - {path: [leaf1, leaf2, gpu3], label: "data · CE", color: "#e8590c"}
  - caption: gpu3 echoes ECE in its TCP ACK, and gpu1 slows down without retransmitting a single packet.
    send:
      - {path: [gpu3, leaf2, leaf1, gpu1], label: "ACK · ECE", color: "#2b8a3e"}
    ports:
      leaf1:eth3: {text: "queue drains", tone: ok}
```

**Predict:** If you enable `tcp_ecn=1` on `gpu1`, `gpu2`, and `gpu3` right now — while `leaf1` still runs `pfifo` — will `leaf1` mark any packets `CE`, or will queuing delay stay ~200 ms?

**Task 1.** Enable ECN (`net.ipv4.tcp_ecn=1`) on `gpu1`, `gpu2`, and `gpu3`.

```bash on:gpu1
sysctl -w net.ipv4.tcp_ecn=1
```

```bash on:gpu2
sysctl -w net.ipv4.tcp_ecn=1
```

```bash on:gpu3
sysctl -w net.ipv4.tcp_ecn=1
```

```vendors
ios-xe:
  cmd: |
    policy-map AI-FABRIC
     class class-default
      random-detect ecn
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html
junos:
  cmd: |
    set class-of-service drop-profiles ECN-PROFILE interpolate fill-level [ 10 30 ]
    set class-of-service drop-profiles ECN-PROFILE interpolate drop-probability [ 0 10 ]
  doc: https://www.juniper.net/documentation/us/en/software/junos/cos/topics/ref/statement/drop-profiles-edit-cos.html
```

Re-run **Ping during load: gpu1 → gpu3** in **Tests**.

### What happened

Even though `gpu1` and `gpu3` now negotiate ECN and set `ECT(0)` on every data packet, `leaf1` still runs plain `pfifo`, which never inspects or sets ECN bits. The queue still fills to 100 packets and drops at the tail. ECN is a two-sided contract: endpoints must opt in (`ECT`), **and** the congested switch must run an ECN-capable queue.

## Part 2 — Configuring ECN marking thresholds with RED

### Setting `Kmin`, `Kmax`, and `Pmax` on the bottleneck leaf

Replace `leaf1`'s `pfifo` under the 6 Mbit/s HTB class `1:10` with Linux `tc red ... ecn`. The parameters mirror a real DCQCN switch profile:

- `min 6000` ($K_{min}$ = 6 kilobytes (KB), roughly four 1,500-byte packets): marking starts early, keeping queuing delay near 8–20 ms instead of 200 ms.
- `max 18000` ($K_{max}$ = 18 KB, twelve packets): marking probability ramps linearly from 0% at 6 KB to 10% (`probability 0.1`, $P_{max}$) at 18 KB.
- `limit 60000`: hard byte ceiling of the buffer (`60 KB`, kilobytes); packets are tail-dropped only if the queue reaches this limit.
- `avpkt 1500 burst 7 bandwidth 6mbit`: tells Linux RED the average packet size and link rate so it computes the EWMA weight accurately.
- `ecn`: instructs RED to mark `ECT` packets `CE` instead of dropping them.

```mermaid
flowchart TD
  P["Packet arrives at leaf1 eth3"] --> Q{"Average queue depth?"}
  Q -->|"< 6 KB (Kmin)"| E["Enqueue unmarked"]
  Q -->|"6–18 KB (Kmin..Kmax)"| R{"Random draw ≤ P(q)?"}
  R -->|no| E
  R -->|yes| C{"IP header ECT?"}
  C -->|yes| M["Mark CE (11), enqueue"]
  C -->|no| D["Drop packet (early)"]
  Q -->|"> 18 KB (Kmax)"| C
```

```show
title: RED marking curve on leaf1 eth3
text: Simulated. Between Kmin (6 KB) and Kmax (18 KB), leaf1 marks ECT flows instead of dropping.
start:
  ports:
    leaf1:eth3: {text: "RED · 6–18 KB", tone: info}
simulate:
  - caption: gpu1 and gpu2 both burst toward gpu3, pushing leaf1 eth3's queue above 6 KB (Kmin).
    send:
      - {path: [gpu1, leaf1], label: "ECT(0) · 5M", color: "#1c7ed6"}
      - {path: [gpu2, leaf1], label: "ECT(0) · 5M", color: "#2b8a3e", at: 0.15}
    ports:
      leaf1:eth3: {text: "queue 10 KB · mark", tone: warn}
  - caption: leaf1 marks selected packets CE and forwards them; neither flow loses a packet.
    send:
      - {path: [leaf1, leaf2, gpu3], label: "CE marked", color: "#e8590c"}
  - caption: Both senders back off proportionally, holding the queue near Kmin with low latency.
    ports:
      leaf1:eth3: {text: "steady · ~15 ms", tone: ok}
```

**Predict:** After replacing `pfifo` with `red ... ecn` on `leaf1` `eth3`, what will happen to (1) the ping round-trip time during `gpu1`'s upload, (2) TCP retransmits in `iperf3`, and (3) RED's `marked` vs `early` counters?

**Task 2.** Replace `pfifo` on `leaf1` `eth3` (parent `1:10`) with RED and ECN marking.

```bash on:leaf1
tc qdisc replace dev eth3 parent 1:10 handle 13: red limit 60000 min 6000 max 18000 \
  avpkt 1500 burst 7 bandwidth 6mbit probability 0.1 ecn
tc qdisc show dev eth3 parent 1:10
```

```vendors
ios-xe:
  cmd: |
    policy-map AI-FABRIC
     class class-default
      random-detect
      random-detect ecn
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html
eos:
  cmd: |
    interface Ethernet1
     tx-queue 0
      random-detect ecn minimum-threshold 6 kbytes maximum-threshold 18 kbytes max-mark-probability 10
  doc: https://www.arista.com/en/um-eos/eos-qos
```

Run **Ping during load: gpu1 → gpu3** and **Single flow: gpu1 → gpu3, 8 Mbit/s (6 s)** in **Tests**, then inspect **leaf1 ECN marking counters (tc -s qdisc)**:

```bash on:leaf1
tc -s qdisc show dev eth3 parent 1:10
```

```vendors
ios-xe:
  cmd: show policy-map interface GigabitEthernet0/0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html
```

A typical `tc -s qdisc` output after the load test looks like this:

```text
qdisc red 13: parent 1:10 limit 60000b min 6000b max 18000b ecn 
 Sent 3770440 bytes 2510 pkt (dropped 1, overlimits 103 requeues 0) 
 backlog 0b 0p requeues 0
  marked 102 early 1 pdrop 0 other 0 
```

Reading every counter on the bottom line:
- `marked 102`: packets carrying `ECT(0)` that RED marked `CE` and **forwarded** instead of dropping — slowing `gpu1`'s TCP sender with **0 retransmits**.
- `early 1`: probabilistic early drops on `Not-ECT` packets (for example, an ICMP `ping` packet sent during the load test, because `ping` uses `Not-ECT` `00` and cannot be marked!). With only ECN-capable TCP running, `early` stays `0`.
- `pdrop 0`: hard tail drops when the queue exceeds `limit` (`60000b`); `0` proves the buffer never overflowed.
- `overlimits 103`: total RED congestion actions (`marked` + `early`).

### What happened

Queuing delay collapsed from ~200 ms down to roughly 13–25 ms, `iperf3` sustained the full ~5.7 Mbit/s TCP payload rate with **zero** retransmissions, and `tc -s qdisc` showed a rising `marked` counter with `pdrop 0`. RED kept the average queue pinned near `Kmin`, using `CE` marks to throttle `gpu1` before the buffer ever filled.

> **Think about it:** What would happen if you set `gpu1` back to `net.ipv4.tcp_ecn=0` while RED stays configured with `ecn`? Try it briefly (`sysctl -w net.ipv4.tcp_ecn=0`, run the test, then set it back to `1`) and watch `early` drops vs `marked`.

## Part 3 — DCQCN feedback and PFC trade-offs

### Watching a two-GPU incast, and how hardware RoCEv2 differs

Start **Single flow: gpu1 → gpu3, 8 Mbit/s (6 s)** and **Two-GPU incast: gpu2 sends 5 Mbit/s (6 s)** together in **Tests**. Both flows share the 6 Mbit/s link (~3 Mbit/s each) while `leaf1` marks `CE` packets on both streams.

On a real RoCEv2 AI cluster, the switch performs this exact ECN marking step, while the NICs replace TCP's `ECE`/`CWR` with **DCQCN**:

1. The receiving RDMA NIC sees `CE` and sends a small **CNP** back to the sender (rate-limited, typically at most one CNP per flow every 50 microseconds).
2. The sending RDMA NIC cuts its transmission rate and gradually ramps back up once CNPs stop arriving.
3. **PFC** sits behind ECN as a last-resort safety net: if an incast burst arrives faster than one round-trip time of DCQCN feedback, the switch sends an IEEE 802.1Qbb **PFC pause** frame upstream to halt that traffic class before the buffer overflows.

```show
title: DCQCN vs PFC pause storm during a sharp incast
text: Simulated. Hardware RoCEv2/PFC cannot run in containers; this compares ECN-first vs PFC-only.
start:
  ports:
    leaf1:eth3: {text: "ECN 6 KB · PFC 48 KB", tone: info}
simulate:
  - caption: Under DCQCN, leaf1 marks CE at 6 KB; gpu3 sends a CNP and gpu1/gpu2 slow down before the buffer nears 48 KB.
    send:
      - {path: [leaf1, leaf2, gpu3], label: "RoCEv2 · CE", color: "#e8590c"}
      - {path: [gpu3, leaf2, leaf1, gpu1], label: "CNP", color: "#2b8a3e", at: 0.3}
    ports:
      leaf1:eth3: {text: "no PFC needed", tone: ok}
  - caption: If ECN is missing or tuned too late, leaf1's buffer hits the PFC threshold and sends a Layer 2 PAUSE upstream.
    ports:
      leaf1:eth3: {text: "PFC PAUSE!", tone: bad}
    send:
      - {from: leaf1, to: gpu1, label: "PFC PAUSE", color: "#c92a2a"}
      - {from: leaf1, to: gpu2, label: "PFC PAUSE", color: "#c92a2a"}
  - caption: The pause halts ALL flows in that priority class — including innocent traffic destined for uncongested ports (head-of-line blocking).
    ports:
      leaf1:eth1: {text: "paused · HoL", tone: warn}
      leaf1:eth2: {text: "paused · HoL", tone: warn}
```

**Predict:** Why must $K_{max}$ (the ECN ceiling) always be set *below* the PFC pause threshold on an AI switch port?

### What happened

In the two-GPU incast, ECN kept both flows sharing the 6 Mbit/s link smoothly without tail drops. In a lossless RoCEv2 fabric, setting $K_{min}$ and $K_{max}$ well below the PFC pause threshold gives DCQCN time to slow the senders end-to-end; if $K_{min}$ is set above the PFC threshold, PFC fires first, halting upstream links and spreading congestion backwards across the fabric before ECN ever gets a chance to act.

## Implementation notes

- **Linux `tc qdisc replace` handle quirk.** Replacing `pfifo` (handle `10:`) with `red` using the same handle `10:` fails with `Invalid qdisc name`; using a fresh handle (`13:`) swaps the qdisc cleanly in one command.
- **No RoCEv2 or PFC in containerlab.** Linux veth pairs do not implement IEEE 802.1Qbb PFC pause frames or RDMA hardware offload. This lab runs real IP ECN codepoints (`ECT(0)` → `CE`) and real `tc red` thresholds over TCP so you can observe the exact switch marking mechanics, and models DCQCN CNPs and PFC pause propagation in the Simulate cards.
- **Byte thresholds vs delay thresholds.** `tc red` uses byte thresholds (`min`/`max`) just like switch hardware weighted RED profiles (`Kmin`/`Kmax`), which must be retuned if link speed changes. `fq_codel` (RFC 8290) uses sojourn time instead, adapting automatically across link speeds.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ai-congestion-ecn
```

## Further consideration

1. Suppose a 400-gigabit AI fabric has a 10-microsecond round-trip time across the spines. How many bytes are "in flight" (the bandwidth-delay product) on one link, and why does that number set a floor on how small $K_{min}$ can be without under-utilizing the link?
2. If one misbehaving host ignores ECN and CNPs while PFC is enabled on the fabric, how can that single host cause a **PFC pause storm** that slows down unrelated training jobs on other leaves?
3. Why do some modern AI Ethernet designs (such as Ultra Ethernet) aim to eliminate PFC altogether by adding selective retransmission and packet spraying at the transport layer?
4. In Part 2, you marked packets on `leaf1` `eth3` (egress). On a real multi-port switch with a shared packet buffer, why is ECN marking also applied at egress queues rather than ingress ports?

## Reference

- [RFC 3168 §5, §6](https://www.rfc-editor.org/rfc/rfc3168): IP ECN codepoints (`Not-ECT`, `ECT(0)`, `ECT(1)`, `CE`) and TCP `ECE`/`CWR` signalling (Parts 1–2)
- [Zhu et al., "Congestion Control for Large-Scale RDMA Deployments" (2015)](https://dl.acm.org/doi/10.1145/2785956.2787484): DCQCN, `Kmin`/`Kmax`/`Pmax`, and CNP feedback (Parts 2–3)
- [RFC 7567](https://www.rfc-editor.org/rfc/rfc7567): IETF recommendations for Active Queue Management (Part 2)
- [RFC 8290](https://www.rfc-editor.org/rfc/rfc8290): Flow Queue CoDel (Implementation notes)
- [tc-red(8)](https://man7.org/linux/man-pages/man8/tc-red.8.html): Linux RED qdisc and `ecn` flag (Part 2)
- [Cisco IOS QoS Command Reference, Q–R](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html), [S–Z](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html): `random-detect ecn`, `show policy-map interface` (Parts 1–2)
- [Arista EOS QoS User Manual](https://www.arista.com/en/um-eos/eos-qos): `random-detect ecn` thresholds (Part 2)
- [Juniper Junos CoS drop-profiles](https://www.juniper.net/documentation/us/en/software/junos/cos/topics/ref/statement/drop-profiles-edit-cos.html): RED fill-level and probability profiles (Part 1)
