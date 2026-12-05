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
closes the connection on its own**.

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

For the broader overview of flow control and windows, see `tcp-primer`.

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
- [RFC 1122 §4.2.2.17](https://www.rfc-editor.org/rfc/rfc1122#section-4.2.2.17): probing zero windows
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-o` timers, `-m` socket memory, `rwnd_limited`
- [CVE-2008-4609, Sockstress](https://nvd.nist.gov/vuln/detail/CVE-2008-4609): resource exhaustion through TCP state (Security lens)
