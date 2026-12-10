# The receive window and a reader that stops

## Scenario

The office (`client`) sends backups to an old box, `server`, in the data centre. Tonight's link is
long: 20 Mbit/s but 50 ms each way, so a round trip takes 100 ms. Before tuning anything, you'll see
how the receiver controls the sender's speed, by starting a program on `server` that accepts data and
then stops reading.

| Node | Role | Address |
|---|---|---|
| `client` | office PC, the sender | `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | office router (FRR) | eth1 `192.168.1.1/24`, eth2 `10.0.1.0/31` → r2 |
| `r2` | data centre router (FRR) | eth1 `10.0.1.1/31`, eth2 `192.168.2.1/24` |
| `server` | old backup box: a Transmission Control Protocol (TCP) sink on port 9000, iperf3 on 5201, `slowreader` | `192.168.2.10/24` |

## Concepts for this lab

### Flow control versus congestion control

A TCP sender is bound by **two** independent limits and may never have more unacknowledged bytes in
flight than the smaller of the two:

- **Flow control (the receive window, `rwnd`):** protects the *receiver*. Every acknowledgement
  (ACK) carries a 16-bit window field telling the sender how many free bytes remain in the
  receiver's socket buffer (Request for Comments (RFC) 9293 §3.8.6).
- **Congestion control (the congestion window, `cwnd`):** protects the *network* (routers and links
  in between), covered in `tcp-congestion-control`.

This series focuses on flow control: how the receiver's buffer, window scaling and the path's
bandwidth-delay product (BDP) govern throughput.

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
  - caption: server's program slows down, and its ACKs offer only 8 KB. client may only have 8 KB in flight, however fast the WAN is.
    send:
      - {path: [server, r2, r1, client], label: "ACK win 8 KB", color: "#c2255c"}
    tables: {"client: limits": {set: [[rwnd (server's free buffer), "8"], [may be in flight, "8"]]}}
```

### The receive buffer, zero windows and the persist timer

Arriving TCP segments wait in the receiving socket's kernel buffer (`Recv-Q`) until the application
calls `read()` to copy them out. If the application falls behind — a slow disk, a busy thread, or a
program that stops reading — `Recv-Q` fills up, and the receiver advertises a shrinking `rwnd` in
every ACK.

When the buffer fills completely, the receiver advertises **`win 0`** (a **zero window**). The
sender must immediately pause transmitting data, leaving remaining application bytes queued in its
own send buffer (`Send-Q`). Once `Send-Q` also fills, the sending application's `write()` call
blocks.

A zero window creates a classic deadlock risk: when the receiver eventually reads data and frees
space, it sends a pure **window update** ACK (`win > 0`). Because bare ACKs are not acknowledged, if
that single window update is lost, the receiver waits for data while the sender waits forever for a
window update.

TCP prevents that deadlock with the **persist timer** (RFC 9293 §3.8.6.1, RFC 1122 §4.2.2.17):
while the peer's window is zero, the sender periodically transmits a **Zero Window Probe** (1 byte
of new data, or a probe segment) to force an ACK carrying the current window. The persist timer
backs off exponentially from the current retransmission timeout (RTO) up to **120 seconds** on Linux
(60 seconds on older Berkeley Software Distribution (BSD) stacks) and — unlike the RTO — **never
closes a connection whose receiver keeps answering the probes** (RFC 1122 §4.2.2.17). Only if the
probes themselves go unanswered, because the receiver has vanished, does Linux give up, after
`net.ipv4.tcp_retries2` (15) unanswered probes.

<details class="deeper"><summary>Going deeper: what a Linux window probe looks like on the wire</summary>

RFC 9293 lets the probe carry one byte of new data, which the receiver drops (no room) but must
answer. Linux usually sends something cheaper: a **zero-length segment whose sequence number is one
below the oldest unacknowledged byte** (`SND.UNA − 1`). The receiver sees an old, already-received
sequence number, which by the rules must draw an immediate ACK carrying the current window. Because
that is exactly the shape of a keepalive, Wireshark often labels Linux's window probes "TCP
Keep-Alive" rather than "TCP ZeroWindowProbe"; the clue is that they appear only while the peer
advertises `win 0`. Counters: `TcpExtTCPWinProbe` on the sender, and the receiver's
`TcpExtTCPFromZeroWindowAdv` and `TcpExtTCPToZeroWindowAdv` count windows opening and closing.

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
dutifully send 10-byte segments, each carrying 40 or more bytes of headers. RFC 9293 §3.8.6.2 (from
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

**Why the window is smaller than the buffer.** The 64 kilobyte (KB) buffer counts kernel memory, not payload:
each segment sits in an `sk_buff` with a few hundred bytes of metadata, so 58,872 payload bytes used
61,752 bytes of buffer in the output above. Linux therefore advertises less than `rb`. Older kernels
reserved a fixed fraction (`net.ipv4.tcp_adv_win_scale`); since Linux 6.6 the kernel measures the
real payload-to-memory ratio of the traffic it receives and sizes the window from that.

</details>

## Before you start

- `tcp-reliability-timeout`: ACKs and the round trip.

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
megabytes (MB). How much will actually leave `client`? Where will the rest wait?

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
  61,752 bytes of kernel memory used (payload plus `sk_buff` metadata) out of a 65,536-byte
  (64 kilobyte (KB)) receive buffer (`rb65536`). With no room left, every ACK says `win 0`.
- On `client`: `bytes_acked:58873` confirms the 58,872 payload bytes (plus 1 for `SYN`) arrived.
  `Send-Q` and `notsent:224004` show 224 KB sitting unsent in `client`'s send buffer, while `socat`
  is blocked holding the remaining ~1.7 MB.
- `timer:(persist,484ms,0)` and `backoff:2`: the persist timer is running and has already doubled
  twice (probes at ~0.6 s, 1.1 s, 2 s, 4 s in `/tmp/zw.txt`), and zero packets were lost.
- `rwnd_limited:3563ms(94.2%)`: for 94.2% of the time `client` had data to send, it was blocked by
  the **receive window**, not the network. Whenever a transfer is slow, `rwnd_limited` points
  straight at the receiver. Leave `slowreader` running; it does no harm.

Every `win 0` line in `/tmp/zw.txt` is an ACK like the one below. Read its two highlighted fields
together. The Acknowledgment Number says "I have every byte before this one"; the Window, per
RFC 9293 §3.1, is "the number of data octets beginning with the one indicated in the
acknowledgment field" that the receiver will accept. So the sender may send up to, but not
including, ACK + window: here 58,873 + 0, nothing new.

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
9293 says the value "is shifted when the window scaling extension is used": the next lab,
`tcp-flow-control-window-scaling`, shows how both ends agree on that shift in their synchronize (SYN) segments.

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

## Verify

```console
labctl check tcp-flow-control-receive-window
```

## Security lens

- Advertising a zero window costs the sender memory: data waits in its buffers for as long as the
  receiver likes. An attacker can open many connections to a server, download something, then
  advertise zero and never read, tying up the server's send buffers (the "Sockstress" attacks of
  2008).
- Notice it: `ss -tno state established | grep -c persist` on a server shows how many of its
  connections are stuck in persist.
- Stop it: applications should time out idle transfers; web servers have a send timeout for this
  (`send_timeout` in nginx).

## Further consideration

1. The persist timer backs off up to 120 seconds on Linux (60 seconds on older stacks) but never
   gives up on its own. Why not, and who should decide when a stalled connection is dead?
2. How is a full receive buffer different from a lossy link, as seen from the sender? What would
   `ss -ti` show in each case?

## Reference

- [RFC 9293 §3.8.6](https://www.rfc-editor.org/rfc/rfc9293#section-3.8.6): the window, zero windows and window probing (§3.8.6.1)
- [RFC 9293 §3.1](https://www.rfc-editor.org/rfc/rfc9293#section-3.1): TCP header layout; the Window field counts octets from the acknowledgment number and is shifted under window scaling (What happened)
- [RFC 1122 §4.2.2.17](https://www.rfc-editor.org/rfc/rfc1122#section-4.2.2.17): probing zero windows
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-o` timers, `-m` socket memory, `rwnd_limited`
- [CVE-2008-4609, Sockstress](https://nvd.nist.gov/vuln/detail/CVE-2008-4609): resource exhaustion through TCP state (Security lens)

- [RFC 9293 §3.8.6.2](https://www.rfc-editor.org/rfc/rfc9293#section-3.8.6.2): silly window syndrome avoidance
- [RFC 1122 §4.2.3.3–4.2.3.4](https://www.rfc-editor.org/rfc/rfc1122#section-4.2.3.3): receiver and sender silly window avoidance
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_retries2`, `tcp_rmem`, `tcp_adv_win_scale`
- [RFC 1122 §4.2.2.17](https://www.rfc-editor.org/rfc/rfc1122#section-4.2.2.17): zero-window probes; a connection stays open while the receiver keeps answering
- [RFC 1122 §4.2.2.16](https://www.rfc-editor.org/rfc/rfc1122#section-4.2.2.16): a receiver should not shrink the window
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_shrink_window` (default 0, the window is never shrunk); `tcp_adv_win_scale` (obsolete since Linux 6.6)
- [Linux `tcp_output.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_output.c?h=v6.8): `tcp_xmit_probe_skb()` sends the probe at `snd_una - 1`; `tcp_select_window()` counts `TCPToZeroWindowAdv` and `TCPFromZeroWindowAdv`
- [Linux `tcp_timer.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_timer.c?h=v6.8): `tcp_probe_timer()` gives up after `tcp_retries2` unanswered probes
- [Linux `tcp.h` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h?h=v6.8): `__tcp_win_from_space()` sizes the window from the measured `scaling_ratio`
- [Wireshark User's Guide §7.5, TCP Analysis](https://www.wireshark.org/docs/wsug_html_chunked/ChAdvTCPAnalysis.html): definitions of "TCP Keep-Alive" and "TCP ZeroWindowProbe"
