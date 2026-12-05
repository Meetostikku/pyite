# Slow start and the congestion window

## Scenario

Two office PCs, `client1` and `client2`, upload to `server` across one Wide Area Network (WAN) link,
`r1`–`r2`: 10 Mbit/s, 20 ms each way, with room for 100 packets in `r1`'s queue. Each upload offers
20 Mbit/s, twice what the link carries. Nobody tells the senders how fast the link is. In this series
you'll watch them find out.

| Node | Role | Address |
|---|---|---|
| `client1` | office PC | `192.168.1.10/24`, gateway `192.168.1.1` |
| `client2` | office PC | `192.168.3.10/24`, gateway `192.168.3.1` |
| `r1` | office router (FRR), the bottleneck | eth1 `192.168.1.1/24`, eth3 `192.168.3.1/24`, eth2 `10.0.1.0/31` → r2 |
| `r2` | data centre router (FRR) | eth1 `10.0.1.1/31`, eth2 `192.168.2.1/24` |
| `server` | iperf3 on ports 5201 and 5202 | `192.168.2.10/24`, gateway `192.168.2.1` |

## Concepts for this lab

### Why the congestion window exists

The receive window (`rwnd`) protects the receiver, not the routers in between. In October 1986,
before congestion control existed, Transmission Control Protocol (TCP) senders retransmitted lost
packets at full speed; router queues overflowed, retransmissions filled them again, and throughput
between Lawrence Berkeley Laboratory and the University of California, Berkeley collapsed from 32
kbit/s to 40 bit/s (**congestion collapse**).

Van Jacobson and Michael Karels solved this in 1988 by adding a sender-side limit, the **congestion
window (`cwnd`)**, measured in segments (or bytes). A TCP sender may never have more unacknowledged
data in flight than `min(cwnd, rwnd)`. Because routers don't announce their link speeds, the sender
learns the path's capacity by probing: returning acknowledgements (ACKs) allow `cwnd` to grow, while
packet loss tells it to back off.

### Slow start, `initcwnd`, `ssthresh` and HyStart

A brand-new connection has no idea whether it is crossing a 1 Mbit/s link or a 10 Gbit/s link.
**Slow start** (Request for Comments (RFC) 5681 §3.1) finds the rough operating point in only a few
round trips:

1. **Initial congestion window (`initcwnd`):** TCP begins at **10 segments** (~14.5 kilobytes (KB)),
   raised from 3–4 segments by RFC 6928 in 2013 so short web pages finish in fewer round trips.
2. **Exponential growth:** for every segment acknowledged during slow start, `cwnd` grows by 1
   segment — **doubling every round-trip time (RTT)** (10 → 20 → 40 → 80 → 160). "Slow" is a 1988
   joke: it is only slow compared with blasting the entire receive window on packet one.
3. **Exiting slow start (`ssthresh`):** slow start ends when `cwnd` hits the **slow-start threshold
   (`ssthresh`)** (initially infinite on a new connection), or when the first packet is lost
   (setting `ssthresh` to half or 70% of the peak and switching to congestion avoidance).
4. **Hybrid Slow Start (HyStart):** on Linux, CUBIC watches for rising RTTs or growing ACK trains
   during slow start. Once the queue starts building (so RTT jumps above the base 40 ms), HyStart
   sets `ssthresh` to the current `cwnd` and exits slow start *early*, avoiding the huge burst of
   packet drops that pure exponential doubling would otherwise cause.

```mermaid
flowchart TD
  S1["RTT 1: cwnd = 10<br/>(initcwnd)"] --> S2["RTT 2: cwnd = 20"]
  S2 --> S3["RTT 3: cwnd = 40"]
  S3 --> D{"HyStart sees<br/>RTT rising?"}
  D -- "yes (early exit)" --> H["Exit at cwnd ≈ 61<br/>(sets ssthresh, avoids burst loss)"]
  D -- "no (pure doubling)" --> O["RTT 4: cwnd = 80 → 160<br/>(overshoots queue, burst drops)"]
```

For the full background on congestion collapse, BDP, Reno, CUBIC and Bottleneck Bandwidth and
Round-trip propagation time (BBR), see `tcp-reading-congestion`.

## Before you start

- `tcp-flow-control-bdp`: the receive window and the bandwidth-delay product (BDP).

## Slow start

```mermaid
flowchart TD
  A["new connection<br/>cwnd = 10"] --> B["each ACK: cwnd + 1<br/>(doubles per round trip)"]
  B --> C{"loss, HyStart, or<br/>cwnd >= ssthresh?"}
  C -->|no| B
  C -->|yes| D["ssthresh = what worked<br/>enter congestion avoidance"]
```

`cwnd-log` on each client polls `ss -ti` five times a second and prints four columns for its busiest
connection to `server`: elapsed `time` (seconds), `cwnd` (segments), `ssthresh` (segments, `-` while
still infinite), and `rtt_ms` (smoothed RTT in milliseconds).

```show
title: Slow start doubles every round trip
text: "Simulated. Live: start the upload below while the card runs."
live:
  link: r1:eth2
  filter: tcp port 5201
tables:
  "client1: congestion window":
    columns: [round trip, cwnd]
    rows:
      - [1, 10 segments]
simulate:
  - caption: A new connection starts with the initial window, 10 segments, and sends them all.
    send:
      - {path: [client1, r1, r2, server], label: "10 segments", color: "#e8590c"}
  - caption: Each of the 10 ACKs adds a segment, so the next round trip may carry 20.
    send:
      - {path: [server, r2, r1, client1], label: "10 ACKs", color: "#c2255c"}
    tables: {"client1: congestion window": {set: [[2, 20 segments]]}}
  - caption: And 40 after that. The window doubles every round trip, until something says stop.
    send:
      - {path: [client1, r1, r2, server], label: "20, then 40", color: "#e8590c"}
      - {path: [server, r2, r1, client1], label: "ACKs", color: "#c2255c", at: 1}
    tables: {"client1: congestion window": {set: [[3, 40 segments]]}}
  - caption: Once client1 sends faster than the WAN carries, the extra waits in r1's queue, and round trips grow longer.
    send:
      - {path: [client1, r1], label: "80 segments", color: "#e8590c"}
    ports: {r1:eth2: {text: "queue filling", tone: warn}}
```

**Predict:** the link carries 10 Mbit/s and a round trip takes 40 ms. How many segments of 1,448
bytes is that per round trip (the BDP)? How many round trips will slow start need to get there?

Upload for eight seconds and watch:

```bash on:client1
iperf3 -c 192.168.2.10 -t 8 -b 20M | tail -4 &
cwnd-log 8; wait
```

```text
 time  cwnd  ssthresh  rtt_ms
  0.2    10         -   43.16
  0.4    61        59  62.297
  0.6    70        59   79.61
  ...
  1.9   121        59 138.761
  2.1    86        86 134.248
```

### What happened

Reading the `cwnd-log` trace step by step:

- `0.2 s`: `cwnd = 10`, `ssthresh = -` (still in slow start), `rtt_ms = 43.16` (close to the 40 ms
  base RTT).
- `0.4 s`: in roughly four round trips, slow start grew `cwnd` from 10 to 61. Because the path's BDP
  is only **~35 segments** (`10 Mbit/s × 0.04 s ÷ 1,448 bytes`), the extra ~26 segments queued at
  `r1`, pushing `rtt_ms` up to 62 ms. CUBIC's **HyStart** detected that delay jump and set
  `ssthresh = 59`, exiting slow start *before* any packet dropped.
- `0.6 s – 1.9 s`: now in congestion avoidance, `cwnd` climbed much more slowly from 70 to 121 while
  `r1`'s 100-packet queue filled completely (`rtt_ms` reached 139 ms).
- `2.1 s`: `r1`'s queue overflowed; CUBIC cut `cwnd` to ~70% (`121 × 0.7 ≈ 85`, setting `ssthresh =
  86`).

## A bigger first flight

**Task 1.** Many web pages fit in a few dozen segments, so a bigger initial window saves round trips
on every new connection. Give `client1`'s route an initial window of 20, then capture the first
flight of a new upload:

```bash on:client1
ip route replace default via 192.168.1.1 initcwnd 20
timeout 5 tcpdump -n -i eth1 -c 40 'tcp port 5201 and greater 1000' 2>/dev/null | awk '{print $1}' > /tmp/t.txt &
sleep 0.5; iperf3 -c 192.168.2.10 -t 2 -b 20M >/dev/null; sleep 1
cut -c7-12 /tmp/t.txt | uniq -c | head -4
```

The first line counts the full-size data segments that left within the same millisecond: now **20**,
where it was 10 before. Raising `initcwnd` saves a full round trip on short transfers (cutting page
load time), at the cost of injecting a larger initial burst into the first bottleneck queue along
the path.

## Verify

```console
labctl check tcp-congestion-control-slow-start
```

## Security lens

- Congestion control is voluntary. A sender that ignores it, or a client that cheats by acknowledging
  data it hasn't received yet ("optimistic ACKs"), can take a link from everyone else.
- Notice it: one flow holding the queue full while others back off; `tc -s qdisc show dev eth2` on
  `r1` shows the drops, and a capture shows which flow keeps sending.
- Stop it: per-flow queuing on the router (`tcp-queues-ecn`) protects other flows from one that
  misbehaves.

## Further consideration

1. A content network raises its initial window to 50 segments. Who gains, and who pays for it?
2. Why is it safer for a sender to learn the network's capacity by probing than to be told it?

## Reference

- [RFC 5681 §3.1](https://www.rfc-editor.org/rfc/rfc5681#section-3.1): slow start, cwnd and ssthresh
- [RFC 6928](https://www.rfc-editor.org/rfc/rfc6928): increasing TCP's initial window
- [Jacobson and Karels, "Congestion Avoidance and Control" (1988)](https://ee.lbl.gov/papers/congavoid.pdf): the 1986 collapse and slow start
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `initcwnd`
- [Linux tcp_cubic.c](https://github.com/torvalds/linux/blob/master/net/ipv4/tcp_cubic.c): HyStart, leaving slow start on rising delay
