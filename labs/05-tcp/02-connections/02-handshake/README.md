# The handshake and what it agrees

## Scenario

The chat connection from the last lab is open. Before it carried a single byte, `client` and
`server` exchanged three packets to set it up. In this lab you capture those three packets and read
what the two ends agreed.

## Concepts for this lab

In `tcp-connections-sockets` you saw that each Transmission Control Protocol (TCP) conversation gets
its own socket identified by a 4-tuple (for the full overview, see `tcp-primer`). Before any
application byte can cross that socket, both endpoints must synchronise their byte counters and
negotiate capabilities using the **three-way handshake** (Request for Comments (RFC) 9293 §3.5).

### Why three packets, not two?

A two-packet handshake ("hello" / "hello back") proves the client can reach the server, but does not
prove to the server that the client received the server's reply — or that the client's address wasn't
forged. The third packet (`ACK`) closes the loop:

1. **Client sends `SYN` (`seq = x`):** moves from `CLOSED` to `SYN-SENT`, announcing its random
   32-bit **Initial Sequence Number (ISN)** `x` and the TCP options it supports.
2. **Server sends `SYN-ACK` (`seq = y, ack = x + 1`):** moves from `LISTEN` to `SYN-RECEIVED`,
   confirming it heard `x` (the `SYN` flag consumes 1 sequence number, hence `x + 1`), announcing its
   own random ISN `y`, and echoing only the options *both* sides support.
3. **Client sends `ACK` (`seq = x + 1, ack = y + 1`):** moves to `ESTABLISHED`; when the server
   receives this `ACK`, it also moves to `ESTABLISHED`.

### Random Initial Sequence Numbers

Every connection picks a cryptographic pseudo-random ISN (RFC 9293 §3.4.1, originally RFC 6528)
rather than starting at 0. That serves two purposes: it prevents delayed duplicate packets from a
previous connection on the same 4-tuple from falling inside the new connection's receive window, and
it stops off-path attackers from guessing sequence numbers to hijack or inject data into a session.

### TCP options negotiated in the handshake

The base TCP header is 20 bytes; up to 40 additional bytes carry **options** encoded as
Kind-Length-Value records (padded to 4-byte multiples with single-byte `nop` options). Options that
change connection behaviour are negotiated **only in `SYN` and `SYN-ACK`** — if either side omits an
option, it is disabled for the entire lifetime of the connection:

```figure
type: header
title: Typical Linux TCP SYN options (20 bytes total)
fields:
  - {name: MSS Kind, bits: 8, value: 2, short: Kind, about: "Maximum Segment Size option (RFC 9293 §3.2)"}
  - {name: Length, bits: 8, value: 4, short: Len, about: "Total option length in bytes"}
  - {name: Maximum Segment Size, bits: 16, short: MSS, highlight: true, about: "Largest payload this side accepts"}
  - {name: SACK-Permitted Kind, bits: 8, value: 4, short: Kind, about: "Selective Acknowledgement Permitted (RFC 2018 §2)"}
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
| **Selective Acknowledgement (SACK)** (`sackOK`, Kind 4) | 2 bytes | Permission to attach Selective Acknowledgement (SACK) blocks to future ACKs so the sender knows exact byte ranges received beyond a gap (RFC 2018 §2). |
| **Timestamps** (`TS val`, `ecr`, Kind 8) | 10 B (+ 2 `nop` = 12 B) | Carries a millisecond clock (`TSval`) and echoes the peer's clock (`TSecr`) on every segment for exact round-trip time (RTT) measurement and Protection Against Wrapped Sequence numbers (PAWS) (RFC 7323 §3). Costs 12 bytes of payload on every segment, reducing effective MSS from 1,460 to 1,448 bytes. |
| **Window Scale** (`wscale`, Kind 3) | 3 bytes | Shift count `n` (0–14) multiplying all future 16-bit window fields by 2ⁿ (RFC 7323 §2). The `SYN` and `SYN-ACK` window fields themselves are **not** scaled. |

## Before you start

- `tcp-connections-sockets`: sockets and the 4-tuple.

## Three packets before any data

| Step | Who | Says |
|---|---|---|
| **SYN** (synchronise) | client | "my bytes will start at number *x*" |
| **SYN-ACK** | server | "got it (ACK, acknowledgement, of *x*+1); mine start at *y*" |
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

Think of the options like two people agreeing on a language before a meeting: a feature is used only
if *both* sides offer it, and it cannot be added halfway through.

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
      - {path: [client, r1, r2, server], label: "SYN seq=x + options", color: "#1c7ed6"}
    tables: {"what each side knows": {set: [[peer's ISN, "-", x]]}}
  - caption: server picks its own number, y, acknowledges x+1 and answers with its own options.
    send:
      - {path: [server, r2, r1, client], label: "SYN-ACK seq=y ack=x+1", color: "#c2255c"}
    tables: {"what each side knows": {set: [[own ISN, x, y], [peer's ISN, y, x]]}}
  - caption: client acknowledges y+1. Both sides now know both starting numbers, and the options both offered are on.
    send:
      - {path: [client, r1, r2, server], label: "ACK ack=y+1", color: "#1c7ed6"}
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
- `seq` and `ack`: the two ISNs (`3767359610` and `809586049`) are unrelated random 32-bit numbers,
  and each `ack` is the peer's ISN plus 1 (`3767359611` and `809586050`).
- `win`: in the `SYN` (`64240`) and `SYN-ACK` (`65160`) the window field is unscaled bytes. Once
  `wscale 7` (2⁷ = 128) is agreed, the third packet switches to scaled units: `win 502` means
  `502 × 128 = 64,256` bytes.
- `options`: both sides offered `mss 1460` (`1500 − 20 IP − 20 TCP`), `sackOK`, `TS` (note `ecr 0`
  in the `SYN` because the client has no server timestamp to echo yet, then `ecr 3030826635` in the
  `SYN-ACK`), a 1-byte `nop` for 4-byte alignment, and `wscale 7`.

## One side says no

**Task 1.** Stop `client` offering timestamps, then open a new connection and look at both the
capture and what the socket agreed:

```bash on:client
sysctl -w net.ipv4.tcp_timestamps=0
timeout 8 tcpdump -n -i eth1 -c 2 'tcp port 7000' & sleep 1
sleep 5 | socat - TCP:192.168.2.10:7000 & sleep 2
ss -tni dst 192.168.2.10:7000
```

**Predict:** `server` still has timestamps switched on. Will its SYN-ACK carry them?

### What happened

`client`'s `SYN` no longer carries `TS`, and `server`'s `SYN-ACK` omits it too: per RFC 7323 §3.2,
a receiver may send the timestamps option only if it received one in the `SYN`. `ss -tni` now lists
two established connections to port 7000:

- the hour-long connection from the last lab shows `ts` in its feature list and `mss:1448`
  (`1,460 − 12` bytes of timestamp option on every data segment);
- the new connection omits `ts` and shows `mss:1460`, reclaiming those 12 bytes for payload.

This is why a middlebox that strips an option from a `SYN` — a badly configured firewall, for
example — silently disables that feature for the entire connection. Neither endpoint logs an error.

## Verify

```console
labctl check tcp-connections-handshake
```

## Security lens

- Random ISNs are a defence. In 1985 Robert Morris showed that predictable ISNs let an attacker fake
  a whole connection from someone else's address without ever seeing the replies.
- Options give away the operating system: tools like `nmap -O` guess it from which options a SYN-ACK
  offers and in what order.
- Notice it: a capture of SYN-ACKs from your own servers shows what you're telling the world.
- Stop it: keep ISNs random (every modern kernel does); a firewall that normalises options hides the
  fingerprint, at the cost of the features it strips.

## Further consideration

1. Timestamps cost 12 bytes in every packet. What do you lose by switching them off, and on what
   kind of link would you notice?
2. A new option can only work if both ends and every box in between let it through. How would you
   roll out a new TCP feature across the Internet?

## Reference

- [RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293#section-3.5): the three-way handshake
- [RFC 9293 §3.4.1](https://www.rfc-editor.org/rfc/rfc9293#section-3.4.1): initial sequence number selection
- [RFC 9293 §3.7.1](https://www.rfc-editor.org/rfc/rfc9293#section-3.7.1): the MSS option
- [RFC 7323](https://www.rfc-editor.org/rfc/rfc7323): window scale (§2) and timestamps (§3)
- [RFC 2018 §2](https://www.rfc-editor.org/rfc/rfc2018#section-2): the SACK-permitted option
- [RFC 6528](https://www.rfc-editor.org/rfc/rfc6528): defending against sequence number attacks, citing Morris's 1985 attack (Security lens); folded into RFC 9293 §3.4.1
