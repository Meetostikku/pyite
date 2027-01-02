# The receive window and a reader that stops

## Introduction

**The problem.** The Transmission Control Protocol (TCP) can deliver data faster than the program
at the far end reads it. What the receiver has acknowledged but not yet handed over waits in its
socket buffer, and that buffer is finite. So every acknowledgment also tells the sender how much room
is left, and the sender never sends more than that: this is **flow control** (Request for Comments
(RFC) 9293 §3.8.6). It protects the receiver, while congestion control, later in the module,
protects the network. The `tcp-primer` lesson gives the overview.

**Where it came from.** Offering room in small pieces has its own trap, found and described in 1982;
the fold on silly window syndrome, under *The receive buffer, zero windows and the persist timer*,
tells the story once the window is explained.

**Where this lab fits.** This is the first of three labs in the flow-control series, after the
reliability series (`tcp-reliability-sack-rack`). Here a reader stops reading and the window closes.
Next, `tcp-flow-control-window-scaling` lifts the window's 64 kilobyte (KB) ceiling, and `tcp-flow-control-bdp`
works out how big the window must be to fill a long path.

## Before you start

- `tcp-reliability-timeout`: acknowledgments, the round trip, and the retransmission timer with its
  doubling waits.

## Scenario

The office (`client`) sends backups to an old box, `server`, in the data center. Tonight's link is
long: 20 Mbit/s but 50 ms each way, so a round trip takes 100 ms. Before tuning anything, you'll see
how the receiver controls the sender's speed, by starting a program on `server` that accepts data and
then stops reading.

| Node | Role | Address |
|---|---|---|
| `client` | office PC, the sender | `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | office router (FRR) | eth1 `192.168.1.1/24`, eth2 `10.0.1.0/31` → r2 |
| `r2` | data center router (FRR) | eth1 `10.0.1.1/31`, eth2 `192.168.2.1/24` |
| `server` | old backup box: a Transmission Control Protocol (TCP) sink on port 9000, iperf3 on 5201, `slowreader` | `192.168.2.10/24` |

## Concepts for this lab

### Flow control versus congestion control

A TCP sender obeys **two** separate limits. It may never have more unacknowledged bytes in flight
than the smaller of the two:

- **Flow control (the receive window, `rwnd`):** protects the *receiver*. Every acknowledgment
  (ACK) carries a 16-bit window field telling the sender how many free bytes remain in the
  receiver's socket buffer (Request for Comments (RFC) 9293 §3.8.6).
- **Congestion control (the congestion window, `cwnd`):** protects the *network* (routers and links
  in between), covered in `tcp-congestion-control`.

This series is about flow control: how the receiver's buffer, window scaling and the path's
bandwidth-delay product (BDP) set the throughput.

```show
title: Two limits, and the smaller one wins
text: Simulated. Step through a transfer limited first by the network, then by the receiver.
simplifies: Round numbers in kilobytes; many round trips are folded into each step.
tables:
  "client: limits":
    columns: [limit, KB]
    rows:
      - [cwnd (network), "14"]
      - [rwnd (server's free buffer), "64"]
      - [may be in flight, "14"]
simulate:
  - caption: A new connection starts with a small congestion window, about 14 KB (10 segments), well below the 64 KB server offers. The network limit, cwnd, decides.
    send:
      - {path: [client, r1, r2, server], label: "14 KB", color: "#e8590c"}
    ports: {client:eth1: {text: cwnd-limited, tone: info}}
  - caption: cwnd grows as ACKs return. Once it passes the receive window, rwnd decides instead.
    send:
      - {path: [server, r2, r1, client], label: "ACKs win 64 KB", color: "#c2255c"}
      - {path: [client, r1, r2, server], label: "64 KB", color: "#e8590c", at: 2.1}
    ports: {client:eth1: {text: rwnd-limited, tone: warn}}
    tables: {"client: limits": {set: [[cwnd (network), "200"], [may be in flight, "64"]]}}
  - caption: server's program slows down, and its ACKs offer only 8 KB. client may only have 8 KB in flight, however fast the Wide Area Network (WAN) is.
    send:
      - {path: [server, r2, r1, client], label: "ACK win 8 KB", color: "#c2255c"}
    tables: {"client: limits": {set: [[rwnd (server's free buffer), "8"], [may be in flight, "8"]]}}
```

### The receive buffer, zero windows and the persist timer

**Where data waits.** Arriving TCP segments wait in the receiving socket's kernel buffer
(`Recv-Q`). They stay there until the application calls `read()` to copy them out. The application
can fall behind: a slow disk, a busy thread, or a program that stops reading. Then `Recv-Q` fills
up, and every ACK advertises a smaller `rwnd`.

**A zero window.** When the buffer is completely full, the receiver advertises **`win 0`**, a
**zero window**. The sender must pause sending data at once. The application's remaining bytes queue
in the sender's own send buffer (`Send-Q`). Once `Send-Q` fills too, the sending application's
`write()` call blocks.

**The deadlock risk.** Later the receiver reads some data and frees space. It tells the sender with
a bare **window update** ACK (`win > 0`). Nobody acknowledges a bare ACK, so nobody resends it. If
that one window update is lost, the receiver waits for data, and the sender waits forever for a
window update.

**The fix: the persist timer** (RFC 9293 §3.8.6.1, RFC 1122 §4.2.2.17). While the peer's window is
zero, the sender now and then sends a **Zero Window Probe**: 1 byte of new data, or a probe segment.
The probe forces an ACK that carries the current window.

- The persist timer starts at the current retransmission timeout (RTO) and doubles each time. On
  Linux it backs off up to **120 seconds** (TCP_RTO_MAX). RFC 9293 §3.8.6.1 says the first probe
  SHOULD go out after one RTO and the interval SHOULD grow exponentially.
- Unlike the RTO, it **never closes a connection whose receiver keeps answering the probes**
  (RFC 1122 §4.2.2.17).
- Linux gives up only if the probes themselves go unanswered, because the receiver has vanished:
  after `net.ipv4.tcp_retries2` (15) unanswered probes.

<details class="deeper"><summary>Going deeper: what a Linux window probe looks like on the wire</summary>

RFC 9293 §3.8.6.1 lets the probe carry one byte of new data. The receiver drops it (no room) but must
answer. Linux usually sends something cheaper: a **zero-length segment whose sequence number is one
below the oldest unacknowledged byte** (`SND.UNA − 1`). The receiver sees an old, already-received
sequence number. By the rules, that must draw an immediate ACK carrying the current window.

That is exactly the shape of a keepalive. So Wireshark often labels Linux's window probes "TCP
Keep-Alive" rather than "TCP ZeroWindowProbe". The clue is that they appear only while the peer
advertises `win 0`.

Counters: `TcpExtTCPWinProbe` on the sender. On the receiver, `TcpExtTCPFromZeroWindowAdv` and
`TcpExtTCPToZeroWindowAdv` count windows opening and closing.

</details>

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C->>S: Data fills receive buffer
  S->>C: ACK win 0 (Zero Window)
  Note over C: Pause sending, start persist timer
  Note over C: Persist timer fires (RTO)
  C->>S: Zero Window Probe (1 byte)
  S->>C: ACK win 0 (still full)
  Note over C: Double persist timer (up to 120 s)
  C->>S: Zero Window Probe (1 byte)
  S->>C: ACK win > 0 (Window Update)
  C->>S: Data resumes
```

```show
title: The lost window update, and the probe that saves it
text: Simulated. Step through the deadlock the persist timer exists to break.
start:
  ports:
    server:eth1: {text: buffer full · win 0, tone: bad}
    client:eth1: {text: paused, tone: warn}
simulate:
  - caption: server's program finally reads, freeing 64 KB. server sends a window update, a bare ACK with win > 0. It is lost on the WAN, and nobody acknowledges a bare ACK, so nobody resends it.
    send:
      - {path: [server, r2, r1], label: "window update", color: "#c2255c", drop: lost}
    ports: {server:eth1: {text: "free · win > 0", tone: ok}}
  - caption: Now server waits for data and client waits for a window. Without help, both would wait forever.
  - caption: client's persist timer fires and it sends a zero window probe. The probe forces server to answer with an ACK carrying its current window.
    send:
      - {path: [client, r1, r2, server], label: zero window probe, color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: "ACK win 64 KB", color: "#c2255c", at: 2.1}
  - caption: client learns the window is open and resumes sending. The persist timer stops; it never closes a connection by itself.
    send:
      - {path: [client, r1, r2, server], label: data, color: "#e8590c"}
    ports: {client:eth1: {text: sending, tone: ok}}
```

For the broader overview of flow control and windows, see `tcp-primer`.

<details class="deeper"><summary>Going deeper: silly window syndrome, and why a window never shrinks</summary>

**Silly window syndrome.** Picture the full buffer above, and an application that reads 10 bytes at
a time. A naive receiver would advertise a 10-byte window after each read, and the sender would
dutifully send 10-byte segments, each carrying 40 or more bytes of headers. The pattern feeds itself:
each small segment frees a small window, which invites another small segment, and nothing in the
protocol ever joins the pieces up again ([RFC 813](https://www.rfc-editor.org/rfc/rfc813.html)).

**Silly window syndrome, 1982.** David Clark of the Massachusetts Institute of Technology (MIT)
described the syndrome in July 1982, so that people writing TCP code would recognize it. He reports bad
cases where the average segment was a tenth of the size both ends could handle, and each one that got
through had been resent five times on average ([RFC 813](https://www.rfc-editor.org/rfc/rfc813.html)).
He credits the sender's half of the cure to Michael Greenwald, also at MIT.

RFC 9293 §3.8.6.2 (from
RFC 1122 §4.2.3.3 and §4.2.3.4) stops this on both ends:

- the **receiver** keeps advertising zero until it can offer at least the smaller of one full
  segment or half its buffer;
- the **sender** holds small amounts of data until it can fill a segment, or half the peer's largest
  window, or until everything earlier is acknowledged (the same idea as Nagle's algorithm, taught in
  the segments-and-latency series).



**No shrinking.** The window's right edge is `ACK number + window`. A receiver must not move that
edge backwards ("shrink the window"), because the sender may already have sent bytes up to it in
good faith. When a receiver's buffer fills, its window falls to zero only as ACKs advance the left
edge. Linux never shrinks the window by default.

**Why the window is smaller than the buffer.** The 64 kilobyte (KB) buffer counts kernel memory,
not payload. Each segment sits in an `sk_buff` that also costs kernel memory for metadata. So in Task 1,
58,872 payload bytes used 61,752 bytes of buffer. Linux therefore advertises less than `rb`. Older
kernels reserved a fixed fraction (`net.ipv4.tcp_adv_win_scale`). Since Linux 6.6 the kernel
measures the real payload-to-memory ratio of the traffic it receives, and sizes the window from
that.

</details>

## Don't send more than I can hold

Think of flow control like filling a friend's glass while they drink. They tell you how much room is
left; when they stop drinking, you stop pouring.

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C->>S: 20 KB of data
  S->>C: ACK, window 44 KB
  C->>S: 44 KB more
  Note right of S: program not reading
  S->>C: ACK, window 0
  Note left of C: stop and wait
```

```show
title: A receiver that falls behind
text: "Simulated. Live: run Task 1 while the card runs."
live:
  link: r1:eth2
  filter: tcp port 7000
  match: ZeroWindow|Window
start:
  ports:
    server:eth1: {text: "buffer empty", tone: ok}
simulate:
  - caption: client sends as much as server's advertised window allows.
    send:
      - {path: [client, r1, r2, server], label: "data", color: "#e8590c"}
    ports: {server:eth1: {text: "buffer half full", tone: info}}
  - caption: The application on server isn't reading, so the buffer fills, and each ACK offers a smaller window.
    send:
      - {path: [server, r2, r1, client], label: "ACK, win smaller", color: "#c2255c"}
    ports: {server:eth1: {text: "buffer full", tone: bad}}
  - caption: server offers a window of 0. client must stop sending, though the connection stays open.
    send:
      - {path: [server, r2, r1, client], label: "ACK, win 0", color: "#c92a2a"}
    ports: {client:eth1: {text: "waiting", tone: warn}}
  - caption: client sends a tiny probe now and then, in case a window update was lost. Until server reads, the answer is still 0.
    send:
      - {path: [client, r1, r2, server], label: "window probe", color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: "win 0", color: "#c92a2a", at: 1}
```

**Predict:** `slowreader` accepts a connection and never reads. `client` will try to send it 2
megabytes (MB). Roughly how many bytes will reach `server` before `client` stops, and what sets that
number? Will any packet be lost?

**Task 1.** Start `slowreader` on port 7000, then send it 2 MB from `client` and capture what
happens:

```bash on:server
setsid nohup slowreader 7000 >/dev/null 2>&1 </dev/null &
```

```bash on:client
timeout 12 tcpdump -l -n -i eth1 'tcp port 7000' > /tmp/zw.txt & sleep 0.5
(head -c 2000000 /dev/zero | setsid nohup socat -u - TCP:192.168.2.10:7000 >/dev/null 2>&1 &)
sleep 4; ss -tnio dst 192.168.2.10:7000
sleep 7; grep 'win 0' /tmp/zw.txt | tail -4
```

```bash on:server
ss -tnm sport = :7000
```

```vendors
ios-xe:
  cmd: |
    ! the receive window the router offers on its own sessions (BGP, SSH)
    ip tcp window-size 131072
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iap-tcp_for_xe.html
```

### What happened

On `client` (`-o` prints timers, `-i` prints internal TCP metrics):

```text
ESTAB 0      224004  192.168.1.10:46000 192.168.2.10:7000 timer:(persist,484ms,0)
   ts sack cubic rto:489 backoff:2 ... bytes_acked:58873 ... rwnd_limited:3563ms(94.2%) ... notsent:224004
```

On `server` (`-m` prints socket memory):

```text
ESTAB 58872  0       192.168.2.10:7000 192.168.1.10:46000
   skmem:(r61752,rb65536,...)
```

Reading every field across both hosts:

- On `server`: `Recv-Q = 58872` bytes received and unread. `skmem:(r61752,rb65536,...)` shows
  61,752 bytes of kernel memory used, payload plus `sk_buff` metadata. That is out of a
  65,536-byte receive buffer (`rb65536`), 64 kilobytes (KB). With no room left, every ACK says
  `win 0`.
- On `client`: `bytes_acked:58873` confirms that the 58,872 payload bytes arrived, plus 1 for the
  synchronize (`SYN`) segment. `Send-Q` and `notsent:224004` show 224 KB sitting unsent in
  `client`'s send buffer. `socat` is blocked, holding the remaining ~1.7 MB.
- `timer:(persist,484ms,0)` and `backoff:2`: the persist timer is running and has already doubled
  twice. `/tmp/zw.txt` shows probes at ~0.6 s, 1.1 s, 2 s and 4 s. Zero packets were lost.
- `rwnd_limited:3563ms(94.2%)`: for 94.2% of the time `client` had data to send, the **receive
  window** blocked it, not the network. Whenever a transfer is slow, `rwnd_limited` points straight
  at the receiver.

Leave `slowreader` running; it does no harm.

Here is a fresh run of Task 1 in the capture's own times:

```show
title: A receiver that falls behind, in a real capture
text: Step through the end of Task 1's transfer, the zero window and client's probes.
simplifies: "A fresh run of Task 1. The routers are left out and the data before the last window is cut; times are when client's capture saw each packet, counted from server's ACK offering 4,344 bytes."
scene:
  type: ladder
  parties: [client, server]
  from: "tcp-flow-control-receive-window Task 1, tcpdump and ss on both hosts (run, Dec 20)"
simulate:
  - caption: server's buffer is nearly full, so its ACK offers only 4,344 bytes. client fills exactly that with three 1,448-byte segments.
    send:
      - {from: server, to: client, label: "room for 4344 B (win 4344)", time: "0 ms"}
      - {from: client, to: server, label: "last 3 segments, 4344 B", time: "+0.06 ms"}
  - caption: slowreader still hasn't read a byte. server acknowledges everything and offers a window of 0, so client must stop sending, though the connection stays open.
    send: [{from: server, to: client, label: "full (win 0)", time: "+152.9 ms"}]
    mark: {client: {text: must wait, tone: warn}, server: {text: buffer full, tone: bad}}
  - caption: client's persist timer fires and it sends a probe with no new data, to make server answer with its current window. The answer is still 0.
    send:
      - {from: client, to: server, label: probe 1, time: "+605.8 ms"}
      - {from: server, to: client, label: still win 0, time: "+706.1 ms"}
  - caption: The timer doubles each time, so the gaps between probes grow, about 1 s and then 2 s.
    send:
      - {from: client, to: server, label: probe 2, time: "+1.662 s"}
      - {from: server, to: client, label: still win 0, time: "+1.762 s"}
      - {from: client, to: server, label: probe 3, time: "+3.582 s"}
      - {from: server, to: client, label: still win 0, time: "+3.682 s"}
  - caption: The next gap is about 3.7 s. Nothing was lost; every probe got its answer, one round trip later.
    send:
      - {from: client, to: server, label: probe 4, time: "+7.295 s"}
      - {from: server, to: client, label: still win 0, time: "+7.395 s"}
  - caption: ss agrees. server holds 58,872 unread bytes (Recv-Q), and client shows the persist timer running, already backed off twice (backoff:2), with 224,004 bytes waiting to be sent.
    mark: {client: {text: persist timer, tone: warn}, server: {text: Recv-Q 58872, tone: bad}}
```

Every `win 0` line in `/tmp/zw.txt` is an ACK like the one below. Read its two highlighted fields
together:

- The Acknowledgment Number says "I have every byte before this one".
- The Window, per RFC 9293 §3.1, is "the number of data octets beginning with the one indicated in
  the acknowledgment field" that the receiver will accept.

So the sender may send up to, but not including, ACK + window: here 58,873 + 0, so nothing new.

```figure
type: header
title: One of server's zero-window ACKs to client during Task 1
note: "TCP header layout from RFC 9293 §3.1; the numbers are from this lab's ss output, relative to the start of the connection as tcpdump prints them."
fields:
  - {name: Source Port, bits: 16, value: 7000}
  - {name: Destination Port, bits: 16, value: 46000}
  - {name: Sequence Number, bits: 32, about: "server sends no data, so this stays put"}
  - {name: Acknowledgment Number, bits: 32, value: 58873, highlight: true, about: "the next byte server expects: 58,872 bytes received, plus 1 for the SYN"}
  - {name: Data Offset, short: Off, bits: 4}
  - {name: Reserved, short: Rsv, bits: 4}
  - {name: Control Bits, short: Flags, bits: 8, value: ACK}
  - {name: Window, bits: 16, value: 0, highlight: true, about: "free bytes from the ACK number on; scaled when window scaling is on, but 0 is 0 at any scale"}
  - {name: Checksum, bits: 16}
  - {name: Urgent Pointer, short: Urgent, bits: 16}
  - {name: Options, bytes: var, about: "timestamps here (ss shows ts)"}
```

The field is only 16 bits, so on its own it can't offer more than 65,535 bytes. That's why RFC
9293 says the value "is shifted when the window scaling extension is used". The next lab,
`tcp-flow-control-window-scaling`, shows how both ends agree on that shift in their SYN segments.

```show
title: Where the 2 MB is waiting
text: Simulated, from the ss output above. Step through where each part of the transfer ends up.
tables:
  "bytes, by place":
    columns: [place, bytes]
    rows:
      - [socat's data (not yet written), "2,000,000"]
simulate:
  - caption: socat writes into client's send buffer and TCP sends what server's window allows. About 58,872 bytes cross the WAN and fill server's 64 KB receive buffer, which slowreader never reads.
    send:
      - {path: [client, r1, r2, server], label: "58,872 B", color: "#e8590c"}
    ports: {server:eth1: {text: Recv-Q 58872, tone: bad}}
    tables: {"bytes, by place": {set: [["server: Recv-Q (unread)", "58,872"]]}}
  - caption: server's ACKs say win 0. client stops sending; another 224 KB fills its send buffer, shown as Send-Q and notsent.
    send:
      - {path: [server, r2, r1, client], label: "ACK win 0", color: "#c92a2a"}
    ports: {client:eth1: {text: Send-Q 224004, tone: warn}}
    tables: {"bytes, by place": {set: [["client: Send-Q (unsent)", "224,004"]]}}
  - caption: With both buffers full, socat's write() blocks, holding the remaining 1.7 MB in the program itself.
    tables: {"bytes, by place": {set: [[socat's data (not yet written), "~1,717,000"]]}}
  - caption: client probes on its persist timer, at growing intervals. Each answer is still win 0, and nothing is lost along the way.
    send:
      - {path: [client, r1, r2, server], label: probe, color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: "win 0", color: "#c92a2a", at: 2.1}
```

```quiz
question: "`ss` on client shows `rwnd_limited:3563ms(94.2%)`. Where should you look to speed up the transfer?"
choices:
  - text: "At the WAN: it's too slow"
    why: "If the network were the limit, client would be cwnd-limited and you'd see losses or queueing, not a receive-window limit."
  - text: "At the receiver: its application or buffer is what held client back 94% of the time"
    correct: true
    why: "rwnd_limited counts time client had data but the receiver's window said no; here slowreader never reads."
  - text: "At client's send buffer, which is too small"
    why: "client's send buffer is full of data it may not send; growing it would only hold more waiting bytes."
```

```quiz
question: "server has been advertising `win 0` for a minute. What does client do?"
choices:
  - text: "Closes the connection after its retransmission limit"
    why: "The persist timer, unlike the RTO, never closes the connection on its own; a zero window is not a failure."
  - text: "Sends zero window probes at growing intervals, up to 120 seconds apart, and waits"
    correct: true
    why: "Each probe forces an ACK with the current window, so a lost window update can't deadlock the connection."
  - text: "Keeps sending data, and server drops it"
    why: "A sender must respect the advertised window; it sends only the probe."
```

```quiz
question: "slowreader's program never reads. Where do most of the 2 MB end up?"
choices:
  - text: "In server's receive buffer"
    why: "server's buffer is 64 KB; it holds only 58,872 bytes of payload."
  - text: "Lost in the network and later resent"
    why: "Nothing was lost; flow control stops the sender before data is sent that couldn't be held."
  - text: "In socat itself, blocked in write(), after client's 224 KB send buffer filled"
    correct: true
    why: "Back-pressure travels from the receiver's buffer to the sender's buffer to the sending program."
```

## Summary

- A sender obeys two limits: the receive window protects the receiver, and the congestion window protects
  the network.
- Arriving data waits in the receiver's socket buffer until the application reads it. As the buffer
  fills, every ACK offers a smaller window.
- A zero window stops the sender but keeps the connection open. The sender's own buffer then fills, and
  the sending application blocks.
- Nobody resends a lost window update. So the sender's persist timer sends probes that force an ACK with
  the current window.
- The persist timer doubles its waits, up to 120 seconds on Linux, and never closes a connection whose
  receiver keeps answering.
- You sent 2 MB to a program that never reads. The transfer stopped at 58,872 bytes with nothing lost, and
  the sender was receive-window limited 94% of the time.
- A sender that is receive-window limited points at the receiver, not at the network.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Flow control | Limiting the sender to protect the receiver | Flow control versus congestion control |
| Receive window (rwnd) | The free bytes left in the receiver's socket buffer, carried in every ACK | Flow control versus congestion control |
| Congestion window (cwnd) | The sender's second limit, which protects the network | Flow control versus congestion control |
| Zero window | An advertised window of 0: the buffer is full, so the sender must pause | The receive buffer, zero windows and the persist timer |
| Window update | A bare ACK that tells the sender the window has opened | The receive buffer, zero windows and the persist timer |
| Persist timer | The sender's timer that triggers probes while the peer's window is zero | The receive buffer, zero windows and the persist timer |
| Zero window probe | A small segment that forces an ACK carrying the current window | The receive buffer, zero windows and the persist timer |
| Silly window syndrome | Many tiny segments, caused by offering and filling tiny windows | The receive buffer, zero windows and the persist timer |

## Verify

```console
labctl check tcp-flow-control-receive-window
```

## Security lens

- Advertising a zero window costs the sender memory: data waits in its buffers for as long as the
  receiver likes, and the standard lets a receiver keep its window closed indefinitely, subject to the
  sender's resource limits (RFC 9293 §3.8.6.1). "Sockstress" (2008) showed that manipulating TCP
  state this way could exhaust a server's connection resources (CVE-2008-4609).
- Notice it: `ss -tno state established | grep -c persist` on a server shows how many of its
  connections are stuck in persist.
- Stop it: applications should time out idle transfers; web servers have a send timeout for this
  (`send_timeout` in nginx).

## Further consideration

1. The persist timer backs off up to 120 seconds on Linux but never
   gives up on its own while the receiver keeps answering. Why not, and who should decide when a stalled connection is dead?
2. How is a full receive buffer different from a lossy link, as seen from the sender? What would
   `ss -ti` show in each case?

## Reference

- [RFC 9293 §3.8.6](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.8.6): the window, zero windows and window probing (§3.8.6.1)
- [RFC 9293 §3.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.1): TCP header layout; the Window field counts octets from the acknowledgment number and is shifted under window scaling (What happened)
- [RFC 1122 §4.2.2.17](https://www.rfc-editor.org/rfc/rfc1122.html#page-92): probing zero windows; a connection stays open while the receiver keeps answering
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-o` timers, `-m` socket memory, `rwnd_limited`
- [CVE-2008-4609, Sockstress](https://nvd.nist.gov/vuln/detail/CVE-2008-4609), October 2008: connection queue exhaustion by manipulating the TCP state table (Security lens)
- [nginx send_timeout](https://nginx.org/en/docs/http/ngx_http_core_module.html#send_timeout): closes the connection if the client receives nothing within the timeout (default 60 s)
- [Linux include/net/tcp.h v6.8](https://github.com/torvalds/linux/blob/v6.8/include/net/tcp.h): TCP_RTO_MAX is 120 seconds, the cap on the persist timer's backoff
- [Linux net/ipv4/proc.c v6.8](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/proc.c): the TCPWinProbe, TCPToZeroWindowAdv and TCPFromZeroWindowAdv counters
- [RFC 9293 §3.8.6.2](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.8.6.2): silly window syndrome avoidance
- [RFC 1122 §4.2.3.3–4.2.3.4](https://www.rfc-editor.org/rfc/rfc1122.html#page-97): receiver and sender silly window avoidance
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_retries2`, `tcp_rmem`, `tcp_shrink_window` (default 0, the window is never shrunk), `tcp_adv_win_scale` (obsolete since Linux 6.6)
- [RFC 1122 §4.2.2.16](https://www.rfc-editor.org/rfc/rfc1122.html#page-91): a receiver should not shrink the window
- [Linux `tcp_output.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_output.c?h=v6.8): `tcp_xmit_probe_skb()` sends the probe at `snd_una - 1`; `tcp_select_window()` counts `TCPToZeroWindowAdv` and `TCPFromZeroWindowAdv`
- [Linux `tcp_timer.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_timer.c?h=v6.8): `tcp_probe_timer()` gives up after `tcp_retries2` unanswered probes
- [Linux `tcp.h` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h?h=v6.8): `__tcp_win_from_space()` sizes the window from the measured `scaling_ratio`
- [Wireshark User's Guide §7.5, TCP Analysis](https://www.wireshark.org/docs/wsug_html_chunked/ChAdvTCPAnalysis.html): definitions of "TCP Keep-Alive" and "TCP ZeroWindowProbe"
- D. Clark, ["Window and Acknowledgement Strategy in TCP" (RFC 813)](https://www.rfc-editor.org/rfc/rfc813.html), July 1982: §3 silly window syndrome described, §4 the receiver's and sender's cures (Going deeper: silly window syndrome)
