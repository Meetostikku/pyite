# The bandwidth-delay product and buffer autotuning

## Introduction

**The problem.** In `tcp-flow-control-window-scaling` you lifted the 16-bit header cap. Yet throughput stalled at
6.5 Mbit/s, because `server`'s receive buffer itself was capped at 128 kilobytes (KB). (`tcp-primer`
has the overview.) Sizing a Transmission Control Protocol (TCP) receive buffer starts with one
calculation.

**Where it came from.** For years the answer was hand tuning. **An early self-tuning TCP.** Jeffrey Semke, Matt Mathis and Jamshid Mahdavi of the Pittsburgh
Supercomputing Center made the case for automatic tuning in 1998, when they built an early self-tuning
TCP. With buffers that adjusted themselves, they reported, a server could support at least twice as many
connections at once as with hand-tuned ones ([Semke, Mathis and Mahdavi,
1998](https://conferences2.sigcomm.org/sigcomm/1998/tp/abs_26.html)).

**Where this lab fits.** This is the last of three labs in the flow-control series, after
`tcp-flow-control-receive-window` and `tcp-flow-control-window-scaling`. The reading
`tcp-reading-congestion` comes next, and turns from the receiver to the routers in between.

## Before you start

- `tcp-flow-control-window-scaling`: the receive window and its scale factor, and why throughput can't
  exceed the window divided by the round-trip time.

## Scenario

Window scaling is on, yet the backup only reaches about 6.5 Mbit/s on a 20 Mbit/s link. `server`'s
receive window can't grow big enough. In this lab you work out how big it needs to be, and let it
grow that far.

## Concepts for this lab

### Bandwidth-Delay Product (BDP)

**The idea.** To keep a link 100% busy, the sender must keep sending until the first
acknowledgment (ACK) comes back. That takes one round-trip time (RTT). The bytes sent in that time
are the **Bandwidth-Delay Product (BDP)**. A path where it is large is called a "long, fat network"
(Request for Comments (RFC) 7323 §1.1):

**BDP = bandwidth × RTT**

For our 20 Mbit/s, 100 ms path: `20,000,000 bits/s × 0.1 s = 2,000,000 bits = 250,000 bytes`
(**250 KB**). With any receive window smaller than 250 KB, the sender must pause every round trip
and wait for ACKs. Meanwhile the link sits idle.

```show
title: Filling the pipe takes one BDP
text: Simulated. Step through a full round trip on the 20 Mbit/s, 100 ms WAN.
simplifies: Data is drawn as a few blocks; really it is a steady stream of about 170 segments per round trip.
tables:
  "client: in flight":
    columns: [time, sent, ACKed]
    rows:
      - [0 ms, "0", "0"]
simulate:
  - caption: client starts sending at 20 Mbit/s, 2.5 MB per second, or 250 bytes every 0.1 ms.
    send:
      - {path: [client, r1, r2, server], label: first bytes, color: "#e8590c"}
  - caption: After 50 ms the first bytes reach server, and 125,000 bytes are on their way. Nothing has been acknowledged yet.
    send:
      - {path: [client, r1, r2], label: "125 KB on the wire", color: "#e8590c"}
      - {path: [server, r2], label: first ACK, color: "#c2255c", at: 0.6}
    tables: {"client: in flight": {set: [[50 ms, "125,000", "0"]]}}
  - caption: At 100 ms, one RTT, the first ACK reaches client. By then client has sent 250,000 bytes, the bandwidth-delay product. A window that big lets client keep sending until ACKs start freeing room.
    send:
      - {path: [server, r2, r1, client], label: first ACK, color: "#c2255c"}
    tables: {"client: in flight": {set: [[100 ms, "250,000", "first ACK"]]}}
  - caption: From now on every ACK frees as much as client sends, and the link never idles. Any window smaller than 250 KB runs out before the ACKs come back.
    ports: {client:eth1: {text: "window ≥ BDP", tone: ok}}
```

### Why the socket buffer must be larger than the BDP

**The problem.** Linux counts a socket's receive buffer in kernel memory, not payload. Every
arriving segment is stored in an `sk_buff` packet structure. Its memory size ("truesize") is well
above its payload. So Linux advertises only part of the buffer as `rwnd`.

**How big a part.**

- Older kernels reserved a fixed fraction, set by `net.ipv4.tcp_adv_win_scale` (default 1:
  advertise half).
- Since Linux 6.6 that sysctl is obsolete, and this lab's virtual machine (VM) runs kernel 6.8. The
  kernel measures the payload-to-truesize ratio of the segments it actually receives, and advertises
  that share: about 59% on this lab's traffic.

So a 128 KB socket buffer advertises only ~64–78 KB of real receive window. That is why `snd_wnd`
topped out at 77,672 bytes (59% of 131,072) in the last lab.

**Rule of thumb.** Size the maximum receive buffer to at least **2× BDP**: here ≥ 500 KB, or 1
megabyte (MB) for headroom. Linux's own autotuning aims at about twice the data the application read
in the last round trip, to cope with packet loss, and more while the sender is still growing its window
(the comments in tcp_rcv_space_adjust()).

```show
title: Half the buffer is advertised
text: Simulated. Step through why a 128 KB buffer offers only about 64–78 KB of window.
tables:
  "server: one receive socket":
    columns: [part, bytes]
    rows:
      - [socket buffer (tcp_rmem max), "131,072"]
      - [kept for sk_buff overhead, "-"]
      - [advertised as rwnd, "-"]
simulate:
  - caption: Every arriving segment is stored in an sk_buff, a kernel structure with its own overhead. Linux keeps roughly 40–50% of the buffer for that.
    tables: {"server: one receive socket": {set: [[kept for sk_buff overhead, "~40–50%"]]}}
  - caption: So server offers only about half to 60% of 128 KB as its window. The last lab saw 77,672 bytes.
    send:
      - {path: [server, r2, r1, client], label: "ACK win ≈ 77 KB", color: "#c2255c"}
    tables: {"server: one receive socket": {set: [[advertised as rwnd, "~64–78 KB"]]}}
  - caption: To advertise a full 250 KB BDP, the buffer must be at least about twice that, 500 KB; 1 MB leaves headroom.
    ports: {server:eth1: {text: "need ≥ 2 × BDP", tone: warn}}
```

### Receive buffer autotuning (`net.ipv4.tcp_rmem`)

**The problem.** Giving every idle connection 1–6 MB up front would waste gigabytes of memory on a
busy server.

**The idea.** Start small, and grow only the connections that need it. Linux calls this **dynamic
receive buffer autotuning** (`net.ipv4.tcp_moderate_rcvbuf = 1`, on by default):

1. Each connection starts at a modest size.
2. It measures how many bytes arrive each RTT.
3. It grows its receive buffer as needed, up to the maximum set in `net.ipv4.tcp_rmem`.

**Why not leave it to the administrator?** Because one setting can't fit every connection. A single host
can have connections whose bandwidths differ by up to six orders of magnitude. So TCP should tune
itself, within the sender's memory limits, to get high throughput on all of them at once ([Semke, Mathis
and Mahdavi, 1998](https://conferences2.sigcomm.org/sigcomm/1998/tp/abs_26.html)).

`tcp_rmem` holds three values in bytes: `min`, `default` and `max`. The documented default is 131072
for the middle value, and the default maximum depends on the machine's Random Access Memory (RAM), between 131072 and 32 MB
(client here has `4096 131072 6291456`).

Linux picks the `wscale` shift count from `max` at handshake time. So raising
`tcp_rmem`'s third value raises both the advertised `wscale` shift and the largest `rwnd`.

<details class="deeper"><summary>Going deeper: how autotuning decides, and what <code>SO_RCVBUF</code> does</summary>

Linux's receive autotuning follows **Dynamic Right-Sizing** (Fisk and Feng, 2001); a comment in
tcp_input.c credits it.
Once per RTT, `tcp_rcv_space_adjust()` looks at how many bytes the *application* copied out of the
socket in the last round trip. If that is more than last time, the sender is clearly ramping up. So
the kernel sets the buffer to about twice that amount plus a growth allowance (scaled up for `sk_buff`
overhead), capped at `tcp_rmem`'s maximum.

It measures what the application reads, not what arrived. So a slow reader never earns a big
buffer: the window only grows when the data is actually being consumed.

The receiver's RTT comes from timestamps when they're on, or from how long one window takes to
arrive. Growth is visible in `ss -tmi` as `rb` (the buffer) and `rcv_space` (bytes read last RTT).

Setting `SO_RCVBUF` changes the rules for that socket. Linux **doubles** the value given (to allow
for overhead), caps it at `net.core.rmem_max` (not `tcp_rmem`), and **switches autotuning off** for
the socket. The send side has its own versions: `net.ipv4.tcp_wmem` and send-buffer autotuning,
`SO_SNDBUF` capped by `net.core.wmem_max`.

</details>

```mermaid
flowchart TD
  R["tcp_rmem [min, default, max]<br/>sets socket buffer ceiling"] --> O["kernel keeps ~40–50%<br/>for sk_buff overhead"]
  O --> W["Advertised receive window (rwnd)<br/>autotunes upward each RTT"]
  W --> C{"rwnd >= BDP<br/>(250 KB on this link)?"}
  C -- yes --> F["Pipe stays full<br/>(line rate)"]
  C -- no --> L["Sender pauses for ACKs<br/>(rwnd_limited)"]
```

```show
title: Autotuning grows the window each round trip
text: Simulated. Step through a receive buffer growing on a long transfer.
simplifies: Growth is shown as doubling per round trip; Linux sizes it from what arrived in the last RTT.
tables:
  "server: receive buffer":
    columns: [round trip, buffer, window offered]
    rows:
      - ["1", "128 KB", "~64 KB"]
simulate:
  - caption: The connection starts at tcp_rmem's default. Each round trip, server measures how much arrived, and the window filled.
    send:
      - {path: [client, r1, r2, server], label: "~64 KB", color: "#e8590c"}
  - caption: The window filled, so server grows the buffer and offers more.
    send:
      - {path: [server, r2, r1, client], label: "ACK win bigger", color: "#c2255c"}
      - {path: [client, r1, r2, server], label: "~128 KB", color: "#e8590c", at: 2.1}
    tables: {"server: receive buffer": {set: [["2", "256 KB", "~128 KB"]]}}
  - caption: It grows again, until the window covers the BDP or the buffer reaches tcp_rmem's maximum. An idle connection never grows, so memory goes only where it is needed.
    send:
      - {path: [server, r2, r1, client], label: "ACK win ≥ 250 KB", color: "#c2255c"}
    ports: {server:eth1: {text: stops at tcp_rmem max, tone: info}}
    tables: {"server: receive buffer": {set: [["3+", "up to max", "≥ BDP if max allows"]]}}
```

## How much must be in flight

Think of a pipe: the BDP (250 KB here) is how much water it holds. A sender that stops pouring
before the pipe is full leaves the far end waiting. Check `server`'s current `tcp_rmem` ceiling:

```bash on:server
sysctl net.ipv4.tcp_rmem
```

```text
net.ipv4.tcp_rmem = 4096	65536	131072
```

The three numbers are the minimum (4 KB), initial default (64 KB), and **maximum** (128 KB). client
here has a 6 MB maximum (`6291456`); `server`'s old image caps it at 128 KB, less than
half the BDP.

Run the backup once before changing anything, and read `client`'s side of it with
`ss -tni dst 192.168.2.10:5201` while it runs. One run gave:

```text
[  5]   0.00-8.00   sec  5.88 MBytes  6.16 Mbits/sec    0             sender
cubic wscale:2,7 ... rwnd_limited:3220ms(90.5%) ... minrtt:101.28 snd_wnd:77540
```

No retransmissions, the sender held back by the receive window 90% of the time, and a window of
77,540 bytes. The arithmetic agrees with the measurement: 77,540 bytes × 8 ÷ 0.101 s ≈ 6.1 Mbit/s.

That's a sample run; ours read 6.16–6.55 Mbit/s and 90.5–91.5%. The sender line can sit a little
above the arithmetic. It counts what `iperf3` handed to its socket, and some of that was still
unsent when the timer stopped.

`minrtt` also confirms the round trip the BDP was computed from: 101 ms, the two 50 ms `netem`
delays plus a little.

```mermaid
flowchart TD
  A["connection starts<br/>64 KB buffer"] --> B{"data filled the<br/>window last RTT?"}
  B -->|yes| C["grow the buffer"]
  C --> D{"at tcp_rmem max?"}
  D -->|no| B
  D -->|yes| E["window stops growing:<br/>rwnd_limited"]
```

```show
title: A window smaller than the pipe
text: Simulated. The sender may have one window of data unacknowledged; then it waits.
simulate:
  - caption: client sends a full window, as fast as the link allows.
    send:
      - {path: [client, r1, r2, server], label: "one window of data", color: "#e8590c"}
    ports: {client:eth1: {text: "window used up", tone: warn}}
  - caption: The window is used up before the first ACK can come back, so client waits, and the link sits idle.
    ports: {r1:eth2: {text: idle, tone: muted}}
  - caption: The ACKs arrive a round trip after the first byte left, and client may send the next window.
    send:
      - {path: [server, r2, r1, client], label: "ACKs", color: "#c2255c"}
    ports: {client:eth1: {text: "may send again", tone: ok}, r1:eth2: null}
  - caption: With a window as big as the bandwidth-delay product, the next ACK arrives just as the last byte leaves, and the link never idles.
    send:
      - {path: [client, r1, r2, server], label: "data, no gap", color: "#2b8a3e"}
```

**Predict:** you'll raise the maximum to 1 MB, four times the BDP. What will the backup reach now, and
what will `rwnd_limited` say?

**Task 1.** Let `server`'s receive buffers grow to 1 MB, then run the backup:

```bash on:server
sysctl -w net.ipv4.tcp_rmem="4096 131072 1048576"
```

```bash on:client
iperf3 -c 192.168.2.10 -t 8 -b 18M | tail -4
iperf3 -c 192.168.2.10 -t 5 -b 18M >/dev/null & sleep 4
ss -tni dst 192.168.2.10:5201; wait
```

```vendors
ios-xe:
  cmd: |
    ! a bigger receive window for the router's own long-distance sessions
    ip tcp window-size 1048576
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iap-tcp_for_xe.html
```

While it runs, the **server's receive sockets (ss -tmi)** test in **Tests** shows the buffer
(`skmem:(r…,rb…)`) on `server`'s side growing dynamically.

### What happened

```text
[  5]   0.00-8.00   sec  17.2 MBytes  18.1 Mbits/sec    0             sender
cubic wscale:5,7 ... cwnd:453 ... rwnd_limited:425ms(11.9%) ... snd_wnd:625952
```

Reading every number in that output:

- `18.1 Mbits/sec`, `0` retransmissions: the backup now runs at the full 18 Mbit/s offered rate.
- `wscale:5,7`: because `tcp_rmem` max rose from 128 KB to 1 MB, `server` automatically chose a
  larger shift (`2⁵ = 32` instead of `2² = 4`) in the handshake.
- `snd_wnd:625952`: autotuning grew `server`'s advertised receive window to 626 KB, more than
  double the 250 KB BDP.
- `rwnd_limited:425ms(11.9%)`: dropped from about 90% to 12%. It happened only in the first second,
  while autotuning was still growing the receive buffer from its starting size. Runs differ: ours
  gave 90.5–91.5% before and 8.0–13.0% after.

**Where `wscale:5` comes from.** Linux picks its shift once, in `tcp_select_initial_window()`
(`net/ipv4/tcp_output.c`), from the largest the buffer could ever become: the bigger of
`tcp_rmem`'s maximum and `net.core.rmem_max` (212,992 on this lab's virtual machine). The shift is
`log2` of that, rounded down, minus 15, so that the biggest window still fits in the 16-bit field:

| | Largest buffer | log2, rounded down | Shift |
|---|---|---|---|
| Before Task 1 | max(131,072, 212,992) = 212,992 | 17 | 2 |
| After Task 1 | max(1,048,576, 212,992) = 1,048,576 | 20 | 5 |
| `client` (6 MB maximum) | 6,291,456 | 22 | 7 |

That is why the shift changed only for new connections. It travels only in the handshake's
synchronize (SYN) segments, and can't change for the life of a connection. The capture of the
SYN-ACK after Task 1 shows it:

```text
192.168.2.10.5201 > 192.168.1.10.57888: Flags [S.], ... win 65160, options [mss 1460,sackOK,TS val 1711616968 ecr 2131842905,nop,wscale 5], length 0
```

```figure
type: header
title: "Window Scale option in server's SYN-ACK after Task 1"
note: "Layout from RFC 7323 §2.2."
width: 8
fields:
  - {name: Kind, bits: 8, value: 3}
  - {name: Length, bits: 8, value: 3, about: "Bytes, including Kind and Length"}
  - {name: Shift count, bits: 8, value: 5, highlight: true, about: "Multiply every later window from server by 2^5 = 32"}
```

The `win 65160` in that same SYN-ACK is *not* scaled: RFC 7323 §2.2 forbids scaling the window in a
segment with SYN set. Scaling starts with the next segment.

**Watching autotuning grow the buffer.** Sampling `ss -tmi` on `server` every half second during
the upload shows the data socket's buffer (`rb`) and advertised window (`rcv_wnd`) grow:

| Sample | `rb` (buffer) | `rcv_space` (bytes read last RTT) | `rcv_wnd` |
|---|---|---|---|
| ~1.0 s | 588,739 | 53,576 | 321,536 |
| ~1.5 s | 1,048,576 (the cap) | 428,608 | 625,248 |
| ~2.0 s onwards | 1,048,576 | ~624,000 | ~626,000 |

Within about a second and a half (about one second in another of our runs), the buffer hit
`tcp_rmem`'s maximum and stayed there. The window settled at 59.7% of the buffer
(625,952 ÷ 1,048,576). That is the same share as before Task 1 (77,584 ÷ 131,072 = 59.2%). The
advertised share depends on the traffic, not on the cap.

```show
title: Task 1, with a 1 MB ceiling
text: Simulated, from the output above. Step through the handshake and the window growing past the BDP.
tables:
  "client: ss -tni":
    columns: [field, value]
    rows:
      - [wscale, "-"]
      - [snd_wnd, "-"]
      - [rwnd_limited, "-"]
simulate:
  - caption: server's tcp_rmem max is now 1 MB, so it picks a bigger shift in the handshake, wscale 5 (×32) instead of 2.
    send:
      - {path: [client, r1, r2, server], label: "SYN wscale 7", color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: "SYN-ACK wscale 5", color: "#1c7ed6", at: 2.1}
    tables: {"client: ss -tni": {set: [[wscale, "5,7"]]}}
  - caption: For the first second autotuning ramps server's buffer up from 128 KB, and client is still sometimes rwnd-limited.
    send:
      - {path: [server, r2, r1, client], label: "ACK win growing", color: "#c2255c"}
  - caption: The window passes 626 KB, over twice the 250 KB BDP. client sends 18 Mbit/s with no gaps, and rwnd_limited ends at only about 8–13%.
    send:
      - {path: [client, r1, r2, server], label: "18 Mbit/s, no gaps", color: "#2b8a3e"}
    tables: {"client: ss -tni": {set: [[snd_wnd, "625,952"], [rwnd_limited, "425 ms (11.9%)"]]}}
```

```show
title: Task 1 in client's own output
text: Step through the three lines of Task 1's output that show the ceiling lifted.
simplifies: One summary line of iperf3, the SYN-ACK's options, and five of ss's fields.
scene: {type: terminal, host: client, prompt: "#", from: "tcp-flow-control-bdp Task 1, iperf3, tcpdump and ss on client (README output)"}
simulate:
  - caption: The backup now gets the full 18 Mbit/s it offered, still with no resends.
    run:
      cmd: iperf3 -c 192.168.2.10 -t 8 -b 18M | tail -4
      out: "[  5]   0.00-8.00   sec  17.2 MBytes  18.1 Mbits/sec    0             sender"
      hl: {"18.1 Mbits/sec": ok}
  - caption: server's SYN-ACK now asks for shift 5, because its largest buffer is now 1 MB. Its own window field, 65160, isn't scaled.
    run:
      cmd: "tcpdump -n -i eth1 -c 2 'tcp port 5201'"
      out: |
        192.168.2.10.5201 > 192.168.1.10.57888: Flags [S.], ... win 65160,
            options [mss 1460,sackOK,TS val 1711616968 ecr 2131842905,nop,wscale 5], length 0
      hl: {"wscale 5": ok}
  - caption: "ss agrees: wscale 5,7, and server's window has grown to 626 KB, more than twice the 250 KB BDP."
    run:
      cmd: ss -tni dst 192.168.2.10:5201
      out: "cubic wscale:5,7 ... cwnd:453 ... rwnd_limited:425ms(11.9%) ... snd_wnd:625952"
      hl: {"wscale:5,7": info, "snd_wnd:625952": ok}
  - caption: client waited on server's window for only 12% of the time, in the first second while autotuning grew the buffer. With room to spare, cwnd grew to 453 segments.
    run: {hl: {"rwnd_limited:425ms(11.9%)": ok, "cwnd:453": info}}
```

Put all three flow-control labs together:

| Ceiling | Size here | What lifted it |
|---|---|---|
| the 16-bit Window field | 64 KB | window scaling |
| the socket buffer | 128 KB | `tcp_rmem` |

The BDP tells you how big both must be. Whenever a long-distance link is slow with zero packet loss,
compute the BDP first.

```quiz
question: "What is the bandwidth-delay product of a 20 Mbit/s path with a 100 ms round trip?"
choices:
  - text: "250 KB"
    correct: true
    why: "20,000,000 bits/s × 0.1 s = 2,000,000 bits = 250,000 bytes: what must be in flight to keep the link busy for one round trip."
  - text: "2 MB"
    why: "That's 2,000,000 bits, not bytes; divide by 8."
  - text: "125 KB"
    why: "That uses the one-way delay, 50 ms. The sender waits a full round trip for the ACK."
```

```quiz
question: "Why is `server`'s maximum receive buffer set to 1 MB, not exactly the 250 KB BDP?"
choices:
  - text: "Linux advertises only about half the buffer as window; the rest pays for kernel overhead"
    correct: true
    why: "Linux advertises only about half to 60% of the buffer, so a 250 KB buffer would offer roughly 125–150 KB of window, well short of the BDP. Size the buffer at least 2 × BDP."
  - text: "The window must be exactly four times the BDP"
    why: "The window needs to reach the BDP; the extra is overhead and headroom, not a rule of four."
  - text: "Bigger buffers make the WAN faster"
    why: "Past the BDP a bigger window adds nothing; the link speed is the limit."
```

```quiz
question: "A long-distance transfer is slow with zero retransmissions and `rwnd_limited` near 80%. What do you check first?"
choices:
  - text: "The path's BDP against the receiver's window and tcp_rmem maximum"
    correct: true
    why: "No loss and a receive-window limit means the receiver's window is smaller than the pipe; compare it with bandwidth × RTT."
  - text: "The congestion control algorithm"
    why: "Congestion control limits cwnd; here the receive window is the limit, so changing it won't help."
  - text: "The routers' queue sizes"
    why: "Queue problems show up as loss or growing RTT, not as a receive-window limit."
```

## Summary

- To keep a link busy, a sender needs one round trip's worth of data in flight. That amount is the
  bandwidth-delay product, bandwidth times round-trip time: 250 KB on this 20 Mbit/s, 100 ms path.
- With a smaller window, the sender pauses in every round trip and the link sits idle.
- Linux counts the receive buffer in kernel memory and advertises only part of it as window, about 59%
  here. Size the maximum buffer to at least twice the bandwidth-delay product.
- Autotuning starts each connection small and grows the buffer from what the application reads in each
  round trip, up to the configured maximum.
- You raised the server's maximum from 128 KB to 1 MB. The backup went from about 6 Mbit/s to the full
  18 Mbit/s it offered, and the window grew past 600 KB.
- The scale shift is chosen once, in the handshake, from the largest buffer possible. So a new maximum
  changes the shift only for new connections.
- When a long-distance link is slow and nothing is lost, work out the bandwidth-delay product first.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Bandwidth-delay product (BDP) | Bandwidth times round-trip time: the bytes sent before the first ACK can return | Bandwidth-Delay Product (BDP) |
| Long, fat network | A path whose bandwidth-delay product is large | Bandwidth-Delay Product (BDP) |
| Truesize | The kernel memory a stored segment takes up, well above its payload | Why the socket buffer must be larger than the BDP |
| Advertised share | The part of the receive buffer that Linux offers as window, about 59% in this lab | Why the socket buffer must be larger than the BDP |
| Autotuning | Growing a connection's receive buffer as needed while data flows | Receive buffer autotuning |
| tcp_rmem | Three values in bytes: the minimum, default and maximum size of a receive buffer | Receive buffer autotuning |
| Receive-window limited | A sender that has data ready but waits for the receiver's window to open | How much must be in flight |

## Verify

```console
labctl check tcp-flow-control-bdp
```

## Security lens

- Big buffers are memory. An attacker who opens thousands of connections and makes each one fill its
  buffer (by sending and never letting the application catch up) can exhaust a server's memory.
- Notice it: `cat /proc/net/sockstat` shows TCP memory in pages (`mem`), and `nstat -az
  TcpExtTCPMemoryPressures` counts the times Linux had to squeeze buffers.
- Stop it: `net.ipv4.tcp_mem` caps the total for all sockets; autotuning keeps idle connections
  small, which is why it's better than one large fixed buffer.

## Further consideration

1. A data center link is 100 Gbit/s with a 100 µs round trip. What's its BDP, and would the default
   6 MB maximum be enough?
2. A program sets its own buffer with `setsockopt(SO_RCVBUF)`. Linux then turns autotuning off for
   that socket. When would that help, and when would it hurt?

## Reference

- [RFC 7323 §1.1](https://www.rfc-editor.org/rfc/rfc7323.html#section-1.1): long, fat networks and the bandwidth-delay product
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_rmem` (default 131072; the maximum depends on RAM, up to 32 MB), `tcp_moderate_rcvbuf`, `tcp_mem`; `tcp_adv_win_scale`, obsolete since Linux 6.6
- [Linux net/ipv4/proc.c v6.8](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/proc.c): the sockstat mem field and the TCPMemoryPressures counter
- [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html): receive buffer autotuning and `SO_RCVBUF`
- [socket(7)](https://man7.org/linux/man-pages/man7/socket.7.html): `SO_RCVBUF` doubling and `rmem_max`
- Fisk and Feng, "Dynamic Right-Sizing in TCP", Los Alamos National Laboratory, 2001: the algorithm behind receive autotuning
- [Linux `tcp_input.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_input.c?h=v6.8): `tcp_rcv_space_adjust()` (autotuning from bytes copied per RTT, capped at `tcp_rmem[2]`, skipped when `SO_RCVBUF` is set) and `tcp_measure_rcv_mss()` (updates `scaling_ratio`)
- [Linux `tcp_output.c` v6.8](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/tcp_output.c): `tcp_select_initial_window()`, shift = ilog2(max(tcp_rmem[2], rmem_max)) − 15, clamped to 0–14
- [RFC 7323 §2.2](https://www.rfc-editor.org/rfc/rfc7323.html#section-2.2): Window Scale option layout; the window in a SYN segment is never scaled
- Live output from this lab (kernel 6.8): `iperf3` and `ss -tni` on `client` before and after Task 1, `ss -tmi` on `server` every 0.5 s, the SYN-ACK capture on `server:eth1`, `net.core.rmem_max` on the virtual machine
- [Linux `tcp.h` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h?h=v6.8): `__tcp_win_from_space()`, the share of the buffer advertised as window
- J. Semke, M. Mathis and J. Mahdavi (Pittsburgh Supercomputing Center), ["Automatic TCP Buffer Tuning"](https://conferences2.sigcomm.org/sigcomm/1998/tp/abs_26.html), SIGCOMM 1998, abstract: six orders of magnitude, and at least twice as many connections as with hand tuning (Introduction)
