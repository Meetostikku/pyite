# The handshake and what it agrees

## Introduction

**The problem.** In `tcp-connections-sockets` you saw that each Transmission Control Protocol (TCP) conversation gets
its own socket, named by a 4-tuple. (For the full overview, see `tcp-primer`.) Before any
application byte can cross that socket, the two ends must agree on two things. They must agree on
where each side's byte numbering starts, and on which optional features they'll use. They do it in
the **three-way handshake** (Request for Comments (RFC) 9293 §3.5).

**Where it came from.** The handshake is older than today's TCP. The specification that Vinton Cerf, Yogen Dalal and Carl Sunshine
published in December 1974 thanks R. Tomlinson for both the three-way handshake and the way initial
sequence numbers are chosen ([RFC 675](https://www.rfc-editor.org/rfc/rfc675.html)).

**Where this lab fits.** This is the second of four labs in the connections series. It keeps the
chat connection that `tcp-connections-sockets` opened and looks at how it began. Next,
`tcp-connections-closing` ends it, and `tcp-connections-syn-cookies` shows what a flood of
handshakes that never finish does to a server.

## Before you start

- `tcp-connections-sockets`: listening and connected sockets, the 4-tuple (the four numbers that name a
  connection), ephemeral ports, and the chat service on port 7000 that this lab connects to.

## Scenario

The chat connection from the last lab is open. Before it carried a single byte, `client` and
`server` exchanged three packets to set it up. In this lab you capture those three packets and read
what the two ends agreed.

## Concepts for this lab

### Why three packets, not two?

A two-packet handshake ("hello" / "hello back") proves the client can reach the server. But it
doesn't prove to the server that the client got the reply. Nor does it prove that the client's
address wasn't forged. The third packet, an acknowledgment (`ACK`), closes the loop:

1. **Client sends a synchronize (`SYN`) with `seq = x`:** it moves from `CLOSED` to `SYN-SENT`. The
   `SYN` announces its random 32-bit **Initial Sequence Number (ISN)** `x`, and the TCP options it
   supports.
2. **Server sends `SYN-ACK` (`seq = y, ack = x + 1`):** it moves from `LISTEN` to `SYN-RECEIVED`.
   The `ack` confirms it heard `x`; the `SYN` flag uses up one sequence number, hence `x + 1`. The
   server also announces its own random ISN `y`, and echoes only the options *both* sides support.
3. **Client sends `ACK` (`seq = x + 1, ack = y + 1`):** it moves to `ESTABLISHED`. When the server
   receives this `ACK`, it moves to `ESTABLISHED` too.

<details class="deeper"><summary>Going deeper: lost handshake packets, retry timers and the half-open entry</summary>

Any of the three packets can be lost, and each loss is repaired by a different side.

| Lost | Who notices | What happens (Linux defaults) |
|---|---|---|
| SYN | client: no SYN-ACK arrives | On this lab's kernel (6.8), client resends the SYN 1 s apart, `tcp_syn_linear_timeouts` = 4 times. Then it tries `tcp_syn_retries` = 6 more times, waiting 1, 2, 4, 8, 16 and 32 s. It gives up about 131 s after the first try. Our capture: 11 SYNs, the last 68 s after the first; `socat` gave up at 136 s, each wait running a few milliseconds long. |
| SYN-ACK | both: client hears nothing, server gets no acknowledgment (ACK) | client resends its SYN. server also resends the SYN-ACK on its own timer: `tcp_synack_retries` = 5 retries (about 63 s). |
| final ACK | server: it stays in SYN-RECEIVED | client is already ESTABLISHED and may send data. The first data segment carries the same ACK number, so the server completes the handshake from that. |

The initial timeout of 1 second comes from RFC 6298 §2.1, because no round-trip time (RTT) sample
exists yet. The handshake round trip then becomes the first RTT sample. That's also why a single
lost SYN adds a full second before the connection opens. The first RTT measurement then replaces that
guess (RFC 6298 §2.2).

On the server, a connection in SYN-RECEIVED isn't a full socket. Linux stores it as a small
**request socket** (`struct request_sock`, about 304 bytes according to the kernel's
`tcp_max_syn_backlog` documentation) hanging off the listener. Only when
the final ACK arrives does it build the full socket, with buffers and congestion state. That keeps a
flood of SYNs cheap, up to a point the SYN-cookies lab (`tcp-connections-syn-cookies`) explores.

</details>

The third packet also protects against an old, delayed `SYN` from a connection that no longer
exists (RFC 9293 §3.5). The card plays that case.

```show
title: Why the client gets the last word
text: Simulated. Step through an old duplicate SYN reaching server long after its connection ended.
start:
  ports: {server:eth1: {text: LISTEN, tone: info}}
simulate:
  - caption: A SYN client sent minutes ago, for a connection it has since abandoned, has been sitting in a queue somewhere. It finally reaches server, with an old ISN, call it z.
    send:
      - {path: [r2, server], label: "old SYN seq=z", color: "#868e96"}
  - caption: server can't tell it is old, so it answers as usual with a SYN-ACK acknowledging z+1 and moves to SYN-RECEIVED.
    send:
      - {path: [server, r2, r1, client], label: "SYN-ACK ack=z+1", color: "#1c7ed6"}
    ports: {server:eth1: {text: SYN-RECEIVED, tone: warn}}
  - caption: client has no connection waiting on that number, so the SYN-ACK makes no sense to it. It answers with a reset (RST) instead of the ACK.
    send:
      - {path: [client, r1, r2, server], label: RST, color: "#c92a2a"}
  - caption: server drops the half-open connection. With only two packets, server would have opened a connection nobody wanted; the third packet is the client confirming it really asked.
    ports: {server:eth1: {text: LISTEN, tone: info}}
```

**The designers' own reason.** Of everything the third packet does, the standard names this case as
the principal one: it stops old duplicate connection requests from causing confusion ([RFC 9293
§3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5)). A network that may delay a packet
can deliver a request long after its sender gave up on it. With only two packets, the server would
have to treat that stale request as a live caller. With three, the client gets the chance to say "I
never asked for that", and the server forgets the half-built connection.

The cost is that data waits for a full round
trip; TCP Fast Open ([RFC 7413](https://www.rfc-editor.org/rfc/rfc7413.html)) exists to save it.

### Random Initial Sequence Numbers

Why not just start counting bytes at 0? Because then every connection on the same four numbers
would reuse the same byte numbers, and anyone could guess them. Instead, every connection picks
a cryptographic pseudo-random ISN (RFC 9293 §3.4.1, originally RFC 6528). That does two jobs:

- **Old packets stay out.** A delayed duplicate from an earlier connection on the same 4-tuple
  doesn't fall inside the new connection's receive window.
- **Attackers can't guess.** An off-path attacker, one who can't see the traffic, can't predict sequence numbers to hijack a session
  or inject data into it.

<details class="deeper"><summary>Going deeper: how random, and how blind an attacker is</summary>

RFC 9293 §3.4.1 (from RFC 6528) builds the ISN from a clock that ticks every 4 microseconds plus a
keyed hash of the 4-tuple. Linux uses a SipHash of the 4-tuple with a secret chosen at boot, plus a
clock in 64-nanosecond ticks. The hash makes the number unpredictable to anyone without the secret.
The clock makes two connections on the same 4-tuple start in increasing order, which helps the
TIME-WAIT logic in the closing lab (`tcp-connections-closing`).

To inject data, a blind attacker needs a sequence number inside the receive window. With a 64 kilobyte (KB)
window, a random guess lands in the window about once in 65,536 tries (2³² / 2¹⁶). That is
feasible on a fast link. That's why RFC 5961 later made a reset (RST) or SYN need an *exact*
sequence number, as the closing lab shows. Knowing the client's ephemeral port is part of the
puzzle too, which is why ports are randomized as well.

</details>

```show
title: A stray segment from an earlier connection
text: Simulated. Step through why a random ISN keeps old data out of a new connection on the same four numbers.
tables:
  "server: what it accepts":
    columns: [connection, byte numbers it accepts]
    rows: []
simulate:
  - caption: Connection A, client port 48234 to server port 7000, sends data near sequence 1,000,000. One segment is delayed in a queue and the connection closes without it.
    send:
      - {path: [client, r1, r2], label: "seq 1,000,500 (delayed)", color: "#868e96"}
    ports: {r2:eth1: {text: 1 delayed, tone: warn}}
  - caption: Later client reuses the same four numbers for connection B. Its ISN is random, 3,767,359,610 this time, so B's bytes are numbered in a completely different place.
    send:
      - {path: [client, r1, r2, server], label: "SYN seq=3,767,359,610", color: "#1c7ed6"}
    tables: {"server: what it accepts": {set: [[B, "around 3,767,359,611"]]}}
  - caption: The delayed segment from A finally arrives. Its sequence number is nowhere near B's receive window, so server discards it instead of mixing old bytes into B's stream.
    send:
      - {path: [r2, server], label: "seq 1,000,500", color: "#868e96", drop: outside window}
    ports: {r2:eth1: null}
```

### TCP options negotiated in the handshake

The handshake is also where the two ends agree on optional features. The base TCP header is 20
bytes. Up to 40 more bytes carry **options**, each a Kind-Length-Value record. Single-byte `nop`
options pad them to a multiple of 4 bytes.

Options that change how the connection behaves are negotiated **only in `SYN` and `SYN-ACK`**. If
either side leaves an option out, it is off for the whole life of the connection:

```figure
type: header
title: Typical Linux TCP SYN options (20 bytes total)
fields:
  - {name: MSS Kind, bits: 8, value: 2, short: Kind, about: "Maximum Segment Size option (RFC 9293 §3.2)"}
  - {name: Length, bits: 8, value: 4, short: Len, about: "Total option length in bytes"}
  - {name: Maximum Segment Size, bits: 16, short: MSS, highlight: true, about: "Largest payload this side accepts"}
  - {name: SACK-Permitted Kind, bits: 8, value: 4, short: Kind, about: "Selective Acknowledgment Permitted (RFC 2018 §2)"}
  - {name: Length, bits: 8, value: 2, short: Len, about: "Total option length in bytes"}
  - {name: Timestamps Kind, bits: 8, value: 8, short: Kind, about: "TCP Timestamps option (RFC 7323 §3.2)"}
  - {name: Length, bits: 8, value: 10, short: Len, about: "Total option length in bytes"}
  - {name: TSval, bits: 32, about: "Sender's current timestamp clock value"}
  - {name: TSecr, bits: 32, value: 0, about: "Timestamp Echo Reply (0 in initial SYN)"}
  - {name: NOP, bits: 8, value: 1, about: "No-Operation padding for 4-byte alignment"}
  - {name: Window Scale Kind, bits: 8, value: 3, short: Kind, about: "Window Scale option (RFC 7323 §2.2)"}
  - {name: Length, bits: 8, value: 3, short: Len, about: "Total option length in bytes"}
  - {name: Shift Count, bits: 8, short: Shift, highlight: true, about: "Window scale multiplier 2^n (0–14)"}
```

| Option | Wire size | What it negotiates |
|---|---|---|
| **Maximum Segment Size (MSS)** (Kind 2) | 4 bytes | Largest payload per segment: local Maximum Transmission Unit (MTU) minus 20 B Internet Protocol (IP) and 20 B TCP headers (1,460 B on 1,500 B Ethernet). Each side advertises its own receive limit. |
| **Selective Acknowledgment (SACK)** (`sackOK`, Kind 4) | 2 bytes | Permission to attach SACK blocks to future ACKs. They tell the sender exactly which byte ranges arrived beyond a gap (RFC 2018 §2). |
| **Timestamps** (`TS val`, `ecr`, Kind 8) | 10 B (+ 2 `nop` = 12 B) | Every segment carries a clock value (`TSval`) and echoes the peer's clock (`TSecr`). That gives exact round-trip time (RTT) measurement and Protection Against Wrapped Sequence numbers (PAWS) (RFC 7323 §3). It costs 12 bytes of payload on every segment, cutting the effective MSS from 1,460 to 1,448 bytes. |
| **Window Scale** (`wscale`, Kind 3) | 3 bytes | A shift count `n` (0–14). Every later 16-bit window field is multiplied by 2ⁿ (RFC 7323 §2). The `SYN` and `SYN-ACK` window fields themselves are **not** scaled. |

<details class="deeper"><summary>Going deeper: MSS rules the table doesn't show</summary>

- **MSS is not negotiated, it is declared.** Each side announces the largest segment *it* will
  accept, and each direction uses its own value. If client offers 1460 and server offers 1400, client
  sends at most 1,400-byte segments and server at most 1,460.
- **Missing MSS means small.** If a SYN carries no MSS option, the other side must assume 536 bytes
  for IPv4 (576 − 40) and 1,220 for IPv6 (1,280 − 60) (RFC 9293 §3.7.1).
- **The sender takes the smaller of two numbers:** the peer's MSS and what its own path MTU allows.
  Then it subtracts the bytes of options it puts on every segment. RFC 6691 makes clear that the
  advertised MSS excludes options, which is why timestamps turn 1460 into 1448 in `ss`.
- **A floor.** If a peer announces an MSS below `net.ipv4.tcp_min_snd_mss` (48 bytes), Linux
  silently raises it to that floor. The setting arrived in June 2019 with the "SACK Panic" fixes: a
  peer announcing a tiny MSS could make the sender cut its data into very many small segments,
  wasting processor and network resources (CVE-2019-11479), and crafted SACKs could cause an integer
  overflow and a kernel panic (CVE-2019-11477). The default of 48 guarantees at least 8 bytes of
  payload per segment.
- **Routers change it.** A firewall or router may rewrite the MSS in SYNs passing through, to fit
  a tunnel. That is "MSS clamping", and `tcp-segments-latency-mss-clamping` is a lab on it.

</details>

```show
title: An option is on only if both sides offer it
text: Step through the handshake of Task 1, with timestamps switched off on client only.
simplifies: The routers are left out, and only the options of each packet are drawn.
scene:
  type: ladder
  parties: [client, server]
  from: "tcp-connections-handshake Task 1, tcpdump 4.99 and ss on client (throwaway run, Dec 19)"
simulate:
  - caption: client's SYN lists the options it supports. With tcp_timestamps=0 it leaves TS out; nop bytes pad the rest to 4-byte boundaries.
    send:
      - from: client
        to: server
        label: "open (SYN) mss 1460, SACK, wscale 7"
        pdu: {proto: TCP SYN, Ports: 49578 > 7000, Window: "64240", Options: "mss 1460,nop,nop,sackOK,nop,wscale 7"}
        tag: [Options]
    mark: {client: {text: no timestamps, tone: warn}}
  - caption: server has timestamps on, but may only answer with options the SYN offered. Its SYN-ACK carries the same three, and no TS.
    send:
      - from: server
        to: client
        label: "agree (SYN-ACK) mss 1460, SACK, wscale 7"
        pdu: {proto: TCP SYN-ACK, Ports: 7000 > 49578, Window: "64240", Options: "mss 1460,nop,nop,sackOK,nop,wscale 7"}
        tag: [Options]
    mark: {server: {text: none in reply, tone: warn}}
  - caption: The handshake completes. Timestamps stay off for the whole life of this connection, so ss shows mss:1460, 12 bytes more than the old connection's 1448.
    send: [{from: client, to: server, label: done (ACK)}]
    mark: {client: {text: "mss 1460", tone: ok}, server: {text: no timestamps, tone: info}}
```

## Three packets before any data

| Step | Who | Says |
|---|---|---|
| **SYN** (synchronize) | client | "my bytes will start at number *x*" |
| **SYN-ACK** | server | "got it (ACK of *x*+1); mine start at *y*" |
| **ACK** | client | "got it (*y*+1)" |

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C->>S: SYN seq=x + options
  S->>C: SYN-ACK seq=y ack=x+1 + options
  C->>S: ACK ack=y+1
  Note over C,S: both ESTABLISHED
```

Think of the options like two people agreeing on a language before a meeting. A feature is used
only if *both* sides offer it, and it can't be added halfway through.

```show
title: Three packets before any data
text: "Simulated. Live: open any connection to port 7000 while the card runs."
live:
  link: r1:eth2
  filter: tcp port 7000
  match: SYN
tables:
  "what each side knows":
    columns: [fact, client, server]
    rows:
      - [own ISN, x, "-"]
      - [peer's ISN, "-", "-"]
simulate:
  - caption: client picks a random starting number, x, and sends a SYN with it, plus the options it wants to use.
    send:
      - path: [client, r1, r2, server]
        label: "SYN seq=x + options"
        color: "#1c7ed6"
        pdu: {proto: TCP SYN, Ports: 48234 > 7000, Flags: SYN, Seq: x (3767359610), Window: 64240, Options: "MSS 1460, SACK, TS, WS 7"}
        tag: [Seq, Window]
    tables: {"what each side knows": {set: [[peer's ISN, "-", x]]}}
  - caption: server picks its own number, y, acknowledges x+1 and answers with its own options.
    send:
      - path: [server, r2, r1, client]
        label: "SYN-ACK seq=y ack=x+1"
        color: "#c2255c"
        pdu: {proto: TCP SYN-ACK, Ports: 7000 > 48234, Flags: SYN ACK, Seq: y (809586049), Ack: x+1 (3767359611), Window: 65160, Options: "MSS 1460, SACK, TS, WS 7"}
        new: [Flags, Ack]
        tag: [Seq, Ack]
    tables: {"what each side knows": {set: [[own ISN, x, y], [peer's ISN, y, x]]}}
  - caption: client acknowledges y+1. Both sides now know both starting numbers, and the options both offered are on.
    send:
      - path: [client, r1, r2, server]
        label: "ACK ack=y+1"
        color: "#1c7ed6"
        pdu: {proto: TCP ACK, Ports: 48234 > 7000, Flags: ACK, Seq: x+1, Ack: y+1 (809586050), Window: 502 (x 128 = 64256)}
        new: [Ack, Window]
        tag: [Ack, Window]
    ports: {client:eth1: {text: ESTABLISHED, tone: ok}, server:eth1: {text: ESTABLISHED, tone: ok}}
```

**Predict:** both hosts have a 1500-byte MTU, the largest packet their link carries. What MSS, the
most data per packet, will each side offer?

Capture a new connection. `-S` prints absolute 32-bit sequence numbers instead of relative ones, and
`-c 3` stops after the three handshake packets:

```bash on:client
timeout 8 tcpdump -nS -i eth1 -c 3 'tcp port 7000' & sleep 1
socat -T2 - TCP:192.168.2.10:7000 </dev/null; sleep 1
```

```vendors
ios-xe:
  cmd: |
    ! the router's own TCP sessions: state, MSS, window and sequence numbers
    show tcp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/command/iap-cr-book/iap-s3.html
junos:
  cmd: |
    # the Routing Engine's own sockets with mss, windows and sequence numbers
    show system connections extensive
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/reference/command-summary/show-system-connections.html
```

You can watch it in **Capture** too: pick the `r1`–`r2` link and type the filter `tcp port 7000`.

### What happened

```text
192.168.1.10.48234 > 192.168.2.10.7000: Flags [S], seq 3767359610, win 64240,
    options [mss 1460,sackOK,TS val 3030826635 ecr 0,nop,wscale 7]
192.168.2.10.7000 > 192.168.1.10.48234: Flags [S.], seq 809586049, ack 3767359611, win 65160,
    options [mss 1460,sackOK,TS val 664497402 ecr 3030826635,nop,wscale 7]
192.168.1.10.48234 > 192.168.2.10.7000: Flags [.], ack 809586050, win 502, ...
```

Reading every field in those three lines:

- `Flags [S]`, `[S.]`, `[.]`: `tcpdump` prints `S` for `SYN` and `.` for `ACK`.
- `seq` and `ack`: the two ISNs (`3767359610` and `809586049`) are unrelated random 32-bit numbers.
  Each `ack` is the peer's ISN plus 1 (`3767359611` and `809586050`).
- `win`: in the `SYN` (`64240`) and `SYN-ACK` (`65160`), the window field is in plain bytes. Once
  `wscale 7` (2⁷ = 128) is agreed, the third packet switches to scaled units: `win 502` means
  `502 × 128 = 64,256` bytes.
- `options`: both sides offered the same four options:
  - `mss 1460` (`1500 − 20 IP − 20 TCP`);
  - `sackOK`;
  - `TS`: note `ecr 0` in the `SYN`, because the client has no server timestamp to echo yet, then
    `ecr 3030826635` in the `SYN-ACK`;
  - `wscale 7`, after a 1-byte `nop` for 4-byte alignment.

```show
title: The three lines, packet by packet
text: Step through the capture above, each line beside the packet it records.
simplifies: The routers are left out, and each line is cut where tcpdump wrapped it.
scene:
  - {type: terminal, host: client, prompt: "#", from: "tcp-connections-handshake, tcpdump 4.99 on client (README output)"}
  - type: ladder
    parties: [{c: client}, {s: server}]
simulate:
  - caption: client's SYN carries its random ISN, 3767359610, a window in plain bytes, and the four options it supports. ecr is 0, as client has no server timestamp to echo yet.
    run:
      cmd: "timeout 8 tcpdump -nS -i eth1 -c 3 'tcp port 7000'"
      out: |
        192.168.1.10.48234 > 192.168.2.10.7000: Flags [S], seq 3767359610, win 64240,
            options [mss 1460,sackOK,TS val 3030826635 ecr 0,nop,wscale 7]
      hl: {"seq 3767359610": info, "ecr 0": muted}
    send:
      - from: c
        to: s
        label: "open (SYN) seq 3767359610"
        pdu: {proto: TCP SYN, Ports: 48234 > 7000, Seq: "3767359610", Window: "64240", Options: "mss 1460, sackOK, TS, wscale 7"}
        tag: [Seq, Options]
  - caption: server picks its own unrelated ISN, 809586049, and acknowledges client's plus one, because the SYN uses up a number. It offers the same four options.
    run:
      out: |
        192.168.2.10.7000 > 192.168.1.10.48234: Flags [S.], seq 809586049, ack 3767359611, win 65160,
            options [mss 1460,sackOK,TS val 664497402 ecr 3030826635,nop,wscale 7]
      hl: {"ack 3767359611": ok, "seq 809586049": info}
    send:
      - from: s
        to: c
        label: "agree (SYN-ACK) ack 3767359611"
        pdu: {proto: TCP SYN-ACK, Ports: 7000 > 48234, Seq: "809586049", Ack: "3767359611", Window: "65160", Options: "mss 1460, sackOK, TS, wscale 7"}
        new: [Ack]
        tag: [Seq, Ack]
  - caption: client acknowledges server's ISN plus one. Both offered wscale 7, so from this packet on the window is scaled. win 502 means 502 × 128 = 64,256 bytes. Both ends are now connected, ESTABLISHED in ss.
    run:
      out: "192.168.1.10.48234 > 192.168.2.10.7000: Flags [.], ack 809586050, win 502, ..."
      hl: {"ack 809586050": ok, "win 502": warn}
    send:
      - from: c
        to: s
        label: "got it (ACK) ack 809586050, win 502"
        pdu: {proto: TCP ACK, Ports: 48234 > 7000, Ack: "809586050", Window: 502 (× 128 = 64256)}
        tag: [Ack, Window]
    mark: {c: {text: connected, tone: ok}, s: {text: connected, tone: ok}}
```

```quiz
question: "In the capture, client's SYN has `seq 3767359610` and server's SYN-ACK has `ack 3767359611`. Why one more?"
choices:
  - text: "The SYN flag consumes one sequence number, so the next byte server expects is ISN + 1"
    correct: true
    why: "Counting the SYN as a byte lets it be acknowledged like data, so client knows its SYN arrived."
  - text: "server adds 1 to show the number is acknowledged rather than its own"
    why: "server's own number is its seq field, 809586049. The ack field always names the next byte expected from the peer."
  - text: "The handshake's first byte of data was 1 byte long"
    why: "A SYN here carries no data; it's the SYN itself that takes one number."
```

```quiz
question: "The third packet shows `win 502`, but the SYN said `win 64240`. Did client's receive buffer shrink?"
choices:
  - text: "Yes, to 502 bytes, because the handshake used up the rest"
    why: "The handshake uses no buffer space. The number changed units, not size."
  - text: "No: after the handshake, the window field is scaled by 2⁷, so 502 means 64,256 bytes"
    correct: true
    why: "Both sides offered wscale 7, so every window after the SYN and SYN-ACK is multiplied by 128. The SYN's own window is never scaled."
  - text: "No: 502 is in segments, not bytes"
    why: "TCP windows are always counted in bytes, scaled or not."
```

```quiz
question: "Why does a two-packet handshake (SYN, then SYN-ACK) not suffice?"
choices:
  - text: "server would never learn that client got its SYN-ACK or really asked, so an old duplicate or forged SYN could open a connection"
    correct: true
    why: "The third packet acknowledges server's ISN; until it arrives server can't be sure the client is real and wants this connection."
  - text: "Because the options need three packets to fit"
    why: "Options fit in the SYN and SYN-ACK; the final ACK carries none of the negotiation."
  - text: "Because client needs a third packet to choose its port"
    why: "client chose its source port before sending the SYN."
```

## One side says no

**Predict:** in Task 1 you switch timestamps off on `client` only. `server` still has them switched
on. Will its SYN-ACK carry them?

**Task 1.** Stop `client` offering timestamps, then open a new connection. Look at both the capture
and what the socket agreed:

```bash on:client
sysctl -w net.ipv4.tcp_timestamps=0
timeout 8 tcpdump -n -i eth1 -c 2 'tcp port 7000' & sleep 1
sleep 5 | socat - TCP:192.168.2.10:7000 & sleep 2
ss -tni dst 192.168.2.10:7000
```

### What happened

`client`'s `SYN` no longer carries `TS`, and `server`'s `SYN-ACK` leaves it out too. RFC 7323 §3.2
lets a receiver send the timestamps option only if it received one in the `SYN`. `ss -tni` now lists
two established connections to port 7000:

- the hour-long connection from the last lab shows `mss:1448` (`1,460 − 12` bytes of timestamp
  option on every data segment);
- the new connection shows `mss:1460`, reclaiming those 12 bytes for payload.

The `mss` value and the capture are the reliable signs. On these idle connections, `ss` may print
`cubic wscale:7,7 …` without naming the timestamp or SACK options at all.

```show
title: Timestamps off, 12 bytes back
text: Simulated. Compare the two connections to port 7000 after Task 1.
tables:
  "client: two connections to port 7000":
    columns: [connection, options in the SYN, mss]
    rows:
      - [old (last lab), "mss, sackOK, TS, wscale", "1448"]
simulate:
  - caption: The old chat connection was opened with timestamps, so every data segment spends 12 bytes on them and carries at most 1,448 bytes of data.
    send:
      - {path: [client, r1, r2, server], label: "1448 B + TS (12 B)", color: "#e8590c"}
  - caption: The new connection's SYN had no timestamps, so neither side uses them. Each segment carries the full 1,460 bytes.
    send:
      - {path: [client, r1, r2, server], label: "1460 B, no TS", color: "#e8590c"}
    tables: {"client: two connections to port 7000": {set: [[new (Task 1), "mss, sackOK, wscale", "1460"]]}}
```

So a middlebox that strips an option from a `SYN`, such as a badly configured firewall, silently
switches that feature off for the whole connection. Neither end logs an error.

<details class="deeper"><summary>Going deeper: timestamps on Linux, and data in the SYN</summary>

**The timestamp clock.** Linux's `TSval` ticks once per millisecond by default (a per-socket option selects microseconds). Current kernels add a random
offset derived from a keyed hash of the two addresses (`secure_tcp_ts_off()`), so `TSval` no longer
reveals how long the host has been up. A counter that starts at zero at boot does: Nmap's "uptime
guess" reads several timestamps and extrapolates back to the boot time. `net.ipv4.tcp_timestamps`
has three values: 1 (the default) is "on, with random offsets", 2 is "on, without offsets", and 0 is
"off", the setting Task 1 uses.

The receiver only echoes a `TSval`. It never interprets the other
side's clock, so the two clocks don't have to agree.

**TCP Fast Open (TFO, RFC 7413).** A handshake costs a full round trip before the first byte of
data. TFO lets a returning client put data in its SYN. On the first visit the server hands out a
cookie, a tag that authenticates the client's address, in an option (RFC 7413 §4.1.2). On later visits the client sends
the cookie and its request together in the SYN. The server can then pass the data to the application
before the handshake finishes.

The cost: data in a SYN can be replayed to the application (RFC 7413 §6.1), so the RFC advises
against sending requests that cannot tolerate that (§6.3). Linux enables the client side by default
(`net.ipv4.tcp_fastopen = 1`), though an application still has to ask for it. The server side is
off by default. Deployment has been patchy: Firefox removed its TFO support in version 87.

</details>

```quiz
question: "A firewall between client and server deletes the SACK-permitted option from every SYN. What do client and server see?"
choices:
  - text: "A refused connection and an error in the logs"
    why: "Missing options never fail the handshake. The connection opens normally."
  - text: "A normal connection that never uses SACK, so losses are repaired less precisely, with no error anywhere"
    correct: true
    why: "server only enables an option it saw in the SYN. Neither end knows the option was removed, so nothing is logged."
  - text: "server adds SACK back in its SYN-ACK, so the connection still uses it"
    why: "A receiver may only answer with options the SYN offered; it can't switch one on for both."
```

```quiz
question: "After Task 1, why does the new connection show `mss:1460` while the old one shows `mss:1448`?"
choices:
  - text: "The new connection's path has a bigger MTU"
    why: "Both cross the same 1500-byte links; only the options differ."
  - text: "Without timestamps, each segment has 12 more bytes free for data"
    correct: true
    why: "The timestamps option takes 10 bytes plus 2 bytes of padding in every segment, so switching it off returns those 12 bytes to the payload."
  - text: "client advertised a bigger MSS in the new SYN"
    why: "Both SYNs advertised MSS 1460; ss shows the payload left after options."
```

## Summary

- Before any data flows, three packets (SYN, SYN-ACK and ACK) tell each side where the other's byte numbers
  start and which optional features they will use.
- Each acknowledgment is the other side's starting number plus one, because a SYN uses up one sequence
  number.
- The third packet proves to the server that the client heard it. It also stops an old, delayed SYN from
  opening a connection nobody wants.
- Starting numbers are random, so that old packets fall outside a new connection's window and an attacker
  who can't see the traffic can't guess them.
- An option that changes how the connection behaves is on only if both the SYN and the SYN-ACK carry it. It
  cannot be added later.
- You captured a handshake and read its four options, then switched timestamps off on one side only. The
  server left them out as well, and each segment gained 12 bytes of payload.
- A device that strips an option from a SYN switches that feature off without an error at either end.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Three-way handshake | The SYN, SYN-ACK and ACK that open a connection | Why three packets, not two? |
| Initial Sequence Number (ISN) | The random 32-bit number from which a side counts its bytes | Random Initial Sequence Numbers |
| TCP option | An optional field after the 20-byte base header, used here to agree features | TCP options negotiated in the handshake |
| Maximum Segment Size (MSS) | The largest payload per segment that a side will accept; 1,460 bytes on 1,500-byte Ethernet | TCP options negotiated in the handshake |
| Selective Acknowledgment (SACK) | Permission to list exactly which byte ranges arrived beyond a gap | TCP options negotiated in the handshake |
| Timestamps | A clock value and an echo of the peer's on every segment, at a cost of 12 bytes | TCP options negotiated in the handshake |
| Window scale | A shift count that multiplies every later window field by a power of two | TCP options negotiated in the handshake |

## Verify

```console
labctl check tcp-connections-handshake
```

## Security lens

- Random ISNs are a defense. In 1985 Robert Morris showed that predictable ISNs let an attacker fake
  a whole connection from someone else's address without ever seeing the replies.
- Options give away the operating system: tools like `nmap -O` record which TCP options a response
  carries and in what order, because implementations "often come up with unique orderings"
  ([Nmap book](https://nmap.org/book/osdetect-methods.html)).
- Notice it: a capture of SYN-ACKs from your own servers shows what you're telling the world.
- Stop it: keep ISNs random (every modern kernel does); a firewall that normalizes options hides the
  fingerprint, at the cost of the features it strips.

## Further consideration

1. Timestamps cost 12 bytes in every packet. What do you lose by switching them off, and on what
   kind of link would you notice?
2. A new option can only work if both ends and every box in between let it through. How would you
   roll out a new TCP feature across the Internet?

## Reference

- [RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5): the three-way handshake
- [RFC 9293 §3.4.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.4.1): initial sequence number selection
- [RFC 9293 §3.7.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.7.1): the MSS option, and the 536 and 1,220-byte default MSS
- [RFC 7323](https://www.rfc-editor.org/rfc/rfc7323.html): window scale (§2) and timestamps (§3)
- [RFC 2018 §2](https://www.rfc-editor.org/rfc/rfc2018.html#section-2): the SACK-permitted option
- [RFC 6528](https://www.rfc-editor.org/rfc/rfc6528.html): defending against sequence number attacks, citing Morris's 1985 attack (Security lens); folded into RFC 9293 §3.4.1
- [RFC 6298 §2](https://www.rfc-editor.org/rfc/rfc6298.html#section-2): the 1-second initial retransmission timeout
- [RFC 6691](https://www.rfc-editor.org/rfc/rfc6691.html): the MSS excludes TCP and IP options
- [RFC 7413](https://www.rfc-editor.org/rfc/rfc7413.html): TCP Fast Open
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_syn_retries`, `tcp_synack_retries`, `tcp_timestamps`, `tcp_fastopen`, `tcp_min_snd_mss`, `tcp_syn_linear_timeouts` (SYN retry schedule, 131 s), `tcp_max_syn_backlog` (about 304 bytes per request socket)
- [Linux `net/ipv4/tcp_timer.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_timer.c?h=v6.8): SYN retransmissions add `tcp_syn_linear_timeouts` to `tcp_syn_retries` and back off only after the linear ones
- [Netflix advisory (oss-security, 17 June 2019)](https://seclists.org/oss-sec/2019/q2/182): SACK Panic (CVE-2019-11477) and low-MSS resource use (CVE-2019-11479), and `tcp_min_snd_mss`
- [Linux `net/core/secure_seq.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/core/secure_seq.c?h=v6.8): `secure_tcp_seq()` and the per-address-pair timestamp offset `secure_tcp_ts_off()`
- [Nmap Network Scanning: OS detection usage](https://nmap.org/book/osdetect-usage.html): the uptime guess from TCP timestamps
- [Nmap Network Scanning: OS detection methods](https://nmap.org/book/osdetect-methods.html): the TCP options test (order and values)
- [RFC 6298 §2](https://www.rfc-editor.org/rfc/rfc6298.html#section-2): 1-second initial RTO; the first measurement replaces it (§2.2)
- [RFC 7413 §4.1.2, §6.1, §6.3](https://www.rfc-editor.org/rfc/rfc7413.html#section-6.1): the Fast Open cookie, replay of data in a SYN, and which requests browsers should not send in a SYN
- [Mozilla bug 1689604](https://bugzilla.mozilla.org/show_bug.cgi?id=1689604): "Remove TCP FastOpen", fixed in Firefox 87
- V. Cerf, Y. Dalal and C. Sunshine, ["Specification of Internet Transmission Control Program" (RFC 675)](https://www.rfc-editor.org/rfc/rfc675.html), December 1974 (Introduction): credits R. Tomlinson with the three-way handshake and initial sequence number selection
