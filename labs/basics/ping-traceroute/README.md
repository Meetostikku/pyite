# Ping, traceroute and ICMP

## Introduction

**The problem.** Internet Protocol version 4 (IPv4) is best-effort and silent. If a router has no route for a
packet, or the packet's time to live (TTL) runs out, the router simply drops it. Nobody is told. The **Internet
Control Message Protocol (ICMP)** fills that gap: routers and hosts use it to report delivery
problems, reachability and timing back to the sender. Its rules are in Request for Comments (RFC)
792, one of the Internet's standards documents.

**Where it came from.** Jon Postel of the Information Sciences Institute wrote RFC 792 in September 1981 ([RFC
792](https://www.rfc-editor.org/rfc/rfc792.html)). The original ping was written by Mike Muuss while he was at the US Army Ballistics Research
Laboratory, and it first appeared in 4.3BSD, a version of the Berkeley Software Distribution (BSD)
([FreeBSD ping(8)](https://man.freebsd.org/cgi/man.cgi?query=ping&sektion=8)). Van Jacobson implemented traceroute from a suggestion by Steve Deering ([FreeBSD
traceroute(8)](https://man.freebsd.org/cgi/man.cgi?query=traceroute&sektion=8)).

**Where this lab fits.** The module's first lesson, `basics-primer`, introduced ICMP as the
network's own messages. This lab puts ping and traceroute to work on a path of three routers. It
follows `basics-ethernet-arp`, and the reading `basics-reading-dhcp-dns` comes next.

## Before you start

<!-- only: srl -->
- `basics-packets`: layers, the time to live (TTL) and what a router changes in a packet.
- `basics-ipv4-addressing`: subnets, gateways and Address Resolution Protocol (ARP).
<!-- /only -->
<!-- only: frr -->
- `basics-packets-frr`: layers, the time to live (TTL) and what a router changes in a packet.
- `basics-ipv4-addressing-frr`: subnets, gateways and Address Resolution Protocol (ARP).
<!-- /only -->

Two tasks ask you to write an answer into a file under `/root/answers/` on `client`; the checks
read it. Every host also has an `eth0` on the `172.20.20.x` management network. Ignore it.

## Scenario

<!-- only: srl -->
`client` can't reach `server`. Between them are three routers: `r1` (SR Linux, the client's
gateway), `r2` and `r3` (both FRR). Traffic to the server is meant to go the long way, through
<!-- /only -->
<!-- only: frr -->
`client` can't reach `server`. Between them are three routers: `r1` (the client's gateway),
`r2` and `r3`, all running FRR. Traffic to the server is meant to go the long way, through
<!-- /only -->
`r2`. There's also a direct cable from `r3` back to `r1`, meant for traffic coming back.

Ping and traceroute are the first two tools anyone reaches for when "it doesn't work". You'll learn
what they really send, how to read every line they print, and how to tell "the packet didn't get
there" from "the answer couldn't get back". Then you'll fix the network and decode the error
messages it sends you.

| Node | Role | Addresses |
|---|---|---|
| `client` | a PC | `192.168.1.10/24`, gateway `192.168.1.1` |
<!-- only: srl -->
| `r1` | gateway router (SR Linux) | e1-1 `192.168.1.1/24` → client; e1-2 `10.0.1.0/31` → r2; e1-3 `10.0.3.0/31` → r3 |
<!-- /only -->
<!-- only: frr -->
| `r1` | gateway router (FRR) | eth1 `192.168.1.1/24` → client; eth2 `10.0.1.0/31` → r2; eth3 `10.0.3.0/31` → r3 |
<!-- /only -->
| `r2` | router (FRR) | eth1 `10.0.1.1/31` → r1; eth2 `10.0.2.0/31` → r3 |
| `r3` | router (FRR) | eth1 `10.0.2.1/31` → r2; eth2 `192.168.2.1/24` → server; eth3 `10.0.3.1/31` → r1 |
| `server` | a server | `192.168.2.10/24`, gateway `192.168.2.1` |

`r1` sends everything it doesn't know to `r2` (a default route). `r2` knows both local area
networks (LANs). `r3`'s own setup is part of the puzzle.

## Concepts for this lab

The introduction to RFC 792 draws the limits of the design. ICMP is an integral part of IP, and every IP
implementation must include it. Its messages give feedback about problems, but they are not meant to
make IP reliable: some packets are still lost without any report ([RFC
792](https://www.rfc-editor.org/rfc/rfc792.html)).

And to avoid "the infinite regress of messages about
messages", no ICMP error is sent about an ICMP error. RFC 792 put that rule more broadly, and the
host requirements of 1989 narrowed it to errors about errors ([RFC 1122
§3.2.2](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.2.2)).

Ping and traceroute are both built on ICMP, and traceroute also on the TTL field. Here is a short
tour; the Parts then show each piece on the wire. For the wider header and encapsulation picture,
see `basics-reading-headers-encapsulation`.

### ICMP: small messages about delivery

ICMP rides directly inside IPv4, with protocol number `1` in the IPv4 header. There's no Transmission Control
Protocol (TCP) or User Datagram Protocol (UDP) header in between. Every ICMP message starts with
the same 4 bytes: a type, a code and a checksum. The next 4 bytes depend on the type.

```figure
type: header
title: ICMP message
note: "Layout from RFC 792."
fields:
  - {name: Type, bits: 8, highlight: true, about: "Kind of message: 8 Echo Request, 0 Echo Reply, 3 Unreachable, 11 Time Exceeded"}
  - {name: Code, bits: 8, highlight: true, about: "Reason within the type"}
  - {name: Checksum, bits: 16, about: "Covers the whole ICMP message"}
  - {name: Rest of Header, bits: 32, about: "Echo: Identifier and Sequence Number. Errors: unused, or next-hop MTU"}
  - {name: Data, bytes: var, about: "Echo: the ping payload. Errors: the original IPv4 header and first 8 bytes"}
```

The **type** says what kind of message it is. This lab meets four:

| Type | Message | Used for |
|---|---|---|
| `8` | Echo Request | ping's question: "are you there?" |
| `0` | Echo Reply | the answer to it |
| `11` | Time Exceeded | "the TTL ran out here" (traceroute) |
| `3` | Destination Unreachable | "I couldn't deliver this"; the code says why |

The **code** gives the reason within a type. Under type `3`, for example: `0` net, `1` host, `3`
port, `4` fragmentation needed, `13` administratively prohibited. The **checksum** covers the whole
ICMP message, header and data.

What the next 4 bytes hold depends on the type. In an echo message, they are a 16-bit
**Identifier**, which matches one `ping` process, and a 16-bit **Sequence Number**, counting
`1, 2, 3…`. In an error, they are unused (`0`), or hold the next-hop Maximum Transmission Unit
(MTU).

### Ping: are you there?

`ping` sends an **Echo Request** (type `8`, code `0`). It carries an Identifier, a Sequence Number
that goes up by one each time, and 56 bytes of data: 64 bytes of ICMP in all. Every IPv4 device is
required to answer with an **Echo Reply** (type `0`, code `0`). The reply copies the Identifier,
Sequence Number and data unchanged (RFC 1122 §3.2.2.6).

Each line of `ping` output gives three clues. `icmp_seq` shows a lost or out-of-order reply as a
gap. `time` is the round trip. `ttl` is the TTL left in the *reply* when it arrived, a clue to the
way back. Part 1 reads a line piece by piece.

The device's own networking code answers echo; no program has to run. So a reply proves the
device is reachable at Layer 3, the IPv4 layer. It does not prove that any application or port on it
works.



### Error messages carry the packet that caused them

Every ICMP **error**, Destination Unreachable (type `3`) or Time Exceeded (type `11`), quotes the
start of the packet that caused it. It holds the original IPv4 header plus at least the first 8
bytes after it (RFC 792; RFC 1812 §4.3.2.3).

Those 8 bytes hold the original UDP or TCP source and
destination ports, or the original ICMP Identifier and Sequence Number. That's how `ping` and
`traceroute` match an error from a router in the middle to the exact probe that caused it.

Each Destination Unreachable code points at a different place where delivery failed:

| Code | Name | Means |
|---|---|---|
| `3/0` | **Net Unreachable** | a router has no route |
| `3/1` | **Host Unreachable** | the last router's ARP failed on the destination LAN |
| `3/3` | **Port Unreachable** | the packet reached the destination host, but nothing listens on that UDP port |

Part 4 makes the network send each of them.

### Traceroute: one router at a time

The TTL is a counter that stops a lost packet from looping forever. Every IPv4 packet starts with
one: 64 on Linux (ip_default_ttl). Each router takes 1 off before forwarding. If it reaches `0`,
the router drops the packet and sends **Time Exceeded** (type `11`, code `0`) back to the source
(RFC 1812 §5.3.1).

`traceroute` turns that safety counter into a map. It sends probes with TTL 1, then 2, then 3, and
notes which router reports each one:

```mermaid
sequenceDiagram
  participant C as client
  participant R1 as r1
  participant R2 as r2
  participant R3 as r3
  participant S as server
  C->>R1: probe, TTL 1
  R1->>C: Time Exceeded
  C->>R2: probe, TTL 2
  R2->>C: Time Exceeded
  C->>R3: probe, TTL 3
  R3->>C: Time Exceeded
  C->>S: probe, TTL 4
  S->>C: Port Unreachable
```

- **How it stops.** On Linux, `traceroute` sends **UDP** probes to high, unused ports, from `33434`
  counting up. Each router in the middle answers Time Exceeded (`11/0`). When a probe reaches the
  destination host, nothing listens on that port. So the host answers **Port Unreachable** (`3/3`),
  and `traceroute` stops. `traceroute -I` and Windows `tracert` send ICMP Echo Requests instead, and
  stop at the Echo Reply (`0/0`).
- **Which address you see.** A router signs its ICMP error with the address of the interface it
  sends the error *out of*, toward the sender (RFC 1812 §4.3.2.4). Part 2 asks you to predict this.
- **Flags and markers.** `-n` skips Domain Name System (DNS) lookups, `-q1` sends one probe per hop,
  and `-w1` waits 1 second for each answer. Together they keep traces fast. A marker such as `!N`
  (Net Unreachable) or `!H` (Host Unreachable) shows which ICMP error came back on that line.

Traceroute needed no new protocol, and that was its strength: every router already sends Time
Exceeded, so no special code is needed ([RFC 1393
§1](https://www.rfc-editor.org/rfc/rfc1393.html#section-1)). The high port is deliberate too. The manual explains that the
destination port is set to an unlikely value so that the destination host won't process the probes
([FreeBSD traceroute(8)](https://man.freebsd.org/cgi/man.cgi?query=traceroute&sektion=8)).

The method also has costs ([RFC 1393 §1](https://www.rfc-editor.org/rfc/rfc1393.html#section-1)):

- the number of packets (2n for n hops, in the RFC's count);
- the time spent probing the nearer hops again and again;
- a path that may change during the trace;
- no view of the return path.

### Stars, and the way back

Routing is decided **separately in each direction**. A packet can go out one way and its answer
come back another. Three clues follow from that:

- **A missing return route.** A router with no route back to the sender can't deliver its Time
  Exceeded. So `traceroute` prints `*`, even though the link forward works. Tracing from *both*
  ends tells a forward break from a missing return route.
- **ICMP rate limiting.** Making ICMP errors costs a router processor time, in its control plane.
  So routers and Linux hosts limit how fast they send them: after a short burst, one per
  `icmp_ratelimit`, 1000 ms. Stars (`* * *`) on middle hops, followed by a working final hop, mean
  rate limiting or filtering, **not** packets lost on the way.
- **The reply's TTL.** The destination starts its Echo Reply at its own initial TTL, 64 on Linux.
  So 64 minus the `ttl=` you receive counts the routers on the way *back*. For example, `ttl=62`
  means two routers on the return path, even if the trace forward shows three.

## Part 1 — What ping sends

### The idea

Ping asks a computer "are you there?" and times the answer. It's like a sonar ping: send a sound,
wait for the echo, and the delay tells you how far away it is.

Ping doesn't use a special program on the other end. Every Internet Protocol (IP) device
understands ICMP, a small set of messages that IP uses to talk about itself. Ping sends an ICMP
**echo request**, and the target sends back an **echo reply** carrying the same data (RFC 792).

```mermaid
sequenceDiagram
  participant C as client
  participant R as r1
  C->>R: echo request, id 389, seq 1
  R->>C: echo reply, id 389, seq 1
  C->>R: echo request, id 389, seq 2
  R->>C: echo reply, id 389, seq 2
```

Every ICMP message starts with a **type** number that says what kind of message it is. The
**identifier** says which ping program sent it (two pings running at once don't mix up their
answers), and the **sequence number** counts the requests, so a missing reply shows as a gap.

### See it

```bash on:client
ping -c3 192.168.1.1
```

<!-- only: srl -->
```text
64 bytes from 192.168.1.1: icmp_seq=1 ttl=64 time=1.83 ms
64 bytes from 192.168.1.1: icmp_seq=2 ttl=64 time=1.66 ms
64 bytes from 192.168.1.1: icmp_seq=3 ttl=64 time=1.52 ms
--- 192.168.1.1 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2003ms
```
<!-- /only -->
<!-- only: frr -->
```text
64 bytes from 192.168.1.1: icmp_seq=1 ttl=64 time=0.522 ms
64 bytes from 192.168.1.1: icmp_seq=2 ttl=64 time=0.127 ms
64 bytes from 192.168.1.1: icmp_seq=3 ttl=64 time=0.061 ms
--- 192.168.1.1 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2064ms
```
<!-- /only -->

| Part of the line | Means |
|---|---|
| `64 bytes` | the size of the reply's ICMP message (56 bytes of data plus an 8-byte header) |
| `icmp_seq=1` | the sequence number this reply matches |
| `ttl=64` | the TTL left in the *reply* when it arrived; Part 3 uses this |
<!-- only: srl -->
| `time=1.83 ms` | the round trip: request out, reply back |
<!-- /only -->
<!-- only: frr -->
| `time=0.522 ms` | the round trip: request out, reply back |
<!-- /only -->
| `0% packet loss` | how many requests got no reply |

**Predict:** an echo request and an echo reply are both ICMP. What tells `r1` that one needs
answering and the other doesn't?

**Task 1.** Open **Capture** on the `client`–`r1` link, pick the **ICMP** preset and **Every
layer**, and ping `r1` once more. Find the **Type** field in the request and in the reply, and
write both numbers, request first, into `/root/answers/echo-types`:

```bash on:client
echo "<request type> <reply type>" > /root/answers/echo-types
```

### What happened

The request is type 8 and the reply is type 0. That's all it takes for `r1` to know what to do:
type 8 means "please answer", type 0 means "here's your answer", and nobody answers an answer.
The identifier and sequence number in the reply are copied from the request, which is how `ping`
pairs each reply with the request it sent.

`r1` answered by itself, with no ping program running on it: answering echo is built into every
IP device's networking software. That's why ping works against
almost anything with an IP address, and why "it pings" only proves that the device's network stack
is alive, not that a web server or any other service on it works.

```show
title: Type 8 asks, type 0 answers
text: client pings r1 twice. The table is what ping keeps track of.
simplifies: The identifier 389 is an example; ping picks its own. ARP is already done.
tables:
  "client: ping 192.168.1.1":
    columns: [seq, sent, reply, time]
    rows: []
simulate:
  - caption: "client sends an ICMP echo request: type 8, identifier 389, sequence 1, plus 56 bytes of data."
    send: [{from: client, to: r1, label: "type 8 · id 389 · seq 1", color: "#e8590c"}]
    tables: {"client: ping 192.168.1.1": {set: [[1, "type 8", waiting, "-"]]}}
  - caption: r1's IP stack sees type 8, "please answer", and sends type 0 back, copying the identifier, sequence number and data. No ping program runs on r1.
    send: [{from: r1, to: client, label: "type 0 · id 389 · seq 1", color: "#c2255c"}]
    tables: {"client: ping 192.168.1.1": {set: [[1, "type 8", "type 0", 1.83 ms]]}}
  - caption: client matches the reply by identifier and sequence number and times the round trip. Request 2 goes a second later.
    send:
      - {from: client, to: r1, label: "type 8 · seq 2", color: "#e8590c"}
      - {from: r1, to: client, label: "type 0 · seq 2", color: "#c2255c", at: 0.8}
    tables: {"client: ping 192.168.1.1": {set: [[2, "type 8", "type 0", 1.66 ms]]}}
  - caption: client receives a type 0 reply. Nobody answers an answer, so the exchange stops there.
```

```quiz
question: "r1 answers client's ping. What does that prove?"
choices:
  - text: "r1's network stack is up and the path works both ways for ICMP"
    correct: true
    why: "Echo is answered by the IP stack itself, so a reply only proves reachability, not that any service on r1 works."
  - text: "r1's web server is running"
    why: "No program answers echo; the reply says nothing about services."
  - text: "r1 has a ping program listening"
    why: "Answering echo is built into every IP device; there's no listener."
```

## Part 2 — TTL and how traceroute finds each router

### The idea

Ping tells you whether the far end answers, but not where a packet goes on the way. Traceroute
does, by misusing a safety feature.

Every IP packet carries a TTL. Each router takes one off, and a router that takes it to zero
throws the packet away and sends the sender an ICMP **time exceeded** message (type 11) from its
<!-- only: srl -->
own address (`basics-packets`). Traceroute sends packets with TTL 1, then 2, then 3, so each one
<!-- /only -->
<!-- only: frr -->
own address (`basics-packets-frr`). Traceroute sends packets with TTL 1, then 2, then 3, so each one
<!-- /only -->
dies one router further along, and each router that kills one tells you its address.

It's like finding out how far a letter gets by paying for one stop, then two, then three, and
asking each post office to send you a postcard when the postage runs out.

```show
title: Traceroute, one TTL at a time
text: Each probe dies one router further on, and that router sends back "time exceeded".
simulate:
  - caption: "traceroute sends its first probe with TTL 1. r1 would bring it to 0, so it drops the probe and sends an ICMP time exceeded back, signed with its address facing client, 192.168.1.1. That's hop 1."
    send:
      - from: client
        to: r1
        label: "probe TTL 1"
        color: "#e8590c"
        drop: "TTL 0"
        pdu: {proto: UDP probe, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, TTL: 1, Destination port: "33434 and up"}
        tag: [TTL, Destination IP]
      - from: r1
        to: client
        label: "time exceeded"
        color: "#c92a2a"
        at: 0.8
        pdu: {proto: ICMP Time Exceeded, Source IP: 192.168.1.1, Destination IP: 192.168.1.10, Type/Code: 11/0}
        tag: [Source IP]
  - caption: "The next probe has TTL 2. r1 takes it to 1 and forwards it; r2 would bring it to 0, so r2 drops it and sends time exceeded back, signed 10.0.1.1, its address on the r1–r2 link. That's hop 2."
    send:
      - path: [client, r1, r2]
        label: "probe TTL 2"
        color: "#e8590c"
        drop: "TTL 0"
        pdu: {proto: UDP probe, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, TTL: 2}
        new: [TTL]
        tag: [TTL, Destination IP]
      - path: [r2, r1, client]
        label: "time exceeded"
        color: "#c92a2a"
        at: 1.6
        pdu: {proto: ICMP Time Exceeded, Source IP: 10.0.1.1, Destination IP: 192.168.1.10, Type/Code: 11/0}
        tag: [Source IP]
```

On Linux, the probes are UDP packets sent to unusual port numbers
(33434 and up), which nothing listens on. That's on purpose: Part 4 shows how it lets traceroute
recognize when it has reached the end.

You can do the same thing by hand with ping, by setting the TTL yourself with `-t`:

```bash on:client
ping -c1 -t 2 192.168.2.10
```

```text
From 10.0.1.1 icmp_seq=1 Time to live exceeded
```

**Predict:** a traceroute line shows one router. Which of its addresses do you expect it to show:
the one facing you, or another?

**Task 2.** Trace the path to the server, stopping after 6 hops (`-n` prints addresses without
looking up names, `-q1` sends one probe per hop, `-w1` waits one second for each). Write the
address on line 2 into `/root/answers/hop2`:

```bash on:client
traceroute -n -q1 -w1 -m6 192.168.2.10
echo <the address on line 2> > /root/answers/hop2
```

### What happened

<!-- only: srl -->
```text
 1  192.168.1.1  1.835 ms
 2  10.0.1.1  1.597 ms
 3  *
 4  *
```
<!-- /only -->
<!-- only: frr -->
```text
 1  192.168.1.1  0.430 ms
 2  10.0.1.1  0.058 ms
 3  *
 4  *
```
<!-- /only -->

Line 2 is `10.0.1.1`, `r2`'s side of the `r1`–`r2` link. Each line is one TTL: the address that
sent "time exceeded", and how long that took. The trace never reaches the server, and from hop 3
on there's only `*`. That's the subject of Part 3.

```show
title: Task 2's trace, line by line
text: Each line is one TTL. Watch who answers, and the address each router signs with.
simplifies: One probe per TTL (-q1). Linux traceroute's probes are UDP to ports from 33434.
tables:
  "client: traceroute 192.168.2.10":
    columns: [line, answer]
    rows: []
simulate:
  - caption: TTL 1 dies at r1, which sends time exceeded (type 11) from 192.168.1.1, its address facing client.
    send:
      - {from: client, to: r1, label: "probe TTL 1", color: "#e8590c", drop: TTL 0}
      - {from: r1, to: client, label: time exceeded, color: "#c92a2a", at: 0.8}
    tables: {"client: traceroute 192.168.2.10": {set: [[1, 192.168.1.1]]}}
  - caption: TTL 2 dies at r2, which answers from 10.0.1.1, its end of the r1–r2 link.
    send:
      - {path: [client, r1, r2], label: "probe TTL 2", color: "#e8590c", drop: TTL 0}
      - {path: [r2, r1, client], label: time exceeded, color: "#c92a2a", at: 1.4}
    tables: {"client: traceroute 192.168.2.10": {set: [[2, 10.0.1.1]]}}
  - caption: For TTL 3, client waits one second and nothing comes back. That's a star. Part 3 finds out why.
    tables: {"client: traceroute 192.168.2.10": {set: [[3, "*"]]}}
    ports: {client:eth1: {text: "line 3: *", tone: warn}}
```
<!-- only: srl -->

```show
title: The same trace as traceroute prints it
text: Task 2's run on client. Each step adds the line for one more TTL.
simplifies: Output from the lab's own run, trimmed to the first four of the six lines -m6 prints.
scene: {type: terminal, host: "root@client", prompt: "#", from: "basics-ping-traceroute, traceroute on pyite/host"}
simulate:
  - caption: TTL 1 died at r1. Its time exceeded came from 192.168.1.1, the address facing client.
    run:
      cmd: traceroute -n -q1 -w1 -m6 192.168.2.10
      out: " 1  192.168.1.1  1.835 ms"
      hl: {"192.168.1.1": info}
  - caption: TTL 2 died at r2, which signs with 10.0.1.1, its end of the r1–r2 link.
    run:
      out: " 2  10.0.1.1  1.597 ms"
      hl: {"10.0.1.1": info}
  - caption: From TTL 3 on, nothing comes back within -w1, one second. Each silent line is a star.
    run:
      out: |
         3  *
         4  *
      hl: {"*": warn}
```
<!-- /only -->

```quiz
question: "Line 2 of the trace is 10.0.1.1. Whose address is that, and why that one?"
choices:
  - text: "r2's address on the r1–r2 link: the interface the time exceeded message left r2 by"
    correct: true
    why: "A router signs ICMP errors with the address of the egress interface it uses to reach the sender, here the link toward r1."
  - text: "r2's loopback address"
    why: "r2 uses the address of the interface the message goes out of, not a loopback."
  - text: "r1's address, because r1 forwarded the message"
    why: "r1 only forwarded it; the source address is set by r2, which sent it."
```

<details class="deeper"><summary>Going deeper: inside a Time Exceeded message</summary>

An ICMP error carries a copy of the packet that caused it, and that copy is how traceroute knows
which probe each answer belongs to. Here is the answer behind line 2 of Task 2, built up layer by
layer:

| Layer | Field values |
|---|---|
| outer IPv4 header | source `10.0.1.1` (`r2`), destination `192.168.1.10`, protocol 1 (ICMP), TTL 64 |
| ICMP header | type 11, code 0, checksum, 4 unused bytes |
| quoted IPv4 header | source `192.168.1.10`, destination `192.168.2.10`, protocol 17 (UDP), TTL 1 |
| quoted UDP header | source port chosen by traceroute, destination port unique to this probe (33434 for the first, counting up) |
| quoted data | the rest of the probe, if it fits |

The quoted TTL is 1, not 0: the router checks the TTL before taking one off, finds it can't forward
a packet with TTL 1, and quotes the packet as it arrived.

RFC 792 only asks for the IPv4 header and 8
bytes of data, which is exactly the UDP header. RFC 1812 §4.3.2.3 lets a router quote more, up to a
576-byte message, and Linux does: Linux traceroute's probe is 60 bytes (20 of IP, 8 of UDP, 32 of
data), so the whole probe comes back.

Traceroute reads the quoted destination port, looks up which TTL it sent with that port, and prints
the outer source address on that line. `ping -t` matches the same way, using the quoted ICMP
Identifier and Sequence Number instead of ports.

Some routers add a little more. RFC 4884 lets an ICMP error carry extension
objects after the quote, and RFC 4950 defines one that lists the Multiprotocol Label Switching (MPLS)
labels the probe carried. `traceroute -e` prints them, so a trace across a provider's core can show
labels at each hop.

</details>

<details class="deeper"><summary>Going deeper: the IP option meant to replace traceroute's trick</summary>

RFC 1393, by G.
Malkin (January 1993), weighed traceroute's TTL method and proposed a new IP option instead. RFC 6814 (November
2012) noted that the option was never widely deployed and formally deprecated it, obsoleting RFC 1393
([RFC 6814](https://www.rfc-editor.org/rfc/rfc6814.html)). The TTL method is still what this lab's
traceroute uses.

</details>

## Part 3 — Stars, and the way back

### The idea

A `*` means "I waited and no answer came". It does **not** mean the probe got lost. There are two
trips in every answer: the probe going out, and the message coming back. Either one failing looks
exactly the same from where you're standing.

That matters because the way back doesn't have to be the way there. Each router picks the next hop
for each packet on its own, so the answers to `client` travel by whatever route the routers have
*to `client`*, which can be completely different from the route to the server.

```mermaid
flowchart TD
  C[client] --> R1[r1] --> R2[r2] --> R3[r3] --> S[server]
  R3 -. the way back .-> R1
```

**Predict:** the ping to the server gets no answer at all, and the trace dies after `r2`. Is the
`r2`–`r3` link broken? What other explanation fits the same output?

### See it

Ask the same question from the other end. Run **Trace the path back (from the server)** in
**Tests**, or:

```bash on:server
traceroute -n -q1 -w1 -m6 192.168.1.10
```

<!-- only: srl -->
```text
 1  192.168.2.1  0.145 ms !N
```
<!-- /only -->
<!-- only: frr -->
```text
 1  192.168.2.1  0.083 ms !N
```
<!-- /only -->

(Only stars? Wait a few seconds and run it again: routers limit how fast they send these
messages, as you'll see at the end of this Part.)

`!N` means `r3` sent back "network unreachable": it has no route to `client`'s LAN. So the probes
probably did reach `r3`, which had nowhere to send its "time exceeded" answer. The same goes for
the server's replies to your pings. Look at `r3`'s routes:

```on:r3
show ip route
```

```vendors
ios-xe:
  cmd: show ip route
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_iri-iprouting.html
junos:
  cmd: show route
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
sros:
  cmd: show router route-table
  doc: https://documentation.nokia.com/acg/23-10-2/books/md-cli-part-i/m1040-agg-route-indrect-opt-md-cli.html
```

Read FRR's `show ip route` output left to right:

| Part of the line | Means |
|---|---|
<!-- only: srl -->
| the leading letter | where the route came from: `C` = the subnet of a connected interface, `S` = a static route |
<!-- /only -->
<!-- only: frr -->
| the leading letter | where the route came from: `C` = the subnet of a connected interface, `L` = local, the router's own address on that subnet, `S` = a static route |
<!-- /only -->
| `>` | the route is selected as best |
| `*` | the route is installed in the kernel's forwarding table |
| `[AD/metric]` | the Administrative Distance and metric (`[1/0]` for a static route) |
| the rest | `is directly connected, ethX`, or `via <next-hop>, ethX` |

There's nothing for `192.168.1.0/24`. `r3` is meant to send traffic for `client` straight back to
`r1` over the `r1`–`r3` link.

**Task 3.** Give `r3` a route to `client`'s LAN, `192.168.1.0/24`, via `r1`'s end of the
`r1`–`r3` link, `10.0.3.0`. Then ping and trace again:

```on:r3
configure terminal
ip route 192.168.1.0/24 10.0.3.0
end
show ip route 192.168.1.0/24
```

```vendors
ios-xe:
  cmd: |
    configure terminal
    ip route 192.168.1.0 255.255.255.0 10.0.3.0
    end
    show ip route 192.168.1.0
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_iri-iprouting.html
junos:
  cmd: |
    set routing-options static route 192.168.1.0/24 next-hop 10.0.3.0
    commit
    show route 192.168.1.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html
sros:
  cmd: |
    # under configure router "Base"
    static-routes {
        route 192.168.1.0/24 route-type unicast {
            next-hop "10.0.3.0" {
                admin-state enable
            }
        }
    }
  doc: https://documentation.nokia.com/acg/23-10-2/books/md-cli-part-i/m1040-agg-route-indrect-opt-md-cli.html
```

```bash on:client
ping -c2 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
```

### What happened

<!-- only: srl -->
```text
64 bytes from 192.168.2.10: icmp_seq=1 ttl=62 time=0.315 ms
...
 1  192.168.1.1  1.629 ms
 2  10.0.1.1  0.650 ms
 3  10.0.3.1  0.827 ms
 4  192.168.2.10  0.964 ms
```
<!-- /only -->
<!-- only: frr -->
```text
64 bytes from 192.168.2.10: icmp_seq=1 ttl=62 time=0.156 ms
...
 1  192.168.1.1  0.024 ms
 2  10.0.1.1  0.017 ms
 3  10.0.3.1  1.403 ms
 4  192.168.2.10  0.048 ms
```
<!-- /only -->

Two clues show the way back is different from the way there:

- **Hop 3 is `10.0.3.1`,** `r3`'s address on the `r1`–`r3` link, a cable your probes never
  crossed. A router signs its "time exceeded" with the address of the interface it sends the
  message *out of*, and `r3` now sends everything for `client` out of that cable.
- **The reply's `ttl=62`.** The server starts at 64. The trace shows three routers on the way
  there, but only two took one off the reply: `r3` and `r1`.

The forward path was fine all along. A real network with a missing return route looks exactly like
a broken link until you trace from both ends.

```show
title: The way back, before and after Task 3
text: client pings the server. Watch where the reply dies, then where it goes once r3 has a route.
simplifies: The probe path and reply path are each shown once; ARP is left out.
tables:
  "r3: route to 192.168.1.0/24":
    columns: [prefix, via]
    rows: [[192.168.1.0/24, none]]
simulate:
  - caption: The echo request goes out by client → r1 → r2 → r3 and reaches the server. The way there was never broken.
    send: [{path: [client, r1, r2, r3, server], label: "echo dst .2.10", color: "#e8590c"}]
  - caption: The server's reply reaches r3. r3 has no route to 192.168.1.0/24, so it drops the reply. client sees no answer, the same as if the r2–r3 link were down.
    send: [{path: [server, r3, r1], label: "echo reply", color: "#c2255c", drop: no route back}]
    ports: {r3:eth2: {text: no route .1.0/24, tone: bad}}
  - caption: Task 3 adds 192.168.1.0/24 via 10.0.3.0, r1's end of the r1–r3 link.
    tables: {"r3: route to 192.168.1.0/24": {set: [[192.168.1.0/24, "10.0.3.0 (r1)"]]}}
    ports: {r3:eth2: null, r3:eth3: {text: way back, tone: ok}}
  - caption: Now the reply leaves r3 by eth3, the r1–r3 link the request never crossed. Only r3 and r1 lower its TTL, so it arrives with ttl=62.
    send:
      - {path: [client, r1, r2, r3, server], label: "echo dst .2.10", color: "#e8590c"}
      - {path: [server, r3, r1, client], label: "echo reply ttl 62", color: "#c2255c", at: 2.8}
  - caption: A TTL 3 probe now dies at r3, and r3's time exceeded also goes out eth3, so it's signed 10.0.3.1, an address on a cable the probes never crossed.
    send:
      - {path: [client, r1, r2, r3], label: "probe TTL 3", color: "#e8590c", drop: TTL 0}
      - {path: [r3, r1, client], label: "time exceeded · 10.0.3.1", color: "#c92a2a", at: 2.1}
```

```quiz
question: "A trace shows stars from hop 3 on, and pings get no answer. Which explanation also fits, besides a broken link after r2?"
choices:
  - text: "Probes and pings arrive fine, but the router or server answering has no route back to the sender"
    correct: true
    why: "Every answer needs a working way back. From the sender's side, a lost answer looks exactly like a lost probe."
  - text: "The server's ping program is off"
    why: "Echo is answered by the IP stack; there's no program to switch off."
  - text: "The TTL is too high"
    why: "A high TTL only lets probes go further; it can't stop answers."
```

```quiz
question: "After Task 3, the server's ping reply arrives with ttl=62 although the trace shows three routers. Why?"
choices:
  - text: "The reply comes back by r3 → r1, only two routers, over the r1–r3 link"
    correct: true
    why: "The server starts at 64. Two routers on the way back take it to 62; the way there and the way back are different paths."
  - text: "The server starts its replies at 65"
    why: "Linux starts at 64. The difference comes from the shorter return path."
  - text: "r2 doesn't decrement TTL"
    why: "Every router decrements TTL. r2 just isn't on the way back."
```

```quiz
question: "A default traceroute shows stars on hops 4 to 8 and the server on hop 9. Is the path broken?"
choices:
  - text: "No: the last line reaches the target; the stars are ICMP answers dropped by rate limiting"
    correct: true
    why: "Traceroute sends many probes at once and devices limit how fast they send ICMP errors. A trace that ends at the target means the path works."
  - text: "Yes: hops 4 to 8 are dead routers"
    why: "There are no routers there: the server is really at hop 4. The stars are probes whose answers were rate-limited."
  - text: "Yes: the server is 9 hops away and too far"
    why: "The server is the same distance as before. Its extra hop numbers come from probes it answered late."
```

<details class="deeper"><summary>Going deeper: traceroute variants and load-balanced paths</summary>

Which probe a trace sends matters when firewalls and load balancing sit on the path. Linux
`traceroute` offers three:

| Probe | Flag | Ends with | Gets through |
|---|---|---|---|
| UDP to ports 33434 and up | default | Port Unreachable (3/3) | networks that allow odd UDP ports |
| ICMP Echo Request | `-I` | Echo Reply (0/0) | networks that allow ping; what Windows `tracert` uses |
| TCP synchronize (SYN) segment to a chosen port | `-T -p 443` | a SYN-ACK or a reset from the destination | firewalls that allow only that service |

Big networks often spread traffic across several equal-cost paths, Equal-Cost Multi-Path (ECMP).
A router picks the path for each packet by hashing its addresses and ports, so every packet of one
connection takes the same path. Classic traceroute changes the destination port on every probe, so
consecutive probes can hash onto different paths. The trace then mixes routers from several paths
into one list, and can even show "links" that don't exist.

Paris traceroute fixes this by keeping the fields the hash uses the same for every probe, and
varying something the hash ignores, such as the UDP checksum, to tell probes apart. `mtr` combines
traceroute and ping, sending probes repeatedly and showing loss and delay per hop over time. Read
its loss column carefully: loss at one hop that doesn't continue to the hops after it can be
the router limiting its answers, not packets being dropped.

</details>

### What if you trace with the defaults?

<!-- only: srl -->
Run a plain traceroute, with three probes per hop and the usual timeout, straight after another
trace (Task 3's, say):
<!-- /only -->
<!-- only: frr -->
Run a plain traceroute, with three probes per hop and the usual timeout. Then run the quick one and
the plain one again, straight after each other:
<!-- /only -->

<!-- only: srl -->
```bash on:client
traceroute -n 192.168.2.10
```
<!-- /only -->
<!-- only: frr -->
```bash on:client
traceroute -n 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10; traceroute -n 192.168.2.10
```
<!-- /only -->

<!-- only: srl -->
```text
 3  10.0.3.1  0.152 ms  0.159 ms  0.175 ms
 4  * * *
 5  * * *
 ...
 9  * 192.168.2.10  0.417 ms  0.394 ms
```
<!-- /only -->
<!-- only: frr -->
The first plain trace may well come out clean. The last one, run hard on the heels of another, looks
like this:
<!-- /only -->

<!-- only: srl -->
Now the server appears to be at hop 9, with stars in between. Wait ten seconds and run it again: the
trace comes back clean, with the server at hop 4.
<!-- /only -->
<!-- only: frr -->
```text
 1  192.168.1.1  0.014 ms  0.006 ms *
 2  10.0.1.1  0.015 ms  0.007 ms *
 3  10.0.3.1  0.010 ms  0.005 ms *
 4  * * *
 5  * * *
 ...
 9  * 192.168.2.10  0.273 ms  0.045 ms
```
<!-- /only -->

<!-- only: srl -->
Traceroute sends many probes at once to save time. The server answers each one with an ICMP error,
and Linux limits how fast it sends those to any one destination: a small burst, then about one per
second. The trace just before used up the burst, so most answers were dropped.
<!-- /only -->
<!-- only: frr -->
Now the server appears to be at hop 9, with stars in between.

Traceroute sends many probes at once to save time. The server answers each one with an ICMP error, and Linux limits how fast it sends
those to any one destination: a small burst, then about one per second. The trace just before used
up the burst, so most answers were dropped. The routers' third answers went missing for the same
reason.
<!-- /only -->

Routers do the same, so answering probes can't keep them from forwarding traffic. Stars on hops
*after* a working one can mean "too busy to answer", not "broken": if the last line reaches the
target, the path works.

<details class="deeper"><summary>Going deeper: how Linux rate-limits ICMP</summary>

Linux limits ICMP errors per destination with a token bucket, so a flood of bad packets can't turn
the host into a flood of answers. Two settings in `/proc/sys/net/ipv4/` control it:

- `icmp_ratelimit` (1000): the minimum gap, in milliseconds, between ICMP messages to one destination
  once the burst is used up. The bucket holds up to 6 tokens, so 6 answers can go at once.
- `icmp_ratemask` (6168): which ICMP types are limited, one bit per type. 6168 is bits 3, 4, 11 and
  12: Destination Unreachable, Source Quench, Time Exceeded and Parameter Problem. Echo Reply (type
  0) isn't in the mask, so plain pings are never limited this way.

There's also a host-wide cap, `icmp_msgs_per_sec` with `icmp_msgs_burst`, across all destinations.

That explains the default trace above. Linux `traceroute` sends up to 16 probes at once (`-N 16`),
and every probe with TTL 4 or more reaches the server. The server can answer only the first few with
Port Unreachable, and the rest of that burst gets stars.

Traceroute stops at the first TTL that got
an answer from the destination itself, which is why the server seems to be farther away than it is.
<!-- only: srl -->
`-N 1` sends one probe at a time and puts the server back at hop 4, slowly.
<!-- /only -->
<!-- only: frr -->
`-N 1` sends one probe at a time and gives a clean trace, slowly.
<!-- /only -->

Hardware routers can protect their control processor the same way, with a policy called
control-plane policing. Forwarding and answering are separate jobs: on routers that forward in
hardware, the forwarding rate depends on the model, and the probe-answering rate is set by its
policing configuration. So a router can pass your traffic at full speed while answering only some of
your probes.

</details>

## Part 4 — The messages a network sends back

### The idea

When a packet can't be delivered, the device that gives up usually says why, with an ICMP
**destination unreachable** message (type 3). A **code** inside it says what went wrong.

| Message | Type / code | Sent by | Means |
|---|---|---|---|
| Time to live exceeded | 11 / 0 | a router on the way | the TTL ran out here (traceroute) |
| Net unreachable | 3 / 0 | a router | "I have no route to that network" |
| Host unreachable | 3 / 1 | the last router | "the network is mine, but nobody answers ARP for that address" |
| Port unreachable | 3 / 3 | the destination itself | "I got it, but nothing listens on that port" |

```mermaid
flowchart TD
  A[packet arrives at a router] --> B{route to the network?}
  B -- no --> N[net unreachable]
  B -- yes, it's my LAN --> C{ARP answered?}
  C -- no --> H[host unreachable]
  C -- yes --> D[deliver]
  D --> E{port open?}
  E -- no --> P[port unreachable]
```

Each message is a clue to *where* the problem is. Net unreachable points at routing. Host
unreachable says the routing is fine and the problem is the last device or its cable. Port
unreachable says the network is fine and the problem is the service.

### See it

Nobody in this lab has a route to `198.51.100.10`. Run **Ping a network nobody has a route to** in
**Tests**, or:

```bash on:client
ping -c2 -W2 198.51.100.10
```

```text
From 10.0.1.1 icmp_seq=1 Destination Net Unreachable
```

`r1` passed it on by its default route, and `r2` gave up.

Port unreachable is how traceroute knows it has arrived: the last probe reaches the server, which
has nothing on port 33434-something, and says so. Capture on the `r3`–`server` link with the
**ICMP** preset while you trace again, and you'll see port unreachable messages from `192.168.2.10`.

**Predict:** `192.168.2.99` is a printer on the server's LAN that someone unplugged. Which router
will answer for it, which message will it send, and from which of its addresses?

**Task 4.** Ping the printer and write the address in the `From` line into
`/root/answers/unreachable`:

```bash on:client
ping -c2 -W5 192.168.2.99
echo <the From address> > /root/answers/unreachable
```

### What happened

```text
From 10.0.3.1 icmp_seq=1 Destination Host Unreachable
```

`r3` owns `192.168.2.0/24`, so it tried to deliver. It sent ARP requests for `.99` for about three
seconds, got no answer, and gave up with host unreachable. It signed the message `10.0.3.1`, its
address facing `r1`. The reason is the same as for hop 3 in Part 3: that's the interface it sends
`client`'s traffic out of. Before Task 3, `r3` couldn't have told you at all.

Step through all three undeliverable pings side by side, each refused at a different place:

```show
title: Who gives up, and what they say
text: Three pings that can't be delivered, each refused at a different place.
simplifies: ARP retries are shown as one request; each failure is shown once.
tables:
  "client: what came back":
    columns: [destination, message, from]
    rows: []
simulate:
  - caption: Nobody has a route to 198.51.100.10. r1 passes it on by its default route; r2 has no route at all and answers net unreachable (type 3 code 0).
    send:
      - {path: [client, r1, r2], label: "echo dst 198.51.100.10", color: "#e8590c", drop: no route}
      - {path: [r2, r1, client], label: net unreachable, color: "#c92a2a", at: 1.4}
    tables: {"client: what came back": {set: [[198.51.100.10, net unreachable 3/0, "10.0.1.1 (r2)"]]}}
  - caption: 192.168.2.99 is on r3's own LAN, so r3 tries to deliver and ARPs for it. The printer is unplugged; nobody answers.
    send:
      - {path: [client, r1, r2, r3], label: "echo dst .2.99", color: "#e8590c"}
      - {from: r3, to: server, label: "ARP who has .2.99?", color: "#1c7ed6", at: 2.1, drop: no answer}
  - caption: After about three seconds r3 gives up and sends host unreachable (type 3 code 1). It goes out eth3 toward r1, so it's signed 10.0.3.1.
    send: [{path: [r3, r1, client], label: host unreachable, color: "#c92a2a"}]
    tables: {"client: what came back": {set: [[192.168.2.99, host unreachable 3/1, "10.0.3.1 (r3)"]]}}
  - caption: A traceroute probe reaches the server itself, on a UDP port nothing listens on. The server answers port unreachable (type 3 code 3), which tells traceroute it has arrived.
    send:
      - {path: [client, r1, r2, r3, server], label: "UDP :33437", color: "#e8590c"}
      - {path: [server, r3, r1, client], label: port unreachable, color: "#c92a2a", at: 2.8}
    tables: {"client: what came back": {set: [[192.168.2.10, port unreachable 3/3, "192.168.2.10 (server)"]]}}
```

> **Think about it:** many firewalls drop all ICMP "to be safe". Which of the messages in this
> lab would a user behind one never see, and what would they see instead?

```quiz
question: "A ping returns Destination Host Unreachable from the last router. Where should you look?"
choices:
  - text: "At the destination device or its cable: the router owns that network but nobody answered its ARP"
    correct: true
    why: "Host unreachable means routing got the packet all the way to the right LAN; only the final delivery failed."
  - text: "At the routing tables along the path"
    why: "That's what net unreachable points to. Host unreachable means routing worked."
  - text: "At the service on the destination"
    why: "A missing service gives port unreachable, from the destination itself."
```

```quiz
question: "A firewall in front of client drops all ICMP. What would client see when pinging 198.51.100.10?"
choices:
  - text: "Nothing at all, just a timeout: the net unreachable message from r2 never arrives"
    correct: true
    why: "Blocking ICMP hides every clue in this lab: time exceeded, net, host and port unreachable all become silence."
  - text: "Net unreachable, as before"
    why: "Net unreachable is itself an ICMP message, so the firewall drops it."
  - text: "A TCP reset"
    why: "A ping is ICMP; nothing would send a TCP reset for it."
```

<details class="deeper"><summary>Going deeper: every traceroute marker</summary>

Traceroute marks a line when the answer was an unreachable message rather than Time Exceeded. Each
marker maps to one Destination Unreachable code (RFC 792, with codes 13–15 added by RFC 1812 §5.2.7.1):

| Marker | Code | Meaning |
|---|---|---|
| `!N` | 0 | net unreachable: no route |
| `!H` | 1 | host unreachable: ARP (or IPv6 neighbor discovery) failed on the last hop |
| `!P` | 2 | protocol unreachable: the host doesn't speak that IP protocol |
| (none, the trace ends) | 3 | port unreachable: the normal end of a UDP trace |
| `!F` | 4 | fragmentation needed: the probe was too big for a link and couldn't be split |
| `!S` | 5 | source route failed |
| `!X` | 13 | communication administratively prohibited: a filter rejected it |
| `!V`, `!C` | 14, 15 | precedence violation and precedence cutoff, rarely seen |
| `!<n>` | other | any other code, printed as a number |

Code 13 is how a router says "a policy dropped this", as opposed to staying silent. A Linux host
firewall rule with `-j REJECT` sends code 3 (port unreachable) by default, so a rejected probe can
look as if it reached a host with nothing listening. `--reject-with icmp-admin-prohibited` sends
code 13 instead, which is clearer for whoever is tracing.

</details>

## Explore: ping and traceroute as a ladder

You read every probe and answer from text output. The lab also records every link at once, and the
viewer draws each ping and each traceroute as a ladder, one lane per node. On the lab page, click
**⛶ Open the viewer**; it opens on its **Experiments** tab.

1. Trace the server, then ping it:

   ```bash on:client
   traceroute -n 192.168.2.10; ping -c3 192.168.2.10
   ```

2. Pick **traceroute client → server**. The lanes are `client`, then each router in the order of the TTL
   it answered for, then `server`. Each blue arrow is a probe, drawn to the node where its TTL ran out;
<!-- only: srl -->
   each green arrow is that node's answer. Three probes per TTL leave at once, so they cross: in our runs
   `r2` and `r3` answered first, and `r1` (SR Linux) last, about a millisecond after its probes.
<!-- /only -->
<!-- only: frr -->
   each green arrow is that node's answer. traceroute sends its probes without waiting for the answers,
   but here each answer came back within tens of microseconds, before the next probe left, so in our
   runs the arrows don't cross. On a slower path they would.
<!-- /only -->
3. Click a probe with TTL 3, then `r3`'s answer to it. The probe was recorded on 3 links (`client`–`r1`,
   `r1`–`r2`, `r2`–`r3`); the answer on 2 (`r1`–`r3`, `client`–`r1`). That is Part 3's way back, for one
   packet: the answer's source, 10.0.3.1, is `r3`'s address on the `r1`–`r3` link.
4. The pills count **probes past the destination**: probes with a TTL larger than the path, sent before
   the first answer from `server` came back. In both of our runs `server` answered exactly 6 probes and
   then no more, Linux's burst of ICMP errors before its rate limit (Part 3). traceroute has stopped by then.
5. Pick **ping client → server**: request and reply per sequence number, and the round trip measured on
<!-- only: srl -->
   `client`'s link (366 µs in our run; it varies from run to run). Then ping the unplugged printer,
<!-- /only -->
<!-- only: frr -->
   `client`'s link (65 and 84 µs in our two runs; it varies from run to run). Then ping the unplugged printer,
<!-- /only -->
   `ping -c1 192.168.2.99`: its ladder ends at `r3`, which sent **host unreachable** about 3 s later (3.07
<!-- only: srl -->
   s in both of our runs), the time it spent asking for 192.168.2.99 with ARP (Part 4).
<!-- /only -->
<!-- only: frr -->
   to 3.09 s in our runs), the time it spent asking for 192.168.2.99 with ARP (Part 4).
<!-- /only -->

Click any message for its fields and what it does; **Full decode** shows it as Wireshark decodes it.

## Implementation notes

- **Probes.** Linux `traceroute` sends UDP probes by default; `traceroute -I` sends ICMP echo
  requests instead, and Windows `tracert` always does. The TTL trick and the "time exceeded"
  answers are the same; only the way the trace ends differs (an echo reply instead of port
  unreachable).
<!-- only: srl -->
- **Source address.** `r1` (SR Linux), `r2` and `r3` (FRR, which leaves this to the Linux kernel)
<!-- /only -->
<!-- only: frr -->
- **Source address.** All three routers run FRR, which leaves ICMP to the Linux kernel, so they
<!-- /only -->
  all sign their ICMP errors with the address of the interface they send them out of. That's why
  a trace from `server` shows `r1` as `10.0.1.0`: `r1` sends its answers to the server out of its
  `r2` link.
- **Rate limits.** Linux limits ICMP errors to about one per second per destination
  (`/proc/sys/net/ipv4/icmp_ratelimit`, 1000 ms), after a short burst. Big routers limit them too,
  because every answer is work their control software has to do.
<!-- only: srl -->
- **The management network.** `r2` and `r3` delete their default route to the lab's management
  network when they start, so a packet with no route gets a real "net unreachable".
<!-- /only -->
<!-- only: frr -->
- **The management network.** All three routers delete their default route to the lab's management
  network (`eth0`) when they start. On `r1` that lets its own default route to `r2` win; on `r2`
  and `r3` it means a packet with no route gets a real "net unreachable".
<!-- /only -->

## Summary

- Ping sends an ICMP Echo Request, type 8, and the target's own networking code answers with an
  Echo Reply, type 0. A reply proves the path works both ways, not that a service is running.
- Traceroute sends probes with a TTL of 1, then 2, then 3. The router where each one runs out
  reports itself with a Time Exceeded message.
- A router signs its ICMP errors with the address of the interface it sends them out of, so a
  trace shows that address.
- A star means that no answer came back. The probe may be lost, the answer may have no route back,
  or the device may be limiting its ICMP messages.
- Routing is decided separately in each direction. You saw this when r3 gained a route back to the
  client: the reply crossed two routers and the way there crossed three.
- Net unreachable points at routing, host unreachable at the last device or its cable, and port
  unreachable at the service.
- An ICMP error quotes the start of the packet that caused it, which is how ping and traceroute
  match an answer to a probe.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| ICMP (Internet Control Message Protocol) | Reports delivery problems, reachability and timing back to the sender | ICMP: small messages about delivery |
| Type and code | The type says what kind of ICMP message it is; the code gives the reason | ICMP: small messages about delivery |
| Echo Request and Echo Reply | Ping's question and its answer | Ping: are you there? |
| Sequence Number | Counts the requests, so a missing reply shows as a gap | Part 1 — What ping sends |
| TTL (Time to Live) | A counter each router lowers by 1; at zero the packet is dropped | Traceroute: one router at a time |
| Time Exceeded | The ICMP error a router sends when a TTL runs out there | Traceroute: one router at a time |
| Net Unreachable | A router has no route to the destination network | Part 4 — The messages a network sends back |
| Host Unreachable | The last router owns the network, but nobody answers ARP for the address | Part 4 — The messages a network sends back |
| Port Unreachable | The packet reached the host, but nothing listens on that UDP port | Part 4 — The messages a network sends back |
| Return route | The route an answer takes back to the sender; it need not match the way there | Stars, and the way back |
| ICMP rate limiting | A device caps how fast it sends ICMP errors, so some probes get stars | Stars, and the way back |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check basics-ping-traceroute
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check basics-ping-traceroute-frr
```
<!-- /only -->

## Further consideration

1. A trace to a website shows stars at hops 5 to 9 and then reaches the site at hop 10. A friend
   says hops 5 to 9 are "down". How would you explain what's really going on?
2. Your ping replies arrive with `ttl=52` but the trace shows 14 routers on the way there. What can
   you say about the way back?
3. A firewall team wants to drop all ICMP at the network edge. Which useful things break? (Think
<!-- only: srl -->
   about "time exceeded", "unreachable", and `basics-packets` Part 4.)
<!-- /only -->
<!-- only: frr -->
   about "time exceeded", "unreachable", and `basics-packets-frr` Part 4.)
<!-- /only -->
4. If routers signed "time exceeded" with the address the probe *arrived on*, would traceroute's
   output be easier or harder to read? What would you lose?

## Reference

- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): ICMP message types and codes, echo, unreachable and time exceeded (Concepts, Parts 1, 2 and 4)
- [RFC 1122 §3.2.2](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.2.2): what hosts must do with ICMP, and that echo must be answered (Concepts, Parts 1 and 4)
- [RFC 1812 §4.3](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.3): ICMP from routers, what an error quotes, source address choice and rate limiting (Parts 3 and 4); [§5.2.7.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.7.1): the Destination Unreachable codes a router sends, including 13 (Part 4); [§5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): TTL decrement and Time Exceeded (Concepts)
- [traceroute(8)](https://man7.org/linux/man-pages/man8/traceroute.8.html) (also [on die.net](https://linux.die.net/man/8/traceroute)): probe types, `-q`, `-w`, `-m`, the default 60-byte IPv4 probe, `-N` 16 probes at once, `-I`, `-T`, `-e` and the `!N`, `!H`…`!X` markers (Parts 2–4)
- [icmp(7)](https://man7.org/linux/man-pages/man7/icmp.7.html): Linux ICMP rate limiting, `icmp_ratelimit` and `icmp_ratemask` (Part 3)
- [Linux ip-sysctl: icmp_*](https://docs.kernel.org/networking/ip-sysctl.html): `icmp_ratelimit`, `icmp_ratemask`, `icmp_msgs_per_sec` (Part 3)
- [RFC 4884](https://www.rfc-editor.org/rfc/rfc4884.html) and [RFC 4950](https://www.rfc-editor.org/rfc/rfc4950.html): ICMP extensions and MPLS label objects in Time Exceeded (Part 2)
- [Augustin et al., "Avoiding traceroute anomalies with Paris traceroute", IMC 2006](https://arxiv.org/abs/0904.2733): how load balancing distorts classic traceroute; Paris traceroute keeps the first four transport-header octets constant and carries its probe identifier in the checksum position (Part 3 fold)
- [Linux `net/ipv4/ip_forward.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/ip_forward.c) (`ttl <= 1` check before the decrement), [`icmp.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/icmp.c) (an ICMP error quotes up to 576 bytes) and [`inetpeer.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/inetpeer.c) (`XRLIM_BURST_FACTOR 6`) (Parts 2 and 3 folds)
- [iptables-extensions(8), REJECT](https://man7.org/linux/man-pages/man8/iptables-extensions.8.html): `icmp-port-unreachable` is the default, `icmp-admin-prohibited` sends code 13 (Part 4 fold)
- [Microsoft, tracert](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/tracert): Windows traces with ICMP Echo Requests (Concepts, Part 3 fold)
- [Cisco, Control Plane Policing](https://www.cisco.com/en/US/docs/ios-xml/ios/qos_plcshp/configuration/xe-3s/qos-plcshp-ctrl-pln-plc.html): policing traffic to a router's own processor (Part 3 fold)
- J. Postel, ["Internet Control Message Protocol"](https://www.rfc-editor.org/rfc/rfc792.html), RFC 792, Information Sciences Institute, September 1981, Introduction: ICMP as an integral part of IP, feedback not reliability, no ICMP messages about ICMP messages (Introduction, Concepts)
- [RFC 1122 §3.2.2](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.2.2): an ICMP error is not sent in response to an ICMP error (Concepts)
- [FreeBSD ping(8)](https://man.freebsd.org/cgi/man.cgi?query=ping&sektion=8), HISTORY and AUTHORS: ping appeared in 4.3BSD; the original written by Mike Muuss at the US Army Ballistics Research Laboratory (Introduction)
- [FreeBSD traceroute(8)](https://man.freebsd.org/cgi/man.cgi?query=traceroute&sektion=8), AUTHORS and description: implemented by Van Jacobson from a suggestion by Steve Deering; the unlikely destination port (Introduction, Concepts)
- G. Malkin, ["Traceroute Using an IP Option"](https://www.rfc-editor.org/rfc/rfc1393.html), RFC 1393, January 1993, §1: advantages and costs of the TTL method (Concepts, Part 2 fold)
- C. Pignataro and F. Gont, ["Formally Deprecating Some IPv4 Options"](https://www.rfc-editor.org/rfc/rfc6814.html), RFC 6814, November 2012: obsoletes RFC 1393 (Part 2 fold)
