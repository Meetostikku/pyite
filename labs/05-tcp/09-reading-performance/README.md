# When TCP is slow

"The network is slow" is the most common complaint an engineer hears, and the least precise. A
Transmission Control Protocol (TCP) transfer is always limited by *something*; the job is to find
which thing. This lesson gives you the list of suspects and the math that sets each ceiling. It
shows you how to read the kernel's socket statistics and packet captures. And it ends with a
repeatable method to narrow any complaint down. The troubleshooting lab that follows is where you put it to work.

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

Suspects 3 and 4 usually go together: loss is what keeps the congestion window small. So the
signatures in "What each limit looks like" treat them as one suspect. The diagram groups them
differently, by where you look: the congestion window on the sender, loss and MTU on the path.

```mermaid
flowchart TD
  A["1. application:<br/>data ready to send?"] --> R["2. receive window:<br/>room at the receiver?"]
  R --> C["3. congestion window:<br/>how cautious is the sender?"]
  C --> L["4. the path:<br/>loss, delay, MTU"]
  L --> M["5. middleboxes:<br/>anything changing packets?"]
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
  throughput scales roughly as `(MSS / RTT) × (1.22 / √p)`, where `p` is the packet loss rate. Even
  tiny loss devastates long paths:

| Loss rate (`p`) | 10 ms RTT (1,448 B MSS) | 50 ms RTT (1,448 B MSS) | 100 ms RTT (1,448 B MSS) |
|---|---|---|---|
| 0.01% (1 in 10,000) | ~141 Mbit/s | ~28 Mbit/s | ~14 Mbit/s |
| 0.1% (1 in 1,000) | ~45 Mbit/s | ~8.9 Mbit/s | ~4.5 Mbit/s |
| 1.0% (1 in 100) | ~14 Mbit/s | ~2.8 Mbit/s | ~1.4 Mbit/s |
| 3.0% (3 in 100) | ~8.1 Mbit/s | ~1.6 Mbit/s | ~0.8 Mbit/s |

CUBIC does somewhat better than Reno on long paths, but the takeaway is the same: **1–3% packet loss
on a 50 ms Wide Area Network (WAN) link crushes throughput** and makes the transfer rate bounce
wildly as `cwnd` climbs and collapses.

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

## Two kinds of evidence

You diagnose TCP from two complementary views: what the **sender's kernel** believes, and what
**packets** actually crossed the wire.

### 1. The sender's socket view

Linux exposes every live TCP connection's internal state through its socket statistics tool. Read it
on the **sender**, *while the transfer is running* (once the connection closes, the state is gone):

- **Which side is the sender?** For a download, the **server** is the sender and the client is the
  receiver. For an upload, the **client** is the sender. Reading the wrong side is the single most
  common mistake: a receiver's socket looks calm while the sender is screaming `rwnd_limited`.

Here is what each key metric in the sender's socket statistics means:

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
`TCP_INFO` socket option, which is how many services export per-connection metrics.

The three "limited" figures come from a set of **chrono** timers in the sender. At any moment a
sending socket is in one of four conditions: idle, busy and limited by nothing, limited by the
receive window, or limited by its own send buffer. The kernel accumulates the time spent in each;
`busy` is the total of the last three, and `rwnd_limited` and `sndbuf_limited` are reported as time
and as a share of that busy time. Time spent idle (the application had nothing to send) is not
counted as busy at all, which is why an application-limited transfer can show low percentages
everywhere.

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
text: Step through a slow download and the two hosts' socket statistics.
simplifies: Socket fields are cut down to the few that matter here.
stage:
  nodes:
    client: {at: [40, 130], label: branch PC, kind: host}
    fw: {at: [260, 130], label: branch firewall}
    r1: {at: [480, 130], label: WAN router}
    server: {at: [700, 130], label: file server, kind: host}
  links: [client-fw, {fw-r1: WAN 100 ms}, r1-server]
tables:
  "socket statistics":
    columns: [host, role, what it shows]
    rows: []
simulate:
  - caption: client downloads a file, so server sends the data and client only receives and acknowledges.
    send:
      - {path: [server, r1, fw, client], label: data, color: "#e8590c"}
      - {path: [client, fw, r1, server], label: ACKs, color: "#c2255c", at: 2.4}
  - caption: On client, the receiver, the socket looks calm, a little data waiting and no retransmissions. Nothing there explains the slowness.
    tables: {"socket statistics": {set: [[client, receiver, "calm, no clues"]]}}
    ports: {client:fw: {text: looks fine, tone: muted}}
  - caption: On server, the sender, the same connection shows rwnd_limited 96% and a small snd_wnd. The sender's view names the limit.
    tables: {"socket statistics": {set: [[server, sender, "rwnd_limited 96%"]]}}
    ports: {server:r1: {text: rwnd_limited 96%, tone: bad}}
```

### 2. The packet capture

A packet capture shows what actually left an interface or arrived at it. Read it in three passes:

1. **The handshake (synchronise (`SYN`) and `SYN-ACK`).** Check every option: `mss`, `wscale`,
   `sackOK`, `TS`. Compare the `SYN` leaving the sender with the `SYN` arriving at the receiver: if
   an option vanished or changed in transit, a middlebox modified it.
2. **Steady-state flow.** Look at Wireshark's TCP analysis flags: duplicate acknowledgements
   (`TCP Dup ACK`) and `TCP Fast Retransmission` point to loss; `TCP Retransmission` with doubling
   time gaps (0.25 s, 0.5 s, 1 s, 2 s) points to timeouts or a black hole; `TCP ZeroWindow` and
   `TCP Window Full` point to flow control; `TCP Out-Of-Order` past a lossy hop is how a
   retransmission looks downstream of the drop.
3. **Timing gaps.** A regular 40 ms or 200 ms pause between two small writes followed by an
   acknowledgement (ACK) points to Nagle's algorithm colliding with delayed ACK, not network
   latency.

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
below the BDP, the receiving application stopped reading (`TCP ZeroWindow` plus persist probes), or
window scaling was never agreed (`wscale` absent in socket statistics and missing from one of the
SYNs).

**Packet loss and the congestion window.** `retrans` climbs continuously and `cwnd` stays small,
sawtoothing down every few round trips. Throughput is both low and erratic. In a capture you see
duplicate ACKs, Selective Acknowledgement (SACK) blocks and retransmissions. Next, walk the path hop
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

| Limit | In sender's socket statistics | In a packet capture |
|---|---|---|
| application | `app_limited`, empty send queue | idle gaps with nothing in flight |
| receive window | `rwnd_limited` high, small `snd_wnd`, 0 retrans | window-sized bursts, RTT waits, zero windows |
| loss | `retrans` climbing, small `cwnd` | dup ACKs, SACK blocks, retransmissions |
| path size | `unacked` stuck, `backoff` rising | full-size packets enter a hop, never leave |
| middlebox | options (`wscale`, `mss`, `sack`) don't match host config | `SYN` differs between sender and receiver |

```show
title: Five limits, five signatures
text: Step through how each suspect looks from the sender's side.
simplifies: One step per suspect on the same small path; each would really be a separate case.
stage:
  nodes:
    client: {at: [40, 130], label: branch PC, kind: host}
    fw: {at: [260, 130], label: branch firewall}
    r1: {at: [480, 130], label: WAN router}
    server: {at: [700, 130], label: file server, kind: host}
  links: [client-fw, {fw-r1: WAN 100 ms}, r1-server]
tables:
  "signatures":
    columns: [limit, socket stats, capture]
    rows: []
simulate:
  - caption: The application. server's program reads slowly from disk, so TCP often has nothing to send.
    send:
      - {path: [server, r1], label: "data… gap… data", color: "#e8590c"}
    tables: {"signatures": {set: [[application, app_limited, idle gaps]]}}
  - caption: The receive window. client offers too little room; server sends one window and waits a full round trip.
    send:
      - {path: [client, fw, r1, server], label: "ACK small win", color: "#c2255c"}
    tables: {"signatures": {set: [[receive window, "rwnd_limited, 0 retrans", Window Full · waits]]}}
  - caption: Loss. Segments die on the WAN; duplicate ACKs and SACK blocks come back and cwnd keeps getting cut.
    send:
      - {path: [server, r1, fw], label: segment, color: "#c92a2a", drop: loss}
    tables: {"signatures": {set: [[loss, "retrans rising, small cwnd", "dup ACKs, SACK"]]}}
  - caption: Path size. Full-size segments vanish at a narrow link and no ICMP comes back; small packets work.
    send:
      - {path: [server, r1], label: "1500 B", color: "#c92a2a", drop: MTU 1400}
    tables: {"signatures": {set: [[path size, "unacked stuck, backoff", "same segment resent"]]}}
  - caption: A middlebox. fw strips an option from the SYN; the two ends agree on less than either asked for.
    send:
      - {path: [client, fw], label: "SYN wscale 7", color: "#1c7ed6"}
      - {path: [fw, r1, server], label: "SYN (no wscale)", color: "#1c7ed6", at: 0.9}
    tables: {"signatures": {set: [[middlebox, "options don't match", "SYN differs at each end"]]}}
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
   `retrans`, `cwnd`, `snd_wnd`, `wscale` and `unacked`. Nine times out of ten, this puts you in the
   right category in ten seconds.
5. **Confirm with packets.** Capture the handshake and a few seconds of data. If a middlebox or drop
   is suspected, capture at **both ends** of the suspect link and compare.
6. **Walk the path hop by hop.** Check interface MTUs, drop counters and queue statistics on each
   router interface along the flow's direction until the fault appears between two adjacent points.
7. **Fix one thing and re-measure.** Change one knob, re-run the user's transfer, and confirm both
   the user's speed and the socket statistics now match the healthy baseline.

```mermaid
flowchart TD
  A["1. reproduce and measure"] --> B["2. compare with a healthy baseline"]
  B --> C["3. identify the sender"]
  C --> D["4. read sender socket stats live"]
  D --> E["5. confirm in a packet capture"]
  E --> F["6. walk the path hop by hop"]
  F --> G["7. fix one thing, measure again"]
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
65,535, and `wscale` is missing. `65,535 / 0.1 s = 5.24 Mbit/s` — an exact match. The client's host
settings have window scaling enabled, so you capture the `SYN` at both ends: `wscale 7` leaves the
client, but is gone when it reaches the server. A branch firewall is scrubbing TCP options.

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
shows the same 1,448-byte segment retransmitted at 0.25 s, 0.5 s, 1 s, 2 s, 4 s. Walking the path
finds a router interface set to MTU 1,400 with an upstream firewall blocking ICMP type 3 code 4.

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
      - {path: [client, fw], label: "1500 B, DF", color: "#e8590c", drop: MTU 1400}
    ports: {client:fw: {text: "unacked 10, backoff 4", tone: bad}}
  - caption: client resends the same segment at 0.25, 0.5, 1, 2 and 4 seconds, always too big, while bytes_acked stays frozen. Walking the path finds the MTU 1,400 interface and the ICMP filter.
    send:
      - {path: [client, fw], label: same 1500 B, color: "#c92a2a", drop: MTU 1400}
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
      - {path: [client, fw], label: "TCP 1500 B", color: "#e8590c", drop: MTU 1400}
    ports: {client:fw: {text: transfer stalls, tone: bad}}
```

```quiz
question: "\"Ping works, so it isn't the network.\" Why is that reasoning unsafe?"
choices:
  - text: "A default ping is a small packet with no TCP windows, so it can't reveal MTU, window or option problems"
    correct: true
    why: "It proves layer 3 reachability only; full-size TCP segments and large windows are a different test."
  - text: "Ping uses a different route from TCP"
    why: "Ping normally follows the same route; the difference is size and protocol behaviour."
  - text: "Ping is blocked by most firewalls"
    why: "In this case ping did work; the problem is what it doesn't test."
```

## Seen in a running lab

In `tcp-network-conditions`, the office client uploads to the backup server across a 10 Mbit/s WAN
link with 20 ms of delay each way, so the base round trip is about 40 ms and the bandwidth-delay
product is 10,000,000 × 0.04 = 400,000 bits, 50 KB. While an upload runs, the sender's socket view
shows the numbers this lesson reads: the round-trip time, the congestion window, the bytes in
flight and the "limited" timers that say what held the sender back.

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

The fields to read, left to right: `reno` is the congestion control this lab's client is set to.
`minrtt:41.522` is the path's base round trip, but `rtt:130` says each segment now waits about
130 ms for its acknowledgement. `mss:1448` and `cwnd:217` give a congestion window of about 314 KB.
`unacked:108` is the data in flight, counted in segments: 108 × 1,448 ≈ 156 KB, which matches `snd_wnd:155928`,
the receive window the server advertises. `delivery_rate` (about 9.6 Mbit/s) is what is actually
getting through, and `rwnd_limited` says that for 95.6% of the time it was busy, the sender had
filled the receive window and was waiting. `sndbuf_limited` doesn't appear at all, so the send buffer
never held it back; `notsent` shows about 1.1 MB queued in it, waiting.

Now compare with the 50 KB the path holds, the first step of the method above. The receive window,
156 KB, is three times the bandwidth-delay product, so the window is big enough to fill the link,
and it does: 9.6 Mbit/s delivered on a 10 Mbit/s link, 9.42 Mbit/s in iperf3's summary. The
remaining 100 KB or so in flight can't be on the wire, so it waits in r1's queue, and that queue is
where the extra 90 ms of round trip comes from (100 KB at 10 Mbit/s takes about 80 ms to drain).
`rwnd_limited` is high here because the window is the last thing the sender waits for, not because
it is too small: at the default settings the link is the real limit, and the oversized window turns
into queueing delay.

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

- [Linux `tcp.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp.c?h=v6.8): `tcp_get_info()` fills `struct tcp_info`; `tcp_get_info_chrono_stats()` reports busy time as the sum of the busy, receive-window-limited and send-buffer-limited timers
- [Linux `tcp.h` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h?h=v6.8): `enum tcp_chrono`
- [Linux `tcp_rate.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_rate.c?h=v6.8): `tcp_rate_check_app_limited()` and the `app_limited` mark on rate samples
- [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html): the `TCP_INFO` socket option
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): the `-i` fields
- [Linux SNMP counter documentation](https://docs.kernel.org/networking/snmp_counter.html): `TcpExt` counters such as `ListenOverflows`, `TCPLossProbes` and `TCPSpuriousRTOs`
- [Linux `snmp.h` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/uapi/linux/snmp.h?h=v6.8): the full counter list, including `TCPRcvQDrop`, `TCPZeroWindowDrop` and `TCPWantZeroWindowAdv`
