# Fast retransmit and duplicate ACKs

## Introduction

**The problem.** In `tcp-reliability-timeout` you saw how cumulative acknowledgments (ACKs) and the retransmission
timeout (RTO) recover from a blackout (`tcp-primer` has the overview). Waiting 200 ms or more for
every dropped packet would crush throughput on a busy link. So the Transmission Control Protocol (TCP) uses the ACKs that do arrive as
an early warning.

**Where it came from.** Like much of TCP's loss recovery, this was code before it was a standard: it shipped in Berkeley Unix years before a Request for Comments (RFC) wrote it down. The fold under *Fast recovery came
second* has the dates.

**Where this lab fits.** This is the second of three labs in the reliability series. It follows
`tcp-reliability-timeout`, where only the timer could recover, and comes before
`tcp-reliability-sack-rack`, which repairs several losses in one round trip.

## Before you start

- `tcp-reliability-timeout`: cumulative acknowledgments, and the retransmission timeout, which
  resends data when no acknowledgment comes back.
- The primer earlier in this module: the congestion window, and slow start, which rebuilds that
  window from one segment after a timeout.

## Scenario

On Linux a timeout costs at least 200 ms and stops the flow, which is fine for a rare blackout but far too slow
for a link that loses a packet every second. In this lab the Wide Area Network (WAN) link starts
losing 2% of what `r1` sends, and you'll watch the Transmission Control Protocol (TCP) find and fill
each gap without waiting for the timer.

## Concepts for this lab

### Duplicate ACKs and the rule of three

**The problem.** Say segment 6 arrives while segment 5 is missing. The receiver **cannot** move its
cumulative ACK past the gap. So, per Request for Comments (RFC) 5681 §3.2, it sends a **duplicate
ACK** at once, with no delayed-ACK wait. It repeats the sequence number of the missing byte: "I
still want 5." (For in-order data a receiver may hold an ACK back for a moment; the Nagle lab covers
that.)

**What counts as a duplicate.** RFC 5681 §2 defines it from the sender's side. An incoming ACK
counts only if all five hold:

- (a) the sender has data outstanding;
- (b) the ACK carries no data;
- (c) the synchronize (SYN) and finish (FIN) flags are both off;
- (d) its acknowledgment number equals the highest one already received;
- (e) its advertised window is the same as in the previous ACK.

Condition (e) matters in practice. A receiver that only opens its window sends an ACK with the same
number but a new window, a *window update*. That must not count towards fast retransmit.

This is a duplicate ACK `server` sends while segment 5 is missing:

```figure
type: header
title: A duplicate ACK from server to client, asking again for segment 5
note: "TCP header layout from RFC 9293 §3.1; what makes it a duplicate from RFC 5681 §2."
fields:
  - {name: Source Port, bits: 16, value: 5201}
  - {name: Destination Port, bits: 16, about: "client's ephemeral port"}
  - {name: Sequence Number, bits: 32, about: "server sends no data, so this doesn't move"}
  - {name: Acknowledgment Number, bits: 32, value: "first byte of segment 5", highlight: true, about: "the same as the last ACK: condition (d)"}
  - {name: Data Offset, short: Off, bits: 4}
  - {name: Reserved, short: Rsv, bits: 4}
  - {name: Control Bits, short: Flags, bits: 8, value: ACK, about: "no SYN or FIN: condition (c)"}
  - {name: Window, bits: 16, value: "unchanged", highlight: true, about: "the same as the last ACK: condition (e)"}
  - {name: Checksum, bits: 16}
  - {name: Urgent Pointer, short: Urgent, bits: 16}
  - {name: Options, bytes: var, about: "timestamps, and SACK blocks naming the segments that did arrive"}
```

Nothing follows the header: no data, condition (b). Linux negotiates Selective Acknowledgment
(SACK) by default. Then the options also list the blocks that arrived after the hole. RFC 5681 §2
lets a SACK sender count an ACK as a duplicate when it brings new SACK information. The next lab
reads those blocks.

**The rule of three.** How many duplicates should the sender believe?

- **1 or 2 duplicate ACKs** might only mean packets were slightly reordered across parallel paths.
- **3 duplicate ACKs in a row** (4 identical ACKs in all: the original plus 3 repeats) are strong
  evidence. The missing segment was dropped, while later segments got through.

So on the third duplicate the sender does a **fast retransmit**: it resends the missing segment at
once, without waiting for the RTO timer.

At the same time it enters **fast recovery**. It cuts its congestion window (`cwnd`) only part way,
not all the way to 1 segment as an RTO would. The duplicate ACKs prove that packets are still
getting through. How far depends on the congestion control algorithm: classic Reno halves the
window, and CUBIC, Linux's default, cuts it to 70%.

**Why three?** It is a judgment, not a calculation. A duplicate ACK looks the same whether a segment
was lost or only overtaken by another. RFC 2001 (1997) assumes that simple reordering produces one
or two duplicates before the late segment arrives and settles the matter. Three or more in a row it
calls a strong indication of loss ([RFC 2001 §3](https://www.rfc-editor.org/rfc/rfc2001.html#section-3)).
RFC 5681 §3.2 notes that reordering is "not a rare event along some network paths", so a lower number
would risk resending segments that were only late.

**Fast recovery came second.** The first fast retransmit dropped back to slow start after each
repair. Fast recovery is the gentler response added later ([RFC 2001
§4](https://www.rfc-editor.org/rfc/rfc2001.html#section-4); the fold below has the dates).

<details class="deeper"><summary>Going deeper: code first, standard later</summary>

Fast retransmit first shipped in the Tahoe release of the 4.3
Berkeley Software Distribution (BSD). Van Jacobson proposed a gentler response than slow start on a
mailing list in April 1990. Fast recovery appeared in the 4.3BSD Reno release. W. Richard Stevens
wrote both down as a Standards Track RFC only in January 1997 ([RFC 2001
§4](https://www.rfc-editor.org/rfc/rfc2001.html#section-4)).

</details>

<details class="deeper"><summary>Going deeper: fast recovery step by step, as RFC 5681 writes it</summary>

RFC 5681 §3.2 gives the classic ("Reno") recipe. Call the number of bytes in flight *FlightSize* and
the segment size *SMSS* (sender maximum segment size).

1. On the third duplicate ACK, set the slow-start threshold `ssthresh = max(FlightSize / 2, 2 × SMSS)`.
2. Resend the missing segment, and set `cwnd = ssthresh + 3 × SMSS`. The three extra segments stand
   for the three segments that have left the network (they caused the duplicate ACKs).
3. For every further duplicate ACK, add one SMSS to `cwnd`. Each one means another segment has left
   the network, so one new segment may go out to keep the pipe full ("window inflation").
4. When an ACK finally acknowledges new data, set `cwnd = ssthresh` ("deflation") and leave fast
   recovery.

Worked example with 40 segments in flight: ssthresh becomes 20; cwnd jumps to 23 and grows with each
duplicate ACK while the repair is in progress; once the resend is acknowledged, cwnd is 20 and
congestion avoidance resumes.

Plain Reno stumbles when **two** segments are lost in one window: the first new ACK after the
resend only covers up to the second hole (a "partial ACK"), and Reno leaves recovery too early.
NewReno (RFC 6582) stays in recovery until everything that was in flight at the start is
acknowledged, resending one hole per round trip. SACK (next lab) repairs all holes at once.

</details>

<details class="deeper"><summary>Going deeper: what Linux actually does instead of "three"</summary>

Linux follows the idea, not the letter:

- **The threshold adapts.** `net.ipv4.tcp_reordering` (3) is only the starting value. When Linux sees
  data delivered out of order (a higher segment SACKed or acknowledged before a lower one that was
  never retransmitted), it raises that connection's threshold to the distance it saw, up to
  `tcp_max_reordering` (300).
  `ss -ti` shows the current value as `reordering:N` once it differs from 3.
- **Time beats counting.** With SACK on, current Linux detects loss with Recent Acknowledgment
  (RACK); the kernel documentation says RACK is now its only loss-detection algorithm. RACK declares
  a segment lost once a segment sent *after* it has been acknowledged and a short reordering window
  has passed. The window starts at a quarter of the minimum round-trip time and grows when duplicate
  SACKs show it was too small, up to the smoothed round-trip time (RFC 8985 §6.2, Step 4). The next
  lab covers it.
- **No inflation.** Instead of inflating and deflating cwnd, Linux uses Proportional Rate Reduction
  (PRR, RFC 6937): during recovery it sends new data in proportion to the data that leaves the
  network, about one new segment for every two delivered with Reno's halving, about seven for every
  ten with CUBIC's 70%, so the cut is spread smoothly across the round trip rather than causing a
  pause followed by a burst.

</details>

```show
title: Fast recovery trims, a timeout starts over
text: Simulated. Step through the same loss repaired two ways, and what each does to client's congestion window.
simplifies: Windows are in segments, and many ACKs are folded into each step.
tables:
  "client: congestion window (segments)":
    columns: [case, cwnd]
    rows:
      - [before the loss, "40"]
simulate:
  - caption: client has 40 segments in flight when one is lost on the WAN. The ones behind it keep arriving at server.
    send:
      - {path: [client, r1, r2], label: seg 101, color: "#e8590c", drop: lost on WAN}
      - {path: [client, r1, r2, server], label: "seg 102…140", color: "#e8590c", at: 0.4}
  - caption: Each later segment draws a duplicate ACK. The third one triggers fast retransmit, and client enters fast recovery. It cuts cwnd only part way, to 28 with Linux's default CUBIC (70%; Reno would halve it), because packets are clearly still getting through.
    send:
      - {path: [server, r2, r1, client], label: "dup ACK ×3 want 101", color: "#c2255c"}
      - {path: [client, r1, r2, server], label: seg 101 again, color: "#c92a2a", at: 2.1}
    tables: {"client: congestion window (segments)": {set: [[after fast retransmit, "28"]]}}
  - caption: Had every later segment been lost too, no duplicate ACKs would come back, and only the RTO would notice. A timeout says the path may be dead, so cwnd drops to 1 segment and slow start begins again.
    tables: {"client: congestion window (segments)": {set: [[after an RTO, "1"]]}}
```

### Reading Wireshark's TCP analysis flags and vantage points

Packet decoders like Wireshark and `tshark` power PYITE's **Capture** panel. They rebuild the byte
stream as seen at the **capture point**, and label what looks odd:

- `[TCP Previous segment not captured]`: the decoder saw a jump in sequence numbers. A segment was
  dropped *before* this capture point.
- `[TCP Dup ACK N#K]`: the `K`-th duplicate of the ACK originally seen in frame `N`.
- `[TCP Fast Retransmission]`: a retransmission of exactly the byte the duplicate ACKs ask for,
  seen after at least two duplicate ACKs and less than 20 ms after the last ACK.
- `[TCP Out-Of-Order]`: a segment with a lower sequence number than one already seen. That is how a
  retransmission looks when captured *downstream* of the drop: the decoder never saw the original
  copy.

```show
title: Same resend, two labels
text: Simulated. Step through one drop on r1 and what a capture on each side of it decodes.
start:
  ports:
    client:eth1: {text: capture A, tone: info}
    r1:eth2: {text: capture B, tone: info}
simulate:
  - caption: client sends segment 5; r1's netem rule drops it before it reaches the r1–r2 wire. Capture A on client saw it leave; capture B never saw it.
    send:
      - {path: [client, r1], label: seg 5, color: "#e8590c", drop: netem loss 2%}
  - caption: Segment 6 crosses both capture points. Capture B sees a jump in sequence numbers and labels it Previous segment not captured.
    send:
      - {path: [client, r1, r2, server], label: seg 6, color: "#e8590c"}
    ports: {r1:eth2: {text: "B: prev not captured", tone: warn}}
  - caption: server's duplicate ACKs cross both capture points, labeled Dup ACK on both.
    send:
      - {path: [server, r2, r1, client], label: "Dup ACK want 5 ×3", color: "#c2255c"}
  - caption: client resends segment 5. Capture A saw the first copy, so it labels this Fast Retransmission. Capture B sees it for the first time, after segment 6, so it calls it Out-Of-Order.
    send:
      - {path: [client, r1, r2, server], label: seg 5 again, color: "#c92a2a"}
    ports: {client:eth1: {text: "A: Fast Retrans", tone: ok}, r1:eth2: {text: "B: Out-Of-Order", tone: warn}}
```

## A quicker clue: duplicate ACKs

It is like a reader telling you "I'm still waiting for chapter 5" each time another chapter arrives.
By the third time, you post chapter 5 again without waiting for a deadline.

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C-xS: segment 5 (lost)
  C->>S: segment 6
  S->>C: ack 5 (dup 1)
  C->>S: segment 7
  S->>C: ack 5 (dup 2)
  C->>S: segment 8
  S->>C: ack 5 (dup 3)
  C->>S: segment 5 again
  S->>C: ack 9
```

**Task 1.** Make the WAN lose 2% of the packets `r1` sends towards `r2`:

```bash on:r1
tc qdisc change dev eth2 root netem delay 20ms rate 10mbit limit 200 loss 2%
tc qdisc show dev eth2
```

```show
title: Three duplicate ACKs, then a quick resend
text: "Simulated. Live: start the backup in Task 2 while the card runs."
live:
  link: client:eth1
  filter: tcp port 5201
  match: Dup ACK|Retransmission
simulate:
  - caption: client sends segments 1 to 5. Segment 2 is lost on the WAN.
    send:
      - {path: [client, r1, r2, server], label: "seg 1", color: "#e8590c"}
      - {path: [client, r1, r2], label: "seg 2", color: "#e8590c", drop: "lost on WAN", at: 0.3}
  - caption: Segments 3, 4 and 5 arrive. server can only acknowledge up to the gap, so each ACK asks for segment 2 again.
    send:
      - {path: [client, r1, r2, server], label: "seg 3, 4, 5", color: "#e8590c"}
      - {path: [server, r2, r1, client], label: "ACK: want 2 (x3)", color: "#c2255c", at: 0.9}
  - caption: Three duplicate ACKs are enough of a clue. client resends segment 2 at once, without waiting for its timer.
    send:
      - {path: [client, r1, r2, server], label: "seg 2 again", color: "#c92a2a"}
  - caption: The gap is filled, and server's next ACK covers everything up to segment 5.
    send:
      - {path: [server, r2, r1, client], label: "ACK: want 6", color: "#c2255c"}
```

```show
title: Three duplicate ACKs, in a real capture
text: Step through one lost segment of a short backup, as client's capture saw it.
simplifies: One loss made on purpose (a rule on server drops the 60th data segment once) instead of Task 1's random 2%. Relative sequence numbers; times are when client's capture saw each packet; the routers are left out.
scene:
  type: ladder
  parties: [client, server]
  from: "tcp-reliability, iperf3 3.17 and tcpdump 4.99 on client, kernel 6.8 (throwaway run, Dec 19)"
simulate:
  - caption: client sends the segment at byte 86918. This segment never reaches server; the segments behind it do.
    send:
      - {from: client, to: server, label: "data at 86918", time: "0 ms", drop: lost}
      - {from: client, to: server, label: "88366 on", time: "+0.4 ms"}
  - caption: One round trip later server acknowledges everything before the gap, ack 86918.
    send: [{from: server, to: client, label: "send me 86918 (ack)", time: "+57.4 ms"}]
  - caption: The next segments arrive past the gap, so server can only repeat ack 86918. Each duplicate carries a SACK block that grows by one segment.
    send:
      - {from: server, to: client, label: "repeat 1 (dup ACK), has 88366:89814", time: "+59.5 ms", pdu: {proto: TCP ACK, Ack: "86918", SACK: "88366:89814"}}
      - {from: server, to: client, label: "repeat 2 (dup ACK), has 88366:91262", time: "+60.7 ms", pdu: {proto: TCP ACK, Ack: "86918", SACK: "88366:91262"}}
      - {from: server, to: client, label: "repeat 3 (dup ACK), has 88366:92710", time: "+61.9 ms", pdu: {proto: TCP ACK, Ack: "86918", SACK: "88366:92710"}, new: [SACK]}
  - caption: 16 microseconds after the third duplicate, client resends the missing segment, without waiting for its timer. That is a fast retransmit.
    send: [{from: client, to: server, label: "86918:88366 again", time: "+61.9 ms"}]
    mark: {client: {text: quick resend, tone: warn}}
  - caption: One round trip later the gap is filled and the ACK jumps to 131110, everything sent so far. nstat counted 1 fast retransmit and 0 retransmission timeouts (RTO).
    send: [{from: server, to: client, label: "all in, ack 131110", time: "+103.3 ms"}]
    mark: {client: {text: "1 quick, 0 timed resends", tone: ok}}
```

**Predict:** at the full 5 Mbit/s for 5 seconds `client` would send about 2,000 segments. About how many will be
lost? Will the backup notice?

**Task 2.** Run the backup for five seconds while you watch. Open **Capture** on the `r1`–`r2` link
with the filter `tcp port 5201`.

The first line below, `nstat -n`, resets the three counters. They count everything since the
container started. This lab runs on the same nodes as `tcp-reliability-timeout`, so without the
reset, that lab's blackout and its five timeouts would still be in `TcpExtTCPTimeouts`. On our lab the running total stood
at 25 before the backup started.

`nstat -n` prints nothing; it saves every counter's current value. The plain `nstat` at the end
prints how much each one grew since then (`-z` keeps the ones that didn't). Run the upload here, or
with **Upload 5 s at 5 Mbit/s** in **Tests**, between the two `nstat` lines:

```bash on:client
nstat -n
iperf3 -c 192.168.2.10 -t 5 -b 5M
nstat -z TcpRetransSegs TcpExtTCPFastRetrans TcpExtTCPTimeouts
```

```vendors
ios-xe:
  cmd: |
    ! per session: retransmissions and out-of-order packets
    show tcp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/command/iap-cr-book/iap-s3.html
junos:
  cmd: |
    # system-wide TCP counters: retransmitted packets, duplicate ACKs
    show system statistics tcp
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.1/topics/reference/command-summary/show-system-statistics-tcp.html
sros:
  cmd: |
    # detail adds the router's TCP statistics, retransmissions among them
    show system connections detail
  doc: https://documentation.nokia.com/html/0_add-h-f/93-0070-HTML/7750_SR_OS_System_Basics_Guide/system-CLI-Show-CLI.html
```

### What happened

`iperf3`'s `Retr` column counted dozens of resent segments: roughly 15–45, depending on the random
loss, and 16–28 in our runs. The three `nstat` counters show how they were recovered.

The backup didn't reach 5 Mbit/s either. Our runs moved 1.1–1.9 megabytes (MB), 1.9–3.1 Mbit/s at
the receiver, so about 800–1,400 segments. Each loss also shrinks the congestion window
(`tcp-congestion-control`).

Three of our runs, each after its own `nstat -n`:

| run | `Retr` | `TcpRetransSegs` | `TcpExtTCPFastRetrans` | `TcpExtTCPTimeouts` |
|---|---|---|---|---|
| 1 | 22 | 23 | 23 | 0 |
| 2 | 19 | 20 | 19 | 1 |
| 3 | 23 | 23 | 23 | 0 |

`TcpRetransSegs` can be one more than `Retr`: `Retr` is the upload connection's own count, while
`nstat` counts for the whole of `client`, every connection it has.

- `TcpRetransSegs`: total segments retransmitted for any reason.
- `TcpExtTCPFastRetrans`: segments resent at once by fast retransmit. It rises in step with
  `TcpRetransSegs`, which shows that duplicate ACKs caught the losses.
- `TcpExtTCPTimeouts`: full RTO expirations. It barely moves, because almost every gap was filled in
  one round trip instead of stalling for 240 ms.

**Capture** decodes each packet with Wireshark's engine, and its analysis flags tell the story:

| Flag | What the decoder saw | Here |
|---|---|---|
| `[TCP Previous segment not captured]` | a gap in sequence numbers | a segment `r1` dropped |
| `[TCP Dup ACK 71#3]` | the third repeat of the ACK in packet 71 | `server` asking for the gap |
| `[TCP Fast Retransmission]` | a resend right after duplicate ACKs | `client` filling the gap |
| `[TCP Out-Of-Order]` | a segment older than one already seen | the resend, as seen past the loss |

Where you capture changes the labels. `r1` drops a packet before it reaches the `r1`–`r2` wire, so
a capture on `r1`–`r2` never saw the original and calls the resend "out of order". On `client`, the
capture saw both copies and labels the second one a fast retransmission. When reading someone else's
capture, always ask which side of the loss it was taken on.

```quiz
question: "In Task 2, `TcpExtTCPFastRetrans` rose almost as much as `TcpRetransSegs`, while `TcpExtTCPTimeouts` barely moved. What does that tell you?"
choices:
  - text: "Nearly every loss was found by duplicate ACKs and repaired within about one round trip"
    correct: true
    why: "With a 2% random loss, segments behind each lost one keep arriving and generate duplicate ACKs, so the timer rarely has to fire."
  - text: "The link was losing too little for TCP to notice"
    why: "Dozens of segments were resent; TCP noticed every loss, it just didn't need the timer."
  - text: "The timer fired, but Linux counts those as fast retransmits"
    why: "Timeouts are counted separately in `TcpExtTCPTimeouts`; a fast retransmit is by definition not a timeout."
```

```quiz
question: "Why does the sender wait for three duplicate ACKs, not one, before a fast retransmit?"
choices:
  - text: "One or two duplicates can come from mere reordering; three in a row is strong evidence of a real loss"
    correct: true
    why: "A slightly late segment produces a duplicate or two and then fills the gap; resending on the first duplicate would waste bandwidth and cut cwnd for nothing."
  - text: "server only sends a duplicate ACK for every third segment"
    why: "server sends a duplicate ACK at once for every out-of-order segment, with no delayed-ACK wait."
  - text: "The RTO must be at least three round trips long"
    why: "The RTO is unrelated to the count; fast retransmit is there to beat the timer."
```

```quiz
question: "A colleague's capture, taken on the r1–r2 link, shows `[TCP Out-Of-Order]` resends and no fast retransmissions. Is TCP's fast retransmit broken?"
choices:
  - text: "Yes: a fast retransmission would always be labeled as one"
    why: "The label depends on what the decoder saw. Downstream of the drop it never saw the first copy."
  - text: "No: the capture is downstream of the drop, so the decoder only ever saw the resent copy"
    correct: true
    why: "Taken on client's side of the loss, the same packet is labeled Fast Retransmission. Always ask which side of the loss a capture was taken on."
  - text: "No: Out-Of-Order means the network reordered the packets, so nothing was lost"
    why: "Here it is the resend of a lost segment; the decoder can't tell the difference without seeing the original."
```

<details class="deeper"><summary>Going deeper: receivers that lie about ACKs</summary>

A sender trusts its ACKs, so the receiver can steer it. Savage and colleagues showed in 1999 that a
misbehaving receiver can make a sender go faster than congestion control allows, three ways:

- **ACK division:** acknowledge one segment in many small pieces (ack 1001, 1101, 1201…). Early
  stacks grew cwnd per ACK, so ten ACKs meant ten times the growth. Appropriate Byte Counting (ABC,
  RFC 3465) fixed it by growing cwnd by the amount of data acknowledged. The paper notes that Linux 2.2
  already grew cwnd only when a whole new segment was acknowledged.
- **Duplicate ACK spoofing:** send extra duplicate ACKs to inflate cwnd during fast recovery.
- **Optimistic ACKing:** acknowledge data before it has arrived, shrinking the apparent round-trip time. The
  paper's proposed fix is a nonce the receiver can only echo if it really got the segment.

Counting what was acknowledged, not how many ACKs arrived, takes away the gain from ACK division.

</details>

## Summary

- When a segment is missing, the receiver answers every later segment with an ACK that repeats the
  same number. These duplicate ACKs tell the sender about the gap.
- One or two duplicates may only mean that packets were reordered. Three in a row are strong
  evidence that the segment was lost.
- On the third duplicate the sender resends the missing segment at once, without waiting for the
  retransmission timeout. That is fast retransmit.
- Fast recovery then cuts the congestion window only part way, because the duplicates prove that
  packets are still getting through. A timeout would cut it to one segment.
- You made the WAN lose 2% of packets and compared the counters. Nearly every resend was a fast
  retransmit, and the timeout counter barely moved.
- The losses still had a price: the upload ran at 1.9 to 3.1 Mbit/s instead of 5.
- An analysis flag describes what the decoder saw at the capture point. The same resend is labeled a
  fast retransmission before the loss and out of order after it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Duplicate ACK | An ACK without data that repeats the highest number already acknowledged, with the same window | Duplicate ACKs and the rule of three |
| Rule of three | Three duplicate ACKs in a row are treated as a lost segment | Duplicate ACKs and the rule of three |
| Fast retransmit | Resending the missing segment on the third duplicate, without waiting for the timer | Duplicate ACKs and the rule of three |
| Fast recovery | Cutting the congestion window part way after a fast retransmit, not to one segment | Duplicate ACKs and the rule of three |
| Window update | An ACK with the same number but a new window; it does not count as a duplicate | Duplicate ACKs and the rule of three |
| Capture point | Where on the path a capture was taken, which decides how a resend is labeled | Reading Wireshark's TCP analysis flags and vantage points |
| Previous segment not captured | The decoder saw a jump in sequence numbers: a segment is missing at this point | Reading Wireshark's TCP analysis flags and vantage points |
| Out-of-order segment | A segment with a lower number than one already seen, which is how a resend looks past the loss | Reading Wireshark's TCP analysis flags and vantage points |

## Verify

```console
labctl check tcp-reliability-fast-retransmit
```

## Security lens

- Duplicate ACKs make a sender resend and slow down. An attacker on the path who can inject a few
  fake ones can make a connection resend and slow down at will.
- Notice it: duplicate ACKs in a capture with no gap in the data before them, or `TcpExtTCPFastRetrans`
  rising on a clean link.
- Stop it: an attacker needs the connection's four numbers (addresses and ports) and sequence numbers
  that fit its windows. Someone on the path sees them; an attacker off the path has to guess, and
  RFC 5961 describes such blind in-window attacks on other TCP segments. Encryption with Transport Layer
  Security (TLS) protects the data, but not these headers.

## Further consideration

1. A Wi-Fi link reorders packets by a few positions now and then. What does the three-duplicate rule
   do on it, and how would you notice from a capture?
2. Why wait for three duplicates and not one? What would one cost, and what would five cost?

## Reference

- [RFC 5681 §2](https://www.rfc-editor.org/rfc/rfc5681.html#section-2): the five conditions (a)–(e) for a duplicate ACK, and the SACK alternative
- [RFC 5681 §3.2](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.2): fast retransmit and fast recovery, step by step
- [RFC 9293 §3.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.1): TCP header layout
- [RFC 8985 §6.2](https://www.rfc-editor.org/rfc/rfc8985.html#section-6.2): RACK's reordering window (min RTT / 4, adapted with DSACK up to SRTT)
- [RFC 5961](https://www.rfc-editor.org/rfc/rfc5961.html): blind in-window attacks on TCP
- [Linux net/ipv4/tcp_input.c v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_input.c?h=v6.8) (tcp_check_sack_reordering()): when Linux raises the reordering threshold
- [Linux include/net/tcp.h v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h?h=v6.8): TCP_RTO_MIN is HZ/5, 200 ms
- [iproute2 ss.c](https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/tree/misc/ss.c): prints reordering:N only when N is not 3
- [RFC 6582](https://www.rfc-editor.org/rfc/rfc6582.html): NewReno and partial ACKs
- [RFC 6937](https://www.rfc-editor.org/rfc/rfc6937.html): Proportional Rate Reduction
- [RFC 3465](https://www.rfc-editor.org/rfc/rfc3465.html): Appropriate Byte Counting
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_sack` (on by default), `tcp_reordering`, `tcp_max_reordering`, `tcp_recovery` ("RACK is the only supported loss detection algorithm")
- [Wireshark User's Guide: TCP Analysis](https://www.wireshark.org/docs/wsug_html_chunked/ChAdvTCPAnalysis.html): the analysis flags, and the exact conditions for "TCP Fast Retransmission"
- Savage, Cardwell, Wetherall and Anderson, ["TCP Congestion Control with a Misbehaving Receiver"](https://cseweb.ucsd.edu/~savage/papers/CCR99.pdf), ACM Computer Communication Review 29(5), 1999: ACK division, duplicate ACK spoofing, optimistic ACKing, the nonce fix, Linux 2.2
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): random loss
- [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): `-n` updates the history without printing, a plain call prints the increments since the last one, `-a` absolute values, `-z` zeros, `-s` leaves the history alone
- Live output from this lab (Dec 11 2026): three 5-second backups after `tcp-reliability-timeout`, each after `nstat -n` (the table above); `TcpExtTCPTimeouts` stood at 25 before them
- W. R. Stevens, ["TCP Slow Start, Congestion Avoidance, Fast Retransmit, and Fast Recovery Algorithms" (RFC 2001)](https://www.rfc-editor.org/rfc/rfc2001.html), January 1997 (Going deeper: code first, standard later): §3 why the sender waits for three duplicates; §4 the 4.3BSD Tahoe and Reno releases and Jacobson's 1990 proposal
