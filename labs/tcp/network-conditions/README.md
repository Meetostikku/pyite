# Latency, jitter and loss: what each does to TCP

## Introduction

**The problem.** The Transmission Control Protocol (TCP) can't see the Wide Area Network (WAN) path it runs over. It only
sees how long acknowledgments take and which segments go missing. Four separate network impairments, **latency**, **jitter**, **packet loss** and **queueing delay**,
each break TCP in a different way. Knowing which signature belongs to which impairment turns
"the WAN feels slow" into a thirty-second diagnosis.

**Where it came from.** The model this lab tests most directly is the 1997 Mathis rule, which ties
a transfer's best rate to its round trip and its loss rate. A fold in Part 4 tells where it came
from, and one in Part 5 where the word bufferbloat comes from.

**Where this lab fits.** This lab puts the whole module together, after the reading
`tcp-reading-performance`. One path, four levers: you change delay, jitter, loss and link rate one
at a time, watch what each does to a transfer, and tune the two ends to cope. The last lab of the
module, `tcp-troubleshooting`, then hands you the symptoms without saying which lever caused them.

## Before you start

Finish `tcp-reading-performance` first: it lists the limits on a Transmission Control Protocol (TCP) transfer, in order, and shows how
to recognize each one. This lab also builds on four lab series:

- `tcp-reliability`: retransmission, Selective Acknowledgment (SACK) and Recent Acknowledgment (RACK).
- `tcp-flow-control`: the receive window, window scaling and the bandwidth-delay product.
- `tcp-congestion-control`: slow start, Reno and CUBIC.
- `tcp-queues-ecn`: bufferbloat and queues.

## Scenario

An office workstation (`client`, `192.168.1.10`) backs up data to a remote Data Center (DC) target
(`server`, `192.168.2.10`) across a 10 Mbit/s Wide Area Network (WAN) link between two Free Range
Routing (FRR) routers, `r1` and `r2`. Each direction of the WAN adds 20 ms of propagation delay,
so the Round-Trip Time (RTT) is 40 ms. Each direction also holds up to 200 packets in a First In,
First Out (FIFO) queue.

Everything is reachable from the start. Your job is to pull one network condition at a time:
delay, jitter, packet loss and link rate. You watch how the Transmission Control Protocol (TCP)
responds, in the **Viewer** and in Linux socket statistics. Then you tune the endpoints so they
handle long, jittery, lossy and congested paths without collapsing.

| Node | Role | Interfaces |
|---|---|---|
| `client` | office workstation (sender) | `eth1` `192.168.1.10/24` (default via `192.168.1.1`) |
| `r1` | office router | `eth1` `192.168.1.1/24` (office Local Area Network (LAN)), `eth2` `10.0.1.0/31` (WAN, `delay 20ms rate 10mbit limit 200`) |
| `r2` | DC router | `eth1` `10.0.1.1/31` (WAN, `delay 20ms rate 10mbit limit 200`), `eth2` `192.168.2.1/24` (DC LAN) |
| `server` | backup target (receiver) | `eth1` `192.168.2.10/24` (default via `192.168.2.1`) |

## Concepts for this lab

### Reading the Viewer: the Experiments tab

Click the **Viewer** button to open the live inspector in its own window, then open its **Experiments**
tab. Along the top is the lever strip: **Delay** (one way, applied on both egress WAN interfaces
`r1:eth2` and `r2:eth1`, so RTT grows by *twice* the slider), **Jitter**, **Loss** and **Rate**, then
**Apply**, **Reset** and **▶ Run**. **Apply** runs Linux Traffic Control (`tc`) `netem` on both
routers; **Commands run** shows the exact `tc` commands, so you can run them by hand. **▶ Run**
applies the levers, then starts an 8-second `iperf3` upload on `client` to `192.168.2.10`. **Reset**
restores the lab's starting `delay 20ms rate 10mbit limit 200` on both WAN interfaces.

Under the strip, pick any TCP connection by its source and destination address and port to see two
views of the same transfer (a run's own connection is picked for you):

- **Ladder** draws the connection segment by segment in time order, showing sequence numbers,
  acknowledgments, SACK blocks, duplicate acknowledgments (ACKs), and retransmissions.
- **Results** summarizes the connection: the levers it ran under, four tiles, a one-line verdict
  and three charts over time. The four tiles are:
  - **Data delivered**: goodput, the new application bytes acknowledged per second
    (retransmissions do not count).
  - **Round trip**: the time from each data segment to the ACK that covers it, lowest to highest.
  - **Jitter**: how much one round-trip sample differs from the next, on average.
  - **Sent again**: retransmitted segments.

  Under the tiles:
  - **The verdict and its Why fold** name what limited the transfer. The fold shows three numbers:
    the time spent waiting on a full receive window, the window this path needs (the
    Bandwidth-Delay Product (BDP)), and the largest receive window offered.
  - **Three charts**: data delivered per second; the round trip (an average line with lowest–highest
    shading); and the data sent but not yet acknowledged (bytes in flight), drawn against the
    receiver's advertised window. Red ticks under the time axis mark segments sent again; orange
    ticks mark duplicate ACKs.
- **Pin this run** freezes the current run's lines on the charts so you can overlay the next run
  directly on top of it; each tile and lever then also says "pinned: …".

### The window, the BDP and RFC 7323 window scaling

TCP can keep at most `min(cwnd, rwnd)` bytes in flight without an ACK: `cwnd` is the sender's
congestion window and `rwnd` is the receiver's advertised window. To keep a pipe of rate `B` and
round-trip time `RTT` full, the sender must keep `BDP = B × RTT` bytes in flight. For example, on a
10 Mbit/s link with a 400 ms RTT, `BDP = 10,000,000 bits/s × 0.4 s / 8 = 500,000 bytes`, about 500
kilobytes (KB).

The base TCP header (Request for Comments (RFC) 9293 §3.1) only has a 16-bit Window field. That
caps an unscaled `rwnd` at 65,535 bytes. RFC 7323 §2 adds the 3-byte **Window Scale** option,
padded with a 1-byte No-Operation option to a 32-bit word boundary. It is negotiated only in the
Synchronize (`SYN`) and `SYN-ACK` packets of the handshake. Each side sends a shift count `S`
(0 to 14), which multiplies every later 16-bit Window field by `2^S` (up to 1 GiB).

```figure
type: header
title: TCP Window Scale option with 1-byte NOP padding, negotiated in SYN and SYN-ACK
note: "Layout from RFC 7323 §2."
width: 32
fields:
  - {name: Kind, bits: 8, value: 3, about: "Option kind 3 = Window Scale"}
  - {name: Length, bits: 8, value: 3, about: "Always 3 bytes"}
  - {name: Shift.cnt, bits: 8, value: 7, highlight: true, about: "Scale factor 2^7 = 128; max 14"}
  - {name: NOP, bits: 8, value: 1, about: "No-Operation padding (kind 1) to align to 32 bits"}
```

Even with window scaling on, Linux caps how far a socket's receive buffer may autotune. The cap is
the third number of `net.ipv4.tcp_rmem` (`min default max`). Linux also reserves part of that buffer
for kernel metadata.

So `tcp_rmem` max must be at least `2 × BDP` (autotuning sizes the buffer at about twice the data the application read per round trip), and 4× gives comfortable
headroom.

<details class="deeper"><summary>Going deeper: how Linux turns tcp_rmem into a window</summary>

The receiver never advertises its whole buffer. Each arriving segment is stored in a kernel buffer
(an `sk_buff`) that costs more memory than the payload it carries, and the window has to stay
within what the buffer can really hold. Older kernels reserved a fixed share set by
`tcp_adv_win_scale` (default 1, so half). Since Linux 6.6 that setting is obsolete: the kernel
measures the real payload-to-memory ratio of the segments it receives and advertises that share,
about 61% on this lab's traffic. That is why the lab's 256 KB cap shows up as about 156 KB of window.

The window also grows only as fast as the data drains. Receive-buffer autotuning (Dynamic Right
Sizing) measures how many bytes the application read in one round trip and sets the buffer to about
twice that, up to the `tcp_rmem` maximum. A buffer fixed with `SO_RCVBUF` (as `iperf3 -w` does)
switches autotuning off for that socket.

The shift count is chosen once, in the SYN, from the largest buffer the socket could ever reach:
the `tcp_rmem` maximum or `net.core.rmem_max`, whichever is larger. A TCP connection opened before
you raise `tcp_rmem` keeps its old shift and can
never advertise a window larger than `65,535 × 2^shift`. Only new connections benefit, which is why
every run in this lab opens a fresh `iperf3` connection.

</details>

```show
title: A window smaller than the pipe
text: Simulated. Step through one round trip with 200 ms of delay each way and a 128 KB receive window.
tables:
  "client: one round trip (400 ms)":
    columns: [quantity, value]
    rows:
      - [BDP at 10 Mbit/s, "500 KB"]
      - [server's window, "128 KB"]
      - [best rate, "-"]
simulate:
  - caption: client sends a full window, 128 KB, in about 100 ms at 10 Mbit/s. Then the window is used up.
    send:
      - {path: [client, r1, r2, server], label: "128 KB", color: "#e8590c"}
    ports: {client:eth1: {text: window full, tone: warn}}
  - caption: The first ACKs return 400 ms after the first byte left. For about 300 ms of every round trip the WAN carries nothing from client.
    send:
      - {path: [server, r2, r1, client], label: ACKs, color: "#c2255c"}
    ports: {r1:eth2: {text: idle ~75%, tone: muted}}
  - caption: So client moves 128 KB per 0.4 s, about 2.6 Mbit/s, on a 10 Mbit/s link. Only a window of 500 KB or more fills the pipe, and that needs window scaling and a big enough tcp_rmem.
    tables: {"client: one round trip (400 ms)": {set: [[best rate, "128 KB ÷ 0.4 s ≈ 2.6 Mbit/s"]]}}
```

### Reading `ss -tni` on the sender

While an upload runs on `client`, `ss -tni dst 192.168.2.10:5201` prints the sender kernel's live
view of the connection:

```text
cubic wscale:7,7 rto:244 rtt:41.2/1.5 ato:40 mss:1448 pmtu:1500 rcvmss:536 advmss:1448
cwnd:46 bytes_acked:4923200 segs_out:3450 retrans:0/0 minrtt:40.3 snd_wnd:248960
```

| Field | What it means |
|---|---|
| `reno` / `cubic` | Active congestion control algorithm on this socket |
| `wscale:a,b` | Peer's shift count `a` (`server` scales `rwnd` by `2^a`), local shift count `b` |
| `rtt:srtt/rttvar`, `minrtt` | Smoothed RTT, RTT variation (jitter), and minimum RTT seen (ms) |
| `cwnd` | Congestion window in segments (multiply by `mss` for bytes) |
| `snd_wnd` | Receiver's currently advertised `rwnd` in bytes |
| `rwnd_limited` | Milliseconds and % of busy time blocked by `snd_wnd` (absent when 0) |
| `retrans:cur/tot` | Segments currently in retransmission / total retransmissions on this socket |

### Reordering vs loss, and the Mathis loss law

Classic TCP (RFC 5681 §3.2) assumes packets arrive in order. It treats **three duplicate ACKs** as
proof that a packet was lost, and answers with a fast retransmit and a `cwnd` cut. When packets
overtake one another, the receiver sends duplicate ACKs even though nothing was dropped. The result
is **spurious retransmissions** and needless `cwnd` cuts. **RACK-TLP** (RACK with Tail Loss Probe,
RFC 8985) replaces packet counting with a time-based **reordering window** (`RACK.reo_wnd`). Once
reordering is detected, RACK waits a fraction of the RTT before declaring an older segment lost.
That wait can grow up to one smoothed RTT.

When packets really *are* dropped at probability `p`, loss-based TCP enters a sawtooth: `cwnd` grows
until a drop, then drops sharply (by 50% in Reno, RFC 5681; by 30% in CUBIC, RFC 9438). Mathis et
al. (1997) showed that steady-state Reno throughput scales roughly as:

`throughput ≈ (MSS / RTT) × (1.22 / √p)`

The authors also state the limits. The rule assumes light to moderate loss, no retransmission timeouts, and a receive window that never
runs out ([Mathis et al., 1997](https://cseweb.ucsd.edu/classes/wi01/cse222/papers/mathis-tcpmodel-ccr97.pdf)). Keep
that last one in mind: in Part 2 the window is the limit, so the rule doesn't apply there.

Because `√p` sits in the denominator, 1% loss does *not* leave 99% of throughput: it slashes it.
Multiplying the RTT by 5 slashes it by another factor of 5.

```show
title: Late is not lost
text: Simulated. Step through one segment held back on the WAN, and how a counting sender and RACK each judge it.
simplifies: Four segments; reo_wnd starts at a quarter of the 40 ms lowest round trip, 10 ms, and grows after D-SACKs.
simulate:
  - caption: client sends segments 1 to 4. The WAN holds segment 1 back by 20 ms; 2, 3 and 4 overtake it.
    send:
      - {path: [client, r1, r2], label: seg 1 (held 20 ms), color: "#868e96"}
      - {path: [client, r1, r2, server], label: "seg 2, 3, 4", color: "#e8590c", at: 0.4}
    ports: {r2:eth1: {text: seg 1 delayed, tone: warn}}
  - caption: server can only acknowledge up to segment 1, so it sends duplicate ACKs with SACK blocks for 2 to 4.
    send:
      - {path: [server, r2, r1, client], label: "dup ACK, SACK 2–4", color: "#c2255c"}
  - caption: Three duplicates, or more than reo_wnd since segment 1 left while a later one is acknowledged, and client resends segment 1 and cuts cwnd, although nothing was lost.
    send:
      - {path: [client, r1, r2, server], label: seg 1 again, color: "#c92a2a"}
    ports: {client:eth1: {text: cwnd cut (spurious), tone: bad}}
  - caption: The original segment 1 arrives too, so server has it twice and says so with a D-SACK. client learns the resend was spurious and can widen its reordering window for this path.
    send:
      - {path: [r2, server], label: seg 1 (original), color: "#868e96"}
      - {path: [server, r2, r1, client], label: D-SACK seg 1, color: "#2b8a3e", at: 0.8}
    ports: {r2:eth1: null}
```

## Part 1 — Baseline: the link sets the pace

Before changing anything, you need a clean reference run. Without a pinned baseline, every number on
a performance graph is just a guess.

On the starting network, `r1:eth2` and `r2:eth1` each apply `delay 20ms rate 10mbit limit 200` on
egress. One round trip across the WAN takes `20 ms + 20 ms = 40 ms`, plus serialization time. That
is ~1.2 ms per 1,500-byte packet at 10 Mbit/s, so ~42 ms in all. At 10 Mbit/s, the path's BDP is
`10,000,000 × 0.04 / 8 = 50,000 bytes`: 50 KB, about 35 Maximum Segment Size (MSS) segments of
1,448 bytes.

Both hosts have TCP Segmentation Offload (TSO), Generic Segmentation Offload (GSO) and
Generic Receive Offload (GRO) turned off. That way captures and the Viewer see every real wire
segment.

```show
title: Baseline TCP upload across the 10 Mbit/s, 40 ms WAN
text: Simulated. Data segments leave client toward server; ACKs return 40 ms later.
simulate:
  - caption: "client sends a full-size data segment, 1,448 bytes of payload, toward server port 5201. r1's eth2 adds 20 ms of delay and clocks it onto the 10 Mbit/s WAN in about 1.2 ms."
    send:
      - {path: [client, r1, r2, server], label: "DATA 1448 B", color: "#e8590c", pdu: {proto: TCP data, Source IP: "192.168.1.10", Destination IP: "192.168.2.10", Dst port: "5201", Payload: 1448 B}, tag: [Dst port, Payload]}
  - caption: "server's ACK comes back through r2's eth1, which adds another 20 ms. About 42 ms after sending, client learns the segment arrived. To keep the link busy it needs about 50 KB, one BDP, in flight at all times."
    send:
      - {path: [server, r2, r1, client], label: "ACK", color: "#c2255c", pdu: {proto: TCP ACK, Source IP: "192.168.2.10", Destination IP: "192.168.1.10", Round trip: "~42 ms"}, tag: [Round trip]}
```

**Predict:** On a clean 10 Mbit/s, 40 ms link with `server`'s receive buffer capped at 256 KB, will
this 8-second upload be limited by the link or by the receive window? Roughly what **Data
delivered**, **Round trip**, and **Sent again** tiles do you expect?

Open the **Viewer**, go to **Experiments**, and click **▶ Run** (or run the upload directly on `client`):

```bash on:client
iperf3 -c 192.168.2.10 -t 8 -b 20M | tail -4
```

To see the kernel's socket view during the same transfer, run a short upload and sample `ss -tni`:

```bash on:client
iperf3 -c 192.168.2.10 -t 5 -b 20M >/dev/null & sleep 3
ss -tni dst 192.168.2.10:5201; wait
```

```vendors
ios-xe:
  cmd: show tcp brief
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/command/iap-cr-book/iap-s3.html
junos:
  cmd: |
    # extensive adds per-socket rtt, mss and windows (sndcwnd, rcvwnd)
    show system connections extensive
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/reference/command-summary/show-system-connections.html
```

Inspect the **r1** WAN egress queue configuration as well:

```bash on:r1
tc -s qdisc show dev eth2
```

In the Viewer's **Results** view, select the completed upload connection (source `192.168.1.10`,
destination `192.168.2.10` port `5201`), read the four tiles and the **Why** fold, then click
**Pin this run** so this baseline stays on the charts for every Part that follows.

### What happened

```text
[  5]   0.00-8.00   sec  10.5 MBytes  11.0 Mbits/sec    0             sender
[  5]   0.00-8.13   sec  9.12 MBytes  9.41 Mbits/sec                  receiver

ESTAB 0      1305104  192.168.1.10:39228 192.168.2.10:5201
	 reno wscale:3,7 rto:331 rtt:130.589/0.306 mss:1448 ... cwnd:217 ...
	 delivery_rate 9583520bps ... rwnd_limited:2619ms(92.3%) unacked:108 ...
	 minrtt:40.664 snd_wnd:155928
```

**Data delivered** sits at **9.41 Mbit/s**: the full 10 Mbit/s wire rate minus the Ethernet,
Internet Protocol version 4 (IPv4) and TCP headers. **Jitter** is near zero, and **Sent again** is
`0`. In `ss -tni`, `minrtt:40.664` confirms the 40 ms propagation RTT. `snd_wnd:155928` (~156 KB) is
more than triple the 50 KB BDP, so the 10 Mbit/s WAN rate sets the pace. Notice that `rtt` rose to
`130.6 ms`. Reno pushed ~108 segments into `r1:eth2`'s 200-packet queue, until `server`'s 156 KB
receive window stopped it from filling the rest of the queue.

The Viewer's verdict says the same: "The path's speed and its queue set the pace". `client` spends
most of its time with the whole window out (Linux counts that as `rwnd_limited`), but the window is
about three times what the path holds, so the extra bytes only lengthen `r1`'s queue; the delivered
rate, 9.2 Mbit/s in our run, is the link's.

```show
title: What the baseline run shows
text: Simulated, from the output above. Step through Reno on the clean 10 Mbit/s, 40 ms WAN.
tables:
  "client: ss -tni":
    columns: [field, value]
    rows:
      - [minrtt, "40.7 ms"]
      - [snd_wnd, "-"]
      - [rtt, "-"]
simulate:
  - caption: The path's BDP is 50 KB, about 35 segments. server offers a window of about 156 KB, three times that, so the window doesn't hold client back.
    send:
      - {path: [server, r2, r1, client], label: "ACK win ≈ 156 KB", color: "#c2255c"}
    tables: {"client: ss -tni": {set: [[snd_wnd, "155,928"]]}}
  - caption: Reno keeps growing cwnd. The 35 segments that fill the wire are delivered at 10 Mbit/s; the rest, about 108 segments, wait in r1's 200-packet queue.
    send:
      - {path: [client, r1], label: "~108 segments queued", color: "#e8590c"}
    ports: {r1:eth2: {text: "~108/200 queued", tone: warn}}
    tables: {"client: ss -tni": {set: [[rtt, "130.6 ms"]]}}
  - caption: Data delivered is 9.41 Mbit/s, the line rate less headers, with nothing sent again. The link sets the pace; the queue only adds delay.
    send:
      - {path: [client, r1, r2, server], label: "9.41 Mbit/s", color: "#2b8a3e"}
```

```quiz
question: "In the baseline, `minrtt` is 40.7 ms but `rtt` is 130.6 ms. Where do the extra 90 ms come from?"
choices:
  - text: "About 108 of client's segments waiting in r1's 200-packet queue"
    correct: true
    why: "Reno grows until something stops it; everything beyond the 50 KB BDP waits in r1's egress queue and adds delay."
  - text: "Retransmissions"
    why: "Sent again was 0; nothing was resent."
  - text: "server being slow to acknowledge"
    why: "server acknowledges promptly; the time is spent in the queue before the WAN."
```

```quiz
question: "Why does the baseline count as limited by the link, not the receive window?"
choices:
  - text: "server's 156 KB window is three times the 50 KB BDP, and data delivered is at line rate with nothing resent"
    correct: true
    why: "When the window exceeds the BDP, the link's 10 Mbit/s is the narrowest section."
  - text: "Because rwnd_limited is 92%"
    why: "That points the other way: client often hit the window because Reno had parked about 108 segments in r1's queue. The delivered rate was already at line speed."
  - text: "Because the RTT is 130 ms"
    why: "A high RTT here comes from the queue, which the link rate creates; it doesn't decide the limit by itself."
```

## Part 2 — Latency, the bandwidth-delay product and the receive window

A common myth is that high latency only makes interactive clicks feel sluggish and does not affect
bulk file transfers. Latency actually hits bulk TCP in two separate ways: it stretches slow start,
and it raises the BDP until the receiver's window becomes the bottleneck.

In slow start (RFC 5681 §3.1), `cwnd` doubles once per RTT. Doubling from 10 segments to 350
segments takes 6 round trips: 0.24 seconds at 40 ms RTT, but 2.4 seconds at 400 ms RTT. Once slow
start finishes, the sender must keep `BDP = B × RTT` bytes in flight to saturate the pipe:

| One-way Delay slider | Round trip (RTT) | Path BDP at 10 Mbit/s | Segments (1,448 B MSS) |
|---|---|---|---|
| 20 ms (baseline) | 40 ms | 50 KB | ~35 |
| 100 ms | 200 ms | 250 KB | ~173 |
| 200 ms | 400 ms | 500 KB | ~345 |

```mermaid
sequenceDiagram
  participant C as client (sender)
  participant S as server (receiver)
  Note over C,S: 200 ms each way (400 ms RTT), rwnd = 128 KB
  C->>S: Send 128 KB burst (fills rwnd)
  Note over C: TCP Window Full — must wait!
  S-->>C: ACKs arrive 400 ms later
  Note over C: Max rate = 128 KB / 0.4 s = 2.6 Mbit/s
```

**Predict:** `server` starts with `net.ipv4.tcp_rmem` max set to `262144` bytes (256 KB), which lets
it advertise roughly 128–192 KB of receive window. The diagram above works out the 400 ms round
trip. At `100 ms` on the **Delay** slider (200 ms RTT, 250 KB BDP), the window is much closer to
the BDP. Will it still hold the upload back, and roughly what **Data delivered** do you expect?
Which of the three charts will show the limit, and how?

On the Viewer's lever strip, step **Delay** upward (leaving Jitter `0 ms`, Loss
`0%`, Rate `10 Mbit/s`):

1. Set **Delay** to `100 ms`, then click **▶ Run**. Compare the new
   lines against your pinned 20 ms baseline.
2. Set **Delay** to `200 ms`, then click **▶ Run**. Open the **Why**
   fold on the verdict and look at the third chart (bytes in flight vs the receiver's window).

Now run a "what if" experiment where the receive buffer is tiny (simulating a host with a small
buffer or without RFC 7323 window scaling, capped at 64 KB). At `200 ms` delay, run a window-capped
upload from `client` (or temporarily shrink `server`'s `tcp_rmem` to 65,536 bytes):

```bash on:client
iperf3 -c 192.168.2.10 -t 8 -b 20M -w 32K | tail -4
```

Select that connection in **Experiments** → **Results**. The verdict says **"The
receiver's window holds this connection back"**, the bytes-in-flight line hits a flat ceiling at the
receiver's window, and **Sent again** stays at zero. In `ss -tni` on `client`, `rwnd_limited` climbs
as the run goes on: about 10% after the first second, about 60% a few seconds in, in our runs.
`sndbuf_limited` shows up too, because `-w` sets the send and receive socket buffers on both ends
(iperf3(1)), so `client`'s own send buffer is small as well.

**Task 1.** Raise `server`'s receive-buffer autotuning ceiling (`net.ipv4.tcp_rmem`) to at least
`2097152` bytes (2 megabytes (MB), 4× the 500 KB BDP of the 400 ms path) and ensure window scaling
(`net.ipv4.tcp_window_scaling=1`) is enabled.

```bash on:server
sysctl -w net.ipv4.tcp_rmem="4096 131072 2097152"
sysctl -w net.ipv4.tcp_window_scaling=1
```

```vendors
ios-xe:
  cmd: |
    # a window above 65535 turns RFC 7323 window scaling on for the router's own TCP
    ip tcp window-size 262144
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iap-tcp_for_xe.html
```

Set **Delay** back to `100 ms`, and click **▶ Run** again: compare it with
the 100 ms run from step 1. Then try `200 ms` once more and look at **Sent again**. When you finish
observing, click **Reset** on the lever strip to return the WAN to `delay 20ms rate 10mbit limit 200`.

### What happened

```text
# 100 ms one-way delay (200 ms RTT), before Task 1 (tcp_rmem max 256 KB):
[  5]   0.00-8.00   sec  6.50 MBytes  6.82 Mbits/sec    0             sender
[  5]   0.00-8.20   sec  5.38 MBytes  5.50 Mbits/sec                  receiver

# 200 ms one-way delay with -w 32K (tiny receive window):
[  5]   0.00-8.00   sec   640 KBytes   655 Kbits/sec    0             sender
[  5]   0.00-8.41   sec   640 KBytes   624 Kbits/sec                  receiver

# 100 ms one-way delay, after Task 1 (tcp_rmem max 2 MB):
[  5]   0.00-8.00   sec  10.8 MBytes  11.3 Mbits/sec  274             sender
[  5]   0.00-8.20   sec  7.88 MBytes  8.05 Mbits/sec                  receiver

# 200 ms one-way delay, after Task 1:
[  5]   0.00-8.00   sec  8.25 MBytes  8.65 Mbits/sec  286             sender
[  5]   0.00-8.40   sec  5.62 MBytes  5.62 Mbits/sec                  receiver
```

At 200 ms RTT the pipe holds 250 KB. With `server`'s starting 256 KB buffer cap (about 156 KB of
advertised window), the upload stalled at **5.50 Mbit/s** with zero retransmissions: `156 KB / 0.2 s
≈ 6.2 Mbit/s`, minus slow start. That is the window-limited signature: a flat bytes-in-flight line
pressed against the receiver's window, and nothing **Sent again**. `-w 32K` at 400 ms RTT crushed
it to **624 Kbit/s**. Without RFC 7323 window scaling, the 16-bit header field would cap `rwnd` at
65,535 bytes: at most `65,535 / 0.4 s = 1.31 Mbit/s` regardless of link speed.

After Task 1, `server`'s scale factor rose from `wscale:3` to `wscale:6`, and the 100 ms run
climbed to **8.05 Mbit/s**. The window is no longer the limit, so something else is.

**Sent again**
says what: 274 segments. With a big window, Reno's slow start doubles `cwnd` past what the path
holds and overflows the routers' 200-packet `netem` queue (see Implementation notes). At 200 ms the
path needs ~345 packets in flight, more than that queue plus the wire can hold. So the drops repeat,
and the run reaches only **5.62 Mbit/s**. These runs vary: in ours, the 100 ms run after Task 1
gave 6.1 to 8.2 Mbit/s and the 200 ms run 5.0 to 5.6.

Fixing the window moved the bottleneck; it didn't remove it. That is the general rule: every fix
exposes the next limit, in the order `tcp-reading-performance` listed them.

```show
title: Fixing the window moves the bottleneck
text: Simulated, from the output above. Step through the 100 ms delay run before and after Task 1.
tables:
  "100 ms one-way delay":
    columns: [run, window, delivered, sent again]
    rows:
      - [before Task 1, "~156 KB", "5.50 Mbit/s", "0"]
simulate:
  - caption: Before Task 1, server's 256 KB buffer cap offers about 156 KB of window, less than the 250 KB the 200 ms round trip needs. client sends a window and waits, with nothing lost.
    send:
      - {path: [client, r1, r2, server], label: "156 KB per RTT", color: "#e8590c"}
    ports: {client:eth1: {text: rwnd-limited, tone: warn}}
  - caption: Task 1 lets server's buffer grow to 2 MB and its shift rise from 3 to 6. Now the window is no limit, and Reno's slow start doubles past what the path and r1's queue can hold.
    send:
      - {path: [client, r1], label: big slow-start burst, color: "#c92a2a", drop: queue overflow}
    ports: {client:eth1: null, r1:eth2: {text: "200/200 full", tone: bad}}
  - caption: Throughput rises to 8.05 Mbit/s, but 274 segments are sent again. The next limit in the list, loss at the queue, is now the one that shows.
    tables: {"100 ms one-way delay": {set: [[after Task 1, "up to 2 MB", "8.05 Mbit/s", "274"]]}}
```

> **Think about it:** Why did the 200 ms delay run still take two seconds to reach 10 Mbit/s even
> after you raised `tcp_rmem`? How would a short 100 KB web download behave on that path?

```quiz
question: "At 200 ms one-way delay with server's original buffer, the upload sat at 5.5 Mbit/s with zero retransmissions. What is the signature telling you?"
choices:
  - text: "Window-limited: bytes in flight are pressed against the receiver's window, which is smaller than the BDP"
    correct: true
    why: "A flat rate with nothing sent again, close to window ÷ RTT, is the receive-window fingerprint."
  - text: "Loss-limited: the WAN is dropping packets"
    why: "Loss would show packets sent again and a sawtooth; there were none."
  - text: "The link is only 5.5 Mbit/s at that delay"
    why: "Delay doesn't change the link rate; the same link delivered 8 Mbit/s once the window was raised."
```

```quiz
question: "A path's BDP is 500 KB. What should `tcp_rmem` max on the receiver be, at least?"
choices:
  - text: "About 1 MB, twice the BDP, because Linux keeps part of the buffer for kernel overhead"
    correct: true
    why: "Only part of the buffer is advertised as window; 2 × BDP is the minimum and 4 × gives headroom, as Task 1's 2 MB does."
  - text: "Exactly 500 KB"
    why: "The advertised window would then be well under 500 KB because of the overhead reserve."
  - text: "64 KB, as long as window scaling is on"
    why: "Scaling lifts the header's limit, but the buffer still caps how big the window can grow."
```

## Part 3 — Jitter, reordering and RACK-TLP

Jitter is variation in packet delay. Reordering is what jitter can lead to: when one packet is held
back long enough, the packets behind it overtake it, and nothing was lost. TCP has to tell those
two apart, and it can only guess from the ACKs.

Classic TCP (RFC 5681 §3.2) counts: three duplicate ACKs mean "lost", so it resends at once and
halves `cwnd`. Linux softens that rule. When a SACK shows a segment arrived late rather than never,
Linux raises its duplicate-ACK threshold for that connection (`reordering` in `ss -tni`, up to
`net.ipv4.tcp_max_reordering`).

**RACK-TLP** (RFC 8985), on by default in Linux, replaces counting with time. A segment is lost once
a segment sent *after* it has been acknowledged and a **reordering window** has passed. That window,
`RACK.reo_wnd`, starts at a quarter of the lowest round trip. The receiver sends a Duplicate SACK
(D-SACK, RFC 2883) when the same data arrives twice. It tells the sender afterwards that a
retransmission was spurious, and RACK widens its window when it sees one.

```mermaid
sequenceDiagram
  participant C as client (sender)
  participant W as WAN
  participant S as server (receiver)
  C->>W: seg 1 (held back 20 ms)
  C->>W: seg 2, 3, 4 (sent at once)
  W->>S: seg 2, 3, 4 arrive first
  S-->>C: duplicate ACKs, SACK 2..4
  Note over C: RACK: seg 1 is older than an ACKed segment by more than reo_wnd → resend
  W->>S: seg 1 arrives (never lost)
  S-->>C: D-SACK: "seg 1 arrived twice"
```

This part has two experiments. The **Jitter** slider varies every packet's delay. `netem`'s own
`reorder` option sends a share of packets at once while the rest wait out the full delay. That is the
clearest way to make reordering happen, so you set it by hand.

**Predict:** With 15 ms of jitter and no loss, will **Sent again** stay at zero? And when 5% of
packets jump 20 ms ahead of the rest, which loss detector resends more data that was never lost: Linux's
adaptive duplicate-ACK counting, or RACK?

1. On the lever strip, set **Delay** `20 ms`, **Jitter** `15 ms`, **Loss** `0%`, **Rate**
   `10 Mbit/s`, and click **▶ Run**. Read **Jitter**, the round-trip shading,
   and **Sent again**, then check where the retransmissions came from:

   ```bash on:client
   nstat -az TcpRetransSegs TcpExtTCPSACKReorder TcpExtTCPDSACKRecv
   ```

2. Click **Reset**, then make 5% of packets arrive 20 ms early relative to the rest, on both WAN
   interfaces. `client` starts with RACK off (`tcp_recovery=0`):

   ```bash on:r1
   tc qdisc replace dev eth2 root netem delay 20ms reorder 5% rate 10mbit limit 200
   ```

   ```bash on:r2
   tc qdisc replace dev eth1 root netem delay 20ms reorder 5% rate 10mbit limit 200
   ```

   Run `nstat -n` on `client` to zero its counters, click **▶ Run**, **Pin this run**, and
   read `nstat` again. Then switch to **Ladder** and find a segment that arrived after the ones
   behind it.

**Task 2.** Turn RACK-TLP back on for `client` (`net.ipv4.tcp_recovery=1`, the Linux default), then
repeat step 2 and compare with the pinned run.

```bash on:client
sysctl -w net.ipv4.tcp_recovery=1
```

When you're done, click **Reset** on the lever strip: it puts back the lab's own line on both routers.

### What happened

```text
# 1. 20 ms ± 15 ms jitter, 0% loss (RACK off):
[  5]   0.00-8.00   sec  10.0 MBytes  10.5 Mbits/sec  237             sender
[  5]   0.00-8.18   sec  8.75 MBytes  8.97 Mbits/sec                  receiver
TcpRetransSegs 238   TcpExtTCPSACKReorder 3   TcpExtTCPDSACKRecv 1

# 2. 20 ms, reorder 5%, RACK off (tcp_recovery=0):
[  5]   0.00-8.00   sec  11.9 MBytes  12.4 Mbits/sec  450             sender
[  5]   0.00-8.13   sec  9.62 MBytes  9.93 Mbits/sec                  receiver
TcpRetransSegs 451   TcpExtTCPSACKReorder 2819   TcpExtTCPDSACKRecv 1

# Task 2. 20 ms, reorder 5%, RACK on (tcp_recovery=1):
[  5]   0.00-8.00   sec  9.00 MBytes  9.44 Mbits/sec  854             sender
[  5]   0.00-8.04   sec  7.38 MBytes  7.69 Mbits/sec                  receiver
TcpRetransSegs 855   TcpExtTCPSACKReorder 1503   TcpExtTCPDSACKRecv 381
```

**Jitter alone hardly reorders here.** The 237 segments sent again are real drops, not reordering:
only 3 reordering events and 1 D-SACK. `netem`'s rate limit releases packets in turn, so most
jitter shows up as a wider round-trip band and a higher **Jitter** tile, and the retransmission
timer (`rto` in `ss -tni`) grows with it, since RFC 6298 sets it to the smoothed round trip plus four
times its variation. The drops come from the 200-packet queue, as in Part 2.

**Real reordering is another story.** With 5% of packets sent ahead of the rest, Linux saw 2,819 reordering
events. With RACK off, it raised its duplicate-ACK threshold and the 450 retransmissions were almost
all genuine queue drops: one D-SACK. With RACK on, retransmissions nearly doubled to 854, and 381
D-SACKs say those extra segments had arrived already. **Data delivered** fell from 9.93 to
7.69 Mbit/s.

Those were one pair of runs. Across five pairs of ours, RACK off sent 313 to 894 segments
again with 1 to 6 D-SACKs and delivered 8.4 to 9.9 Mbit/s, while RACK on sent 498 to 854 again with
238 to 384 D-SACKs. In four of the five pairs **Data delivered** fell with RACK on, to 6.9 to
7.9 Mbit/s; in one it rose (8.44 to 9.06 Mbit/s), so run each setting more than once.

The reordering here (20 ms) is bigger than RACK's starting window, a quarter of the ~40 ms lowest
round trip. So RACK declared packets lost that were only late, and each mistake also cut `cwnd`.

So why is RACK-TLP recommended? RFC 8985 §1.2 points to losses at the end of an application's data,
where no duplicate ACKs come back and duplicate-ACK counting can only recover by retransmission
timeout, and to lost retransmissions. RACK and its tail loss probe aim to repair those within round
trips instead. The cost, as this lab shows, is spurious retransmissions when reordering exceeds
the starting window; D-SACK lets RACK widen `reo_wnd` to adapt.

<details class="deeper"><summary>Going deeper: how RACK widens its window and what the tail loss probe sends</summary>

RACK starts with a reordering window of a quarter of the minimum round trip (`RACK.min_RTT / 4`).
It uses zero instead while it has seen no reordering on the connection and is in fast recovery or
RTO recovery, so clear losses are repaired quickly (RFC 8985 §6.2). The starting value is the same
factor Linux had used to delay Early Retransmit, and experience showed it worked reasonably well.

Each round trip that brings a D-SACK raises a multiplier. So the window grows to 2, 3, 4… quarters
of the minimum round trip, never above the smoothed round trip. After
16 loss recoveries with no new D-SACK, the multiplier resets to 1. On a path where 5% of packets
arrive 20 ms ahead of the rest and the minimum round trip is 40 ms, the window needs at least two steps to cover
the delay, and every spurious retransmission before that also cut `cwnd`.

The tail loss probe handles the case where no later segment is acknowledged at all, so RACK has
nothing to compare with. After the last segment is sent, a probe timeout (PTO) of two smoothed
round trips starts; if only one segment is in flight, the worst-case delayed-ACK time is added, and
the PTO never exceeds the retransmission timeout (RFC 8985 §7.2). When it fires, the sender resends
the last segment (or sends a new one). The ACK for the probe carries SACK information, and RACK
then repairs any real loss in about one round trip.

Linux counts these events in `nstat`: `TcpExtTCPLossProbes` (probes sent), `TcpExtTCPLossProbeRecovery`
(probes that recovered a real loss), and `TcpExtTCPDSACKRecv` (D-SACKs that showed a retransmission
was not needed).

</details>

```show
title: RACK's window was smaller than the reordering
text: Simulated, from the counters above. Step through one held-back segment with RACK on.
tables:
  "client: nstat (Task 2 run)":
    columns: [counter, value]
    rows: []
simulate:
  - caption: r1 sends 5% of packets at once and delays the rest by 20 ms, so a few segments arrive about 20 ms ahead of the ones sent before them.
    send:
      - {path: [client, r1], label: "seg 7 (delayed 20 ms)", color: "#868e96"}
      - {path: [client, r1, r2, server], label: seg 8 (sent at once), color: "#e8590c", at: 0.3}
  - caption: seg 8 is SACKed. RACK's reordering window is about 10 ms, a quarter of the 40 ms lowest round trip, and seg 7 is now more than 10 ms older than an acknowledged segment, so RACK marks it lost and resends it.
    send:
      - {path: [server, r2, r1, client], label: "SACK seg 8", color: "#c2255c"}
      - {path: [client, r1, r2, server], label: seg 7 again, color: "#c92a2a", at: 2.1}
  - caption: The delayed original arrives as well, and server reports it with a D-SACK. Over the run that happened 381 times, retransmissions rose to 854, and each mistake also cut cwnd.
    send:
      - {path: [server, r2, r1, client], label: D-SACK seg 7, color: "#2b8a3e"}
    tables: {"client: nstat (Task 2 run)": {set: [[TcpRetransSegs, "855"], [TcpExtTCPDSACKRecv, "381"]]}}
```

```show
title: Three runs, three sets of counters
text: Step through the What happened output above, one run at a time.
simplifies: iperf3's sender and receiver lines and three nstat counters per run; the commands between runs are left out.
scene: {type: terminal, host: client, prompt: "#", from: "tcp-network-conditions Part 3, iperf3 and nstat on client (README output)"}
simulate:
  - caption: Jitter alone, RACK off. 237 segments sent again, but only 3 reordering events and 1 D-SACK. These were real queue drops.
    run:
      cmd: "# 1. 20 ms ± 15 ms jitter, 0% loss (RACK off)"
      out: |
        [  5]   0.00-8.00   sec  10.0 MBytes  10.5 Mbits/sec  237             sender
        [  5]   0.00-8.18   sec  8.75 MBytes  8.97 Mbits/sec                  receiver
        TcpRetransSegs 238   TcpExtTCPSACKReorder 3   TcpExtTCPDSACKRecv 1
      hl: {"TcpExtTCPSACKReorder 3": ok, "TcpExtTCPDSACKRecv 1": ok}
  - caption: 5% reordering, RACK off. Linux saw 2,819 reordering events and raised its duplicate-ACK threshold. Still only 1 D-SACK, and 9.93 Mbit/s delivered.
    run:
      cmd: "# 2. 20 ms, reorder 5%, RACK off (tcp_recovery=0)"
      out: |
        [  5]   0.00-8.00   sec  11.9 MBytes  12.4 Mbits/sec  450             sender
        [  5]   0.00-8.13   sec  9.62 MBytes  9.93 Mbits/sec                  receiver
        TcpRetransSegs 451   TcpExtTCPSACKReorder 2819   TcpExtTCPDSACKRecv 1
      hl: {"TcpExtTCPSACKReorder 2819": warn, "9.93 Mbits/sec": ok}
  - caption: Task 2, RACK on. Retransmissions nearly double, and 381 D-SACKs say those segments had arrived already. Delivery falls to 7.69 Mbit/s.
    run:
      cmd: "# Task 2. 20 ms, reorder 5%, RACK on (tcp_recovery=1)"
      out: |
        [  5]   0.00-8.00   sec  9.00 MBytes  9.44 Mbits/sec  854             sender
        [  5]   0.00-8.04   sec  7.38 MBytes  7.69 Mbits/sec                  receiver
        TcpRetransSegs 855   TcpExtTCPSACKReorder 1503   TcpExtTCPDSACKRecv 381
      hl: {"TcpExtTCPDSACKRecv 381": bad, "7.69 Mbits/sec": warn, "TcpRetransSegs 855": warn}
```

<details class="deeper"><summary>Going deeper: how netem's jitter and reorder differ</summary>

`netem delay 20ms 15ms` draws each packet's delay at random from 5 to 35 ms. Without a rate limit,
a packet that draws a shorter delay can leave before the one ahead of it. With `rate`, `netem`
schedules each packet after the one before it has been sent, so most of the variation turns into
delay rather than reordering. `reorder 5%` (which needs a `delay`) sends 5% of packets at once and
delays the rest, so those 5% jump the queue by the full 20 ms.

Real networks reorder too. RFC 8985 §1.2 names link-layer protocols such as 802.11 block ACK, link
bonding, and routers' internal load balancing such as Equal-Cost Multipath (ECMP).

</details>

```quiz
question: "With RACK on, retransmissions nearly doubled and D-SACKs rose to 381. What does a D-SACK tell client?"
choices:
  - text: "That a segment it resent had already arrived, so the resend was spurious"
    correct: true
    why: "server received the same bytes twice and says so; RACK uses that to widen its reordering window."
  - text: "That a segment was lost twice"
    why: "A D-SACK reports a duplicate arrival, the opposite of a loss."
  - text: "That server's buffer is full"
    why: "A full buffer is signaled by the window, not by SACK blocks."
```

```quiz
question: "Why does Linux keep RACK on by default, given that it did worse here?"
choices:
  - text: "RACK and its tail loss probe can repair losses at the tail of a transfer within round trips, where duplicate-ACK counting has to wait for a timeout"
    correct: true
    why: "With no later segments there are no duplicate ACKs to count. This lab shows the cost: it reorders by 20 ms, more than RACK's starting window, and D-SACK lets RACK widen that window."
  - text: "RACK never resends data that wasn't lost"
    why: "It can, as this run showed; it trades a few spurious resends for faster loss recovery."
  - text: "Duplicate-ACK counting doesn't work with SACK"
    why: "Linux combines them; the issue is how quickly each spots a real loss, especially at the tail."
```

## Part 4 — Loss, the congestion window sawtooth and the Mathis rule

Packet loss hurts TCP far out of proportion to the fraction of packets dropped. Losing 1% of packets
does not cost 1% of throughput: it can cost 70% or more. Loss-based TCP treats every drop as a sign
that a router queue just overflowed, and cuts `cwnd` at once.

With `client` starting on classic **Reno** (RFC 5681 §3.1–3.2), each loss event halves `cwnd`, and
recovery climbs linearly by just 1 MSS per RTT. Mathis, Semke, Mahdavi, and Ott (1997) derived the
steady-state ceiling for this sawtooth:

`throughput ≈ (MSS / RTT) × (1.22 / √p)`

| Loss rate (`p`) | Mathis ceiling at 40 ms RTT (1,448 B MSS) | Mathis ceiling at 200 ms RTT (1,448 B MSS) |
|---|---|---|
| 0.5% (`0.005`) | ~5.0 Mbit/s | ~1.0 Mbit/s |
| 1.0% (`0.01`) | ~3.5 Mbit/s | ~0.7 Mbit/s |
| 2.0% (`0.02`) | ~2.5 Mbit/s | ~0.5 Mbit/s |

```mermaid
flowchart LR
  D["1 packet dropped"] --> R["Dup ACKs / SACK"]
  R --> C["cwnd cut (50% Reno, 30% CUBIC)"]
  C --> G["Slow climb back (+1 MSS/RTT in Reno)"]
  G -->|"Longer RTT = slower climb"| D
```

**Predict:** Starting from the reset baseline (`20 ms` delay, `10 Mbit/s`), how will **Data
delivered** and the bytes-in-flight chart change at `0.5%`, `1%`, and `2%` loss? And what happens
when you keep `1%` loss while raising **Delay** to `100 ms` (200 ms RTT)?

On the lever strip, keep **Delay** `20 ms`, **Jitter** `0 ms`, **Rate** `10 Mbit/s`, and run three
loss steps, clicking **▶ Run** for each:

1. **Loss** `0.5%` → run and note **Data delivered** and **Sent again**.
2. **Loss** `1%` → run and **Pin this run**. Notice the sawtooth in the bytes-in-flight chart and
   the matching red/orange ticks under the time axis.
3. **Loss** `2%` → run and compare with `1%`: doubling loss cuts throughput by roughly `√2` (~1.4×).
4. Now combine Part 2 and Part 4: set **Delay** `100 ms` (200 ms RTT) and **Loss** `1%`, click
   **▶ Run**, and **Pin this run**.

Watch how harshly Reno collapses when 1% loss meets a 200 ms RTT. Now try **CUBIC** (RFC 9438),
the usual Linux build default (the kernel's own Kconfig choice), which cuts `cwnd` by only 30% (`β = 0.7`) and grows it along a cubic curve that
depends on the time since the last loss rather than on the round trip. **Predict** first: does a
gentler cut rescue this path?

**Task 3.** Switch `client`'s TCP congestion control algorithm from `reno` to `cubic`.

```bash on:client
sysctl -w net.ipv4.tcp_congestion_control=cubic
```

Click **▶ Run** again under the same `100 ms` delay and `1%` loss, and compare the new
CUBIC run against your pinned Reno run in **Results** and with `ss -tni` on `client`. When done,
click **Reset** on the lever strip.

### What happened

```text
# 20 ms delay (40 ms RTT) + 0.5% loss (Reno):
[  5]   0.00-8.04   sec  5.25 MBytes  5.47 Mbits/sec                  receiver

# 20 ms delay (40 ms RTT) + 1% loss (Reno):
[  5]   0.00-8.04   sec  3.25 MBytes  3.39 Mbits/sec                  receiver

# 100 ms delay (200 ms RTT) + 1% loss (Reno):
[  5]   0.00-8.21   sec  1.00 MBytes  1.02 Mbits/sec                  receiver

# 100 ms delay (200 ms RTT) + 1% loss (CUBIC):
[  5]   0.00-8.20   sec   896 KBytes   895 Kbits/sec                  receiver
```

Every drop sent a red retransmission tick and an orange cluster of duplicate ACKs onto the time axis,
carving a sawtooth into the bytes-in-flight chart. Under Reno at 40 ms RTT, **0.5% loss** cut the
10 Mbit/s link to **5.47 Mbit/s** and **1% loss** cut it to **3.39 Mbit/s**, close to Mathis's
`(MSS / RTT) × (1.22 / √p)` predictions (`5.0` and `3.5 Mbit/s`). Runs vary: in ours, 0.5% loss gave
5.2 to 6.3 Mbit/s and 1% gave 2.5 to 4.3.

Then we raised one-way delay to 100 ms (200 ms RTT) and
kept 1% loss. That collapsed throughput to **a few Mbit/s at most, often about 1**, under both Reno
and CUBIC (RFC 9438).

CUBIC did not reliably do better: run it a few times and you'll see both spread widely. In sixteen
8-second runs of ours, Reno delivered 0.4 to 3.2 Mbit/s and CUBIC 0.9 to 3.7, most runs of either
between 1 and 2.6. Mathis's 0.7 Mbit/s describes the steady sawtooth; an 8-second run at 200 ms is
only 40 round trips, so how early the first losses come moves each run a lot.

CUBIC's gentler cut and
faster regrowth pay off on long paths with *occasional* loss, where it has time to climb between
drops. At 1% random loss a drop comes every ~100 segments, sooner than any loss-based algorithm can
regrow, so most of the 10 Mbit/s link stays unused whichever one you pick.

<details class="deeper"><summary>Going deeper: where Mathis's 1.22 comes from, and why CUBIC acts like Reno here</summary>

Picture a perfect Reno sawtooth. The window climbs from `W/2` to `W` segments, one segment per
round trip, then one loss halves it. One cycle lasts `W/2` round trips and carries about
`3W²/8` segments. If one packet in `1/p` is lost, a cycle carries `1/p` segments, so
`W = √(8 / 3p)`. The average window is `3W/4`, which gives
`throughput = (MSS / RTT) × √(3/2) / √p`, and `√(3/2) ≈ 1.22`. That constant is for an ACK on every
packet; the paper gives about 0.87 when the receiver delays ACKs.

The formula assumes losses arrive one per cycle, recovery always uses fast retransmit, and the
window never hits the receiver's limit. When losses cluster or the retransmission timer fires, the
real rate falls below it; the Padhye model (1998) adds timeouts and fits lossy paths better.

CUBIC (RFC 9438 §4.3) computes, at every step, the window that standard
Reno would have reached with CUBIC's `β = 0.7` cut (it grows that estimate by `3 × (1 − 0.7) /
(1 + 0.7) ≈ 0.53` segments per round trip). When this Reno-friendly estimate is larger than the
cubic curve, CUBIC uses it. On a short, slow path with frequent losses, the cubic curve never gets
far before the next drop, so CUBIC runs in this Reno-friendly region almost all the time. A gentler
cut with slower growth lands at about the same average, which is what Part 4 measured.

**The Mathis rule.** Its authors came from the Pittsburgh Supercomputing Center and Bellcore, and name an
earlier analysis by Sally Floyd as their initial inspiration. What they wanted was a link between two
worlds: what a user sees end to end, and what a provider can measure hop by hop ([Mathis et al.,
1997](https://cseweb.ucsd.edu/classes/wi01/cse222/papers/mathis-tcpmodel-ccr97.pdf)).

</details>

```show
title: One percent loss on a long path
text: Simulated, from the results above. Step through a loss-based sender on the 200 ms round trip with 1% random loss.
simplifies: Windows in segments and rounded; the drops are random, one in about every 100 segments.
tables:
  "client: congestion window (segments)":
    columns: [moment, cwnd]
    rows:
      - [start of a tooth, "20"]
simulate:
  - caption: The path needs about 173 segments in flight to fill 10 Mbit/s at 200 ms. client climbs from 20, one segment per round trip under Reno.
    send:
      - {path: [client, r1, r2, server], label: "20, 21, 22…", color: "#e8590c"}
  - caption: About every 100 segments one is dropped at random, so within a round trip or two of reaching 30-odd, a loss arrives.
    send:
      - {path: [client, r1], label: segment, color: "#c92a2a", drop: 1% random loss}
    tables: {"client: congestion window (segments)": {set: [[at the loss, "~30"]]}}
  - caption: Reno halves to about 15, CUBIC cuts to about 21; either way the next loss comes long before the window gets near 173.
    tables: {"client: congestion window (segments)": {set: [[after the cut, "15–21"]]}}
  - caption: The window lives far below the BDP, so only 1 to 2 Mbit/s of 10 is delivered in most runs, the same order as Mathis's 0.7 Mbit/s. A gentler cut can't help when losses come this often.
    ports: {r1:eth2: {text: "~90% unused", tone: bad}}
```

Loss here isn't a sign of congestion at all, and an algorithm that reads it as one can't win.
`tcp-congestion-control` shows the answer: Bottleneck Bandwidth and Round-trip propagation time
(BBR), which models the path's bandwidth and round trip instead of reacting to each loss.

```quiz
question: "Going from 1% to 2% loss at the same RTT, roughly what happens to Reno's throughput?"
choices:
  - text: "It falls by about √2, roughly 1.4 times"
    correct: true
    why: "Mathis puts √p in the denominator, so doubling p divides throughput by √2."
  - text: "It halves"
    why: "That would be proportional to p; the square root makes it less steep."
  - text: "It drops by 1%"
    why: "Loss costs far more than its own share, because every loss cuts the congestion window."
```

```quiz
question: "At 200 ms RTT with 1% loss, CUBIC did no better than Reno. Why?"
choices:
  - text: "A loss comes every ~100 segments, sooner than any loss-based algorithm can regrow its window on that path"
    correct: true
    why: "CUBIC's gentler cut and faster regrowth help with occasional loss; with constant random loss, both stay far below the BDP."
  - text: "CUBIC is disabled at high RTT"
    why: "CUBIC runs on any path; it simply can't outpace this loss rate."
  - text: "CUBIC cuts its window more than Reno"
    why: "CUBIC cuts less, to 70%; it still cuts on every loss."
```

## Part 5 — Queue and rate: bufferbloat from TCP's side

Loss-based TCP (both Reno and CUBIC) only knows a link is full when a packet drops. Say the router
before a slow link has a deep FIFO queue. TCP keeps pushing packets into that queue until it is
full, adding hundreds of milliseconds of queueing delay before the first drop ever happens.

This is **bufferbloat**. Our WAN router's `r1:eth2` has `limit 200`
packets. At 10 Mbit/s, 200 full-size (1,500-byte) packets take
`200 × 12,000 bits / 10,000,000 bits/s = 240 ms` to drain. Drop the WAN rate to **2 Mbit/s**, and
the same 200-packet queue holds **1,200 ms** of delay, thirty times the 40 ms propagation RTT. Yet
the path's true BDP is only `2 Mbit/s × 40 ms = 10 KB` (~7 packets).

<details class="deeper"><summary>Going deeper: the name bufferbloat</summary>

Jim Gettys coined it after tracing a slow home network to excessive buffering.
He and Kathleen Nichols described it in "Bufferbloat: Dark Buffers in the Internet" ([ACM Queue,
2011](https://queue.acm.org/detail.cfm?id=2071893); Communications of the ACM, 2012).

</details>

```mermaid
flowchart LR
  C["client (CUBIC)"] -->|"sends until a drop"| Q["r1:eth2 FIFO queue (200 pkts)"]
  Q -->|"drains at 2 Mbit/s (1.2 s full)"| R2["r2 → server"]
  R2 -.->|"RTT climbs from 40 ms to >800 ms"| C
```

**Predict:** The queue maths above says how far the round trip *can* climb. With **Delay** `20 ms`,
**Jitter** `0 ms`, **Loss** `0%`, and **Rate** lowered to `2 Mbit/s`, what will **Data delivered**
and **Sent again** show? Will the round trip reach that ceiling within the 8-second run, and what
will bytes in flight look like next to the 10 KB BDP?

On the lever strip, set **Delay** `20 ms`, **Jitter** `0 ms`, **Loss** `0%`, **Rate** `2 Mbit/s`,
and click **▶ Run**. While it runs, you can also check `ss -tni` on
`client` and the queue counters on `r1`:

```bash on:client
iperf3 -c 192.168.2.10 -t 5 -b 20M >/dev/null & sleep 3
ss -tni dst 192.168.2.10:5201; wait
```

```bash on:r1
tc -s qdisc show dev eth2
```

In `tcp-queues-ecn`, you saw that routers prevent bufferbloat with **Active Queue Management (AQM)**
such as `fq_codel`. You also saw **Explicit Congestion Notification (ECN)** (RFC 3168): an AQM
router marks packets as congestion builds instead of dropping them. By default, Linux sets
`net.ipv4.tcp_ecn=2`. That is passive: accept ECN if the peer asks, but never request it on outgoing
connections. For `client` to benefit from an ECN-capable WAN queue on its uploads, `client` must
actively request ECN in its outgoing `SYN` packets.

**Task 4.** Configure `client` to request ECN on outgoing TCP connections (`net.ipv4.tcp_ecn=1`),
then click **Reset** on the lever strip to restore the 10 Mbit/s WAN.

```bash on:client
sysctl -w net.ipv4.tcp_ecn=1
```

### What happened

```text
[  5]   0.00-8.00   sec  2.88 MBytes  3.01 Mbits/sec    0             sender
[  5]   0.00-9.08   sec  2.00 MBytes  1.85 Mbits/sec                  receiver

ESTAB 0      444536  192.168.1.10:38642 192.168.2.10:5201
	 cubic wscale:6,7 rto:481 rtt:280.96/5.109 mss:1448 ... cwnd:49 ssthresh:28 ...
	 delivery_rate 1913176bps ... unacked:49 ... minrtt:40.716 snd_wnd:201280
```

In **Results**, **Data delivered** settled at **1.85 Mbit/s**. **Round trip** climbed far above
its `40.7 ms` floor (`minrtt:40.716`), to `281 ms` within three seconds, and kept rising across the
8-second transfer. That is the same bufferbloat you measured with `ping` in `tcp-queues-ecn`, now
seen inside TCP's own RTT and bytes-in-flight charts.

`unacked:49` (~71 KB in flight, climbing
higher over time) sat parked in `r1:eth2`'s 200-packet queue. The 2 Mbit/s, 40 ms pipe only holds
10 KB (~7 segments). Enabling `tcp_ecn=1` on `client` prepares its uploads to negotiate ECN whenever
the path runs an ECN-capable AQM queue.

```show
title: A 2 Mbit/s link behind a 200-packet queue
text: Simulated, from the output above. Step through CUBIC filling r1's queue on the slow link.
tables:
  "client: ss -tni":
    columns: [field, value]
    rows:
      - [minrtt, "40.7 ms"]
      - [unacked, "-"]
      - [rtt, "-"]
simulate:
  - caption: The Rate lever drops the WAN to 2 Mbit/s. The pipe now holds only 10 KB, about 7 segments; anything more waits in r1's queue, which drains at 2 Mbit/s.
    ports: {r1:eth2: {text: "2 Mbit/s · limit 200", tone: info}}
  - caption: CUBIC sees no loss, because 200 packets is a lot of room, so it keeps growing. 49 segments are unacknowledged, about 42 of them sitting in the queue.
    send:
      - {path: [client, r1], label: "49 segments", color: "#e8590c"}
    ports: {r1:eth2: {text: queue growing, tone: warn}}
    tables: {"client: ss -tni": {set: [[unacked, "49 and rising"], [rtt, "281 ms"]]}}
  - caption: Data delivered holds at the bottleneck rate, 1.85 Mbit/s, with nothing sent again, while the round trip keeps climbing toward the 1.2 s a full queue holds. That is bufferbloat, seen from inside TCP.
    send:
      - {path: [r1, r2, server], label: "1.85 Mbit/s", color: "#2b8a3e"}
    ports: {r1:eth2: {text: "RTT → 1.2 s", tone: bad}}
```

```quiz
question: "In Part 5, the round trip climbed from 41 ms to over 280 ms while nothing was sent again. What fills the gap?"
choices:
  - text: "Packets waiting in r1's 200-packet queue, which takes 1.2 s to drain at 2 Mbit/s"
    correct: true
    why: "CUBIC keeps growing until a drop, and a deep FIFO drops late, so the queue and the delay keep growing."
  - text: "Retransmission timeouts"
    why: "Nothing was retransmitted; the extra time is queueing."
  - text: "The 2 Mbit/s rate adds propagation delay"
    why: "Propagation stays 20 ms each way; a slower link makes a full queue take longer to drain."
```

```quiz
question: "Why does `client` need `tcp_ecn=1` to benefit from an ECN-capable queue on its uploads?"
choices:
  - text: "Linux's default 2 only accepts ECN when the peer asks; client, the sender, must ask in its own SYN"
    correct: true
    why: "Without client's request the connection runs without ECN, and the queue can only drop client's packets."
  - text: "ECN must be enabled on the routers by the hosts"
    why: "Routers' queues are configured on the routers; the hosts only negotiate whether their packets are ECN-capable."
  - text: "tcp_ecn=1 turns on AQM on the WAN"
    why: "AQM is a router queue setting; tcp_ecn only controls what client negotiates."
```

## Part 6 — Put it together: which knob did this?

In real operations, nobody tells you which slider moved: you only get the tiles and charts. Use
what you observed in Parts 1–5 to diagnose three mystery runs from their **Results** view alone.

```mermaid
flowchart TD
  S["Slow transfer"] --> Q1{"Sent again > 0?"}
  Q1 -->|"Yes, Jitter low, RTT flat"| L["Packet loss (sawtooth cwnd)"]
  Q1 -->|"Yes, Jitter high, dup ACKs"| J["Jitter / reordering (spurious rtx)"]
  Q1 -->|"No (0 retrans)"| Q2{"RTT climbs far above minrtt?"}
  Q2 -->|"Yes"| B["Bufferbloat (deep queue + slow rate)"]
  Q2 -->|"No, in-flight hits rwnd"| W["Window-limited (high latency / small rwnd)"]
```

**Predict:** Before opening the answers below, read each run's **Results** signature and name
which condition (or combination) produced it:

- **Run A:** iperf3's receiver got `2.5 Mbit/s` (on a 10 Mbit/s link); **Round trip** is a
  steady `400 ms` with almost no shading; **Jitter** is under `1 ms`; **Sent again** is `0`; the
  bytes-in-flight line hits a flat ceiling right against the receiver's window line (`152 KB`), and the verdict
  says *"The receiver's window holds this connection back"*.
- **Run B:** **Data delivered** is `1.7 Mbit/s`; **Round trip** starts at `41 ms` and climbs
  steadily past one second (`41 ms–1.07 s`); **Jitter** is low; **Sent again** is `0` or a few;
  bytes in flight climbs above `200 KB` despite a 10 KB BDP.
- **Run C:** **Data delivered** bounces erratically, `1.2` to `2.5 Mbit/s` over two runs; **Round
  trip** stays near `200 ms` (`200–250 ms`); **Jitter** is `1` to `3 ms`; **Sent again** is `10` to
  `20`, with red and orange ticks scattered across the run; bytes in flight draws a jagged sawtooth well below the receiver's window.

<details class="deeper"><summary>Answers: which knob did each run?</summary>

- **Run A — High latency + small receive window (Part 2):** 200 ms one-way delay (400 ms RTT) with
  the ~152 KB receive window that `server`'s 256 KB buffer cap offers holds throughput under
  `152 KB / 0.4 s ≈ 3 Mbit/s`, with zero retransmissions; slow start brings the 8 s average to 2.5.
- **Run B — Slow link behind a deep queue / bufferbloat (Part 5):** Rate dropped to 2 Mbit/s with
  `limit 200`. TCP fills the 200-packet queue until RTT climbs from 41 ms to over a second. That
  needs Task 1's 2 MB buffer: with the starting 256 KB cap the window stopped the climb at 653 ms.
- **Run C — High latency + packet loss (Part 4):** 100 ms one-way delay (200 ms RTT) combined with
  ~1% loss. Every drop cuts `cwnd` and creates the sawtooth; the 200 ms RTT slows recovery, matching
  Mathis's `(MSS / RTT) × (1.22 / √p)`.

</details>

### What happened

Every network impairment leaves a distinct fingerprint across the four tiles and three charts:

- **Window limits** are flat and lossless.
- **Bufferbloat** drives the RTT far above `minrtt`, while goodput stays steady at the bottleneck
  rate.
- **Jitter** widens the round-trip band and raises the **Jitter** tile. **Reordering** brings orange
  duplicate-ACK ticks, and with RACK on, red ticks for segments that were only late (Part 3).
- **True loss** carves a sawtooth into bytes in flight, with red retransmission ticks and erratic
  goodput.

```show
title: Three fingerprints on one path
text: Step through the three mystery runs, after you've named them.
simplifies: Four of the Results view's readings per run, as written in the Predict list above; the charts are left out.
scene:
  type: table
  from: "tcp-network-conditions Part 6, three runs' Results views (README values)"
tables:
  "Results, run by run":
    columns: [run, delivered, round trip, jitter, sent again, in flight]
    rows: []
simulate:
  - caption: Run A. Nothing is resent, the round trip is a steady 400 ms, and bytes in flight hit a flat ceiling at the receiver's window. A window limit.
    tables: {"Results, run by run": {set: [[A, 2.5 Mbit/s, steady 400 ms, under 1 ms, "0", flat at 152 KB window]]}}
    mark: {"Results, run by run": {A: {sent again: ok, in flight: warn}}}
  - caption: Run B. Still almost nothing resent, but the round trip climbs from 41 ms past one second while 200 KB sits in flight on a 10 KB BDP. A deep queue, bufferbloat.
    tables: {"Results, run by run": {set: [[B, 1.7 Mbit/s, 41 ms → 1.07 s, low, 0 or a few, over 200 KB]]}}
    mark: {"Results, run by run": {B: {round trip: bad, in flight: warn}}}
  - caption: Run C. 10 to 20 segments resent, delivery bounces between runs, and bytes in flight draw a jagged sawtooth. Long delay with random loss.
    tables: {"Results, run by run": {set: [[C, 1.2 to 2.5 Mbit/s, 200–250 ms, 1 to 3 ms, 10 to 20, jagged sawtooth]]}}
    mark: {"Results, run by run": {C: {sent again: bad, delivered: warn}}}
```

```quiz
question: "A run shows Sent again at 0, a round trip that climbs far above minrtt, and data delivered steady at the bottleneck rate. Which condition?"
choices:
  - text: "Bufferbloat: a deep queue in front of a slow link"
    correct: true
    why: "The queue adds delay without dropping, so the rate holds while the round trip grows."
  - text: "Random packet loss"
    why: "Loss shows packets sent again and a sawtooth, which this run doesn't have."
  - text: "A small receive window"
    why: "A window limit keeps the round trip flat near minrtt; it doesn't build a queue."
```

## Implementation notes

- **Linux `tcp_rmem` overhead vs RFC 7323:** Linux keeps part of the socket receive buffer for
  kernel `sk_buff` overhead, so `snd_wnd` advertised on the wire is smaller than the raw `tcp_rmem`
  max. On the lab's 6.8 kernel the share comes from the measured payload-to-memory ratio (about
  61% in this lab); the old `tcp_adv_win_scale` setting is obsolete since Linux 6.6. Size
  `tcp_rmem` max to at least `2 × BDP` (4× for safety).
- **Linux RACK-TLP default vs RFC 5681:** Linux sets `net.ipv4.tcp_recovery=1` (RACK-TLP, RFC 8985) by default, and
  its congestion control default comes from the kernel build; this lab's image uses `net.ipv4.tcp_congestion_control=cubic` (RFC 9438).
  This lab starts `client` with `tcp_recovery=0` and `reno` so you can observe classic RFC 5681
  behavior first and measure the difference directly.
- **Linux passive ECN default vs RFC 3168:** Linux defaults `net.ipv4.tcp_ecn=2` (accept ECN from
   peers, do not request it on outgoing `SYN`s).
  Inside controlled networks or data centers with AQM routers, setting `tcp_ecn=1` enables ECN in
  both directions.
- **`tc netem` jitter, reordering, and `limit`:** `tc netem delay 20ms 15ms` draws an independent
  delay for every packet (uniform by default), which reorders packets when jitter exceeds the
  inter-packet spacing. With `rate` set, as here, `netem` releases packets in turn, so most jitter
  becomes extra delay rather than reordering (Part 3). In addition, `netem`'s `limit 200` caps the
  total packets held inside the emulator, both those in the delay pipe and those waiting on the rate
  shaper. On a 10 Mbit/s, 200 ms one-way path (400 ms RTT, BDP ~345 packets), slow start bursts
  past 200 packets in flight trigger `netem` drops even with `loss 0%`.

## Summary

- Latency, jitter, loss and queueing delay each leave their own signature in the tiles, the charts and
  the socket statistics.
- A window smaller than the bandwidth-delay product gives a flat, lossless rate close to the window divided
  by the round trip.
- You raised the receiver's buffer and the upload got faster. Then drops at the queue became the next
  limit: fixing one limit exposes another.
- Jitter is variation in delay. It becomes reordering only when packets overtake each other, and a sender
  can then mistake late segments for lost ones.
- RACK judges a loss by time. It resent more data than it needed to here, because the reordering was larger
  than its starting window.
- Loss costs far more than its own share. In the Mathis rule, throughput falls with the square root of the
  loss rate and in proportion to the round trip.
- On the long, lossy path you compared Reno and CUBIC. Neither could regrow its window before the next
  loss, so most of the link stayed unused.
- A deep queue before a slow link raises the round trip while delivery stays steady and little or nothing
  is resent.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Goodput | New application bytes acknowledged per second; retransmissions do not count | Reading the Viewer: the Experiments tab |
| Jitter | How much one round-trip sample differs from the next | Reading the Viewer: the Experiments tab |
| Reordering | Packets overtaking one another on the path, with nothing lost | Part 3 — Jitter, reordering and RACK-TLP |
| Spurious retransmission | Resending data that was only late, not lost | Reordering vs loss, and the Mathis loss law |
| RACK-TLP | Loss detection by elapsed time instead of by counting duplicate ACKs, with a tail loss probe | Reordering vs loss, and the Mathis loss law |
| Reordering window | How long RACK waits before it declares an older segment lost | Part 3 — Jitter, reordering and RACK-TLP |
| Duplicate SACK (D-SACK) | The receiver's report that the same data arrived twice | Part 3 — Jitter, reordering and RACK-TLP |
| Mathis rule | Reno's steady rate is about MSS ÷ RTT × 1.22 ÷ √p, where p is the loss rate | Reordering vs loss, and the Mathis loss law |
| Sawtooth | The congestion window's climb and sharp cut at each loss | Part 4 — Loss, the congestion window sawtooth and the Mathis rule |
| Bufferbloat | Hundreds of milliseconds of queueing delay added before the first drop | Part 5 — Queue and rate: bufferbloat from TCP's side |

## Verify

Confirm you clicked **Reset** on the lever strip (or leave the WAN at its default settings), then run
the checks from the **Checks** panel or in a terminal:

```console
labctl check tcp-network-conditions
```

## Further consideration

1. **Why not just use huge buffers everywhere?** In Part 2 you raised `server`'s receive buffer to
   2 MB, while in Part 5 a 200-packet router buffer caused 1 second of latency. Why is a big buffer
   at the *endpoint* (host `tcp_rmem`) helpful, while a big FIFO buffer inside the *network* (router
   egress queue) is harmful?
2. **RACK vs real loss detection speed:** RACK-TLP waits `RACK.reo_wnd` before declaring an older
   packet lost so it does not trigger spurious retransmissions under jitter. What is the cost of
   making `RACK.reo_wnd` too large when a packet really *is* dropped?
3. **Mathis and modern WAN design:** On a 100 Mbit/s intercontinental link with 150 ms RTT, what
   packet loss rate `p` is already enough for Reno's Mathis ceiling to fall below 100 Mbit/s? Why do
   long-haul operators care about 0.01% optical bit errors that nobody would notice on a LAN?
4. **Why ECN alone does not fix Part 5:** You enabled `tcp_ecn=1` on `client` in Task 4, yet if you
   re-run the 2 Mbit/s test on `r1:eth2`'s `netem` FIFO queue, RTT still climbs. What must change on
   the router for `tcp_ecn=1` to stop bufferbloat?

## Reference

- [RFC 9293 §3.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.1): TCP header format and 16-bit receive window (Concepts, Part 2)
- [RFC 7323 §2](https://www.rfc-editor.org/rfc/rfc7323.html#section-2): TCP Window Scale option and long fat networks (Concepts, Part 2)
- [RFC 5681 §3.1–3.2](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.1): Slow start, congestion avoidance, and classic 3-DupACK fast retransmit (Parts 2, 3, 4)
- [RFC 8985](https://www.rfc-editor.org/rfc/rfc8985.html): the RACK-TLP loss detection algorithm and its dynamic reordering window; §6.2 the reordering window, §7.2 the tail loss probe timeout (Part 3)
- [RFC 2883](https://www.rfc-editor.org/rfc/rfc2883.html): Duplicate SACK (D-SACK) reports of data received twice (Part 3)
- [RFC 9438](https://www.rfc-editor.org/rfc/rfc9438.html): CUBIC congestion control; §4.3 the Reno-friendly region, α = 3(1 − β)/(1 + β) (Part 4)
- [RFC 6298](https://www.rfc-editor.org/rfc/rfc6298.html): computing TCP's retransmission timer from SRTT and RTTVAR (Part 3)
- [RFC 3168](https://www.rfc-editor.org/rfc/rfc3168.html): Explicit Congestion Notification (ECN) in IP and TCP (Part 5)
- Mathis, Semke, Mahdavi and Ott, ["The Macroscopic Behavior of the TCP Congestion Avoidance Algorithm"](https://dl.acm.org/doi/10.1145/263932.264023), ACM SIGCOMM CCR 27(3), 1997: the loss ceiling and its derivation (Concepts, Part 4)
- Jim Gettys and Kathleen Nichols, ["Bufferbloat: Dark Buffers in the Internet"](https://queue.acm.org/detail.cfm?id=2071893), ACM Queue, 2011, also in Communications of the ACM 55(1), 2012 (Part 5)
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_rmem`, `tcp_window_scaling`, `tcp_recovery`, `tcp_congestion_control`, `tcp_ecn`, and `tcp_adv_win_scale` (obsolete since Linux 6.6) (Parts 2–5)
- [iperf3(1), `-w`](https://software.es.net/iperf/invoking.html): the value is sent to the server too, and on both sides sets the send and receive socket buffers (Part 2)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): the Linux network emulator's `delay`, jitter, `reorder`, `loss`, `rate` and `limit` (Concepts, Parts 1–5)
- [Linux `tcp.h` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h?h=v6.8): `__tcp_win_from_space()` and the measured `scaling_ratio`
- [Linux `tcp_input.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_input.c?h=v6.8): `tcp_rcv_space_adjust()`, receive autotuning, off when `SO_RCVBUF` is set
- [Linux `tcp_output.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_output.c?h=v6.8): `tcp_select_initial_window()` chooses the shift from the larger of `tcp_rmem[2]` and `rmem_max`
- [Linux `tcp_recovery.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_recovery.c?h=v6.8): `tcp_rack_reo_wnd()` and `tcp_rack_update_reo_wnd()` (steps, reset after 16 recoveries)
- Padhye, Firoiu, Towsley and Kurose, ["Modeling TCP Throughput: A Simple Model and its Empirical Validation"](https://dl.acm.org/doi/10.1145/285237.285291), SIGCOMM 1998
- [Linux `sch_netem.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/sched/sch_netem.c?h=v6.8): jitter is uniform when no distribution table is given (`tabledist()`), and with `rate` set each packet is scheduled after the previous one
- M. Mathis, J. Semke, J. Mahdavi (Pittsburgh Supercomputing Center) and T. Ott (Bellcore), [full text of the 1997 paper](https://cseweb.ucsd.edu/classes/wi01/cse222/papers/mathis-tcpmodel-ccr97.pdf): its assumptions, its purpose and the credit to Floyd (Concepts)
