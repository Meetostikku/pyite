# Lossless Ethernet: ECN, DCQCN, and Priority Flow Control

Traditional Ethernet is "best effort". When a switch's egress buffer fills up, it simply drops the arriving packet (**tail drop**). The endpoint's Transmission Control Protocol (TCP) stack notices the gap and retransmits. On an Artificial Intelligence (AI) cluster running Remote Direct Memory Access (RDMA) over Converged Ethernet (RoCE) version 2, tail drop is catastrophic.

This lesson explains why AI fabrics signal congestion *before* buffers overflow. It walks through **Explicit Congestion Notification (ECN)** and **Data Center Quantized Congestion Notification (DCQCN)** step by step, and shows what **Priority Flow Control (PFC)** trades away.

## Why incast and packet loss wreck AI collectives

Picture 32 Graphics Processing Units (GPUs) finishing a step at the exact same microsecond and all sending data to one receiver GPU through the same egress switch port. That many-to-one fan-in is called **incast**. Even on a 1:1 non-blocking fabric, the receiver's single port can only drain at its own speed, say 400 gigabits per second (Gbit/s), the top speed of a DGX H100 GPU card, while 32 senders pour traffic toward it. The egress queue fills in microseconds.

When a traditional switch drops a packet at the tail of that queue, two bad things happen:

1. **Bufferbloat before the drop:** Every packet queued behind the burst waits through the entire full buffer. The extra delay is the buffer's size divided by the port's speed. So a deep buffer on a slow port adds far more delay than a shallow one on a fast port.
2. **Go-back-N penalty in RoCEv2:** Classic RoCEv2 hardware keeps the Network Interface Card (NIC) simple, with no TCP-style Selective Acknowledgment (SACK). The receiving card detects a loss only as a break in the packet sequence numbers. Say packet #100 is dropped while #101–#150 are already in flight. The receiver discards #101–#150 too and returns a negative acknowledgment (NAK) for #100. The sender then **retransmits everything from #100 on** (go-back-N). One dropped packet wastes dozens of healthy ones and stalls the whole synchronized collective.

### Why Microsoft needed more than pause frames

In 2015 engineers from Microsoft and Mellanox (Zhu et al.) explained why Microsoft was deploying RDMA
in its data centers. At 40 Gbit/s, ordinary TCP used over 20% of the CPU cycles across all cores of a
16-core server to keep the link full, while the RDMA client used under 3%. A 2-kilobyte message took
25.4 microseconds over TCP and 1.7 with an RDMA read or write. As they put it, a core spent on TCP is
a core that can't be sold as a virtual machine.

RDMA grew up on InfiniBand, a separate network whose links never drop for lack of buffer: each hop
sends only when the next has room. Operators didn't want two networks in one data center, so RoCEv2
carries RDMA over Ethernet and IP, made lossless by **Priority Flow Control (PFC)**: a switch whose
queue fills tells its upstream neighbor to pause. But PFC pauses a whole port and priority, not one
flow. In their test fabric, a "victim" flow that never went near a congested receiver expected
20 Gbit/s and got 10. It fell to 4.5 Gbit/s when two more senders joined the incast, because the
pauses cascaded back through the fabric.

**Their decision: keep PFC as the safety net, and add congestion control per flow in the network
cards, DCQCN, which needs only standard marking and ECN from the switches.** That is this lesson's
order: ECN and marking first, DCQCN next, PFC and its hazards last.

```show
title: A pause that hits the wrong flow, and the per-flow fix
text: Two senders converge on one receiver while a third flow goes somewhere else.
simplifies: One spine and three leaves stand for Microsoft's three-tier test fabric; the 10 and 4.5 Gbit/s are the paper's measurements, not computed here.
stage:
  nodes:
    spine: {at: [550, 40], kind: switch}
    leaf1: {at: [250, 220], kind: switch}
    leaf2: {at: [550, 250], kind: switch}
    leaf3: {at: [850, 220], kind: switch}
    s1: {at: [100, 380], kind: host}
    s2: {at: [250, 380], kind: host}
    vs: {at: [400, 380], kind: host, label: victim sender}
    vr: {at: [550, 400], kind: host, label: victim receiver}
    r: {at: [850, 380], kind: host, label: receiver}
  links: [s1-leaf1, s2-leaf1, vs-leaf1, leaf1-spine, spine-leaf2, leaf2-vr, spine-leaf3, leaf3-r]
simulate:
  - caption: s1 and s2 both send to the receiver, an incast. leaf3's queue toward it fills.
    send:
      - {path: [s1, leaf1, spine, leaf3, r], label: RDMA, color: "#e8590c"}
      - {path: [s2, leaf1, spine, leaf3, r], label: RDMA, color: "#e8590c", at: 0.3}
    ports: {leaf3:r: {text: queue full, tone: bad}}
  - caption: PFC. leaf3 sends PAUSE to the spine, and the spine, now filling too, pauses leaf1. A pause stops a whole port and priority, not one flow.
    send:
      - {from: leaf3, to: spine, label: PAUSE, color: "#c92a2a"}
      - {from: spine, to: leaf1, label: PAUSE, color: "#c92a2a", at: 0.6}
    ports: {leaf1:spine: {text: paused, tone: warn}}
  - caption: The victim flow from vs to vr never touches leaf3, yet it waits behind the pause on leaf1's uplink. In Microsoft's test such a flow got 10 Gbit/s instead of 20, then 4.5.
    send:
      - {path: [vs, leaf1, spine, leaf2, vr], label: victim flow, color: "#868e96"}
    ports: {leaf1:vs: {text: victim · 10G, tone: bad}}
  - caption: "In the end, DCQCN (2015): leaf3 marks packets with ECN, the receiver's card sends a Congestion Notification Packet back, and s1 and s2 slow down before a pause is needed."
    ports: {leaf1:spine: null, leaf1:vs: null, leaf3:r: {text: ECN marking, tone: ok}}
    send:
      - {path: [s1, leaf1, spine, leaf3, r], label: ECN marked, color: "#1c7ed6"}
      - {path: [r, leaf3, spine, leaf1, s1], label: CNP, color: "#2b8a3e", at: 0.8}
```

<details class="deeper"><summary>Going deeper: two real RoCE loss stories</summary>

Microsoft's DCQCN paper measured that, on the cards it used, throughput fell off rapidly once the
packet loss rate passed about 0.1%, and that the go-back-N cost grows with message size. Its RoCE
deployment report (Guo et al. 2016) tells a worse story: an early transport restarted a whole
message from packet 0 after any loss ("go-back-0"). A switch dropping 1 packet in 256, with 4-megabyte
(MB) messages of about 4,000 packets, left the link fully busy while applications made no
progress, a **livelock**. Moving to go-back-N fixed it, at a worst-case waste of one round trip's
worth of data per loss.

</details>

```show
title: Incast, tail drop and go-back-N
text: Three senders finish a step together and all send to one receiver.
simplifies: "Three senders stand in for 32; packet numbers shortened to #100 and #101."
stage:
  nodes:
    gpu1: {at: [100, 60], kind: host}
    gpu2: {at: [100, 200], kind: host}
    gpu3: {at: [100, 340], kind: host}
    leaf1: {at: [480, 200], kind: switch}
    rx: {at: [880, 200], kind: host, label: receiver GPU}
  links: [gpu1-leaf1, gpu2-leaf1, gpu3-leaf1, leaf1-rx]
simulate:
  - caption: All three senders pour data into leaf1 at once. The egress port toward rx drains at one port's speed, so its queue fills in microseconds.
    send:
      - {path: [gpu1, leaf1], label: data, color: "#e8590c"}
      - {path: [gpu2, leaf1], label: data, color: "#e8590c"}
      - {path: [gpu3, leaf1], label: data, color: "#e8590c"}
    ports: {leaf1:rx: {text: queue full, tone: bad}}
  - caption: "With no room left, leaf1 tail-drops gpu1's packet #100. Everything queued behind the burst has already waited through the full buffer."
    send: [{path: [gpu1, leaf1], label: "#100", color: "#e8590c", drop: "tail drop · queue full"}]
  - caption: "Packets #101 and on arrive at rx. A classic RoCEv2 NIC has no selective acknowledgment, so it discards them and asks for everything again from #100."
    send: [{path: [leaf1, rx], label: "#101…#150", color: "#e8590c"}, {path: [rx, leaf1, gpu1], label: "resend from #100", color: "#c92a2a", at: 0.5}]
```

Lossless AI fabrics avoid tail drop with two complementary mechanisms: **ECN** tells senders to slow down early, and **PFC** pauses the upstream link at the last second if a buffer is about to overflow anyway.

```quiz
question: "Why does one dropped RoCEv2 packet hurt far more than one dropped TCP segment usually does?"
choices:
  - text: "Classic RoCEv2 NICs use go-back-N, so every packet sent after the lost one is discarded and resent"
    correct: true
    why: "Without selective acknowledgment, one loss throws away dozens of good packets and stalls the collective."
  - text: "RoCEv2 packets are much larger"
    why: "Size isn't the issue; the recovery method is."
  - text: "RoCEv2 can't detect a lost packet"
    why: "It detects it at once; the trouble is that it resends everything from that point."
```

## IP ECN codepoints (RFC 3168)

The Internet Protocol (IP) header has an 8-bit Differentiated Services (DS) byte, once called Type of Service. Its first 6 bits are the Differentiated Services Code Point (DSCP), which picks the packet's traffic class. Request for Comments (RFC) 3168 §5 uses the **last two bits** (bits 6 and 7) to carry ECN signals:

```figure
type: header
title: The IP header's Differentiated Services byte
note: "Layout from RFC 2474 §3. ECN bits from RFC 3168 §5."
fields:
  - {name: Differentiated Services Code Point, short: DSCP, bits: 6, about: "Traffic class: which queue the packet gets"}
  - {name: Explicit Congestion Notification, short: ECN, bits: 2, highlight: true, about: "00 Not-ECT, 10 ECT(0), 01 ECT(1), 11 CE (congestion experienced)"}
```

| Bits | Codepoint | Set by | Meaning |
|---|---|---|---|
| `00` | `Not-ECT` | Sender | Endpoint is not ECN-capable; a congested switch MUST drop, never mark. |
| `10` | `ECT(0)` | Sender | ECN-Capable Transport, the codepoint classic ECN senders use. |
| `01` | `ECT(1)` | Sender | Alternate ECN-Capable Transport; Low Latency, Low Loss and Scalable throughput (L4S) senders use it (RFC 9331). |
| `11` | `CE` | Switch / Router | Congestion Experienced — overwritten by a congested switch instead of dropping. |

Notice the safety rule: a switch may ONLY overwrite `ECT(0)` or `ECT(1)` to `CE`. If a packet arrives with `Not-ECT` (`00`), the sender does not understand ECN marks, so the switch must drop it to signal congestion.

```show
title: The switch marks ECT packets and drops Not-ECT ones
text: Two packets arrive at a congested egress queue, one from an ECN-capable sender and one from a sender without ECN.
simplifies: One switch; the marking threshold is drawn as a port chip.
stage:
  nodes:
    gpu1: {at: [100, 80], kind: host, label: ECN-capable}
    gpu2: {at: [100, 320], kind: host, label: no ECN}
    leaf1: {at: [480, 200], kind: switch}
    rx: {at: [880, 200], kind: host}
  links: [gpu1-leaf1, gpu2-leaf1, leaf1-rx]
start:
  ports: {leaf1:rx: {text: past threshold, tone: warn}}
simulate:
  - caption: gpu1's packet arrives with ECN bits 10, ECT(0). leaf1 overwrites them with 11, CE, and forwards it. Nothing is lost.
    send:
      - path: [gpu1, leaf1, rx]
        label: data
        color: "#e8590c"
        pdu: {proto: IPv4, DSCP: 26, ECN: "11 CE (was 10 ECT(0))"}
        new: [ECN]
  - caption: gpu2's packet arrives with ECN bits 00, Not-ECT. Its sender wouldn't understand a mark, so the only signal leaf1 may give is a drop.
    send:
      - from: gpu2
        to: leaf1
        label: data
        color: "#e8590c"
        drop: "Not-ECT · must drop"
        pdu: {proto: IPv4, DSCP: 26, ECN: "00 Not-ECT"}
```

```quiz
question: "A congested switch receives a packet whose ECN bits are 00. What must it do?"
choices:
  - text: "Drop it, because Not-ECT means the sender doesn't understand marks"
    correct: true
    why: "Only ECT(0) or ECT(1) may be overwritten with CE."
  - text: "Mark it CE"
    why: "A CE mark on a Not-ECT packet would be ignored, so congestion would never be signaled."
  - text: "Forward it unchanged"
    why: "The queue is congested; doing nothing signals nothing."
```

## How TCP carries ECN feedback (RFC 3168 §6)

IP carries the forward congestion mark (`ECT(0)` → `CE`) from switch to receiver, but the **sender** is the one who must slow down. In TCP, two flags in the TCP header close the loop:

1. **Negotiation during the handshake:** An ECN-capable client sends its opening synchronize (`SYN`) segment with both **ECN-Echo (ECE)** and **Congestion Window Reduced (CWR)** set. An ECN-capable server replies with `SYN-ACK` (synchronize-acknowledge) carrying `ECE=1` (`CWR=0`). Only if both sides agree does the sender mark data packets `ECT(0)`.
2. **Switch marks `CE`:** When the bottleneck switch's queue passes its threshold, it changes the IP header's ECN bits from `10` (`ECT(0)`) to `11` (`CE`) and forwards the packet — **zero loss**.
3. **Receiver echoes `ECE`:** The receiver sees `CE` in the IP header and sets `ECE=1` on every outgoing TCP Acknowledgment (ACK) back to the sender.
4. **Sender slows down and signals `CWR`:** The sender cuts its congestion window (just as it would on a single loss, at most once per round-trip time) and sets `CWR=1` on its next data segment so the receiver stops echoing `ECE`.

```show
title: The TCP ECN loop, one flag at a time
text: The four steps above, as they happened on one TCP connection through a 6 Mbit/s bottleneck queue with RED and ECN.
simplifies: One data packet and one acknowledgment stand in for a window of each. The CE mark is seen arriving at the receiver; the switch's own counters show it set the mark.
scene:
  type: ladder
  from: "throwaway run of ai-congestion-ecn after Task 2, tcpdump -v at gpu1 and gpu3, iperf3 -b 8M"
  parties: [{tx: "sender (gpu1)"}, {sw: "bottleneck (leaf1)"}, {rx: "receiver (gpu3)"}]
simulate:
  - caption: "The handshake agrees on ECN. The SYN carries ECE and CWR, which tcpdump prints as flags [SEW]; the SYN-ACK answers with ECE alone, [S.E]."
    send:
      - {from: tx, to: rx, label: "SYN, ECE+CWR: I can do ECN", time: "0 ms", pdu: {proto: TCP SYN, Flags: "[SEW]", ECE: "1", CWR: "1"}, tag: [Flags]}
      - {from: rx, to: tx, label: "SYN-ACK, ECE: so can I", time: "+0.15 ms", pdu: {proto: TCP SYN-ACK, Flags: "[S.E]", ECE: "1", CWR: "0"}, tag: [Flags]}
  - caption: "Data leaves marked ECT(0). The switch's queue is past its threshold, so it rewrites the two ECN bits to CE (11) and forwards the packet. The receiver gets bytes 28998 to 30446 marked CE."
    send:
      - {from: tx, to: sw, label: "data, ECT(0)", pdu: {proto: IPv4 + TCP, IP ECN: "10 ECT(0)"}, tag: [IP ECN]}
      - {from: sw, to: rx, label: "data 28998:30446, now CE", pdu: {proto: IPv4 + TCP, IP ECN: "11 CE", Seq: "28998:30446"}, new: [IP ECN], tag: [IP ECN]}
    mark: {sw: {text: "past Kmin: mark CE", tone: warn}}
  - caption: "The receiver sees CE and sets ECE on its acknowledgment for those bytes, ack 30446."
    send:
      - {from: rx, to: tx, label: "ACK 30446, ECE: you were marked", pdu: {proto: TCP ACK, Flags: "[.E]", Ack: "30446", ECE: "1"}, new: [ECE], tag: [Flags]}
  - caption: "The sender cuts its congestion window as if one packet were lost, and sets CWR on its next segment, 56.6 ms after the SYN. No packet was dropped: the run's test sent 5.77 Mbit/s with 0 retransmits."
    send:
      - {from: tx, to: sw, label: "data 69542, CWR: window cut", time: "+56.6 ms", pdu: {proto: IPv4 + TCP, Flags: "[.W]", Seq: "69542", CWR: "1", IP ECN: "10 ECT(0)"}, new: [CWR], tag: [Flags]}
    mark: {tx: {text: window cut, tone: info}}
```

```mermaid
sequenceDiagram
  participant S as Sender
  participant SW as Bottleneck Switch
  participant R as Receiver
  S->>R: SYN (ECE=1, CWR=1)
  R->>S: SYN-ACK (ECE=1)
  S->>SW: Data (IP = ECT(0))
  Note over SW: Queue crosses Kmin
  SW->>R: Data (IP = CE)
  R->>S: ACK (TCP ECE=1)
  Note over S: Cuts cwnd (0 drops)
  S->>R: Data (TCP CWR=1)
```

```quiz
question: "Who sets the ECE flag in TCP, and why?"
choices:
  - text: "The receiver, on its acknowledgments, to tell the sender that a packet arrived marked CE"
    correct: true
    why: "The mark travels forward in IP; ECE carries it back to the sender who must slow down."
  - text: "The switch, when its queue passes the threshold"
    why: "The switch marks the IP header; it never touches TCP flags."
  - text: "The sender, to show it has slowed down"
    why: "That's CWR; ECE is the receiver's echo."
```

## RED / WRED marking thresholds (`Kmin`, `Kmax`, `Pmax`)

Switches don't wait for the queue to be full before marking `CE`. Nor do they flip at once from marking nothing to marking everything, which would make every flow back off in lockstep. Instead, they run **Random Early Detection (RED)**, or **Weighted Random Early Detection (WRED)** with settings per traffic class. It uses three parameters:

- **`Kmin` (`min`):** The lower queue threshold (in bytes). When the queue average is below `Kmin`, marking probability is **0%** — short, healthy microbursts pass unmarked.
- **`Kmax` (`max`):** The upper queue threshold. Between `Kmin` and `Kmax`, the marking probability rises **linearly** from `0` to `Pmax`.
- **`Pmax` (`probability`):** The maximum marking probability at `Kmax` (for example, `0.10` = 10%).

Above `Kmax`, what happens depends on the implementation:

- DCQCN's marking curve jumps to probability 1: every `ECT` packet is marked.
- Linux `tc red` with `ecn` does the same unless `harddrop` is set, and drops every `Not-ECT` packet.
- RFC 3168 §7 recommends the opposite: drop rather than mark while the average queue is above the upper threshold. That protects against senders that ignore marks.
- A full buffer (`limit`) always drops.

```mermaid
flowchart LR
  A["Average queue below Kmin<br/>(6,000 bytes)<br/>mark 0%"] --> B["Between Kmin and Kmax<br/>(6,000 to 18,000 bytes)<br/>mark probability rises linearly<br/>0% to Pmax (10%)"]
  B --> C["Above Kmax<br/>(18,000 bytes)<br/>mark every ECT packet (DCQCN, Linux red ecn);<br/>tail drop at the hard limit"]
```

**Worked example.** Suppose an egress port has `Kmin = 6,000` bytes, `Kmax = 18,000` bytes, and `Pmax = 0.10` (10%):

- Average queue = `4,000` bytes (`< Kmin`): marking probability = **0%**.
- Average queue = `12,000` bytes (halfway between 6,000 and 18,000): `P = 0.10 × (12,000 − 6,000) / (18,000 − 6,000) = 0.05` (**5%** of arriving `ECT` packets are marked `CE`).
- Average queue = `18,000` bytes (`= Kmax`): marking probability = **10%**.

```show
title: RED marks more as the queue grows
text: The worked example's port, Kmin 6,000 bytes, Kmax 18,000 bytes, Pmax 10%.
simplifies: One sender and the average queue depth only; marking is random, so one of each kind of packet is shown.
stage:
  nodes:
    tx: {at: [100, 200], kind: host, label: sender}
    sw: {at: [500, 200], kind: switch}
    rx: {at: [900, 200], kind: host, label: receiver}
  links: [tx-sw, sw-rx]
tables:
  "sw: egress queue":
    columns: [average depth, mark probability]
    rows:
      - ["4,000 B", "0%"]
simulate:
  - caption: Below Kmin, a short microburst passes with no marks at all.
    send: [{path: [tx, sw, rx], label: "ECT(0)", color: "#e8590c"}]
    ports: {sw:rx: {text: "4,000 B", tone: ok}}
  - caption: Halfway between Kmin and Kmax, about one packet in twenty is marked CE. Only a few flows back off, and not all at the same moment.
    tables: {"sw: egress queue": {set: [["12,000 B", "5%"]]}}
    ports: {sw:rx: {text: "12,000 B", tone: warn}}
    send: [{path: [tx, sw, rx], label: "ECT(0)", color: "#e8590c"}, {path: [tx, sw, rx], label: CE, color: "#c92a2a", at: 0.2}]
  - caption: At Kmax, 10% are marked. Above it a DCQCN-style switch marks every ECT packet, and only at the hard buffer limit does it tail-drop.
    tables: {"sw: egress queue": {set: [["18,000 B", "10%"]]}}
    ports: {sw:rx: {text: "18,000 B", tone: bad}}
```

Why does RED track an **exponentially weighted moving average (EWMA)** of the queue rather than its depth right now? Because two packets that happen to arrive together should not panic senders. Only a lasting queue that fails to drain should trigger marks. With Linux `tc red`, `avpkt` and `burst` set how quickly the average follows the real queue. A fast-moving average reacts to bursts sooner and smooths less.

DCQCN's switch rule is borrowed from Data Center TCP (DCTCP): an arriving packet is marked when the egress queue length exceeds the threshold.

```quiz
question: "With Kmin 6,000 B, Kmax 18,000 B and Pmax 10%, what fraction of ECT packets is marked at an average queue of 12,000 B?"
choices:
  - text: "5%"
    correct: true
    why: "12,000 B is halfway from Kmin to Kmax, so the probability is half of Pmax."
  - text: "10%"
    why: "That's the probability at Kmax, 18,000 B."
  - text: "0%"
    why: "That's only below Kmin; 12,000 B is above it."
```

```quiz
question: "Why does RED raise the marking probability gradually instead of marking everything once the queue passes one threshold?"
choices:
  - text: "So flows back off a few at a time, not all together in lockstep"
    correct: true
    why: "Synchronized backoff empties the queue and leaves the link idle, then everyone ramps up together again."
  - text: "To save the switch's processing power"
    why: "Marking is cheap; the ramp is about how senders react."
  - text: "Because ECN bits can only be set on some packets"
    why: "Any ECT packet can be marked; the switch chooses not to mark them all."
```

## DCQCN: ECN feedback for RoCEv2

RoCEv2 runs over User Datagram Protocol (UDP), so it has no TCP `ECE` or `CWR` flags. **Data Center Quantized Congestion Notification (DCQCN)** (Zhu et al., 2015) closes the exact same loop in RDMA NIC hardware:

1. **Switch (Congestion Point):** Runs the exact same `Kmin`, `Kmax`, `Pmax` ECN marking curve on its egress queue and flips `ECT(0)` to `CE`.
2. **Receiver NIC (Notification Point):** When it receives a `CE`-marked RoCEv2 packet, it sends a tiny **Congestion Notification Packet (CNP)** straight back to the sender. The CNP is an IP and UDP packet to port 4791. It carries an InfiniBand Base Transport Header (BTH) with the CNP opcode (`0x81`) and the sender's Queue Pair (QP) number, then 16 reserved bytes and a checksum. To avoid flooding the reverse path, the receiver limits how often it sends CNPs. The DCQCN paper sends at most one per flow every 50 microseconds. NVIDIA's current cards expose this as `min_time_between_cnps`, default 4 microseconds, per port.
3. **Sender NIC (Reaction Point):** Keeps a current sending rate `Rc`, a target rate `Rt`, and a congestion factor `α` (alpha):
   - **Rate decrease:** On a CNP, the sender remembers its current rate as the target (`Rt = Rc`). It cuts the current rate (`Rc = Rc × (1 − α/2)`) and raises `α` (`α = (1 − g) × α + g`), so repeated CNPs cut harder. `α` starts at 1, so the first CNP halves the rate.
   - **Rate recovery:** When CNPs stop arriving, `α` decays (`α = (1 − g) × α` each period with no CNP). A timer and a byte counter then drive the rate back up in three phases. **Fast recovery** is five steps of `Rc = (Rt + Rc)/2`, halving the gap to the target each time. In **additive increase**, `Rt` grows by a fixed step `R_AI` and `Rc` keeps halving the gap. **Hyper increase** is a faster ramp with a larger step. For its details the paper refers to Quantized Congestion Notification (QCN), the earlier Ethernet standard it builds on; NVIDIA's cards call the step `rpg_hai_rate`.

<details class="deeper"><summary>Going deeper: DCQCN's numbers, from the paper and from a NIC</summary>

The parameters are worth seeing side by side, because the paper's values and a product's defaults
differ, and neither is a universal truth.

| Parameter | DCQCN paper, Microsoft's 40 Gbit/s deployment | NVIDIA DOCA DCQCN defaults |
|---|---|---|
| CNP spacing | one per flow per 50 µs | `min_time_between_cnps` 4 µs, per port |
| `α` update period without CNP | 55 µs | `dce_tcp_rtt` 1 µs |
| gain `g` | 1/256 | `dce_tcp_g` 1019 (fixed point, of 1024) |
| rate-increase timer | 55 µs | `rpg_time_reset` 300 µs |
| byte counter | 10 MB | `rpg_byte_reset` 32,767 × 64 bytes |
| additive / hyper step | `R_AI` 40 Mbit/s (fluid model) | `rpg_ai_rate` 5 Mbit/s, `rpg_hai_rate` 50 Mbit/s |
| switch marking | `Kmin` 5 kilobytes (KB), `Kmax` 200 KB, `Pmax` 1% | set on the switch, not the NIC |

Two design points from the paper explain the shape. There is no slow start: a flow begins at line
rate, because most flows are short and start alone. And RED-style probabilistic marking with a
small `Pmax` works better than DCTCP's "mark everything above K", because CNPs are driven by a
timer: with probabilistic marks, a faster flow is more likely to collect CNPs and slow down,
which makes competing flows converge to a fair share.

</details>

```show
title: DCQCN closes the loop in NIC hardware
text: The three roles of DCQCN on one RoCEv2 flow.
simplifies: One flow and one CNP; rates drawn as words, and α's exact update is left out.
stage:
  nodes:
    tx: {at: [100, 200], kind: host, label: sender NIC (RP)}
    sw: {at: [500, 200], kind: switch, label: switch (CP)}
    rx: {at: [900, 200], kind: host, label: receiver NIC (NP)}
  links: [tx-sw, sw-rx]
simulate:
  - caption: The switch, the Congestion Point, marks a RoCEv2 packet CE on its congested egress queue.
    ports: {sw:rx: {text: past Kmin, tone: warn}}
    send:
      - path: [tx, sw, rx]
        label: RoCEv2 data
        color: "#e8590c"
        pdu: {proto: RoCEv2 (UDP 4791), IP ECN: CE, Dest QP: "0x12"}
        new: [IP ECN]
  - caption: The receiver NIC, the Notification Point, returns a Congestion Notification Packet naming the queue pair. In the DCQCN paper, at most one CNP per flow every 50 microseconds.
    send:
      - path: [rx, sw, tx]
        label: CNP
        color: "#c2255c"
        pdu: {proto: RoCEv2 CNP, Opcode: "0x81", Dest QP: "0x12"}
  - caption: The sender NIC, the Reaction Point, cuts its current rate Rc by a factor that depends on α, and raises α so further CNPs cut harder.
    ports: {tx:sw: {text: "Rc cut", tone: warn}, sw:rx: {text: draining, tone: ok}}
  - caption: No CNP arrives for a timer period, so the sender climbs back through fast recovery, then additive increase, then hyper increase.
    ports: {tx:sw: {text: "recovering → full rate", tone: ok}}
    send: [{path: [tx, sw, rx], label: RoCEv2 data, color: "#e8590c"}]
```

```mermaid
stateDiagram-v2
  [*] --> FullRate: Flow starts
  FullRate --> RateCut: CNP arrives (cut Rc by α)
  RateCut --> RateCut: More CNPs arrive
  RateCut --> FastRecovery: No CNP for timer T
  FastRecovery --> AdditiveIncrease: After 5 recovery steps
  AdditiveIncrease --> FullRate: Hyper increase climbs back
  FastRecovery --> RateCut: CNP arrives
  AdditiveIncrease --> RateCut: CNP arrives
```

```quiz
question: "RoCEv2 runs over UDP, which has no ECE flag. How does the sender learn about a CE mark?"
choices:
  - text: "The receiver NIC sends a Congestion Notification Packet back, and the sender NIC cuts its rate"
    correct: true
    why: "DCQCN replaces TCP's ECE echo with a small CNP generated in NIC hardware."
  - text: "The switch sends a CNP directly to the sender"
    why: "The switch only marks CE; the receiver generates the CNP."
  - text: "The sender sees fewer acknowledgments"
    why: "RoCEv2 congestion control doesn't infer from missing acknowledgments; it reacts to CNPs."
```

```quiz
question: "Why does the receiver NIC limit itself to one CNP per flow per timer interval?"
choices:
  - text: "So a burst of CE marks doesn't flood the reverse path with notifications"
    correct: true
    why: "One CNP per interval is enough to make the sender cut; more would waste bandwidth."
  - text: "Because the sender can only process one CNP per second"
    why: "The interval is microseconds, not seconds (50 per flow in the DCQCN paper, 4 per port by default on NVIDIA cards), and the limit is about the reverse path, not the sender."
  - text: "Because CE marks only happen once per interval"
    why: "Many packets may be marked; the receiver deliberately sends fewer CNPs than marks."
```

## Priority Flow Control (IEEE 802.1Qbb) and its dark side

ECN and DCQCN take at least one **round-trip time** (RTT) to slow a sender down. During a sudden 32-to-1 incast, a switch's buffer can overflow *before* the first CNP even reaches the senders.

**Priority Flow Control (PFC)**, standard 802.1Qbb of the Institute of Electrical and Electronics Engineers (IEEE), is an emergency brake that works one hop at a time, at Layer 2. The older Ethernet PAUSE frame (IEEE 802.3x) stopped the *entire* link. PFC splits a link into **8 independent priority classes**, matching the 3-bit IEEE 802.1Q Priority Code Point (PCP), and pauses only the congested class. Which priority RoCE uses is configuration: NVIDIA's Cumulus Linux, for example, defaults RoCE to priority 3 and CNPs to priority 6.

Here is how it works. A switch's **ingress** buffer for Priority 3 crosses its **Transmit Off (XOFF)** threshold. The switch sends a **PFC PAUSE frame** to the directly connected upstream neighbor: "stop sending Priority 3 for *T* quanta". One quantum is the time to send 512 bits; at 400 Gbit/s that is 1.28 nanoseconds.

Packets already on the wire still arrive while the pause travels upstream and the neighbor reacts. So the switch keeps **headroom**, spare buffer above XOFF, to absorb them. Guo et al. note its size is set by the Maximum Transmission Unit (MTU), the reaction time and, above all, the cable length. When the buffer drains below **Transmit On (XON)**, the switch lets the neighbor resume.

<details class="deeper"><summary>Going deeper: the PFC frame, field by field</summary>

PFC frames are Ethernet Media Access Control (MAC) Control frames: destination `01-80-C2-00-00-01`, EtherType `0x8808`,
opcode `0x0101` (802.3x PAUSE uses `0x0001`). The body is a 2-byte **priority-enable vector**,
whose low byte has one bit per priority, then eight 2-byte **time** fields, `time[0]` to
`time[7]`, all present whatever the vector says (IEEE 802.1Qbb-2011 §36.1).

A time is counted in pause quanta of 512 bit times, from 0 to 65,535. At 400 Gbit/s the longest
pause is 65,535 × 1.28 ns ≈ 84 µs, so a congested switch keeps refreshing the pause while it
stays above XOFF, and "resumes" by sending a time of 0. On the receiving side, each priority has
its own timer: priority n is paused while its timer is non-zero.

ECN and PFC also watch different buffers: ECN marks on the **egress** queue, PFC pauses on an
**ingress** queue. The DCQCN paper points out that this makes the "ECN below XOFF" rule a
worst-case calculation over many ports, not a simple comparison of two numbers.

</details>

PFC prevents drops, but it carries three serious hazards:

- **Head-of-line (HoL) blocking:** A PFC pause halts *every* Priority 3 flow on the upstream port — including innocent flows heading to completely uncongested egress ports.
- **Pause storms (congestion spreading):** If a paused upstream switch's own ingress buffers fill up, it sends PFC PAUSE to *its* neighbors, spreading a pause wave backwards across the entire leaf-spine fabric from one slow receiver.
- **PFC deadlock:** The buffers that pause each other can form a cycle, a **cyclic buffer dependency**. Then nobody can drain until someone else drains. That traffic freezes for good, unless a **PFC watchdog** detects the stuck queue and drops packets to break the lock. Microsoft found that even an up-down Clos (leaf-and-spine) fabric can form such a cycle when a switch floods a packet out of every port.

Because of these hazards, AI network engineers follow one golden rule: **tune ECN (`Kmin`, `Kmax`) well below the PFC XOFF threshold.** ECN and DCQCN should handle congestion end to end almost all the time. PFC is only the airbag that fires when a microburst outruns a round-trip time.

The **Ultra Ethernet** transport takes another route. It was designed mainly for best-effort (lossy) networks. The NIC does selective acknowledgments and packet spraying, and the switches need only ordinary Equal-Cost Multi-Path (ECMP) hashing.

<details class="deeper"><summary>Going deeper: a real PFC deadlock and a real pause storm</summary>

**The deadlock.** Microsoft believed its Clos fabric could not deadlock: with up-down routing,
packets climb once and descend once, so buffers can't wait on each other in a circle. A stress
test proved otherwise (Guo et al. 2016 §4.2). Typical switch timeouts were 4 hours for Address
Resolution Protocol (ARP) entries but 5 minutes for MAC table entries. A packet
for a server whose MAC entry had expired but whose ARP entry hadn't was **flooded** out of every
port, including up to the spines. That flooding broke the up-down rule, the
buffers came to wait on each other in a cycle, and the pauses deadlocked.

**The storm.** A buggy NIC stopped draining its receive pipeline and sent pause frames
continuously, which spread through the fabric. Microsoft added two watchdogs: one in the NIC that
stops it sending pauses once its pipeline has been stuck for 100 ms by default, and one in the
top-of-rack switch that turns off lossless mode on a server port receiving continuous pauses, and
turns it back on after 200 ms without them.

</details>

Step through the first two hazards: one slow receiver, one pause, and two innocent flows that stop with it.

```show
title: PFC saves the packet, then blocks the innocent and spreads
text: Priority 3 (RoCEv2) traffic, one slow receiver, and two innocent flows that share its path.
simplifies: Three switches and four hosts, slowed down. Quanta, headroom and XON are shown as port chips, and each flow is drawn as a single packet.
stage:
  nodes:
    gpu1: {at: [80, 60], kind: host}
    gpu2: {at: [80, 320], kind: host, label: innocent sender}
    spine1: {at: [360, 190], kind: switch}
    leaf1: {at: [660, 90], kind: switch}
    rx: {at: [920, 20], kind: host, label: slow receiver}
    gpu3: {at: [920, 180], kind: host, label: idle port}
    leaf2: {at: [660, 320], kind: switch}
    gpu4: {at: [920, 320], kind: host}
  links: [gpu1-spine1, gpu2-spine1, spine1-leaf1, leaf1-rx, leaf1-gpu3, spine1-leaf2, leaf2-gpu4]
simulate:
  - caption: "Three priority 3 flows are running. gpu1's flow has destination rx, a slow receiver. gpu2 has two innocent flows: one with destination gpu3, which shares the spine1–leaf1 link with gpu1's flow, and one with destination gpu4 behind leaf2."
    send:
      - {path: [gpu1, spine1, leaf1, rx], label: "P3 · dst rx", color: "#e8590c"}
      - {path: [gpu2, spine1, leaf1, gpu3], label: "P3 · dst gpu3", color: "#2b8a3e", at: 0.2}
      - {path: [gpu2, spine1, leaf2, gpu4], label: "P3 · dst gpu4", color: "#1c7ed6", at: 0.4}
  - caption: rx drains slowly, so leaf1's ingress buffer for priority 3 on its spine1 port crosses XOFF. Headroom above XOFF absorbs the packets already on the fiber.
    send: [{path: [gpu1, spine1, leaf1], label: "P3 · dst rx", color: "#e8590c"}]
    ports: {leaf1:spine1: {text: "P3 past XOFF", tone: bad}, leaf1:rx: {text: slow drain, tone: warn}}
  - caption: leaf1 sends a PFC PAUSE for priority 3 on that port. spine1 stops sending priority 3 on its leaf1 link, and nothing is dropped.
    send:
      - from: leaf1
        to: spine1
        label: PFC PAUSE
        color: "#c92a2a"
        pdu: {proto: PFC (802.1Qbb), Destination MAC: "01:80:C2:00:00:01", Priority: "3", Pause time: max quanta}
        tag: [Priority]
    ports: {spine1:leaf1: {text: "P3 paused", tone: bad}}
  - caption: "Head-of-line blocking: gpu2's next packet with destination gpu3 reaches spine1 and waits there. leaf1's egress port toward gpu3 is idle, but the pause stops every priority 3 packet on the spine1–leaf1 link, guilty or not."
    send: [{path: [gpu2, spine1], label: "P3 · dst gpu3", color: "#2b8a3e"}]
    ports: {spine1:gpu2: {text: "P3 queued", tone: warn}, leaf1:gpu3: {text: idle, tone: muted}}
  - caption: "Pause storm: packets held for leaf1 fill spine1's own ingress buffers, so spine1 pauses priority 3 on its ports facing gpu1 and gpu2. The pause has spread one hop backwards."
    send:
      - {from: spine1, to: gpu1, label: PFC PAUSE, color: "#c92a2a", pdu: {proto: PFC (802.1Qbb), Priority: "3", Pause time: max quanta}}
      - {from: spine1, to: gpu2, label: PFC PAUSE, color: "#c92a2a", at: 0.2}
    ports: {spine1:gpu1: {text: paused, tone: bad}, spine1:gpu2: {text: paused, tone: bad}}
  - caption: Now gpu2's flow with destination gpu4 stops too. Nothing on leaf2 or gpu4 is congested, but gpu2 may not send any priority 3 packet at all. One slow receiver has stalled both innocent flows.
    ports: {gpu2:spine1: {text: "P3 stopped", tone: bad}, leaf2:gpu4: {text: starved, tone: warn}}
  - caption: rx catches up and leaf1's buffer falls below XON. leaf1 sends a PFC frame with pause time 0, spine1 drains and lifts its own pauses, and all three flows move again.
    send:
      - {from: leaf1, to: spine1, label: "PFC · resume", color: "#2b8a3e", pdu: {proto: PFC (802.1Qbb), Priority: "3", Pause time: "0 (resume)"}}
      - {path: [gpu1, spine1, leaf1, rx], label: "P3 · dst rx", color: "#e8590c", at: 0.6}
      - {path: [gpu2, spine1, leaf1, gpu3], label: "P3 · dst gpu3", color: "#2b8a3e", at: 0.8}
      - {path: [gpu2, spine1, leaf2, gpu4], label: "P3 · dst gpu4", color: "#1c7ed6", at: 1.0}
    ports: {leaf1:spine1: {text: below XON, tone: ok}, spine1:leaf1: null, spine1:gpu1: null, spine1:gpu2: null, gpu2:spine1: null, leaf2:gpu4: null, leaf1:gpu3: null, leaf1:rx: null}
```

```quiz
question: "Why must ECN's Kmin sit well below the PFC XOFF threshold?"
choices:
  - text: "So ECN slows senders gently first, and PFC fires only for bursts that outrun a round trip"
    correct: true
    why: "If PFC fires first, every flow in the class is paused and the pause can spread through the fabric."
  - text: "Because PFC can't work unless ECN has marked a packet"
    why: "PFC works independently, on buffer levels alone; that's why it can fire first if misconfigured."
  - text: "So that PFC drops packets before ECN marks them"
    why: "PFC never drops; it pauses."
```

```quiz
question: "A PFC pause from one slow receiver stalls a flow heading somewhere uncongested. What is this called?"
choices:
  - text: "Head-of-line blocking"
    correct: true
    why: "The pause stops every flow of that priority on the upstream port, guilty or not."
  - text: "PFC deadlock"
    why: "Deadlock is a cycle of switches pausing each other that never drains, usually through a routing loop."
  - text: "Incast"
    why: "Incast is the many-to-one burst that fills the buffer in the first place."
```

## Seen in a running lab

The lab `ai-congestion-ecn` sends 8 megabits per second (Mbit/s) of TCP from `gpu1` into a 6 Mbit/s egress on `leaf1`.
With a plain 100-packet tail-drop queue, `tc -s qdisc show dev eth3 parent 1:10` shows drops:

```text
qdisc pfifo 10: parent 1:10 limit 100p
 Sent 3254585 bytes 2177 pkt (dropped 6, overlimits 0 requeues 0) 
 backlog 0b 0p requeues 0
```

With RED marking ECN-capable packets (`min 6000b max 18000b`, the lab's `Kmin` and `Kmax`) and ECN
turned on in the hosts' TCP, the same load gives:

```text
qdisc red 13: parent 1:10 limit 60000b min 6000b max 18000b ecn 
 Sent 3770440 bytes 2510 pkt (dropped 1, overlimits 103 requeues 0) 
 backlog 0b 0p requeues 0
  marked 102 early 1 pdrop 0 other 0 
```

`marked 102` is 102 packets rewritten to Congestion Experienced and *forwarded*; `pdrop 0` says the queue never
overflowed. The lab measured the queueing delay falling from about 200 ms to about 13–25 ms, with no
TCP retransmissions. This is TCP's ECN rather than DCQCN, but the switch's half of the job, marking
between `Kmin` and `Kmax` instead of dropping, is the same.

## What goes wrong and how you'd see it

- **ECN disabled on endpoints (`Not-ECT`):** Even with RED + ECN configured on the switch, the switch cannot mark `00` packets — it must drop them. Queue counters show rising `early` drops while `marked` stays at `0`, and senders see TCP retransmits.
- **ECN flag omitted on the switch queue:** Endpoints send `ECT(0)`, but a switch running plain tail-drop (`pfifo`) or RED without `ecn` drops packets instead of marking them. Latency spikes to full-buffer depth (bufferbloat) or `early` drops climb while `marked` stays `0`.
- **ECN set higher than PFC:** PFC triggers before ECN ever marks a packet. Switch telemetry shows climbing PFC PAUSE frame counters and zero ECN marks, causing head-of-line blocking across innocent jobs.

```quiz
question: "Switch counters show rising early drops and zero ECN marks while endpoints are confirmed to send ECT(0). What is likely wrong?"
choices:
  - text: "The switch queue runs RED without the ecn flag, so it drops instead of marking"
    correct: true
    why: "With ECT packets arriving, a correctly configured ECN queue would mark them."
  - text: "The endpoints send Not-ECT"
    why: "That would also cause drops, but the endpoints are confirmed to send ECT(0)."
  - text: "PFC is set below ECN"
    why: "That shows up as climbing PAUSE counters, not early drops."
```

## Check your understanding

1. A switch receives a packet with IP ECN bits `00` (`Not-ECT`) while its egress queue is above `Kmin`. May the switch mark it `CE` (`11`)?

   <details class="deeper"><summary>Answer</summary>

   No (RFC 3168 §5). `00` means the endpoint does not understand ECN, so marking it would go ignored and the queue would overflow. The switch must drop the packet instead.

   </details>

2. An egress queue has `Kmin = 10 KB` (kilobytes), `Kmax = 30 KB`, and `Pmax = 20%`. What is the marking probability when the average queue depth is `20 KB`?

   <details class="deeper"><summary>Answer</summary>

   10%. `20 KB` is halfway between `10 KB` and `30 KB`, so the linear ramp is at half of `Pmax` (`0.20 × (20 − 10) / (30 − 10) = 0.10`).

   </details>

3. How does a RoCEv2 receiver notify a sender that a switch marked its packet `CE`, since UDP has no `ECE` flag?

   <details class="deeper"><summary>Answer</summary>

   Under DCQCN, the receiving RDMA NIC sends a dedicated Congestion Notification Packet (CNP) back to the sender (rate-limited: at most one per flow every 50 microseconds in the DCQCN paper, a 4-microsecond per-port minimum by default on current NVIDIA cards), and the sender NIC reduces its pacing rate.

   </details>

4. Why must `Kmax` always be configured well below the PFC XOFF threshold?

   <details class="deeper"><summary>Answer</summary>

   ECN/DCQCN slows only the offending senders end-to-end without blocking unrelated traffic. If PFC fires first, it pauses entire priority queues hop by hop, causing head-of-line blocking and pause storms before ECN ever gets a chance to react.

   </details>

## Where you'll see this

- `ai-congestion-ecn`: watch tail-drop bufferbloat, enable `tcp_ecn=1` on GPU hosts, configure RED with `Kmin`/`Kmax`/`Pmax` and `ecn` on the bottleneck leaf, and observe zero-drop `CE` marking under a two-GPU incast.
- `ai-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 3168 §5, §6.1, §7](https://www.rfc-editor.org/rfc/rfc3168): ECN codepoints, marking only ECT packets, the TCP ECE/CWR handshake and echo, and the recommendation to drop above the upper threshold (ECN, TCP feedback, RED)
- [RFC 9331 §2](https://www.rfc-editor.org/rfc/rfc9331): L4S senders use ECT(1) (ECN codepoints)
- [tc-red(8)](https://man7.org/linux/man-pages/man8/tc-red.8.html) and [Linux net/sched/sch_red.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/sched/sch_red.c): min, max, probability, avpkt, burst, ecn, harddrop; forced marks above max (RED)
- [Zhu et al., "Congestion Control for Large-Scale RDMA Deployments", SIGCOMM 2015](https://conferences.sigcomm.org/sigcomm/2015/pdf/papers/p523.pdf) §1–2: Microsoft deploying RDMA, a TCP core unsellable as a VM, TCP over 20% CPU against RDMA under 3%, 25.4 µs against 1.7 µs, InfiniBand credit-based lossless links, no second network, PFC per port and priority, the victim flow at 10 then 4.5 Gbit/s, DCQCN needing only RED and ECN from switches (Why Microsoft needed more than pause frames); §3–5, §7: CP/NP/RP algorithms, equations (1)–(4), Figure 14 parameters, go-back-N and loss, egress ECN vs ingress PFC (DCQCN, PFC)
- [NVIDIA DOCA, DCQCN CC parameters](https://networking-docs.nvidia.com/doca/sdk/dcqcn-cc-parameters): `min_time_between_cnps`, `rpg_*` and `dce_tcp_*` defaults (DCQCN fold)
- [Broadcom white paper NCC-WP103, "Introduction to Congestion Control for RoCE", Table 1](https://docs.broadcom.com/doc/NCC-WP1XX): RoCEv2 CNP format, BTH opcode `10000001` (`0x81`), destination QP, 16 reserved bytes, ICRC (DCQCN)
- [Linux include/rdma/ib_pack.h](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/rdma/ib_pack.h): the CNP opcode range and `ROCE_V2_UDP_DPORT` 4791 (DCQCN)
- [Guo et al., "RDMA over Commodity Ethernet at Scale", SIGCOMM 2016](https://courses.grainger.illinois.edu/cs598hpn/fa2019/papers/microsoftrdma.pdf) §2, §4: XOFF/XON and headroom, go-back-0 livelock, the flooding deadlock, NIC and switch PFC watchdogs (PFC)
- [IEEE 802.1Qbb-2011 §36.1](https://web.ics.purdue.edu/~vshriva/courses/papers/8021Qbb_2011.pdf): priority-enable vector, time fields, 512-bit pause quanta (PFC)
- [Ethernet flow control (Wikipedia)](https://en.wikipedia.org/wiki/Ethernet_flow_control): MAC Control EtherType 0x8808, opcodes 0x0001 and 0x0101, destination 01-80-C2-00-00-01 (PFC fold)
- [NVIDIA Cumulus Linux, RDMA over Converged Ethernet](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux/Layer-1-and-Switch-Ports/Quality-of-Service/RDMA-over-Converged-Ethernet-RoCE): RoCE on priority 3, CNP on priority 6 by default (PFC)
- [NVIDIA DGX H100/H200 user guide, Introduction](https://docs.nvidia.com/dgx/dgxh100-user-guide/introduction-to-dgxh100.html): compute cards up to 400 Gbit/s (incast)
- [Hoefler et al., "Ultra Ethernet's Design Principles and Architectural Innovations", 2025](https://arxiv.org/html/2508.08906v1) §1–3: RoCE's lossless in-order assumption; UE designed for lossy networks, ECMP-only switches, SACK bitmap (PFC)
