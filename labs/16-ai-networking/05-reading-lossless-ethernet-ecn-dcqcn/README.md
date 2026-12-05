# Lossless Ethernet: ECN, DCQCN, and Priority Flow Control

Traditional Ethernet is "best effort": when a switch's egress buffer fills up, it simply drops the arriving packet (**tail drop**) and lets the endpoint's Transmission Control Protocol (TCP) stack notice the gap and retransmit. On an Artificial Intelligence (AI) cluster running Remote Direct Memory Access (RDMA) over Converged Ethernet (RoCE) version 2, tail drop is catastrophic. This lesson explains why AI fabrics signal congestion *before* buffers overflow, how **Explicit Congestion Notification (ECN)** and **Data Center Quantized Congestion Notification (DCQCN)** work step by step, and what **Priority Flow Control (PFC)** trades away.

## Why incast and packet loss wreck AI collectives

Picture 32 Graphics Processing Units (GPUs) finishing a step at the exact same microsecond and all sending data to one receiver GPU through the same egress switch port. That many-to-one fan-in is called **incast**. Even on a 1:1 non-blocking fabric, the receiver's single 400-gigabit port can only drain at 400 gigabits per second (Gbit/s) while 32 senders pour traffic toward it. The egress queue fills in microseconds.

When a traditional switch drops a packet at the tail of that queue, two bad things happen:

1. **Bufferbloat before the drop:** Every packet queued behind the burst waits through the entire full buffer, spiking latency from microseconds to milliseconds.
2. **Go-back-N penalty in RoCEv2:** Classic RoCEv2 hardware offload keeps the Network Interface Card (NIC) simple by omitting TCP's complex Selective Acknowledgement (SACK) buffers. If packet #100 is dropped while packets #101–#150 are already in flight, the receiver discards #101–#150 and tells the sender to **retransmit everything starting from #100** (go-back-N). One dropped packet wastes dozens of healthy packets and stalls the entire synchronized collective.

Lossless AI fabrics avoid tail drop with two complementary mechanisms: **ECN** tells senders to slow down early, and **PFC** pauses the upstream link at the last second if a buffer is about to overflow anyway.

## IP ECN codepoints (RFC 3168)

Request for Comments (RFC) 3168 §5 uses the **two least-significant bits** of the Internet Protocol (IP) header's 8-bit Differentiated Services (DS) / Type of Service byte (bits 6 and 7, right after the 6-bit Differentiated Services Code Point (DSCP)) to carry ECN signals:

```figure
type: header
title: The IP header's Differentiated Services byte (RFC 2474 §3, ECN bits from RFC 3168 §5)
fields:
  - {name: Differentiated Services Code Point, short: DSCP, bits: 6, about: "Traffic class: which queue the packet gets"}
  - {name: Explicit Congestion Notification, short: ECN, bits: 2, highlight: true, about: "00 Not-ECT, 10 ECT(0), 01 ECT(1), 11 CE (congestion experienced)"}
```

| Bits | Codepoint | Set by | Meaning |
|---|---|---|---|
| `00` | `Not-ECT` | Sender | Endpoint is not ECN-capable; a congested switch MUST drop, never mark. |
| `10` | `ECT(0)` | Sender | ECN-Capable Transport (standard value used by Linux TCP and RoCEv2). |
| `01` | `ECT(1)` | Sender | Alternate ECN-Capable Transport (used by newer low-latency congestion schemes). |
| `11` | `CE` | Switch / Router | Congestion Experienced — overwritten by a congested switch instead of dropping. |

Notice the safety rule: a switch may ONLY overwrite `ECT(0)` or `ECT(1)` to `CE`. If a packet arrives with `Not-ECT` (`00`), the sender does not understand ECN marks, so the switch must drop it to signal congestion.

## How TCP carries ECN feedback (RFC 3168 §6)

IP carries the forward congestion mark (`ECT(0)` → `CE`) from switch to receiver, but the **sender** is the one who must slow down. In TCP, two flags in the TCP header close the loop:

1. **Negotiation during the handshake:** An ECN-capable client sends `SYN` with both **ECN-Echo (ECE)** and **Congestion Window Reduced (CWR)** set. An ECN-capable server replies with `SYN-ACK` carrying `ECE=1` (`CWR=0`). Only if both sides agree does the sender mark data packets `ECT(0)`.
2. **Switch marks `CE`:** When the bottleneck switch's queue passes its threshold, it changes the IP header's ECN bits from `10` (`ECT(0)`) to `11` (`CE`) and forwards the packet — **zero loss**.
3. **Receiver echoes `ECE`:** The receiver sees `CE` in the IP header and sets `ECE=1` on every outgoing TCP Acknowledgement (ACK) back to the sender.
4. **Sender slows down and signals `CWR`:** The sender cuts its congestion window (just as it would on a single loss, at most once per round-trip time) and sets `CWR=1` on its next data segment so the receiver stops echoing `ECE`.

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

## RED / WRED marking thresholds (`Kmin`, `Kmax`, `Pmax`)

Switches do not wait for the queue to be 100% full before marking `CE`, nor do they flip instantaneously from 0% marking to 100% marking (which would cause every flow to back off in lockstep). Instead, they run **Random Early Detection (RED)** — or **Weighted Random Early Detection (WRED)** per traffic class — using three parameters:

- **`Kmin` (`min`):** The lower queue threshold (in bytes). When the queue average is below `Kmin`, marking probability is **0%** — short, healthy microbursts pass unmarked.
- **`Kmax` (`max`):** The upper queue threshold. Between `Kmin` and `Kmax`, the marking probability rises **linearly** from `0` to `Pmax`.
- **`Pmax` (`probability`):** The maximum marking probability at `Kmax` (for example, `0.10` = 10%). Above `Kmax`, the switch marks aggressively (or drops if the buffer hits its hard `limit` or if `Not-ECT` traffic arrives).

```mermaid
flowchart LR
  A["Average queue below Kmin<br/>(6,000 bytes)<br/>mark 0%"] --> B["Between Kmin and Kmax<br/>(6,000 to 18,000 bytes)<br/>mark probability rises linearly<br/>0% to Pmax (10%)"]
  B --> C["Above Kmax<br/>(18,000 bytes)<br/>mark aggressively;<br/>tail drop only at the hard limit"]
```

**Worked example.** Suppose an egress port has `Kmin = 6,000` bytes, `Kmax = 18,000` bytes, and `Pmax = 0.10` (10%):

- Average queue = `4,000` bytes (`< Kmin`): marking probability = **0%**.
- Average queue = `12,000` bytes (halfway between 6,000 and 18,000): `P = 0.10 × (12,000 − 6,000) / (18,000 − 6,000) = 0.05` (**5%** of arriving `ECT` packets are marked `CE`).
- Average queue = `18,000` bytes (`= Kmax`): marking probability = **10%**.

Why does RED track an **exponentially weighted moving average (EWMA)** of the queue rather than raw instantaneous depth? Because a brief 2-packet coincidence should not panic senders; only a persistent queue that fails to drain should trigger marks. On modern AI switches (and DCQCN), operators often use instantaneous queue depth (weight = 1) because 400 Gbit/s queues fill in single microseconds and cannot wait for a slow moving average.

## DCQCN: ECN feedback for RoCEv2

RoCEv2 runs over User Datagram Protocol (UDP), so it has no TCP `ECE` or `CWR` flags. **Data Center Quantized Congestion Notification (DCQCN)** (Zhu et al., 2015) closes the exact same loop in RDMA NIC hardware:

1. **Switch (Congestion Point):** Runs the exact same `Kmin`, `Kmax`, `Pmax` ECN marking curve on its egress queue and flips `ECT(0)` to `CE`.
2. **Receiver NIC (Notification Point):** When it receives a `CE`-marked RoCEv2 packet, it generates a tiny Layer 3 **Congestion Notification Packet (CNP)** (a RoCEv2 Base Transport Header with opcode `0x81`, carrying the congested Queue Pair number) and sends it straight back to the sender. To avoid flooding the reverse path with CNPs, the receiver enforces a **CNP timer** (typically 50 microseconds), sending at most one CNP per flow per interval.
3. **Sender NIC (Reaction Point):** Maintains a current sending rate `Rc`, a target rate `Rt`, and a congestion factor `α` (alpha):
   - **Rate decrease:** On receiving a CNP, the sender immediately cuts `Rc` proportionally to `α` (`Rc = Rc × (1 − α/2)`) and increases `α` toward 1 so repeated CNPs cut harder.
   - **Rate recovery:** When CNPs stop arriving, a timer and byte counter step through **fast recovery** (climbing quickly back toward `Rt`), **active increase** (probing linearly above `Rt`), and **hyper increase** (probing faster if the link stays clear).

```mermaid
stateDiagram-v2
  [*] --> FullRate: Flow starts
  FullRate --> RateCut: CNP arrives (cut Rc by α)
  RateCut --> RateCut: More CNPs arrive
  RateCut --> FastRecovery: No CNP for timer T
  FastRecovery --> ActiveIncrease: Reached target rate Rt
  ActiveIncrease --> FullRate: Link clear
  FastRecovery --> RateCut: CNP arrives
  ActiveIncrease --> RateCut: CNP arrives
```

## Priority Flow Control (IEEE 802.1Qbb) and its dark side

ECN and DCQCN take at least one **round-trip time** (RTT) to slow a sender down. During a sudden 32-to-1 incast, a switch's buffer can overflow *before* the first CNP even reaches the senders.

**Priority Flow Control (PFC)** (Institute of Electrical and Electronics Engineers (IEEE) 802.1Qbb) is a Layer 2 hop-by-hop emergency brake. Classic Ethernet PAUSE frame (PAUSE, 802.3x) stopped the *entire* link; PFC splits a link into **8 independent priority classes** (matching the 3-bit IEEE 802.1Q Priority Code Point (PCP)) and pauses only the congested class (commonly Priority 3 for RoCEv2).

When a switch's **ingress** buffer for Priority 3 crosses its **Transmit Off (XOFF)** threshold, it sends a 64-byte **PFC PAUSE frame** to the directly connected upstream neighbor saying "stop sending Priority 3 for *T* quanta" (one quantum = 512 bit-times; at 400 Gbit/s, 1 quantum = 1.28 nanoseconds). The switch keeps enough **headroom** buffer above XOFF to absorb all packets already in flight on the fiber while the pause frame travels upstream. When the buffer drains below **Transmit On (XON)**, it resumes.

PFC prevents drops, but it carries three serious hazards:

- **Head-of-line (HoL) blocking:** A PFC pause halts *every* Priority 3 flow on the upstream port — including innocent flows heading to completely uncongested egress ports.
- **Pause storms (congestion spreading):** If a paused upstream switch's own ingress buffers fill up, it sends PFC PAUSE to *its* neighbors, spreading a pause wave backwards across the entire leaf-spine fabric from one slow receiver.
- **PFC deadlock:** If a transient routing loop forms while PFC is active, switches can pause each other in a cycle where nobody can drain until someone else drains — freezing the fabric permanently unless a **PFC watchdog** detects the stuck queue and drops packets to break the lock.

Because of these hazards, AI network engineers follow one golden rule: **tune ECN (`Kmin`, `Kmax`) well below the PFC XOFF threshold.** ECN and DCQCN should handle 99.9% of congestion end-to-end; PFC is only the airbag that fires when an extreme microburst outruns a round-trip time. Newer standards like **Ultra Ethernet** aim to retire PFC altogether by adding selective retransmission and packet spraying to the transport layer.

## What goes wrong and how you'd see it

- **ECN disabled on endpoints (`Not-ECT`):** Even with RED + ECN configured on the switch, the switch cannot mark `00` packets — it must drop them. Queue counters show rising `early` drops while `marked` stays at `0`, and senders see TCP retransmits.
- **ECN flag omitted on the switch queue:** Endpoints send `ECT(0)`, but a switch running plain tail-drop (`pfifo`) or RED without `ecn` drops packets instead of marking them. Latency spikes to full-buffer depth (bufferbloat) or `early` drops climb while `marked` stays `0`.
- **ECN set higher than PFC:** PFC triggers before ECN ever marks a packet. Switch telemetry shows climbing PFC PAUSE frame counters and zero ECN marks, causing head-of-line blocking across innocent jobs.

## Check your understanding

1. A switch receives a packet with IP ECN bits `00` (`Not-ECT`) while its egress queue is above `Kmin`. May the switch mark it `CE` (`11`)?

   <details class="deeper"><summary>Answer</summary>

   No (RFC 3168 §5). `00` means the endpoint does not understand ECN, so marking it would go ignored and the queue would overflow. The switch must drop the packet instead.

   </details>

2. An egress queue has `Kmin = 10 KB`, `Kmax = 30 KB`, and `Pmax = 20%`. What is the marking probability when the average queue depth is `20 KB`?

   <details class="deeper"><summary>Answer</summary>

   10%. `20 KB` is halfway between `10 KB` and `30 KB`, so the linear ramp is at half of `Pmax` (`0.20 × (20 − 10) / (30 − 10) = 0.10`).

   </details>

3. How does a RoCEv2 receiver notify a sender that a switch marked its packet `CE`, since UDP has no `ECE` flag?

   <details class="deeper"><summary>Answer</summary>

   Under DCQCN, the receiving RDMA NIC sends a dedicated Congestion Notification Packet (CNP) back to the sender (rate-limited by a CNP timer, typically 50 microseconds per flow), and the sender NIC reduces its pacing rate.

   </details>

4. Why must `Kmax` always be configured well below the PFC XOFF threshold?

   <details class="deeper"><summary>Answer</summary>

   ECN/DCQCN slows only the offending senders end-to-end without blocking unrelated traffic. If PFC fires first, it pauses entire priority queues hop by hop, causing head-of-line blocking and pause storms before ECN ever gets a chance to react.

   </details>

## Where you'll see this

- `ai-congestion-ecn`: watch tail-drop bufferbloat, enable `tcp_ecn=1` on GPU hosts, configure RED with `Kmin`/`Kmax`/`Pmax` and `ecn` on the bottleneck leaf, and observe zero-drop `CE` marking under a two-GPU incast.
- `ai-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
