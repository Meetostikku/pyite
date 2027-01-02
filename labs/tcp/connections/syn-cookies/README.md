# SYN floods and SYN cookies

## Introduction

**The problem.** In `tcp-connections-handshake` you saw the server's side of the handshake. It sets aside memory
when a `SYN` (synchronize) arrives. It completes the connection when the client's final `ACK`
(acknowledgment) returns. (See `tcp-primer` for the full state machine.) Between those two moments
the server is holding memory for a client that hasn't proved it exists. Attackers exploit that gap.

**Where it came from.** The weakness was known for years before it was used. Bill Cheswick and Steve Bellovin saw the weakness as early as
1994. They wrote a paragraph about it for their firewall book, then took it out. No defense was developed
in the next two years. In 1996 Phrack magazine published a description with a working tool, and by
September of that year attacks were being seen in the wild ([Request for Comments (RFC) 4987
§2.1](https://www.rfc-editor.org/rfc/rfc4987.html#section-2.1)).

**Ten days from attack to idea.** Mail service at Panix, a New York provider, was shut down by a SYN flood
starting on 6 September 1996. Security experts generally thought the problem had no solution: any limit on
the queue can be exceeded. Daniel J. Bernstein pointed out the cookie idea on 16 September, and he and Eric Schenk worked
out the details over the next few weeks. Jeff Weisberg released a version for SunOS in October 1996, and
Schenk released one for Linux in February 1997 ([Bernstein, SYN
cookies](https://cr.yp.to/syncookies.html)).

**Where this lab fits.** This is the last of four labs in the connections series, after
`tcp-connections-sockets`, `tcp-connections-handshake` and `tcp-connections-closing`. It returns to
the handshake's middle step, the half-open connection, and shows how a server keeps answering real
users when its queue of half-open connections overflows. The reliability series starts next, with
`tcp-reliability-timeout`.

## Before you start

- `tcp-connections-handshake`: the three-way handshake, initial sequence numbers, and the options a synchronize
  (SYN) packet carries.
- The sockets lab earlier in this series: the listen backlog, the accept queue and the 4-tuple.

## Scenario

`server` was built from an old image with one protection switched off. In this lab you attack its web
server with twenty small packets, watch real users get locked out, and then switch the protection
back on.

## Concepts for this lab

### The two queues behind a listening socket

On Linux, every listening Transmission Control Protocol (TCP) socket actually has **two queues**:

1. **The SYN queue (half-open queue):** holds connections in `SYN-RECV`. The `SYN` has arrived and
   the `SYN-ACK` has gone out; the server waits for the client's final `ACK`. If no `ACK` arrives,
   Linux resends the `SYN-ACK` `net.ipv4.tcp_synack_retries` times. The default is **5**, at 1 s,
   2 s, 4 s, 8 s and 16 s. Then it waits 32 s more, roughly **63 seconds** in all, before dropping
   the entry.
2. **The accept queue (completed queue):** holds fully `ESTABLISHED` connections, waiting for the
   application to call `accept()`. Its maximum size is the smaller of two numbers: the
   application's `listen()` backlog (shown as `Send-Q` in `ss -ltn`, here `5`) and
   `net.core.somaxconn`. Linux checks `sk_ack_backlog > sk_max_ack_backlog`, so a backlog of 5
   actually permits **6** entries.

```mermaid
flowchart TD
  S["Arriving SYN"] --> SQ{"SYN queue<br/>(half-open, SYN-RECV)"}
  SQ -- "full" --> D["Drop (or send SYN cookie<br/>if tcp_syncookies = 1)"]
  SQ -- "send SYN-ACK,<br/>wait for ACK" --> A["Final ACK arrives"]
  A --> AQ["Accept queue<br/>(ESTABLISHED, backlog 6)"]
  AQ --> APP["Application calls accept()<br/>(new connected socket)"]
```

```show
title: A connection passes through both queues
text: Simulated. Step through one real connection, then one whose client never answers.
tables:
  "server: port 80 queues":
    columns: [queue, entries, holds]
    rows:
      - [SYN queue, "0", "-"]
      - [accept queue, "0 of 6", "-"]
simulate:
  - caption: client's SYN reaches server's listening socket on port 80. server sends a SYN-ACK and keeps a half-open entry, state SYN-RECV, in the SYN queue.
    send:
      - {path: [client, r1, r2, server], label: SYN, color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: SYN-ACK, color: "#1c7ed6", at: 2.1}
    tables: {"server: port 80 queues": {set: [[SYN queue, "1", client · SYN-RECV]]}}
  - caption: client's final ACK arrives. The entry leaves the SYN queue and a full ESTABLISHED socket joins the accept queue.
    send:
      - {path: [client, r1, r2, server], label: ACK, color: "#1c7ed6"}
    tables: {"server: port 80 queues": {set: [[SYN queue, "0", "-"], [accept queue, "1 of 6", client · ESTAB]]}}
  - caption: The web server calls accept() and takes the socket. Both queues are empty again.
    tables: {"server: port 80 queues": {set: [[accept queue, "0 of 6", "-"]]}}
  - caption: Another SYN arrives, but this client never answers the SYN-ACK. server resends the SYN-ACK at 1, 2, 4, 8 and 16 seconds and holds the entry about 63 seconds before giving up.
    send:
      - {path: [client, r1, r2, server], label: SYN, color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: SYN-ACK (resent ×5), color: "#1c7ed6", at: 2.1}
    ports: {server:eth1: {text: SYN-RECV ~63 s, tone: warn}}
    tables: {"server: port 80 queues": {set: [[SYN queue, "1", silent client · SYN-RECV]]}}
```

### Why a SYN flood works

A **SYN flood** (Request for Comments (RFC) 4987 §2) sends `SYN` packets with forged (spoofed)
source addresses that never reply. The costs are lopsided:

- **The attacker** spends one 40-byte packet per `SYN`, and keeps no state.
- **The server** must allocate a `SYN-RECV` slot for each one, and hold it for over a minute.

Once the queue fills, every later `SYN` is silently dropped, real users' included. The kernel counts
each drop in `TcpExtTCPReqQFullDrop`.

<details class="deeper"><summary>Going deeper: what "the SYN queue" is in a modern kernel</summary>

The "two queues" picture is how Linux behaves, but in current kernels the half-open entries don't sit
in a separate list. Each is a small `request_sock` inserted into the same established hash table as
full connections. So the final ACK finds it with an ordinary 4-tuple lookup. The listener only keeps a **count** of
its half-open entries and compares it with the backlog to decide "full"
(`inet_csk_reqsk_queue_is_full()`). In this lab's run, a backlog of 5 let six half-open entries in. `net.ipv4.tcp_max_syn_backlog`
adds a second limit, used when cookies are off. Once fewer than a quarter of those slots remain, the
kernel starts dropping SYNs from addresses it hasn't recently confirmed.

The retransmitted SYN-ACKs matter during a flood. Each spoofed entry earns five more SYN-ACKs, so a
flood of N SYNs makes the server send up to 6·N packets towards addresses that may belong to real
hosts. That is extra traffic aimed at the spoofed addresses. Lowering `tcp_synack_retries` shortens how long
each entry lives, but a real client whose first SYN-ACK was lost then gets fewer resends.

</details>

### How SYN cookies eliminate server state

**The idea.** If the server can't afford to remember a half-open connection, it can hand that
state to the client to carry. The client brings it back in its final `ACK`, and only a real client
will.

**SYN cookies** make the server **stateless** during the handshake when the SYN queue overflows (RFC
4987 §3.6 and Appendix A). They were devised by Daniel J. Bernstein, who worked out the details with
Eric Schenk ([Bernstein, SYN cookies](https://cr.yp.to/syncookies.html)).

Instead of storing a `SYN-RECV` entry, the server encodes the connection's essential details into
the 32-bit Initial Sequence Number (ISN) of its `SYN-ACK`. Bernstein's original layout is the
easiest to follow. (Linux packs the same ideas slightly differently; see the fold below.)

- **5 bits:** a slow time counter `t` (incrementing every 64 seconds) so old cookies expire;
- **3 bits:** an index into a small table of 8 standard Maximum Segment Size (MSS) values;
- **24 bits:** a keyed cryptographic hash of the 4-tuple, the client's ISN, and `t`.

A real client replies with `ACK (ack = cookie + 1)`. The server subtracts 1 and recomputes the
hash, using its secret key and recent `t` values. If it matches, the server creates the
`ESTABLISHED` socket directly from that `ACK`. Spoofed `SYN`s never send a valid `ACK`, so they use
no memory at all.

<details class="deeper"><summary>Going deeper: how Linux really builds and checks a cookie</summary>

Linux's `cookie_v4_init_sequence()` (in `net/ipv4/syncookies.c`) computes, with two secret keys:

```text
cookie = hash1(4-tuple, key1) + client ISN
       + (minute counter << 24)
       + ((hash2(4-tuple, minute counter, key2) + MSS index) mod 2²⁴)
```

The top 8 bits carry a counter that ticks once a minute. The low 24 bits carry a second hash plus
the MSS index. On the final ACK the kernel checks it in four steps:

1. It subtracts the parts it can recompute: `hash1`, and the client's ISN (the ACK's sequence
   number minus 1).
2. It reads the counter.
3. It rejects cookies more than two minutes old.
4. It subtracts `hash2` and checks that what's left is a valid index.

The MSS table for IPv4 has only four entries, 536, 1300, 1440 and 1460 (two bits); IPv6 has its own
four. The server picks the largest entry not above the client's offered MSS, so a client offering
1400 gets 1300. That is a second, quieter cost of cookies besides lost options.

`net.ipv4.tcp_syncookies` takes three values: 0 (never), 1 (only when the SYN queue overflows, the
default) and 2 (always, mostly for testing). Each cookie verification costs two hash computations, so the cost
moves from memory to computation.

</details>

```show
title: The SYN-ACK carries the state instead of server
text: Simulated. Step through a cookie handshake while the queue is full.
start:
  ports: {server:eth1: {text: SYN queue full, tone: bad}}
tables:
  "server: what it stores for client":
    columns: [item, value]
    rows:
      - [SYN-RECV entry, none]
simulate:
  - caption: client's SYN arrives while the SYN queue is full. With cookies on, server stores nothing.
    send:
      - {path: [client, r1, r2, server], label: "SYN seq=x mss 1460", color: "#1c7ed6"}
  - caption: server builds its ISN from a time counter, the MSS index, and a keyed hash of the 4-tuple, x and the time. That 32-bit number is the cookie, and it goes out as the SYN-ACK's sequence number.
    send:
      - {path: [server, r2, r1, client], label: "SYN-ACK seq=cookie", color: "#1c7ed6"}
  - caption: A real client answers with ack = cookie + 1. A spoofed source never would, so a flood leaves nothing behind.
    send:
      - {path: [client, r1, r2, server], label: "ACK ack=cookie+1", color: "#1c7ed6"}
  - caption: server subtracts 1, recomputes the hash with its secret key, and it matches. It builds the ESTABLISHED socket straight from this ACK, with the MSS taken out of the cookie.
    ports: {server:eth1: {text: ESTAB via cookie, tone: ok}}
    tables: {"server: what it stores for client": {set: [[SYN-RECV entry, never had one], [socket, ESTAB · MSS from cookie]]}}
```

**The trade-off is TCP options.** A 32-bit ISN has room only for the MSS index. When TCP
timestamps are on, Linux hides three more options in the lowest 6 bits of the `TSval` echo: window
scale (4 bits), Selective Acknowledgment (SACK, 1 bit), and Explicit Congestion Notification (ECN,
1 bit). Without timestamps, a cookie connection loses window scaling and SACK. RFC 4987 §3.6 lists these and other drawbacks. Linux's
default, `net.ipv4.tcp_syncookies = 1`, uses cookies **only when the SYN queue is full**.

Here is that trick in the cookie `SYN-ACK`'s Timestamps option. The server sends its current
timestamp, rounded down so the low 6 bits are free. It writes the client's options into those bits
(`cookie_init_timestamp()`). The client must echo the value back unchanged, in the Timestamp Echo
Reply of its final `ACK` (RFC 7323 §3). The server reads the options from there:

```figure
type: header
title: TSval in server's cookie SYN-ACK, with the client's options in the low 6 bits
note: "Timestamps option from RFC 7323 §3; bit layout from Linux net/ipv4/syncookies.c (TSBITS, TS_OPT_*)."
fields:
  - {name: Timestamp, bits: 26, about: "server's clock, rounded down to a multiple of 64"}
  - {name: ECN, bits: 1, about: "set if the client asked for ECN"}
  - {name: SACK, bits: 1, highlight: true, about: "set if the client offered SACK"}
  - {name: Window scale, short: WS, bits: 4, highlight: true, about: "the client's shift count; 15 (all ones) means it sent none"}
```

The client's own window scale fits because a shift count is at most 14 (RFC 7323 §2.2), so
`1111` is free to mean "none". Adding the option bits could put the value ahead of the current
clock. Then Linux subtracts one more step of 64, so the timestamp it sends is never in the future.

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

The web server asked for a backlog of 5 (the `Send-Q` you saw in `ss -ltn`). In this lab's run its
queue held six half-open connections.

**Predict:** how many spoofed SYNs does it take to lock real users out, and for how long?

### What if: flood the web server

`client` has a tiny flood tool, `synflood`. It sends 20 SYNs, 20 a second, from `203.0.113.1` to
`.20`. Nobody owns those addresses, and `r1` drops anything sent back to them. Run it, then try a
real fetch:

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

Twenty packets, about a kilobyte, and the web server is unreachable for roughly a minute. Six
entries sit in `SYN-RECV`. Every other `SYN` was counted as dropped in `TcpExtTCPReqQFullDrop`: the
remaining 14 flood packets, plus the `SYN` retries `curl` sent. `curl` printed `000` (no Hypertext
Transfer Protocol (HTTP) status received) after hitting its 5-second timeout.

```quiz
question: "Why does a SYN flood with spoofed source addresses cost the attacker so little and the server so much?"
choices:
  - text: "Each spoofed SYN is one small packet with no state, but it makes the server keep a SYN-RECV entry for about a minute"
    correct: true
    why: "The flood never answers, because the SYN-ACKs go to addresses nobody owns. Six entries are enough to fill this server's queue for port 80."
  - text: "The attacker needs huge bandwidth to fill the server's link"
    why: "This lab's flood is 20 packets, about a kilobyte. The queue, not the link, is what fills."
  - text: "The server has to finish each handshake before it can drop it"
    why: "It can't finish them: no ACK ever comes. The entries just time out."
```

```quiz
question: "During the flood, curl's real SYN reaches `server`. What happens to it with SYN cookies off?"
choices:
  - text: "server sends a reset (RST) so curl fails at once"
    why: "A full queue drops the SYN silently and counts it in `TcpExtTCPReqQFullDrop`; nothing is sent back."
  - text: "It is dropped silently, and curl retries until its 5-second timeout"
    correct: true
    why: "The SYN queue is full of spoofed entries, so the SYN is dropped. That's why curl printed 000 after 5 seconds."
  - text: "It replaces the oldest spoofed entry in the queue"
    why: "Linux doesn't evict half-open entries for new SYNs; they wait out their SYN-ACK retries."
```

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

- `TcpExtTCPReqQFullDoCookies`: how many times the SYN queue was full and the kernel sent a SYN
  cookie instead of dropping the `SYN`.
- `TcpExtSyncookiesSent`: all `SYN-ACK` packets sent with a cookie ISN, for the flood `SYN`s and for
  `curl`'s `SYN`.
- `TcpExtSyncookiesRecv`: valid client `ACK`s whose cookie hash checked out. Here that is `curl`'s
  `ACK`. It opened a real `ESTAB` connection without ever taking a `SYN-RECV` slot.

```show
title: The flood again, with SYN cookies on
text: Simulated, with the counters of a real Task 1 run (the terminal card below). Step through the same flood and a fetch that now gets through.
start:
  ports: {server:eth1: {text: "queue 6/6 full", tone: bad}}
tables:
  "server: nstat":
    columns: [counter, value]
    rows:
      - [TcpExtSyncookiesSent, "0"]
      - [TcpExtSyncookiesRecv, "0"]
simulate:
  - caption: Spoofed SYNs keep arriving. The queue is full, so server answers each with a cookie SYN-ACK and stores nothing; r1 drops the SYN-ACKs.
    send:
      - {path: [client, r1, r2, server], label: "SYNs from 203.0.113.x", color: "#c92a2a"}
      - {path: [server, r2, r1], label: cookie SYN-ACKs, color: "#1c7ed6", at: 2.1, drop: no such host}
    tables: {"server: nstat": {set: [[TcpExtSyncookiesSent, "4"]]}}
  - caption: curl's real SYN also gets a cookie SYN-ACK, and curl answers it.
    send:
      - {path: [client, r1, r2, server], label: real SYN, color: "#e8590c"}
      - {path: [server, r2, r1, client], label: "SYN-ACK seq=cookie", color: "#1c7ed6", at: 2.1}
      - {path: [client, r1, r2, server], label: "ACK cookie+1", color: "#e8590c", at: 4.2}
    tables: {"server: nstat": {set: [[TcpExtSyncookiesSent, "5"], [TcpExtSyncookiesRecv, "1"]]}}
  - caption: The cookie checks out, so server opens the connection without a SYN-RECV slot and the page comes back with 200 in about 90 ms.
    send:
      - {path: [server, r2, r1, client], label: HTTP 200, color: "#c2255c"}
    ports: {client:eth1: {text: "200 · 90 ms", tone: ok}}
```

```show
title: Task 1 in the hosts' own words
text: Step through the fetch on client and the counters on server, from a real run of Task 1 right after the What-if flood.
simplifies: curl's result and three nstat counters; the flood tool's report and the commands between are left out.
scene:
  - {type: terminal, id: srv, host: server, prompt: "#", from: "tcp-connections-syn-cookies Task 1, sysctl and nstat (run, Dec 20)"}
  - {type: terminal, id: cli, host: client, prompt: "#", from: "tcp-connections-syn-cookies Task 1, synflood and curl (run, Dec 20)"}
simulate:
  - caption: Cookies are on again on server.
    run:
      srv: {cmd: "sysctl -w net.ipv4.tcp_syncookies=1", out: "net.ipv4.tcp_syncookies = 1", hl: {"= 1": ok}}
  - caption: A second flood of 10 spoofed SYNs arrives while the first flood's entries still fill the queue.
    run:
      cli: {cmd: synflood 192.168.2.10 80 10, out: "sent 10 SYNs to 192.168.2.10:80 from 203.0.113.1-10", hl: {"10 SYNs": warn}}
  - caption: This time the real fetch gets its page in 87 ms, instead of timing out after 5 seconds.
    run:
      cli:
        cmd: "curl -s -m 5 -o /dev/null -w '%{http_code} after %{time_total}s\\n' http://192.168.2.10/"
        out: "200 after 0.087133s"
        hl: {"200 after 0.087133s": ok}
  - caption: "The queue was full 5 times, so 5 SYN-ACKs went out with a cookie instead of a stored entry: 4 for flood SYNs and 1 for curl's."
    run:
      srv:
        cmd: nstat -az TcpExtTCPReqQFullDoCookies TcpExtSyncookiesSent TcpExtSyncookiesRecv
        out: |
          TcpExtSyncookiesSent            5                  0.0
          TcpExtSyncookiesRecv            1                  0.0
          TcpExtTCPReqQFullDoCookies      5                  0.0
        hl: {"TcpExtTCPReqQFullDoCookies      5": warn, "TcpExtSyncookiesSent            5": info}
  - caption: Only one ACK came back with a valid cookie, curl's. The spoofed addresses never answer, so their cookies cost server nothing.
    run:
      srv: {out: "TcpExtSyncookiesRecv            1                  0.0", hl: {"TcpExtSyncookiesRecv            1": ok}}
```

Timestamps are still switched off on `client` (from `tcp-connections-handshake`). So this cookie
connection could not encode window scaling or SACK in `TSval`.

Why not just raise the backlog? That would only raise the number of spoofed packets a flood needs.
SYN cookies remove the server-side state bottleneck altogether.

```quiz
question: "With SYN cookies on, why do the spoofed SYNs no longer lock out real users?"
choices:
  - text: "server stops answering spoofed SYNs because it recognizes the fake addresses"
    why: "server can't tell a spoofed SYN from a real one; it answers both with a cookie."
  - text: "When the queue is full, server keeps no state for new SYNs, so there's nothing for the flood to fill"
    correct: true
    why: "The state travels inside the SYN-ACK's sequence number. Only a client that really received it can send back the matching ACK."
  - text: "Cookies make the SYN queue bigger"
    why: "The queue is the same size and still full; cookies bypass it instead."
```

```quiz
question: "Why does Linux use SYN cookies only when the SYN queue is full, not for every connection?"
choices:
  - text: "A cookie has room for little more than an MSS index, so options like window scale and SACK can be lost"
    correct: true
    why: "With timestamps they can hide in TSval; without timestamps, as on client here, a cookie connection runs without window scaling or SACK."
  - text: "Computing the hash is too slow for normal traffic"
    why: "One keyed hash per SYN is cheap; the cost is in what the 32 bits can't carry."
  - text: "Cookies only work for spoofed SYNs"
    why: "They work for any real client, as curl's 200 showed."
```

## Summary

- When a SYN arrives, a listener keeps a half-open entry and waits about a minute for the client's final
  ACK.
- A SYN flood uses that wait. Spoofed SYNs cost the attacker one small packet each, and every one holds a
  slot on the server until it times out.
- You sent twenty spoofed SYNs and locked a real user out of the web server. Six entries filled the queue,
  and later SYNs were dropped without a word.
- A SYN cookie moves the server's state into the sequence number of its SYN-ACK. Only a client that really
  received it can send back the matching ACK.
- With cookies on, you repeated the flood and the page still loaded in about 90 ms, although the queue was
  full.
- A cookie has room for little more than the segment size. Without timestamps, a cookie connection loses
  window scaling and selective acknowledgment, so Linux uses cookies only when the queue is full.
- A larger backlog only raises the number of packets a flood needs. Cookies remove the server-side state.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Half-open connection | One whose SYN has arrived and whose SYN-ACK has gone out, but whose final ACK has not come back | The two queues behind a listening socket |
| SYN queue | The half-open connections of a listener | The two queues behind a listening socket |
| Accept queue | Finished connections waiting for the application to accept them | The two queues behind a listening socket |
| SYN flood | Many SYNs from forged addresses that never reply, sent to fill the queue | Why a SYN flood works |
| Spoofed address | A forged source address | Why a SYN flood works |
| SYN cookie | An initial sequence number that encodes the connection's essential details, so the server stores nothing | How SYN cookies eliminate server state |
| Stateless | Keeping no record of a connection until the client's final ACK proves it is real | How SYN cookies eliminate server state |

## Verify

```console
labctl check tcp-connections-syn-cookies
```

## Security lens

- A SYN flood needs no connection and no reply, so the sender can hide behind any source address. In
  September 1996 a flood like this from forged addresses shut down mail service at the New York
  Internet provider Panix ([Bernstein](https://cr.yp.to/syncookies.html)).
- Notice it: many `SYN-RECV` entries from scattered addresses in `ss -tn state syn-recv`, and
  `TcpExtTCPReqQFullDrop` or `TcpExtSyncookiesSent` rising in `nstat`.
- Stop it: SYN cookies on every server (`net.ipv4.tcp_syncookies=1`). Providers that refuse packets
  with source addresses that aren't theirs stop the spoofing at its source (`inet-anti-spoofing`).

## Further consideration

1. A firewall in front of the server could answer every SYN itself and only open a connection to the
   server once the client finishes the handshake. What does that protect, and what new weak point
   does it add?
2. What would change in this lab if the spoofed addresses belonged to real hosts that answer an
   unexpected SYN-ACK with a reset (RST)?

## Reference

- [RFC 7323 §2.2, §3](https://www.rfc-editor.org/rfc/rfc7323.html#section-3): window scale exponent at most 14; the Timestamps option and its echo
- [Linux `net/ipv4/syncookies.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/syncookies.c): how Linux encodes and checks a cookie, and its MSS table; `cookie_init_timestamp()`, `TSBITS` 6, `TS_OPT_WSCALE_MASK` 0xf, `TS_OPT_SACK`, `TS_OPT_ECN`
- [RFC 4987 §2](https://www.rfc-editor.org/rfc/rfc4987.html#section-2): the SYN flooding attack, including the 1996 attacks
- [RFC 4987 §3.6](https://www.rfc-editor.org/rfc/rfc4987.html#section-3.6) and Appendix A: SYN cookies
- [listen(2)](https://man7.org/linux/man-pages/man2/listen.2.html): the backlog and `somaxconn`
- [D. J. Bernstein, SYN cookies](https://cr.yp.to/syncookies.html): the original design (5-bit counter every 64 seconds, 3-bit MSS index, 24-bit hash), and the Panix attack of 6 September 1996 and the dates of the first implementations (Introduction)
- [Linux net/ipv4/syncookies.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/syncookies.c) and [include/net/tcp.h](https://github.com/torvalds/linux/blob/v6.8/include/net/tcp.h) (v6.8): MAX_SYNCOOKIE_AGE 2, a one-minute counter, two hashes per cookie
- [Linux net/ipv4/tcp_input.c v6.8](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/tcp_input.c): tcp_conn_request(), the queue-full and cookie checks and the counters
- [Linux `net/ipv4/tcp_input.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_input.c?h=v6.8) (`tcp_conn_request()`) and [`include/net/inet_connection_sock.h`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/inet_connection_sock.h?h=v6.8): when the SYN queue counts as full, and the last-quarter rule of `tcp_max_syn_backlog`
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_syncookies` 0/1/2, `tcp_synack_retries`, `tcp_max_syn_backlog`
- [RFC 4987 §2.1](https://www.rfc-editor.org/rfc/rfc4987.html#section-2.1): Cheswick and Bellovin's 1994 discovery, the 1996 Phrack article and the first attacks (Introduction)
