# Window scaling: past 64 KB

## Introduction

**The problem.** In `tcp-flow-control-receive-window` you saw how the receiver's advertised window (`rwnd`) caps how
many unacknowledged bytes the sender may have in flight (`tcp-primer` has the overview). On a long
path, the 16-bit size of that header field becomes a hard speed limit of its own.

**Where it came from.** The fix had to fit a header that already existed. The Window Scale option
was standardized in May 1992 ([Request for Comments (RFC) 1323](https://www.rfc-editor.org/rfc/rfc1323.html)), and RFC 7323
replaced that document in 2014 ([RFC 7323](https://www.rfc-editor.org/rfc/rfc7323.html)). *Why ask in
the handshake?*, under *Window scaling (RFC 7323 §2)*, explains why it was decided once, at the start.

**Where this lab fits.** This is the second of three labs in the flow-control series. It follows
`tcp-flow-control-receive-window`, where the receiver's window set the pace, and comes before
`tcp-flow-control-bdp`, which sizes the window to fill the path.

## Before you start

- `tcp-flow-control-receive-window`: the receive window, the congestion window, and what it means for a
  sender to be receive-window limited.
- The Transmission Control Protocol (TCP) basics lesson: the handshake and its options, and slow start (a new connection begins with a
  small congestion window and grows it as acknowledgments return).

## Scenario

The link between the office and the data center is 20 Mbit/s, but the nightly backup to `server`
crawls along at about 5 Mbit/s. Nothing is lost and nothing is busy. In this lab you find the
ceiling, and the 1990s fix for it that `server`'s old image has switched off.

## Concepts for this lab

### The 64 KB ceiling: throughput ≤ window ÷ RTT

**The idea.** The sender can put at most one `rwnd` of data on the wire. Then it must wait one
**round-trip time (RTT)** for acknowledgments (ACKs) to come back. So its best possible rate is:

**max throughput = rwnd ÷ RTT**

In the base Transmission Control Protocol (TCP) header, the Window field is 16 bits wide. Its
largest value is `2¹⁶ − 1 = 65,535 bytes`, just under 64 kilobytes (KB).

| Path | Round trip | Best rate with 65,535 bytes |
|---|---|---|
| Local Area Network (LAN) | 1 ms | `65,535 / 0.001 s ≈ 524 Mbit/s` |
| this lab's Wide Area Network (WAN) | 100 ms | `65,535 / 0.1 s ≈ 655 KB/s ≈ 5.2 Mbit/s` |

The WAN ceiling holds even on a 10 Gbit/s fiber link.

```show
title: One window per round trip
text: Simulated. Step through a sender limited to 64 KB on the 100 ms WAN.
simplifies: The window is sent as one block; in reality it is about 45 segments spread over a few milliseconds.
tables:
  "client: this round trip":
    columns: [item, value]
    rows:
      - [window (no scaling), "65,535 B"]
      - [RTT, "100 ms"]
      - [best rate, "-"]
simulate:
  - caption: server's window says 65,535 bytes, the most a 16-bit field can say. At 20 Mbit/s client puts all of it on the wire in about 26 ms.
    send:
      - {path: [client, r1, r2, server], label: "64 KB (one window)", color: "#e8590c"}
    ports: {client:eth1: {text: window used up, tone: warn}}
  - caption: Now client must wait. The ACKs that reopen the window arrive a full round trip, 100 ms, after the first byte left; for about 74 ms the 20 Mbit/s link sits idle.
    send:
      - {path: [server, r2, r1, client], label: "ACKs, window reopens", color: "#c2255c"}
    ports: {client:eth1: null}
  - caption: So client moves one window per round trip, 65,535 bytes every 0.1 s, about 5.2 Mbit/s, whatever the link speed. On a 1 ms LAN the same window would allow about 524 Mbit/s.
    tables: {"client: this round trip": {set: [[best rate, "65,535 ÷ 0.1 s ≈ 5.2 Mbit/s"]]}}
```

### Window scaling (RFC 7323 §2)

**The idea.** Keep the 16-bit field, but agree a multiplier for it. Request for Comments (RFC)
7323 §2 lifts the 64 KB limit without changing the 20-byte base TCP header. It adds a 3-byte
**Window Scale** option (Kind 3) to the handshake:

- Each side announces a **shift count** `n` from **0 to 14** (`wscale n`) in its synchronize (`SYN`)
  or `SYN-ACK` segment. It means "multiply every 16-bit window value I advertise by `2ⁿ`."
- At the maximum shift `n = 14` (`2¹⁴ = 16,384`), the 16-bit field represents up to
  `65,535 × 16,384 ≈ 1.07 gigabytes (GB)`.
- Each direction can pick its own shift count based on its own maximum receive buffer (`tcp_rmem`).
- **Both sides must send the option** (RFC 7323 §2.2). Say the client offers `wscale 7` but the
  server leaves it out of its `SYN-ACK`. Then scaling is off in **both** directions (multiplier 1).
- The window fields of the `SYN` and `SYN-ACK` themselves are **never** scaled (RFC 7323 §2.2).
  Scaling starts on the third packet (`ACK`) and applies to every segment after it.

```show
title: One side leaves the option out
text: Step through the handshake this lab captures below, with server's scaling switched off.
simplifies: Two of the handshake's three packets, and five fields of each; the routers are left out.
scene:
  type: ladder
  parties: [client, server]
  from: "tcp-flow-control-window-scaling, tcpdump on client (README capture)"
simulate:
  - caption: client's SYN offers wscale 7, as every Linux host here does.
    send:
      - from: client
        to: server
        label: "open (SYN) win 64240, wscale 7"
        pdu: {proto: TCP SYN, Ports: 55106 > 5201, Flags: S, Window: "64240", Options: "mss 1460, sackOK, TS, nop, wscale 7"}
        tag: [Window, Options]
    mark: {client: {text: offers scale 7, tone: info}}
  - caption: server has tcp_window_scaling=0, so its SYN-ACK stops after the timestamps. There is no wscale option at all.
    send:
      - from: server
        to: client
        label: "reply (SYN-ACK) win 31856, no wscale"
        pdu: {proto: TCP SYN-ACK, Ports: 5201 > 55106, Flags: S., Window: "31856", Options: "mss 1460, sackOK, TS"}
        new: [Options]
        tag: [Window, Options]
    mark: {server: {text: no window scale, tone: warn}}
  - caption: Scaling needs both sides' option, so it is off in both directions, even client's. Every window on this connection is read as plain bytes, at most 65,535.
    mark: {client: {text: "×1: max 64 KB", tone: bad}, server: {text: "×1: max 64 KB", tone: bad}}
```

In Linux's `ss -ti`, `wscale:a,b` prints the **peer's** shift `a` first (`snd_wscale`, used to scale
`snd_wnd`) and the **local host's** shift `b` second (`rcv_wscale`).

**Why ask in the handshake?** Part of the answer is caution. When the option was standardized in
1992, there was concern that a buggy TCP might crash on meeting an unknown option in the middle of a
connection. A SYN was the safer place to try something new ([RFC 7323
§1.3](https://www.rfc-editor.org/rfc/rfc7323.html#section-1.3)). The factor is a power of two so
that hosts can apply it with a simple bit shift ([RFC 7323
§2.2](https://www.rfc-editor.org/rfc/rfc7323.html#section-2.2)). The cost of deciding once is that
neither side can change its mind later.

<details class="deeper"><summary>Going deeper: why 14 is the limit, and what scaling costs in precision</summary>

**Why 14.** Sequence numbers are compared with modulo-2³² arithmetic. That only works when the two
numbers being compared are less than 2³¹ apart. The sender's unacknowledged data and the receiver's
window together must stay inside that half of the number space. So RFC 7323 §2.3 caps the window at
2³⁰ bytes, and 65,535 × 2¹⁴ is just under it. A receiver that sees a shift above 14 must use 14, and
should log the error. Linux's constant is `TCP_MAX_WSCALE = 14`.

**Precision.** A scaled window can only be expressed in multiples of 2ⁿ bytes. With `wscale 7`,
the receiver can say 64,256 bytes or 64,384 bytes, but nothing in between. By default Linux rounds
its free space *up* to the next multiple, so that a little free space is never rounded away to a
zero window. The extra is at most one step. With shift 14 the steps are 16 KB. RFC 7323 §2.4
explains that this coarseness can force a receiver to choose: offer slightly more than it has, or
shrink the window. So it requires both ends to cope with a window that shrinks.

**How Linux picks its shift.** `tcp_select_initial_window()` takes the largest receive buffer the
socket could ever grow to. That is the largest of the third value of `net.ipv4.tcp_rmem`,
`net.core.rmem_max` and any `SO_RCVBUF` the application set. It chooses the smallest shift whose
maximum window covers that buffer.

- With a maximum of 6 megabytes (MB), as on this lab's client, that is 7: the `wscale 7` in its SYN.
- `server`'s 128 KB cap gives 2.

The shift can't change later. So an application that wants a huge window must set its buffer
*before* `connect()` or `listen()`.

</details>

```figure
type: header
title: TCP Window Scale option
note: "Layout from RFC 7323 §2.2."
fields:
  - {name: Kind, bits: 8, value: 3, about: "Window Scale option kind (3)"}
  - {name: Length, bits: 8, value: 3, about: "Option length in bytes (always 3)"}
  - {name: Shift Count, bits: 8, highlight: true, about: "Shift n (0–14): actual rwnd = wire window × 2^n"}
```

## A ceiling made of round trips

Think of a removal van that can only leave once you've phoned to say the last load arrived. A longer
road means fewer loads a day, however wide the road is.

**Predict:** run the backup with `iperf3`, offering 18 Mbit/s. Will `iperf3`'s sender and receiver
lines land above or below the 5.2 Mbit/s ceiling, and will it count any retransmissions? What
should `ss` say limits it?

```bash on:client
iperf3 -c 192.168.2.10 -t 6 -b 18M
```

```text
[  5]   0.00-6.00   sec  4.00 MBytes  5.59 Mbits/sec    0             sender
[  5]   0.00-6.10   sec  3.50 MBytes  4.81 Mbits/sec                  receiver
```

Zero retransmissions (`0`), and a flat ceiling near `65,535 / 0.1 s ≈ 5.2 Mbit/s`. That's a sample
run; the sender line read 5.4–5.8 Mbit/s in ours.

- **The sender line reads a little above the ceiling.** It counts what `iperf3` handed to its
  socket, and some of that was still queued unsent when the timer stopped. `ss` shows that as
  `notsent`.
- **The receiver line**, what really arrived, read 4.81 Mbit/s in every run. That is a little below
  the ceiling, because the first round trips are still in slow start.

Run `ss -tni dst 192.168.2.10:5201` on `client` while a backup is running, and `ss` says the same
thing in its own words. One run:

```text
cubic rto:304 rtt:103.57/1.756 ... cwnd:92 ... rwnd_limited:3278ms(91.1%) ... snd_wnd:65535
```

- There is no `wscale:` at all.
- `snd_wnd` sits at exactly 65,535, the 16-bit maximum.
- `rwnd_limited`: for 91% of the time the sender had data ready, but was waiting for the receiver's
  window to open.
- `cwnd:92` is 92 segments of 1,448 bytes, about 133,000 bytes. The congestion window would allow
  twice what the receiver does.

```show
title: Five and a half megabits, and the reason
text: Step through the backup's result and what ss says about it.
simplifies: iperf3's two summary lines and five of ss's fields; the per-second lines are left out.
scene: {type: terminal, host: client, prompt: "#", from: "tcp-flow-control-window-scaling, iperf3 and ss on client (README output)"}
simulate:
  - caption: The backup offered 18 Mbit/s and got about 5.6. Nothing was resent, so nothing was lost.
    run:
      cmd: iperf3 -c 192.168.2.10 -t 6 -b 18M
      out: |
        [  5]   0.00-6.00   sec  4.00 MBytes  5.59 Mbits/sec    0             sender
        [  5]   0.00-6.10   sec  3.50 MBytes  4.81 Mbits/sec                  receiver
      hl: {"5.59 Mbits/sec": warn, "    0 ": ok}
  - caption: "The ceiling is one window per round trip: 65,535 bytes every 0.1 s is about 5.2 Mbit/s, however fast the link."
    run:
      cmd: ss -tni dst 192.168.2.10:5201
      out: "cubic rto:304 rtt:103.57/1.756 ... cwnd:92 ... rwnd_limited:3278ms(91.1%) ... snd_wnd:65535"
      hl: {"snd_wnd:65535": bad, "rtt:103.57": info}
  - caption: For 91% of the time client had data ready, it waited for server's window. Its own congestion window, 92 segments, would allow twice as much.
    run: {hl: {"rwnd_limited:3278ms(91.1%)": warn, "cwnd:92": ok}}
```

```quiz
question: "The backup ran at about 5.6 Mbit/s with zero retransmissions on a 20 Mbit/s link. What limits it?"
choices:
  - text: "Packet loss on the WAN"
    why: "There were no retransmissions, so nothing was lost."
  - text: "The 65,535-byte window, delivered once per 100 ms round trip"
    correct: true
    why: "Throughput can't exceed window ÷ RTT: 65,535 B ÷ 0.1 s ≈ 5.2 Mbit/s, however fast the link."
  - text: "r1's queue, which is too small for 20 Mbit/s"
    why: "A too-small queue would drop packets and cause retransmissions; there were none."
```

```quiz
question: "Same 65,535-byte window, but the round trip is 10 ms instead of 100 ms. What is the new ceiling?"
choices:
  - text: "About 52 Mbit/s"
    correct: true
    why: "Ten times shorter round trip, ten times as many windows per second: 65,535 ÷ 0.01 s ≈ 52 Mbit/s."
  - text: "The same 5.2 Mbit/s: the window is the limit"
    why: "The window is only half the formula; the RTT decides how often it can be used."
  - text: "About 0.5 Mbit/s"
    why: "A shorter round trip speeds things up, not down."
```

## Window scaling: both sides must offer it

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C->>S: SYN wscale 7
  S->>C: SYN-ACK wscale n
  Note over C,S: both offered: windows are multiplied
  C->>S: data
  S->>C: ACK win 2430 × 2ⁿ
```

`server` has `net.ipv4.tcp_window_scaling=0`, so it leaves `wscale` out of its `SYN-ACK`. Capture a
handshake to confirm:

```bash on:client
timeout 4 tcpdump -n -i eth1 -c 2 'tcp port 5201' & sleep 0.5
iperf3 -c 192.168.2.10 -t 2 -b 1M >/dev/null; sleep 1
```

```text
192.168.1.10.55106 > 192.168.2.10.5201: Flags [S], ... win 64240, options [mss 1460,sackOK,TS val ... ecr 0,nop,wscale 7]
192.168.2.10.5201 > 192.168.1.10.55106: Flags [S.], ... win 31856, options [mss 1460,sackOK,TS val ... ecr ...]
```

`client`'s `SYN` carries `wscale 7`, while `server`'s `SYN-ACK` stops after the timestamps, with
no `wscale`. That single missing option turns scaling off for the whole connection.

Both windows in the handshake, 64,240 and 31,856, fit in 16 bits. A `SYN` window is never scaled,
so it can't offer more than 65,535, whatever the option says.

```show
title: Agreeing a scale in the handshake
text: "Simulated with this lab's values after Task 1. Live: start a new backup while the card runs."
live:
  link: r1:eth2
  filter: tcp port 5201
  match: SYN
tables:
  "window scaling":
    columns: [side, offers, uses]
    rows:
      - [client, "-", "-"]
      - [server, "-", "-"]
simulate:
  - caption: client's SYN offers a shift count, wscale 7, meaning "multiply my window field by 128".
    send:
      - {path: [client, r1, r2, server], label: "SYN wscale 7", color: "#1c7ed6"}
    tables: {"window scaling": {set: [[client, wscale 7, "-"]]}}
  - caption: Once Task 1 has turned scaling on, server answers with a shift count of its own, wscale 2, sized for its 128 KB buffer. Only because both SYNs carry the option is scaling on, for both directions, each with its own shift.
    send:
      - {path: [server, r2, r1, client], label: "SYN-ACK wscale 2", color: "#c2255c"}
    tables: {"window scaling": {set: [[client, wscale 7, "x128"], [server, wscale 2, "x4"]]}}
  - caption: From now on server's 16-bit window field is multiplied by 4. An ACK captured in this lab said win 7955, which client reads as 31,820 bytes.
    send:
      - {path: [server, r2, r1, client], label: "ACK win 7955 (x4)", color: "#c2255c"}
```

**Task 1.** Turn window scaling on for `server`, then run the backup again and look at the data
connection while it runs:

```bash on:server
sysctl -w net.ipv4.tcp_window_scaling=1
```

```vendors
ios-xe:
  cmd: |
    # a window above 65535 turns window scaling on for the router's own TCP
    ip tcp window-size 131072
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iap-tcp_for_xe.html
```

```bash on:client
iperf3 -c 192.168.2.10 -t 6 -b 18M | tail -4
iperf3 -c 192.168.2.10 -t 5 -b 18M >/dev/null & sleep 4
ss -tni dst 192.168.2.10:5201; wait
```

### What happened

```text
[  5]   0.00-6.00   sec  4.62 MBytes  6.46 Mbits/sec    0             sender
cubic wscale:2,7 ... cwnd:110 ... rwnd_limited:2173ms(83.9%) ... snd_wnd:77672
```

Those are one run's numbers; across our runs the sender line read 6.46–6.99 Mbit/s, `snd_wnd`
77,420–77,672, `cwnd` 108–110 and `rwnd_limited` 84–91%. The handshake now looks like this:

```text
192.168.2.10.5201 > 192.168.1.10.36962: Flags [S.], ... win 31856, options [mss 1460,sackOK,TS val ... ecr ...,nop,wscale 2]
```

Its options, in wire order: the Maximum Segment Size (MSS), Selective Acknowledgment (SACK)
permitted, timestamps, one No-Operation (NOP) byte of padding, and the Window Scale option:

```figure
type: header
title: The options of server's SYN-ACK after Task 1, 20 bytes as captured
fields:
  - {name: MSS, bits: 32, value: 1460, about: "Maximum Segment Size: kind 2, length 4"}
  - {name: SACK permitted, bits: 16, short: "SACK ok", about: "Kind 4, length 2"}
  - {name: Timestamps, bits: 80, value: "TS val, ecr", about: "Kind 8, length 10"}
  - {name: NOP, bits: 8, about: "Kind 1, one byte of padding so the next option is aligned"}
  - {name: Window Scale, bits: 24, value: "kind 3, len 3, shift 2", highlight: true, about: "The option Task 1 turned on: multiply server's windows by 2² = 4"}
```

Before Task 1 the same `SYN-ACK` stopped after the timestamps: 16 bytes of options, no Window
Scale. Reading every metric from `ss -tni` on `client`:

- `wscale:2,7`: scaling is now on. `server` (first number) scales by `2² = 4`, and `client`
  (second number) scales by `2⁷ = 128`.
- `snd_wnd:77672`: `server`'s advertised receive window climbed past the 65,535-byte ceiling to
  77,672 bytes. That raised the sender line from about 5.6 Mbit/s to about 6.5 Mbit/s
  (`77,672 / 0.1 s ≈ 6.2 Mbit/s`).
- `cwnd:110`: `client`'s congestion window (~159 KB) is already twice as large as `snd_wnd`. So the
  network is not the bottleneck.
- `rwnd_limited:2173ms(83.9%)`: for 84% of the transfer (84–89% in our runs), `client` was still waiting on `server`'s
  receive window.

```show
title: Each direction scales by its own shift
text: Simulated, after Task 1. Step through the handshake and the window client now reads.
tables:
  "client: ss -tni":
    columns: [field, value]
    rows:
      - [wscale, "-"]
      - [snd_wnd, "-"]
simulate:
  - caption: client offers wscale 7; server, with scaling now on, answers wscale 2, the shift its 128 KB buffer cap needs.
    send:
      - {path: [client, r1, r2, server], label: "SYN wscale 7", color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: "SYN-ACK wscale 2", color: "#1c7ed6", at: 2.1}
    tables: {"client: ss -tni": {set: [[wscale, "2,7 (peer, local)"]]}}
  - caption: server's window field now counts in units of 4 bytes. A field of 19,418 means 77,672 bytes, past the old 65,535 ceiling.
    send:
      - {path: [server, r2, r1, client], label: "ACK win 19418 (×4)", color: "#c2255c"}
    tables: {"client: ss -tni": {set: [[snd_wnd, "77,672"]]}}
  - caption: client sends a bigger window per round trip, about 6.5 Mbit/s, but is still rwnd-limited 84–89% of the time. Its cwnd is twice as big; server's buffer is the next ceiling.
    send:
      - {path: [client, r1, r2, server], label: "~76 KB per RTT", color: "#e8590c"}
    ports: {client:eth1: {text: still rwnd-limited, tone: warn}}
```

```show
title: Each direction scales by its own shift, in ss
text: Step through the SYN-ACK and the ss line from Task 1, the two places the shift shows.
simplifies: One line of the capture and four of ss's fields.
scene: {type: terminal, host: client, prompt: "#", from: "tcp-flow-control-window-scaling Task 1, tcpdump and ss (README output)"}
simulate:
  - caption: After Task 1, server's SYN-ACK ends with a Window Scale option, shift 2.
    run:
      cmd: "timeout 4 tcpdump -n -i eth1 -c 2 'tcp port 5201'"
      out: |
        192.168.2.10.5201 > 192.168.1.10.36962: Flags [S.], ... win 31856,
            options [mss 1460,sackOK,TS val ... ecr ...,nop,wscale 2]
      hl: {"wscale 2": ok}
  - caption: ss prints the peer's shift first and its own second. server scales by 2² = 4, client by 2⁷ = 128.
    run:
      cmd: ss -tni dst 192.168.2.10:5201
      out: "cubic wscale:2,7 ... cwnd:110 ... rwnd_limited:2173ms(83.9%) ... snd_wnd:77672"
      hl: {"wscale:2,7": ok}
  - caption: server's window has passed the old 65,535 ceiling, to 77,672 bytes. client is still waiting on it 84% of the time.
    run: {hl: {"snd_wnd:77672": ok, "rwnd_limited:2173ms(83.9%)": warn}}
```

Why did `server` pick a shift of only `2`? Linux chooses `wscale` from the socket's maximum receive
buffer (`tcp_rmem`), and `server`'s old image caps that buffer at 128 KB. Window scaling removed the
16-bit header ceiling. The next lab removes the buffer ceiling.

```quiz
question: "client's SYN offered `wscale 7`, but server's SYN-ACK had no `wscale`. What multiplier does client's own receive window use?"
choices:
  - text: "×128, because client offered it"
    why: "Scaling needs both SYNs to carry the option; one side alone can't turn it on even for its own direction."
  - text: "×1: scaling is off in both directions"
    correct: true
    why: "RFC 7323 makes scaling all or nothing for the connection, so every window is plain bytes, at most 65,535."
  - text: "×64, a compromise between the two"
    why: "There is no negotiation of a common value; each side picks its own shift, and only if both send the option."
```

```quiz
question: "`ss` shows `wscale:2,7`. Which number scales the windows server advertises?"
choices:
  - text: "2: the first number is the peer's shift"
    correct: true
    why: "ss prints the peer's shift first and the local one second; server picked 2 because its buffer is capped at 128 KB."
  - text: "7: the larger shift applies to both sides"
    why: "Each direction keeps its own shift; client's 7 scales the windows client advertises."
  - text: "Both: they're added together to 9"
    why: "The shifts are never combined. Each side multiplies only its own window field."
```

## Summary

- A sender can move at most one receive window per round trip, so its best rate is the window divided by
  the round-trip time.
- The window field has 16 bits, at most 65,535 bytes. On a 100 ms path that is about 5.2 Mbit/s, whatever
  the link speed.
- Window scaling keeps the field and agrees a multiplier for it. Each side announces its own shift, from 0
  to 14, in its SYN or SYN-ACK.
- Scaling is on only if both sides send the option. If one leaves it out, it is off in both directions.
- The windows in the SYN and SYN-ACK are never scaled, and the shift can't change later.
- You found the ceiling with no loss at all, saw that the server's SYN-ACK lacked the option, and turned
  scaling on. The window rose past 65,535 bytes to 77,672.
- The next limit then showed: the server's receive buffer, capped at 128 KB.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Throughput ceiling | The receive window divided by the round-trip time, the best rate a sender can reach | The 64 KB ceiling: throughput ≤ window ÷ RTT |
| Window field | The 16-bit header field that carries the receive window | The 64 KB ceiling: throughput ≤ window ÷ RTT |
| Window scale option | A 3-byte handshake option that carries a side's shift count | Window scaling (RFC 7323 §2) |
| Shift count | The number n, from 0 to 14; every window that side advertises is multiplied by 2 to the power n | Window scaling (RFC 7323 §2) |
| Receive-window limited | A sender that has data ready but waits for the receiver's window to open | A ceiling made of round trips |
| Middlebox | A device on the path, such as a firewall, that may strip the option without any error | Security lens |

## Verify

```console
labctl check tcp-flow-control-window-scaling
```

## Security lens

- A middlebox that strips `wscale` from SYNs quietly caps every long-distance connection through it
  at 64 KB per round trip. Nobody gets an error.
- Notice it: `ss -ti` without `wscale:`, or a SYN that has it on one side of the firewall and not on
  the other (capture both sides).
- Stop it: fix or replace the box; it's a defect, never a security feature.

<details class="deeper"><summary>Going deeper: real failures caused by window scaling</summary>

- **Routers, firewalls and Windows Vista.** Vista's receive-window autotuning brought a large `wscale`
  to its TCP connections. Microsoft's documentation says older routers, firewalls and operating systems that
  do not comply with RFC 1323 (the original window scaling standard) can then cause slow transfers or
  lost connectivity, and gives netsh interface tcp set global autotuninglevel=disabled as the workaround
  (Microsoft Learn, KB 947239).
- **Firewalls that join mid-stream.** A stateful firewall checks that each segment falls within the
  window, so it must know the shift. If it didn't see the handshake, after a failover or with
  asymmetric routing, it doesn't know the shift. Linux `conntrack` can pick up a connection
  mid-stream (nf_conntrack_tcp_loose, on by default) and then, per a comment in its source,
  assumes liberal window checking to cope with window scaling.

  A firewall that checks strictly can
  drop "out-of-window" segments on a healthy connection. Linux's
  `net.netfilter.nf_conntrack_tcp_be_liberal = 1` makes the check liberal for all connections. It is off by
  default and, per the kernel documentation, then marks only out-of-window reset (RST) segments invalid. The
  real fix is state synchronization between firewall pairs and symmetric routing.

</details>

## Further consideration

1. A user in Sydney downloads from a server in London, 280 ms away, over a 1 Gbit/s path. Without
   window scaling, what's the best rate they can get? With a multiplier of 2⁷?

   <details class="deeper"><summary>Answer</summary>

   Without scaling: 65,535 bytes × 8 ÷ 0.28 s ≈ 1.9 Mbit/s. With 2⁷ the largest window is
   65,535 × 128 ≈ 8.4 MB, so 8.4 MB × 8 ÷ 0.28 s ≈ 240 Mbit/s, if the receive buffer really is that
   big. Neither comes near 1 Gbit/s, which needs a window of about 35 MB (1 Gbit/s × 0.28 s ÷ 8).

   </details>

2. Why is the multiplier agreed once in the handshake, and never changed during the connection?

   <details class="deeper"><summary>Answer</summary>

   Every window field the peer has already sent, and every one still in flight, would be read with
   the wrong multiplier if it changed. There is also no way to send a new shift after the
   handshake: RFC 7323 §2.2 says a Window Scale option in a segment without SYN must be ignored.

   </details>

## Reference

- [RFC 7323 §2](https://www.rfc-editor.org/rfc/rfc7323.html#section-2): the window scale option; §2.2 both sides must send it, it is ignored outside `SYN` segments, and `SYN` windows are never scaled
- [RFC 7323 §2.3–2.4](https://www.rfc-editor.org/rfc/rfc7323.html#section-2.3): the 2³⁰ limit, a shift above 14 is logged (SHOULD) and treated as 14, and rounding a scaled window
- [RFC 9293 §3.8.6](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.8.6): managing the window
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_window_scaling`; `tcp_rmem`, which sets the shift Linux offers
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `wscale` (send scale factor first, then receive) in `-i`
- [Linux include/uapi/linux/tcp.h v6.8](https://github.com/torvalds/linux/blob/v6.8/include/uapi/linux/tcp.h): tcpi_rwnd_limited and tcpi_snd_wnd, the tcp_info fields behind `rwnd_limited` and `snd_wnd`
- [Linux nf_conntrack_proto_tcp.c v6.8](https://github.com/torvalds/linux/blob/v6.8/net/netfilter/nf_conntrack_proto_tcp.c): mid-stream pickup and the liberal window check
- [Linux nf_conntrack sysctl](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_tcp_be_liberal`
- [Linux `tcp_output.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_output.c?h=v6.8): `tcp_select_initial_window()` picks the shift from the largest of the socket buffer, `tcp_rmem[2]` and `rmem_max`; `__tcp_select_window()` rounds the free space up to the scale step
- [Linux `tcp.h` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h?h=v6.8): `TCP_MAX_WSCALE` is 14
- [Microsoft Learn (archived blog): Windows Vista won't connect to the network](https://learn.microsoft.com/en-us/archive/blogs/steve_lamb/windows-vista-wont-connect-to-the-network-how-to-fix-the-problem-by-making-vista-less-aggressive-on-the-network): old routers that don't quite follow the standards; `autotuninglevel=disabled` workaround
- [Microsoft KB 947239](https://learn.microsoft.com/troubleshoot/windows-server/networking/receive-window-auto-tuning-for-http): older routers and firewalls that do not comply with RFC 1323 can cause slow transfers or lost connectivity with Receive Window Auto-Tuning; the netsh workaround
- [RFC 7323 §1.3](https://www.rfc-editor.org/rfc/rfc7323.html#section-1.3): the 1992 concern about options on segments other than a SYN; §2.2 the power-of-two factor
- V. Jacobson, R. Braden and D. Borman, ["TCP Extensions for High Performance" (RFC 1323)](https://www.rfc-editor.org/rfc/rfc1323.html), May 1992: the first window scaling standard; [RFC 7323](https://www.rfc-editor.org/rfc/rfc7323.html), September 2014, obsoletes it (Introduction)
