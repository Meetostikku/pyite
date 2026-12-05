# TCP basics

Almost everything you do online rides on the Transmission Control Protocol (TCP): web pages, email,
file copies, software updates, and the Border Gateway Protocol (BGP) sessions between routers. This
module takes TCP apart in six lab series and a troubleshooting lab. This lesson comes first: the
core mechanisms the labs then show you live, with no commands.

## What TCP promises

An application hands TCP a stream of bytes, as long as it likes, and TCP promises that the other end
reads **exactly those bytes, in the same order, once each**. If it can't, the application gets an
error, not corrupted or silently missing data.

Notice the word **stream**. TCP has no concept of "messages" or "records". If an application writes
100 bytes and then 200 bytes, TCP may send all 300 bytes in one segment, or split them into two
segments of 150 bytes each. The receiving application just reads a continuous flow of bytes, so any
protocol that needs message boundaries (such as Hypertext Transfer Protocol (HTTP) headers or
database queries) must mark them itself.

That reliable stream is remarkable because the network underneath promises nothing of the kind. The
Internet Protocol (IP) moves one packet at a time, best effort, and any packet may be:

- **lost**: a queue in a router was full, or a link had a burst of noise;
- **reordered**: two packets took different paths, or one waited longer in a queue;
- **duplicated**: a link layer resent a frame whose acknowledgement went missing;
- **delayed**: by anything from a fraction of a millisecond to several seconds.

Think of posting a book to a friend one page per envelope. Some envelopes go missing, some arrive in
the wrong order, and now and then one arrives twice. TCP is the system you and your friend agree on
so that your friend ends up with the whole book, in order, and you know when they have it.

```mermaid
flowchart TD
  A["application writes:<br/>a stream of bytes"] --> T1["TCP on the sender:<br/>cuts it into numbered segments"]
  T1 --> N["IP network:<br/>may lose, reorder, duplicate, delay"]
  N --> T2["TCP on the receiver:<br/>puts them back in order, asks for gaps"]
  T2 --> B["application reads:<br/>the same bytes, in order"]
```

## Ports: which conversation is this?

One computer runs many conversations at once: a browser with ten tabs, a mail client, a file copy
in the background. IP delivers a packet to a computer; TCP must deliver it to the right program and
the right conversation inside that program.

It does that with **ports**, 16-bit numbers from 0 to 65535. A server program **listens** on a
well-known port: web servers on 80 and 443, Secure Shell (SSH) on 22, BGP on 179. A client picks a
free **ephemeral port** of its own for each new connection, usually a high number such as 51734 (Linux
defaults to 32768–60999).

So a TCP connection is uniquely named by **four numbers**, the **4-tuple**: the client's IP address
and port, and the server's IP address and port. Two browser tabs talking to the same web server
differ only in the client's port, and that is enough to keep them apart. It is like a block of
flats: the street address gets the letter to the building, and the flat number gets it to the right
door.

| | Address | Port |
|---|---|---|
| client side | 192.168.1.10 | 51734 (picked for this connection) |
| server side | 192.168.2.10 | 443 (the web server listens here) |

Each connection has its own **socket** in the operating system kernel: a block of state holding its
sequence numbers, buffers, timers and congestion state. The server's listening socket stays open to
accept new callers; each accepted connection gets its own dedicated socket identified by all four
numbers.

## Sequence numbers: counting bytes

TCP numbers every **byte** it sends, not every packet. Each segment carries the number of its first
byte, its **sequence number**. If a segment starting at byte 1,000 carries 500 bytes of data, it
covers bytes 1,000 through 1,499, and the next segment starts at 1,500.

Counting bytes rather than packets has two huge advantages. First, the receiver can reassemble out-of-order
segments into the exact byte stream and discard duplicates immediately because those byte numbers
are already in its buffer. Second, if a sender has to retransmit, it can even re-slice the bytes
into different segment sizes (for example, if the path's packet size limit shrank) without confusing
the receiver.

Each connection starts its count at a random 32-bit number, the **Initial Sequence Number (ISN)**,
agreed in the opening handshake. Starting at a random number prevents old stray segments from a
previous connection on the same 4-tuple from being accepted as valid data, and makes it hard for an
off-path attacker to guess sequence numbers and inject forged packets.

Two special control flags also consume one sequence number each, even though they carry no
application bytes: **SYN** (synchronise, to open) and **FIN** (finish, to close). Consuming a
sequence number ensures that SYN and FIN are acknowledged reliably, just like data bytes.

## Acknowledgements: "I have everything up to here"

The receiver tells the sender how far it has got with an **acknowledgement (ACK)**: the sequence
number of the **next** byte it expects. Saying "ACK 1,500" means "I have every byte up to 1,499 in
order; send me 1,500 next."

Because TCP is **full-duplex**, both directions run independently at the same time. The client has
its own sequence number space for bytes going to the server, and the server has a separate sequence
number space for bytes coming back. A single segment going from server to client can carry server
data *and* an ACK for the client's bytes at the same time (**piggybacking**).

Suppose the client's ISN is 1,000 and the server's ISN is 5,000:

| Segment | Direction | Seq | Len | Ack | Meaning |
|---|---|---|---|---|---|
| 1 | client → server | 1000 | 0 | — | SYN (consumes 1000) |
| 2 | server → client | 5000 | 0 | 1001 | SYN-ACK (consumes 5000, expects 1001) |
| 3 | client → server | 1001 | 0 | 5001 | ACK (expects 5001; handshake complete) |
| 4 | client → server | 1001 | 500 | 5001 | 500 bytes of request (1001–1500) |
| 5 | server → client | 5001 | 1200 | 1501 | 1,200 bytes of reply, plus ACK for request |
| 6 | client → server | 1501 | 0 | 6201 | ACK for the 1,200-byte reply |

Notice that ACKs are **cumulative**: one ACK covers every byte before it. If segment 4 had been
followed immediately by another 500-byte segment (1501–2000), a single ACK 2001 acknowledges both.
A lost ACK therefore does no harm as long as a later ACK arrives.

When a segment is lost, the receiver keeps getting later segments but cannot advance its cumulative
ACK past the gap. Each out-of-order segment triggers a repeat of the same ACK number, a **duplicate
ACK**. Modern TCP also attaches **Selective Acknowledgement (SACK)** blocks to those ACKs, listing
the exact byte ranges it *did* receive beyond the gap, so the sender can resend only the missing
holes instead of guessing.

## Resending: the timer and the quicker clue

The sender keeps a copy of every byte it has sent until an ACK covers it. It resends missing data
in two ways:

- **A timer runs out.** TCP continuously measures the path's **round-trip time (RTT)** and computes
  a **retransmission timeout (RTO)** slightly above it, padded for jitter. If no ACK arrives before
  the RTO expires, TCP assumes the oldest unacknowledged segment was lost and resends it. Each
  consecutive timeout **doubles** the RTO (exponential backoff), so a sender doesn't hammer a dead
  or overloaded link.
- **Duplicate ACKs arrive.** Three duplicate ACKs in a row are a strong clue that one segment was
  dropped while later segments got through. Rather than waiting hundreds of milliseconds for the RTO,
  the sender resends the missing segment immediately: **fast retransmit**.

Your friend with the book says "I've got up to page 41" each time a page arrives. Pages 43, 44 and
45 turn up, and each time they still say "up to page 41". You don't wait a week to guess that page
42 went missing. Modern stacks also add **Recent Acknowledgement with Tail Loss Probe (RACK-TLP)**,
which detects loss by elapsed time rather than only by counting three duplicates, and sends a quick
probe when the very last segment of a burst goes missing.

## The receive window: don't overfill my inbox

Arriving bytes sit in the receiver's socket buffer until the application reads them. If the
application is busy or writing to a slow disk, that buffer fills up. Every ACK therefore carries a
**receive window (rwnd)**: the exact number of free bytes the receiver can still accept.

The sender may never have more unacknowledged bytes in flight than the receive window allows. When
the buffer fills completely, the receiver advertises a **zero window** (`win 0`), and the sender
stops transmitting data, though the connection stays open. The sender periodically sends a tiny
**window probe** (driven by its **persist timer**) to ask whether room has opened up, so a lost
window update can never deadlock the connection.

This is **flow control**: it protects the *receiver*. Because the window field in the base TCP
header is only 16 bits wide, on its own it can express at most 65,535 bytes (just under 64 kilobytes
(KB)). On fast, long-distance paths, 64 KB is far too small to keep the pipe full, so an option
agreed in the handshake — **window scaling** — multiplies the 16-bit field by a power of two (up to
2¹⁴ = 16,384, allowing windows up to 1 gigabyte (GB)).

## The congestion window: don't overfill the road

The receive window protects the receiver, not the routers in between. A router's queue can overflow
even when the receiver has megabytes of free buffer. So the sender maintains a second limit of its
own, the **congestion window (cwnd)**, and caps its bytes in flight at the **smaller** of `rwnd`
and `cwnd`.

Nobody tells the sender how fast the network is. It learns by probing: it starts with a small
initial window (**slow start**), grows `cwnd` as ACKs return, and cuts `cwnd` when packets are lost
or marked as congested. The rules for growing and cutting `cwnd` are the **congestion control**
algorithm (such as Reno, CUBIC or Bottleneck Bandwidth and Round-trip propagation time (BBR)). That
has its own reading lesson and lab series later in this module.

```mermaid
flowchart TD
  R["receive window (rwnd):<br/>room at the receiver"] --> M{"send at most<br/>min(rwnd, cwnd)"}
  C["congestion window (cwnd):<br/>what the network can carry"] --> M
  M --> S["bytes in flight"]
```

## The life of a connection and its state machine

Every TCP connection moves through three phases:

1. **Opening (the three-way handshake).** The client sends a `SYN` with its ISN and the options it
   offers. The server answers with a `SYN-ACK` carrying its own ISN, acknowledging the client's SYN,
   and confirming the options both sides support. The client sends the final `ACK`. Only now can
   application data flow.
2. **Data transfer.** Both directions send segments, update windows, and acknowledge bytes
   independently.
3. **Closing.** Each direction closes independently with a `FIN` and an `ACK` (a four-way close,
   though the server often combines its `ACK` and `FIN` into one segment). The side that sends the
   first `FIN` enters **TIME-WAIT** for a short period (60 seconds on Linux; 4 minutes in the RFC)
   so it can re-ACK a retransmitted `FIN` and prevent stray packets from entering a future
   connection on the same 4-tuple. A **reset (RST)** aborts a connection immediately without a
   handshake, saying "I have no such connection, stop."

Under the hood, TCP tracks these phases with an 11-state finite state machine (defined in Request for
Comments (RFC) 9293 §3.3.2): `CLOSED`, `LISTEN`, `SYN-SENT`, `SYN-RECEIVED`, `ESTABLISHED`,
`FIN-WAIT-1`, `FIN-WAIT-2`, `CLOSE-WAIT`, `CLOSING`, `LAST-ACK`, and `TIME-WAIT`. You will see these
exact state names in Linux's socket table:

```mermaid
stateDiagram-v2
  [*] --> CLOSED
  CLOSED --> LISTEN: passive open
  CLOSED --> SYN_SENT: send SYN
  LISTEN --> SYN_RCVD: recv SYN / send SYN-ACK
  SYN_SENT --> ESTABLISHED: recv SYN-ACK / send ACK
  SYN_RCVD --> ESTABLISHED: recv ACK
  ESTABLISHED --> FIN_WAIT_1: send FIN (active close)
  FIN_WAIT_1 --> FIN_WAIT_2: recv ACK
  FIN_WAIT_2 --> TIME_WAIT: recv FIN / send ACK
  FIN_WAIT_1 --> CLOSING: recv FIN / send ACK
  CLOSING --> TIME_WAIT: recv ACK
  TIME_WAIT --> CLOSED: timeout (2 MSL)
  ESTABLISHED --> CLOSE_WAIT: recv FIN / send ACK
  CLOSE_WAIT --> LAST_ACK: send FIN
  LAST_ACK --> CLOSED: recv ACK
```

Notice the symmetry on close: the side that closes first (**active close**) walks through
`FIN-WAIT-1 → FIN-WAIT-2 → TIME-WAIT`, while the side that receives the first FIN (**passive
close**) walks through `CLOSE-WAIT → LAST-ACK → CLOSED`. If both sides send `FIN` at the exact same
instant, both pass through `CLOSING` into `TIME-WAIT`.

## The header, field by field

Every TCP segment begins with a mandatory 20-byte header, followed by 0 to 40 bytes of optional
fields (always padded to a 4-byte boundary). You will read these fields directly in packet captures
throughout the module.

```figure
type: header
title: TCP header (RFC 9293 §3.1)
fields:
  - {name: Source Port, bits: 16, about: "Sending application's socket port (0–65535)"}
  - {name: Destination Port, bits: 16, about: "Receiving service or client socket port (0–65535)"}
  - {name: Sequence Number, bits: 32, about: "Byte number of the first payload byte (or ISN on SYN)"}
  - {name: Acknowledgement Number, bits: 32, about: "Next sequence number expected from the peer"}
  - {name: Data Offset, bits: 4, short: Off, about: "Header length in 32-bit words (5 = 20 bytes, 15 = 60 bytes)"}
  - {name: Reserved, bits: 4, short: Res, value: 0, about: "Must be zero for future use"}
  - {name: CWR, bits: 1, about: "Congestion Window Reduced"}
  - {name: ECE, bits: 1, about: "ECN-Echo: signals congestion back to sender"}
  - {name: URG, bits: 1, about: "Urgent pointer field is valid"}
  - {name: ACK, bits: 1, about: "Acknowledgement number field is valid"}
  - {name: PSH, bits: 1, about: "Push buffered data to application immediately"}
  - {name: RST, bits: 1, about: "Reset: abort the connection immediately"}
  - {name: SYN, bits: 1, about: "Synchronise sequence numbers"}
  - {name: FIN, bits: 1, about: "Finish: no more data from sender"}
  - {name: Window, bits: 16, about: "Receive window available (scaled if negotiated)"}
  - {name: Checksum, bits: 16, about: "Covers TCP header, payload and IP pseudo-header"}
  - {name: Urgent Pointer, bits: 16, about: "Offset to urgent data when URG is set"}
  - {name: Options + Padding, bytes: "0-40", about: "Negotiated options (MSS, SACK, Timestamps, Window Scale), padded to 4 bytes"}
```

| Field | Size | What it does |
|---|---|---|
| Source port | 16 bits | identifies the sending application's socket (0–65535) |
| Destination port | 16 bits | identifies the receiving service or client socket (0–65535) |
| Sequence number | 32 bits | byte number of the first payload byte (or the ISN when `SYN` is set) |
| Acknowledgement number | 32 bits | next sequence number expected from the peer (valid when `ACK` is set) |
| Data offset | 4 bits | header length in 32-bit (4-byte) words: 5 means 20 bytes (no options), 15 means 60 bytes (maximum) |
| Reserved | 4 bits | set to zero for future use |
| Flags | 8 bits | Congestion Window Reduced (`CWR`) and ECN-Echo (`ECE`) for congestion signalling; `URG` (urgent pointer valid); `ACK` (ack field valid); `PSH` (deliver buffered bytes to application now); `RST` (abort); `SYN` (synchronise); `FIN` (no more data) |
| Window | 16 bits | receive window in bytes (or in scaled units once window scaling is negotiated) |
| Checksum | 16 bits | covers the TCP header, payload, and a pseudo-header of IP addresses and length to catch corruption |
| Urgent pointer | 16 bits | offset to urgent data when `URG` is set; rarely used in modern applications |
| Options | 0–40 bytes | negotiated capabilities and per-segment metadata (MSS, SACK, window scale, timestamps) |

Options use a simple Type-Length-Value layout (except single-byte `End of Options` = 0 and `No-Operation`
= 1, which pads options to 4-byte boundaries). The four options you will see in almost every modern
handshake are:

- **Maximum Segment Size (MSS)** (Kind 2, 4 bytes): the largest payload one segment may carry. Each
  side derives it from its own link's Maximum Transmission Unit (MTU) minus the IP and TCP headers:
  on a 1,500-byte Ethernet with IPv4 (20-byte IP + 20-byte TCP), `MSS = 1,460` bytes; with IPv6
  (40-byte IP + 20-byte TCP), `MSS = 1,440` bytes.
- **Window Scale** (Kind 3, 3 bytes): a shift count `n` (0–14) multiplying all future window values
  by 2ⁿ.
- **SACK-Permitted** (Kind 4, 2 bytes): offers Selective Acknowledgement; once agreed, SACK blocks
  themselves travel in Kind 5 options on data ACKs.
- **Timestamps** (Kind 8, 10 bytes, padded with two `nop` bytes to 12 bytes): carries a sender timestamp
  (`TSval`) and an echoed peer timestamp (`TSecr`) on every segment, giving accurate RTT samples even
  on retransmissions and protecting against wrapped 32-bit sequence numbers on high-speed links.
  Because timestamps occupy 12 bytes of every segment, they reduce the usable payload from 1,460 to
  1,448 bytes.

## What goes wrong and how you'd see it

Almost every TCP failure leaves a clear signature in two places: the operating system's socket
statistics and a packet capture.

- **Blocked or unlistening port:** a `SYN` draws an immediate `RST` (nothing listening) or repeated
  retransmitted `SYN`s with no answer (a firewall silently dropping packets).
- **Packet loss:** the sender sees duplicate ACKs and SACK blocks, followed by fast retransmissions;
  if the link goes completely dark, the sender stalls and retries on a doubling RTO timer.
- **Slow receiver or tiny buffer:** the receiver advertises a shrinking or zero window (`win 0`),
  the sender pauses and sends periodic window probes, and socket statistics report the sender as
  receive-window limited.
- **Middlebox interference:** a firewall or proxy strips options such as window scaling from the
  `SYN`, silently capping throughput on long paths without raising any error.

## Check your understanding

1. Two people at the same office open the same web page at the same moment. Which of the four
   numbers differ between their connections?

   <details class="deeper"><summary>Answer</summary>

   The client IP address, since they're on different PCs, and almost certainly the client port too.
   The server's address and port are the same for both. Even two tabs on one PC differ in the
   client port, which is enough to keep the 4-tuples unique.

   </details>

2. A receiver gets segments starting at bytes 1, 1,001 and 3,001, each 1,000 bytes long. What
   number does its ACK carry, and what does it keep?

   <details class="deeper"><summary>Answer</summary>

   ACK 2,001: it has every byte before 2,001 and is missing 2,001 to 3,000. It keeps the segment
   starting at 3,001 in its receive buffer and, with SACK, reports that it holds bytes 3,001–4,001.

   </details>

3. A sender has a congestion window of 100 KB and the receiver offers a window of 20 KB. How much
   may be unacknowledged, and which side is the limit?

   <details class="deeper"><summary>Answer</summary>

   20 KB: the smaller of the two. The receiver is the limit, so a faster network wouldn't help.

   </details>

4. A connection's only traffic is one ACK every few seconds, and one of them is lost. Does anything
   need resending?

   <details class="deeper"><summary>Answer</summary>

   No. ACKs are cumulative, so the next ACK covers everything the lost one did. Lost data is
   resent; lost ACKs are simply overtaken.

   </details>

5. A client sends a `FIN` first, the server ACKs it, and then the server sends its own `FIN`. Which
   side enters `TIME-WAIT`, and why does `TIME-WAIT` exist?

   <details class="deeper"><summary>Answer</summary>

   The client enters `TIME-WAIT` because it performed the active close (sent the first `FIN`). It
   waits so that if its final `ACK` is lost and the server resends `FIN`, the client can still
   re-ACK it, and so old duplicate packets from this connection expire before the 4-tuple is reused.

   </details>

## Where you'll see this

- `tcp-connections-sockets`: ports, a listening socket and the four numbers in `ss`.
- `tcp-connections-handshake`: the SYN, SYN-ACK and ACK, and the options they agree.
- `tcp-connections-closing`: FIN, TIME-WAIT, the close states and RST.
- `tcp-connections-syn-cookies`: half-open connections (`SYN-RECV`) and SYN floods.
- `tcp-reliability-timeout`: the round-trip time, the RTO and resending on a timer.
- `tcp-reliability-fast-retransmit`: duplicate ACKs and the quick resend.
- `tcp-reliability-sack-rack`: SACK blocks and RACK-TLP.
- `tcp-flow-control-receive-window`: a full buffer, zero windows and window scaling.
- `tcp-congestion-control-slow-start`: the congestion window at work.
