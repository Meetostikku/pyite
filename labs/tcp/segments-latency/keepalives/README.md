# Keepalives: is anyone still there?

## Introduction

**The problem.** In `tcp-reliability-timeout` you saw the retransmission timeout (RTO) detect a dead link. But the
RTO only runs while unacknowledged data is in flight (see `tcp-primer` for the overview). A quiet
Transmission Control Protocol (TCP) connection sends no packets at all, so nothing can time out.

**Where it came from.** The original TCP specification has no keepalives. The 1989 host
requirements allow them, but only as an option that is off unless the application asks; *Why off?*,
under *How TCP keepalives work*, gives their reasons.

**Where this lab fits.** This is the last of five labs in the segments and latency series, after
`tcp-segments-latency-pmtud`, `tcp-segments-latency-mss-clamping`, `tcp-segments-latency-nagle` and
`tcp-segments-latency-offloads`. The reading `tcp-reading-performance` comes next.

## Before you start

- `tcp-reliability-timeout`: the retransmission timeout, which only runs while there's data to send.
- The connection labs earlier in this module: how a finish (FIN) segment closes a connection, how a
  reset (RST) aborts it, and socket states in ss.

## Scenario

An office application keeps a connection to `rpcd`, the small request-and-answer service on the
server, open all day and only uses it now and then. One afternoon the tunnel fails for an hour. When
it's back, the application's next request hangs for minutes before it gives up and reconnects. In
this lab you make an idle connection notice a dead path by itself, in seconds.

## Concepts for this lab

### Half-open connections and idle middlebox timeouts

Say a connection is idle, and the remote host loses power or crashes, or a link fails silently.
Neither side sends a `FIN` or `RST`. The surviving host keeps the socket in `ESTABLISHED` forever.
That is a **half-open connection** (Request for Comments (RFC) 9293 §3.5.1). It is not the same
thing as `SYN-RECV` during a handshake.

A middlebox can set the same trap. A stateful firewall or Network Address Translation (NAT)
gateway forgets an idle flow from its state table after an idle timeout. The default differs by
product: 1 hour on a Cisco Adaptive Security Appliance (ASA), and at least 2 hours 4 minutes for a NAT that follows RFC 5382
(see the fold below). After that the device typically drops the next packet from the forgotten flow
or answers it with a reset (RST).

```show
title: An idle connection can't tell the path died
text: Simulated. Step through a quiet connection whose path fails, with no keepalives.
start:
  ports: {client:eth1: {text: ESTABLISHED, tone: ok}, server:eth1: {text: ESTABLISHED, tone: ok}}
simulate:
  - caption: The application on client has nothing to say for a while. With no data in flight, no timer runs and no packet crosses the WAN.
    ports: {client:eth1: {text: ESTABLISHED · idle, tone: ok}}
  - caption: The tunnel fails. Nothing is sent, so nothing is lost, and neither side notices. client still shows ESTABLISHED, a half-open connection.
    links: {r1:eth2: down}
    ports: {client:eth1: {text: "ESTABLISHED (?)", tone: warn}}
  - caption: An hour later the application sends a request. Only now does the RTO start, backing off for many minutes before TCP gives up, and the application hangs meanwhile.
    send:
      - {path: [client, r1], label: request, color: "#e8590c", drop: path dead}
    ports: {client:eth1: {text: retrying for minutes, tone: bad}}
```

### How TCP keepalives work (RFC 1122 §4.2.3.6 / RFC 9293 §3.8.4)

A **TCP keepalive** is a probe sent now and then on an idle connection. It checks that the peer
is still reachable, and it refreshes middlebox state tables on the way:

- **On the wire:** the sender sends an empty segment whose sequence number is **`SND.NXT − 1`**, one
  less than the next number it would send ([RFC 9293
  §3.3.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.3.1)). That is one byte *behind*
  what the peer expects, a byte it has already acknowledged.
- **A live peer answers.** Because the sequence number is old, the peer discards the probe's
  payload. It replies at once with a duplicate acknowledgment (ACK) carrying its current `RCV.NXT`,
  the next number it expects, and that resets the idle timer.
- **A rebooted peer resets.** If the peer lost the socket, it replies with a `RST`. That closes
  the connection in one round trip.
- **Off by default:** per RFC 1122 §4.2.3.6, keepalives are disabled unless an application explicitly
  enables `SO_KEEPALIVE` on its socket.
- **Three timers** control probing (configurable system-wide via `sysctl` or per socket):
  - **Idle time (`TCP_KEEPIDLE` / `tcp_keepalive_time`):** silence before the first probe — Linux
    defaults to **7,200 seconds (2 hours)**.
  - **Interval (`TCP_KEEPINTVL` / `tcp_keepalive_intvl`):** gap between unanswered probes — default
    **75 seconds**.
  - **Count (`TCP_KEEPCNT` / `tcp_keepalive_probes`):** unanswered probes before aborting with
    `ETIMEDOUT` — default **9** (total default detection time: 2 hours 11 minutes 15 seconds).

**Why off?** The original TCP specification has no keepalives, and the 1989 host requirements, which
allow them, explain the doubts. A probe can kill a perfectly good connection during a brief outage.
It uses bandwidth on a connection nobody is using. And it costs money on a path that charges per
packet.

The document makes them optional, off unless the application asks, with a default wait of at least
two hours (it gives no reason for that figure). It sees one good use: a server that would otherwise
hold resources forever for clients that crashed ([RFC 1122
§4.2.3.6](https://www.rfc-editor.org/rfc/rfc1122.html#page-102)).

That trade-off is the one you tune in this lab. A short idle time finds a dead peer quickly, but it
also gives up on a live one more easily when the network has a bad minute.

A probe is nothing more than a TCP header. On Linux the keepalive timer builds a segment with no
data and only the ACK flag set (`tcp_xmit_probe_skb()` in `net/ipv4/tcp_output.c`). Its sequence
number is one behind the oldest unacknowledged byte; on an idle connection that is `SND.NXT − 1`.
RFC 1122 §4.2.3.6 asks for exactly that, a segment with no data. It allows one garbage byte only
for compatibility with broken old stacks:

```figure
type: header
title: A Linux keepalive probe from client to server, a header with no data after it
note: "TCP header layout from RFC 9293 §3.1; probe contents from RFC 1122 §4.2.3.6 and Linux net/ipv4/tcp_output.c."
fields:
  - {name: Source Port, bits: 16}
  - {name: Destination Port, bits: 16}
  - {name: Sequence Number, bits: 32, value: "SND.NXT − 1", highlight: true, about: "a byte the server already acknowledged, so it is outside the server's window"}
  - {name: Acknowledgment Number, bits: 32, value: RCV.NXT, about: "the client's normal ACK"}
  - {name: Data Offset, short: Off, bits: 4}
  - {name: Reserved, short: Rsv, bits: 4}
  - {name: Control Bits, short: Flags, bits: 8, value: ACK, about: "no SYN, FIN, RST or PSH"}
  - {name: Window, bits: 16}
  - {name: Checksum, bits: 16}
  - {name: Urgent Pointer, short: Urgent, bits: 16}
  - {name: Options, bytes: var, about: "e.g. timestamps, if the handshake negotiated them"}
  - {name: Data, bytes: 0, value: no data, about: "Linux sends none; RFC 1122 allows one garbage byte only for old stacks"}
```

The trick is the old sequence number. A segment outside the receive window can't be accepted.
RFC 9293 §3.10.7.4 says the receiver should answer an unacceptable segment with an ACK carrying its
current `RCV.NXT`, unless it has the RST bit set. So a live peer replies, and that reply resets the
client's keepalive state.

A peer that has lost the connection has no window to compare against at all. To a segment for a
connection that doesn't exist, TCP answers with a `RST` (RFC 9293 §3.5.2).

<details class="deeper"><summary>Going deeper: when keepalives run, and how they interact with other timers</summary>

- **Only when truly idle.** Linux's keepalive timer sends a probe only if nothing is waiting to be
  sent or acknowledged. As soon as there is data in flight, the RTO is in charge; if the peer's
  window is zero, the persist timer is. Each kind of silence has its own timer, and only one runs.
- **Any traffic resets it.** The idle time counts from the last segment *received*, so a busy
  connection never sends a probe at all.
- **`TCP_USER_TIMEOUT` overrides the count.** If an application sets a user timeout (RFC 5482),
  Linux aborts the connection once that much time has passed without an answer to the probes,
  instead of after `keepcnt` probes.
- **Applications must ask.** A socket gets keepalives only with `SO_KEEPALIVE`; the three sysctls
  only supply defaults for sockets that enabled it and didn't set their own values.

</details>

<details class="deeper"><summary>Going deeper: how long middleboxes remember a quiet flow</summary>

Every stateful box in the path has its own idle timer, and whichever is shortest decides when a
quiet connection dies:

- RFC 5382 §5 (REQ-5) requires a NAT's established-TCP idle timeout to be **at least 2 hours and 4
  minutes**. Its stated reason: applications can then send keep-alives at the default rate of every
  2 hours, and the extra 4 minutes lets in-flight packets cross the NAT. Firewalls can use shorter
  defaults: Cisco's ASA, for example, closes an idle TCP connection
  after 1 hour (`timeout conn`), before a default keepalive's first probe.
- Linux's own connection tracking keeps an established TCP entry for 5 days
  (`net.netfilter.nf_conntrack_tcp_timeout_established = 432000`).
- When a middlebox has forgotten a flow, it may drop the next packet silently, which is the
  scenario's hang. Some firewalls can instead answer with a RST (the Cisco ASA has an option for it),
  and the application sees "connection reset by peer" from a peer that never reset anything.

</details>

```show
title: A keepalive after the peer rebooted
text: Simulated. Step through a probe that finds server has forgotten the connection.
tables:
  "server: socket table":
    columns: [socket, remote, state]
    rows:
      - [conn, "192.168.1.10:39412", ESTAB]
simulate:
  - caption: server reboots during a quiet spell. Its socket table starts empty; client still believes the connection is open.
    ports: {server:eth1: {text: rebooted, tone: bad}}
    tables: {"server: socket table": {del: [conn]}}
  - caption: The idle time runs out and client sends a keepalive, an empty segment numbered one byte behind what server last acknowledged.
    send:
      - {path: [client, r1, r2, server], label: "keepalive seq=next−1", color: "#1c7ed6"}
  - caption: server has no socket for those four numbers, so it answers with a RST. client closes the connection in one round trip and its application can reconnect.
    send:
      - {path: [server, r2, r1, client], label: RST, color: "#c92a2a"}
    ports: {client:eth1: {text: reset · reconnect, tone: warn}}
```

## Silence tells you nothing

Think of ringing a friend who's gone quiet on a call: "are you still there?" After three tries with
no answer, you hang up.

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  Note over C,S: 20 s of silence
  C->>S: keepalive probe (seq = next - 1)
  S->>C: ACK: still here
  Note over C,S: path fails, 20 s of silence
  C--xS: probe 1
  C--xS: probe 2 (5 s later)
  C--xS: probe 3 (5 s later)
  Note over C: no answer: close the connection
```

```show
title: A keepalive on a quiet connection
text: "Simulated. Live: after Task 1, leave the card running for half a minute."
live:
  link: r1:eth2
  filter: tcp port 7100
  match: Keep-Alive
start:
  ports:
    client:eth1: {text: "idle", tone: muted}
simulate:
  - caption: The connection is open, and nobody has sent anything for the idle time.
    ports: {client:eth1: {text: "idle 20 s", tone: warn}}
  - caption: client sends a keepalive probe, an empty segment one byte behind what server expects.
    send:
      - {path: [client, r1, r2, server], label: "keepalive", color: "#1c7ed6"}
  - caption: server is alive, so it answers with an ACK, and client starts counting the idle time again.
    send:
      - {path: [server, r2, r1, client], label: "ACK", color: "#c2255c"}
    ports: {client:eth1: {text: "idle", tone: muted}}
```

**Task 1.** Open a connection to `rpcd` with keepalives: the first after 20 s of silence, then one
every 5 s, giving up after 3 failures. Then look at its timer.

The first line, `nstat -n`, resets the counters you read at the end. Why that's needed: the
kernel's counters only ever go up, from the moment the container started. So a second try would
add to the first one's probes. `nstat -n` prints nothing and saves every counter's current value.
A later `nstat -z` (no `-a`) prints only how much each one grew since.

```bash on:client
nstat -n
setsid nohup socat TCP:192.168.2.10:7100,keepalive,keepidle=20,keepintvl=5,keepcnt=3 EXEC:'sleep 3600' >/dev/null 2>&1 </dev/null &
sleep 1; ss -tno state established '( dport = :7100 )'
```

```vendors
ios-xe:
  cmd: |
    ! keepalives on TCP sessions to and from the router itself (Telnet, SSH)
    service tcp-keepalives-in
    service tcp-keepalives-out
  doc: https://www.cisco.com/c/en/us/td/docs/ios/fundamentals/command/reference/cf_book/cf_r1.html
```

```text
0      0       192.168.1.10:39412 192.168.2.10:7100 timer:(keepalive,16sec,0)
```

In `ss -tno`, `timer:(keepalive,16sec,0)` shows three things:

- the timer type (`keepalive`);
- the countdown until the next probe (`16sec`);
- the number of unanswered probes sent so far (`0`).

Wait half a minute and check again. The countdown is back near `20sec`, because a probe went out
and `server` answered.

**Predict:** you break the path on `r1`. How long until `client` closes the connection?

```bash on:r1
tc qdisc replace dev eth2 root netem delay 10ms limit 1000 loss 100%
```

```bash on:client
for i in 1 2 3 4 5 6; do sleep 6; ss -tno '( dport = :7100 )' | tail -1; done
nstat -z TcpExtTCPKeepAlive TcpExtTCPAbortOnTimeout
```

```vendors
junos:
  cmd: |
    # system-wide TCP counters, keepalive probes and drops among them
    show system statistics tcp
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.1/topics/reference/command-summary/show-system-statistics-tcp.html
```

```bash on:r1
tc qdisc replace dev eth2 root netem delay 10ms limit 1000
```

### What happened

```text
ESTAB 0 0 192.168.1.10:50428 192.168.2.10:7100 timer:(keepalive,4.131ms,0)
ESTAB 0 0 192.168.1.10:50428 192.168.2.10:7100 timer:(keepalive,3.546ms,1)
ESTAB 0 0 192.168.1.10:50428 192.168.2.10:7100 timer:(keepalive,2.628ms,2)
ESTAB 0 0 192.168.1.10:50428 192.168.2.10:7100 timer:(keepalive,1.705ms,3)
State Recv-Q Send-Q Local Address:Port Peer Address:Port
State Recv-Q Send-Q Local Address:Port Peer Address:Port
TcpExtTCPAbortOnTimeout         1                  0.0
TcpExtTCPKeepAlive              4                  0.0
```

Reading the progression and counters:

- The unanswered-probe counter in `timer:(keepalive, ..., N)` stepped `0 → 1 → 2 → 3`, five seconds
  apart, and on the next poll the socket was gone — torn down roughly 30 seconds after the cut
  (whatever remained of the 20 s idle window plus 3 × 5 s).
- `TcpExtTCPKeepAlive 4`: keepalive probes sent since your `nstat -n`. That counts both the
  answered ones before the cut and the 3 unanswered ones.
- How many were answered depends on how long the connection sat before you cut the path: one every
  20 s of quiet (`keepidle=20`). We cut about 30 seconds after opening the connection. So one was
  answered and three were not: `4` in each of our two runs, while `nstat -a`'s running total had
  reached 8. An earlier run that sat longer before the cut read `7`.
- `TcpExtTCPAbortOnTimeout 1`: the kernel aborted the socket after all 3 probes went unanswered.
  It returned an error to `socat`. A real application would know at once to reconnect, instead of
  hanging.

```show
title: Three unanswered probes and the connection is gone
text: Step through client's ss polls after r1 started dropping everything, beside the probes they count.
simplifies: The ss lines from one run, with the header lines left out; the probes are drawn from client's settings (keepintvl=5, keepcnt=3), not from a capture.
scene:
  - {type: terminal, host: client, prompt: "#", from: "tcp-segments-latency-keepalives, ss and nstat on client (README output)"}
  - type: ladder
    parties: [{c: client}, {s: server}]
simulate:
  - caption: r1 drops everything leaving eth2. The connection is idle, so client notices nothing yet. No probe is unanswered, and the next is 4 seconds away.
    run:
      cmd: "for i in 1 2 3 4 5 6; do sleep 6; ss -tno '( dport = :7100 )' | tail -1; done"
      out: "ESTAB 0 0 192.168.1.10:50428 192.168.2.10:7100 timer:(keepalive,4.131ms,0)"
      hl: {",0)": info}
  - caption: The first probe goes out and is lost. The count is now 1, and the next probe comes keepintvl, 5 seconds, later.
    send: [{from: c, to: s, label: "still there? probe 1", time: "0 s", drop: lost}]
    run:
      out: "ESTAB 0 0 192.168.1.10:50428 192.168.2.10:7100 timer:(keepalive,3.546ms,1)"
      hl: {",1)": warn}
  - caption: The second probe goes the same way.
    send: [{from: c, to: s, label: probe 2, time: "+5 s", drop: lost}]
    run:
      out: "ESTAB 0 0 192.168.1.10:50428 192.168.2.10:7100 timer:(keepalive,2.628ms,2)"
      hl: {",2)": warn}
  - caption: And the third. keepcnt is 3, so this is the last chance.
    send: [{from: c, to: s, label: probe 3, time: "+10 s", drop: lost}]
    run:
      out: "ESTAB 0 0 192.168.1.10:50428 192.168.2.10:7100 timer:(keepalive,1.705ms,3)"
      hl: {",3)": bad}
  - caption: On the next poll the socket is gone, about 30 seconds after the cut. The kernel aborted it and socat got an error.
    run:
      out: |
        State Recv-Q Send-Q Local Address:Port Peer Address:Port
        State Recv-Q Send-Q Local Address:Port Peer Address:Port
    mark: {c: {text: aborted, tone: bad}}
  - caption: nstat counted 4 probes since Task 1's nstat -n, one answered before the cut and three not, and one abort.
    run:
      cmd: nstat -z TcpExtTCPKeepAlive TcpExtTCPAbortOnTimeout
      out: |
        TcpExtTCPAbortOnTimeout         1                  0.0
        TcpExtTCPKeepAlive              4                  0.0
      hl: {"TcpExtTCPAbortOnTimeout         1": bad, "TcpExtTCPKeepAlive              4": info}
```

Now open the connection again, as in Task 1, so the check finds it.

```quiz
question: "Why can't the retransmission timer notice that the tunnel failed under an idle connection?"
choices:
  - text: "The RTO only runs while data is unacknowledged, and an idle connection has none"
    correct: true
    why: "With nothing in flight there is nothing to time out; only a keepalive probe creates traffic to test the path."
  - text: "The RTO is too long, 2 hours by default"
    why: "2 hours is the default keepalive idle time; the RTO is about 200 ms or more, but only while data is outstanding."
  - text: "The routers tell TCP the link is up"
    why: "Routers don't report link state to the hosts' TCP; client only learns from what comes back."
```

```quiz
question: "A keepalive probe carries sequence number `SND.NXT − 1`. Why one byte behind?"
choices:
  - text: "A live peer sees an already-acknowledged byte and must answer with an ACK of its current position"
    correct: true
    why: "The old number forces a response without adding any new data to the stream."
  - text: "To make the probe look like a retransmission so routers prioritize it"
    why: "Routers don't look at TCP sequence numbers; the choice is about the peer's reaction."
  - text: "Because the probe carries the last byte again so it can be delivered twice"
    why: "The peer discards the old byte; the application never sees it."
```

```quiz
question: "With keepidle 20, keepintvl 5 and keepcnt 3, about how long after the cut was the connection closed?"
choices:
  - text: "About 30 seconds: what was left of the 20 s idle time, then three probes 5 s apart, and 5 s more"
    correct: true
    why: "The counter went 0, 1, 2, 3 five seconds apart, and on the next poll the socket was gone."
  - text: "2 hours 11 minutes, the Linux default"
    why: "That applies to sockets using the system defaults; this socat connection set its own timers."
  - text: "Immediately, when r1 dropped the first packet"
    why: "Nothing was being sent; client only noticed when its probes went unanswered."
```

## Summary

- An idle TCP connection sends nothing, so no timer runs and neither side can tell a quiet peer from
  a vanished one.
- A firewall or NAT gateway on the path forgets an idle flow after its own timeout, and then drops
  the flow's next packet or answers it with a reset.
- A keepalive is an empty segment whose sequence number is one byte behind. A live peer answers it
  with an ACK, and a peer that lost the connection answers with a RST.
- Three settings control it: how long to wait before the first probe, how long between unanswered
  probes, and how many may go unanswered.
- Keepalives are off unless the application asks. Linux's defaults take more than two hours to find
  a dead peer.
- You opened a connection with keepalives after 20 s of quiet, 5 s apart, and at most 3 unanswered.
  After you cut the path, the kernel closed it in about 30 seconds.
- The choice is a trade-off. A short idle time finds a dead peer quickly, but gives up more easily
  on a live one behind a bad network.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Half-open connection | One side still holds the connection although the other end or the path is gone | Half-open connections and idle middlebox timeouts |
| Middlebox idle timeout | How long a firewall or NAT gateway remembers a quiet flow | Half-open connections and idle middlebox timeouts |
| Keepalive | A probe sent now and then on an idle connection to check that the peer is still reachable | How TCP keepalives work (RFC 1122 §4.2.3.6 / RFC 9293 §3.8.4) |
| Idle time | The silence before the first probe, 7,200 seconds by default on Linux | How TCP keepalives work (RFC 1122 §4.2.3.6 / RFC 9293 §3.8.4) |
| Probe interval | The gap between unanswered probes, 75 seconds by default | How TCP keepalives work (RFC 1122 §4.2.3.6 / RFC 9293 §3.8.4) |
| Probe count | How many unanswered probes end the connection, 9 by default | How TCP keepalives work (RFC 1122 §4.2.3.6 / RFC 9293 §3.8.4) |

## Verify

The experiment above closed the connection on purpose, and the check looks for a live one with its
keepalive timer running. Open it again with Task 1's `socat` command, then check:

```console
labctl check tcp-segments-latency-keepalives
```

## Security lens

- Half-open connections use memory and connection slots on servers. A client that vanishes without
  closing, many times over, can fill a server's connection table.
- Notice it: `ss -tno` on a server showing many idle established connections with no timer at all.
- Stop it: keepalives (or an application-level heartbeat) on long-lived connections, with an idle
  time shorter than any firewall's or NAT's idle timeout in the path, so the path state never
  expires first.

## Further consideration

1. A firewall drops idle connections from its table after 30 minutes. What idle time should the
   applications behind it use, and what happens with the Linux default?
2. Many protocols send their own keepalives instead of relying on TCP's: Border Gateway Protocol
   (BGP, KEEPALIVE messages), Secure Shell (SSH, OpenSSH's ServerAliveInterval) and Hypertext Transfer
   Protocol (HTTP)/2 (PING frames), for example. What can an
   application-level heartbeat tell you that a TCP keepalive can't?

## Reference

- [RFC 1122 §4.2.3.6](https://www.rfc-editor.org/rfc/rfc1122.html#page-101): TCP keepalives, off by default, at least 2 hours; probes with no data, SEG.SEQ = SND.NXT − 1
- [RFC 9293 §3.1, §3.5.2, §3.10.7.4](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.10.7.4): TCP header layout; a RST for a segment with no connection; an unacceptable segment is answered with an ACK
- [Linux `net/ipv4/tcp_output.c`, `tcp_xmit_probe_skb()`](https://github.com/torvalds/linux/blob/master/net/ipv4/tcp_output.c): the probe Linux sends
- [RFC 9293 §3.8.4](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.8.4): keep-alives in the current TCP standard
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_keepalive_time`, `tcp_keepalive_intvl`, `tcp_keepalive_probes`
- [socat(1)](http://www.dest-unreach.org/socat/doc/socat.html): `keepalive`, `keepidle`, `keepintvl`, `keepcnt`
- [RFC 5382 §5](https://www.rfc-editor.org/rfc/rfc5382.html#section-5): NAT behavioral requirements for TCP, the 2 h 4 min idle timeout
- [RFC 5482](https://www.rfc-editor.org/rfc/rfc5482.html): the TCP user timeout
- [Linux nf_conntrack sysctl](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_tcp_timeout_established`
- [Linux `tcp_timer.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_timer.c?h=v6.8): `tcp_keepalive_timer()` probes only when nothing is in flight, counts idle time from the last segment received, and honors `TCP_USER_TIMEOUT`
- [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html): `SO_KEEPALIVE`, `TCP_USER_TIMEOUT`, `TCP_KEEPIDLE`, `TCP_KEEPINTVL`, `TCP_KEEPCNT`, and `tcp_keepalive_*` as defaults for sockets with `SO_KEEPALIVE`
- [RFC 9293 §3.5.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5.1): half-open connections
- [RFC 4271 §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4): BGP KEEPALIVE; [RFC 9113 §6.7](https://www.rfc-editor.org/rfc/rfc9113.html#section-6.7): HTTP/2 PING; [ssh_config(5)](https://man.openbsd.org/ssh_config): ServerAliveInterval (Further consideration)
- [RFC 5382 §5](https://www.rfc-editor.org/rfc/rfc5382.html#section-5), REQ-5 justification: why the NAT idle timeout is at least 2 hours 4 minutes
- [Cisco ASA, "Configure Connection Timeout for Specific Traffic"](https://www.cisco.com/c/en/us/support/docs/security/secure-firewall-asa/222075-configure-connection-timeout-for-specifi.pdf) (document 222075): default TCP idle timeout of 1 hour, optional reset on timeout
- [Cisco ASA command reference, ta – tk](https://www.cisco.com/c/en/us/td/docs/security/asa/asa-cli-reference/T-Z/asa-command-ref-T-Z/m_ta-tk.html): `timeout (global)`, `conn` idle timeout, default 1 hour
- [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): `-n` updates the history without printing, a plain call prints the increments since the last one, `-a` absolute values, `-z` zeros
- Live output from this lab (Dec 11 2026): two Task 1 runs, each after `nstat -n` and cut 30 s after opening the connection (`TcpExtTCPKeepAlive` +4, `TcpExtTCPAbortOnTimeout` +1 each; `nstat -a` totals 8 and 2)
- [RFC 1122 §4.2.3.6, Discussion](https://www.rfc-editor.org/rfc/rfc1122.html#page-102), October 1989: the three arguments against keepalives, and the case for them on servers
