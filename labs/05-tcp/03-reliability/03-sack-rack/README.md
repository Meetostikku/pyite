# SACK and RACK-TLP

## Scenario

The Wide Area Network (WAN) link still loses 2% of what `r1` sends. A cumulative acknowledgement
(ACK) only tells the sender where the *first* gap is. In this lab you read the extra blocks that
tell `client` about every gap, then switch them off and watch recovery fall back to the rules of
1990.

## Concepts for this lab

In `tcp-reliability-fast-retransmit` you saw duplicate ACKs trigger a fast retransmit of one missing
segment (see `tcp-primer` for the overview). That works cleanly for a single lost packet, but breaks
down when two or more segments disappear in the same window, or when the very last segment of a
burst is lost.

### Selective Acknowledgement (SACK)

A cumulative ACK can only name the first missing byte. If segments 2 and 4 are both lost in one
flight, classic Reno recovery learns about segment 2, resends it, waits a full round-trip time (RTT)
for the ACK to jump to segment 4, and only then learns segment 4 is also missing — fixing at most
one hole per round trip.

**Selective Acknowledgement (SACK)** (Request for Comments (RFC) 2018 §3) attaches a Transmission
Control Protocol (TCP) option (Kind 5) to each duplicate ACK listing the exact contiguous byte ranges
the receiver *has* buffered beyond the gap:

- Each SACK block is **8 bytes** (two 32-bit sequence numbers: `SLE`, SACK Left Edge, and `SRE`,
  SACK Right Edge), plus 2 bytes of Kind/Length header.
- Because the TCP options area is capped at 40 bytes, an ACK can carry **up to 4 SACK blocks**
  without timestamps (`2 + 4 × 8 = 34` bytes), or **up to 3 SACK blocks** when 12-byte timestamps
  are also present (`12 + 2 + 3 × 8 = 38` bytes).
- Both sides must advertise `sackOK` (Kind 4) in the handshake to use SACK.

```figure
type: header
title: TCP SACK option with 2-byte NOP alignment (RFC 2018 §3)
fields:
  - {name: NOP, bits: 8, value: 1, about: "No-Operation padding to align 32-bit edges"}
  - {name: NOP, bits: 8, value: 1, about: "No-Operation padding to align 32-bit edges"}
  - {name: Kind, bits: 8, value: 5, about: "SACK option kind (5)"}
  - {name: Length, bits: 8, short: Len, about: "2 + 8 × number of blocks (10 for 1 block)"}
  - {name: Left Edge 1, bits: 32, highlight: true, about: "First sequence number of received block (SLE)"}
  - {name: Right Edge 1, bits: 32, highlight: true, about: "Sequence number just past the block's end (SRE)"}
  - {name: Additional SACK Blocks, bytes: "0-24", about: "Up to 3 more 8-byte blocks (up to 2 more with timestamps)"}
```

With SACK, the sender builds a scoreboard of exactly which bytes arrived and retransmits **all**
missing holes in a single round trip without re-sending bytes the receiver already holds.

### Recent Acknowledgement and Tail Loss Probe (RACK-TLP): loss detection by time

Counting three duplicate ACKs has two blind spots: it fails when fewer than three segments follow a
lost packet (tail loss), and it falsely triggers on networks that reorder packets by more than three
slots. Modern Linux (enabled by default via `net.ipv4.tcp_recovery`) replaces dup-ACK counting with
**Recent Acknowledgement (RACK) and Tail Loss Probe (TLP)** (RFC 8985):

- **Recent Acknowledgement (RACK)** tracks the send timestamp of every packet. If a packet sent
  *after* packet `P` is acknowledged (or SACKed), and at least a reordering window (`reo_wnd`,
  typically `min_rtt / 4` once reordering is observed) has elapsed since `P` was sent, RACK marks
  `P` lost — even if fewer than three duplicate ACKs arrived, or if a retransmission itself was
  dropped.
- **Tail Loss Probe (TLP)** rescues the end of a burst, where no later packets exist to elicit
  duplicate ACKs. After a **Probe Timeout (`PTO`)** of `max(2 × SRTT, 10 ms)` (plus 200 ms for
  delayed-ACK slack when only a single segment is in flight, RFC 8985 §7.2), the sender transmits
  one probe segment (either new data or a copy of the last unacknowledged segment). The receiver's
  ACK and SACK blocks then trigger fast recovery instead of a costly retransmission timeout (RTO).
  That was the `+0.25 s` first resend you saw in `tcp-reliability-timeout`.

## Before you start

- `tcp-reliability-fast-retransmit`: duplicate ACKs and fast retransmit.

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

**Predict:** turn SACK off and `client` has only duplicate ACKs to go on. Will the backup still
recover? What will be missing from the capture?

**Task 1.** Switch SACK off on `client` and run the backup again, with **Capture** still open:

```bash on:client
sysctl -w net.ipv4.tcp_sack=0
iperf3 -c 192.168.2.10 -t 5 -b 5M
nstat -az TcpExtTCPSackRecovery TcpExtTCPRenoRecovery
```

```vendors
ios-xe:
  cmd: |
    # SACK is off by default on IOS XE; this turns it on for the router's own TCP
    ip tcp selective-ack
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iap-tcp_for_xe.html
```

### What happened

`client`'s synchronise segment (`SYN`) no longer carries `sackOK`, so `server` omits `SLE=`/`SRE=`
blocks from every ACK. Look at the two `nstat` counters:

- `TcpExtTCPSackRecovery`: counts loss-recovery episodes driven by SACK blocks (from the previous
  lab's runs); it stops incrementing.
- `TcpExtTCPRenoRecovery`: counts loss-recovery episodes driven by classic duplicate-ACK counting
  alone (named after the 1990 Berkeley Software Distribution (BSD) Reno release); it climbs for
  every loss in this run.

The capture fills with roughly three times as many duplicate ACKs, and when two segments drop in the
same flight, recovery fixes only one hole per round trip. At 5 Mbit/s the backup finishes in about
the same time because little data is in flight, but on high-BDP links with hundreds of segments in
flight, losing SACK multiplies recovery time dramatically. Switch SACK back on before leaving:

```bash on:client
sysctl -w net.ipv4.tcp_sack=1
```

## Verify

```console
labctl check tcp-reliability-sack-rack
```

## Security lens

- A SACK block makes the sender do work for data it says it has. In 2019 "SACK Panic"
  (CVE-2019-11477) showed that crafted SACK blocks and a tiny segment size could crash Linux kernels
  remotely.
- Notice it: connections that announce a very small Maximum Segment Size (MSS) in their SYN, seen
  in a capture, from hosts that have no reason to.
- Stop it: patch the kernel. The stop-gap of the time was turning SACK off, which this lab shows
  costs little at low rates and a lot on fast, long links.

## Further consideration

1. Why does SACK matter more on a long, fast link than on this one? Think about how many segments
   are in flight when one is lost.
2. RACK decides by time rather than by counting. When could that wrongly call a segment lost?

## Reference

- [RFC 2018 §3](https://www.rfc-editor.org/rfc/rfc2018#section-3): the SACK option and its blocks
- [RFC 8985 §3](https://www.rfc-editor.org/rfc/rfc8985#section-3): RACK and TLP (§6 RACK, §7.2 TLP PTO)
- [RFC 5681 §3.2](https://www.rfc-editor.org/rfc/rfc5681#section-3.2): fast recovery without SACK
- [CVE-2019-11477](https://nvd.nist.gov/vuln/detail/CVE-2019-11477): SACK Panic (Security lens)
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_sack`, `tcp_recovery`
