# Bytes, round trips and the retransmission timeout

## Scenario

The office (`client`) backs up to `server` over a slow Wide Area Network (WAN) link, `r1`–`r2`:
10 Mbit/s and 20 ms each way. The provider warns that the link will drop out now and then during
maintenance. Before that happens, you want to see what the Transmission Control Protocol (TCP) does
when data goes missing.

| Node | Role | Address |
|---|---|---|
| `client` | office PC, the backup sender | `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | office router (FRR) | eth1 `192.168.1.1/24`, eth2 `10.0.1.0/31` → r2 |
| `r2` | data centre router (FRR) | eth1 `10.0.1.1/31`, eth2 `192.168.2.1/24` |
| `server` | backup target: a sink on TCP 9000, iperf3 on 5201 | `192.168.2.10/24`, gateway `192.168.2.1` |

The WAN's delay and speed come from `tc netem` on `r1 eth2` and `r2 eth1`. In this series you'll
change the one on `r1`.

## Concepts for this lab

### Byte-stream numbering and cumulative ACKs

The Internet Protocol (IP) delivers packets best-effort and may drop, reorder or duplicate any of
them. TCP turns that into an ordered, reliable byte stream by numbering every **byte** (not every
packet) with a 32-bit sequence number (Request for Comments (RFC) 9293 §3.4). Each segment carries
the sequence number of its first payload byte; if a segment starts at byte 1 and carries 1,448
bytes, it covers bytes `1..1448`, and the next segment starts at `1449`.

The receiver replies with an **acknowledgement (ACK)** carrying the next byte it expects in order.
`ack 1449` means "I have every byte before 1,449; send 1,449 next." Because ACKs are **cumulative**,
one ACK confirms every byte before it, so a lost ACK causes no retransmission as long as a later ACK
arrives.

### Estimating round-trip time and computing the RTO

A sender keeps every unacknowledged byte in its retransmission buffer and runs a **retransmission
timeout (RTO)** timer on the oldest unacknowledged segment. Setting that timer is a balancing act:
fire too early and you resend packets that were merely delayed (wasting bandwidth and triggering
false congestion cuts); fire too late and the connection sits idle during real loss.

RFC 6298 §2 computes the RTO continuously from measured **round-trip time (RTT)** samples `R`:

1. **Smoothed RTT (`SRTT`):** an exponentially weighted moving average:
   `SRTT ← (7/8) × SRTT + (1/8) × R`.
2. **RTT Variation (`RTTVAR`):** tracks jitter (how far samples swing from `SRTT`):
   `RTTVAR ← (3/4) × RTTVAR + (1/4) × |SRTT − R|`.
3. **RTO:** `RTO = SRTT + max(G, 4 × RTTVAR)`, where `G` is the clock granularity. A steady link
   gets a tight timer; a jittery link gets four times its variation as safety margin.

Without TCP timestamps, TCP cannot safely measure `R` on a retransmitted segment (is the ACK for the
original or the copy? — **Karn's algorithm**). With TCP timestamps enabled (RFC 7323 §4), every
segment carries a unique `TSval` echoed back in `TSecr`, so every ACK yields an unambiguous RTT
sample.

### Exponential backoff and Linux's 200 ms floor

When the RTO timer expires, the sender retransmits the oldest unacknowledged segment and **doubles
the RTO** (RFC 6298 §5.5): e.g. 0.25 s → 0.5 s → 1 s → 2 s → 4 s, up to a cap of 120 seconds on
Linux (60 s minimum in RFC 6298 §2.5). Backing off exponentially prevents a sender from flooding a
congested or dead link. After `net.ipv4.tcp_retries2` consecutive timeouts (default 15, roughly
13–30 minutes), Linux aborts the connection.

RFC 6298 §2.4 recommends an RTO floor of 1 second, chosen for 1990s links. Modern Linux instead uses
a **200 ms** floor (`RTO = SRTT + max(4 × RTTVAR, 200 ms)`), which is why a 42 ms path shows an RTO
near 242 ms. On a single packet in flight, Linux also sends one **Tail Loss Probe (TLP)** before the
first RTO fires (covered in `tcp-reliability-sack-rack`).

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C-xS: Data segment (link blackholed)
  Note over C: PTO fires (+0.25 s)
  C-xS: TLP probe (resend)
  Note over C: RTO 1 (+0.25 s)
  C-xS: Retransmit #1
  Note over C: RTO 2 (+0.5 s)
  C-xS: Retransmit #2
  Note over C: RTO 3 (+1.0 s)
  C-xS: Retransmit #3
  Note over C: RTO 4 (+2.0 s, keeps doubling)
  C-xS: Retransmit #4
```

For the broader overview of sequence numbers and reliability, see `tcp-primer`.

## Before you start

- `tcp-connections-handshake`: sequence numbers start from a random number.

## TCP counts bytes

Think of cumulative ACKs like a page count on a long fax: "I have everything up to page 37", not
"I got page 4". Capture a 20 kilobyte (KB) transfer to see the byte ranges advance:

```bash on:client
timeout 6 tcpdump -n -i eth1 -c 14 'tcp port 9000' & sleep 1
head -c 20000 /dev/zero | socat -u - TCP:192.168.2.10:9000; sleep 2
```

```text
Flags [.], seq 1:1449, ack 1, win 502, length 1448
Flags [P.], seq 1449:2897, ack 1, win 502, length 1448
...
Flags [P.], seq 12537:13985, ack 1, win 502, length 1448
192.168.2.10.9000 > 192.168.1.10.32996: Flags [.], ack 1449, win 524, length 0
```

Each segment's range is `first:next` (`tcpdump` shows relative numbers starting at 1 unless you pass
`-S`), and every segment starts at the exact byte where the previous one ended. Ten segments left
back to back (Linux's initial congestion window of 10 segments, explored in `tcp-congestion-control`),
then `client` waited one 40 ms RTT for `server`'s first ACK (`ack 1449`).

## How long to wait before resending

`ss -ti` exposes TCP's live RTT and RTO calculations for any established connection. Start a trickle
of one line every half second and inspect it:

```bash on:client
(while sleep 0.5; do echo hello; done) | timeout 60 socat -u - TCP:192.168.2.10:9000 &
sleep 3; ss -tni dst 192.168.2.10:9000
```

```text
cubic wscale:7,7 rto:242 rtt:41.991/6.579 mss:1448 ... cwnd:10 ...
```

Reading every field on that line:

- `cubic`: the active congestion control algorithm.
- `wscale:7,7`: peer and local window scale shifts (both 2⁷ = 128).
- `rto:242`: current retransmission timeout in milliseconds.
- `rtt:41.991/6.579`: `SRTT` (41.991 ms) and `RTTVAR` (6.579 ms). RFC 6298's bare formula gives
  `42 + 4 × 6.6 = 68 ms`, while Linux adds its 200 ms floor: `42 + 200 = 242 ms`.
- `mss:1448`: effective Maximum Segment Size (1,460 minus 12 bytes of TCP timestamps).
- `cwnd:10`: current congestion window in segments.

```show
title: "A dead link: one probe, then doubling timeouts"
text: "Simulated, from the capture below. client keeps resending the same 6 bytes, and the gaps double. Live: run Task 1 while the card runs."
live:
  link: client:eth1
  filter: tcp port 9000
simulate:
  - {path: [client, r1, r2], label: "seq 31:37", color: "#e8590c", at: 0}
  - {from: client, to: r1, label: "probe +0.25 s", color: "#c92a2a", at: 1.2}
  - {from: client, to: r1, label: "RTO +0.25 s", color: "#c92a2a", at: 2.4}
  - {from: client, to: r1, label: "RTO +0.5 s", color: "#c92a2a", at: 3.6}
  - {from: client, to: r1, label: "RTO +1 s", color: "#c92a2a", at: 4.8}
  - {from: client, to: r1, label: "RTO +2 s", color: "#c92a2a", at: 6}
```

**Predict:** with an RTO of about 240 ms, when will `client` first resend during a blackout, and how
often after that?

**Task 1.** With the trickle still running, start a capture on `client`, then black out the WAN on
`r1` for six seconds:

```bash on:client
timeout 10 tcpdump -l -n -i eth1 'tcp port 9000 and src 192.168.1.10' &
```

```bash on:r1
tc qdisc change dev eth2 root netem delay 20ms rate 10mbit limit 200 loss 100%
sleep 6
tc qdisc change dev eth2 root netem delay 20ms rate 10mbit limit 200
```

```bash on:client
nstat -az TcpExtTCPLossProbes TcpExtTCPTimeouts
```

```vendors
ios-xe:
  cmd: |
    ! per session: round-trip estimate, RTO and retransmission counts
    show tcp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/command/iap-cr-book/iap-s3.html
```

### What happened

```text
17:17:39.575494 ... seq 31:37        ← the last segment before the blackout
17:17:39.821292 ... seq 31:37        +0.25 s   tail loss probe
17:17:40.070445 ... seq 31:37        +0.25 s   timeout
17:17:40.565130 ... seq 31:37        +0.5 s
17:17:41.541323 ... seq 31:37        +1.0 s
17:17:43.524785 ... seq 31:37        +2.0 s
```

Look at both the timestamps and the `nstat` counters:

- `TcpExtTCPLossProbes`: counts the first resend at `+0.25 s` — a **Tail Loss Probe** trying to
  elicit an ACK before declaring a full timeout.
- `TcpExtTCPTimeouts`: counts the real RTO expirations that followed, each waiting **twice** as long
  as the one before (`0.25 s → 0.5 s → 1.0 s → 2.0 s`).

While `seq 31:37` remained unacknowledged, every new `hello\n` line piled up in `client`'s send
buffer because TCP guarantees in-order delivery. The moment `r1` restored the link, the next resend
crossed, `server` acknowledged it, the RTO reset back to ~242 ms, and all queued bytes flushed in
one burst.

<details class="deeper"><summary>Going deeper: why Linux's timer is 200 ms, not 1 second</summary>

RFC 6298 §2.4 asks for an RTO of at least 1 second. That was chosen for 1990s clocks and links. On
today's links it would stall a connection far longer than needed, so Linux uses
`SRTT + max(4 × RTTVAR, 200 ms)`. A route can lower the floor further:
`ip route change … rto_min 50ms`. With the timestamps option, every ACK is an RTT sample, even for
a resent segment.

</details>

## Verify

```console
labctl check tcp-reliability-timeout
```

## Security lens

- An attacker who can drop packets on the path for a second or two at a time, timed to the RTO, can
  keep a TCP connection crawling while it looks "up". This is the low-rate "shrew" attack.
- Notice it: `TcpExtTCPTimeouts` climbing in `nstat`, or `backoff:` above 0 in `ss -ti`, on a link
  whose average loss looks small.
- Stop it: make the timing hard to guess (Linux's RTO depends on each connection's own RTT), and
  find and remove whatever drops the packets.

## Further consideration

1. In a data centre a round trip takes 50 µs. What does one 200 ms timeout cost a connection there,
   and what would you change?
2. Why does the RTO double, rather than stay at its value, while the link stays dead?

## Reference

- [RFC 9293 §3.4](https://www.rfc-editor.org/rfc/rfc9293#section-3.4): sequence numbers and cumulative ACKs
- [RFC 6298 §2](https://www.rfc-editor.org/rfc/rfc6298#section-2): SRTT, RTTVAR and the RTO; §5.5 backing off the timer
- [RFC 7323 §4](https://www.rfc-editor.org/rfc/rfc7323#section-4): RTT measurement with timestamps
- [Kuzmanovic and Knightly, "Low-Rate TCP-Targeted Denial of Service Attacks", SIGCOMM 2003](https://dl.acm.org/doi/10.1145/863955.863966): the shrew attack (Security lens)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): delay, rate and loss
