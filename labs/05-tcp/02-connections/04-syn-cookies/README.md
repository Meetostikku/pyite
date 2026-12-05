# SYN floods and SYN cookies

## Scenario

`server` was built from an old image with one protection switched off. In this lab you attack its web
server with twenty small packets, watch real users get locked out, and then switch the protection
back on.

## Concepts for this lab

In `tcp-connections-handshake` you saw that a server allocates state when a `SYN` (synchronise)
arrives and completes the connection when the client's final `ACK` (acknowledgement) returns (see
`tcp-primer` for the full state machine). That brief interval between `SYN` and `ACK` creates an
asymmetry that attackers exploit.

### The two queues behind a listening socket

On Linux, every listening Transmission Control Protocol (TCP) socket actually has **two queues**:

1. **The SYN queue (half-open queue):** holds connections in `SYN-RECV` — `SYN` received, `SYN-ACK`
   sent, waiting for the client's final `ACK`. If no `ACK` arrives, Linux retransmits the `SYN-ACK`
   `net.ipv4.tcp_synack_retries` times (default **5**, at 1 s, 2 s, 4 s, 8 s, 16 s, then waits 32 s
   — roughly **63 seconds** total) before dropping the entry.
2. **The accept queue (completed queue):** holds fully `ESTABLISHED` connections waiting for the
   application to call `accept()`. Its maximum size is the smaller of the application's `listen()`
   backlog (shown as `Send-Q` in `ss -ltn`, here `5`) and `net.core.somaxconn`. Linux checks
   `sk_ack_backlog > sk_max_ack_backlog`, so a backlog of 5 actually permits **6** entries.

```mermaid
flowchart TD
  S["Arriving SYN"] --> SQ{"SYN queue<br/>(half-open, SYN-RECV)"}
  SQ -- "full" --> D["Drop (or send SYN cookie<br/>if tcp_syncookies = 1)"]
  SQ -- "send SYN-ACK,<br/>wait for ACK" --> A["Final ACK arrives"]
  A --> AQ["Accept queue<br/>(ESTABLISHED, backlog 6)"]
  AQ --> APP["Application calls accept()<br/>(new connected socket)"]
```

### Why a SYN flood works

A **SYN flood** (Request for Comments (RFC) 4987 §2) sends `SYN` packets with forged (spoofed)
source addresses that never reply. Sending a spoofed `SYN` costs the attacker one 40-byte packet and
zero state; receiving it forces the server to allocate a `SYN-RECV` slot and hold it for over a
minute. Once the queue fills, every subsequent `SYN` — including legitimate users' — is silently
dropped (`TcpExtTCPReqQFullDrop`).

### How SYN cookies eliminate server state

**SYN cookies** (RFC 4987 §3.6 and Appendix A), invented by Daniel J. Bernstein and Eric Schenk,
make the server **stateless** during the handshake when the SYN queue overflows. Instead of storing
a `SYN-RECV` entry, the server encodes the connection's essential parameters into the 32-bit Initial
Sequence Number (ISN) of its `SYN-ACK`:

- **5 bits:** a slow time counter `t` (incrementing every 64 seconds) so old cookies expire;
- **3 bits:** an index into a small table of 8 standard Maximum Segment Size (MSS) values;
- **24 bits:** a keyed cryptographic hash of the 4-tuple, the client's ISN, and `t`.

When a real client replies with `ACK (ack = cookie + 1)`, the server subtracts 1, recomputes the
hash using its secret key and recent `t` values, and — if it matches — creates the `ESTABLISHED`
socket directly from the `ACK` alone. Spoofed `SYN`s never send a valid `ACK`, so they consume zero
memory.

The trade-off is TCP options: a 32-bit ISN has room only for the MSS index. When TCP timestamps are
enabled, Linux hides window scale (4 bits), Selective Acknowledgement (SACK, 1 bit), and Explicit
Congestion Notification (ECN, 1 bit) in the lowest 6 bits of the `TSval` echo. Without timestamps,
a cookie connection loses window scaling and SACK — which is why Linux's default
`net.ipv4.tcp_syncookies = 1` activates cookies **only when the SYN queue is full**.

## Before you start

- `tcp-connections-handshake`: the three-way handshake.

## A queue of strangers

A SYN flood is like booking every table in a restaurant under false names: nobody comes, but nobody
else gets a table either.

```show
title: A SYN flood fills the queue
text: Simulated. Spoofed SYNs from 203.0.113.x fill server's queue; r1 drops the replies, and a real SYN finds no room.
live:
  link: r1:eth2
  filter: tcp port 80
  match: SYN
start:
  ports:
    server:eth1: {text: "queue 0/6", tone: ok}
simulate:
  - caption: The flood sends SYNs from addresses nobody owns, 203.0.113.1, .2 and so on.
    send:
      - {path: [client, r1, r2, server], label: "SYN from .1", color: "#c92a2a"}
    ports: {server:eth1: {text: "queue 1/6", tone: info}}
  - caption: server answers each one and remembers it. r1 has nowhere to deliver the SYN-ACK and drops it.
    send:
      - {path: [server, r2, r1], label: "SYN-ACK to .1", color: "#1c7ed6", drop: "no such host"}
  - caption: Six spoofed SYNs later the queue for port 80 is full, and each entry lasts a minute.
    send:
      - {path: [client, r1, r2, server], label: "SYNs .2 to .6", color: "#c92a2a"}
    ports: {server:eth1: {text: "queue 6/6 full", tone: bad}}
  - caption: A real user's SYN arrives. With no room and no SYN cookies, server drops it without a word.
    send:
      - {path: [client, r1, r2, server], label: "real SYN", color: "#e8590c", drop: "queue full"}
```

The web server asked for a backlog of 5 (the `Send-Q` you saw in `ss -ltn`), and Linux allows one
more, so its queue holds six half-open connections.

**Predict:** how many spoofed SYNs does it take to lock real users out, and for how long?

### What if: flood the web server

`client` has a tiny flood tool, `synflood`. It sends 20 SYNs, 20 a second, from `203.0.113.1` to
`.20`, addresses nobody owns; `r1` drops anything sent back to them. Run it, then try a real fetch:

```bash on:client
synflood 192.168.2.10 80
curl -s -m 5 -o /dev/null -w '%{http_code} after %{time_total}s\n' http://192.168.2.10/
```

```bash on:server
ss -tn state syn-recv
nstat -az TcpExtTCPReqQFullDrop TcpExtSyncookiesSent
```

```text
000 after 5.001681s
...
TcpExtTCPReqQFullDrop           19                 0.0
TcpExtSyncookiesSent            0                  0.0
```

Twenty packets, about a kilobyte, and the web server is unreachable for roughly a minute: six
entries sit in `SYN-RECV`, and every other `SYN` — the remaining 14 flood packets plus the `SYN`
retries `curl` sent — was counted as dropped in `TcpExtTCPReqQFullDrop`. `curl` printed `000`
(no Hypertext Transfer Protocol (HTTP) status received) after hitting its 5-second timeout.

## SYN cookies: answer without remembering

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C->>S: SYN
  Note right of S: queue full: store nothing
  S->>C: SYN-ACK seq = cookie
  C->>S: ACK ack = cookie + 1
  Note right of S: check the hash, open the connection
```

**Task 1.** Switch SYN cookies back on, the Linux default the old image had turned off. Then flood
again and fetch:

```bash on:server
sysctl -w net.ipv4.tcp_syncookies=1
```

```bash on:client
synflood 192.168.2.10 80 10
curl -s -m 5 -o /dev/null -w '%{http_code} after %{time_total}s\n' http://192.168.2.10/
```

```bash on:server
nstat -az TcpExtTCPReqQFullDoCookies TcpExtSyncookiesSent TcpExtSyncookiesRecv
```

### What happened

`curl` got `200` in about 90 ms, even with the SYN queue still full of spoofed entries. Reading the
three `nstat` counters:

- `TcpExtTCPReqQFullDoCookies`: number of times the SYN queue was full and the kernel chose to issue
  a SYN cookie instead of dropping the `SYN`.
- `TcpExtSyncookiesSent`: total `SYN-ACK` packets sent carrying a cookie ISN (both for flood `SYN`s
  and for `curl`'s `SYN`).
- `TcpExtSyncookiesRecv`: valid client `ACK`s whose cookie hash verified — here, `curl`'s `ACK`,
  which opened a real `ESTAB` connection without ever occupying a `SYN-RECV` slot.

Because timestamps are still switched off on `client` (from `tcp-connections-handshake`), this
cookie connection could not encode window scaling or SACK in `TSval`. Simply raising the backlog
would only raise the number of spoofed packets a flood needs; SYN cookies remove the server-side
state bottleneck altogether.

## Verify

```console
labctl check tcp-connections-syn-cookies
```

## Security lens

- A SYN flood needs no connection and no reply, so the sender can hide behind any source address. In
  September 1996 floods like this from forged addresses knocked the New York Internet provider Panix
  off the air for hours at a time, over several days: the first such attack made public.
- Notice it: many `SYN-RECV` entries from scattered addresses in `ss -tn state syn-recv`, and
  `TcpExtTCPReqQFullDrop` or `TcpExtSyncookiesSent` rising in `nstat`.
- Stop it: SYN cookies on every server (`net.ipv4.tcp_syncookies=1`); providers that refuse packets
  with source addresses that aren't theirs stop the spoofing at its source (`inet-anti-spoofing`).

## Further consideration

1. A firewall in front of the server could answer every SYN itself and only open a connection to the
   server once the client finishes the handshake. What does that protect, and what new weak point
   does it add?
2. What would change in this lab if the spoofed addresses belonged to real hosts that answer an
   unexpected SYN-ACK with a RST (reset)?

## Reference

- [RFC 4987 §2](https://www.rfc-editor.org/rfc/rfc4987#section-2): the SYN flooding attack, including the 1996 attacks
- [RFC 4987 §3.6](https://www.rfc-editor.org/rfc/rfc4987#section-3.6) and Appendix A: SYN cookies
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_syncookies`, `tcp_synack_retries`
- [listen(2)](https://man7.org/linux/man-pages/man2/listen.2.html): the backlog and `somaxconn`
