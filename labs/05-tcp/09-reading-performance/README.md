# When TCP is slow

"The network is slow" is the most common complaint an engineer hears, and the least precise. A
Transmission Control Protocol (TCP) transfer is always limited by *something*; the job is to find
which thing. This lesson gives you the list of suspects, the math that sets each ceiling, how to
read the kernel's socket statistics and packet captures, and a repeatable method to narrow any
complaint down. The troubleshooting lab that follows is where you put it to work.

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

```mermaid
flowchart TD
  A["1. application:<br/>data ready to send?"] --> R["2. receive window:<br/>room at the receiver?"]
  R --> C["3. congestion window:<br/>how cautious is the sender?"]
  C --> L["4. the path:<br/>loss, delay, MTU"]
  L --> M["5. middleboxes:<br/>anything changing packets?"]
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

## What each limit looks like

**The application.** `app_limited` is set, the send queue is often empty, and captures show idle
gaps with zero bytes in flight. TCP is ready and waiting on the program (slow disk, single-threaded
processing, or synchronous request-response loops).

**The receive window.** `rwnd_limited` is high — often 80–99% of the transfer — while `retrans` is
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

**Path size (PMTUD black hole).** Small exchanges — the handshake, Secure Shell (SSH) login, tiny
Hypertext Transfer Protocol (HTTP) pages — work fine, while any bulk transfer stalls at zero bytes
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

## Two worked examples

**Example A — steady ceiling, zero loss.** Users on one branch report downloads stuck at 5.2 Mbit/s
over a 50 Mbit/s, 100 ms WAN. Another branch gets 48 Mbit/s. You check socket statistics on the
server (the sender) during a download: `retrans` is absent, `rwnd_limited` is 96%, `snd_wnd` is
65,535, and `wscale` is missing. `65,535 / 0.1 s = 5.24 Mbit/s` — an exact match. The client's host
settings have window scaling enabled, so you capture the `SYN` at both ends: `wscale 7` leaves the
client, but is gone when it reaches the server. A branch firewall is scrubbing TCP options.

**Example B — small works, big hangs.** A developer can log in via SSH and list files, but pushing a
10 MB build hangs at 0%. On the developer's machine (the sender for an upload), socket statistics
show `unacked:10`, `backoff:4`, `rto:3200`, and `bytes_acked` frozen after the handshake. A capture
shows the same 1,448-byte segment retransmitted at 0.25 s, 0.5 s, 1 s, 2 s, 4 s. Walking the path
finds a router interface set to MTU 1,400 with an upstream firewall blocking ICMP type 3 code 4.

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
- **Fixing two things at once.** Even if speed returns, you won't know which change fixed it — or
  whether the second change broke something else.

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
- `tcp-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
