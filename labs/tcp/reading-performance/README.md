# When TCP is slow

## Introduction

**The problem.** "The network is slow" is a common complaint, and an imprecise one. A
Transmission Control Protocol (TCP) transfer is always limited by *something*; the job is to find
which thing. The application, the receiver, the sender's congestion control, loss on the path, packet
size and the boxes in between can each set the ceiling, and from the outside they all look like the
same slow transfer.

**Where it came from.** The approach this lesson teaches, asking the sender's own TCP what holds it
back, has a history. The idea that the sender already knows what is holding it back was turned into a
standard by the Web100 project, run by the Pittsburgh Supercomputing Center and two other United
States research centers. Its 2007 document is by Matt Mathis, John Heffner and Rajiv Raghunarayan
([RFC 4898](https://www.rfc-editor.org/rfc/rfc4898.html)). Linux today reports
the same kind of timers, busy, receive-window-limited and send-buffer-limited, in its socket
statistics.

**Where this lesson fits.** This lesson gives you the list of suspects and the math that sets each ceiling. It
shows you how to read the kernel's socket statistics and packet captures. And it ends with a
repeatable method to narrow any complaint down. It comes after the segment and latency labs
(`tcp-segments-latency-keepalives` is the last) and before `tcp-network-conditions`, which changes
delay, jitter and loss on a live path. The troubleshooting lab that follows, `tcp-troubleshooting`, is where you put it to work.

## Before you start

This lesson puts the rest of the module to work. It assumes:

- The TCP primer and the flow-control labs: the handshake and its options, the receive window, and
  window scaling.
- The lesson on congestion, queues and delay: the congestion window, the bandwidth-delay product and
  queueing delay.
- The reliability and segment labs: duplicate acknowledgments, the retransmission timeout, and how a
  host learns the largest packet a path carries.

## One transfer, one bottleneck

At any moment, a transfer runs as fast as its tightest limit allows, like water through the
narrowest section of a pipe. Widening any other section changes nothing. So "make it faster" always
starts with "find the narrowest part".

The six suspects, roughly in the order data encounters them:

1. **The application** does not hand bytes to TCP fast enough, or waits for replies between tiny
   writes.
2. **The receive window (`rwnd`)**: the receiver offers too little room, either because its receive
   buffer is capped, its application is not reading, or window scaling was not negotiated.
3. **The congestion window (`cwnd`)**: the sender is holding back because it sees loss or congestion
   marks.
4. **Packet loss** on the path, which keeps `cwnd` small and forces retransmissions.
5. **Path size (Maximum Transmission Unit (MTU) / Maximum Segment Size (MSS)):** packets bigger than
   one link on the path disappear when Path MTU Discovery (PMTUD) fails.
6. **Middleboxes**: firewalls, Network Address Translation (NAT) boxes or proxies that strip TCP
   options, clamp windows, or drop Internet Control Message Protocol (ICMP) errors.

Suspects 3 and 4 go together whenever loss is the cause, because loss is what keeps the congestion window small. So the
signatures in "What each limit looks like" treat them as one suspect. The diagram groups them
differently, by where you look: the congestion window on the sender, loss and MTU on the path.

```play
zoom: next
say: >-
  "The network is slow" is a common complaint, and an imprecise one. A TCP
  transfer is always limited by something, and the job is to find which thing. Here are the suspects, roughly in the order data meets them. First, the application: does it hand TCP
  data fast enough, or does it wait for replies between tiny writes? Second, the receive window: is there
  room at the receiver, or does it offer too little? Third, the congestion window: the sender holds back
  when it sees loss or congestion marks. Fourth, the path itself: packet loss, delay, and packets too big
  for one link. Loss and the congestion window are linked, because loss makes the sender shrink that
  window. Fifth, the middleboxes: firewalls, address translation boxes or proxies that strip TCP options, clamp windows, or
  drop ICMP errors.
mark: ["(none)", ~, ~, "application:data ready to send?", "receive window:room at the receiver?",
  "congestion window:how cautious is the sender?", "the path:loss, delay, MTU",
  ["congestion window:how cautious is the sender?", "the path:loss, delay, MTU"], "middleboxes:anything changing packets?"]
```

```mermaid
flowchart LR
  A["application:<br/>data ready to send?"] --> R["receive window:<br/>room at the receiver?"]
  R --> C["congestion window:<br/>how cautious is the sender?"]
  C --> L["the path:<br/>loss, delay, MTU"]
  L --> M["middleboxes:<br/>anything changing packets?"]
```

```play
show: next
say: >-
  At any moment, a transfer runs as fast as its tightest limit allows, like water through the narrowest
  section of a pipe. Here is one download, from a file server to a branch PC, across a wide area network, a
  WAN, with a 100 millisecond round trip. Each limit on the way is shown here as one rate, in megabits per second. The
  application could send at 200, the congestion window allows 40, and the WAN link carries 50. But the
  receive window allows only 5.2. So as the file server sends, the receive window is the narrowest section,
  and the whole transfer runs at 5.2 megabits per second.
card: [0, ~, ~, ~, ~, 1]
mark: ["(none)", ~, ~, [application, "200", congestion window, "40", WAN link, "50"], [receive window, "5.2"],
  [receive window, "5.2", transfer runs at, rwnd-limited]]
```

```show
title: The narrowest section decides
text: Step through a download across a wide area network (WAN) whose limits you raise one at a time.
simplifies: Each limit is reduced to one rate in Mbit/s; really they interact round trip by round trip.
stage:
  nodes:
    client: {at: [40, 130], label: branch PC, kind: host}
    fw: {at: [260, 130], label: branch firewall}
    r1: {at: [480, 130], label: WAN router}
    server: {at: [700, 130], label: file server, kind: host}
  links: [client-fw, {fw-r1: WAN 100 ms}, r1-server]
tables:
  "server's download to client: limits (Mbit/s)":
    columns: [suspect, allows]
    rows:
      - [application, "200"]
      - [receive window, "5.2"]
      - [congestion window, "40"]
      - [WAN link, "50"]
      - [transfer runs at, "5.2"]
simulate:
  - caption: server sends a file to client. Of every limit on the way, the receive window allows the least, 5.2 Mbit/s, so that is the speed.
    send:
      - {path: [server, r1, fw, client], label: "5.2 Mbit/s", color: "#e8590c"}
    ports: {client:fw: {text: rwnd-limited, tone: warn}}
  - caption: Someone upgrades the WAN to 100 Mbit/s. The transfer still runs at 5.2, because the WAN was never the narrowest section.
    tables: {"server's download to client: limits (Mbit/s)": {set: [[WAN link, "100"]]}}
  - caption: Fixing the receive window instead lifts it far above the rest. Now the congestion window, 40 Mbit/s, is the narrowest, and the transfer runs at 40.
    send:
      - {path: [server, r1, fw, client], label: "40 Mbit/s", color: "#2b8a3e"}
    ports: {client:fw: null, server:r1: {text: cwnd-limited, tone: info}}
    tables: {"server's download to client: limits (Mbit/s)": {set: [[receive window, "500"], [transfer runs at, "40"]]}}
```

```play
show: The narrowest section decides
think: 4
wait: 1
say: >-
  Now someone upgrades the WAN from 50 to 100 megabits per second. What happens to the transfer?
card: [2, ~]
mark: [[WAN link, "100"], ~]
```

```play
show: The narrowest section decides
say: >-
  Nothing. It still runs at 5.2, because the WAN was never the narrowest section. Widening any other section
  changes nothing, so making it faster always starts with finding the narrowest part. This time, fix the
  receive window instead, and watch the file server send its data across the WAN to the branch PC again.
  The receive window now allows 500, far above the rest. So the congestion window, at 40, is now the
  narrowest section, and the transfer runs at 40 megabits per second.
card: [{still: 2}, ~, ~, 3, ~, ~]
mark: [[transfer runs at, "5.2"], ~, [receive window, "5.2"], "(none)", [receive window, "500"], [congestion window, "40", transfer runs at, cwnd-limited]]
```

```quiz
question: "A transfer is limited by the receive window. What happens if you double the WAN bandwidth?"
choices:
  - text: "Nothing: the receive window is still the narrowest section"
    correct: true
    why: "A transfer runs as fast as its tightest limit; widening any other section changes nothing."
  - text: "It doubles"
    why: "Only widening the narrowest section raises the speed."
  - text: "It slows down, because the window has to cover a faster link"
    why: "The window ceiling is window ÷ RTT; the link speed doesn't enter it."
```

## Three numbers that set the ceiling

Before touching a capture, three quick calculations tell you whether a measured speed matches a
known TCP ceiling:

- **Link / Bandwidth-Delay Product (BDP) ceiling:** to fill a path of bandwidth `B` and round-trip
  time (RTT), the sender must keep `BDP = B × RTT` bytes in flight. On a 20 Mbit/s, 50 ms path,
  `BDP = 125` kilobytes (KB).
- **Window-limited ceiling:** `max throughput = rwnd / RTT`. If window scaling is stripped or off,
  `rwnd` cannot exceed 65,535 bytes. On a 50 ms path, `65,535 / 0.05 = 1.31` megabytes (MB) per
  second ≈ 10.5 Mbit/s. On a 100 ms path, it drops to `5.2 Mbit/s`. Whenever a slow transfer hits a
  flat, steady ceiling with zero retransmissions, divide the advertised window by the RTT.
- **Loss-limited ceiling (Mathis approximation):** for a loss-based sender like Reno, steady-state
  throughput scales roughly as `(MSS / RTT) × (1.22 / √p)`, where `p` is the packet loss rate ([Mathis et al., 1997](https://cseweb.ucsd.edu/classes/wi01/cse222/papers/mathis-tcpmodel-ccr97.pdf)). Even
  tiny loss devastates long paths:

```play
zoom: next
say: >-
  Before touching a capture, three quick calculations tell you whether a measured speed matches a known TCP
  ceiling. The first is the link ceiling. To fill a path, the sender must keep the bandwidth times the
  round-trip time in flight: the bandwidth-delay product, or BDP. On a 20 megabit per second path with a 50
  millisecond round trip, that's 125 kilobytes. The second is the window ceiling: the most a sender can do is
  the receive window divided by the round-trip time. If window scaling is stripped or off, the window can't
  exceed 65,535 bytes. On a 50 millisecond path, that's 1.31 megabytes per second, about 10.5 megabits per
  second. On a 100 millisecond path, it drops to 5.2 megabits per second. So whenever a slow transfer hits a
  flat, steady ceiling with zero retransmissions, divide the advertised window by the round-trip time. The
  third is the loss ceiling, for a loss-based sender like Reno. Its steady rate scales roughly as the MSS
  over the round-trip time, times 1.22 over the square root of p, the packet loss rate. That's the Mathis
  approximation.
mark: [[link ceiling, window ceiling, "loss ceiling, Mathis approximation"], [link ceiling, "BDP = B × RTT, in bytes", "20 Mbit/s, 50 ms: 125 KB"], ~,
  ~, [window ceiling, "max throughput = rwnd ÷ RTT"],
  [window ceiling, "max throughput = rwnd ÷ RTT", "65,535 B: 1.31 MB/s ≈ 10.5 Mbit/s at 50 ms, 5.2 Mbit/s at 100 ms"], ~, ~, ~,
  ["loss ceiling, Mathis approximation", "(MSS ÷ RTT) × (1.22 ÷ √p), for a loss-based sender like Reno", the table below], ~, ~]
```

| Ceiling | Rule | Worked example |
|---|---|---|
| link ceiling | BDP = B × RTT, in bytes | 20 Mbit/s, 50 ms: 125 KB |
| window ceiling | max throughput = rwnd ÷ RTT | 65,535 B: 1.31 MB/s ≈ 10.5 Mbit/s at 50 ms, 5.2 Mbit/s at 100 ms |
| loss ceiling, Mathis approximation | (MSS ÷ RTT) × (1.22 ÷ √p), for a loss-based sender like Reno | the table below |

```play
zoom: next
say: >-
  Even tiny loss devastates long paths. Here is that formula worked out for a 1,448-byte MSS. At one loss in
  10,000, a 10 millisecond round trip still allows about 141 megabits per second, but 50 milliseconds allows
  only about 28. Now go down the 50 millisecond column: one loss in 1,000 gives about 8.9, one in 100 about
  2.8, and three in 100 about 1.6 megabits per second. So 1 to 3% loss on a 50 millisecond WAN link crushes
  throughput. It also makes the rate bounce wildly, as the congestion window climbs and collapses.
mark: ["(none)", "(none)", ["0.01% (1 in 10,000)", "~141 Mbit/s", "~28 Mbit/s"],
  ["~28 Mbit/s", "~8.9 Mbit/s", "~2.8 Mbit/s", "~1.6 Mbit/s"],
  ["1.0% (1 in 100)", "~2.8 Mbit/s", "3.0% (3 in 100)", "~1.6 Mbit/s"], ~]
```

| Loss rate (`p`) | 10 ms RTT (1,448 B MSS) | 50 ms RTT (1,448 B MSS) | 100 ms RTT (1,448 B MSS) |
|---|---|---|---|
| 0.01% (1 in 10,000) | ~141 Mbit/s | ~28 Mbit/s | ~14 Mbit/s |
| 0.1% (1 in 1,000) | ~45 Mbit/s | ~8.9 Mbit/s | ~4.5 Mbit/s |
| 1.0% (1 in 100) | ~14 Mbit/s | ~2.8 Mbit/s | ~1.4 Mbit/s |
| 3.0% (3 in 100) | ~8.1 Mbit/s | ~1.6 Mbit/s | ~0.8 Mbit/s |

CUBIC was designed to do better than Reno on long, fast paths ([Request for Comments (RFC) 9438
§1](https://www.rfc-editor.org/rfc/rfc9438.html#section-1)), but the takeaway is the same: **1–3%
packet loss on a 50 ms Wide Area Network (WAN) link crushes throughput** and makes the transfer rate
bounce wildly as `cwnd` climbs and collapses.

```play
show: next
say: >-
  Here are two of those ceilings, worked out on the same 100 millisecond WAN. First, window scaling is
  stripped, so the file server may have at most 65,535 bytes unacknowledged, and it sends one window, about
  64 kilobytes, every round trip. 65,535 bytes divided by 0.1 seconds is about 5.2 megabits per second. Now
  the window is fine, but the WAN loses one packet in 100. Every loss cuts the congestion window, and it
  climbs back only slowly. With a 1,448-byte MSS, the loss ceiling comes to about 1.4 megabits per second. So
  the shape of the rate tells the two apart. A flat, steady rate at exactly the window figure, with no
  retransmissions, points at the window. A low, bouncing rate with retransmissions points at loss.
card: [0, 1, ~, 2, ~, ~, 3, ~, ~]
mark: ["(none)", ~, [no window scaling, "65,535 B ÷ 0.1 s", "≈ 5.2 Mbit/s"], "(none)", ~,
  [1% loss, "(MSS ÷ RTT) × 1.22 ÷ √0.01", "≈ 1.4 Mbit/s"], "(none)", [no window scaling, "65,535 B ÷ 0.1 s", "≈ 5.2 Mbit/s"],
  [1% loss, "(MSS ÷ RTT) × 1.22 ÷ √0.01", "≈ 1.4 Mbit/s"]]
```

```show
title: Two ceilings worked out
text: Step through the window-limited and loss-limited ceilings on the same 100 ms WAN.
simplifies: The loss ceiling uses the Mathis approximation for a Reno sender with a 1,448-byte MSS; real stacks differ somewhat.
stage:
  nodes:
    client: {at: [40, 130], label: branch PC, kind: host}
    fw: {at: [260, 130], label: branch firewall}
    r1: {at: [480, 130], label: WAN router}
    server: {at: [700, 130], label: file server, kind: host}
  links: [client-fw, {fw-r1: WAN 100 ms}, r1-server]
tables:
  "ceilings on a 100 ms path":
    columns: [case, formula, ceiling]
    rows: []
simulate:
  - caption: Window scaling is stripped, so server may have at most 65,535 bytes unacknowledged. One window per 100 ms round trip.
    send:
      - {path: [server, r1, fw, client], label: "64 KB per RTT", color: "#e8590c"}
    tables: {"ceilings on a 100 ms path": {set: [[no window scaling, "65,535 B ÷ 0.1 s", "≈ 5.2 Mbit/s"]]}}
  - caption: Now the window is fine but the WAN loses 1 packet in 100. Every loss cuts the congestion window, and it climbs back only slowly.
    send:
      - {path: [server, r1, fw], label: segment, color: "#c92a2a", drop: 1% loss}
    tables: {"ceilings on a 100 ms path": {set: [[1% loss, "(MSS ÷ RTT) × 1.22 ÷ √0.01", "≈ 1.4 Mbit/s"]]}}
  - caption: A flat, steady rate at exactly the window figure with no retransmissions points at the window; a low, bouncing rate with retransmissions points at loss.
```

```quiz
question: "On a 100 ms path, a transfer sits flat at 5.2 Mbit/s with zero retransmissions. What does that number suggest?"
choices:
  - text: "A 65,535-byte window without scaling: 65,535 ÷ 0.1 s ≈ 5.2 Mbit/s"
    correct: true
    why: "A flat ceiling with no loss that matches window ÷ RTT exactly points at the receive window."
  - text: "1% packet loss"
    why: "Loss shows as retransmissions and a bouncing rate; here there are none."
  - text: "A 5 Mbit/s link"
    why: "Possible in principle, but the exact match with 65,535 ÷ RTT is the clue; check the link speed and wscale."
```

### Why the window stops at 65,535 bytes: the "elephants" of 1988

That 65,535-byte window ceiling has a history. TCP's header has a 16-bit field for the receive
window, so the largest window a receiver can offer is 2¹⁶ bytes minus one, about 64 KB. In October
1988, Van Jacobson and Bob Braden wrote up the paths where that was too small: high-capacity packet
satellite channels, and the fiber-optic paths that were coming. They called a path with high
bandwidth and a long round trip a "long, fat pipe", and a network with one an LFN, pronounced
"elephant".

The trouble is the bandwidth-delay product from the top of this Part. One of their examples was a
cross-country path with a 30 ms delay at 45 Mbit/s: 45,000,000 × 0.03 = 1,350,000 bits, about 169
KB, to keep it full. A 64 KB window covers less than half of that.

The sender sends its whole window, then sits idle for the rest of the round trip, waiting for
acknowledgments: `65,535 / 0.03 s` ≈ 17.5 Mbit/s on a 45 Mbit/s path. Their memo said clever
algorithms alone would not fix this: the protocol itself had to change.

```play
zoom: next
say: >-
  That 65,535-byte window ceiling has a history. TCP's header has a 16-bit field for the receive window, so
  the largest window a receiver can offer is about 64 kilobytes. In October 1988, Van Jacobson and Bob
  Braden wrote up the paths where that was too small: high-capacity packet satellite channels, and the
  fiber-optic paths that were coming. They called a path with high bandwidth and a long round trip a long,
  fat pipe, and a network with one an L F N, pronounced elephant. The trouble is the bandwidth-delay
  product. One of their examples was a cross-country path with a 30 millisecond delay, at 45 megabits per
  second. Keeping it full takes about 169 kilobytes in flight, and a 64 kilobyte window covers less than
  half of that. Their memo said clever algorithms alone would not fix this: the protocol itself had to
  change.
mark: [(none), "16-bit window field: at most 65,535 bytes", "long, fat pipe: satellite, fiber", ~, "45 Mbit/s, 30 ms: about 169 KB in flight", ~, "sender sends one window, then idles", "the protocol itself had to change"]
```

```mermaid
flowchart LR
  W["16-bit window field: at most 65,535 bytes"] --> I["sender sends one window, then idles"]
  P["long, fat pipe: satellite, fiber"] --> B["45 Mbit/s, 30 ms: about 169 KB in flight"]
  B --> I
  I --> C["the protocol itself had to change"]
```

```play
show: next
say: >-
  Here is that path: a sender and a receiver, 30 milliseconds apart at 45 megabits per second. Without
  scaling, the sender may have at most 65,535 bytes unacknowledged. It sends one window, then waits for the
  acknowledgments to come back before it can send more. So the transfer is held to about 17.5 megabits per
  second on a 45 megabit link.
card: [{still: 0}, 1, 2, ~]
mark: [[sender, receiver, "30 ms"], [largest window, "65,535 B"], "waiting for ACKs", [window ceiling, "≈ 17.5 Mbit/s"]]
```

```show
title: A long, fat pipe with a 16-bit window
text: Step through a 64 KB window on a 45 Mbit/s path with a 30 ms delay, then with window scaling.
simplifies: The delay is treated as the whole round trip, and slow start and loss are left out; the numbers are the RFC 1072 example worked through the window-ceiling formula above.
stage:
  nodes:
    tx: {at: [60, 130], label: sender, kind: host}
    rx: {at: [660, 130], label: receiver, kind: host}
  links: [{tx-rx: "30 ms"}]
tables:
  "a 45 Mbit/s, 30 ms path":
    columns: [figure, value]
    rows:
      - [path holds, "≈ 169 KB"]
      - [largest window, "65,535 B"]
      - [window ceiling, "?"]
simulate:
  - caption: Without scaling, the sender may have at most 65,535 bytes unacknowledged. It sends one whole window.
    send:
      - {path: [tx, rx], label: "64 KB window", color: "#e8590c"}
  - caption: Then it must wait a full round trip for the acknowledgments, with the link idle, before it may send more. 65,535 B ÷ 0.03 s ≈ 17.5 Mbit/s.
    send:
      - {path: [rx, tx], label: ACKs, color: "#c2255c"}
    ports: {tx:rx: {text: "waiting for ACKs", tone: warn}}
    tables: {"a 45 Mbit/s, 30 ms path": {set: [[window ceiling, "≈ 17.5 Mbit/s"]]}}
  - caption: "The fix: both ends send a Window Scale option in their handshake. The 16-bit field is multiplied by up to 2¹⁴, so a window can reach 1 GiB, and the path can be kept full."
    send:
      - {path: [tx, rx], label: "SYN, wscale", color: "#1c7ed6"}
      - {path: [tx, rx], label: "169 KB in flight", color: "#2b8a3e", at: 0.5}
    ports: {tx:rx: {text: "scaled window", tone: ok}}
    tables: {"a 45 Mbit/s, 30 ms path": {set: [[largest window, "up to 1 GiB"], [window ceiling, "the link, 45 Mbit/s"]]}}
```

The decision was to **keep the 16-bit field, but let the two ends agree in their handshake on a
scale factor that multiplies it: the Window Scale option.** Both ends must send it in their
synchronize (SYN) segments (the client's SYN and the server's SYN-ACK), or scaling stays off in both
directions.

The largest scale factor, 14, allows a window of 1 gibibyte (GiB), 2³⁰ bytes (RFC 7323,
which replaced RFC 1323 in 2014). Timestamps also guard fast transfers against sequence numbers
wrapping around: at 1 Gbit/s, TCP's sequence numbers cover half of the 32-bit space (2³¹ bytes)
in about 17 seconds, the interval RFC 1323 compares with how long old packets can live in the network. And because the
option rides only in the handshake, a middlebox that strips it puts the 1988 ceiling straight back,
which is the receive-window case later in this lesson.

<details class="deeper"><summary>Going deeper: how window scaling became a standard</summary>

RFC 1072 (1988) proposed it together with selective
acknowledgments (SACK) and an option for timing round trips. RFC 1323 (May 1992), by Jacobson,
Braden and Dave Borman, standardized window scaling and a Timestamps option, and left SACK for
later.

</details>

```play
show: A long, fat pipe with a 16-bit window
say: >-
  The decision was to keep the 16-bit field, but let the two ends agree in their handshake on a scale
  factor that multiplies it: the Window Scale option. Both ends must send it in their SYN segments, the SYN
  and the SYN-ACK, or scaling stays off in both directions. RFC 1323, in May 1992, by Jacobson, Braden and Dave Borman,
  standardized window scaling and a Timestamps option. The largest scale factor, 14, allows a window of 1
  gibibyte. And because the option rides only in the handshake, a middlebox that strips it puts the 1988
  ceiling straight back, which is the receive-window case later in this lesson.
card: [3, ~, ~, ~, ~]
mark: ["scaled window", ~, ~, [largest window, "up to 1 GiB"], "scaled window"]
```

## Two kinds of evidence

You diagnose TCP from two complementary views: what the **sender's kernel** believes, and what
**packets** actually crossed the wire.

### 1. The sender's socket view

Linux exposes every live TCP connection's internal state through its socket statistics tool. Read it
on the **sender**, *while the transfer is running* (once the connection closes, the state is gone):

- **Which side is the sender?** For a download, the **server** is the sender and the client is the
  receiver. For an upload, the **client** is the sender. Reading the wrong side is an easy mistake:
  a receiver's socket looks calm while the sender is screaming `rwnd_limited`.

Here is what each key metric in the sender's socket statistics means:

```play
zoom: next
say: >-
  You diagnose TCP from two views that complement each other: what the sender's kernel believes, and what
  packets actually crossed the wire. Linux exposes every live TCP connection's internal state through its
  socket statistics tool. Read it on the sender, while the transfer is running, because once the connection
  closes, the state is gone. Here is what each key field means. Window scale shows the scale factors the two
  ends agreed, and if it's missing, scaling was never negotiated, so the window is capped at 64 kilobytes.
  The round-trip time is shown smoothed, with its jitter, beside the lowest one seen. A round trip far above
  that minimum means queueing delay, called bufferbloat. RTO is the current retransmission timeout, and if it
  rises, or a backoff count appears, timeouts are happening back to back. The congestion window and the
  slow-start threshold are counted in segments, and a tiny congestion window that stays low means repeated
  loss. The send window is the receive window the peer advertises right now, in bytes. If it's smaller than
  the BDP, the receiver is throttling the sender. The retransmission counts show segments being resent now,
  and in total, and a rising total confirms loss on the path. Delivery rate is the measured rate at which
  bytes are being acknowledged: the true achieved rate, even during short stalls. Then three fields say what
  held the sender back. Receive-window limited is the time, and the share of busy time, blocked by the peer's
  receive window, and a high share points straight at the receiver. Send-buffer limited is time blocked by
  the sender's own send buffer, too small for the BDP. App limited means the sender ran out of application
  data to send: the application, the disk, or a request and response wait, not the network. Last, unacked
  counts segments in flight, and not-sent counts bytes queued waiting to leave. A high unacked count with
  zero progress points at a black hole.
mark: ["(none)", ~, ~, ~,
  ["wscale:a,b", "Peer's scale factor 2ᵃ, local scale factor 2ᵇ", "Missing wscale means scaling was not negotiated (64 KB ceiling)"],
  ["rtt:srtt/rttvar, minrtt", "Smoothed RTT, jitter, and lowest RTT seen"],
  ["rtt:srtt/rttvar, minrtt", "Smoothed RTT, jitter, and lowest RTT seen", "rtt far above minrtt means queueing delay (bufferbloat)"],
  [rto, "Current retransmission timeout (ms)", "Rising RTO or backoff:N means consecutive timeouts"],
  [cwnd / ssthresh, "Congestion window and slow-start threshold (segments)", "Tiny cwnd staying low means repeated loss"],
  [snd_wnd, "Receive window the peer currently advertises (bytes)"],
  [snd_wnd, "Receive window the peer currently advertises (bytes)", "Smaller than BDP means the receiver is throttling the sender"],
  ["retrans:cur/tot", "Currently retransmitting / total retransmits on this socket", "Rising tot confirms packet loss on the path"],
  [delivery_rate, "Measured rate at which bytes are being acknowledged", "Shows true achieved rate, even during short stalls"],
  [rwnd_limited, sndbuf_limited, app_limited],
  [rwnd_limited, "Time and % of busy time blocked by peer's receive window", "High % points straight at the receiver (buffer or wscale)"],
  [sndbuf_limited, "Time blocked by the sender's own send buffer", "Sender's send buffer is too small for the BDP"],
  [app_limited, "Sender ran out of application data to send", "Application, disk or request/response wait — not the network"],
  [unacked / notsent, "Segments in flight / bytes queued waiting to leave"],
  [unacked / notsent, "Segments in flight / bytes queued waiting to leave", "High unacked with zero progress points at a black hole"]]
```

| Field | What it tells you | Healthy vs suspect |
|---|---|---|
| `wscale:a,b` | Peer's scale factor `2ᵃ`, local scale factor `2ᵇ` | Missing `wscale` means scaling was not negotiated (64 KB ceiling) |
| `rtt:srtt/rttvar`, `minrtt` | Smoothed RTT, jitter, and lowest RTT seen | `rtt` far above `minrtt` means queueing delay (bufferbloat) |
| `rto` | Current retransmission timeout (ms) | Rising RTO or `backoff:N` means consecutive timeouts |
| `cwnd` / `ssthresh` | Congestion window and slow-start threshold (segments) | Tiny `cwnd` staying low means repeated loss |
| `snd_wnd` | Receive window the peer currently advertises (bytes) | Smaller than BDP means the receiver is throttling the sender |
| `retrans:cur/tot` | Currently retransmitting / total retransmits on this socket | Rising `tot` confirms packet loss on the path |
| `delivery_rate` | Measured rate at which bytes are being acknowledged | Shows true achieved rate, even during short stalls |
| `rwnd_limited` | Time and % of busy time blocked by peer's receive window | High % points straight at the receiver (buffer or `wscale`) |
| `sndbuf_limited` | Time blocked by the sender's own send buffer | Sender's send buffer is too small for the BDP |
| `app_limited` | Sender ran out of application data to send | Application, disk or request/response wait — not the network |
| `unacked` / `notsent` | Segments in flight / bytes queued waiting to leave | High `unacked` with zero progress points at a black hole |

<details class="deeper"><summary>Going deeper: where these numbers come from, and how the "limited" timers work</summary>

Every field above is read from one kernel structure, `struct tcp_info`, which the socket statistics
tool fetches over netlink. Applications can read the same structure themselves with the
`TCP_INFO` socket option, so a program can export per-connection metrics.

The three "limited" figures come from a set of **chrono** timers in the sender. At any moment a
sending socket is in one of four conditions: idle, busy and limited by nothing, limited by the
receive window, or limited by its own send buffer. The kernel accumulates the time spent in each;
`busy` is the total of the last three, and `rwnd_limited` and `sndbuf_limited` are reported as time
and as a share of that busy time.

Time spent idle (the application had nothing to send) is not counted as busy at all, which is why an
application-limited transfer can show low percentages everywhere.

`app_limited` is different. It is a flag from the delivery-rate sampler, the same one the
Bottleneck Bandwidth and Round-trip propagation time (BBR) algorithm uses. It marks rate samples
taken while the application left the pipe partly empty. That way a slow application doesn't make
the sender believe the network got slower.

Other fields worth knowing: `bytes_retrans` (bytes resent, which you can divide by `bytes_sent` for
a loss estimate), `dsack_dups` (resends the receiver reported as unnecessary, a sign of reordering
or spurious timeouts) and `reord_seen` (reordering events detected).

</details>

```show
title: Read the sender, not the receiver
text: Step through a slow download read on both ends, and see which end names the limit.
simplifies: "A throwaway run of tcp-network-conditions: client's receive buffer was capped at 64 KB (tcp_rmem) and it downloaded with iperf3 -R, so server is the sender. Each ss line is cut to a few fields with ...; iperf3's control connection is left out."
scene:
  - {type: terminal, id: rx, host: client (receiver), prompt: "#", from: "tcp-network-conditions, ss -tni and iperf3 on client (throwaway run, Dec 20)"}
  - {type: terminal, id: tx, host: server (sender), prompt: "#", from: "tcp-network-conditions, ss -tni on server (throwaway run, Dec 20)"}
simulate:
  - caption: Four seconds into the download, client, the receiver, looks calm. Nothing waits unread (Recv-Q 0), nothing was resent, and it only receives.
    run:
      rx:
        cmd: ss -tni dst 192.168.2.10:5201
        out: |
          ESTAB 0      0       192.168.1.10:41480 192.168.2.10:5201
             reno wscale:3,2 rto:250 rtt:49.174/18.546 ... rcv_space:40544 ... rcv_wnd:38484
        hl: {"ESTAB 0      0": ok}
  - caption: The same connection on server, the sender. 356,208 bytes wait to be sent, and for 97.5% of the time it had data ready, it was held back by the receive window (rwnd_limited).
    run:
      tx:
        cmd: "ss -tni sport = :5201"
        out: |
          ESTAB 0      356208 [::ffff:192.168.2.10]:5201 [::ffff:192.168.1.10]:41480
             cubic ... cwnd:55 ... rwnd_limited:3915ms(97.5%) ... notsent:317724 ... snd_wnd:38484
        hl: {"rwnd_limited:3915ms(97.5%)": bad, "356208": warn}
  - caption: The window server may use, snd_wnd 38484, is exactly the window client offers, rcv_wnd 38484. The limit is on the receiving end, but only the sender's view says so.
    run:
      tx:
        out: "   cubic ... cwnd:55 ... rwnd_limited:3915ms(97.5%) ... notsent:317724 ... snd_wnd:38484"
        hl: {"snd_wnd:38484": bad}
      rx:
        out: "   reno wscale:3,2 rto:250 rtt:49.174/18.546 ... rcv_space:40544 ... rcv_wnd:38484"
        hl: {"rcv_wnd:38484": bad}
  - caption: The result, 6.74 Mbit/s on a 10 Mbit/s path, with nothing lost.
    run:
      rx:
        cmd: "iperf3 -c 192.168.2.10 -R -t 7 -b 20M | grep -E 'sender|receiver'"
        out: |
          [  5]   0.00-7.05   sec  5.88 MBytes  6.99 Mbits/sec    0             sender
          [  5]   0.00-7.00   sec  5.62 MBytes  6.74 Mbits/sec                  receiver
        hl: {"6.74 Mbits/sec": warn}
```

```play
zoom: next
say: >-
  Which side is the sender? For a download, the server is the sender and the client is the receiver. For an
  upload, the client is the sender. Reading the wrong side is an easy mistake: a receiver's
  socket looks calm while the sender is badly held back. Here is a slow download, read on both ends, four
  seconds in. The client's receive buffer was capped at 64 kilobytes, so the server is the sender. The
  client, the receiver, looks calm: nothing waits
  unread, and nothing waits to be sent. The server, the sender, has 356,208 bytes waiting to be sent. And for
  97.5% of the time it had data ready, it was held back by the receive window. The window the server may use,
  38,484 bytes, is exactly the window the client offers. The limit is on the receiving end, but only the
  sender's view says so. The result is 6.74 megabits per second on a 10 megabit per second path, with nothing
  lost.
mark: ["(none)", ["server, the sender", "client, the receiver"], "(none)", ~, "(none)",
  ["4 s into the download, client's receive buffer capped at 64 KB", "server, the sender"], ["waiting (Recv-Q / Send-Q)", "0 / 0"], ["waiting (Recv-Q / Send-Q)", "0 / 356,208 bytes"],
  [held back by the receive window (rwnd_limited), "—", "3915 ms (97.5%)"],
  [window, "offers rcv_wnd:38484", "may use snd_wnd:38484"], [held back by the receive window (rwnd_limited), "3915 ms (97.5%)"],
  ["result (iperf3)", "6.74 Mbit/s received on a 10 Mbit/s path", "0 resent"]]
```

| 4 s into the download, client's receive buffer capped at 64 KB | client, the receiver | server, the sender |
|---|---|---|
| waiting (Recv-Q / Send-Q) | 0 / 0 | 0 / 356,208 bytes |
| held back by the receive window (`rwnd_limited`) | — | 3915 ms (97.5%) |
| window | offers `rcv_wnd:38484` | may use `snd_wnd:38484` |
| result (iperf3) | 6.74 Mbit/s received on a 10 Mbit/s path | 0 resent |

**Why ask TCP itself?** TCP has the ideal vantage point: it can tell whether the bottleneck is the
sender, the receiver or the network ([RFC 4898
§1](https://www.rfc-editor.org/rfc/rfc4898.html#section-1)). That standard defines a timer for each
of those three states, which is the question this section teaches you to ask.

### 2. The packet capture

A packet capture shows what actually left an interface or arrived at it. Read it in three passes:

1. **The handshake (synchronize (`SYN`) and `SYN-ACK`).** Check every option: `mss`, `wscale`,
   `sackOK`, `TS`. Compare the `SYN` leaving the sender with the `SYN` arriving at the receiver: if
   an option vanished or changed in transit, a middlebox modified it.
2. **Steady-state flow.** Look at Wireshark's TCP analysis flags: duplicate acknowledgments
   (`TCP Dup ACK`) and `TCP Fast Retransmission` point to loss; `TCP Retransmission` with doubling
   time gaps (0.25 s, 0.5 s, 1 s, 2 s) points to timeouts or a black hole; `TCP ZeroWindow` and
   `TCP Window Full` point to flow control; `TCP Out-Of-Order` past a lossy hop is how a
   retransmission looks downstream of the drop.
3. **Timing gaps.** A regular 40 ms or 200 ms pause between two small writes followed by an
   acknowledgment (ACK) points to Nagle's algorithm colliding with delayed ACK, not network
   latency.

```play
zoom: next
say: >-
  The second view is a packet capture: what actually left an interface, or arrived at it. Read it in three
  passes. First, the handshake. Check every option, the MSS, window scale, selective acknowledgment and
  timestamps, and compare the handshake leaving the sender with the one arriving at the receiver. If an
  option vanished or changed in transit, a middlebox modified it. Second, the steady flow, where Wireshark's
  TCP flags do the work. Duplicate acknowledgments and fast retransmissions point to loss.
  Retransmissions with doubling time gaps point to timeouts or a black hole. Zero windows and full windows
  point to flow control. And out-of-order segments past a lossy hop are how a retransmission looks downstream
  of the drop. Third, timing gaps. A regular 40 or 200 millisecond pause between two small writes and the
  acknowledgment points to Nagle's algorithm colliding with delayed acknowledgment, not network latency.
mark: ["(none)", "(none)", [handshake, "mss, wscale, sackOK, TS: an option vanished or changed in transit", a middlebox modified it], ~, ~,
  [steady flow, TCP Dup ACK and TCP Fast Retransmission, "TCP Retransmission, gaps doubling (0.25 s, 0.5 s, 1 s, 2 s)",
  TCP ZeroWindow and TCP Window Full, TCP Out-Of-Order past a lossy hop], [TCP Dup ACK and TCP Fast Retransmission, loss],
  ["TCP Retransmission, gaps doubling (0.25 s, 0.5 s, 1 s, 2 s)", timeouts or a black hole],
  [TCP ZeroWindow and TCP Window Full, flow control],
  [TCP Out-Of-Order past a lossy hop, a retransmission seen downstream of the drop],
  [timing gaps, "a regular 40 ms or 200 ms pause between two small writes and the ACK", "Nagle's algorithm colliding with delayed ACK"],
  [timing gaps, "a regular 40 ms or 200 ms pause between two small writes and the ACK", "Nagle's algorithm colliding with delayed ACK"]]
```

| Pass | What you see | Points to |
|---|---|---|
| handshake | mss, wscale, sackOK, TS: an option vanished or changed in transit | a middlebox modified it |
| steady flow | TCP Dup ACK and TCP Fast Retransmission | loss |
| | TCP Retransmission, gaps doubling (0.25 s, 0.5 s, 1 s, 2 s) | timeouts or a black hole |
| | TCP ZeroWindow and TCP Window Full | flow control |
| | TCP Out-Of-Order past a lossy hop | a retransmission seen downstream of the drop |
| timing gaps | a regular 40 ms or 200 ms pause between two small writes and the ACK | Nagle's algorithm colliding with delayed ACK |

```quiz
question: "A user's download is slow. Which host's socket statistics do you read?"
choices:
  - text: "The server's, because for a download it is the sender"
    correct: true
    why: "The sender knows what holds it back: the receive window, the congestion window, retransmissions or the application."
  - text: "The client's, because that's where the user is"
    why: "The client only receives; its socket usually looks calm even when the sender is badly limited."
  - text: "Either; they show the same thing"
    why: "Each side shows its own view of the connection. Limits like rwnd_limited and cwnd live on the sender."
```

```quiz
question: "A capture shows a 40 ms pause between a small write and the ACK that releases the next one, every time. What does that point at?"
choices:
  - text: "Nagle's algorithm meeting delayed ACK, not the network"
    correct: true
    why: "A regular 40 ms or 200 ms gap is a timer on a host, not a property of the path."
  - text: "40 ms of queueing in a router"
    why: "Queueing varies with load; a fixed 40 ms on every exchange is a timer."
  - text: "Packet loss"
    why: "Loss shows as duplicate ACKs and retransmissions, not a regular pause."
```

<details class="deeper"><summary>Going deeper: host-wide counters that point at a category</summary>

Socket statistics describe one connection. The kernel's protocol counters (the same `nstat`
counters used throughout the labs) describe the whole host since boot, and a few of them map
straight onto the suspects:

| Counter | Rises when | Suspect |
|---|---|---|
| `TcpRetransSegs`, `TcpExtTCPLostRetransmit` | segments are resent; a resend itself was lost | loss on the path |
| `TcpExtTCPTimeouts`, `TcpExtTCPLossProbes` | an RTO fired; a tail loss probe was sent | loss, tail drops, black holes |
| `TcpExtTCPSpuriousRTOs`, `TcpExtTCPDSACKUndo` | a resend turned out to be unnecessary | delay spikes or reordering, not loss |
| `TcpExtListenOverflows`, `TcpExtListenDrops` | the accept queue was full | the server application |
| `TcpExtTCPRcvQDrop`, `TcpExtTCPZeroWindowDrop` | the receiver dropped data for lack of memory or window | receiver buffer sizing |
| `TcpExtTCPWantZeroWindowAdv` | the receiver wanted to advertise a zero window | a receiving application not reading |

Compare two readings a few seconds apart during the problem: absolute values since boot say little,
but a counter that climbs only while the complaint is happening points at the category. Interface
counters (errors, drops and overruns on the network card) belong in the same check, because a card
dropping frames looks to TCP exactly like loss on the path.

</details>

## What each limit looks like

**The application.** `app_limited` is set, the send queue is often empty, and captures show idle
gaps with zero bytes in flight. TCP is ready and waiting on the program (slow disk, single-threaded
processing, or synchronous request-response loops).

**The receive window.** `rwnd_limited` is high, often 80–99% of the transfer, while `retrans` is
zero. In a capture, the sender bursts one window's worth of data, stops (`TCP Window Full`), and
waits an entire RTT for ACKs. Next ask *why* `snd_wnd` is small: either the receiver's buffer cap is
below the BDP, the receiving application stopped reading (`TCP ZeroWindow` plus persist probes,
which ask whether the window has opened), or window scaling was never agreed (`wscale` absent in
socket statistics and missing from one of the SYNs).

**Packet loss and the congestion window.** `retrans` climbs continuously and `cwnd` stays small,
sawtoothing down every few round trips. Throughput is both low and erratic. In a capture you see
duplicate ACKs, Selective Acknowledgment (SACK) blocks and retransmissions. Next, walk the path hop
by hop checking interface error counters and router queue drop counters to locate the exact link
dropping packets.

**Path size (PMTUD black hole).** Small exchanges work fine: the handshake, a Secure Shell (SSH)
login, tiny Hypertext Transfer Protocol (HTTP) pages. Any bulk transfer stalls at zero bytes
delivered. Socket statistics show unacknowledged full-size segments stuck with a rising `backoff`.
Captures at both ends of each hop show full-size packets entering one side of a narrow link and
never emerging on the other, with no ICMP "fragmentation needed" reaching the sender.

**Middleboxes.** The two endpoints disagree about what they negotiated. A box in the path silently
rewrites or strips options from `SYN` packets, or clamps windows, without logging an error at either
host. The smoking gun is always a **two-ended capture**: compare the exact `SYN` leaving the client
with the `SYN` arriving at the server.

```play
zoom: next
say: >-
  Each limit leaves its own signature, in the sender's socket statistics and in a packet capture. When the
  application is the limit, the app-limited flag is set, the send queue is often empty, and captures show
  idle gaps with nothing in flight. TCP is ready, and waiting on the program: a slow disk, single-threaded
  processing, or request and response loops. When the receive window is the limit, receive-window limited is
  high, often 80 to 99% of the transfer, the send window is small, and nothing is retransmitted. In a
  capture, the sender bursts one window's worth of data, stops, and waits a whole round trip for
  acknowledgments. Then ask why the window is small. The receiver's buffer cap is below the BDP, its
  application stopped reading, or window scaling was never agreed. With packet loss, retransmissions climb
  all the time, and the congestion window stays small, sawtoothing down every few round trips. Throughput is
  low and erratic, and a capture shows duplicate acknowledgments, selective acknowledgment blocks and
  retransmissions. A path-size black hole lets small exchanges through: the handshake, an SSH login, tiny web
  pages. But any bulk transfer stalls at zero bytes delivered, with full-size segments stuck unacknowledged
  and the backoff rising. Captures at both ends of a hop show full-size packets entering one side of a narrow
  link, and never coming out of the other. With a middlebox, the two endpoints disagree about what they
  negotiated. A box in the path rewrites or strips options from the handshake, or clamps windows, and logs
  nothing at either host. The smoking gun is always a two-ended capture: compare the handshake leaving the
  client with the one arriving at the server.
mark: ["(none)", [application, "app_limited, empty send queue", idle gaps with nothing in flight], ~,
  [receive window, "rwnd_limited high, small snd_wnd, 0 retrans"],
  [receive window, "window-sized bursts, RTT waits, zero windows"],
  [receive window, "rwnd_limited high, small snd_wnd, 0 retrans", "window-sized bursts, RTT waits, zero windows"], ~,
  [loss, "retrans climbing, small cwnd"], [loss, "retrans climbing, small cwnd", "dup ACKs, SACK blocks, retransmissions"],
  [path size, "unacked stuck, backoff rising", "full-size packets enter a hop, never leave"], [path size, "unacked stuck, backoff rising"], [path size, "full-size packets enter a hop, never leave"],
  [middlebox, "options (wscale, mss, sack) don't match host config"], ~,
  [middlebox, "options (wscale, mss, sack) don't match host config", SYN differs between sender and receiver]]
```

| Limit | In sender's socket statistics | In a packet capture |
|---|---|---|
| application | `app_limited`, empty send queue | idle gaps with nothing in flight |
| receive window | `rwnd_limited` high, small `snd_wnd`, 0 retrans | window-sized bursts, RTT waits, zero windows |
| loss | `retrans` climbing, small `cwnd` | dup ACKs, SACK blocks, retransmissions |
| path size | `unacked` stuck, `backoff` rising | full-size packets enter a hop, never leave |
| middlebox | options (`wscale`, `mss`, `sack`) don't match host config | `SYN` differs between sender and receiver |

```play
show: next
say: >-
  Here are five real uploads on one 10 megabit per second path, each with one condition changed, and what each
  left on the sender. First, the baseline: a clean 40 millisecond path. Nothing was resent, and it delivered
  9.41 megabits per second, the path's own rate. The round trip rose from 40.7 to 130.6 milliseconds only
  because a queue built up at the router. Next, a 200 millisecond round trip, with the window capped at 256
  kilobytes. Still nothing resent, but the rate is flat and low, 5.50 megabits per second, pressed on the
  window. Then 5% of segments were reordered. The sender resent 854 segments, but the receiver reported 381
  resends as unnecessary: those segments were late, not lost. Now real loss, 1% on a 200 millisecond round
  trip. Each drop cut the congestion window, and on a 200 millisecond round trip the climb back is slow, so
  only 1.02 megabits per second got through. Last, a 2 megabit per second link behind a 200-packet queue.
  Nothing resent, and the rate, 1.85 megabits per second, is the link's own. But the round trip, 281.0
  milliseconds, is about seven times the minimum of 40.7.
card: [0, 1, ~, ~, 2, ~, 3, ~, 4, ~, 5, ~, ~]
mark: ["(none)", "(none)", [clean 40 ms path, 9.41 Mbit/s], "minrtt 40.7, rtt 130.6",
  "(none)", ["200 ms RTT, 256 KB cap", 5.50 Mbit/s, "flat, pressed on the window"],
  "(none)", [5% reordered, "854", "late, not lost: 381 D-SACKs"],
  "(none)", ["1% loss, 200 ms RTT", 1.02 Mbit/s, a red tick per drop, sawtooth in flight],
  "(none)", ["2 Mbit/s, 200-packet queue", 1.85 Mbit/s], "minrtt 40.7, rtt 281.0"]
```

```show
title: Five runs, five signatures
text: Step through five real uploads on one 10 Mbit/s path, each with one condition changed, and what each left on the sender.
simplifies: Five of tcp-network-conditions' runs, one per Part, with three readings each. The application, path-size and middlebox limits in the table above have no run here; other labs show them.
scene:
  type: table
  from: "tcp-network-conditions Parts 1–5, iperf3, ss and nstat on client (that lab's README output)"
tables:
  "one upload, one condition changed":
    columns: [condition, delivered, sent again, what the sender showed]
    rows: []
simulate:
  - caption: The baseline. Nothing resent, and the path's own rate is delivered. rtt rose above minrtt only because a queue built at r1.
    tables: {"one upload, one condition changed": {set: [[clean 40 ms path, 9.41 Mbit/s, "0", "minrtt 40.7, rtt 130.6"]]}}
    mark: {"one upload, one condition changed": {clean 40 ms path: ok}}
  - caption: A long round trip and a small window. Still nothing resent, but the rate is flat and low.
    tables: {"one upload, one condition changed": {set: [["200 ms RTT, 256 KB cap", 5.50 Mbit/s, "0", "flat, pressed on the window"]]}}
    mark: {"one upload, one condition changed": {"200 ms RTT, 256 KB cap": {delivered: warn, sent again: ok}}}
  - caption: Reordering with RACK on. Many resends, but most were D-SACKed, so the segments had only been late.
    tables: {"one upload, one condition changed": {set: [[5% reordered, 7.69 Mbit/s, "854", "late, not lost: 381 D-SACKs"]]}}
    mark: {"one upload, one condition changed": {5% reordered: {sent again: warn, what the sender showed: info}}}
  - caption: Real loss. Each drop cut cwnd, and on a 200 ms round trip the climb back is slow.
    tables: {"one upload, one condition changed": {set: [["1% loss, 200 ms RTT", 1.02 Mbit/s, a red tick per drop, sawtooth in flight]]}}
    mark: {"one upload, one condition changed": {"1% loss, 200 ms RTT": {delivered: bad, sent again: bad}}}
  - caption: A slow link behind a deep queue. Nothing resent, and the rate is the link's, but the round trip is about seven times minrtt.
    tables: {"one upload, one condition changed": {set: [["2 Mbit/s, 200-packet queue", 1.85 Mbit/s, "0", "minrtt 40.7, rtt 281.0"]]}}
    mark: {"one upload, one condition changed": {"2 Mbit/s, 200-packet queue": {what the sender showed: bad, sent again: ok}}}
```

```quiz
question: "The sender shows `retrans` climbing and a small, sawtoothing `cwnd`, and the rate bounces between 2 and 10 Mbit/s. Which suspect?"
choices:
  - text: "Packet loss on the path"
    correct: true
    why: "Each loss cuts cwnd and forces recovery, so the rate is low and erratic; next, walk the path for the dropping link."
  - text: "The receive window"
    why: "A receive-window limit gives a flat rate with zero retransmissions."
  - text: "The application"
    why: "An application limit shows app_limited and idle gaps, not retransmissions."
```

## A repeatable method

The method matters more than any single tool, because it stops you guessing and changing random
knobs:

1. **Reproduce it and measure.** Time the exact transfer the user complains about, from their host.
   Write down the rate or duration.
2. **Find a healthy baseline.** Test another host on the same path, or the opposite direction.
   "Slower than what?" immediately separates a shared-WAN problem from a single-host or
   single-interface problem.
3. **Identify the sender.** Download → server sends. Upload → client sends.
4. **Read the sender's socket statistics during the transfer.** Look first at `rwnd_limited`,
   `retrans`, `cwnd`, `snd_wnd`, `wscale` and `unacked`. This narrows the category quickly.
5. **Confirm with packets.** Capture the handshake and a few seconds of data. If a middlebox or drop
   is suspected, capture at **both ends** of the suspect link and compare.
6. **Walk the path hop by hop.** Check interface MTUs, drop counters and queue statistics on each
   router interface along the flow's direction until the fault appears between two adjacent points.
7. **Fix one thing and re-measure.** Change one knob, re-run the user's transfer, and confirm both
   the user's speed and the socket statistics now match the healthy baseline.

```play
zoom: next
say: >-
  The method matters more than any single tool, because it stops you guessing and changing random knobs.
  Step one: reproduce it and measure. Time the exact transfer the user complains about, from their host, and
  write down the rate or the duration. Step two: find a healthy baseline. Test another host on the same path,
  or the opposite direction.
mark: ["(none)", "step 1:reproduceand measure", ~, "step 2:compare witha healthybaseline", ~]
```

```mermaid
flowchart LR
  A["step 1:<br/>reproduce<br/>and measure"] --> B["step 2:<br/>compare with<br/>a healthy<br/>baseline"]
  B --> C["step 3:<br/>identify<br/>the sender"]
  C --> D["step 4:<br/>read sender<br/>socket stats<br/>live"]
  D --> E["step 5:<br/>confirm in a<br/>packet<br/>capture"]
  E --> F["step 6:<br/>walk the path<br/>hop by hop"]
  F --> G["step 7:<br/>fix one thing,<br/>measure again"]
```

```play
zoom: prev
think: 4
wait: 1
say: >-
  Why does a baseline come before any capture?
mark: ["step 2:compare witha healthybaseline"]
```

```play
zoom: same
say: >-
  Because asking "slower than what" at once separates a problem on the shared WAN from a problem with a single host
  or interface. Step three: identify the sender. A download means the server sends, and an upload means the
  client sends. Step four: read the sender's socket statistics during the transfer. Look first at the
  receive-window-limited time, the retransmissions, the congestion window, the send window, window scale and
  unacked. This narrows the category quickly. Step five: confirm with
  packets. Capture the handshake and a few seconds of data, and if a middlebox or a drop is suspected, capture
  at both ends of the suspect link and compare. Step six: walk the path hop by hop. Check interface MTUs, drop
  counters and queue statistics on each router interface along the flow's direction, until the fault appears
  between two adjacent points. Step seven: fix one thing and measure again. Change one knob, rerun the user's
  transfer, and confirm that both the user's speed and the socket statistics now match the healthy baseline.
  It's the same method a doctor uses: take the symptoms, measure vitals, compare against healthy ranges,
  narrow down with targeted tests, and treat one cause at a time.
mark: ["step 2:compare witha healthybaseline", "step 3:identifythe sender", ~, "step 4:read sendersocket statslive", ~,
  ~, "step 5:confirm in apacketcapture", ~, "step 6:walk the pathhop by hop", ~, "step 7:fix one thing,measure again", ~,
  ["step 1:reproduceand measure", "step 2:compare witha healthybaseline", "step 3:identifythe sender",
  "step 4:read sendersocket statslive", "step 5:confirm in apacketcapture", "step 6:walk the pathhop by hop",
  "step 7:fix one thing,measure again"]]
```

It is the same method a doctor uses: take the patient's symptoms, measure vitals, compare against
healthy ranges, narrow down with targeted tests, and treat one cause at a time.

```quiz
question: "Why compare against a healthy baseline before capturing anything?"
choices:
  - text: "It shows at once whether the problem is the shared path or one host, interface or direction"
    correct: true
    why: "If another branch on the same WAN is fast, the WAN itself isn't the bottleneck, and you've halved the search."
  - text: "Captures can't be read without one"
    why: "A capture is readable alone; the baseline tells you where to point it."
  - text: "The baseline fixes the problem"
    why: "It only narrows the search; you still find and fix one cause."
```

## Two worked examples

**Example A — steady ceiling, zero loss.** Users on one branch report downloads stuck at 5.2 Mbit/s
over a 50 Mbit/s, 100 ms WAN. Another branch gets 48 Mbit/s. You check socket statistics on the
server (the sender) during a download: `retrans` is absent, `rwnd_limited` is 96%, `snd_wnd` is
65,535, and `wscale` is missing. `65,535 / 0.1 s = 5.24 Mbit/s` — an exact match.

The client's host settings have window scaling enabled, so you capture the `SYN` at both ends:
`wscale 7` leaves the client, but is gone when it reaches the server. A branch firewall is scrubbing
TCP options.

```play
zoom: next
say: >-
  Here are two worked examples. In Example A, users on one branch report downloads stuck at 5.2 megabits per
  second, over a 50 megabit per second WAN with a 100 millisecond round trip. Another branch gets 48. So you
  read socket statistics on the server, the sender, during a download. Retransmissions are absent,
  receive-window limited is 96%, the send window is 65,535 bytes, and window scale is missing. 65,535 bytes
  divided by 0.1 seconds is 5.24 megabits per second: an exact match.
mark: ["(none)", [this branch's downloads, "stuck at 5.2 Mbit/s over a 50 Mbit/s, 100 ms WAN"], [another branch, 48 Mbit/s],
  "(none)", [retrans on the server, absent, rwnd_limited, 96%, snd_wnd, "65,535", wscale, missing],
  ["65,535", "65,535 ÷ 0.1 s", "5.24 Mbit/s, an exact match"]]
```

| Clue (Example A) | What it showed |
|---|---|
| this branch's downloads | stuck at 5.2 Mbit/s over a 50 Mbit/s, 100 ms WAN |
| another branch | 48 Mbit/s |
| `retrans` on the server | absent |
| `rwnd_limited` | 96% |
| `snd_wnd` | 65,535 |
| `wscale` | missing |
| 65,535 ÷ 0.1 s | 5.24 Mbit/s, an exact match |

```play
show: next
say: >-
  The client's host settings have window scaling enabled, so you capture the handshake at both ends. The
  client's SYN leaves with window scale 7, and capture 1, on the client's side, records
  it. The branch firewall strips the option, and forwards the packet across the WAN to the server. Capture 2,
  at the server, records a handshake packet with no window scale. A branch firewall is scrubbing TCP options.
  Without the option in both handshake packets, scaling is off, so the server can never have more than 65,535
  bytes in flight. That caps the download at 65,535 bytes every 0.1 seconds, about 5.2 megabits per second,
  with receive-window limited at 96%.
card: [0, 1, 2, ~, ~, 3, ~]
mark: [[capture 1, capture 2], capture 1, "(none)", capture 2, strips options, "(none)", rwnd_limited 96%]
```

```show
title: Example A, a firewall that scrubs options
text: Step through the two-ended capture that found the fault.
simplifies: One connection; the real diagnosis also compared socket statistics on both branches.
stage:
  nodes:
    client: {at: [40, 130], label: branch PC, kind: host}
    fw: {at: [260, 130], label: branch firewall}
    r1: {at: [480, 130], label: WAN router}
    server: {at: [700, 130], label: file server, kind: host}
  links: [client-fw, {fw-r1: WAN 100 ms}, r1-server]
start:
  ports:
    client:fw: {text: capture 1, tone: info}
    server:r1: {text: capture 2, tone: info}
simulate:
  - caption: client's SYN leaves with wscale 7. Capture 1, on client's side, records it.
    send:
      - {path: [client, fw], label: "SYN wscale 7", color: "#1c7ed6"}
  - caption: The branch firewall strips the option and forwards the SYN. Capture 2, at server, records a SYN with no wscale.
    send:
      - {path: [fw, r1, server], label: "SYN (no wscale)", color: "#1c7ed6"}
    ports: {fw:r1: {text: strips options, tone: bad}}
  - caption: Without the option in both SYNs, scaling is off. server can never have more than 65,535 bytes in flight, so the download is capped at 65,535 ÷ 0.1 s ≈ 5.2 Mbit/s, rwnd_limited 96%.
    send:
      - {path: [server, r1, fw, client], label: "64 KB per RTT", color: "#e8590c"}
    ports: {server:r1: {text: rwnd_limited 96%, tone: warn}}
```

**Example B — small works, big hangs.** A developer can log in via SSH and list files, but pushing a
10 MB build hangs at 0%. On the developer's machine (the sender for an upload), socket statistics
show `unacked:10`, `backoff:4`, `rto:3200`, and `bytes_acked` frozen after the handshake. A capture
shows the same 1,448-byte segment retransmitted at 0.2 s, 0.6 s, 1.4 s, 3.0 s. Walking the path
finds a router interface set to MTU 1,400 with an upstream firewall blocking ICMP type 3 code 4.

```play
zoom: next
say: >-
  In Example B, a developer can log in with SSH and list files, but pushing a 10 megabyte build hangs at 0%.
  On the developer's machine, the sender for an upload, socket statistics show 10 segments unacknowledged, a
  backoff of 4, a retransmission timeout of 3,200 milliseconds, and the bytes acknowledged frozen after the
  handshake. A capture shows the same 1,448-byte segment retransmitted at 0.2, 0.6, 1.4 and 3.0 seconds.
  Walking the path finds a router interface set to MTU 1,400, with an upstream firewall blocking ICMP type 3
  code 4.
mark: [[SSH login and file listing, work, pushing a 10 MB build, "hangs at 0%"],
  [socket statistics on the developer's machine (the sender), "unacked:10, backoff:4, rto:3200, bytes_acked frozen after the handshake"],
  [a capture, "the same 1,448-byte segment retransmitted at 0.2 s, 0.6 s, 1.4 s, 3.0 s"],
  [walking the path, "a router interface set to MTU 1,400, an upstream firewall blocking ICMP type 3 code 4"]]
```

| Clue (Example B) | What it showed |
|---|---|
| SSH login and file listing | work |
| pushing a 10 MB build | hangs at 0% |
| socket statistics on the developer's machine (the sender) | unacked:10, backoff:4, rto:3200, bytes_acked frozen after the handshake |
| a capture | the same 1,448-byte segment retransmitted at 0.2 s, 0.6 s, 1.4 s, 3.0 s |
| walking the path | a router interface set to MTU 1,400, an upstream firewall blocking ICMP type 3 code 4 |

```play
show: next
say: >-
  Here is that upload, with the narrow link between the branch firewall and the WAN router. The developer's
  SSH login and file listing use small packets, and they all cross. Small exchanges like these work fine, in
  both directions. Then the push begins. The client's first full-size segment, 1,500 bytes with Don't
  Fragment set, can't cross the 1,400-byte link, and is dropped. The error that should report it never gets
  back, so the client waits with 10 segments unacknowledged and a backoff of 4. The client resends the same
  segment at 0.2, 0.6, 1.4 and 3.0 seconds, always too big, while the bytes acknowledged stay frozen.
  Walking the path finds the MTU 1,400 interface, and the filter that blocks the error.
card: [0, 1, ~, 2, ~, ~, 3, ~]
mark: [MTU 1400, "(none)", ~, ~, MTU 1400, "unacked 10, backoff 4", "unacked 10, backoff 4", MTU 1400]
```

```show
title: Example B, small works, big hangs
text: Step through an upload over a narrow link whose ICMP errors are blocked.
simplifies: The narrow link is fw–r1 at MTU 1,400, and fw blocks ICMP type 3 code 4 back to client.
stage:
  nodes:
    client: {at: [40, 130], label: branch PC, kind: host}
    fw: {at: [260, 130], label: branch firewall}
    r1: {at: [480, 130], label: WAN router}
    server: {at: [700, 130], label: file server, kind: host}
  links: [client-fw, {fw-r1: WAN 100 ms}, r1-server]
start:
  ports: {fw:r1: {text: MTU 1400, tone: warn}}
simulate:
  - caption: The developer's SSH login and file listing use small packets, and they all cross.
    send:
      - {path: [client, fw, r1, server], label: SSH (small), color: "#1c7ed6"}
      - {path: [server, r1, fw, client], label: reply (small), color: "#c2255c", at: 2.4}
  - caption: The push begins. client's first full-size segment, 1,500 bytes with Don't Fragment, can't cross the 1,400 link and is dropped; the ICMP error never gets back.
    send:
      - {path: [client, fw, r1], label: "1500 B, DF", color: "#e8590c", drop: too big}
    ports: {client:fw: {text: "unacked 10, backoff 4", tone: bad}}
  - caption: client resends the same segment at 0.2, 0.6, 1.4 and 3.0 seconds, always too big, while bytes_acked stays frozen. Walking the path finds the MTU 1,400 interface and the ICMP filter.
    send:
      - {path: [client, fw, r1], label: same 1500 B, color: "#c92a2a", drop: too big}
```

```quiz
question: "In Example A, why was a capture at both ends needed?"
choices:
  - text: "Only comparing the SYN leaving client with the SYN reaching server shows that something in between changed it"
    correct: true
    why: "Each host's settings were fine, so neither end alone could show the option disappearing in transit."
  - text: "Because one capture can't show window scaling"
    why: "One capture shows the option well; it just can't show where it was removed."
  - text: "Because the firewall logs the change"
    why: "Middleboxes that scrub options usually log nothing; that's what makes them hard to find."
```

## Common traps

- **"Ping works."** A default ping is 84 bytes and uses no TCP windows. It proves layer 3
  reachability, not that 1,500-byte TCP segments or large windows work.
- **Reading the wrong side.** Looking at socket statistics on the client during a download misses
  `rwnd_limited`, `cwnd`, and `retrans` on the server.
- **Trusting averages.** A transfer that stalls for two seconds and bursts at 20 Mbit/s can average
  out to "kind of slow". Watch rate and packet timestamps over time.
- **Host captures lie about segment sizes.** With TCP Segmentation Offload (TSO) or Generic Receive
  Offload (GRO) enabled, a host capture shows 64 KB "super-segments" that never crossed the wire.
  Capture on a router or turn offloads off when checking packet sizes.
- **Fixing two things at once.** Even if speed returns, you won't know which change fixed it, or
  whether the second change broke something else.
- **Blaming the RTT you see under load.** The `rtt` a loaded sender reports includes the queue it
  built itself. Compare it with `minrtt`; a gap of tens or hundreds of milliseconds is bufferbloat
  on the path, not distance.

```play
zoom: next
say: >-
  Here are six common traps. First: ping works. A default ping is 84 bytes and uses no TCP windows, so it
  proves layer 3 reachability, not that 1,500-byte TCP segments or large windows work. Second, reading the
  wrong side. Socket statistics on the client during a download miss the receive window limit, the
  congestion window and the retransmissions on the server. Third, trusting averages. A transfer that stalls
  for two seconds and bursts at 20 megabits per second can average out to "kind of slow", so watch the rate
  and the packet timestamps over time. Fourth, host captures lie about segment sizes. With TCP Segmentation
  Offload or Generic Receive Offload turned on, a host capture shows 64 kilobyte super-segments that never
  crossed the wire, so capture on a router, or turn offloads off, when checking packet sizes. Fifth, fixing
  two things at once. Even if speed returns, you won't know which change fixed it, or whether the second
  change broke something else. Sixth, blaming the round trip you see under load. The round-trip time a loaded
  sender reports includes the queue it built itself. Compare it with the minimum: a gap of tens or hundreds of
  milliseconds is bufferbloat on the path, not distance.
mark: [["\"Ping works.\"", reading the wrong side, trusting averages, host captures and segment sizes, fixing two things at once, blaming the RTT under load],
  ["\"Ping works.\"", "a default ping is 84 bytes with no TCP windows: it proves layer 3 reachability, not that 1,500-byte TCP segments or large windows work"], ~,
  [reading the wrong side, "socket statistics on the client during a download miss rwnd_limited, cwnd and retrans on the server"], ~,
  [trusting averages, "a transfer that stalls for two seconds and bursts at 20 Mbit/s can average out to \"kind of slow\": watch rate and packet timestamps over time"], ~,
  [host captures and segment sizes, "with TSO or GRO, a host capture shows 64 KB super-segments that never crossed the wire: capture on a router or turn offloads off"], ~,
  [fixing two things at once, "you won't know which change fixed it, or whether the second change broke something else"], ~,
  [blaming the RTT under load, "a loaded sender's rtt includes the queue it built itself: compare it with minrtt; a gap of tens or hundreds of ms is bufferbloat, not distance"], ~, ~]
```

| Trap | Why it misleads |
|---|---|
| "Ping works." | a default ping is 84 bytes with no TCP windows: it proves layer 3 reachability, not that 1,500-byte TCP segments or large windows work |
| reading the wrong side | socket statistics on the client during a download miss rwnd_limited, cwnd and retrans on the server |
| trusting averages | a transfer that stalls for two seconds and bursts at 20 Mbit/s can average out to "kind of slow": watch rate and packet timestamps over time |
| host captures and segment sizes | with TSO or GRO, a host capture shows 64 KB super-segments that never crossed the wire: capture on a router or turn offloads off |
| fixing two things at once | you won't know which change fixed it, or whether the second change broke something else |
| blaming the RTT under load | a loaded sender's rtt includes the queue it built itself: compare it with minrtt; a gap of tens or hundreds of ms is bufferbloat, not distance |

```play
show: next
say: >-
  Here is the first trap on the narrow path from Example B, with its ICMP errors blocked. A default ping is
  84 bytes. It crosses the 1,400-byte link to the file server, and the reply comes all the way back to the
  branch PC. Layer 3 reachability is fine. But a full-size TCP segment is 1,500 bytes, and it has to cross
  the same narrow link. It can't cross, and the transfer stalls. The ping never tested packet size, windows
  or TCP at all.
card: [0, 1, ~, ~, 2, ~, ~]
mark: [MTU 1400, "(none)", MTU 1400, ping OK, "(none)", [MTU 1400, transfer stalls], transfer stalls]
```

```show
title: Ping works, the transfer doesn't
text: Step through why a successful ping proves less than it seems.
simplifies: The narrow link is fw–r1 at MTU 1,400 with ICMP errors blocked, as in Example B.
stage:
  nodes:
    client: {at: [40, 130], label: branch PC, kind: host}
    fw: {at: [260, 130], label: branch firewall}
    r1: {at: [480, 130], label: WAN router}
    server: {at: [700, 130], label: file server, kind: host}
  links: [client-fw, {fw-r1: WAN 100 ms}, r1-server]
start:
  ports: {fw:r1: {text: MTU 1400, tone: warn}}
simulate:
  - caption: A default ping is 84 bytes. It crosses the 1,400-byte link and comes back. Layer 3 reachability is fine.
    send:
      - {path: [client, fw, r1, server], label: "ping 84 B", color: "#1c7ed6"}
      - {path: [server, r1, fw, client], label: "reply 84 B", color: "#c2255c", at: 2.4}
    ports: {client:fw: {text: ping OK, tone: ok}}
  - caption: A full-size TCP segment is 1,500 bytes. It can't cross, and the transfer stalls. The ping never tested packet size, windows or TCP at all.
    send:
      - {path: [client, fw, r1], label: "TCP 1500 B", color: "#e8590c", drop: too big}
    ports: {client:fw: {text: transfer stalls, tone: bad}}
```

```quiz
question: "\"Ping works, so it isn't the network.\" Why is that reasoning unsafe?"
choices:
  - text: "A default ping is a small packet with no TCP windows, so it can't reveal MTU, window or option problems"
    correct: true
    why: "It proves layer 3 reachability only; full-size TCP segments and large windows are a different test."
  - text: "Ping uses a different route from TCP"
    why: "Ping normally follows the same route; the difference is size and protocol behavior."
  - text: "Ping is blocked by most firewalls"
    why: "In this case ping did work; the problem is what it doesn't test."
```

## Seen in a running lab

In `tcp-network-conditions`, the office client uploads to the backup server across a 10 Mbit/s WAN
link with 20 ms of delay each way, so the base round trip is about 40 ms and the bandwidth-delay
product is 10,000,000 × 0.04 = 400,000 bits, 50 KB. While an upload runs, the sender's socket view
shows the numbers this lesson reads: the round-trip time, the congestion window, the bytes in
flight and the "limited" timers that say what held the sender back.

```play
zoom: next
say: >-
  In the network conditions lab, the office client uploads to the backup server across a 10 megabit per
  second WAN link, with 20 milliseconds of delay each way. So the base round trip is about 40 milliseconds.
  And the bandwidth-delay product is 10 million bits per second times 0.04 seconds: 400,000 bits, or 50
  kilobytes. While an upload runs, the sender's socket view shows the numbers this lesson reads.
mark: [[WAN link, 10 Mbit/s, delay, 20 ms each way], [base round trip, about 40 ms],
  [bandwidth-delay product, "10,000,000 × 0.04 = 400,000 bits, 50 KB"], "(none)"]
```

| The path in `tcp-network-conditions` | Value |
|---|---|
| WAN link | 10 Mbit/s |
| delay | 20 ms each way |
| base round trip | about 40 ms |
| bandwidth-delay product | 10,000,000 × 0.04 = 400,000 bits, 50 KB |

Captured with the lab's starting levers, sampled at 2, 4 and 6 seconds into the 8-second upload
(iperf3's control connection, an idle second row, is trimmed):

```text
client# iperf3 -c 192.168.2.10 -t 8 -b 20M
client# ss -tni dst 192.168.2.10:5201
...
ESTAB 0      1540672  192.168.1.10:57174 192.168.2.10:5201
	 reno wscale:3,7 rto:331 rtt:130.013/0.474 mss:1448 pmtu:1500 rcvmss:536 advmss:1448 cwnd:217 bytes_sent:2138733 bytes_acked:1983798 segs_out:1490 segs_in:778 data_segs_out:1488 send 19334436bps lastrcv:1794 pacing_rate 38668608bps delivery_rate 9629104bps delivered:1381 busy:1794ms rwnd_limited:1541ms(85.9%) unacked:108 rcv_space:14480 rcv_ssthresh:64088 notsent:1385736 minrtt:41.522 snd_wnd:155928 rcv_wnd:64256
...
ESTAB 0      1300304  192.168.1.10:57174 192.168.2.10:5201
	 reno wscale:3,7 rto:331 rtt:130.603/0.357 mss:1448 pmtu:1500 rcvmss:536 advmss:1448 cwnd:217 bytes_sent:6941293 bytes_acked:6785366 segs_out:4831 segs_in:2705 data_segs_out:4829 send 19247092bps lastrcv:5811 pacing_rate 38494072bps delivery_rate 9642392bps delivered:4722 busy:5811ms rwnd_limited:5558ms(95.6%) unacked:108 rcv_space:14480 rcv_ssthresh:64088 notsent:1144376 minrtt:41.522 snd_wnd:155928 rcv_wnd:64256
...
[  5]   0.00-8.00   sec  10.1 MBytes  10.6 Mbits/sec    0             sender
[  5]   0.00-8.13   sec  9.12 MBytes  9.42 Mbits/sec                  receiver
```

The fields to read:

- `reno` is the congestion control this lab's client is set to.
- `minrtt:41.522` is the path's base round trip, but `rtt:130` says each segment now waits about 130
  ms for its acknowledgment.
- `mss:1448` and `cwnd:217` give a congestion window of about 314 KB.
- `unacked:108` is the data in flight, counted in segments: 108 × 1,448 ≈ 156 KB, which matches
  `snd_wnd:155928`, the receive window the server advertises.
- `delivery_rate` (about 9.6 Mbit/s) is what is actually getting through.
- `rwnd_limited` says that for 95.6% of the time it was busy, the sender had filled the receive
  window and was waiting.
- `sndbuf_limited` doesn't appear at all, so the send buffer never held it back; `notsent` shows
  about 1.1 MB queued in it, waiting.

Now compare with the 50 KB the path holds, the first step of the method above. The receive window,
156 KB, is three times the bandwidth-delay product, so the window is big enough to fill the link,
and it does: 9.6 Mbit/s delivered on a 10 Mbit/s link, 9.42 Mbit/s in iperf3's summary. The
remaining 100 KB or so in flight can't be on the wire, so it waits in r1's queue, and that queue is
where the extra 90 ms of round trip comes from (100 KB at 10 Mbit/s takes about 80 ms to drain).

`rwnd_limited` is high here because the window is the last thing the sender waits for, not because
it is too small: at the default settings the link is the real limit, and the oversized window turns
into queueing delay.

```show
title: The sender's socket view, field by field
text: Step through the ss line above, sampled 4 seconds into the upload, in the order the method reads it.
simplifies: The 4-second sample only, cut to the fields this lesson reads; "..." marks what is left out.
scene: {type: terminal, host: client, prompt: "client#", from: "tcp-network-conditions, ss -tni on client during iperf3 (README output)"}
simulate:
  - caption: The base round trip is 41.5 ms, but each segment now waits about 130 ms for its acknowledgment.
    run:
      cmd: ss -tni dst 192.168.2.10:5201
      out: |
        ESTAB 0      1300304  192.168.1.10:57174 192.168.2.10:5201
        	 reno wscale:3,7 rto:331 rtt:130.603/0.357 mss:1448 ... cwnd:217 ...
        	 delivery_rate 9642392bps ... rwnd_limited:5558ms(95.6%) unacked:108 ...
        	 notsent:1144376 minrtt:41.522 snd_wnd:155928 rcv_wnd:64256
      hl: {"minrtt:41.522": ok, "rtt:130.603": warn}
  - caption: 108 segments are in flight, about 156 KB, the same as the receive window server advertises.
  - caption: About 9.6 Mbit/s is getting through on a 10 Mbit/s link. The link is full.
  - caption: rwnd_limited is high only because the window is the last thing the sender waits for. It is three times the BDP, so the extra waits in r1's queue as delay.
```

```play
zoom: next
say: >-
  Here is the client's socket statistics line, sampled 4 seconds into the upload, and cut to the fields this
  lesson reads. Reno is the congestion control this lab's client is set to. The minimum round trip,
  41.5 milliseconds, is the path's base round trip. But the RTT field says each segment now waits about 130
  milliseconds for its acknowledgment. With an MSS of 1,448 bytes, a congestion window of 217 segments is
  about 314 kilobytes. Unacked is the data in flight, counted in segments, and 108 times 1,448 is about 156
  kilobytes. That matches the send window, 155,928 bytes: the receive window the server advertises. Delivery
  rate, about 9.6 megabits per second, is what is actually getting through. Send-buffer limited doesn't
  appear at all, so the send buffer never held the sender back. And not-sent shows about 1.1 megabytes queued
  in it, waiting. Receive-window limited says that for 95.6% of the time it was busy, the sender had filled
  the receive window, and was waiting.
mark: ["(none)", ["congestion control", "reno", "what this lab's client is set to"], ["minrtt", "41.522 ms", "the path's base round trip"], ["rtt", "130.603 ms", "each segment now waits about 130 ms for its acknowledgment"], ["mss × cwnd", "1448 × 217", "a congestion window of about 314 KB"], ["unacked", "108 segments: 108 × 1,448 ≈ 156 KB", "the data in flight"], ["snd_wnd", "155928", "the receive window the server advertises"], ["delivery_rate", "9642392bps, about 9.6 Mbit/s", "what is actually getting through"], ["sndbuf_limited", "absent", "the send buffer never held it back"], ["notsent", "1144376, about 1.1 MB", "queued in the send buffer, waiting"], ["rwnd_limited", "5558ms (95.6%)", "of its busy time, the sender had filled the receive window and was waiting"]]
```

| Field, 4 s into the upload | Value | What it says |
|---|---|---|
| congestion control | reno | what this lab's client is set to |
| `minrtt` | 41.522 ms | the path's base round trip |
| `rtt` | 130.603 ms | each segment now waits about 130 ms for its acknowledgment |
| `mss` × `cwnd` | 1448 × 217 | a congestion window of about 314 KB |
| `unacked` | 108 segments: 108 × 1,448 ≈ 156 KB | the data in flight |
| `snd_wnd` | 155928 | the receive window the server advertises |
| `delivery_rate` | 9642392bps, about 9.6 Mbit/s | what is actually getting through |
| `sndbuf_limited` | absent | the send buffer never held it back |
| `notsent` | 1144376, about 1.1 MB | queued in the send buffer, waiting |
| `rwnd_limited` | 5558ms (95.6%) | of its busy time, the sender had filled the receive window and was waiting |

```play
zoom: next
say: >-
  Now compare with the 50 kilobytes the path holds, the first step of the method. The receive window, 156
  kilobytes, is three times the bandwidth-delay product, so the window is big enough to fill the link, and it
  does. 9.6 megabits per second is delivered on a 10 megabit per second link, and 9.42 in the test tool's
  summary. The remaining 100 kilobytes or so in flight can't be on the wire, so they wait in the router's
  queue. That queue is where the extra 90 milliseconds of round trip come from: 100 kilobytes at 10 megabits
  per second take about 80 milliseconds to drain. So receive-window limited is high here because the window
  is the last thing the sender waits for, not because it is too small. At the default settings, the link is
  the real limit, and the oversized window turns into queueing delay.
mark: ["(none)", ["the receive window and the BDP", "156 KB and 50 KB", "the window is three times the bandwidth-delay product, big enough to fill the link"], ["delivered", "9.6 Mbit/s on a 10 Mbit/s link, 9.42 Mbit/s in iperf3's summary", "the link is full"], ["the rest in flight", "about 100 KB", "can't be on the wire, so it waits in r1's queue"], ["the extra round trip", "about 90 ms", "100 KB at 10 Mbit/s takes about 80 ms to drain"], ["rwnd_limited high", "the window is the last thing the sender waits for", "not because it is too small"], ["the real limit", "the link, at the default settings", "the oversized window turns into queueing delay"]]
```

| Compare | Numbers | What it means |
|---|---|---|
| the receive window and the BDP | 156 KB and 50 KB | the window is three times the bandwidth-delay product, big enough to fill the link |
| delivered | 9.6 Mbit/s on a 10 Mbit/s link, 9.42 Mbit/s in iperf3's summary | the link is full |
| the rest in flight | about 100 KB | can't be on the wire, so it waits in r1's queue |
| the extra round trip | about 90 ms | 100 KB at 10 Mbit/s takes about 80 ms to drain |
| `rwnd_limited` high | the window is the last thing the sender waits for | not because it is too small |
| the real limit | the link, at the default settings | the oversized window turns into queueing delay |

## Summary

- A transfer is always limited by its narrowest section. Widening anything else changes nothing, so
  the first job is to find that section.
- Three quick sums give the ceilings: the bandwidth-delay product needed to fill the link, the
  window divided by the round trip, and a loss ceiling that falls as loss and distance grow.
- The receive window's 16-bit field stops at 65,535 bytes. Going further needs the window scale
  option in both SYN segments, and a middlebox that strips it brings the old ceiling back.
- Read socket statistics on the sender while the transfer runs. For a download that is the server.
- Each limit leaves its own signature. A window limit gives a flat rate without resends, loss gives
  a low and jumpy rate with resends, and a size problem lets small packets through while full-size
  ones vanish.
- Work in a fixed order: reproduce, compare with a healthy baseline, find the sender, read its
  socket, confirm in a capture, walk the path, fix one thing and measure again.
- Evidence can mislead: a small ping tests neither size nor windows, a host capture can show
  packets that never crossed the wire, and a loaded round trip includes the queue the sender built
  itself.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Bandwidth-delay product (BDP) | The bytes that must be in flight to fill a path: its rate times its round-trip time | Three numbers that set the ceiling |
| Window-limited ceiling | The receive window divided by the round-trip time | Three numbers that set the ceiling |
| Loss-limited ceiling | The rate a loss-based sender settles at, set by segment size, round-trip time and loss rate | Three numbers that set the ceiling |
| Long, fat pipe | A path with high bandwidth and a long round trip, which needs more than 64 KB in flight | Why the window stops at 65,535 bytes: the "elephants" of 1988 |
| Window scale | An option agreed in the handshake that multiplies the 16-bit window field | Why the window stops at 65,535 bytes: the "elephants" of 1988 |
| Receive-window limited | The share of busy time the sender was blocked by the peer's receive window | 1. The sender's socket view |
| Application limited | The sender ran out of application data to send | 1. The sender's socket view |
| Minimum RTT | The lowest round trip seen; a current value far above it means queueing delay | 1. The sender's socket view |
| PMTUD black hole | Full-size packets vanish at a narrow link because the ICMP error never reaches the sender | What each limit looks like |
| Two-ended capture | Comparing the SYN that left one host with the SYN that reached the other | What each limit looks like |
| Healthy baseline | The same test from another host or in the other direction, to compare against | A repeatable method |

## Check your understanding

1. A download is slow. Socket statistics on the client show nothing unusual. What is the next thing
   to do?

   <details class="deeper"><summary>Answer</summary>

   Read socket statistics on the server instead. For a download, the server is the sender, and the
   sender's view tells you whether it is limited by `rwnd`, `cwnd`, `retrans` or the application.

   </details>

2. The sender's statistics report `rwnd_limited` for 95% of the transfer, with zero retransmissions.
   Will upgrading the WAN link from 20 Mbit/s to 100 Mbit/s help?

   <details class="deeper"><summary>Answer</summary>

   No. The sender spent 95% of its time waiting for room from the receiver. Check why `snd_wnd` is
   small: the receiver's buffer cap, a slow reading application, or missing window scaling.

   </details>

3. Logging in to a web application works, but uploading a large file never finishes. Which suspect
   fits best, and what would you capture?

   <details class="deeper"><summary>Answer</summary>

   Path size (PMTUD black hole): small packets pass, full-size segments vanish. Capture the upload
   at the sending host and at each hop along the path to see where full-size packets stop appearing.

   </details>

4. Two hosts on the same 50 ms WAN both average 6 Mbit/s on a 20 Mbit/s link. One has a flat,
   steady rate with zero retransmissions; the other bounces between 2 and 10 Mbit/s with climbing
   retransmissions. What category does each fall into?

   <details class="deeper"><summary>Answer</summary>

   The steady zero-retrans flow is window-limited (`rwnd_limited`, either a small receive buffer or
   missing window scaling). The erratic flow with climbing retransmissions is loss-limited, where
   each drop cuts `cwnd` and forces recovery.

   </details>

5. Why can a host capture show 16,000-byte TCP segments on a standard 1,500-byte Ethernet link?

   <details class="deeper"><summary>Answer</summary>

   Because of segmentation offloads (TSO and Generic Segmentation Offload (GSO) on send, GRO on
   receive). The capture taps the stack before the network card slices super-segments on send, or
   after the kernel coalesces them on receive.

   </details>

## Where you'll see this

- `tcp-flow-control-receive-window` and `tcp-flow-control-window-scaling`: receive-window limits in `ss` and in a capture.
- `tcp-reliability-fast-retransmit`: what loss looks like, and the counters that count it.
- `tcp-segments-latency-mss-clamping`: a transfer that stalls on packet size.
- `tcp-segments-latency-offloads`: why a host capture isn't the wire.
- `tcp-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [Linux `tcp.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp.c?h=v6.8): `tcp_get_info()` fills `struct tcp_info`; `tcp_get_info_chrono_stats()` reports busy time as the sum of the busy, receive-window-limited and send-buffer-limited timers (Introduction)
- [Linux `tcp.h` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h?h=v6.8): `enum tcp_chrono`
- [Linux `tcp_rate.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_rate.c?h=v6.8): `tcp_rate_check_app_limited()` and the `app_limited` mark on rate samples
- [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html): the `TCP_INFO` socket option
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): the `-i` fields
- [Linux SNMP counter documentation](https://docs.kernel.org/networking/snmp_counter.html): `TcpExt` counters such as `ListenOverflows`, `TCPLossProbes` and `TCPSpuriousRTOs`
- [Linux `snmp.h` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/uapi/linux/snmp.h?h=v6.8): the full counter list, including `TCPRcvQDrop`, `TCPZeroWindowDrop` and `TCPWantZeroWindowAdv`
- V. Jacobson and R. Braden, ["TCP Extensions for Long-Delay Paths" (RFC 1072)](https://www.rfc-editor.org/rfc/rfc1072.html), October 1988: long, fat pipes and "LFN" (elephant), satellite and fiber paths, the 30 ms DS3 (45 Mbit/s) example above 10⁶ bits, the 64 KB window limit, Window Scale, SACK and the echo options (why the window stops at 65,535 bytes)
- V. Jacobson, R. Braden and D. Borman, ["TCP Extensions for High Performance" (RFC 1323)](https://www.rfc-editor.org/rfc/rfc1323.html), May 1992: combines RFC 1072 and RFC 1185, omits SACK, merges the echo options into Timestamps; PAWS and the 17-second sequence wrap at 1 Gbit/s (why the window stops at 65,535 bytes)
- D. Borman, B. Braden, V. Jacobson and R. Scheffenegger, ["TCP Extensions for High Performance" (RFC 7323)](https://www.rfc-editor.org/rfc/rfc7323.html), September 2014: §1.1 the 16-bit window field and long, fat networks; §2.1–2.3 Window Scale only in the SYN, both sides must send it, maximum shift 14 for a 1 GiB window (why the window stops at 65,535 bytes)
- Mathis, Semke, Mahdavi and Ott, ["The Macroscopic Behavior of the TCP Congestion Avoidance Algorithm"](https://cseweb.ucsd.edu/classes/wi01/cse222/papers/mathis-tcpmodel-ccr97.pdf), ACM SIGCOMM CCR 27(3), 1997: the (MSS ÷ RTT) × C ÷ √p loss ceiling
- [RFC 9438 §1](https://www.rfc-editor.org/rfc/rfc9438.html#section-1): CUBIC's design motivation, low utilization of Reno on fast, long paths
- M. Mathis, J. Heffner and R. Raghunarayan, ["TCP Extended Statistics MIB" (RFC 4898)](https://www.rfc-editor.org/rfc/rfc4898.html), May 2007 (Introduction): TCP as the vantage point for diagnosis; receiver-limited, congestion-limited and sender-limited timers; the Web100 project (§10)
