# Nagle and delayed ACK: small messages, slow answers

## Scenario

An office application talks to `rpcd` on `server`: a small request, a small answer, many times a
second. The round trip is 20 ms, so each exchange should take about 20 ms. The developers measure
almost 100 and blame the network. In this lab you find the 80 ms, and it isn't the network.

## Concepts for this lab

Earlier labs focused on filling a pipe with bulk data (see `tcp-primer` for the overview). Many real
protocols — Remote Procedure Calls (RPCs), database queries, Secure Shell (SSH), and Hypertext
Transfer Protocol (HTTP) web services — send small request/response messages instead, where two
classic Transmission Control Protocol (TCP) optimisations can collide and inject artificial latency.

### Nagle's algorithm (Request for Comments (RFC) 896 / RFC 1122 §4.2.3.4)

Sending a 1-byte keystroke inside a 40-byte Internet Protocol (IP) plus TCP header wastes 97.5% of
the link on headers ("tinygrams"). John Nagle's 1984 rule coalesces small writes on the **sender**:

- If the sender has at least one full Maximum Segment Size (MSS) of data ready, **or** has **no
  unacknowledged data in flight**, send immediately.
- Otherwise (a small write while earlier data is still unacknowledged), **hold the bytes** until
  either a full MSS accumulates or an acknowledgement (ACK) arrives for the in-flight data.

### Delayed ACK (RFC 1122 §4.2.3.2 / RFC 5681 §4.2)

Sending a bare 40-byte ACK for every single incoming packet doubles packet rate on the wire.
**Delayed ACK** batches acknowledgements on the **receiver**:

- Acknowledge immediately for every **second full-sized segment** (RFC 5681 §4.2).
- For a single small segment, wait briefly — **40 ms minimum** (up to 200 ms) on Linux (up to 500 ms
  in RFC 1122) — hoping the local application will produce a reply so the ACK can piggyback on it.

### The write-write-read deadlock

Each rule is sensible alone, but they deadlock whenever an application sends a small request in
**two separate `write()` calls** (e.g., header then body) and then waits for a reply:

1. `client` writes the 100-byte header. Nothing is unacknowledged, so Nagle sends it immediately.
2. `client` writes the 100-byte body microseconds later. Because the header is still unacknowledged
   and 100 bytes < MSS, **Nagle holds the body**.
3. `server` receives only the header — half a request — so `rpcd` has no reply to send. `server`'s
   TCP stack **delays its ACK** for 40+ ms.
4. Neither side moves until `server`'s delayed-ACK timer expires, adding 40–80 ms of dead air to
   *every* request. (Linux uses `quickack` mode on the very first exchange of a new connection,
   which is why request #1 is faster than requests #2–#20.)

Setting the socket option **`TCP_NODELAY`** disables Nagle on that socket so small writes go out
immediately. Combining the header and body into a single `write()` (or `writev()`) avoids the split
altogether.

## Before you start

- `tcp-reliability-fast-retransmit`: ACKs, and why a receiver sends them.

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

Look at those exact microsecond deltas in `-ttt`:

- `0.074893 s` (75 ms) between the header (`seq 601:701`) and `server`'s bare `ACK` (`ack 701`):
  20 ms of network round-trip time (RTT) plus ~55 ms of `server` waiting on its delayed-ACK timer.
- `0.000019 s` (**19 microseconds**) after that ACK lands, `client` immediately flushes the held
  body (`seq 701:801`) — proving Nagle was holding it hostage waiting for the ACK.
- `0.030088 s` later, `server` ACKs the body and sends the 100-byte reply (`seq 301:401`) 12 µs
  later. Total: ~94 ms for a 20 ms link, while exchange #1 took only 55 ms because of Linux's
  initial `quickack` mode.

## The fix: TCP_NODELAY

Almost every RPC library, database driver and SSH client sets `TCP_NODELAY` on its sockets (or
buffers and writes each complete message in one call).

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

Median latency plunged from 94 ms to **26 ms** (one 20 ms RTT plus a few milliseconds of
application processing). Nothing about the network changed; `client` simply sent the body right
behind the header without waiting for an ACK.

## Verify

```console
labctl check tcp-segments-latency-nagle
```

## Security lens

- Timing reveals behaviour. A gap of exactly 40 ms or 200 ms in a capture points at delayed ACK, not
  the network, and saves an outage call to the carrier.
- Notice it: request latency that's a multiple of 40 ms, or the same on a short and a long path.
- Stop it: `TCP_NODELAY` in the application, or one write per message; never "fix" it by turning off
  delayed ACKs for a whole host, which doubles the ACKs every bulk transfer sends.

## Further consideration

1. Why did the 1984 rule help interactive terminals then, and why does it hurt request/response
   protocols now?
2. Linux also has `TCP_CORK`, which holds data back *until* you say go. When would an application
   want that?

## Reference

- [RFC 896](https://www.rfc-editor.org/rfc/rfc896): Nagle's algorithm (historic, but the rule lives on)
- [RFC 1122 §4.2.3.2](https://www.rfc-editor.org/rfc/rfc1122#section-4.2.3.2): delayed ACKs; §4.2.3.4: when to send data (Nagle)
- [RFC 5681 §4.2](https://www.rfc-editor.org/rfc/rfc5681#section-4.2): ACK at least every second full-size segment
- [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html): `TCP_NODELAY`, `TCP_QUICKACK`, `TCP_CORK`
- [Cisco: service nagle](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/fundamentals/command/cf_command_ref/R_through_setup.html): Nagle for the router's own sessions (vendor tab)
