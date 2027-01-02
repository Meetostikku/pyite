# Bytes, round trips and the retransmission timeout

## Introduction

**The problem.** The Internet Protocol (IP) only tries its best. Any packet may be dropped,
arrive out of order or arrive twice. The job of the Transmission Control Protocol (TCP) is to hand the application every byte, once, in
order. The `tcp-primer` lesson tells how that bargain came about. This lab asks the first
practical question it raises: when a segment goes missing, how long should the sender wait before it
sends it again? That wait is the retransmission timeout (RTO). Too short and it resends packets that were only late, onto a network that is already
busy. Too long and the transfer stands still.

**Where it came from.** The 1981 specification already resent on a timer, with a simple rule for
how long to wait. *Estimating round-trip time and computing the RTO* explains why that rule failed
under load, and a fold there tells who found the fix.

**Where this lab fits.** This is the first of three labs in the reliability series, and the first
after the connections series (`tcp-connections-syn-cookies`). Here the Wide Area Network (WAN) link
drops out completely, so only the timer can recover. Next, `tcp-reliability-fast-retransmit` finds
a loss sooner from the acknowledgments that do arrive, and `tcp-reliability-sack-rack` repairs
several losses at once.

## Before you start

- `tcp-connections-handshake`: the three-way handshake, and sequence numbers that start from a
  random number.
- The primer earlier in this module: a connection carries a stream of bytes, and the sender keeps a
  congestion window, its own limit on data in flight.

## Scenario

The office (`client`) backs up to `server` over a slow Wide Area Network (WAN) link, `r1`–`r2`:
10 Mbit/s and 20 ms each way. The provider warns that the link will drop out now and then during
maintenance. Before that happens, you want to see what the Transmission Control Protocol (TCP) does
when data goes missing.

| Node | Role | Address |
|---|---|---|
| `client` | office PC, the backup sender | `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | office router (FRR) | eth1 `192.168.1.1/24`, eth2 `10.0.1.0/31` → r2 |
| `r2` | data center router (FRR) | eth1 `10.0.1.1/31`, eth2 `192.168.2.1/24` |
| `server` | backup target: a sink on TCP 9000, iperf3 on 5201 | `192.168.2.10/24`, gateway `192.168.2.1` |

The WAN's delay and speed come from `tc netem`, Linux's network emulator, on `r1 eth2` and
`r2 eth1`. In this series you'll change the one on `r1`.

## Concepts for this lab

### Byte-stream numbering and cumulative ACKs

**The idea.** TCP numbers every **byte**, not every packet, with a 32-bit sequence number (Request
for Comments (RFC) 9293 §3.4). Each segment carries the number of its first payload byte. A segment
that starts at byte 1 and carries 1,448 bytes covers bytes `1..1448`. The next segment starts at
`1449`.

The receiver answers with an **acknowledgment (ACK)**. It carries the next byte the receiver
expects in order: `ack 1449` means "I have every byte before 1,449; send 1,449 next." ACKs are
**cumulative**: one ACK confirms every byte before it. So a lost ACK costs nothing, as long as a
later ACK arrives.

```show
title: A lost ACK is overtaken by the next one
text: Simulated. Step through two data segments and one lost acknowledgment.
tables:
  "client: retransmission buffer":
    columns: [bytes, state]
    rows:
      - ["1–1448", sent]
      - ["1449–2896", sent]
simulate:
  - caption: client sends bytes 1–1448 and 1449–2896 to server's backup sink on port 9000.
    send:
      - {path: [client, r1, r2, server], label: "seq 1:1449", color: "#e8590c"}
      - {path: [client, r1, r2, server], label: "seq 1449:2897", color: "#e8590c", at: 0.4}
  - caption: server acknowledges the first segment with ack 1449, but that ACK is lost on the WAN. client keeps both segments buffered.
    send:
      - {path: [server, r2, r1], label: ack 1449, color: "#c2255c", drop: lost}
  - caption: server's next ACK says ack 2897, the next byte it expects. Because ACKs are cumulative, this one also covers bytes 1–1448, so nothing needs resending.
    send:
      - {path: [server, r2, r1, client], label: ack 2897, color: "#c2255c"}
    tables: {"client: retransmission buffer": {set: [["1–1448", acked · freed], ["1449–2896", acked · freed]]}}
```

### Estimating round-trip time and computing the RTO

**The problem.** When no ACK comes back, the sender must decide how long to wait before it
resends. It keeps every unacknowledged byte in its retransmission buffer. It runs one timer, the
**retransmission timeout (RTO)**, on the oldest unacknowledged segment.

Picking that wait is a balancing act:

- **Too short:** the sender resends packets that were only delayed. That wastes bandwidth, and the
  sender also slows down for congestion that isn't there.
- **Too long:** the connection sits idle while real data is lost.

**The idea.** Measure how long a round trip takes, and how much it wobbles, then wait a bit longer
than that. Each measured **round-trip time (RTT)** is a sample `R`. RFC 6298 §2 keeps two running
averages and builds the RTO from them:

1. **RTT variation (`RTTVAR`):** the jitter, that is, how far samples swing from `SRTT` (the average in the next item):
   `RTTVAR ← (3/4) × RTTVAR + (1/4) × |SRTT − R|`.
2. **Smoothed round-trip time (SRTT):** a moving average where each new sample counts one eighth:
   `SRTT ← (7/8) × SRTT + (1/8) × R`.
3. **RTO:** `RTO = SRTT + max(G, 4 × RTTVAR)`, where `G` is the clock granularity.

The RFC updates `RTTVAR` first, using the old `SRTT` (§2.3). A steady link gets a tight timer. A
jittery link gets four times its variation as a safety margin.

**What went wrong before.** The 1981 specification suggested a simpler timer: take the average round
trip and multiply it by a fixed factor, 1.3 to 2. That fails under load. A factor of 2 copes only
until the path is about 30% loaded. Past that, round trips swing so widely that the sender resends
packets that are merely late. The extra copies land on a network that is already struggling.
Tracking the variation is the cure ([Jacobson and Karels,
1988](https://ee.lbl.gov/papers/congavoid.pdf)).

One sample is tricky: the ACK for a segment that was sent twice. Did it answer the first copy or the
second? Without timestamps TCP can't tell, so it skips that sample (**Karn's algorithm**). With the
TCP timestamps option (RFC 7323 §4), every segment carries its own `TSval`, and the ACK echoes it
back in `TSecr`. So every ACK gives a clear RTT sample.

<details class="deeper"><summary>Going deeper: who showed the timer failed, and who named the fix for resent samples</summary>

**The timer that failed.** Van Jacobson of Lawrence Berkeley Laboratory and Michael Karels of the
University of California at Berkeley showed in 1988 why a fixed factor fails. They compare the
needless resends to pouring gasoline on a fire ([Jacobson and Karels,
1988](https://ee.lbl.gov/papers/congavoid.pdf)).

**Karn's algorithm** was proposed by Phil Karn and Craig Partridge in 1987 ([RFC 6298
§3](https://www.rfc-editor.org/rfc/rfc6298.html#section-3)).

</details>

```show
title: Each RTT sample nudges the timer
text: Step through ss on client's trickle connection while a 6-second upload shares the WAN, and after.
simplifies: Three fields of ss -tni per sample, by the clock; the upload is a 5 Mbit/s iperf3 started about a second before the first sample. The samples between are left out.
scene:
  type: table
  from: "tcp-reliability-timeout, ss -tni on client, iproute2 6.9, kernel 6.8 (throwaway run, Dec 19)"
tables:
  "client: ss -tni, :9000 trickle":
    columns: [time, "rtt avg/spread (SRTT/RTTVAR)", resend timer (rto), lowest rtt (minrtt)]
    rows:
      - ["19:38:23", 40.687/0.42, "241", "40.269"]
simulate:
  - caption: The upload has only just begun and r1's queue is still short. SRTT is 40.7 ms, RTTVAR tiny, and the RTO is SRTT plus Linux's 200 ms floor, 241 ms.
    mark: {"client: ss -tni, :9000 trickle": {"19:38:23": {resend timer (rto): info}}}
  - caption: Now the trickle's segments queue behind the upload at r1. Each ACK's sample is longer, and SRTT moves an eighth of the way toward it each time.
    tables: {"client: ss -tni, :9000 trickle": {set: [["19:38:24", 47.839/14.672, "248", "40.269"], ["19:38:25", 59.661/26.003, "260", "40.269"]]}}
    mark: {"client: ss -tni, :9000 trickle": {"19:38:25": {"rtt avg/spread (SRTT/RTTVAR)": warn}}}
  - caption: 4 × RTTVAR is still under 200 ms, so the floor decides, and the RTO has moved only to 264.
    tables: {"client: ss -tni, :9000 trickle": {set: [["19:38:26", 63.115/29.948, "264", "40.269"]]}}
    mark: {"client: ss -tni, :9000 trickle": {"19:38:26": {resend timer (rto): warn}}}
  - caption: The upload has ended. The samples are short again, and SRTT drifts down rather than jumping. minrtt keeps the lowest sample, the path's 40 ms.
    tables: {"client: ss -tni, :9000 trickle": {set: [["19:38:31", 59.571/29.016, "260", "40.253"], ["19:38:32", 53.373/21.569, "254", "40.253"], ["19:38:34", 49.322/15.215, "250", "40.253"]]}}
    mark: {"client: ss -tni, :9000 trickle": {"19:38:34": {"rtt avg/spread (SRTT/RTTVAR)": ok}}}
```

### Exponential backoff and Linux's 200 ms floor

**The problem.** If the link is dead or badly congested, resending at a steady pace only adds to
the load.

**The idea.** Each time the RTO timer expires, the sender resends the oldest unacknowledged segment
and **doubles the RTO** (RFC 6298 §5.5). The waits grow like 0.25 s → 0.5 s → 1 s → 2 s → 4 s. Linux
caps the RTO at 120 seconds. RFC 6298 §2.5 allows a cap, as long as it is at least 60 seconds.

Linux doesn't wait forever. After `net.ipv4.tcp_retries2` timeouts in a row (default 15, roughly
13–30 minutes), it aborts the connection.

**Why double, and not just add a bit?** A sender knows neither the shape of the network nor how many
others are competing for it. For that situation the 1988 paper says only exponential backoff has any
hope of working. It compares a router with a shared Ethernet cable, where colliding stations also
double their waits ([Jacobson and Karels, 1988](https://ee.lbl.gov/papers/congavoid.pdf)). The cost
is what you'll see in this lab: after a long outage, the next try can be many seconds away even
though the link is already back.

**Linux's floor.** RFC 6298 §2.4 asks for an RTO of at least 1 second. It gives two reasons: older
stacks timed round trips with coarse clocks, and research suggested that a large floor avoids needless
resends. Linux uses a **200 ms** floor instead: `RTO = SRTT + max(4 × RTTVAR, 200 ms)`. That is why a
42 ms path shows an RTO near 242 ms.

**One probe first.** With a single segment in flight, Linux also sends one **Tail Loss Probe (TLP)**
before the first RTO fires. `tcp-reliability-sack-rack` covers it.

<details class="deeper"><summary>Going deeper: giving up, and the knobs that decide when</summary>

**How long "15 retries" lasts.** Linux counts timeouts, but converts the count into a time limit as
if the RTO had started at 200 ms and doubled up to 120 s. With `tcp_retries2 = 15` that works out to
924.6 seconds (about 15.4 minutes), a lower bound; a path with a larger RTT takes longer, which is
why tcp(7) quotes 13 to 30 minutes.

On every timeout Linux also picks a new hash for the flow (for IPv6 that changes the flow label,
which can move the flow onto a different equal-cost path), and after `tcp_retries1 = 3` timeouts it
asks the IP layer to look the route up again.

**Per-socket overrides.** An application can set `TCP_USER_TIMEOUT` (RFC 5482): the most time
unacknowledged data may sit before the connection is aborted. An application that must notice a dead
peer in seconds can set it, rather than rely on the global 15 minutes. A route can also carry its
own floor: `ip route change … rto_min 50ms`.

**`backoff` in `ss`.** While a connection is in timeout, `ss -ti` shows `backoff:N`, the number of
doublings so far, and `rto` shows the current, doubled value. Both reset as soon as an ACK for new
data arrives.

</details>

For the broader overview of sequence numbers and reliability, see `tcp-primer`.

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

Each segment's range is `first:next`. `tcpdump` shows relative numbers, starting at 1, unless you
pass `-S`. Every segment starts at the exact byte where the previous one ended.

Ten segments left back to back. That is Linux's initial congestion window of 10 segments, explored
in `tcp-congestion-control`. Then `client` waited one 40 ms RTT for `server`'s first ACK
(`ack 1449`).

```show
title: Ten segments, then wait one round trip
text: Simulated, from the capture above. Step through a new connection's first burst.
simplifies: Four of the ten segments are drawn; the capture shows all ten.
simulate:
  - caption: A new connection may send 10 segments before any ACK, Linux's initial congestion window. client sends bytes 1 to 14,480 back to back, each segment starting where the last one ended.
    send:
      - {path: [client, r1, r2, server], label: "seq 1:1449", color: "#e8590c"}
      - {path: [client, r1, r2, server], label: "seq 1449:2897", color: "#e8590c", at: 0.3}
      - {path: [client, r1, r2, server], label: "…", color: "#e8590c", at: 0.6}
      - {path: [client, r1, r2, server], label: "seq 13033:14481", color: "#e8590c", at: 0.9}
    ports: {client:eth1: {text: cwnd 10 · waiting, tone: warn}}
  - caption: client must now wait. One round trip, about 40 ms, after the first segment left, server's first ACK arrives, ack 1449.
    send:
      - {path: [server, r2, r1, client], label: ack 1449, color: "#c2255c"}
  - caption: Each ACK frees room for more, so client sends the rest of the 20 KB.
    send:
      - {path: [client, r1, r2, server], label: "seq 14481:…", color: "#e8590c"}
    ports: {client:eth1: null}
```

```quiz
question: "A segment shows `seq 12537:13985, length 1448`. What does server's ACK say once it has that segment and everything before it?"
choices:
  - text: "ack 13985"
    correct: true
    why: "13985 is the next byte server expects; the range `first:next` already names it."
  - text: "ack 13984"
    why: "That is the last byte received. An ACK names the next byte wanted, one higher."
  - text: "ack 10, because it was the tenth segment"
    why: "TCP counts bytes, never segments."
```

## How long to wait before resending

`ss -ti` shows TCP's live RTT and RTO for any established connection. Start a trickle of one line
every half second, then look at it:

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

**Predict:** the trickle has one segment in flight and an RTO of about 240 ms. The blackout lasts
six seconds. How many times will `client` resend before a copy gets through, and which `nstat`
counter will count each kind of resend?

**Task 1.** With the trickle still running, start a capture on `client`, then black out the WAN on
`r1` for six seconds.

Keep this card open while you run the commands below, to watch `client`'s resends live.
**Simulate** steps through what you should see.

```show
title: "A dead link: one probe, then doubling timeouts"
text: "Simulated, from the capture below. client keeps resending the same 6 bytes, and the gaps double. Live: run Task 1 while the card runs."
live:
  link: client:eth1
  filter: tcp port 9000
simulate:
  - caption: "r1 drops everything egressing eth2. client's next 6-byte line, seq 31:37, dies on the WAN, so no ACK comes back."
    links: {r1:eth2: down}
    send:
      - {path: [client, r1, r2], label: "seq 31:37", color: "#e8590c", drop: "loss 100%", pdu: {proto: TCP data, Source IP: "192.168.1.10", Destination IP: "192.168.2.10", Dst port: "9000", Seq: "31:37"}, tag: [Seq]}
  - caption: "About 0.25 s later client sends a tail loss probe: the same bytes again, hoping to draw an ACK before declaring a full timeout. It's dropped too."
    send:
      - {path: [client, r1, r2], label: "probe +0.25 s", color: "#c92a2a", drop: "loss 100%"}
  - caption: "The retransmission timeout (RTO, about 242 ms) expires 0.25 s after that, and client resends. Each time it fails, the RTO doubles."
    send:
      - {path: [client, r1, r2], label: "RTO +0.25 s", color: "#c92a2a", drop: "loss 100%"}
  - caption: "Exponential backoff: the next resends wait 0.5 s, then 1 s, then 2 s, so a dead path isn't flooded with copies."
    send:
      - {path: [client, r1, r2], label: "RTO +0.5 s", color: "#c92a2a", drop: "loss 100%"}
      - {path: [client, r1, r2], label: "RTO +1 s", color: "#c92a2a", at: 1.2, drop: "loss 100%"}
      - {path: [client, r1, r2], label: "RTO +2 s", color: "#c92a2a", at: 2.4, drop: "loss 100%"}
```

```bash on:client
nstat -n
timeout 10 tcpdump -l -n -i eth1 'tcp port 9000 and src 192.168.1.10' &
```

`nstat -n` resets the counters you read at the end. The kernel's counters only ever go up, from
the moment the container started, so a second blackout would add to the first one's numbers.

- `nstat -n` prints nothing. It saves every counter's current value in a history file.
- A later `nstat` without `-a` prints only how much each counter grew since that save, and saves
  again.
- `-z` keeps the counters that didn't move.

Now black out the WAN on `r1` for six seconds, then read the two counters on `client`:

```bash on:r1
tc qdisc change dev eth2 root netem delay 20ms rate 10mbit limit 200 loss 100%
sleep 6
tc qdisc change dev eth2 root netem delay 20ms rate 10mbit limit 200
```

```bash on:client
nstat -z TcpExtTCPLossProbes TcpExtTCPTimeouts
```

```vendors
ios-xe:
  cmd: |
    ! per session: round-trip estimate, RTO and retransmission counts
    show tcp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/command/iap-cr-book/iap-s3.html
junos:
  cmd: |
    # system-wide TCP counters, retransmit timeouts among them
    show system statistics tcp
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.1/topics/reference/command-summary/show-system-statistics-tcp.html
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

The same sequence as a diagram, and stepped through with the timer:

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C-xS: Data segment (link blackholed)
  Note over C: Probe timeout (PTO) fires (+0.25 s)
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

```show
title: Backoff on a dead link
text: Simulated. Step through the RTO doubling while the WAN drops everything.
tables:
  "client: timer":
    columns: [event, waited, next RTO]
    rows: []
simulate:
  - caption: client sends a segment just as the link dies. Nothing comes back.
    links: {r1:eth2: down}
    send:
      - {path: [client, r1, r2], label: data, color: "#e8590c", drop: link down}
    ports: {client:eth1: {text: "RTO 0.25 s", tone: warn}}
  - caption: The timer expires and client resends the oldest unacknowledged segment, then doubles the RTO.
    send:
      - {path: [client, r1], label: resend 1, color: "#c92a2a", drop: link down}
    tables: {"client: timer": {set: [[timeout 1, 0.25 s, 0.5 s]]}}
    ports: {client:eth1: {text: "RTO 0.5 s", tone: warn}}
  - caption: Still nothing, so it waits twice as long and tries again, and again doubles.
    send:
      - {path: [client, r1], label: resend 2, color: "#c92a2a", drop: link down}
    tables: {"client: timer": {set: [[timeout 2, 0.5 s, 1 s]]}}
    ports: {client:eth1: {text: "RTO 1 s", tone: warn}}
  - caption: The gaps keep doubling up to 120 seconds. After 15 timeouts in a row, about 13 to 30 minutes, Linux gives up and aborts the connection.
    tables: {"client: timer": {set: [[timeout 3+, "1 s, 2 s, 4 s…", up to 120 s]]}}
```

Look at both the timestamps and the `nstat` counters:

- `TcpExtTCPLossProbes` counts the first resend, at `+0.25 s`. That was a **Tail Loss Probe**: it
  tries to draw an ACK before TCP declares a full timeout.
- `TcpExtTCPTimeouts` counts the real RTO expirations that followed. Each waited **twice** as long
  as the one before: `0.25 s → 0.5 s → 1.0 s → 2.0 s`, then `4.0 s`.

The capture stops before that last one. About 4 s after the `+2.0 s` resend, the link is back. A
fifth timeout resends `31:37` once more, and this copy gets through. So `nstat` reads
`TcpExtTCPLossProbes 1` and `TcpExtTCPTimeouts 5`. In our run the resends were 0.25, 0.25, 0.49,
0.98, 1.98 and 3.91 s apart.

We repeated the blackout on one connection after another, with `nstat -n` before each. Every time
it read 1 and 5, while `nstat -a`'s running totals had reached 4 and 20.

**Why the new lines waited.** While `seq 31:37` stayed unacknowledged, every new `hello\n` line
piled up in `client`'s send buffer, because TCP delivers in order. Once `r1` restored the link, the
next resend crossed and `server` acknowledged it. The RTO went back to about 242 ms, and all the
queued bytes left in one burst.

```show
title: What Task 1 captured
text: Step through the six-second blackout and the recovery, with the gaps the capture measured.
simplifies: The routers are left out; each resend is drawn from client to server and stops where r1 drops it. The last resend's gap, 3.91 s, is from the run the counters come from, after the capture ended.
scene:
  - type: ladder
    parties: [client, server]
    from: "tcp-reliability-timeout Task 1, tcpdump and nstat on client (README output)"
  - type: table
tables:
  "client: nstat":
    columns: [counter, value]
    rows:
      - [probes (TcpExtTCPLossProbes), "0"]
      - [timeouts (TcpExtTCPTimeouts), "0"]
simulate:
  - caption: r1 drops everything leaving eth2. client's last segment before the blackout, seq 31:37, dies on the WAN.
    send: [{from: client, to: server, label: "bytes 31:37", time: "17:17:39.575", drop: lost}]
  - caption: A quarter of a second later a tail loss probe (TLP) resends it, hoping to draw an ACK before a full timeout.
    send: [{from: client, to: server, label: probe, time: "+0.25 s", drop: lost}]
    tables: {"client: nstat": {set: [[probes (TcpExtTCPLossProbes), "1"]]}}
  - caption: The first real retransmission timeout (RTO) fires 0.25 s after the probe, and the timer doubles.
    send: [{from: client, to: server, label: retry 1, time: "+0.25 s", drop: lost}]
    tables: {"client: nstat": {set: [[timeouts (TcpExtTCPTimeouts), "1"]]}}
  - caption: Each wait is twice the one before. New hello lines pile up in client's send buffer behind the missing bytes.
    send:
      - {from: client, to: server, label: retry 2, time: "+0.5 s", drop: lost}
      - {from: client, to: server, label: retry 3, time: "+1.0 s", drop: lost}
      - {from: client, to: server, label: retry 4, time: "+2.0 s", drop: lost}
    tables: {"client: nstat": {set: [[timeouts (TcpExtTCPTimeouts), "4"]]}}
  - caption: r1's loss rule is removed during the next wait. The fifth timeout's resend crosses, server acknowledges it, and the queued lines leave in one burst.
    send:
      - {from: client, to: server, label: retry 5, time: "+3.91 s"}
      - {from: server, to: client, label: got it (ACK)}
    tables: {"client: nstat": {set: [[timeouts (TcpExtTCPTimeouts), "5"]]}}
```

<details class="deeper"><summary>Going deeper: why Linux's timer is 200 ms, and when the probe fires</summary>

RFC 6298 §2.4 asks for an RTO of at least 1 second, a deliberately cautious floor. On a path like
this one it would stall a connection far longer than needed, so Linux uses
`SRTT + max(4 × RTTVAR, 200 ms)`. The kernel source gives no reason for 200 ms. It is the same
value as the longest time a Linux receiver may delay an ACK (`TCP_DELACK_MAX`). With the timestamps option, every ACK is an RTT sample, even for a resent segment.

The probe timeout (PTO) that sent the first resend at +0.25 s comes from RFC 8985 §7.2. Normally it
is 2 × SRTT. With only one segment in flight, as with the trickle, the receiver may be holding a
delayed ACK, so the RFC adds an allowance for it; Linux 6.8 adds its minimum RTO, 200 ms, giving 2 ×
SRTT + 200 ms (about 284 ms with the ~42 ms SRTT here).

Then it caps the PTO at the time left on the RTO, about 242 ms here. That cap is why the probe and
the first timeout are both about 0.25 s apart.

</details>

<details class="deeper"><summary>Going deeper: what a timeout costs, and spotting a false one</summary>

A timeout costs far more than the wait. After an RTO, RFC 5681 §3.1 has the sender set its
slow-start threshold to half the data in flight (at least two segments). It sets its **congestion
window to one segment**. Then it rebuilds the window with slow start, one round trip at a time.

Take a bulk transfer with 100 segments in flight. It drops to 1, and the threshold is now 50. Slow
start needs about six round trips (1, 2, 4, 8, 16, 32, 50) to reach 50 segments. After that the
window grows only one segment per round trip. That is why fast retransmit and Recent Acknowledgment
with Tail Loss Probe (RACK-TLP) matter so much: they avoid the RTO.

Sometimes the timeout was wrong. The segment wasn't lost, only delayed, for example by a sudden
queue on a radio link. **Forward RTO-Recovery (F-RTO)**, RFC 5682, detects this. After the timeout
resend, the sender sends two *new* segments instead of more old ones. If the ACKs that come back
acknowledge data that was never resent, the original segments must have arrived. The timeout was
spurious, and the congestion window is restored. Linux enables it by default
(`net.ipv4.tcp_frto = 2`) and counts hits in `TcpExtTCPSpuriousRTOs`.

</details>

```quiz
question: "`ss -ti` shows `rtt:41.991/6.579` and `rto:242`. Why isn't the RTO the RFC's 42 + 4 × 6.6 ≈ 68 ms?"
choices:
  - text: "Linux uses max(4 × RTTVAR, 200 ms), so a 42 ms path gets 42 + 200 = 242 ms"
    correct: true
    why: "The 200 ms floor avoids resending segments that are only delayed, at the cost of reacting a bit slower on very short paths."
  - text: "The RTO always starts at 242 ms and never changes"
    why: "It follows SRTT; on a 200 ms path it would be about 400 ms."
  - text: "Linux uses the RFC's 1-second floor and the value shown is per 4 segments"
    why: "Linux deliberately ignores RFC 6298's 1-second floor; 242 is milliseconds for this connection."
```

```quiz
question: "During the blackout, why are the resends spaced 0.25, 0.5, 1 and 2 seconds apart instead of every 0.25 s?"
choices:
  - text: "Each timeout doubles the RTO, so a sender doesn't hammer a dead or congested link"
    correct: true
    why: "Exponential backoff: if the path is overloaded, resending faster would only make it worse."
  - text: "The RTT measurements grew as the link got slower"
    why: "No ACKs came back, so there were no new RTT samples; the doubling is the backoff rule itself."
  - text: "r1's netem rule delays each resend more than the last"
    why: "The rule drops everything; the spacing comes from client's timer."
```

```quiz
question: "While `seq 31:37` was unacknowledged, client's application kept writing `hello` lines. Why didn't they go out?"
choices:
  - text: "After a timeout TCP resends only the oldest missing bytes until they are acknowledged, so newer bytes wait in the send buffer"
    correct: true
    why: "The connection is stuck behind the oldest lost bytes; on recovery the buffered lines flushed in one burst."
  - text: "The application stopped while the link was down"
    why: "The `while` loop kept writing; the bytes piled up in the send buffer."
  - text: "They were sent and lost too, then resent"
    why: "The capture shows only `seq 31:37` resent; nothing newer left client during the blackout."
```

## Summary

- TCP numbers bytes, not packets. An ACK names the next byte the receiver expects, so one ACK covers
  every byte before it and a lost ACK usually costs nothing.
- The sender keeps unacknowledged data and runs one timer on the oldest segment. If the timer
  expires, that segment is sent again.
- The timeout is built from two measurements: a smoothed average of the round trip, and how much the
  samples vary. A steady path gets a tight timer, and a jittery one gets a margin.
- Linux never adds less than 200 ms to the average. That is why you read a timeout of 242 ms on a 42
  ms path.
- Each timeout doubles the wait, so a dead or overloaded path isn't flooded with copies. The cost is
  that recovery can lag behind the repair of the link.
- You blacked out the WAN for six seconds and saw one tail loss probe and then five timeouts, each
  waiting about twice as long as the last.
- New lines waited in the send buffer behind the missing bytes, and left in one burst once the
  resend got through.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Sequence number | The number of a segment's first payload byte | Byte-stream numbering and cumulative ACKs |
| Cumulative ACK | An acknowledgment that names the next byte expected and confirms every byte before it | Byte-stream numbering and cumulative ACKs |
| Round-trip time (RTT) sample | One measurement of the time from sending a segment to its acknowledgment | Estimating round-trip time and computing the RTO |
| Smoothed round-trip time (SRTT) | A moving average in which each new sample counts one eighth | Estimating round-trip time and computing the RTO |
| Round-trip time variation (RTTVAR) | How far the samples swing from the average | Estimating round-trip time and computing the RTO |
| Retransmission timeout (RTO) | How long the sender waits for an ACK before it resends the oldest segment | Estimating round-trip time and computing the RTO |
| Karn's algorithm | Skipping the sample from a segment that was sent twice | Estimating round-trip time and computing the RTO |
| Exponential backoff | Doubling the timeout each time it expires | Exponential backoff and Linux's 200 ms floor |
| Tail Loss Probe (TLP) | One resend before the first timeout, to draw an ACK | Exponential backoff and Linux's 200 ms floor |

## Verify

```console
labctl check tcp-reliability-timeout
```

## Security lens

- An attacker who sends short bursts of traffic that overflow a queue, repeated at the sender's minimum
  RTO, can keep a TCP connection crawling while the attacker's average rate stays low. This is the
  low-rate "shrew" attack (Kuzmanovic and Knightly, SIGCOMM 2003).
- Notice it: `TcpExtTCPTimeouts` climbing in `nstat`, or `backoff:` above 0 in `ss -ti`, on a link
  whose average loss looks small.
- Stop it: find and remove whatever drops the packets. The paper also studies randomizing the
  timeout, which makes the attack's timing harder to hit.

## Further consideration

1. In a data center a round trip takes 50 µs. What does one 200 ms timeout cost a connection there,
   and what would you change?
2. Why does the RTO double, rather than stay at its value, while the link stays dead?

## Reference

- [RFC 9293 §3.4](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.4): sequence numbers and cumulative ACKs
- [RFC 6298 §2](https://www.rfc-editor.org/rfc/rfc6298.html#section-2): SRTT, RTTVAR and the RTO, the update order (§2.3), the 1-second floor (§2.4) and the 60-second cap (§2.5); §5.5 backing off the timer
- [RFC 7323 §4](https://www.rfc-editor.org/rfc/rfc7323.html#section-4): RTT measurement with timestamps
- [Kuzmanovic and Knightly, "Low-Rate TCP-Targeted Denial of Service Attacks", SIGCOMM 2003](http://www.cs.northwestern.edu/~akuzma/rice/doc/shrew.pdf): the shrew attack and randomized timeouts (Security lens)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): delay, rate and loss
- [RFC 5681 §3.1](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.1): the congestion window after a timeout
- [RFC 5682](https://www.rfc-editor.org/rfc/rfc5682.html): F-RTO, detecting spurious timeouts
- [RFC 8985 §7](https://www.rfc-editor.org/rfc/rfc8985.html#section-7): the tail loss probe and its timeout
- [RFC 5482](https://www.rfc-editor.org/rfc/rfc5482.html): the TCP user timeout option
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_retries1`, `tcp_retries2`, `tcp_frto`
- [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html): `tcp_retries2` "approximately between 13 to 30 minutes", `TCP_USER_TIMEOUT`
- [Linux `net/ipv4/tcp_timer.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_timer.c?h=v6.8): new flow hash on each timeout, route re-check after `tcp_retries1`, the 924.6 s model timeout
- [Linux `net/ipv4/tcp_output.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_output.c?h=v6.8) (`tcp_schedule_loss_probe()`): PTO = 2 × SRTT, plus the minimum RTO with one segment in flight, capped at the RTO
- [Linux `include/net/tcp.h`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h?h=v6.8): `TCP_RTO_MIN` and `TCP_DELACK_MAX`, both 200 ms
- [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): `-n` updates the history without printing, a plain call prints the increments since the last one, `-a` absolute values, `-z` zeros, `-s` leaves the history alone
- Live output from this lab (Dec 11 2026): three blackouts on fresh connections, each after `nstat -n` (1 loss probe and 5 timeouts each time; `nstat -a` totals 4 and 20)
- V. Jacobson (Lawrence Berkeley Laboratory) and M. Karels (University of California at Berkeley), ["Congestion Avoidance and Control"](https://ee.lbl.gov/papers/congavoid.pdf), SIGCOMM 1988, slightly revised: why a fixed factor on the average fails under load, the variation estimate, and exponential backoff (Going deeper: who showed the timer failed)
- P. Karn and C. Partridge, "Improving Round-Trip Time Estimates in Reliable Transport Protocols", SIGCOMM 87, cited as [KP87] in [RFC 6298 §3](https://www.rfc-editor.org/rfc/rfc6298.html#section-3): Karn's algorithm, skipping samples from resent segments (Going deeper: who showed the timer failed)
- [RFC 6298 §2](https://www.rfc-editor.org/rfc/rfc6298.html#section-2): rule 2.4, why the 1-second floor is conservative
