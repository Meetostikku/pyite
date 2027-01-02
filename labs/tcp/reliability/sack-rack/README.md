# SACK and RACK-TLP

## Introduction

**The problem.** In `tcp-reliability-fast-retransmit` you saw duplicate acknowledgments (ACKs) trigger a fast retransmit of one missing
segment (`tcp-primer` has the overview). That works well for a single lost packet. It breaks down in
two cases: two or more segments lost in the same window, and the very last segment of a burst
lost.

**Where it came from.** The first answer, selective acknowledgments, took eight years to become a
standard; the fold under *Two design choices* tells why. The second is recent. **RACK-TLP, 2021.** It came from a team at Google (Yuchung Cheng, Neal Cardwell, Nandita Dukkipati
and Priyaranjan Jha) and became a standard in February 2021 ([Request for Comments (RFC)
8985](https://www.rfc-editor.org/rfc/rfc8985.html)).

**Where this lab fits.** This is the last of three labs in the reliability series, after
`tcp-reliability-timeout` and `tcp-reliability-fast-retransmit`. The flow-control series starts
next, with `tcp-flow-control-receive-window`.

## Before you start

- `tcp-reliability-fast-retransmit`: duplicate acknowledgments, the rule of three, and fast
  retransmit.
- The timeout lab before it: the smoothed round-trip time, and the retransmission timeout built from
  it.

## Scenario

The Wide Area Network (WAN) link still loses 2% of what `r1` sends. A cumulative acknowledgment
(ACK) only tells the sender where the *first* gap is. In this lab you read the extra blocks that
tell `client` about every gap, then switch them off and watch recovery fall back to the rules of
1990.

## Concepts for this lab

### Selective Acknowledgment (SACK)

**The problem.** A cumulative ACK can only name the first missing byte. Say segments 2 and 4 are
both lost in one flight. Classic Reno recovery:

1. learns about segment 2 and resends it;
2. waits a full round-trip time (RTT) for the ACK to jump to segment 4;
3. only then learns that segment 4 is missing too.

So it fixes at most one hole per round trip.

**The idea.** Let the receiver say what it *does* have. **Selective Acknowledgment (SACK)**
(Request for Comments (RFC) 2018 §3) adds a Transmission Control Protocol (TCP) option, Kind 5, to
each duplicate ACK. It lists the exact byte ranges the receiver has buffered beyond the gap:

- Each SACK block is **8 bytes** (two 32-bit sequence numbers: `SLE`, SACK Left Edge, and `SRE`,
  SACK Right Edge), plus 2 bytes of Kind/Length header.
- Because the TCP options area is capped at 40 bytes, an ACK can carry **up to 4 SACK blocks**
  without timestamps (`2 + 4 × 8 = 34` bytes), or **up to 3 SACK blocks** when 12-byte timestamps
  are also present (`12 + 2 + 3 × 8 = 38` bytes).
- Both sides must advertise `sackOK` (Kind 4) in the handshake to use SACK.

Here is the problem SACK solves: two holes in one flight, repaired with cumulative ACKs alone.

```show
title: Without SACK, one hole per round trip
text: Step through two segments lost in one flight, repaired with cumulative ACKs alone.
simplifies: Two losses made on purpose (a rule on server drops the 60th and 63rd data segments once) with tcp_sack=0 on client. Relative sequence numbers; times are when client's capture saw each packet; the routers are left out.
scene:
  type: ladder
  parties: [client, server]
  from: "tcp-reliability, iperf3 3.17 and tcpdump 4.99 on client, kernel 6.8 (throwaway run, Dec 19)"
simulate:
  - caption: Two segments of one flight are lost, 86918 and 91262. The ones around them arrive.
    send:
      - {from: client, to: server, label: "data at 86918", time: "0 ms", drop: lost}
      - {from: client, to: server, label: "data at 91262", time: "+2.0 ms", drop: lost}
  - caption: server's ACKs all say 86918. Without SACK they say nothing about the second hole.
    send:
      - {from: server, to: client, label: ack 86918, time: "+58.0 ms"}
      - {from: server, to: client, label: "same ack 86918, 3 times (dup)", time: "+60.5 ms"}
  - caption: After three duplicates client resends the first hole only. It doesn't know about the second.
    send: [{from: client, to: server, label: "86918:88366 again", time: "+64.2 ms"}]
  - caption: A round trip later the ACK moves only to 91262. Only now does client learn of the second hole, and resends it at once.
    send:
      - {from: server, to: client, label: "now send 91262 (ack)", time: "+105.6 ms"}
      - {from: client, to: server, label: "91262:92710 again", time: "+105.7 ms"}
    mark: {client: {text: "2nd hole, 1 RTT later", tone: warn}}
  - caption: A third round trip ends recovery, ack 131110. nstat counted it as one recovery without SACK (TcpExtTCPRenoRecovery 1).
    send: [{from: server, to: client, label: "all in, ack 131110", time: "+147.0 ms"}]
    mark: {client: {text: "1 recovery, no SACK", tone: info}}
```

```figure
type: header
title: TCP SACK option with 2-byte NOP alignment
note: "Layout from RFC 2018 §3."
fields:
  - {name: NOP, bits: 8, value: 1, about: "No-Operation padding to align 32-bit edges"}
  - {name: NOP, bits: 8, value: 1, about: "No-Operation padding to align 32-bit edges"}
  - {name: Kind, bits: 8, value: 5, about: "SACK option kind (5)"}
  - {name: Length, bits: 8, short: Len, about: "2 + 8 × number of blocks (10 for 1 block)"}
  - {name: Left Edge 1, bits: 32, highlight: true, about: "First sequence number of received block (SLE)"}
  - {name: Right Edge 1, bits: 32, highlight: true, about: "Sequence number just past the block's end (SRE)"}
  - {name: Additional SACK Blocks, bytes: "0-24", about: "Up to 3 more 8-byte blocks (up to 2 more with timestamps)"}
```

With SACK, the sender builds a scoreboard of exactly which bytes arrived. It resends **all** the
holes in a single round trip, and never resends bytes the receiver already holds.

**Two design choices.** Blocks carry full 32-bit sequence numbers, and each ACK reports the newest
arrival, so long lists aren't needed ([RFC 2018
§1](https://www.rfc-editor.org/rfc/rfc2018.html#section-1)). The fold below tells how the option became
a standard.

<details class="deeper"><summary>Going deeper: eight years from RFC 1072 to the standard</summary>

A SACK option for TCP appeared in RFC 1072, by Van
Jacobson and Bob Braden, in October 1988. It was never deployed: people disagreed about how it
should work together with the window scale option. The standard we use came in October 1996, from
Matt Mathis and Jamshid Mahdavi of the Pittsburgh Supercomputing Center, Sally Floyd of Lawrence
Berkeley National Laboratory and Allyn Romanow of Sun Microsystems. They made only two changes: the
full-size sequence numbers and the newest-arrival rule ([RFC 2018
§1](https://www.rfc-editor.org/rfc/rfc2018.html#section-1)).

</details>

<details class="deeper"><summary>Going deeper: which blocks a receiver reports, D-SACK and reneging</summary>

**Block order.** With more holes than fit in one ACK, the receiver must choose. RFC 2018 §4 says the
first block must be the one containing the segment that triggered this ACK (the newest news), and
the remaining blocks repeat the most recently reported ones. In normal operation each block is
therefore reported in at least three successive SACK options, so a single lost ACK does not hide it.

**D-SACK (duplicate SACK, RFC 2883).** When a receiver gets a segment it already had, it reports
that duplicate range as the *first* SACK block, even though it lies below the cumulative ACK. That
tells the sender "your resend was unnecessary": the original wasn't lost, only reordered or delayed,
or the ACK was lost. Linux (`net.ipv4.tcp_dsack = 1`, the default) uses it to undo the congestion window cut it
made for nothing (counted in `TcpExtTCPDSACKUndo`), and to widen the reordering window of Recent Acknowledgment (RACK) loss detection (below).

**Reneging.** SACK is advisory. A receiver short of memory may throw away data it has SACKed but not
yet cumulatively acknowledged (RFC 2018 §8). So a sender must keep SACKed bytes in its
retransmission buffer until the cumulative ACK covers them, and Linux checks for it: if an ACK
shows that data it had marked SACKed is no longer held, it waits a little (half an RTT, at least
10 ms) for the picture to settle, then treats it as a timeout, clears its scoreboard and resends.

</details>

<details class="deeper"><summary>Going deeper: the sender's scoreboard and "pipe"</summary>

RFC 6675 turns SACK blocks into decisions. The sender keeps a **scoreboard**, one entry per
outstanding segment, marked SACKed or not. From it come two rules:

- **IsLost(segment):** a segment is presumed lost when `DupThresh` (3) separate SACKed ranges lie above
  it, or more than (DupThresh − 1) × the sender maximum segment size (SMSS) in SACKed bytes do. This is the "three duplicate ACKs" rule
  restated per segment, so it works for every hole at once.
- **pipe:** the sender's estimate of how many bytes are really still in the network: everything
  sent and not acknowledged, minus what is SACKed, minus what is presumed lost, plus resends still in
  flight. During recovery the sender may transmit while `pipe < cwnd`, resending lost holes first and
  then new data.

Linux implements this on its retransmission queue (a red-black tree of segments with flags such as
`SACKED`, `LOST` and `RETRANS`) and computes `packets_in_flight = packets_out − (sacked_out + lost_out) +
retrans_out`. `ss -ti` shows the pieces as `unacked`, `sacked`, `lost` and `retrans`, which makes it
possible to watch a recovery from the command line.

</details>

```quiz
question: "An ACK carries the timestamps option. How many SACK blocks can it hold, and why?"
choices:
  - text: "Three, because 12 bytes of timestamps plus 2 + 3 × 8 bytes of SACK is 38 of the 40 option bytes"
    correct: true
    why: "A fourth block would need 8 more bytes, and only 2 are left."
  - text: "Four, the SACK maximum"
    why: "Four blocks fit only without timestamps: 2 + 4 × 8 = 34 bytes."
  - text: "As many as there are holes"
    why: "The options area is capped at 40 bytes, so the receiver reports the most recent blocks and repeats them over several ACKs."
```

### Recent Acknowledgment and Tail Loss Probe (RACK-TLP): loss detection by time

**The problem.** Counting three duplicate ACKs has two blind spots:

- **Tail loss.** It fails when fewer than three segments follow a lost one.
- **Reordering.** It fires falsely on networks that reorder packets by more than three places.

**The idea.** Judge by time, not by counting. Modern Linux replaces duplicate-ACK counting with
**Recent Acknowledgment (RACK) and Tail Loss Probe (TLP)** (RFC 8985). It is on by default, through
`net.ipv4.tcp_recovery`.

- **RACK** notes when every packet was sent. Say a packet sent *after* packet `P` has been
  acknowledged (or SACKed). If `P` itself has not been delivered by the time the estimated round-trip
  time plus a reordering window have passed since it was sent, RACK marks `P` lost (RFC 8985 §3.3.1).
  That window is `reo_wnd`, which starts at `min_rtt / 4` (RFC 8985 §6.2). This works even if fewer
  than three duplicate ACKs arrived, and even if a resend itself was dropped.
- **TLP** rescues the end of a burst, where no later packets exist to draw duplicate ACKs. It waits
  a **Probe Timeout (`PTO`)**, then sends one probe segment: new data, or a copy of the last
  unacknowledged segment. The receiver's ACK and SACK blocks then start fast recovery, instead of a
  costly retransmission timeout. That was the `+0.25 s` first resend you saw in
  `tcp-reliability-timeout`.
  - *In the RFC:* RFC 8985 §7.2 sets the PTO to about twice SRTT, the smoothed round-trip time. It is
    not `max(2 × SRTT, 10 ms)`: there is no 10 ms floor. A sender with a single segment in flight may
    add an allowance for a delayed ACK.
  - *In Linux v6.8:* the PTO is 2 × SRTT plus 2 ms. With one segment in flight it is 2 × SRTT plus the
    minimum retransmission timeout (RTO) of 200 ms. It is never later than the RTO.

**Why time works better than counting.** The case for RACK-TLP rests on how packets really get
shuffled. In two patterns the RFC describes, a late segment can be overtaken by anything up to the
whole flight, so no fixed count works. Measured in time, it usually turns up within one round trip,
because the packets took disjoint paths with similar delays or a local access link such as Wi-Fi
quickly repaired them ([RFC 8985
§3.3.1](https://www.rfc-editor.org/rfc/rfc8985.html#section-3.3.1)).

The same document shows why the tail matters. Send 100 segments and lose only the last one, and the
old rules wait for a full timeout and cut the window to 1. Lose any one of the first 97 instead, and
fast recovery only halves it ([RFC 8985
§1.2](https://www.rfc-editor.org/rfc/rfc8985.html#section-1.2)). The price of TLP is one extra
segment that sometimes turns out not to have been needed.

<details class="deeper"><summary>Going deeper: what RACK catches that counting can't</summary>

- **A lost resend.** If the retransmission of segment 2 is lost too, no new duplicate ACKs say so:
  the receiver is still asking for 2. Counting-based recovery waits for the RTO. RACK sees that
  segments sent *after the resend* are being acknowledged, so after the reordering window the resend
  is declared lost and goes again.
- **Reordering without false alarms.** The reordering window starts small and grows when a
  duplicate SACK (D-SACK) proves a resend was spurious, up to the smoothed RTT. Once the window
  covers how late a path's packets arrive (say a millisecond), reordering by ten packets no longer
  causes resends, where `DupThresh = 3` would fire every time.
- **Tail loss.** TLP turns a tail loss into an ordinary SACK-driven recovery: the probe's ACK either
  covers everything (the probe repaired the loss), or carries a SACK block that lets RACK mark the
  earlier segment lost.

Linux counts probes in `TcpExtTCPLossProbes` and probes that actually repaired a loss in
`TcpExtTCPLossProbeRecovery`. `net.ipv4.tcp_recovery` is a bit mask:

- `0x1` is RACK, the default. On current kernels clearing it has no effect, because RACK is the
  only loss detection left.
- `0x2` makes its reordering window a fixed quarter of the minimum RTT.

</details>

```show
title: RACK judges by time, TLP rescues the tail
text: Simulated. Step through a loss found by time, and a lost last segment found by a probe.
simplifies: Segments are numbered 1 to 5 and times are rounded. The reordering window here is a quarter of the 40 ms minimum RTT, 10 ms.
tables:
  "client: RACK view":
    columns: [segment, sent at, status]
    rows:
      - ["1", "0 ms", in flight]
      - ["2", "1 ms", in flight]
simulate:
  - caption: client sends segments 1 and 2. Segment 1 is lost; segment 2 arrives, and server's ACK SACKs it. Only one duplicate ACK, not three.
    send:
      - {path: [client, r1, r2], label: seg 1, color: "#e8590c", drop: lost}
      - {path: [client, r1, r2, server], label: seg 2, color: "#e8590c", at: 0.3}
      - {path: [server, r2, r1, client], label: "ACK want 1, SACK 2", color: "#c2255c", at: 2.4}
    tables: {"client: RACK view": {set: [["2", "1 ms", SACKed at 41 ms]]}}
  - caption: RACK reasons by time. Segment 2 was sent after segment 1 and has arrived, and more than the 10 ms reordering window has passed since segment 1 left, so segment 1 is lost. client resends it without waiting for two more duplicates.
    send:
      - {path: [client, r1, r2, server], label: seg 1 again, color: "#c92a2a"}
    tables: {"client: RACK view": {set: [["1", "0 ms", lost by time · resent]]}}
  - caption: Later, segment 5 is the last of a burst and is lost. Nothing follows it, so no ACK at all comes back.
    send:
      - {path: [client, r1, r2], label: seg 5 (last), color: "#e8590c", drop: lost}
    ports: {client:eth1: {text: PTO running, tone: warn}}
  - caption: After the probe timeout, about two smoothed RTTs, client sends a tail loss probe, a copy of segment 5. Its ACK closes the gap well before a full RTO would have fired.
    send:
      - {path: [client, r1, r2, server], label: TLP seg 5, color: "#c92a2a"}
      - {path: [server, r2, r1, client], label: ACK want 6, color: "#c2255c", at: 2.1}
    ports: {client:eth1: null}
```

## Saying exactly what arrived

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C-xS: 33342:34790 (lost)
  C->>S: 34790:36238
  S->>C: ack 33342, SACK 34790-36238
  C->>S: 36238:37686
  S->>C: ack 33342, SACK 34790-37686
  C->>S: 33342:34790 again
  S->>C: ack 37686
```

In **Capture** a SACK block appears at the end of the ACK's summary line:

```text
5201 → 48858 [ACK] Seq=1 Ack=33342 Win=76928 Len=0 ... SLE=34790 SRE=37686
```

`Ack=33342` is the cumulative left edge of the gap; `SLE=34790` and `SRE=37686` tell `client` that
`server` already has bytes 34,790 through 37,685. `client` resends *only* 33,342–34,789.

```show
title: SACK says exactly what arrived
text: "Simulated. Live: run the backup while the card runs."
live:
  link: client:eth1
  filter: tcp port 5201
  match: SLE|Retransmission
simulate:
  - caption: client sends segments 1 to 6. Segments 2 and 4 are lost.
    send:
      - {path: [client, r1, r2], label: "seg 2", color: "#e8590c", drop: "lost"}
      - {path: [client, r1, r2], label: "seg 4", color: "#e8590c", drop: "lost", at: 0.3}
      - {path: [client, r1, r2, server], label: "seg 1, 3, 5, 6", color: "#e8590c", at: 0.6}
  - caption: server's ACK still asks for segment 2, and its SACK blocks add "but I have 3, and 5 to 6".
    send:
      - {path: [server, r2, r1, client], label: "ACK 2, SACK 3, 5-6", color: "#c2255c"}
  - caption: client resends only the two holes, 2 and 4, in one round trip.
    send:
      - {path: [client, r1, r2, server], label: "seg 2 + seg 4", color: "#c92a2a"}
  - caption: Everything is in. One cumulative ACK covers all six.
    send:
      - {path: [server, r2, r1, client], label: "ACK 7", color: "#c2255c"}
```

```show
title: SACK says exactly what arrived, in a real capture
text: Step through the same two losses with SACK on, as client's capture saw them.
simplifies: Two losses made on purpose (a rule on server drops the 60th and 63rd data segments once). Relative sequence numbers; times are when client's capture saw each packet; the routers are left out.
scene:
  type: ladder
  parties: [client, server]
  from: "tcp-reliability, iperf3 3.17 and tcpdump 4.99 on client, kernel 6.8 (throwaway run, Dec 19)"
simulate:
  - caption: The same two segments are lost, 86918 and 91262.
    send:
      - {from: client, to: server, label: "data at 86918", time: "0 ms", drop: lost}
      - {from: client, to: server, label: "data at 91262", time: "+0.4 ms", drop: lost}
  - caption: Each duplicate ACK still asks for 86918, but its SACK blocks list what arrived beyond. By the third, both holes show.
    send:
      - {from: server, to: client, label: ack 86918, time: "+56.6 ms"}
      - {from: server, to: client, label: "repeat (dup), has 88366:89814", time: "+59.0 ms"}
      - {from: server, to: client, label: "repeat, lists 2 ranges (SACK)", time: "+62.6 ms", pdu: {proto: TCP ACK, Ack: "86918", SACK: "92710:94158, 88366:91262"}, new: [SACK]}
  - caption: client resends both holes, 1.2 ms apart, in the same round trip.
    send:
      - {from: client, to: server, label: "86918:88366 again", time: "+62.6 ms"}
      - {from: client, to: server, label: "91262:92710 again", time: "+63.8 ms"}
  - caption: One round trip later both are in. The ACK moves to 91262 and then, a millisecond later, to 131110. nstat counted one recovery with SACK (TcpExtTCPSackRecovery 1).
    send:
      - {from: server, to: client, label: "now send 91262 (ack)", time: "+104.0 ms"}
      - {from: server, to: client, label: "all in, ack 131110", time: "+105.2 ms"}
    mark: {client: {text: "1 recovery, with SACK", tone: ok}}
```

**Predict:** turn SACK off and `client` has only duplicate ACKs to go on. Will the backup still
recover? What will be missing from the capture?

**Task 1.** Switch SACK off on `client` and run the backup again, with **Capture** still open.

`nstat -n` resets the counters before the run. The kernel counts from the moment the container
started. This lab runs on the same nodes as the two before it, so the SACK recoveries of
`tcp-reliability-fast-retransmit`'s backups are already in `TcpExtTCPSackRecovery` (64 on our lab
when we got here).

`nstat -n` prints nothing; it saves every counter's current value. The plain `nstat` afterwards
prints how much each grew since then (`-z` keeps the ones that didn't):

```bash on:client
sysctl -w net.ipv4.tcp_sack=0
nstat -n
iperf3 -c 192.168.2.10 -t 5 -b 5M
nstat -z TcpExtTCPSackRecovery TcpExtTCPRenoRecovery
```

```vendors
ios-xe:
  cmd: |
    # SACK is off by default on IOS XE; this turns it on for the router's own TCP
    ip tcp selective-ack
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iap-tcp_for_xe.html
```

### What happened

`client`'s synchronize segment (`SYN`) no longer carries `sackOK`, so `server` omits `SLE=`/`SRE=`
blocks from every ACK. Look at the two `nstat` counters:

- `TcpExtTCPSackRecovery`: counts loss-recovery episodes driven by SACK blocks. With SACK off it
  doesn't move: `0` for this run.
- `TcpExtTCPRenoRecovery`: counts loss-recovery episodes driven by classic duplicate-ACK counting
  alone. It is named after the 4.3BSD Reno release of the Berkeley Software Distribution (BSD). It climbs
  with the losses in this run: 15, 14 and 17 in three of our runs.

In those runs `iperf3`'s `Retr` read 47, 25 and 26. `Retr` counts every resent segment, and one
recovery episode can resend several. With NewReno, which stays in recovery until everything that was
in flight is acknowledged, each partial ACK during the episode triggers another resend (RFC 6582
§3.2).

```show
title: Task 1, with SACK off
text: Simulated, after Task 1. Step through how the run's recovery is counted.
tables:
  "client: nstat (this run)":
    columns: [counter, change]
    rows:
      - [TcpExtTCPSackRecovery, "0"]
      - [TcpExtTCPRenoRecovery, "0"]
simulate:
  - caption: client's SYN no longer offers sackOK, so server's SYN-ACK can't agree to SACK, and the connection runs without it.
    send:
      - {path: [client, r1, r2, server], label: SYN (no sackOK), color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: SYN-ACK (no sackOK), color: "#1c7ed6", at: 2.1}
  - caption: A segment is lost on the WAN. server's duplicate ACKs carry no SLE or SRE, only the cumulative want.
    send:
      - {path: [client, r1, r2], label: data, color: "#e8590c", drop: lost on WAN}
      - {path: [server, r2, r1, client], label: "dup ACK, no SACK", color: "#c2255c", at: 0.6}
  - caption: client recovers by duplicate-ACK counting alone, and each such episode is counted as Reno recovery.
    send:
      - {path: [client, r1, r2, server], label: resend, color: "#c92a2a"}
    tables: {"client: nstat (this run)": {set: [[TcpExtTCPRenoRecovery, "+1 per episode"]]}}
```

The capture has more duplicate ACKs than with SACK on. In our 5-second runs, 276–394 ACKs repeated
the previous ACK number, against 228–243 with SACK. When two segments drop in the same flight,
recovery now fixes only one hole per round trip.

At 5 Mbit/s the backup finishes in about the same time, because little data is in flight. On a
fast, long link with hundreds of segments in flight, losing SACK multiplies recovery time. Switch
SACK back on before leaving:

```bash on:client
sysctl -w net.ipv4.tcp_sack=1
```

```quiz
question: "An ACK says `Ack=33342 ... SLE=34790 SRE=37686`. Which bytes does client resend?"
choices:
  - text: "33,342 to 34,789 only"
    correct: true
    why: "The cumulative ACK says everything before 33,342 arrived, and the SACK block says 34,790 to 37,685 arrived; the only hole is between them."
  - text: "Everything from 33,342 to 37,685"
    why: "That's what a sender without SACK might end up resending; the SACK block exists to avoid it."
  - text: "34,790 to 37,686"
    why: "Those are the bytes server already has; resending them would be wasted."
```

```quiz
question: "With SACK off, the 5 Mbit/s backup finished in about the same time. Why would the difference be much bigger on a fast, long link?"
choices:
  - text: "With hundreds of segments in flight, several are often lost in one window, and without SACK each hole costs another round trip"
    correct: true
    why: "Cumulative ACKs reveal one hole per round trip; on a long path each round trip is expensive and the window sits half idle."
  - text: "SACK blocks make segments smaller, which matters more at high speed"
    why: "SACK blocks travel on ACKs, not on data segments, and don't change the data size."
  - text: "Long links don't reorder, so RACK can't help"
    why: "RACK isn't what changed; the missing SACK information is what slows recovery."
```

```quiz
question: "The last segment of a burst is lost. What rescues it quickly on modern Linux?"
choices:
  - text: "Fast retransmit, after three duplicate ACKs"
    why: "Nothing follows the last segment, so no duplicate ACKs are sent."
  - text: "A tail loss probe after about two smoothed RTTs, whose ACK reveals the loss"
    correct: true
    why: "TLP sends a probe well before the RTO; that was the +0.25 s first resend seen in `tcp-reliability-timeout`."
  - text: "The receiver's SACK block for the missing segment"
    why: "A receiver can only SACK bytes it has; it doesn't know the lost segment existed."
```

## Summary

- A cumulative ACK names only the first missing byte. Without more information, a sender repairs at
  most one hole per round trip.
- Selective Acknowledgment lists the byte ranges the receiver holds beyond the gap. The sender can
  then resend all the holes, and only the holes, in one round trip.
- Both ends must agree to SACK in the handshake. An ACK has room for three blocks when timestamps
  are on, and four without them.
- Counting duplicate ACKs fails when too few segments follow the loss, and fires falsely when
  packets are reordered by more than three places.
- RACK judges by time. If a packet sent later has arrived, and the round-trip time plus a small
  reordering window has passed, the earlier packet is marked lost.
- A tail loss probe rescues the last segment of a burst, where nothing follows to draw duplicate
  ACKs.
- You switched SACK off and read the counters: recoveries were counted as Reno recovery, and none as
  SACK recovery. At this low rate the backup took about the same time; a fast, long link would
  suffer much more.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Selective Acknowledgment (SACK) | A TCP option that lists the byte ranges received beyond the gap | Selective Acknowledgment (SACK) |
| SACK block | One such range, given by its left edge and its right edge | Selective Acknowledgment (SACK) |
| Scoreboard | The sender's record of exactly which bytes have arrived | Selective Acknowledgment (SACK) |
| D-SACK | A first block that reports a duplicate, which tells the sender its resend was unnecessary | Selective Acknowledgment (SACK) |
| Recent Acknowledgment (RACK) | Loss detection by time: a later packet arrived and this one is overdue | Recent Acknowledgment and Tail Loss Probe (RACK-TLP): loss detection by time |
| Reordering window | The extra wait before RACK calls a packet lost; it starts at a quarter of the minimum round trip | Recent Acknowledgment and Tail Loss Probe (RACK-TLP): loss detection by time |
| Tail Loss Probe (TLP) | One segment sent after about two smoothed round trips to draw an ACK for the end of a burst | Recent Acknowledgment and Tail Loss Probe (RACK-TLP): loss detection by time |
| Probe Timeout (PTO) | How long the sender waits before it sends that probe | Recent Acknowledgment and Tail Loss Probe (RACK-TLP): loss detection by time |

## Verify

```console
labctl check tcp-reliability-sack-rack
```

## Security lens

- A SACK block makes the sender do work for data it says it has. In 2019 "SACK Panic" showed that
  a crafted sequence of SACKs could trigger an integer overflow and panic a Linux kernel remotely
  (Netflix advisory NFLX-2019-001). It is CVE-2019-11477 in the public list of Common Vulnerabilities
  and Exposures.
- Notice it: connections that announce a very small Maximum Segment Size (MSS) in their SYN, seen
  in a capture, from hosts that have no reason to.
- Stop it: patch the kernel. The advisory's workarounds were to block connections with a low MSS or to
  turn SACK processing off, which this lab shows costs little at low rates and a lot on fast,
  long links.

## Further consideration

1. Why does SACK matter more on a long, fast link than on this one? Think about how many segments
   are in flight when one is lost.
2. RACK decides by time rather than by counting. When could that wrongly call a segment lost?

## Reference

- [RFC 2018 §3](https://www.rfc-editor.org/rfc/rfc2018.html#section-3): the SACK option and its blocks
- [RFC 8985 §3](https://www.rfc-editor.org/rfc/rfc8985.html#section-3): RACK and TLP (§6 RACK, §7.2 TLP PTO: 2 × SRTT, plus an allowance for a delayed ACK when one segment is in flight)
- [RFC 5681 §3.2](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.2): fast recovery without SACK
- [CVE-2019-11477](https://nvd.nist.gov/vuln/detail/CVE-2019-11477): SACK Panic (Security lens)
- [Netflix advisory NFLX-2019-001](https://github.com/Netflix/security-bulletins/blob/master/advisories/third-party/2019-001.md), June 2019: "SACK Panic" and its workarounds (block low MSS, or set tcp_sack to 0)
- [Linux net/ipv4/tcp_output.c v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_output.c?h=v6.8) (tcp_schedule_loss_probe()): the Linux probe timeout
- [Linux SNMP counters](https://docs.kernel.org/networking/snmp_counter.html): TcpExtTCPSackRecovery, TcpExtTCPRenoRecovery, TcpExtTCPLossProbes, TcpExtTCPLossProbeRecovery
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_sack`, `tcp_recovery`, `tcp_dsack`
- [RFC 2018 §4, §8](https://www.rfc-editor.org/rfc/rfc2018.html#section-4): which blocks to report, and reneging
- [RFC 2883](https://www.rfc-editor.org/rfc/rfc2883.html): D-SACK
- [RFC 6675](https://www.rfc-editor.org/rfc/rfc6675.html): SACK-based loss recovery, IsLost and pipe
- [RFC 8985 §6.2](https://www.rfc-editor.org/rfc/rfc8985.html#section-6.2): RACK's reordering window and how D-SACKs widen it
- [Linux `net/ipv4/tcp_recovery.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_recovery.c?h=v6.8): reordering window min_RTT/4 × steps, capped at SRTT
- [Linux `net/ipv4/tcp_input.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_input.c?h=v6.8) (`tcp_check_sack_reneging()`): waiting max(RTT/2, 10 ms) before clearing the scoreboard
- [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): `-n` updates the history without printing, a plain call prints the increments since the last one, `-a` absolute values, `-z` zeros, `-s` leaves the history alone
- [RFC 6582 §3.2](https://www.rfc-editor.org/rfc/rfc6582.html#section-3.2): NewReno resends on each partial ACK while in fast recovery
- Live output from this lab (Dec 11 2026): three 5-second backups with SACK off, each after `nstat -n` (`TcpExtTCPRenoRecovery` +15, +14, +17; `TcpExtTCPSackRecovery` +0, total 64 from the earlier labs)
- [RFC 2018 §1](https://www.rfc-editor.org/rfc/rfc2018.html#section-1): SACK's authors, why the RFC 1072 version was never deployed, and the two changes (Going deeper: eight years from RFC 1072 to the standard)
- [RFC 1072](https://www.rfc-editor.org/rfc/rfc1072.html), October 1988: the first TCP SACK option
- Y. Cheng, N. Cardwell, N. Dukkipati and P. Jha, ["The RACK-TLP Loss Detection Algorithm for TCP" (RFC 8985)](https://www.rfc-editor.org/rfc/rfc8985.html), February 2021: §1.2 tail loss and the 100-segment example; §3.3.1 why reordering is judged by time (Introduction)
