# Nagle and delayed ACK: small messages, slow answers

## Introduction

**The problem.** Earlier labs focused on filling a pipe with bulk data (see `tcp-primer` for the overview). Many
real protocols send small request/response messages instead. Think of Remote Procedure Calls
(RPCs), database queries, Secure Shell (SSH) and Hypertext Transfer Protocol (HTTP) web services.
There, two classic Transmission Control Protocol (TCP) optimizations can collide and add delay
that the network never caused.

**Where it came from.** Both optimizations are from the early 1980s, and from different people.
**Nagle's network.** John Nagle worked at Ford Aerospace, on a network of long, slow and heavily loaded
links. The timer-based cure for tinygrams went back to the Tymnet network of the late 1960s ([Request for Comments (RFC)
896](https://www.rfc-editor.org/rfc/rfc896.html)).

**A different author for delayed ACK.** David Clark of the Massachusetts Institute of Technology
(MIT) recommended delaying acknowledgments (ACKs) in July 1982, eighteen months before Nagle's memo ([RFC
813](https://www.rfc-editor.org/rfc/rfc813.html)).

**Where this lab fits.** This is the third of five labs in the segments and latency series. It
follows `tcp-segments-latency-mss-clamping` and comes before `tcp-segments-latency-offloads`.

## Before you start

- `tcp-reliability-fast-retransmit`: acknowledgments (ACKs), and why a receiver sends them.
- The MSS lab earlier in this series: the Maximum Segment Size, the most data one segment carries.

## Scenario

An office application talks to `rpcd` on `server`: a small request, a small answer, many times a
second. The round trip is 20 ms, so each exchange should take about 20 ms. The developers measure
almost 100 and blame the network. In this lab you find the 80 ms, and it isn't the network.

## Concepts for this lab

### Nagle's algorithm (Request for Comments (RFC) 896 / RFC 1122 §4.2.3.4)

The problem Nagle solved: RFC 896 describes a 1-byte keystroke sent in a 41-byte packet. That is
40 bytes of Internet Protocol (IP) and TCP header for one byte of data (a "tinygram"). Linux adds
the 12-byte TCP timestamp option to every segment. So in this lab the header is 52 bytes and a
keystroke packet is 53, over 98% header.

John Nagle's 1984 rule gathers small writes together on the **sender**:

- If the sender has at least one full Maximum Segment Size (MSS) of data ready, **or** has **no
  unacknowledged data in flight**, send immediately.
- Otherwise (a small write while earlier data is still unacknowledged), **hold the bytes** until
  either a full MSS accumulates or an ACK arrives for the in-flight data.

```show
title: Nagle gathers keystrokes into one segment
text: Simulated. Step through someone typing quickly in an SSH session from client.
tables:
  "client: Nagle":
    columns: [moment, unacknowledged, held back]
    rows:
      - [start, nothing, "-"]
simulate:
  - caption: The first keystroke, h. Nothing is in flight, so Nagle sends it at once, 1 byte of data in a 53-byte packet (52 bytes of IP and TCP header with timestamps).
    send:
      - {path: [client, r1, r2, server], label: "h (1 B)", color: "#e8590c"}
    tables: {"client: Nagle": {set: [[after h, h, "-"]]}}
  - caption: e, l, l, o arrive while h is still unacknowledged. Each is far smaller than an MSS, so Nagle holds them.
    ports: {client:eth1: {text: "held: ello", tone: warn}}
    tables: {"client: Nagle": {set: [[typing, h, ello]]}}
  - caption: The ACK for h returns one round trip later. Nothing is in flight any more, so the four held bytes go out together in one segment instead of four.
    send:
      - {path: [server, r2, r1, client], label: ACK, color: "#c2255c"}
      - {path: [client, r1, r2, server], label: "ello (4 B)", color: "#e8590c", at: 2.1}
    ports: {client:eth1: null}
    tables: {"client: Nagle": {set: [[after ACK, ello, "-"]]}}
```

**Why it needs no timer.** The known cure for tinygrams was to hold each character for 200 to 500 ms
in case more follow. Its flaw is that no single delay suits everyone. A wait short enough for a 10
Mbit/s Ethernet is too short to prevent congestion on a heavily loaded path with a five-second round
trip.

Nagle's rule uses no timer at all. The returning ACK is the clock, so a fast path barely waits and a
slow path gathers more ([RFC 896](https://www.rfc-editor.org/rfc/rfc896.html)).

<details class="deeper"><summary>Going deeper: Linux's version of Nagle, and its cousins</summary>

- **Minshall's variant.** Linux applies a refinement by Greg Minshall: a small segment is held only
  if a previous *small* segment is still unacknowledged. Full-size segments in flight don't block a
  small one. In this lab the first 100-byte header is itself small, so the body is held either way.
- **Autocorking.** `net.ipv4.tcp_autocorking` (on by default) briefly holds a small
  write while the socket's previous packet is still waiting in the local qdisc or network card, so
  back-to-back tiny writes merge without any wait on the network. It never waits for an ACK, so it
  can't cause the stall in this lab.
- **`TCP_CORK` and `MSG_MORE`.** The opposite of `TCP_NODELAY`: the application tells TCP "more is
  coming, don't send a partial segment" and later uncorks. Web servers use it to send headers and a
  file (`sendfile()`) as full segments. Linux sends a corked partial segment anyway after 200 ms.
- **`TCP_NODELAY` and `TCP_CORK` together**: cork wins while set; on uncork, data goes immediately.

</details>

### Delayed ACK (RFC 1122 §4.2.3.2 / RFC 5681 §4.2)

The problem delayed ACK solves: a bare ACK is 52 bytes in this lab, all header. Sending one for
every single incoming packet doubles the packet rate on the wire. **Delayed ACK** batches
acknowledgments on the **receiver**:

- Acknowledge at once for every **second full-sized segment** (RFC 5681 §4.2).
- For a single small segment, wait briefly. The hope is that the local application will produce a
  reply, so the ACK can ride along on it (piggyback).
- How long is "briefly"? On Linux, **at least 40 ms** and up to 200 ms. RFC 1122 allows up to
  500 ms.

**A different goal.** Delaying ACKs was first recommended to save processor time, not bandwidth:
most of the overhead of dealing with a segment was in scheduling the program that handles it ([RFC
813](https://www.rfc-editor.org/rfc/rfc813.html)). The 1989 host requirements add that for remote
login, one delayed ACK can carry the window update and the echoed character too, cutting the
server's segments to a third ([RFC 1122
§4.2.3.2](https://www.rfc-editor.org/rfc/rfc1122.html#page-97)).

Each rule is sensible alone. This lab shows what happens when they wait for each other.

<details class="deeper"><summary>Going deeper: how Linux decides how long to delay an ACK</summary>

Linux keeps a per-socket **ACK timeout** (`ato`) rather than one fixed delay. It starts at 40 ms
(`TCP_ATO_MIN`) and adapts to how often segments arrive, never above 200 ms (`TCP_DELACK_MAX`) or
a bound based on the connection's round-trip time (RTT).

Two modes switch it on and off:

- **Quick-ACK mode**: at the start of a connection (and after out-of-order data), Linux acknowledges
  every segment at once for a budget of segments, so the sender's slow start isn't held back. That
  is why exchange #1 in this lab is faster than the rest; you'll measure both.
- **Ping-pong (interactive) mode**: when the local application sends data soon after receiving, Linux
  marks the connection interactive and delays ACKs expecting to piggyback them on replies. A
  request/response protocol enters this mode quickly, which is exactly when a split request hurts.

An application can force an immediate ACK with `TCP_QUICKACK`, but the flag is not permanent: the
kernel may clear it again, so libraries set it after every receive. A route can request it for all
its connections with `ip route … quickack 1`. Those are workarounds for the receiving side; fixing
the sender's split write is cleaner.

</details>

```show
title: The receiver waits a moment before acknowledging
text: Simulated. Step through delayed ACK on server for full segments and for one small one.
simulate:
  - caption: Two full-sized segments arrive. server acknowledges at once on the second, one ACK for both.
    send:
      - {path: [client, r1, r2, server], label: "2 full segments", color: "#e8590c"}
      - {path: [server, r2, r1, client], label: ACK (both), color: "#c2255c", at: 2.1}
  - caption: A single small request arrives. server's TCP holds the ACK, hoping its application will reply so the ACK can ride on the reply.
    send:
      - {path: [client, r1, r2, server], label: small request, color: "#e8590c"}
    ports: {server:eth1: {text: ACK delayed, tone: warn}}
  - caption: rpcd answers within a millisecond. The ACK travels inside the reply, and no separate 52-byte ACK packet is needed.
    send:
      - {path: [server, r2, r1, client], label: "reply + ACK", color: "#c2255c"}
    ports: {server:eth1: null}
  - caption: Had rpcd had nothing to send, the delayed-ACK timer would have fired after at least 40 ms on Linux and sent a bare ACK.
```

## Two good ideas that collide

Think of two polite people at a doorway, each waiting for the other to go first.

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C->>S: header (100 bytes)
  Note over C: body held by Nagle
  Note over S: no reply yet: delay the ACK
  S->>C: ACK (40+ ms later)
  C->>S: body (100 bytes)
  S->>C: reply (100 bytes)
```

`rpc` writes each request as a 100-byte header followed by a 100-byte body, and prints how long each
exchange took. It reads `NODELAY` from `/etc/rpc.conf`.

```show
title: Nagle and delayed ACK wait for each other
text: "Simulated. Live: run rpc while the card runs."
live:
  link: r1:eth2
  filter: tcp port 7100
simulate:
  - caption: client writes the header. Nothing is unacknowledged yet, so Nagle lets it go.
    send:
      - {path: [client, r1, r2, server], label: "header", color: "#e8590c"}
  - caption: client writes the body. The header isn't acknowledged, so Nagle holds the small body back.
    ports: {client:eth1: {text: "body held", tone: warn}}
  - caption: server has only half a request, so it has no reply to carry its ACK. It delays the ACK.
    ports: {server:eth1: {text: "ACK delayed", tone: warn}}
  - caption: server's delayed-ACK timer fires, and the ACK goes back on its own.
    send:
      - {path: [server, r2, r1, client], label: "ACK", color: "#c2255c"}
    ports: {server:eth1: null}
  - caption: The ACK releases the body. Now server has the whole request and answers straight away.
    send:
      - {path: [client, r1, r2, server], label: "body", color: "#e8590c"}
      - {path: [server, r2, r1, client], label: "reply", color: "#c2255c", at: 1.4}
    ports: {client:eth1: null}
```

```show
title: The stall in the capture's own times
text: Step through one exchange from the capture below, with the time client saw each packet.
simplifies: One exchange of the four captured. Times are when client's capture saw each packet, counted from the header; the routers are left out.
scene:
  type: ladder
  parties: [client, server]
  from: "tcp-segments-latency-nagle, tcpdump -ttt on client (README output, NODELAY=0)"
simulate:
  - caption: client writes the 100-byte header. Nothing is unacknowledged, so Nagle lets it go.
    send: [{from: client, to: server, label: "header, seq 601:701", time: "0 ms"}]
    mark: {client: {text: body held by Nagle, tone: warn}}
  - caption: server has only half a request and no reply to carry its ACK, so it delays the ACK. The bare ACK reaches client 75 ms after the header left, on a 20 ms round trip.
    send: [{from: server, to: client, label: "got it, late (delayed ACK 701)", time: "+74.9 ms"}]
    mark: {server: {text: holds its ACK, tone: warn}}
  - caption: 19 microseconds after that ACK, client sends the held body. Nagle was waiting for it.
    send: [{from: client, to: server, label: "body, seq 701:801", time: "+74.9 ms"}]
    mark: {client: null}
  - caption: Now server has the whole request. It ACKs the body and, 12 µs later, sends the 100-byte reply. The exchange took about 105 ms.
    send:
      - {from: server, to: client, label: "got it (ACK 801)", time: "+105.0 ms"}
      - {from: server, to: client, label: "reply, seq 301:401", time: "+105.0 ms"}
    mark: {server: null}
```

**Predict:** the round trip is 20 ms. What will `rpc` report?

```bash on:client
cat /etc/rpc.conf
rpc 192.168.2.10 20
```

Capture a few exchanges, with `-ttt` printing the delta time between consecutive packets:

```bash on:client
tcpdump -l -n -ttt -i eth1 'tcp port 7100' &
sleep 0.5; rpc 192.168.2.10 4; sleep 1; kill %1
```

### What happened

```text
NODELAY=0  round trips (ms): 55 99 94 106 94 91 88 86 93 97 102 93 92 89 92 107 94 100 94 96
median of the last 10: 94 ms

 00:00:00.103556 IP 192.168.1.10 > 192.168.2.10.7100: Flags [P.], seq 601:701, ... (header)
 00:00:00.074893 IP 192.168.2.10.7100 > 192.168.1.10: Flags [.], ack 701, ...       (delayed ACK)
 00:00:00.000019 IP 192.168.1.10 > 192.168.2.10.7100: Flags [P.], seq 701:801, ... (body)
 00:00:00.030088 IP 192.168.2.10.7100 > 192.168.1.10: Flags [.], ack 801, ...
 00:00:00.000012 IP 192.168.2.10.7100 > 192.168.1.10: Flags [P.], seq 301:401, ... (reply)
```

That's one run. The delayed-ACK wait adapts, so your median can differ by 10 ms or so: another run
of this lab gave 81 ms every time, made of the same pieces (20 ms of round trip, about 40 ms of
delayed ACK, 20 ms for the body and reply).

Look at those exact microsecond deltas in `-ttt`:

- `0.074893 s` (75 ms) between the header (`seq 601:701`) and `server`'s bare `ACK` (`ack 701`):
  20 ms of network round-trip time (RTT) plus ~55 ms of `server` waiting on its delayed-ACK timer.
- `0.000019 s` (**19 microseconds**) after that ACK lands, `client` sends the held body
  (`seq 701:801`). That proves Nagle was holding it back, waiting for the ACK.
- `0.030088 s` later, `server` ACKs the body, and 12 µs after that it sends the 100-byte reply
  (`seq 301:401`).
- Total: about 94 ms on a 20 ms link. Exchange #1 took only 55 ms, because of Linux's initial
  `quickack` mode.

### The write-write-read deadlock

Each rule is sensible alone. They deadlock when an application sends a small request in **two
separate `write()` calls** (for example, header then body) and then waits for a reply:

1. `client` writes the 100-byte header. Nothing is unacknowledged, so Nagle sends it immediately.
2. `client` writes the 100-byte body microseconds later. Because the header is still unacknowledged
   and 100 bytes < MSS, **Nagle holds the body**.
3. `server` receives only the header — half a request — so `rpcd` has no reply to send. `server`'s
   TCP stack **delays its ACK** for 40+ ms.
4. Neither side moves until `server`'s delayed-ACK timer expires. That adds 40–80 ms of dead air
   to *every* request. (Linux uses `quickack` mode on the very first exchange of a new connection.
   That is why request #1 is faster than requests #2–#20.)

```quiz
question: "In the capture, the held body left 19 microseconds after server's ACK arrived. What does that prove?"
choices:
  - text: "Nagle was holding the body until the header was acknowledged"
    correct: true
    why: "Nothing else was in the way: the moment the in-flight header was acknowledged, Nagle's rule let the small body go."
  - text: "The network delayed the body by 75 ms"
    why: "The body hadn't left client at all; it left 19 µs after the ACK."
  - text: "server asked for the body"
    why: "TCP has no such request; the ACK simply covered the header, which released Nagle's hold."
```

```quiz
question: "On a 20 ms round trip, why does each rpc exchange take about 94 ms?"
choices:
  - text: "server delays its ACK for the half request, and client's Nagle won't send the body until that ACK arrives"
    correct: true
    why: "Each side waits for the other: one round trip for the header, the delayed-ACK wait, then a round trip for body and reply."
  - text: "rpcd takes 70 ms to process each request"
    why: "Once it has the whole request it replies within microseconds; the wait is before it has the body."
  - text: "The WAN loses packets that must be resent"
    why: "Nothing is lost; the extra time is TCP deliberately waiting."
```

## The fix: TCP_NODELAY

Setting the socket option **`TCP_NODELAY`** turns Nagle off on that socket, so small writes go
out at once. Combining the header and body into a single `write()` (or `writev()`) avoids the split
altogether.

An application that sends small messages and waits for answers can set `TCP_NODELAY` on its sockets
(or buffer and write each complete message in one call).

**Task 1.** Set `NODELAY=1` in `/etc/rpc.conf` and run `rpc` again:

```bash on:client
sed -i 's/^NODELAY=.*/NODELAY=1/' /etc/rpc.conf
rpc 192.168.2.10 20
```

```vendors
ios-xe:
  cmd: |
    ! IOS's own TCP sessions (Telnet to the router) use Nagle only if you ask
    service nagle
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/fundamentals/command/cf_command_ref/R_through_setup.html
```

### What happened

```text
NODELAY=1  round trips (ms): 28 29 28 30 28 21 25 27 27 30 20 29 30 30 26 22 23 26 25 26
median of the last 10: 26 ms
```

Median latency fell from 94 ms to **26 ms**: one 20 ms RTT plus a few milliseconds of application
processing. (The run that gave 81 ms before gave 20 ms here.) Nothing about the network changed.
`client` simply sent the body right behind the header, without waiting for an ACK.

```show
title: Task 1, with TCP_NODELAY
text: Step through rpc's round trips before and after Task 1.
simplifies: rpc's two summary lines per run; the capture is left out.
scene: {type: terminal, host: client, prompt: "#", from: "tcp-segments-latency-nagle, rpc on client (README output, NODELAY=0 and =1)"}
simulate:
  - caption: With Nagle on, every exchange after the first waits on server's delayed ACK. The median is 94 ms on a 20 ms round trip.
    run:
      cmd: rpc 192.168.2.10 20
      out: |
        NODELAY=0  round trips (ms): 55 99 94 106 94 91 88 86 93 97 102 93 92 89 92 107 94 100 94 96
        median of the last 10: 94 ms
      hl: {"NODELAY=0": warn, "94 ms": bad}
  - caption: The first exchange took only 55 ms, because a new connection starts in quickack mode.
    run: {hl: {"(ms): 55": info}}
  - caption: Task 1 turns Nagle off on client's socket. The body leaves right behind the header, server replies at once, and the median falls to 26 ms.
    run:
      cmd: "sed -i 's/^NODELAY=.*/NODELAY=1/' /etc/rpc.conf; rpc 192.168.2.10 20"
      out: |
        NODELAY=1  round trips (ms): 28 29 28 30 28 21 25 27 27 30 20 29 30 30 26 22 23 26 25 26
        median of the last 10: 26 ms
      hl: {"NODELAY=1": ok, "26 ms": ok}
```

```quiz
question: "TCP_NODELAY brought rpc from 94 ms to 26 ms. What did it change?"
choices:
  - text: "It turned off Nagle on client's socket, so the small body was sent without waiting for the header's ACK"
    correct: true
    why: "With the whole request at server at once, there's no half request for delayed ACK to wait on."
  - text: "It turned off delayed ACK on server"
    why: "It is a sender-side option on client's socket; server's delayed ACK is unchanged, it just never has to wait."
  - text: "It made the WAN faster"
    why: "The round trip is still 20 ms; the 26 ms is one round trip plus a little processing."
```

```quiz
question: "Besides TCP_NODELAY, what else fixes the write-write-read stall?"
choices:
  - text: "Writing the header and body in one write() call, so they leave as one segment"
    correct: true
    why: "With one small write there is no second write for Nagle to hold, and the full request arrives together."
  - text: "Making the request larger than one MSS"
    why: "That would send the first full segment, but the leftover tail could still be held; it hides the bug rather than fixing it."
  - text: "Raising the receive window"
    why: "The window isn't the limit; the stall is two timers waiting on each other."
```

## Summary

- Nagle's algorithm holds a small write back while earlier data is still unacknowledged, so that
  several small writes leave as one segment.
- Delayed ACK makes a receiver wait briefly before it acknowledges a single small segment, in the
  hope that a reply can carry the ACK.
- Each rule is sensible alone. When an application writes a request in two parts and then waits for
  the answer, each side waits for the other.
- You measured about 94 ms per exchange on a 20 ms round trip. The capture showed the held body
  leaving 19 microseconds after the delayed ACK arrived.
- Turning Nagle off on the client's socket brought the median down to 26 ms. Nothing in the network
  changed.
- Writing the whole request in one call avoids the split, and so the stall, without that option.
- A regular pause of 40 ms or 200 ms in a capture points at a timer on a host, not at the network.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Tinygram | A packet that carries a byte or so of data behind a full set of headers | Nagle's algorithm (Request for Comments (RFC) 896 / RFC 1122 §4.2.3.4) |
| Nagle's algorithm | A sender rule: hold a small write while earlier data is unacknowledged | Nagle's algorithm (Request for Comments (RFC) 896 / RFC 1122 §4.2.3.4) |
| Delayed ACK | A receiver rule: wait briefly before acknowledging a single small segment | Delayed ACK (RFC 1122 §4.2.3.2 / RFC 5681 §4.2) |
| Piggyback | An ACK that rides on a reply instead of traveling in its own packet | Delayed ACK (RFC 1122 §4.2.3.2 / RFC 5681 §4.2) |
| Write-write-read | A request sent in two writes, followed by a wait for the reply | The write-write-read deadlock |
| TCP_NODELAY | The socket option that turns Nagle off, so small writes go out at once | The fix: TCP_NODELAY |

## Verify

```console
labctl check tcp-segments-latency-nagle
```

## Security lens

- Timing reveals behavior. A gap of exactly 40 ms or 200 ms in a capture points at delayed ACK, not
  the network, and saves an outage call to the carrier.
- Notice it: request latency that's a multiple of 40 ms, or the same on a short and a long path.
- Stop it: `TCP_NODELAY` in the application, or one write per message; never "fix" it by turning off
  delayed ACKs for a whole host, which roughly doubles the ACKs every bulk transfer sends.

## Further consideration

1. Why did the 1984 rule help interactive terminals then, and why does it hurt request/response
   protocols now?
2. Linux also has `TCP_CORK`, which holds data back *until* you say go. When would an application
   want that?

## Reference

- [RFC 896](https://www.rfc-editor.org/rfc/rfc896.html): Nagle's algorithm (historic, but the rule lives on); by J. Nagle (Ford Aerospace), January 1984: the Tymnet timer, its flaw, and using the ACK instead
- [RFC 1122 §4.2.3.2](https://www.rfc-editor.org/rfc/rfc1122.html#page-96): delayed ACKs; §4.2.3.4: when to send data (Nagle)
- [RFC 5681 §4.2](https://www.rfc-editor.org/rfc/rfc5681.html#section-4.2): ACK at least every second full-size segment
- [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html): `TCP_NODELAY`; `TCP_CORK` (200 ms ceiling, combining with `TCP_NODELAY`); `TCP_QUICKACK` (not permanent)
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_autocorking`
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): the per-route `quickack` attribute
- [Cisco: service nagle](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/fundamentals/command/cf_command_ref/R_through_setup.html): Nagle for the router's own sessions (vendor tab)
- [Minshall, "A Suggested Modification to Nagle's Algorithm", draft-minshall-nagle (1999)](https://datatracker.ietf.org/doc/draft-minshall-nagle/): the Minshall variant, holding back only behind small segments
- [Linux `tcp_output.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_output.c?h=v6.8): `tcp_minshall_check()` and `tcp_nagle_check()`
- [Linux `tcp.h` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h?h=v6.8): `TCP_ATO_MIN` 40 ms, `TCP_DELACK_MAX` 200 ms, `TCP_MAX_QUICKACKS` 16
- [Linux `tcp_input.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_input.c?h=v6.8): `tcp_event_data_recv()` adapts `ato`; quick-ACK mode
- D. Clark (MIT), ["Window and Acknowledgement Strategy in TCP" (RFC 813)](https://www.rfc-editor.org/rfc/rfc813.html), July 1982: delaying ACKs to save processing
