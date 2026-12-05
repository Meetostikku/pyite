# Closing: FIN, RST and TIME-WAIT

## Scenario

Connections open, and they must also end. In this lab `client` fetches a web page, which opens and
closes a connection in under a tenth of a second. You'll find out which side is left waiting
afterwards, and why. Then you'll knock on a port where nobody is listening.

## Concepts for this lab

In `tcp-connections-handshake` you saw how a Transmission Control Protocol (TCP) connection moves to
`ESTABLISHED` via the three-way handshake (see `tcp-primer` for the full 11-state machine). Ending a
connection is just as deliberate, because both directions are independent byte streams that must be
drained cleanly without losing the last bytes.

### Active close, passive close, and the close states

Because TCP is full-duplex, each direction closes separately with a **FIN** (finish) flag, which
consumes 1 sequence number just like `SYN` so it can be reliably acknowledged (Request for Comments
(RFC) 9293 §3.6):

- **Active close (the side that sends the first `FIN`):** moves `ESTABLISHED → FIN-WAIT-1` upon
  sending `FIN`, then `FIN-WAIT-2` once its `FIN` is acknowledged. In `FIN-WAIT-2` it can still
  receive data from the peer. When the peer's `FIN` arrives, it sends the final acknowledgement
  (`ACK`) and enters **`TIME-WAIT`**. (If both sides send `FIN` at the exact same moment, both
  transition through `CLOSING` into `TIME-WAIT`.)
- **Passive close (the side that receives the first `FIN`):** acknowledges the `FIN` and moves
  `ESTABLISHED → CLOSE-WAIT`, notifying its local application of end-of-file. Once the application
  finishes sending and closes the socket, TCP sends its own `FIN` and moves to `LAST-ACK`. When the
  final `ACK` arrives, the socket is freed (`CLOSED`) immediately — no `TIME-WAIT`.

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

### Why TIME-WAIT exists

Only the side that sends the **first `FIN`** (the active closer) enters `TIME-WAIT`. Holding the
4-tuple for a waiting period solves two problems (RFC 9293 §3.6):

1. **Reliable final ACK:** if the active closer's final `ACK` is lost, the passive closer's `LAST-ACK`
   timer fires and it resends its `FIN`. Because the active closer is still in `TIME-WAIT`, it can
   re-ACK the `FIN` so the peer closes cleanly instead of timing out with a reset.
2. **Preventing old duplicate segments:** delayed packets from the dead connection could still be
   circulating in the network. Holding the 4-tuple for twice the **Maximum Segment Lifetime (MSL)**
   — 4 minutes in the RFC (2 × 120 s), shortened to a fixed **60 seconds** on Linux — guarantees old
   packets expire before a new connection can reuse the same four numbers.

### Graceful FIN versus abrupt RST

A **RST** (reset) immediately aborts a connection with no four-way exchange and no `TIME-WAIT`
(RFC 9293 §3.5.2). A kernel sends `RST` in two main cases: when a `SYN` arrives for a port with no
listening socket (connection refused), or when a segment arrives for a connection the host no longer
has in its socket table (for example after a crash and reboot).

## Before you start

- `tcp-connections-handshake`: the handshake and sequence numbers.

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

Because `server` sent the first `FIN`, `server` performed the active close and holds the `TIME-WAIT`
entry for 60 seconds, while `client`'s `TIME-WAIT` list is empty. On a busy web server, holding
thousands of `TIME-WAIT` entries is cheap (~200 bytes of kernel memory each) because its local port
(`80`) is shared across all clients. `TIME-WAIT` only becomes a bottleneck on a host opening many
short-lived outgoing connections to one destination, where each entry ties up one of its ~28,000
ephemeral ports for 60 seconds.

## RST: "no such connection"

A **RST** (reset) is not a goodbye. It means "I have no connection like this, stop". A host sends one
when a packet arrives that no socket wants, for example a `SYN` (synchronise) to a port where
nothing listens.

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

Notice `Flags [R.]` (`RST` + `ACK`), `seq 0` (the server never chose an Initial Sequence Number
(ISN)), `ack 4083619488`
(client's `SYN` seq + 1, proving the reset answers that exact `SYN`), and `win 0`. `curl` failed in
one round trip (40 ms) with exit code 7 ("Failed to connect / Connection refused"). A firewall that
silently drops the `SYN` instead forces `curl` to retry on a doubling backoff until its timeout
expires. When users say "it fails immediately" versus "it hangs", that is the difference between a
`RST` and a silent drop.

<details class="deeper"><summary>Going deeper: don't cut TIME-WAIT short</summary>

Linux's `net.ipv4.tcp_tw_reuse` lets a new *outgoing* connection reuse a `TIME-WAIT` entry when
timestamps prove its packets are newer (RFC 6191). Ending connections with `RST` to skip
`TIME-WAIT`, or shortening it, brings back the stale-packet hazards RFC 1337 describes. The real fix
for a proxy running out of ephemeral ports is to keep connections open and reuse them (HTTP
keep-alive).

</details>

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
- Stop it: Linux only accepts a RST whose sequence number is exactly the next one expected and
  answers near misses with a "challenge ACK" (RFC 5961); routers add the TCP Authentication Option
  (TCP-AO) to their BGP sessions (`inet-session-hardening`).

## Further consideration

1. A load balancer opens connections to back-end servers on behalf of users. Which side of each of
   those connections ends in TIME-WAIT, and when would that start to limit you?
2. Why does a server end a connection with FIN rather than RST, even though RST frees everything at
   once? When is RST the right choice?

## Reference

- [RFC 9293 §3.6](https://www.rfc-editor.org/rfc/rfc9293#section-3.6): closing a connection and TIME-WAIT
- [RFC 9293 §3.3.2](https://www.rfc-editor.org/rfc/rfc9293#section-3.3.2): the state machine
- [RFC 9293 §3.5.2](https://www.rfc-editor.org/rfc/rfc9293#section-3.5.2): when a host sends a reset
- [RFC 5961](https://www.rfc-editor.org/rfc/rfc5961): blind reset attacks and challenge ACKs (Security lens)
- [RFC 1337](https://www.rfc-editor.org/rfc/rfc1337) and [RFC 6191](https://www.rfc-editor.org/rfc/rfc6191): TIME-WAIT hazards and reuse
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_tw_reuse`
