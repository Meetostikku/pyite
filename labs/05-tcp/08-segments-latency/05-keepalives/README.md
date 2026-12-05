# Keepalives: is anyone still there?

## Scenario

An office application keeps a connection to `rpcd` open all day and only uses it now and then. One
afternoon the tunnel fails for an hour. When it's back, the application's next request hangs for
minutes before it gives up and reconnects. In this lab you make an idle connection notice a dead
path by itself, in seconds.

## Concepts for this lab

In `tcp-reliability-timeout` you saw the retransmission timeout (RTO) detect a dead link — but the
RTO only runs while unacknowledged data is in flight (see `tcp-primer` for the overview). A quiet
Transmission Control Protocol (TCP) connection sends zero packets.

### Half-open connections and idle middlebox timeouts

If a connection is idle and the remote host loses power, crashes, or a link fails silently, neither
side sends a `FIN` or `RST`. The surviving host keeps the socket in `ESTABLISHED` indefinitely — a
**half-open connection** (Request for Comments (RFC) 9293 §3.5.3; distinct from `SYN-RECV` during
a handshake). The same trap happens when a stateful firewall or Network Address Translation (NAT)
gateway expires an idle flow from its state table (often after 5–60 minutes) and silently drops the
next packet.

### How TCP keepalives work (RFC 1122 §4.2.3.6 / RFC 9293 §3.8.4)

A **TCP keepalive** is a periodic probe sent on an idle connection to confirm the peer is still
reachable and to refresh middlebox state tables:

- **On the wire:** the sender transmits an empty segment whose sequence number is **`SND.NXT − 1`**
  (one byte *behind* what the peer expects — an already-acknowledged byte). Because that sequence
  number is old, a live peer discards the probe's payload and immediately replies with a duplicate
  acknowledgement (ACK) carrying its current `RCV.NXT`, resetting the idle timer. If the peer
  rebooted and lost the socket, it replies with a `RST`, closing the connection in one round trip.
- **Off by default:** per RFC 1122 §4.2.3.6, keepalives are disabled unless an application explicitly
  enables `SO_KEEPALIVE` on its socket.
- **Three timers** control probing (configurable system-wide via `sysctl` or per socket):
  - **Idle time (`TCP_KEEPIDLE` / `tcp_keepalive_time`):** silence before the first probe — Linux
    defaults to **7,200 seconds (2 hours)**.
  - **Interval (`TCP_KEEPINTVL` / `tcp_keepalive_intvl`):** gap between unanswered probes — default
    **75 seconds**.
  - **Count (`TCP_KEEPCNT` / `tcp_keepalive_probes`):** unanswered probes before aborting with
    `ETIMEDOUT` — default **9** (total default detection time: 2 hours 11 minutes 15 seconds).

## Before you start

- `tcp-reliability-timeout`: the retransmission timeout, which only runs while there's data to send.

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

**Task 1.** Open a connection to `rpcd` that sends a keepalive after 20 s of silence, then every 5
s, and gives up after 3 failures. Look at its timer:

```bash on:client
setsid nohup socat TCP:192.168.2.10:7100,keepalive,keepidle=20,keepintvl=5,keepcnt=3 EXEC:'sleep 3600' >/dev/null 2>&1 </dev/null &
sleep 1; ss -tno state established '( dport = :7100 )'
```

```text
0      0       192.168.1.10:39412 192.168.2.10:7100 timer:(keepalive,16sec,0)
```

In `ss -tno`, `timer:(keepalive,16sec,0)` shows the timer type (`keepalive`), the countdown until the
next probe (`16sec`), and the number of unanswered probes sent so far (`0`). Wait half a minute and
check again: the countdown resets back near `20sec` because a probe went out and `server` answered.

**Predict:** you break the path on `r1`. How long until `client` closes the connection?

```bash on:r1
tc qdisc replace dev eth2 root netem delay 10ms limit 1000 loss 100%
```

```bash on:client
for i in 1 2 3 4 5 6; do sleep 6; ss -tno '( dport = :7100 )' | tail -1; done
nstat -az TcpExtTCPKeepAlive TcpExtTCPAbortOnTimeout
```

```bash on:r1
tc qdisc replace dev eth2 root netem delay 10ms limit 1000
```

```vendors
ios-xe:
  cmd: |
    ! keepalives on TCP sessions to and from the router itself (Telnet, SSH)
    service tcp-keepalives-in
    service tcp-keepalives-out
  doc: https://www.cisco.com/c/en/us/td/docs/ios/fundamentals/command/reference/cf_book/cf_r1.html
```

### What happened

```text
ESTAB 0 0 192.168.1.10:39412 192.168.2.10:7100 timer:(keepalive,3.788ms,0)
ESTAB 0 0 192.168.1.10:39412 192.168.2.10:7100 timer:(keepalive,2.769ms,1)
ESTAB 0 0 192.168.1.10:39412 192.168.2.10:7100 timer:(keepalive,1.518ms,2)
ESTAB 0 0 192.168.1.10:39412 192.168.2.10:7100 timer:(keepalive,205ms,3)
State Recv-Q Send-Q Local Address:Port Peer Address:Port
TcpExtTCPAbortOnTimeout         1
TcpExtTCPKeepAlive              7
```

Reading the progression and counters:

- The unanswered-probe counter in `timer:(keepalive, ..., N)` stepped `0 → 1 → 2 → 3`, five seconds
  apart, and on the next poll the socket was gone — torn down roughly 30 seconds after the cut
  (whatever remained of the 20 s idle window plus 3 × 5 s).
- `TcpExtTCPKeepAlive 7`: total keepalive probes transmitted (both answered probes before the cut
  and the 3 unanswered ones).
- `TcpExtTCPAbortOnTimeout 1`: counts the kernel aborting the socket after all 3 probes went
  unanswered, returning an error to `socat` so a real application knows immediately to reconnect
  instead of hanging.

Now open the connection again, as in Task 1, so the check finds it.

## Verify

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
2. Many protocols (Border Gateway Protocol (BGP), Secure Shell (SSH), Hypertext Transfer Protocol (HTTP)/2) send their own keepalives instead of relying on TCP's. What can
   an application-level heartbeat tell you that a TCP keepalive can't?

## Reference

- [RFC 1122 §4.2.3.6](https://www.rfc-editor.org/rfc/rfc1122#section-4.2.3.6): TCP keepalives, off by default, at least 2 hours
- [RFC 9293 §3.8.4](https://www.rfc-editor.org/rfc/rfc9293#section-3.8.4): keep-alives in the current TCP standard
- [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html): `SO_KEEPALIVE`, `TCP_KEEPIDLE`, `TCP_KEEPINTVL`, `TCP_KEEPCNT`
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_keepalive_time`, `tcp_keepalive_intvl`, `tcp_keepalive_probes`
- [socat(1)](http://www.dest-unreach.org/socat/doc/socat.html): `keepalive`, `keepidle`, `keepintvl`, `keepcnt`
