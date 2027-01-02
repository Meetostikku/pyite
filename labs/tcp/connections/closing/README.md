# Closing: FIN, RST and TIME-WAIT

## Introduction

**The problem.** In `tcp-connections-handshake` you saw how a Transmission Control Protocol (TCP) connection reaches
`ESTABLISHED` through the three-way handshake. (See `tcp-primer` for the full 11-state machine.)
Ending a connection is just as deliberate. A connection is two independent byte streams, one each
way. Each must be finished cleanly, without losing its last bytes.

**Where this lab fits.** This is the third of four labs in the connections series. It ends the chat
connection that `tcp-connections-sockets` opened and `tcp-connections-handshake` captured, first
gracefully and then abruptly. The last lab of the series, `tcp-connections-syn-cookies`, returns to
the start of a connection. The history of one hole in the close, found in 1992, waits in a fold in
*Why TIME-WAIT exists*, once that state is explained.

## Before you start

- `tcp-connections-handshake`: the three-way handshake, sequence numbers and the initial sequence
  number (ISN).
- The sockets lab earlier in this series: the 4-tuple, ephemeral ports, and reading socket states with ss.

## Scenario

Connections open, and they must also end. In this lab `client` fetches a web page, which opens and
closes a connection in under a tenth of a second. You'll find out which side is left waiting
afterwards, and why. Then you'll knock on a port where nobody is listening.

## Concepts for this lab

### Active close, passive close, and the close states

TCP is full-duplex, so each direction closes on its own, with a **FIN** (finish) flag. A FIN uses
up one sequence number, just like the synchronize (`SYN`) flag, so it can be acknowledged reliably
(Request for Comments (RFC) 9293 §3.6). The two ends play different roles:

- **Active close (the side that sends the first `FIN`):** it moves `ESTABLISHED → FIN-WAIT-1` when
  it sends its `FIN`, then to `FIN-WAIT-2` once that `FIN` is acknowledged. In `FIN-WAIT-2` it can
  still receive data from the peer. When the peer's `FIN` arrives, it sends the final
  acknowledgment (`ACK`) and enters **`TIME-WAIT`**. (If both sides send `FIN` at the same moment,
  both pass through `CLOSING` into `TIME-WAIT`.)
- **Passive close (the side that receives the first `FIN`):** it acknowledges the `FIN` and moves
  `ESTABLISHED → CLOSE-WAIT`. Its application is told end-of-file. Once the application finishes
  sending and closes the socket, TCP sends its own `FIN` and moves to `LAST-ACK`. When the final
  `ACK` arrives, the socket is freed (`CLOSED`) at once, with no `TIME-WAIT`.

<details class="deeper"><summary>Going deeper: half-close, <code>shutdown()</code>, and states with and without timers</summary>

**Half-close.** A FIN only says "I won't send any more"; it says nothing about receiving. An
application can send its FIN and keep reading with `shutdown(fd, SHUT_WR)`. A classic use is a client
that uploads a file, half-closes to mark the end, then reads the server's answer. Plain `close()` ends both directions at once, as far as the
application is concerned. TCP still has to finish the exchange.

**Who times out where.** Each close state waits for something, and only some have a timer.

| State | Waiting for | Linux limit |
|---|---|---|
| FIN-WAIT-1 | the ACK of our FIN | the FIN is resent like data; an orphaned socket (application already closed) gives up after `tcp_orphan_retries` |
| FIN-WAIT-2 | the peer's FIN | if the application has closed, `net.ipv4.tcp_fin_timeout` = 60 s; otherwise forever |
| CLOSE-WAIT | our own application to call `close()` | none: a socket stuck here means the application has not closed it |
| LAST-ACK | the ACK of our FIN | the FIN is resent; then the socket is dropped |
| TIME-WAIT | nothing, it's a quarantine | fixed 60 s (`TCP_TIMEWAIT_LEN`, a kernel constant, not a sysctl) |

A socket the application has already closed but TCP still holds is an **orphan**. Linux caps them at
`net.ipv4.tcp_max_orphans` and logs "too many orphaned sockets" when a server under attack hits the
cap.

</details>

```mermaid
stateDiagram-v2
  [*] --> ESTABLISHED
  ESTABLISHED --> FIN_WAIT_1: send FIN (active)
  FIN_WAIT_1 --> FIN_WAIT_2: recv ACK
  FIN_WAIT_2 --> TIME_WAIT: recv FIN / send ACK
  FIN_WAIT_1 --> CLOSING: recv FIN / send ACK (simultaneous)
  CLOSING --> TIME_WAIT: recv ACK
  TIME_WAIT --> CLOSED: timeout (2 MSL)
  ESTABLISHED --> CLOSE_WAIT: recv FIN / send ACK (passive)
  CLOSE_WAIT --> LAST_ACK: send FIN
  LAST_ACK --> CLOSED: recv ACK
```

The rare path through `CLOSING`, when both sides close at the same moment, looks like this:

```show
title: Both sides close at once
text: Simulated. Step through a simultaneous close, where both FINs cross on the WAN.
start:
  ports: {client:eth1: {text: ESTABLISHED, tone: ok}, server:eth1: {text: ESTABLISHED, tone: ok}}
simulate:
  - caption: Both applications close at the same moment. Each side sends a FIN and moves to FIN-WAIT-1; the two FINs cross on the r1–r2 link.
    send:
      - {path: [client, r1, r2, server], label: FIN, color: "#c92a2a"}
      - {path: [server, r2, r1, client], label: FIN, color: "#c92a2a"}
    ports: {client:eth1: {text: FIN-WAIT-1, tone: warn}, server:eth1: {text: FIN-WAIT-1, tone: warn}}
  - caption: Each side receives a FIN while its own is still unacknowledged. It acknowledges the peer's FIN and moves to CLOSING.
    send:
      - {path: [client, r1, r2, server], label: ACK, color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: ACK, color: "#1c7ed6"}
    ports: {client:eth1: {text: CLOSING, tone: warn}, server:eth1: {text: CLOSING, tone: warn}}
  - caption: Each ACK covers the other side's FIN, so both move to TIME-WAIT. Both sides were active closers, so both wait.
    ports: {client:eth1: {text: TIME-WAIT, tone: muted}, server:eth1: {text: TIME-WAIT, tone: muted}}
```

### Why TIME-WAIT exists

Only the side that sends the **first `FIN`** (the active closer) enters `TIME-WAIT`. It keeps the
4-tuple reserved for a while after the connection ends. That solves two problems (RFC 9293 §3.6):

1. **The final ACK can be repeated.** If the active closer's final `ACK` is lost, the passive
   closer's `LAST-ACK` timer fires and it resends its `FIN`. The active closer is still in
   `TIME-WAIT`, so it can acknowledge the `FIN` again. The peer then closes cleanly, instead of
   timing out with a reset.
2. **Old segments die out.** Delayed packets from the dead connection could still be traveling
   through the network. The wait lasts twice the **Maximum Segment Lifetime (MSL)**: 4 minutes in
   the RFC (2 × 120 s), shortened to a fixed **60 seconds** on Linux. That guarantees old packets
   expire before a new connection can reuse the same four numbers.

```show
title: TIME-WAIT catches a resent FIN
text: Step through a real close where the active closer's last ACK was lost on purpose.
simplifies: "A throwaway run: a small Python client on client talks to a socat listener on server port 7005, and a rule on r1 drops client's last ACK once. Times are when client's capture saw each packet, counted from client's FIN."
scene:
  type: ladder
  parties: [client, server]
  from: "tcp-connections-closing, tcpdump 4.99 and nft on r1, kernel 6.8 (throwaway run, Dec 20)"
simulate:
  - caption: client closes first, so it is the active closer. Its FIN goes out, and server's socat closes as soon as it reads the end of the stream.
    send:
      - {from: client, to: server, label: "close (FIN) seq 1023422871", time: "0 ms"}
    mark: {client: {text: closes first, tone: warn}}
  - caption: server acknowledges client's FIN and sends its own in the same packet, then waits for the last ACK (LAST-ACK).
    send:
      - {from: server, to: client, label: "ack 1023422872 + close (FIN)", time: "+41.7 ms"}
    mark: {server: {text: waits for ACK, tone: info}}
  - caption: client acknowledges server's FIN, ack 39552780, and enters TIME-WAIT. r1's rule drops that ACK; its counter shows 1 packet, 40 bytes.
    send:
      - {from: client, to: server, label: "ack 39552780", time: "+41.7 ms", drop: lost}
    mark: {client: {text: waits (TIME-WAIT), tone: muted}}
  - caption: server hears nothing. 247 ms after its first FIN, its retransmission timer fires and it sends the same FIN again.
    send:
      - {from: server, to: client, label: "FIN again", time: "+288.6 ms"}
  - caption: client still remembers the connection, because it is in TIME-WAIT, so it acknowledges the FIN again 97 µs later. server closes cleanly; ss on server finds no socket left on port 7005.
    send:
      - {from: client, to: server, label: "ack 39552780 again", time: "+288.7 ms"}
    mark: {server: {text: closed, tone: ok}}
  - caption: ss -tn state time-wait on client still lists the connection to port 7005. Without TIME-WAIT, client would have forgotten it and answered the resent FIN with a reset (RST).
    mark: {client: {text: still in TIME-WAIT, tone: muted}}
```

**Why 2 minutes?** The number was chosen, not measured. The standard calls its 2-minute segment
lifetime an engineering choice, open to change if experience says so ([RFC 9293
§3.4.2](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.4.2)). That is the trade-off in one
number: wait longer and the same four numbers stay unusable for new connections for longer ([RFC
6191](https://www.rfc-editor.org/rfc/rfc6191.html) describes the reuse problem); wait less and a
very late packet has a better chance of meeting a new connection on the same four numbers.

**A hole in the quarantine.** A stray old packet can end TIME-WAIT early. The packet draws an answer,
the far end no longer knows the connection and replies with a reset (RST), and the reset wipes out the
quarantine. This is called TIME-WAIT assassination. The simplest fix is to ignore resets while in
TIME-WAIT ([RFC 1337](https://www.rfc-editor.org/rfc/rfc1337.html)).

<details class="deeper"><summary>Going deeper: how TIME-WAIT assassination was found, 1992</summary>

Bob Braden of the Information Sciences Institute described the hole
in TIME-WAIT and gave it its name. It came to light during experiments to validate the TCP extensions for
high performance that RFC 1323 had just proposed ([RFC
1337](https://www.rfc-editor.org/rfc/rfc1337.html)).

</details>

### Graceful FIN versus abrupt RST

A FIN is a polite goodbye. A **RST** (reset) is a hang-up: it aborts a connection at once, with no
four-way exchange and no `TIME-WAIT` (RFC 9293 §3.5.2). A kernel sends `RST` in two main cases:

- a `SYN` arrives for a port with no listening socket (connection refused);
- a segment arrives for a connection the host no longer has in its socket table, for example after
  a crash and reboot.

<details class="deeper"><summary>Going deeper: other ways a RST is born, and which ones a host believes</summary>

Besides "no listener" and "no such connection", a host sends a RST when:

- the application **closes a socket with unread data** in its receive buffer. RFC 1122 §4.2.2.13
  says it SHOULD, and Linux does. The peer learns its last bytes were never read; a clean FIN would
  suggest they were;
- the application asks for an **abortive close** by setting `SO_LINGER` with a timeout of 0, then
  closing. It skips TIME-WAIT, at the cost the TIME-WAIT fold below
  describes;
- a segment arrives in SYN-SENT whose ACK number doesn't match the synchronize (SYN) segment it
  sent. That is the old-duplicate case from the handshake lab (`tcp-connections-handshake`).

A RST is never acknowledged and never resent. If it's lost, the peer finds out on its next segment,
which draws another RST.

Accepting a RST is the dangerous direction. The original TCP specification (RFC 793) accepted any
RST whose sequence number fell in the receive window. In 2004 Paul Watson's "Slipping in the Window"
showed that a single forged packet anywhere in the receive window would do, so an attacker did not
have to cover the whole 2^32 sequence space (RFC 4953 §1).

RFC 4953 §1 calls it a new version of a vulnerability in Border Gateway Protocol (BGP) connections
between core routers. RFC 5961 §3 now requires an exact match with the next expected sequence
number. A RST in the window but not exact draws a **challenge ACK**, and only a peer that really
sent the RST can answer it correctly. Linux implements this.

</details>

```show
title: A reboot forgets every connection
text: Simulated. Step through client sending on a connection server no longer has.
tables:
  "server: socket table":
    columns: [socket, remote, state]
    rows:
      - [conn 1, "192.168.1.10:48234", ESTAB]
simulate:
  - caption: server crashes and reboots. Its kernel starts with an empty socket table. client has no idea, and still holds the connection as ESTABLISHED.
    ports: {server:eth1: {text: rebooted, tone: bad}, client:eth1: {text: ESTABLISHED, tone: ok}}
    tables: {"server: socket table": {del: [conn 1]}}
  - caption: client sends the next chat message on the old connection.
    send:
      - {path: [client, r1, r2, server], label: "data 48234 → 7000", color: "#e8590c"}
  - caption: No socket matches those four numbers, so server answers with a RST. client's connection is torn down at once, with no FIN exchange and no TIME-WAIT, and the application sees connection reset.
    send:
      - {path: [server, r2, r1, client], label: RST, color: "#c92a2a"}
    ports: {client:eth1: {text: reset, tone: bad}}
```

## Two directions, two goodbyes

Think of `TIME-WAIT` like leaving a party: you've said goodbye, but you pause by the door a moment
in case someone calls after you.

```mermaid
stateDiagram-v2
  [*] --> ESTABLISHED
  ESTABLISHED --> FIN_WAIT_1: I send FIN first
  FIN_WAIT_1 --> FIN_WAIT_2: recv ACK
  FIN_WAIT_2 --> TIME_WAIT: recv FIN / send ACK
  TIME_WAIT --> [*]: 60 s on Linux
  ESTABLISHED --> CLOSE_WAIT: their FIN arrives first
  CLOSE_WAIT --> LAST_ACK: I send FIN
  LAST_ACK --> [*]: my FIN is ACKed
```

```show
title: Two directions, two goodbyes
text: Simulated. Here client closes first; in the lab, watch who does.
simulate:
  - caption: client has nothing more to send. It sends a FIN, and waits for server's half to close too.
    send:
      - {path: [client, r1, r2, server], label: FIN, color: "#c92a2a"}
    ports: {client:eth1: {text: FIN-WAIT-1, tone: warn}}
  - caption: server acknowledges. It may still send data in its own direction.
    send:
      - {path: [server, r2, r1, client], label: ACK, color: "#c2255c"}
    ports: {client:eth1: {text: FIN-WAIT-2, tone: info}, server:eth1: {text: CLOSE-WAIT, tone: info}}
  - caption: When its application closes the socket, server sends its own FIN.
    send:
      - {path: [server, r2, r1, client], label: FIN, color: "#c92a2a"}
    ports: {server:eth1: {text: LAST-ACK, tone: warn}}
  - caption: client acknowledges and waits in TIME-WAIT, in case its last ACK was lost and the FIN comes again. server is done.
    send:
      - {path: [client, r1, r2, server], label: ACK, color: "#1c7ed6"}
    ports: {client:eth1: {text: TIME-WAIT 60 s, tone: muted}, server:eth1: {text: CLOSED, tone: muted}}
```

**Predict:** the web server answers with the Hypertext Transfer Protocol (HTTP) version 1.0, which
means "I'll close the connection once the page is sent". Which side will end in TIME-WAIT?

**Task 1.** Fetch the page from `client`, then look for TIME-WAIT on both sides within a minute:

```bash on:client
timeout 6 tcpdump -l -n -i eth1 'tcp port 80 and tcp[tcpflags] & tcp-fin != 0' & sleep 1
curl -s -o /dev/null -w '%{http_code}\n' http://192.168.2.10/; sleep 1
ss -tn state time-wait
```

```bash on:server
ss -tn state time-wait
```

```vendors
ios-xe:
  cmd: |
    ! the router's own TCP sessions and their states, TIMEWAIT included
    show tcp brief numeric
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/command/iap-cr-book/iap-s3.html
junos:
  cmd: |
    # the Routing Engine's own sockets, TIME_WAIT included
    show system connections
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/reference/command-summary/show-system-connections.html
```

### What happened

```text
192.168.2.10.80 > 192.168.1.10.54412: Flags [FP.], seq 3592053678:3592053696, ack 2314984560, ... length 18: HTTP
192.168.1.10.54412 > 192.168.2.10.80: Flags [F.], seq 1, ack 19, win 501, length 0
```

Reading the capture line by line:

- `Flags [FP.]`: `F` (`FIN`), `P` (`PSH`, deliver to application immediately), and `.` (`ACK`).
  `server` piggybacked its `FIN` onto the last 18 bytes of the HTTP reply (`seq 3592053678:3592053696`).
- `Flags [F.], seq 1, ack 19`: `client` acknowledged all 18 data bytes **plus 1 for the FIN**
  (`ack 19` in relative numbers) and combined its own `FIN` into the same packet, turning a
  four-packet close into three packets.

`server` sent the first `FIN`, so `server` did the active close. It holds the `TIME-WAIT` entry
for 60 seconds. `client`'s `TIME-WAIT` list has no port 80 entry. (A port 7000 line there is a
leftover from the last lab, if you closed that connection less than a minute ago.)

**Is TIME-WAIT a problem?** On a busy web server, thousands of `TIME-WAIT` entries are cheap: Linux keeps each as a
small record, much smaller than a full socket. Its local port (`80`) is shared across all clients, so no port runs
out. `TIME-WAIT` only becomes a bottleneck on a host that opens many short outgoing connections to
one destination. There, each entry ties up one of its ~28,000 ephemeral ports for 60 seconds.

Here is what Task 1 captured, as a picture: `server` closes first and ends in `TIME-WAIT`.

```show
title: The web server closes first
text: Step through the last three packets of a Task 1 fetch, and what ss found on each side afterwards.
simplifies: The routers are left out, and the handshake, request and first part of the reply are cut. The capture's absolute numbers are shown, from a fresh run of Task 1.
scene:
  type: ladder
  parties: [client, server]
  from: "tcp-connections-closing Task 1, tcpdump -S and ss on both hosts (throwaway run, Dec 19)"
simulate:
  - caption: HTTP/1.0 means server closes once the page is sent. Its close, the FIN (finish) flag, rides on the last 18 bytes of the reply; tcpdump prints the flags as [FP.].
    send:
      - from: server
        to: client
        label: "last 18 B + close (FIN)"
        pdu: {proto: TCP FIN+PSH+ACK, Ports: 80 > 42414, Seq: "1064048401:1064048419", Len: "18"}
        tag: [Seq, Len]
    mark: {server: {text: closes first, tone: warn}}
  - caption: curl has its page and closes at once. client acknowledges the 18 bytes plus 1 for the FIN, ack 1064048420, and sends its own FIN in the same packet.
    send:
      - from: client
        to: server
        label: "ack 1064048420 + close too (FIN)"
        pdu: {proto: TCP FIN+ACK, Ports: 42414 > 80, Seq: "1531210499", Ack: "1064048420"}
        new: [Ack]
        tag: [Ack]
  - caption: 40 ms later server acknowledges client's FIN, ack 1531210500, one more than client's last sequence number.
    send:
      - from: server
        to: client
        label: "got your close (ack 1531210500)"
        pdu: {proto: TCP ACK, Ports: 80 > 42414, Ack: "1531210500"}
  - caption: server closed first, so it waits 60 seconds in TIME-WAIT; ss -tn state time-wait finds the entry there. client's list has no port 80 entry.
    mark: {server: {text: waits 60 s, tone: muted}, client: {text: "closed, no wait", tone: ok}}
```

```quiz
question: "In Task 1, why did `server`, not `client`, end up in TIME-WAIT?"
choices:
  - text: "server sent the first FIN, so it was the active closer"
    correct: true
    why: "Only the side that closes first goes through FIN-WAIT into TIME-WAIT. With HTTP/1.0 the server closes once the page is sent."
  - text: "Servers always hold TIME-WAIT, so clients don't have to"
    why: "TIME-WAIT follows who closed first, not who is the server. A client that closes first holds it."
  - text: "client's ACK was lost, so server had to wait"
    why: "Nothing was lost in the capture; TIME-WAIT is entered on every active close, lost packet or not."
```

```quiz
question: "A proxy opens thousands of short connections per second to one backend and starts failing to connect. TIME-WAIT is involved how?"
choices:
  - text: "Each TIME-WAIT entry uses a lot of memory, so the proxy runs out of RAM"
    why: "Linux keeps each entry as a small record, much smaller than a full socket; memory is not the limit."
  - text: "Each TIME-WAIT entry holds one of the proxy's ephemeral ports to that backend for 60 seconds, and about 28,000 run out"
    correct: true
    why: "The proxy is the active closer, and every 4-tuple to the same backend address and port differs only in its source port. Reusing connections (keep-alive) is the real fix."
  - text: "The backend refuses new connections while it has TIME-WAIT entries"
    why: "The backend, as passive closer, ends in CLOSED, and a listening socket is not blocked by TIME-WAIT entries anyway."
```

## RST: "no such connection"

A **RST** is not a goodbye. It means "I have no connection like this, stop". A host sends one
when a packet arrives that no socket wants, for example a `SYN` to a port where nothing listens.

```show
title: A SYN to a closed port
text: "Simulated. Live: run the curl below while the card runs."
live:
  link: r1:eth2
  filter: tcp port 7001
simulate:
  - caption: client asks for a connection to port 7001, where nothing listens on server.
    send:
      - {path: [client, r1, r2, server], label: "SYN to :7001", color: "#1c7ed6"}
  - caption: No socket wants it, so server's kernel answers with a reset at once, and client gives up.
    send:
      - {path: [server, r2, r1, client], label: "RST", color: "#c92a2a"}
```

```bash on:client
timeout 4 tcpdump -n -i eth1 -c 2 'tcp port 7001' & sleep 1
curl -s -m 2 http://192.168.2.10:7001/; echo "curl exit code $?"; sleep 1
```

```text
192.168.1.10.59738 > 192.168.2.10.7001: Flags [S], seq 4083619487, ...
192.168.2.10.7001 > 192.168.1.10.59738: Flags [R.], seq 0, ack 4083619488, win 0, length 0
```

Notice four fields:

- `Flags [R.]`: `RST` + `ACK`.
- `seq 0`: the server never chose an Initial Sequence Number (ISN).
- `ack 4083619488`: client's `SYN` seq + 1, proving the reset answers that exact `SYN`.
- `win 0`.

`curl` failed in one round trip (40 ms) with exit code 7 ("Failed to connect / Connection
refused"). A firewall that silently drops the SYN is different. The kernel then retransmits the `SYN` on a
backoff (Linux's tcp_syn_retries defaults to 6, about 67 seconds before the last retransmission)
until it gives up, or `curl`'s own timeout expires first.

When users say "it fails immediately" versus "it hangs", that is the difference between a `RST` and a
silent drop.

**Why exactly `seq 0` and `ack 4083619488`.** Neither number is chosen freely. RFC 9293 §3.10.7.1
says what a host with no matching connection sends back. If the arriving segment has no ACK bit, as
a `SYN` hasn't, the reset is `<SEQ=0><ACK=SEG.SEQ+SEG.LEN><CTL=RST,ACK>`. `SEG.LEN` counts the `SYN`
as one sequence number (§3.4). So the acknowledgment is the client's ISN plus 1: `4083619487 + 1`.
That makes the reset acceptable to `client`: before giving up, it checks that the reset acknowledges
exactly its `SYN`. Here is the reset's TCP header:

```figure
type: header
title: TCP header of server's reset to client's SYN for port 7001
note: "Layout from RFC 9293 §3.1; values from the capture above; rule from RFC 9293 §3.10.7.1."
fields:
  - {name: Source Port, bits: 16, value: 7001}
  - {name: Destination Port, bits: 16, value: 59738}
  - {name: Sequence Number, bits: 32, value: 0, about: "no connection, so no ISN of its own"}
  - {name: Acknowledgment Number, bits: 32, value: 4083619488, highlight: true, about: "client's SYN sequence number + 1"}
  - {name: Data Offset, short: DOff, bits: 4, value: 5, about: "20 bytes, no options"}
  - {name: Reserved, short: Rsv, bits: 4, value: 0}
  - {name: Control bits, bits: 8, value: "RST, ACK", highlight: true, about: "CWR ECE URG ACK PSH RST SYN FIN"}
  - {name: Window, bits: 16, value: 0}
  - {name: Checksum, bits: 16}
  - {name: Urgent Pointer, bits: 16}
```

The other case in the same rule is the one after a crash and reboot. Here a segment arrives *with*
the ACK bit set: data on a connection the host has forgotten. It gets `<SEQ=SEG.ACK><CTL=RST>`, a
reset with no ACK bit. Its sequence number is the acknowledgment number the stray segment carried.
The sender expects exactly that number from its peer next, so it accepts the reset. In `tcpdump`
that reset shows as `Flags [R]` rather than `[R.]`.

<details class="deeper"><summary>Going deeper: TIME-WAIT on Linux, and don't cut it short</summary>

**How Linux stores it.** When a socket enters TIME-WAIT, Linux replaces the full socket (several
kilobytes with buffers) with a much smaller `inet_timewait_sock` that remembers the
4-tuple, the last sequence numbers and the last timestamp. The wait is a fixed 60 seconds. The table
is capped by `net.ipv4.tcp_max_tw_buckets`. The kernel sets it to half the size of its connection
hash table, which is itself sized from the machine's memory. So the value differs from host to host
(`sysctl` shows it; this lab's virtual machine has 131,072). Past the cap, a closing socket skips
TIME-WAIT entirely, and the kernel counts it in `TcpExtTCPTimeWaitOverflow`.

**A new SYN on a TIME-WAIT 4-tuple.** If a client reconnects using the same four numbers while the
server holds them in TIME-WAIT, the server doesn't refuse. It accepts the SYN when its sequence number
is above the old connection's last one. With timestamps, it also accepts it when its timestamp is
newer (RFC 6191).
The random-but-clock-driven ISN from the handshake lab is what makes that test work.

**Reusing it early.** `net.ipv4.tcp_tw_reuse` lets a new *outgoing* connection reuse a 4-tuple still
in TIME-WAIT, when timestamps prove its packets are newer. Current kernels default it to 2, meaning
loopback only. A sibling option, `tcp_tw_recycle`, was removed in Linux 4.12. It dropped SYNs whose
timestamps went backwards. Clients behind one Network Address Translation (NAT) address have
unrelated clocks, so it silently broke them.

**Don't cut it short.** Ending connections with RST to skip TIME-WAIT, or
shortening it, brings back the stale-packet hazards RFC 1337 describes. The real fix for a proxy
running out of ephemeral ports is to keep connections open and reuse them (HTTP keep-alive).

</details>

```quiz
question: "A user says the connection fails immediately; another says it hangs for a minute and then fails. Which is which?"
choices:
  - text: "Immediately: a RST from a host with nothing listening. Hangs: a firewall silently dropping the SYN"
    correct: true
    why: "A RST answers in one round trip. A dropped SYN draws no answer, so the client retries on a doubling timer until it gives up."
  - text: "Immediately: a firewall drop. Hangs: nothing listening"
    why: "A closed port answers at once with a RST; it's the silent drop that makes the client wait."
  - text: "Both are RSTs; the hang is just a slow server"
    why: "A RST arrives one round trip later whatever the server's load; its kernel sends it, not the application."
```

```quiz
question: "The RST in the capture shows `ack 4083619488`, client's SYN sequence number plus one. Why does that matter?"
choices:
  - text: "It proves the RST answers that exact SYN, so client accepts it"
    correct: true
    why: "A host only accepts a RST that fits its connection; acknowledging the SYN's number shows it came in reply to this attempt."
  - text: "It tells client which ISN server would have used"
    why: "server never picked an ISN; that is why the RST carries seq 0."
  - text: "It means server acknowledged the SYN and the connection opened briefly"
    why: "No connection opened: there was no SYN-ACK. The ACK flag on a RST just ties it to the SYN."
```

## Summary

- A connection is two byte streams, one each way, and each direction is closed on its own with a FIN and
  an ACK.
- The side that sends the first FIN is the active closer, and it ends in TIME-WAIT. The other side goes
  through CLOSE-WAIT and LAST-ACK and is then finished at once.
- TIME-WAIT does two jobs: it lets the last ACK be repeated if it was lost, and it lets old packets die
  out before the same four numbers are used again.
- You fetched a page over HTTP/1.0 and found the TIME-WAIT entry on the server, because the server closed
  first.
- TIME-WAIT is cheap on a busy server. It becomes a bottleneck on a host that opens many short connections
  to one destination, because each entry holds an ephemeral port for 60 seconds.
- A RST aborts a connection at once, with no TIME-WAIT. You drew one from a closed port and read its two
  numbers: sequence number 0, and an acknowledgment of your SYN plus one.
- A connection that fails at once met a RST; one that hangs met a silent drop.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| FIN | The flag that finishes one direction of a connection; it uses up one sequence number | Active close, passive close, and the close states |
| Active close | The part played by the side that sends the first FIN | Active close, passive close, and the close states |
| Passive close | The part played by the side that receives the first FIN | Active close, passive close, and the close states |
| CLOSE-WAIT | The peer has closed, and TCP waits for the local application to close too | Active close, passive close, and the close states |
| TIME-WAIT | The state that keeps the 4-tuple reserved after the active closer's last ACK, 60 seconds on Linux | Why TIME-WAIT exists |
| Maximum Segment Lifetime (MSL) | How long a segment may survive in the network, 2 minutes in the RFC; TIME-WAIT lasts twice that | Why TIME-WAIT exists |
| RST | A reset: it aborts a connection at once and says there is no such connection | Graceful FIN versus abrupt RST |
| Challenge ACK | The answer to a RST that is in the window but not at the exact expected number | Graceful FIN versus abrupt RST |

## Verify

```console
labctl check tcp-connections-closing
```

The check looks for a live entry, which disappears after 60 seconds. If it fails, fetch the page
again and check straight away.

## Security lens

- Anyone who can guess a connection's four numbers and a sequence number close enough can send a
  forged RST and cut it. Long Border Gateway Protocol (BGP) sessions between routers were the classic target.
- Notice it: sessions that drop with "connection reset by peer" when nobody touched either end.
- Stop it: Linux only accepts a RST whose sequence number is exactly the next one expected. It
  answers near misses with a "challenge ACK" (RFC 5961). BGP sessions can also use the TCP
  Authentication Option (TCP-AO, RFC 5925), which replaces the older TCP Message Digest 5 (MD5) option
  (`inet-session-hardening`).

## Further consideration

1. A load balancer opens connections to back-end servers on behalf of users. Which side of each of
   those connections ends in TIME-WAIT, and when would that start to limit you?
2. Why does a server end a connection with FIN rather than RST, even though RST frees everything at
   once? When is RST the right choice?

## Reference

- [RFC 9293 §3.4, §3.10.7.1, §3.10.7.3](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.10.7.1): `SEG.LEN` counts SYN and FIN (§3.4); the reset a host without a connection sends, `<SEQ=0><ACK=SEG.SEQ+SEG.LEN><CTL=RST,ACK>` or `<SEQ=SEG.ACK><CTL=RST>` (§3.10.7.1); in SYN-SENT a reset is accepted only if its ACK is acceptable (§3.10.7.3)
- [RFC 9293 §3.6](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.6): closing a connection and TIME-WAIT
- [RFC 9293 §3.3.2](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.3.2): the state machine
- [RFC 9293 §3.5.2](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5.2): when a host sends a reset
- [RFC 1337](https://www.rfc-editor.org/rfc/rfc1337.html) and [RFC 6191](https://www.rfc-editor.org/rfc/rfc6191.html): TIME-WAIT hazards and reuse; RFC 1337 is by R. Braden, May 1992 (Going deeper: how TIME-WAIT assassination was found)
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_tw_reuse`, `tcp_fin_timeout`, `tcp_max_tw_buckets`, `tcp_max_orphans`, `tcp_orphan_retries`
- [RFC 1122 §4.2.2.13](https://www.rfc-editor.org/rfc/rfc1122.html#page-87): closing with unread data may send a RST
- [shutdown(2)](https://man7.org/linux/man-pages/man2/shutdown.2.html) and [socket(7) `SO_LINGER`](https://man7.org/linux/man-pages/man7/socket.7.html): half-close and abortive close
- [RFC 4953 §1](https://www.rfc-editor.org/rfc/rfc4953.html#section-1): defending TCP against spoofing attacks, including Watson's 2004 blind-reset work and RST spoofing against long-lived BGP sessions
- [RFC 5961 §3](https://www.rfc-editor.org/rfc/rfc5961.html#section-3): blind reset attacks, exact-match RST and the challenge ACK (Security lens)
- [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925.html): TCP-AO, which obsoletes the TCP MD5 option
- [RFC 6298 §5.5](https://www.rfc-editor.org/rfc/rfc6298.html#section-5.5): the retransmission timer backs off (RTO doubled)
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html) also: tcp_syn_retries (default 6), ip_local_port_range (32768 to 60999), tcp_challenge_ack_limit (the Linux challenge ACK limit, following RFC 5961)
- [Linux `net/ipv4/tcp_ipv4.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_ipv4.c?h=v6.8) and [`tcp_minisocks.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_minisocks.c?h=v6.8): `tcp_max_tw_buckets` = half the hash table, `TCPTimeWaitOverflow`, SYNs accepted on a TIME-WAIT 4-tuple
- [Linux `include/net/tcp.h`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h?h=v6.8): `TCP_TIMEWAIT_LEN` (60 s)
- [Commit 4396e46187ca, "tcp: remove tcp_tw_recycle"](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/commit/?id=4396e46187ca5070219b81773c4e65088dac50cc): why it broke clients behind NAT; [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html) notes the removal in Linux 4.12
- [RFC 9293 §3.4.2](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.4.2): the 2-minute Maximum Segment Lifetime is an engineering choice
