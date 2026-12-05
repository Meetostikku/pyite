# Fast retransmit and duplicate ACKs

## Scenario

A timeout costs at least 200 ms and stops the flow, which is fine for a rare blackout but far too slow
for a link that loses a packet every second. In this lab the Wide Area Network (WAN) link starts
losing 2% of what `r1` sends, and you'll watch the Transmission Control Protocol (TCP) find and fill
each gap without waiting for the timer.

## Concepts for this lab

In `tcp-reliability-timeout` you saw how cumulative acknowledgements (ACKs) and the retransmission
timeout (RTO) recover from a blackout (see `tcp-primer` for the overview). Waiting 200 ms or more
for every single dropped packet would crush throughput on a busy link, so TCP uses incoming ACKs as
an early warning system.

### Duplicate ACKs and the rule of three

Whenever an out-of-order segment arrives — say segment 6 arrives while segment 5 is missing — the
receiver **cannot** advance its cumulative ACK past the gap. Per Request for Comments (RFC) 5681
§3.2, it immediately sends a **duplicate ACK** repeating the exact sequence number of the missing
byte (with no delayed-ACK wait).

- **1 or 2 duplicate ACKs** might simply mean packets were slightly reordered across parallel paths.
- **3 duplicate ACKs in a row** (meaning 4 identical ACKs total: the original plus 3 repeats) are
  strong evidence that the missing segment was dropped while later segments sailed through.

The sender therefore triggers **fast retransmit**: it resends the missing segment immediately,
without waiting for the RTO timer to expire. At the same time it enters **fast recovery**, cutting
its congestion window (`cwnd`) in half rather than resetting all the way to 1 segment as an RTO
would, because the arriving duplicate ACKs prove packets are still getting through the network.

### Reading Wireshark's TCP analysis flags and vantage points

Packet decoders like Wireshark and `tshark` (which power PYITE's **Capture** panel) reconstruct the
byte stream as seen at the **capture point** and label anomalies:

- `[TCP Previous segment not captured]`: the decoder saw a jump in sequence numbers — a segment was
  dropped *before* this capture point.
- `[TCP Dup ACK N#K]`: the `K`-th duplicate of the ACK originally seen in frame `N`.
- `[TCP Fast Retransmission]`: a retransmission sent within 20 ms of the 3rd duplicate ACK.
- `[TCP Out-Of-Order]`: a segment with a lower sequence number than one already seen — which is how
  a retransmission looks when captured *downstream* of the drop (since the decoder never saw the
  original copy).

## Before you start

- `tcp-reliability-timeout`: cumulative ACKs and the RTO.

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

**Predict:** at 5 Mbit/s for 5 seconds `client` sends about 2,000 segments. About how many will be
lost? Will the backup notice?

**Task 2.** Run the backup for five seconds while you watch. Open **Capture** on the `r1`–`r2` link
with the filter `tcp port 5201`, then start the upload here or with **Upload 5 s at 5 Mbit/s** in
**Tests**:

```bash on:client
iperf3 -c 192.168.2.10 -t 5 -b 5M
nstat -az TcpRetransSegs TcpExtTCPFastRetrans TcpExtTCPTimeouts
```

```vendors
ios-xe:
  cmd: |
    ! per session: retransmissions and out-of-order packets
    show tcp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/command/iap-cr-book/iap-s3.html
```

### What happened

`iperf3`'s `Retr` column counted dozens of resent segments (roughly 15–45 depending on random loss),
and the three `nstat` counters separate how they were recovered:

- `TcpRetransSegs`: total segments retransmitted for any reason.
- `TcpExtTCPFastRetrans`: segments resent immediately via fast retransmit — this rises in step with
  `TcpRetransSegs`, proving duplicate ACKs caught the losses.
- `TcpExtTCPTimeouts`: full RTO expirations — this barely moves, because almost every gap was filled
  in one round trip instead of stalling for 240 ms.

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

## Verify

```console
labctl check tcp-reliability-fast-retransmit
```

## Security lens

- Duplicate ACKs make a sender resend and slow down. An attacker on the path who can inject a few
  fake ones can make a connection resend and slow down at will.
- Notice it: duplicate ACKs in a capture with no gap in the data before them, or `TcpExtTCPFastRetrans`
  rising on a clean link.
- Stop it: an attacker needs the exact four numbers and sequence numbers, so only someone on the path
  can do this; encryption with Transport Layer Security (TLS) protects the data but not these headers.

## Further consideration

1. A Wi-Fi link reorders packets by a few positions now and then. What does the three-duplicate rule
   do on it, and how would you notice from a capture?
2. Why wait for three duplicates and not one? What would one cost, and what would five cost?

## Reference

- [RFC 5681 §3.2](https://www.rfc-editor.org/rfc/rfc5681#section-3.2): fast retransmit and fast recovery; §2 defines a duplicate ACK
- [Wireshark: TCP analysis](https://www.wireshark.org/docs/wsug_html_chunked/ChAdvTCPAnalysis.html): the analysis flags
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): random loss
