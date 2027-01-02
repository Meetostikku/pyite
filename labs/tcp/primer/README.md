# TCP basics

## Introduction

**What TCP is.** Almost everything you do online rides on the Transmission Control Protocol (TCP): web pages, email,
file copies, software updates, and the Border Gateway Protocol (BGP) sessions between routers.

**The problem it solves.** The Internet Protocol (IP) underneath moves one packet at a time, best
effort, with no mechanisms for end-to-end reliability, flow control or sequencing (Request for
Comments (RFC) 791 §1.2). Any packet may be lost, reordered, duplicated or delayed. An application
wants the opposite: hand over a stream of bytes and know that the other end reads exactly those
bytes, in order, once each. TCP does that work in the two hosts at the ends of the path, not in the
routers between them. The first section, *What TCP promises*, explains the bargain.

**Where it came from.** TCP was first one protocol, designed by Robert Kahn and Vint Cerf and
published in May 1974, to join the ARPANET to other packet networks that promised no delivery. It
was later split into IP and TCP. IP and TCP were published as RFC 791 and RFC 793 in September 1981, and
the ARPANET's hosts switched over to them on January 1, 1983. The full story, and why the hosts and
not the networks had to make delivery reliable, is in *Why TCP exists: one network became many*,
inside the first section. TCP kept evolving over decades of use: in August 2022, RFC 9293 replaced
RFC 793 as the TCP specification (RFC 9293, Abstract). Two parts of TCP have older stories of their
own: `tcp-connections-sockets` tells who first handed out port numbers, and
`tcp-connections-handshake` where the three-way handshake came from.

**Where it's used today.** The web's Hypertext Transfer Protocol (HTTP) runs over TCP by default, on
port 80 (RFC 9112 §9). HTTP/2 carries many requests over fewer TCP connections, but its authors note
that it doesn't solve TCP's head-of-line blocking (RFC 9113 §1). HTTP/3 therefore moves to QUIC
(RFC 9114 §1), which is carried in User Datagram Protocol (UDP) datagrams (RFC 9000). Secure Shell
(SSH) normally listens on TCP port 22 (RFC 4253 §4.1), and BGP, the routing protocol between the
Internet's networks, listens on TCP port 179 (RFC 4271 §3).

**Where this lesson fits.** This module takes TCP apart in six lab series and a troubleshooting lab. This lesson comes first: the core mechanisms the labs then show you live, with no commands.
The first hands-on lab is `tcp-connections-sockets`. Two more readings come later in the module:
`tcp-reading-congestion` before the congestion-control labs, and `tcp-reading-performance` before
the labs on network conditions and troubleshooting.

## Before you start

This lesson assumes only two things from the basics labs: a network carries data in packets, each
with a source and a destination address, and a router holds packets in a queue while a link is busy.
Everything about TCP itself is explained here.

## What TCP promises

An application hands TCP a stream of bytes, as long as it likes, and TCP promises that the other end
reads **exactly those bytes, in the same order, once each**. If it can't, the application gets an
error, not corrupted or silently missing data.

Notice the word **stream**. TCP has no concept of "messages" or "records". If an application writes
100 bytes and then 200 bytes, TCP may send all 300 bytes in one **segment** (the piece of the stream, with
its TCP header, that travels in one packet), or split them into two segments of 150 bytes each. The
receiving application just reads a continuous flow of bytes, so any
protocol that needs message boundaries (such as Hypertext Transfer Protocol (HTTP) headers or
database queries) must mark them itself.

That reliable stream is remarkable because the network underneath promises nothing of the kind. The
Internet Protocol (IP) moves one packet at a time, best effort, and any packet may be:

- **lost**: a queue in a router was full, or a link had a burst of noise;
- **reordered**: two packets took different paths, or one waited longer in a queue;
- **duplicated**: a link layer resent a frame whose acknowledgment went missing;
- **delayed**: by anything from a fraction of a millisecond to several seconds.

Think of posting a book to a friend one page per envelope. Some envelopes go missing, some arrive in
the wrong order, and now and then one arrives twice. TCP is the system you and your friend agree on
so that your friend ends up with the whole book, in order, and you know when they have it.

```play
zoom: next
say: >-
  An application hands TCP a stream of bytes, as long as it likes. TCP promises that the application at the
  other end reads exactly those bytes, in the same order, once each. If it can't, the application gets an
  error, never corrupted or silently missing data. Notice the word stream: TCP has no idea of messages or
  records. If an application writes 100 bytes and then 200 bytes, TCP may send all 300 bytes in one segment,
  or split them into two segments of 150 bytes each. The receiving application just reads a continuous flow
  of bytes, so a protocol that needs message boundaries, such as the headers of the web's Hypertext Transfer
  Protocol, HTTP, must mark them itself. That reliable stream is remarkable, because the network underneath
  promises nothing of the kind. The Internet Protocol, IP, moves one packet at a time, best effort, and any
  packet may be lost, reordered, duplicated or delayed. Think of posting a book to a friend, one page per
  envelope. Some envelopes go missing, some arrive in the wrong order, and now and then one arrives twice.
  TCP is the system you and your friend agree on, so that your friend ends up with the whole book, in order,
  and you know when they have it.
mark: ["application writes:a stream of bytes", "application reads:the same bytes, in order", ~, "application writes:a stream of bytes", "TCP on the sender:cuts it into numbered segments", "application reads:the same bytes, in order", "IP network:may lose, reorder, duplicate, delay", ~, ~, ~, ["TCP on the sender:cuts it into numbered segments", "TCP on the receiver:puts them back in order, asks for gaps"]]
```

```mermaid
flowchart LR
  A["application writes:<br/>a stream of bytes"] --> T1["TCP on the sender:<br/>cuts it into numbered segments"]
  T1 --> N["IP network:<br/>may lose, reorder, duplicate, delay"]
  N --> T2["TCP on the receiver:<br/>puts them back in order, asks for gaps"]
  T2 --> B["application reads:<br/>the same bytes, in order"]
```

Step through the envelope idea on a tiny network: three segments, one lost in a full router queue,
and the receiver putting the stream back together.

```play
show: next
say: >-
  Here is the envelope idea on a tiny network: a sender, one router standing for the whole network, and a
  receiver. The application on the sender writes 3,000 bytes, and TCP cuts them into three segments, each
  labeled with the number of its first byte. The router's queue is full when the second segment arrives, so
  the router drops it. The receiver can hand bytes 1 to 1000 to its application, but it holds bytes 2001 to
  3000, because there is a gap before them. So it tells the sender that the next byte it needs is 1001. The
  sender still holds a copy of every byte nobody has acknowledged, so it resends bytes 1001 to 2000. This
  time the router's queue has room, and the missing segment fills the gap. The receiver's application now
  reads all 3,000 bytes, in order, once each. Finally, the receiver acknowledges everything it holds with ack
  3001. The sender can free its copies, and the receiver has the whole stream: 3,000 bytes, in order.
card: [0, 1, ~, ~, 2, ~, 3, ~, 4, ~]
mark: [[sender, the network, receiver], (none), ~, ["1–1000", handed to the app, "2001–3000", "held: gap before it"], (none), "resend 1001–2000", (none), [handed to the app, "1–1000", "1001–2000", "2001–3000"], (none), "3000 B in order"]
```

```show
title: One lost segment, and the stream still arrives whole
text: Step through TCP turning a lossy network back into an ordered stream of bytes.
simplifies: One router stands for the whole network, and the stream is only 3,000 bytes in three segments. Sequence numbers start at 1 here for easy reading; a real connection starts at a random number.
stage:
  nodes:
    client: {at: [40, 120], label: sender, kind: host}
    r1: {at: [270, 120], label: the network}
    server: {at: [500, 120], label: receiver, kind: host}
  links: [client-r1, r1-server]
tables:
  "server: receive buffer":
    columns: [bytes, state]
    rows: []
simulate:
  - caption: The application on client writes 3,000 bytes. TCP cuts them into three segments, each labeled with the number of its first byte, and sends all three. r1's queue is full when the second one arrives, so r1 drops it.
    send:
      - {path: [client, r1, server], label: "bytes 1–1000", color: "#e8590c"}
      - {path: [client, r1, server], label: "bytes 1001–2000", color: "#e8590c", at: 0.4, drop: queue full}
      - {path: [client, r1, server], label: "bytes 2001–3000", color: "#e8590c", at: 0.8}
    tables: {"server: receive buffer": {set: [["1–1000", handed to the app], ["2001–3000", "held: gap before it"]]}}
  - caption: server can hand bytes 1–1000 to its application, but not 2001–3000, because 1001–2000 are missing. It tells client the next byte it needs is 1001 and keeps the later bytes waiting.
    send:
      - {path: [server, r1, client], label: "ACK 1001", color: "#c2255c"}
    ports: {client:r1: {text: resend 1001–2000, tone: warn}}
  - caption: client still holds a copy of every byte nobody has acknowledged, so it resends 1001–2000. This time the queue has room.
    send:
      - {path: [client, r1, server], label: "bytes 1001–2000 (again)", color: "#e8590c"}
    ports: {client:r1: null}
    tables: {"server: receive buffer": {set: [["1001–2000", handed to the app], ["2001–3000", handed to the app]]}}
  - caption: The gap is filled, so server's application reads all 3,000 bytes in order, once each. server acknowledges everything with ACK 3001, and client can free its copies.
    send:
      - {path: [server, r1, client], label: "ACK 3001", color: "#c2255c"}
    ports: {server:r1: {text: 3000 B in order, tone: ok}}
```

```quiz
question: "client's application writes 100 bytes and then 200 bytes. What does server's application see?"
choices:
  - text: "Two reads, exactly 100 then 200 bytes, because TCP keeps each write as one message"
    why: "TCP has no messages. It may merge or split the writes into any segments it likes; only the order of the bytes is kept."
  - text: "300 bytes in order, possibly in one read, so the application must mark its own message boundaries"
    correct: true
    why: "TCP delivers a stream: the same bytes, in order, once each. Protocols such as HTTP mark where one message ends themselves."
  - text: "Whatever arrives first, possibly the 200 bytes before the 100"
    why: "Reordering happens in the network, but TCP puts the bytes back in order before the application reads them."
```

```quiz
question: "In the card, why does server hold bytes 2001–3000 instead of handing them to its application at once?"
choices:
  - text: "It is waiting for the application to ask for them"
    why: "The application reads whenever it likes; the problem is the gap, not the application."
  - text: "Bytes 1001–2000 are missing, and TCP promises the bytes in order"
    correct: true
    why: "Handing 2001–3000 over first would break the in-order promise, so they wait in the buffer until the gap is filled."
  - text: "It throws them away and asks for all of them again"
    why: "That would waste the network. The receiver keeps out-of-order bytes and asks only for what is missing."
```

### Why TCP exists: one network became many

That bargain, a reliable stream over a network that promises nothing, was not the first design. The
ARPANET (Advanced Research Projects Agency Network), the first big packet network, was built to deliver every packet itself. Its host protocol,
the Network Control Protocol (NCP), trusted it completely and had no error control of its own,
because the ARPANET was meant to be the only network there was.

Then, in the early 1970s, Robert Kahn set out to join the ARPANET to other packet networks, such as
packet radio on the ground and packet satellite links, each built its own way. His ground rules: no
network should need internal changes to join, delivery would be **best effort**, and the
**gateways** that joined the networks (today's routers) would keep no record of individual flows.
Under those rules NCP could not work. If a packet went missing anywhere on the way, NCP and the
programs using it would grind to a halt.

```play
zoom: next
say: >-
  That bargain, a reliable stream over a network that promises nothing, was not the first design. The
  ARPANET, the first big packet network, was built to deliver every packet itself. Its host protocol trusted
  it completely, and had no error control of its own, because the ARPANET was meant to be the only network
  there was. Then, in the early 1970s, Robert Kahn set out to join the ARPANET to other packet networks, such
  as packet radio on the ground and packet satellite links, each built its own way. His ground rules: no
  network should need internal changes to join, delivery would be best effort, and the gateways that joined
  the networks would keep no record of individual flows. Under those rules, the old host protocol could not
  work. If a packet went missing anywhere on the way, it, and the programs using it, would grind to a halt.
mark: [(none), "the ARPANET delivers every packet", "NCP in the hosts: no error control", "many networks, each built its own way", "best effort, gateways keep no record of flows", "one packet lost: NCP grinds to a halt", ~]
```

```mermaid
flowchart LR
  A["the ARPANET delivers every packet"] --> N["NCP in the hosts: no error control"]
  M["many networks, each built its own way"] --> B["best effort, gateways keep no record of flows"]
  B --> H["one packet lost: NCP grinds to a halt"]
```

```play
show: next
say: >-
  Here is a host on the ARPANET, a gateway, and a host on a packet radio network beyond it. The old host
  protocol trusts the ARPANET to deliver, so it keeps no copy of what it sends. Across the gateway, delivery
  is only best effort, and a packet is lost on the way. Nothing in the hosts can recover it, so the
  conversation stops. The new design puts recovery in the two hosts. The sender keeps a copy, the packet that
  doesn't arrive is resent from the source, and the receiver acknowledges it. In the end, the Internet
  Protocol carries each packet, best effort, through every network, and TCP in the two hosts recovers what is
  lost.
card: [{still: 0}, 1, 2, ~, 3, ~, 4]
mark: [[host A, ARPANET, gateway, host B], "NCP: no copies kept", radio net, "NCP halts", "TCP: keeps a copy", ~, ["IP: best effort", "TCP: recovers loss"]]
```

```show
title: From one reliable network to many best-effort ones
text: Step through why the hosts, not the networks, had to make delivery reliable.
simplifies: One gateway and one packet stand for the 1970s internet of many networks and hosts; the real protocols of the time are reduced to "keeps a copy" or not.
stage:
  nodes:
    hosta: {at: [40, 130], label: host A, kind: host}
    arpanet: {at: [260, 130], label: ARPANET}
    gw: {at: [480, 130], label: gateway}
    hostb: {at: [700, 130], label: host B, kind: host}
  links: [hosta-arpanet, arpanet-gw, {gw-hostb: radio net}]
simulate:
  - caption: host A's host protocol (NCP) trusts the ARPANET to deliver everything, so it keeps no copy of what it sends.
    send:
      - {path: [hosta, arpanet], label: data, color: "#e8590c"}
    ports: {hosta:arpanet: {text: "NCP: no copies kept", tone: warn}}
  - caption: Beyond the gateway, delivery is only best effort. A packet is lost on the way, and nothing in the hosts can recover it, so the conversation stops.
    send:
      - {path: [hosta, arpanet, gw, hostb], label: data, color: "#e8590c", drop: lost}
    ports: {hosta:arpanet: {text: "NCP halts", tone: bad}}
  - caption: The new design puts recovery in the hosts. host A keeps a copy and resends the lost packet from the source; host B acknowledges it.
    send:
      - {path: [hosta, arpanet, gw, hostb], label: resend, color: "#e8590c"}
      - {path: [hostb, gw, arpanet, hosta], label: ACK, color: "#c2255c", at: 0.6}
    ports: {hosta:arpanet: {text: "TCP: keeps a copy", tone: ok}}
  - caption: "In the end: IP carries each packet best effort through every network (RFC 791, 1981), and TCP in the two hosts recovers what is lost (RFC 793)."
    ports: {arpanet:gw: {text: "IP: best effort", tone: info}, hostb:gw: {text: "TCP: recovers loss", tone: ok}}
```

So Kahn, joined by Vint Cerf in the spring of 1973, designed a new protocol, published in May 1974
as a single protocol called TCP. **The hosts at the two ends, not the networks in between, make
delivery reliable: a packet that doesn't arrive is soon resent from the source.**

Later, packet
voice experiments showed that some losses are better left alone than resent, so TCP was split in
two. IP carries single packets, best effort, through every network; TCP keeps flow control and
recovery from lost packets; and the User Datagram Protocol (UDP) lets an application use IP
directly. The rest of this lesson, sequence numbers,
acknowledgments and resending, is how the two ends keep that bargain.

```play
zoom: next
say: >-
  So Kahn, joined by Vint Cerf in the spring of 1973, designed a new protocol, published in May 1974 as a
  single protocol called TCP. The hosts at the two ends, not the networks in between, make delivery reliable:
  a packet that doesn't arrive is soon resent from the source. Later, packet voice experiments showed that
  some losses are better left alone than resent, so TCP was split in two. IP carries single packets, best
  effort, through every network. TCP keeps flow control and recovery from lost packets, and the User Datagram
  Protocol, UDP, lets an application use IP directly. IP and TCP were published as RFC 791 and RFC 793 in
  September 1981, and the ARPANET's hosts switched over to them on January 1, 1983. The rest of this lesson,
  sequence numbers, acknowledgments and resending, is how the two ends keep that bargain.
mark: ["TCP, 1974: one protocol", "TCP in the hosts: resend from the source", "packet voice: some losses are better left alone", "IP: single packets, best effort", ["TCP in the hosts: resend from the source", "UDP: applications use IP directly"], "RFC 791 and RFC 793, September 1981", "TCP in the hosts: resend from the source"]
```

```mermaid
flowchart LR
  T["TCP, 1974: one protocol"] --> R["TCP in the hosts: resend from the source"]
  V["packet voice: some losses are better left alone"] --> I["IP: single packets, best effort"]
  V --> U["UDP: applications use IP directly"]
  I --> S["RFC 791 and RFC 793, September 1981"]
```

```quiz
question: "Why couldn't TCP leave reliable delivery to the networks underneath, as the ARPANET's first host protocol had?"
choices:
  - text: "The internet joined many networks, each built its own way, with best-effort delivery and gateways that kept no record of flows, so only the two hosts could notice and resend a lost packet"
    correct: true
    why: "Nothing in between promised delivery or remembered the conversation, so recovery had to live at the two ends."
  - text: "The ARPANET was switched off before TCP was designed"
    why: "The ARPANET was one of the networks TCP joined; its hosts moved to TCP/IP while it kept running."
  - text: "Resending from the hosts was faster than any network could deliver"
    why: "Speed wasn't the reason: the other networks gave no delivery promise to build on."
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
differ only in the client's port, and that is enough to keep them apart. It is like an apartment
building: the street address gets the letter to the building, and the apartment number gets it to the
right door.

```play
zoom: next
say: >-
  One computer runs many conversations at once: a browser with ten tabs, a mail client, a file copy in the
  background. IP delivers a packet to the right computer, but TCP must deliver it to the right program, and
  to the right conversation inside that program. It does that with ports, 16-bit numbers from 0 to 65535. A
  server program listens on a well-known port: web servers on 80 and 443, Secure Shell on 22, and BGP on 179.
  A client picks a free ephemeral port of its own for each new connection, usually a high number such as
  51734. Linux picks from 32768 to 60999 by default. So a TCP connection is uniquely named by four numbers,
  the 4-tuple: the client's IP address and port, and the server's IP address and port. It's like an apartment
  building: the street address gets the letter to the building, and the apartment number gets it to the
  right door.
mark: [(none), [192.168.1.10, 192.168.2.10], ["51734 (picked for this connection)", "443 (the web server listens here)"], "443 (the web server listens here)", "51734 (picked for this connection)", ~, [192.168.1.10, "51734 (picked for this connection)", 192.168.2.10, "443 (the web server listens here)"], [192.168.2.10, "443 (the web server listens here)"]]
```

| | Address | Port |
|---|---|---|
| client side | 192.168.1.10 | 51734 (picked for this connection) |
| server side | 192.168.2.10 | 443 (the web server listens here) |

Each connection has its own **socket** in the operating system kernel: a block of state holding its
sequence numbers, buffers, timers and congestion state. The server's listening socket stays open to
accept new callers; each accepted connection gets its own dedicated socket identified by all four
numbers.

A client opens a connection with the **three-way handshake**, three short segments sent before any
data. The client sends a **SYN** (synchronize), the server answers with a **SYN-ACK**, and the client
sends an **ACK** (acknowledgment). The next two sections explain the numbers these segments carry, and
"The life of a connection" walks through the exchange itself. The card below draws only the SYN.

```play
show: next
say: >-
  Each connection has its own socket in the operating system's kernel: a block of state holding its sequence
  numbers, buffers, timers and congestion state. Here the web server program opens one listening socket, on
  port 443. It waits for callers, and carries no conversation itself. Now tab 1 in the browser opens a
  connection, and the client's kernel picks a free ephemeral port, 51734, as the source port. The destination
  port is 443, and the server gives this connection its own new socket, named by all four numbers. Tab 2
  opens a second connection, to the same server and the same port. Only the source port differs, 51735, and
  that is enough for a new, separate socket. The listening socket stays open, to accept the next caller. Now
  the server answers tab 2, with data sent from port 443 back to the client. The reply's destination port is 51735, so the client's kernel finds the second
  socket, and the page goes to tab 2, not tab 1.
card: [0, 1, ~, 2, ~, 3, ~, ~, 4, ~]
mark: [(none), [listener, LISTEN, "*:*", listening 443], ~, (none), [tab 1, "192.168.1.10:51734"], (none), [tab 2, "192.168.1.10:51735"], [listener, LISTEN, "*:*"], (none), "socket :51735"]
```

```show
title: Two tabs, one server, kept apart by the client's port
text: Step through two connections from the same PC to the same web server.
simplifies: The handshakes are cut down to one SYN each, and the network is one router.
stage:
  nodes:
    client: {at: [40, 120], label: 192.168.1.10, kind: host}
    r1: {at: [270, 120], label: the network}
    server: {at: [500, 120], label: 192.168.2.10, kind: host}
  links: [client-r1, r1-server]
tables:
  "server: sockets":
    columns: [socket, local, remote, state]
    rows:
      - [listener, "192.168.2.10:443", "*:*", LISTEN]
simulate:
  - caption: The web server program opens one listening socket on port 443. It waits for callers and carries no conversation itself.
    ports: {server:r1: {text: listening 443, tone: info}}
  - caption: Tab 1 opens a connection. client's kernel picks a free ephemeral port, 51734, as the source port; the destination port is 443.
    send:
      - {path: [client, r1, server], label: "SYN 51734 → 443", color: "#1c7ed6"}
    tables: {"server: sockets": {set: [[tab 1, "192.168.2.10:443", "192.168.1.10:51734", ESTABLISHED]]}}
  - caption: Tab 2 opens a second connection to the same server and port. Only the source port differs, 51735, and that is enough for a new, separate socket.
    send:
      - {path: [client, r1, server], label: "SYN 51735 → 443", color: "#1c7ed6"}
    tables: {"server: sockets": {set: [[tab 2, "192.168.2.10:443", "192.168.1.10:51735", ESTABLISHED]]}}
  - caption: server answers tab 2. The reply's destination port is 51735, so client's kernel finds the second socket and the page goes to tab 2, not tab 1.
    send:
      - {path: [server, r1, client], label: "data 443 → 51735", color: "#c2255c"}
    ports: {client:r1: {text: socket :51735, tone: ok}}
```

```quiz
question: "server has 500 open connections to its web server on port 443. How many sockets does it hold for them?"
choices:
  - text: "One, the socket listening on port 443"
    why: "The listening socket only accepts new callers. Each accepted connection gets its own socket with its own buffers and sequence numbers."
  - text: "501: one listening socket plus one per connection, each named by its four numbers"
    correct: true
    why: "Every connection needs its own state, and the 4-tuple (both addresses and both ports) tells the kernel which socket a segment belongs to."
  - text: "500, because the listening socket turns into the first connection"
    why: "The listening socket stays open in LISTEN so new callers can still connect; it is never used for one conversation."
```

Well-known ports only work if everyone agrees on them. `tcp-connections-sockets` tells how the first
official list came about.

## Sequence numbers: counting bytes

TCP numbers every **byte** it sends, not every packet. Each segment carries the number of its first
byte, its **sequence number**. If a segment starting at byte 1,000 carries 500 bytes of data, it
covers bytes 1,000 through 1,499, and the next segment starts at 1,500.

```play
zoom: next
say: >-
  TCP numbers every byte it sends, not every packet. Each segment carries the number of its first byte, its
  sequence number. If a segment starting at byte 1,000 carries 500 bytes of data, it covers bytes 1,000
  through 1,499, and the next segment starts at 1,500. Counting bytes rather than packets has two big
  advantages. First, the receiver can put out-of-order segments back into the exact byte stream, and it spots
  a duplicate at once, because those byte numbers are already in its buffer. Second, a sender that has to
  resend can cut the same bytes into different segment sizes without confusing the receiver, for example when
  the path's packet size limit shrank.
mark: [(none), "segment: seq 1,000carries 500 bytes", ["covers bytes 1,000–1,499", "next segment:seq 1,500"], (none), "covers bytes 1,000–1,499", ~]
```

```mermaid
flowchart LR
  A["segment: seq 1,000<br/>carries 500 bytes"] --> R["covers bytes 1,000–1,499"]
  R --> B["next segment:<br/>seq 1,500"]
```


Counting bytes rather than packets has two big advantages. First, the receiver can put
out-of-order segments back into the exact byte stream. It spots a duplicate at once, because those
byte numbers are already in its buffer. Second, a sender that has to resend can cut the bytes into
different segment sizes without confusing the receiver, for example when the path's packet size
limit shrank.

Each connection starts its count at a random 32-bit number, the **Initial Sequence Number (ISN)**,
announced to the other side in the three-way handshake: the client's in its SYN, the server's in its
SYN-ACK. The random start does two jobs. Old stray segments from an
earlier connection on the same 4-tuple don't land inside the new connection's numbers, so they
aren't taken as valid data. And an attacker who can't see the traffic can't easily guess the
numbers to inject forged packets.

```play
zoom: next
say: >-
  Each connection starts its count at a random 32-bit number, the Initial Sequence Number, or ISN, agreed in
  the opening handshake. The random start does two jobs. First, old stray segments from an earlier connection on the same 4-tuple don't land inside the new
  connection's numbers, so they aren't taken as valid data. Second, an attacker who can't see the traffic
  can't easily guess the numbers to inject forged packets.
mark: [(none), ~, ["old stray segments from an earlier connection on the same 4-tuple", "don't land inside the new connection's numbers"], ["an attacker who can't see the traffic", "can't easily guess the numbers to inject forged packets"]]
```

| A random ISN means | so |
|---|---|
| old stray segments from an earlier connection on the same 4-tuple | don't land inside the new connection's numbers |
| an attacker who can't see the traffic | can't easily guess the numbers to inject forged packets |

<details class="deeper"><summary>Going deeper: how the ISN is chosen, and what happens when the counter wraps</summary>

**Choosing the ISN.** Early TCP stacks bumped a global counter, so an attacker who opened one
connection could predict the next ISN and forge a whole connection from a trusted address. Morris
described the attack in 1985, and it was widely exploited about ten years later (Request for Comments (RFC) 6528 §1).

RFC 6528 fixes it: ISN = M + F(local address, local
port, remote address, remote port, secret key), where M is a clock that ticks every 4 microseconds
and F is a keyed hash. Each 4-tuple gets its own unpredictable sequence space, yet a reconnect on the
same 4-tuple still starts above where the last one left off, because the clock has moved on. Linux
implements it in `secure_tcp_seq()`: a SipHash of the 4-tuple with a boot-time secret, plus a
nanosecond clock shifted right by 6 (a 64 ns tick).

**Sequence arithmetic is modulo 2³².** The counter is 32 bits, so after byte 4,294,967,295 comes 0.
Stacks never compare sequence numbers with a plain `<`; they subtract and look at the sign of the
32-bit result (Linux's `before()` and `after()` macros), which works as long as two numbers being
compared are less than 2³¹ apart. That is why the receive window can never exceed 2³⁰ bytes (1 GiB,
RFC 7323 §2.3): a bigger window could hold two segments whose numbers are ambiguous.

**Wrap time.** At 10 gigabits per second (Gbit/s) the 2³² bytes are used up in about 3.4 seconds,
far less than the two-minute Maximum Segment Lifetime (MSL) that RFC 9293 assumes a stray packet can
survive. An old segment delayed in a queue could then land inside the current window. The fix uses
the timestamps option: a segment whose timestamp
is older than the last one accepted is dropped, whatever its sequence number. That mechanism is
Protection Against Wrapped Sequence numbers (PAWS), RFC 7323 §5.

</details>

Two special control flags also consume one sequence number each, even though they carry no
application bytes: **SYN** (synchronize, to open) and **FIN** (finish, to close). Consuming a
sequence number ensures that SYN and FIN are acknowledged reliably, just like data bytes.

```play
show: next
say: >-
  Two special control flags also use up one sequence number each, though they carry no application bytes:
  syn, to synchronize, which opens a connection, and fin, to finish, which closes it. Using up a number means
  the syn and the fin are acknowledged reliably, just like data bytes. In this card, the handshake agreed the
  sender's ISN of 1000. The syn used up number 1000, so the first data byte is 1001. The sender sends two
  segments of 500 bytes, sequence number 1001 and sequence number 1501. Both wait in the router's queue. The
  second segment is forwarded first, because it took a shorter queue. The receiver sees sequence number 1501,
  and knows exactly where those bytes belong: bytes 1501 to 2000, with a gap before them. Then the first
  segment, sequence number 1001, finally arrives at the receiver. Its bytes, 1001 to 1500, fill the gap, and the stream from 1001 to 2000 is complete and in
  order. Now a link resends sequence number 1501 by mistake, and the copy travels on to the
  receiver. The receiver already holds bytes 1501 to 2000,
  so it recognizes the duplicate by its numbers, and throws it away.
card: [0, ~, ~, ~, 1, ~, 2, ~, 3, ~, 4, ~]
mark: [(none), ~, ~, ~, ~, two queued, (none), ["1501–2000", seq 1501], (none), ["1001–1500", seq 1001], (none), ["1501–2000", seq 1501, already have it]]
```

```show
title: Numbering bytes puts a shuffled stream back in order
text: Step through segments that arrive out of order and one that arrives twice.
simplifies: One router stands for the whole network; acknowledgments are left out to keep the picture on the numbers.
stage:
  nodes:
    client: {at: [40, 120], label: sender, kind: host}
    r1: {at: [270, 120], label: the network}
    server: {at: [500, 120], label: receiver, kind: host}
  links: [client-r1, r1-server]
tables:
  "server: receive buffer":
    columns: [bytes, from segment]
    rows: []
simulate:
  - caption: The handshake agreed client's ISN of 1000. The SYN used up number 1000, so the first data byte is 1001. client sends two segments of 500 bytes, seq 1001 and seq 1501.
    send:
      - {path: [client, r1], label: "seq 1001 · 500 B", color: "#e8590c"}
      - {path: [client, r1], label: "seq 1501 · 500 B", color: "#e8590c", at: 0.4}
    ports: {r1:client: {text: two queued, tone: info}}
  - caption: The second segment is forwarded first (it took a shorter queue). server sees seq 1501 and knows exactly where those bytes belong, bytes 1501–2000, with a gap before them.
    send:
      - {path: [r1, server], label: "seq 1501 · 500 B", color: "#e8590c"}
    ports: {r1:client: null}
    tables: {"server: receive buffer": {set: [["1501–2000", seq 1501]]}}
  - caption: The first segment arrives. Its bytes, 1001–1500, fill the gap, and the stream from 1001 to 2000 is complete and in order.
    send:
      - {path: [r1, server], label: "seq 1001 · 500 B", color: "#e8590c"}
    tables: {"server: receive buffer": {set: [["1001–1500", seq 1001]]}}
  - caption: A link resends seq 1501 by mistake. server already holds bytes 1501–2000, so it recognizes the duplicate by its numbers and discards it.
    send:
      - {path: [client, r1, server], label: "seq 1501 (duplicate)", color: "#e8590c", drop: already have it}
```

```quiz
question: "A segment has sequence number 4001 and carries 1,000 bytes. What sequence number does the next segment carry?"
choices:
  - text: "4002, one more than this segment"
    why: "That would count packets. TCP counts bytes, so the next segment starts after the 1,000 bytes this one carries."
  - text: "5001"
    correct: true
    why: "This segment covers bytes 4001 to 5000, so the next byte to send is 5001."
  - text: "5000"
    why: "5000 is this segment's last byte; the next segment starts at the byte after it."
```

```quiz
question: "The handshake picked an ISN of 1000 for client. Why is client's first data byte numbered 1001, not 1000?"
choices:
  - text: "Byte numbers always start at 1 above the ISN by convention, for no deeper reason"
    why: "There is a reason: the SYN itself consumes one sequence number."
  - text: "The SYN consumed number 1000, so it can be acknowledged reliably like data"
    correct: true
    why: "SYN and FIN each use one sequence number. That way an ACK of 1001 clearly says the SYN arrived."
  - text: "The receiver skips one number to detect duplicates"
    why: "Duplicates are found by comparing byte numbers with what is already held, not by a skipped number."
```

## Acknowledgments: "I have everything up to here"

The receiver tells the sender how far it has got with an **acknowledgment (ACK)**: the sequence
number of the **next** byte it expects. Saying "ACK 1,500" means "I have every byte up to 1,499 in
order; send me 1,500 next."

Because TCP is **full-duplex**, both directions run independently at the same time. The client has
its own sequence number space for bytes going to the server, and the server has a separate sequence
number space for bytes coming back. A single segment going from server to client can carry server
data *and* an ACK for the client's bytes at the same time (**piggybacking**).

Suppose the client's ISN is 1,000 and the server's ISN is 5,000:

```play
zoom: next
say: >-
  The receiver tells the sender how far it has got with an acknowledgment, an ack: the sequence number of the
  next byte it expects. Saying ack 1,500 means: I have every byte up to 1,499, in order, so send me 1,500 next.
  TCP is full-duplex, so both directions run independently, at the same time. The client has its own
  sequence numbers for bytes going to the server, and the server has a separate set for bytes coming back.
  Suppose the client's starting number is 1,000, and the server's is 5,000. In segment 1, the client's syn
  uses up number 1000. In segment 2, the server's syn-ack uses up 5000, and acknowledges 1001, the next number
  it expects. In segment 3, the client's ack expects 5001, and the handshake is complete. Segment 4 carries 500
  bytes of request, bytes 1001 to 1500. Segment 5 carries 1,200 bytes of reply from the server, and the same
  segment acknowledges the request with ack 1501. That's piggybacking: server data and an ack for the
  client's bytes, in one segment. Segment 6 is the client's ack 6201, for the 1,200-byte reply. Notice that
  acks are cumulative: one ack covers every byte before it. If segment 4 had been followed at once by another
  500-byte segment, bytes 1501 to 2000, a single ack 2001 would acknowledge both. So a lost ack does no harm,
  as long as a later ack arrives.
mark: [(none), ~, ["client → server", "server → client"], ~, ["1000", "5000"], ["1", "1000", "SYN (consumes 1000)"], ["2", "5000", "1001", "SYN-ACK (consumes 5000, expects 1001)"], ["3", "5001", "ACK (expects 5001; handshake complete)"], ["4", "500", "500 bytes of request (1001–1500)"], ["5", "1200", "1501", "1,200 bytes of reply, plus ACK for request"], ~, ["6", "6201", "ACK for the 1,200-byte reply"], (none), ["4", "500", "500 bytes of request (1001–1500)"], (none)]
```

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
ACK**. Modern TCP also attaches **Selective Acknowledgment (SACK)** blocks to those ACKs, listing
the exact byte ranges it *did* receive beyond the gap, so the sender can resend only the missing
holes instead of guessing.

```play
zoom: next
say: >-
  When a segment is lost, the receiver keeps getting later segments, but it can't move its cumulative ack past
  the gap. Say the receiver holds bytes 1001 to 1500 and 2001 to 2500, and bytes 1501 to 2000 were lost. Each
  out-of-order segment makes it repeat the same ack number, here ack 1501: a duplicate ack. Modern TCP also
  attaches Selective Acknowledgment blocks to those acks, listing the exact byte ranges it did
  receive beyond the gap: here, bytes 2001 to 2500. So the sender can resend only the missing hole, instead
  of guessing.
mark: [(none), ["bytes 1001–1500", "bytes 1501–2000 (lost)", "bytes 2001–2500"], "ACK 1501 again (duplicate), SACK 2001–2500", ~, "bytes 1501–2000 (lost)"]
```

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C->>S: bytes 1001–1500
  S->>C: ACK 1501
  C-xS: bytes 1501–2000 (lost)
  C->>S: bytes 2001–2500
  S->>C: ACK 1501 again (duplicate), SACK 2001–2500
```

<details class="deeper"><summary>Going deeper: when a receiver sends its ACKs (delayed ACK)</summary>

A receiver doesn't have to acknowledge each segment the instant it arrives. Waiting a little lets
one ACK cover two segments, and lets the ACK ride on a reply the application is about to send. The
rules (RFC 9293 §3.8.6.3, from RFC 1122 §4.2.3.2, and RFC 5681 §4.2):

- an ACK MUST NOT be delayed more than 0.5 seconds;
- there SHOULD be an ACK for at least every second full-sized segment;
- an out-of-order segment, or one that fills a gap, SHOULD be acknowledged at once. That immediate
  repeat is the duplicate ACK the sender counts.

Linux delays an ACK for between 40 ms and 200 ms (`TCP_DELACK_MIN` and `TCP_DELACK_MAX`), adapting to
the measured round-trip time (RTT). At the start of a connection, and after it sees a burst of out-of-order data, it
switches to **quick-ACK mode** and acknowledges every segment, so slow start on the peer isn't held
back. An application can ask for the same with the `TCP_QUICKACK` socket option. A delayed ACK
combined with the sender's Nagle algorithm can stall small request/response exchanges by up to the
delay: the Nagle lab in this module shows it live.

</details>

The table uses round numbers. The card below plays the same pattern with the real numbers of a small
web fetch, the capture in Seen in a running lab, one segment per step.

```play
show: next
say: >-
  The card plays the same pattern with the real numbers of a small web fetch, from the capture at the end of
  this lesson, one segment per step. In segment 1, the client opens with a syn, and its random starting
  number, 887250379, is used up by the syn. So the next number the client will send is 887250380. In segment
  2, the server answers with its own random starting number, 2580427303, and with ack 887250380, the next
  number it expects from the client. So the server will send 2580427304 next. In segment 3, the client
  acknowledges with ack 2580427304, and neither counter has moved past a data byte yet. In segment 4, the
  client sends its 76-byte GET request, bytes 887250380 to 887250455. So the client's next byte is now
  887250456. In segment 5, the server acknowledges all 76 bytes with ack 887250456, and sends no data of its
  own. In segment 6, the server sends 186 bytes of reply, bytes 2580427304 to 2580427489, and the same segment
  still says ack 887250456. So the server's next byte is 2580427490. In segment 7, the client acknowledges the
  reply with ack 2580427490. Each direction has kept its own count throughout.
card: [0, 1, ~, 2, ~, 3, 4, ~, 5, 6, ~, 7, ~]
mark: [["client (starts 887250379)", "server (starts 2580427303)"], (none), "887250380", "887250380", "2580427304", "2580427304", (none), "887250456", "887250456", "887250456", "2580427490", "2580427490", ["887250456", "2580427490"]]
```

```show
title: Two byte counters, one in each direction
text: Step through the first seven segments of the real capture in Seen in a running lab, a small web fetch.
simplifies: The routers between the two hosts are left out, and only the sequence and acknowledgment fields are drawn.
scene:
  - type: ladder
    parties: [client, server]
    from: "tcp-connections-handshake, curl to port 80, tcpdump -S on client (this lesson's capture)"
  - type: table
tables:
  "next byte expected":
    columns: [side, sends next, expects next (ack)]
    rows:
      - [client (starts 887250379), "887250379", "-"]
      - [server (starts 2580427303), "2580427303", "-"]
simulate:
  - caption: Segment 1. client opens with a SYN. Its random starting number is 887250379, and the SYN uses that number up.
    send: [{from: client, to: server, label: "open (SYN) seq 887250379", pdu: {proto: TCP SYN, Seq: "887250379", Len: "0 (SYN counts 1)"}}]
    tables: {"next byte expected": {set: [[client (starts 887250379), "887250380", "-"]]}}
  - caption: Segment 2. server answers with its own random number, 2580427303, and ack 887250380, the next number it expects from client.
    send: [{from: server, to: client, label: "reply (SYN-ACK) ack 887250380", pdu: {proto: TCP SYN-ACK, Seq: "2580427303", Ack: "887250380"}, new: [Ack]}]
    tables: {"next byte expected": {set: [[server (starts 2580427303), "2580427304", "887250380"]]}}
  - caption: Segment 3. client acknowledges with ack 2580427304. Neither counter has moved past a data byte yet.
    send: [{from: client, to: server, label: "got it (ACK) ack 2580427304", pdu: {proto: TCP ACK, Ack: "2580427304"}}]
    tables: {"next byte expected": {set: [[client (starts 887250379), "887250380", "2580427304"]]}}
  - caption: Segment 4. client sends its 76-byte GET, bytes 887250380 to 887250455.
    send: [{from: client, to: server, label: "seq 887250380:887250456, 76 B", pdu: {proto: TCP data, Seq: "887250380:887250456", Len: "76", Data: GET / HTTP/1.1}}]
    tables: {"next byte expected": {set: [[client (starts 887250379), "887250456", "2580427304"]]}}
  - caption: Segment 5. server acknowledges all 76 bytes, ack 887250456, with no data of its own.
    send: [{from: server, to: client, label: "got 76 B (ack 887250456)", pdu: {proto: TCP ACK, Ack: "887250456"}}]
    tables: {"next byte expected": {set: [[server (starts 2580427303), "2580427304", "887250456"]]}}
  - caption: Segment 6. server sends 186 bytes of reply, bytes 2580427304 to 2580427489. The same segment still says ack 887250456.
    send: [{from: server, to: client, label: "seq 2580427304:2580427490, 186 B", pdu: {proto: TCP data, Seq: "2580427304:2580427490", Ack: "887250456", Len: "186"}, new: [Seq]}]
    tables: {"next byte expected": {set: [[server (starts 2580427303), "2580427490", "887250456"]]}}
  - caption: Segment 7. client acknowledges the reply with ack 2580427490. Each direction has kept its own count throughout.
    send: [{from: client, to: server, label: "got 186 B (ack 2580427490)", pdu: {proto: TCP ACK, Ack: "2580427490"}}]
    tables: {"next byte expected": {set: [[client (starts 887250379), "887250456", "2580427490"]]}}
```

```quiz
question: "server's segment 5 carries 1,200 bytes of reply and `ack 1501`. What is that ack number saying?"
choices:
  - text: "That server's reply starts at byte 1501"
    why: "The reply's own position is its sequence number, 5001. The ack number is about the other direction."
  - text: "That server has every byte of client's stream up to 1500 and wants 1501 next"
    correct: true
    why: "An ACK always names the next byte expected from the peer. Putting it on a data segment saves sending a separate ACK."
  - text: "That 1,501 bytes have been sent so far in both directions together"
    why: "The two directions have separate counters; an ACK never adds them."
```

```quiz
question: "server holds client's bytes 1001–1500 and 2001–2500; bytes 1501–2000 were lost. What ACK does server send?"
choices:
  - text: "ACK 2501, because it has received data up to 2500"
    why: "A cumulative ACK can't skip a gap: 2501 would claim bytes 1501–2000 arrived."
  - text: "ACK 1501, with a SACK block for 2001–2500"
    correct: true
    why: "The cumulative ACK stops at the gap, and Selective Acknowledgment (SACK) tells client exactly which later bytes it already holds."
  - text: "No ACK until the gap is filled"
    why: "The receiver answers every out-of-order segment at once with a duplicate ACK: that repeat is the sender's clue that something was lost."
```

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
42 went missing. Modern stacks also add **Recent Acknowledgment with Tail Loss Probe (RACK-TLP)**.
It detects loss by elapsed time rather than only by counting three duplicates. It also sends a
quick probe when the very last segment of a burst goes missing.

<details class="deeper"><summary>Going deeper: the RTO formula, and how Linux bends it</summary>

RFC 6298 defines how a sender turns RTT samples into a timeout. It keeps two running numbers: a
**smoothed RTT**, a moving average, and an **RTT variation**, how much the samples
wander. The names are smoothed round-trip time (SRTT) and round-trip time variation (RTTVAR).

1. Before any sample: RTO = 1 second (§2.1; it was 3 seconds before 2011).
2. First sample R: SRTT = R, RTTVAR = R/2.
3. Each later sample R': RTTVAR = ¾·RTTVAR + ¼·|SRTT − R'|, then SRTT = ⅞·SRTT + ⅛·R'.
4. RTO = SRTT + max(G, 4·RTTVAR), where G is the clock granularity, and at least 1 second (§2.4).

Worked example: the first sample is 40 ms, so SRTT = 40, RTTVAR = 20, RTO = 40 + 80 = 120 ms, which
the RFC would round up to 1 second. **Karn's algorithm** (§3) forbids taking a sample from a resent
segment, because you can't tell which copy the ACK answers. Timestamps remove that ambiguity, since
the ACK echoes the exact copy's TSval.

Linux departs from the RFC in two places: the floor is 200 ms (`TCP_RTO_MIN`), not 1 second, and it
applies the floor to the variation term, so RTO ≈ SRTT + max(4·RTTVAR, 200 ms). That is the "RTT plus
200 ms" you'll measure in the reliability labs. The ceiling is 120 seconds (`TCP_RTO_MAX`).

An established connection gives up after `net.ipv4.tcp_retries2` = 15 timeouts, at least 924.6
seconds (about 15 minutes). A connecting SYN is different on this lab's kernel (6.8): it first
resends `tcp_syn_linear_timeouts` = 4 times at a steady 1 second, then `tcp_syn_retries` = 6 more
times with doubling waits, so it gives up about 131 seconds after the first try
(1 + 1 + 1 + 1 + 1 + 2 + 4 + 8 + 16 + 32 + 64).

</details>

```play
show: next
think: 4
wait: 1
say: >-
  The sender keeps a copy of every byte it has sent until an ack covers it, and it resends missing data in
  two ways. The first is a timer. TCP keeps measuring the path's round-trip time, the RTT, and computes a
  retransmission timeout, the RTO, slightly above it, padded for jitter. Here the RTT is 40 milliseconds, and
  Linux's RTO is about the RTT plus 200 milliseconds, so 240 milliseconds. If no ack arrives before the RTO
  expires, TCP assumes the oldest unacknowledged segment was lost, and resends it. The second way is quicker:
  duplicate acks. Watch the quick way first: the sender sends segments 2, 3, 4 and 5, counted by segment here
  instead of by byte. Segment 2 is lost, but 3, 4 and 5 get through. Each out-of-order segment makes the
  receiver repeat its ack for segment 2, the first thing it is missing. Three identical repeats are the clue.
  Why does the sender wait for three duplicate acks, rather than resending on the first one?
card: [0, ~, ~, ~, ~, ~, 1, ~, 2, ~, ~]
mark: [(none), [RTO, 240 ms], ~, ~, ~, [duplicate ACKs, "0"], (none), ~, ~, [duplicate ACKs, "3"], ~]
```

```show
title: Three duplicate ACKs, or a timer
text: Step through both ways a sender finds a loss, the quick one first.
simplifies: One router stands for the network and segments are counted 1 to 6 instead of by byte. Round-trip time (RTT) 40 ms; Linux's retransmission timeout (RTO) is about RTT plus 200 ms, so 240 ms here.
stage:
  nodes:
    client: {at: [40, 120], label: sender, kind: host}
    r1: {at: [270, 120], label: the network}
    server: {at: [500, 120], label: receiver, kind: host}
  links: [client-r1, r1-server]
tables:
  "client: retransmission":
    columns: [item, value]
    rows:
      - [RTO, 240 ms]
      - [duplicate ACKs, "0"]
simulate:
  - caption: client sends segments 2, 3, 4 and 5. Segment 2 is lost; 3, 4 and 5 get through.
    send:
      - {path: [client, r1, server], label: seg 2, color: "#e8590c", drop: lost}
      - {path: [client, r1, server], label: seg 3, color: "#e8590c", at: 0.3}
      - {path: [client, r1, server], label: seg 4, color: "#e8590c", at: 0.6}
      - {path: [client, r1, server], label: seg 5, color: "#e8590c", at: 0.9}
  - caption: Each out-of-order segment makes server repeat its ACK for segment 2, the first thing it is missing. Three identical repeats are the clue.
    send:
      - {path: [server, r1, client], label: "ACK seg 2 (dup)", color: "#c2255c"}
      - {path: [server, r1, client], label: "ACK seg 2 (dup)", color: "#c2255c", at: 0.3}
      - {path: [server, r1, client], label: "ACK seg 2 (dup)", color: "#c2255c", at: 0.6}
    tables: {"client: retransmission": {set: [[duplicate ACKs, "3"]]}}
  - caption: Fast retransmit. client resends segment 2 at once, without waiting the 240 ms timer, and server acknowledges everything up to segment 5.
    send:
      - {path: [client, r1, server], label: seg 2 (fast resend), color: "#e8590c"}
      - {path: [server, r1, client], label: ACK seg 6, color: "#c2255c", at: 0.9}
    tables: {"client: retransmission": {set: [[duplicate ACKs, "0"]]}}
  - caption: Now the last segment of a burst, segment 6, is lost. Nothing follows it, so no duplicate ACKs come back and there is no clue.
    send:
      - {path: [client, r1, server], label: seg 6, color: "#e8590c", drop: lost}
    ports: {client:r1: {text: RTO running, tone: warn}}
  - caption: After 240 ms the RTO expires. client resends segment 6 and doubles the RTO, in case the path is overloaded. RACK-TLP would have sent a probe sooner.
    send:
      - {path: [client, r1, server], label: seg 6 (timeout resend), color: "#e8590c"}
      - {path: [server, r1, client], label: ACK seg 7, color: "#c2255c", at: 0.9}
    ports: {client:r1: null}
    tables: {"client: retransmission": {set: [[RTO, 480 ms then back to 240]]}}
```

```play
show: "Three duplicate ACKs, or a timer"
say: >-
  Because one duplicate can come from segments that were merely reordered, and three in a row make a real
  loss much more likely. Three duplicate acks in a row are a strong clue that one segment was dropped while
  later segments got through. It's like your friend with the book, who says: I've got up to page 41, each
  time a page arrives. Pages 43, 44 and 45 turn up, and each time they still say: up to page 41. You don't
  wait a week to guess that page 42 went missing. So the sender resends segment 2 at once, without waiting
  for the 240-millisecond timer: that's fast retransmit. The receiver now has every segment up to 5, so its
  ack asks for segment 6, and the duplicate count is back to zero. Now the last segment of a burst, segment
  6, is lost. Nothing follows it, so no duplicate acks come back, and there's no clue at all. This is where
  modern stacks add Recent Acknowledgment with Tail Loss Probe. It detects loss by elapsed time, rather than
  only by counting three duplicates, and it sends a quick probe when the very last segment of a burst goes
  missing, like segment 6 here. Without it, the sender's RTO keeps running, and after 240 milliseconds it
  expires. The sender resends segment 6, and doubles its RTO, in case the path is overloaded. Each
  consecutive timeout doubles the RTO again, so a sender doesn't hammer a dead or overloaded link: here it's
  480 milliseconds, then back to 240.
card: [{still: 2}, ~, ~, ~, ~, 3, ~, 4, ~, ~, ~, ~, 5, ~]
mark: [[duplicate ACKs, "3"], ~, ~, ~, ~, (none), [duplicate ACKs, "0"], (none), RTO running, ~, ~, ~, (none), [RTO, 480 ms then back to 240]]
```

```quiz
question: "Why does a sender wait for three duplicate ACKs before a fast retransmit, rather than resending on the first one?"
choices:
  - text: "One duplicate can come from segments that were merely reordered, so three makes a real loss much more likely"
    correct: true
    why: "A segment that is only slightly late causes one or two duplicates and then arrives; three in a row rarely happens without a loss."
  - text: "The receiver only sends every third ACK"
    why: "The receiver repeats its ACK for every out-of-order segment; the threshold is the sender's choice."
  - text: "The sender has to wait for the RTO first anyway"
    why: "Fast retransmit exists precisely to resend before the RTO expires."
```

```quiz
question: "The very last segment of a web page is lost. Why can't fast retransmit rescue it?"
choices:
  - text: "No later segments arrive, so the receiver never sends duplicate ACKs"
    correct: true
    why: "Duplicate ACKs are triggered by segments arriving after the gap. With nothing after it, only a timer (or RACK-TLP's probe) can notice."
  - text: "The last segment has the FIN flag, which is never retransmitted"
    why: "A FIN consumes a sequence number exactly so that it is acknowledged and resent like data."
  - text: "The receiver acknowledges the last segment even when it is missing"
    why: "An ACK only covers bytes that arrived; claiming missing bytes would break the stream."
```

**Why the timer watches the wobble, not just the average.** The 1981 specification suggested
multiplying the average round trip by a fixed factor of 1.3 to 2. In 1988 Van Jacobson and Michael
Karels showed that a factor of 2 copes only until a path is about 30% loaded. Past that, round trips
vary so much that the sender resends packets that are merely late, adding load to a network already
in trouble ([Jacobson and Karels, 1988](https://ee.lbl.gov/papers/congavoid.pdf)). Measuring the
variation as well is their fix, and it is the formula in the fold above.

## The receive window: don't overfill my inbox

Arriving bytes sit in the receiver's socket buffer until the application reads them. If the
application is busy or writing to a slow disk, that buffer fills up. Every ACK therefore carries a
**receive window (rwnd)**: the exact number of free bytes the receiver can still accept.

The sender may never have more unacknowledged bytes in flight than the receive window allows. When
the buffer fills completely, the receiver advertises a **zero window** (`win 0`). The sender stops
sending data, but the connection stays open. Now and then it sends a tiny **window probe**, driven
by its **persist timer**, to ask whether room has opened up. That way a lost window update can
never leave both sides waiting forever.

This is **flow control**: it protects the *receiver*. The window field in the base TCP header is
only 16 bits wide. On its own it can say at most 65,535 bytes, just under 64 kilobytes (KB). On
fast, long-distance paths, 64 KB is far too small to keep the pipe full. So an option agreed in the
handshake, **window scaling**, multiplies the 16-bit field by a power of two. The multiplier goes up
to 2¹⁴ = 16,384, which allows windows up to 1 gigabyte (GB).

```play
show: next
say: >-
  Arriving bytes sit in the receiver's socket buffer until the application reads them. If the application is
  busy, or writing to a slow disk, that buffer fills up. So every ack carries a receive window: the exact
  number of free bytes the receiver can still accept. Here the buffer is a tiny 4,000 bytes, so it fills in a
  few segments. The receiver's application is busy writing to a slow disk, and stops reading. The sender sends
  2,000 bytes, and the receiver acknowledges them, advertising what is left: win 2000. Now 2,000 bytes wait
  for the application, and 2,000 are free. The sender may never have more unacknowledged bytes in flight than
  the receive window allows, so it sends exactly 2,000 bytes more. The buffer is now full, so the receiver's
  ack says win 0: a zero window. The sender stops sending data, but the connection stays open. Now and then
  it sends a tiny window probe, driven by its persist timer, to ask whether room has opened up. The answer is
  still win 0. Then the receiver's application catches up, and reads all 4,000 bytes, so the receiver sends a
  window update: win 4000. The sender can carry on. If that update had been lost, neither side would ever
  speak again without the probe: the next probe would get win 4000, and the transfer would go on. So a lost
  window update can never leave both sides waiting forever. This is flow control, and it protects the
  receiver.
card: [0, ~, ~, ~, ~, 1, ~, 2, ~, ~, 3, ~, 4, ~, 5, ~, ~]
mark: [[waiting for the app, "0"], ~, [free (the window), "4000"], ~, (none), "2000", [waiting for the app, free (the window), "2000"], (none), [waiting for the app, "4000", free (the window), "0", stopped · win 0], stopped · win 0, (none), ~, (none), [sending · win 4000, waiting for the app, "0", free (the window), "4000"], (none), ~, ~]
```

```show
title: A full inbox closes the window
text: Step through a busy receiver filling its buffer, a zero window and the probe that reopens it.
simplifies: One router stands for the network, and the buffer is a tiny 4,000 bytes so it fills in a few segments.
stage:
  nodes:
    client: {at: [40, 120], label: sender, kind: host}
    r1: {at: [270, 120], label: the network}
    server: {at: [500, 120], label: receiver, kind: host}
  links: [client-r1, r1-server]
tables:
  "server: socket buffer":
    columns: [item, bytes]
    rows:
      - [waiting for the app, "0"]
      - [free (the window), "4000"]
simulate:
  - caption: server's application is busy writing to a slow disk and stops reading. client sends 2,000 bytes; server acknowledges them and advertises what is left, win 2000.
    send:
      - {path: [client, r1, server], label: "2000 B", color: "#e8590c"}
      - {path: [server, r1, client], label: "ACK win 2000", color: "#c2255c", at: 0.9}
    tables: {"server: socket buffer": {set: [[waiting for the app, "2000"], [free (the window), "2000"]]}}
  - caption: client sends exactly the 2,000 bytes the window allows. The buffer is now full, so server's ACK says win 0.
    send:
      - {path: [client, r1, server], label: "2000 B", color: "#e8590c"}
      - {path: [server, r1, client], label: "ACK win 0", color: "#c2255c", at: 0.9}
    ports: {client:r1: {text: stopped · win 0, tone: warn}}
    tables: {"server: socket buffer": {set: [[waiting for the app, "4000"], [free (the window), "0"]]}}
  - caption: client stops sending data, but the connection stays open. Its persist timer fires and it sends a tiny window probe; the answer is still win 0.
    send:
      - {path: [client, r1, server], label: window probe, color: "#1c7ed6"}
      - {path: [server, r1, client], label: "ACK win 0", color: "#c2255c", at: 0.9}
  - caption: server's application catches up and reads all 4,000 bytes. server sends a window update, win 4000.
    send:
      - {path: [server, r1, client], label: "window update win 4000", color: "#c2255c"}
    ports: {client:r1: {text: sending · win 4000, tone: ok}}
    tables: {"server: socket buffer": {set: [[waiting for the app, "0"], [free (the window), "4000"]]}}
  - caption: If that update had been lost, neither side would ever speak again without the probe. The next probe would get win 4000 and the transfer would go on.
    send:
      - {path: [client, r1, server], label: "2000 B", color: "#e8590c"}
```

```play
zoom: next
say: >-
  The window field in the base TCP header is only 16 bits wide. On its own, it can say at most 65,535 bytes,
  just under 64 kilobytes. On fast, long-distance paths, 64 kilobytes is far too small to keep the pipe full.
  So an option agreed in the handshake, window scaling, multiplies the 16-bit field by a power of two. The
  multiplier goes up to 2 to the 14th, which is 16,384, and that allows windows up to 1 gigabyte.
mark: [["the 16-bit window field on its own", "at most 65,535 bytes, just under 64 KB"], ~, ~, ["with window scaling (the 16-bit field × a power of two)", "multiplier up to 2¹⁴ = 16,384: windows up to 1 GB"], ["with window scaling (the 16-bit field × a power of two)", "multiplier up to 2¹⁴ = 16,384: windows up to 1 GB"]]
```

| Window | Biggest it can say |
|---|---|
| the 16-bit window field on its own | at most 65,535 bytes, just under 64 KB |
| with window scaling (the 16-bit field × a power of two) | multiplier up to 2¹⁴ = 16,384: windows up to 1 GB |

```quiz
question: "server advertises `win 0`. What does client do?"
choices:
  - text: "Closes the connection, because the receiver can't take any more"
    why: "A zero window is a normal pause, not an error. The connection stays ESTABLISHED."
  - text: "Stops sending data and sends small window probes until the window opens"
    correct: true
    why: "The persist timer drives the probes, so a lost window update can't leave both sides waiting forever."
  - text: "Halves its congestion window, because the network is congested"
    why: "A zero window says the receiving application is slow, not the network; that is flow control, not congestion control."
```

## The congestion window: don't overfill the road

The receive window protects the receiver, not the routers in between. A router's queue can overflow
even when the receiver has megabytes of free buffer. So the sender maintains a second limit of its
own, the **congestion window (cwnd)**, and caps its bytes in flight at the **smaller** of `rwnd`
and `cwnd`.

Nobody tells the sender how fast the network is. It learns by probing. It starts with a small
initial window and grows `cwnd` quickly as ACKs return (**slow start**), then grows it more
carefully, and cuts `cwnd` when packets are lost or marked as congested.

The rules for growing and cutting `cwnd` are the **congestion control** algorithm (such as Reno,
CUBIC or Bottleneck Bandwidth and Round-trip propagation time (BBR)). That has its own reading lesson
and lab series later in this module.

```play
zoom: next
say: >-
  The receive window protects the receiver, not the routers in between. A router's queue can overflow even
  when the receiver has megabytes of free buffer. So the sender keeps a second limit of its own, the
  congestion window, and caps its bytes in flight at the smaller of the two windows. Nobody tells the sender
  how fast the network is. It learns by probing: it starts with a small initial window, called slow start,
  grows its congestion window as acks return, and cuts it when packets are lost, or marked as congested. The
  rules for growing and cutting it are the congestion control algorithm, such as Reno, Cubic or BBR, and they
  have their own reading lesson and lab series later in this module.
mark: ["receive window (rwnd):room at the receiver", ~, ["congestion window (cwnd):what the network can carry", "send at mostmin(rwnd, cwnd)", bytes in flight], (none), "congestion window (cwnd):what the network can carry", ~]
```

```mermaid
flowchart LR
  R["receive window (rwnd):<br/>room at the receiver"] --> M{"send at most<br/>min(rwnd, cwnd)"}
  C["congestion window (cwnd):<br/>what the network can carry"] --> M
  M --> S["bytes in flight"]
```

```play
show: next
say: >-
  Here the windows are counted in segments, not bytes, and many round trips are folded into each step. The
  receiver offers 40 segments, and the sender's congestion window starts at 10. In slow start, the sender
  sends 10 segments, far below the receiver's 40, so the congestion window is the limit. All 10 are
  acknowledged, so the sender doubles its congestion window to 20, and sends 20 segments in the next round
  trip. Now 20 segments are in flight. At 30 segments, the router's queue overflows, and one segment is
  dropped. The sender reads that as congestion, and cuts its congestion window, here to half: 15 segments.
  Later the network is quiet, and the congestion window grows to 60, but the receiver's application is slow,
  and the receive window shrinks to 8. Now the receiver is the limit: only 8 segments are in flight, and a
  faster network would not help.
card: [0, ~, 1, 2, ~, 3, ~, 4, ~]
mark: [(none), [rwnd (receiver), "40", cwnd (network), "10"], [cwnd (network), "10", in flight = min, cwnd-limited, "40"], (none), [cwnd (network), "20", in flight = min], (none), [cwnd (network), "15", in flight = min, queue full], (none), [rwnd (receiver), "8", in flight = min, "60", rwnd-limited]]
```

```show
title: In flight is capped by the smaller window
text: Step through a sender growing its congestion window until a loss, then hitting the receive window.
simplifies: Windows are counted in segments, not bytes, and many round trips are folded into each step.
stage:
  nodes:
    client: {at: [40, 120], label: sender, kind: host}
    r1: {at: [270, 120], label: the network}
    server: {at: [500, 120], label: receiver, kind: host}
  links: [client-r1, r1-server]
tables:
  "client: limits (segments)":
    columns: [limit, value]
    rows:
      - [rwnd (receiver), "40"]
      - [cwnd (network), "10"]
      - [in flight = min, "10"]
simulate:
  - caption: Slow start. client begins with a congestion window of 10 segments, far below the receiver's 40, so cwnd is the limit.
    send:
      - {path: [client, r1, server], label: 10 segments, color: "#e8590c"}
    ports: {client:r1: {text: cwnd-limited, tone: info}}
  - caption: All 10 are acknowledged, so client doubles cwnd to 20 and sends 20 in the next round trip.
    send:
      - {path: [server, r1, client], label: 10 ACKs, color: "#c2255c"}
      - {path: [client, r1, server], label: 20 segments, color: "#e8590c", at: 0.9}
    tables: {"client: limits (segments)": {set: [[cwnd (network), "20"], [in flight = min, "20"]]}}
  - caption: At 30 segments r1's queue overflows and one is dropped. client reads that as congestion and cuts cwnd, here to half.
    send:
      - {path: [client, r1, server], label: 30 segments, color: "#e8590c", drop: queue overflow}
    ports: {r1:client: {text: queue full, tone: bad}}
    tables: {"client: limits (segments)": {set: [[cwnd (network), "15"], [in flight = min, "15"]]}}
  - caption: Later the network is quiet and cwnd grows to 60, but server's application is slow and the receive window shrinks to 8. Now the receiver is the limit, and a faster network would not help.
    send:
      - {path: [client, r1, server], label: 8 segments, color: "#e8590c"}
    ports: {r1:client: null, client:r1: {text: rwnd-limited, tone: warn}}
    tables: {"client: limits (segments)": {set: [[cwnd (network), "60"], [rwnd (receiver), "8"], [in flight = min, "8"]]}}
```

```quiz
question: "A transfer is slow. The receiver offers a window of 4 MB, and the sender's congestion window is 64 KB. Would a bigger receive buffer on the receiver speed it up?"
choices:
  - text: "Yes, a bigger buffer always means a bigger window"
    why: "The receive window is already far above the congestion window, so it isn't what limits the sender."
  - text: "No: the sender is limited by its congestion window, what it believes the network can carry"
    correct: true
    why: "Bytes in flight are capped by the smaller of the two windows. Here that is cwnd, so the network path (or the congestion control) is the place to look."
  - text: "No, because the receive window only matters during the handshake"
    why: "Every ACK carries a fresh receive window; it matters for the whole connection."
```

### A worked trace: the congestion window, round trip by round trip

The card above folds many round trips into each step. The table below does the arithmetic for every
round trip of one transfer. It is an illustration, not a capture: the rules come from RFC 5681 and
RFC 6928, and we chose where the two losses fall.

**The setup.**

- One full segment carries 1,460 bytes, the maximum segment size (MSS) on 1,500-byte Ethernet with IPv4
  ("The header, field by field" shows where that number comes from).
- The initial window is 10 segments. RFC 6928 allows at most min(10 × MSS, max(2 × MSS, 14,600)) bytes:
  min(14,600, max(2,920, 14,600)) = 14,600 bytes, which is 10 × 1,460.
- The receiver offers more than 40 segments and acknowledges each one, and the sender always has data
  waiting. So the congestion window is the only limit, and the data in flight equals it.

**The rules**, as Reno applies them:

- **Slow start:** each ACK for new data adds one segment, so the window doubles every round trip.
- **Threshold:** slow start ends at the **slow-start threshold (ssthresh)**. On a new connection it is
  set very high, so the first loss ends slow start instead. Beyond the threshold comes **congestion
  avoidance**: one more segment per round trip.
- **Loss:** the threshold becomes half the data in flight, and never less than 2 segments. If three
  duplicate ACKs revealed the loss, the window carries on from the new threshold. If the RTO expired,
  the window falls to 1 segment.

| Round trip | Window (segments) | Window (bytes) | ssthresh | Arithmetic | What happens |
|---|---|---|---|---|---|
| 1 | 10 | 14,600 | very high | initial window | slow start |
| 2 | 20 | 29,200 | very high | 10 + 10 ACKs | slow start |
| 3 | 40 | 58,400 | very high | 20 + 20 ACKs | one segment is lost; three duplicate ACKs come back |
| 4 | 20 | 29,200 | 20 | 40 ÷ 2 = 20 | fast retransmit, then congestion avoidance |
| 5 | 21 | 30,660 | 20 | 20 + 1 | congestion avoidance |
| 6 | 22 | 32,120 | 20 | 21 + 1 | congestion avoidance |
| 7 | 23 | 33,580 | 20 | 22 + 1 | congestion avoidance |
| 8 | 24 | 35,040 | 20 | 23 + 1 | all 24 segments are lost; no ACKs come back, and the RTO expires |
| 9 | 1 | 1,460 | 12 | 24 ÷ 2 = 12; window back to 1 | slow start again |
| 10 | 2 | 2,920 | 12 | 1 + 1 ACK | slow start |
| 11 | 4 | 5,840 | 12 | 2 + 2 ACKs | slow start |
| 12 | 8 | 11,680 | 12 | 4 + 4 ACKs | slow start |
| 13 | 12 | 17,520 | 12 | 8 + 8 = 16, but the threshold stops it at 12 | threshold reached |
| 14 | 13 | 18,980 | 12 | 12 + 1 | congestion avoidance |

Compare the two recoveries. After the duplicate ACKs, the sender goes on at half its old window in the
next round trip. After the timeout it first waits out the RTO, then needs four round trips (9 to 13)
to climb from 1 segment back to its threshold of 12. A loss found by duplicate ACKs costs far less than
one found by the timer.

The table leaves out one detail: while the lost segment is being resent, RFC 5681 lets the window grow
briefly with each further duplicate ACK (**fast recovery**). Other algorithms use other numbers: CUBIC,
for example, cuts to 70% rather than 50%.

Sources: [RFC 5681 §3.1](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.1) (slow start,
congestion avoidance, equation 4 for ssthresh, the window of 1 after a timeout) and
[§3.2](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.2) (fast retransmit and fast recovery);
[RFC 6928 §2](https://www.rfc-editor.org/rfc/rfc6928.html#section-2) (the initial window);
[RFC 9438 §4.6](https://www.rfc-editor.org/rfc/rfc9438.html#section-4.6) (CUBIC's 0.7).

## The life of a connection and its state machine

```play
show: "One connection's life in states"
say: >-
  Every TCP connection moves through three phases: opening, data transfer, and closing. This card follows one
  short connection from a real run, with the state that ss showed on each side after every packet. The server
  is waiting in listen, and the client has no socket yet. Opening is the three-way handshake: the client sends
  a syn, with its ISN and the options it offers, and it's now calling, in syn-sent. The server answers from
  listen, and its new connection is half open, in syn-received, until the last packet of the handshake
  arrives. The server's syn-ack carries its own ISN, acknowledges the client's syn, and confirms the options
  both sides support. Then the client sends the final ack, and ss shows both sides established: connected.
  Only now can application data flow. In data transfer, both directions send segments, update windows, and
  acknowledge bytes independently: here the client sends 3 bytes, and the server acknowledges them. The
  states don't change while data flows. Closing works one direction at a time, each with a fin and an ack. A
  second later, the client's program closes its socket: the client sends a fin, and waits for it to be
  acknowledged, in fin-wait-1. The server acknowledges the fin. Now the client is half closed, in fin-wait-2,
  and the server knows its peer is done, and waits for its own program to close, in close-wait. Two seconds
  later, the server's program closes too: the server sends its own fin, and waits for the last ack, in
  last-ack. The client acknowledges the server's fin, with one last ack across to the server. The side
  that sent the first fin waits in time-wait for a while: 60 seconds on Linux, 4 minutes in the RFC. In time-wait it can re-acknowledge a
  resent fin, and stray packets die out before a future connection uses the same 4-tuple. On the server, ss
  shows the connection gone 40 milliseconds later, closed, and only its listener is left. That's a four-way
  close, though the server often combines its ack and its fin into one segment.
card: [0, ~, ~, 1, ~, 2, ~, ~, 3, ~, ~, 4, 5, ~, 6, 7, ~, ~, ~, ~]
mark: [(none), ["no socket yet", "waiting (LISTEN)"], ~, (none), ["calling (SYN-SENT)", "half open"], (none), connected, ~, (none), connected, (none), closing, (none), ["half closed", "peer closed"], waits for ACK, (none), "waits (TIME-WAIT)", ~, closed, (none)]
```

Every TCP connection moves through three phases:

1. **Opening (the three-way handshake).** The client sends a `SYN` with its ISN and the options it
   offers. The server answers with a `SYN-ACK` carrying its own ISN, acknowledging the client's SYN,
   and confirming the options both sides support. The client sends the final `ACK`. Only now can
   application data flow.
2. **Data transfer.** Both directions send segments, update windows, and acknowledge bytes
   independently.
3. **Closing.** Each direction closes independently with a `FIN` and an `ACK`. That makes a
   four-way close, though the server often combines its `ACK` and `FIN` into one segment.

Two more terms belong to the end of a connection:

- **TIME-WAIT** is where the side that sends the first `FIN` waits for a while: 60 seconds on Linux,
  4 minutes in the RFC. In TIME-WAIT it can re-ACK a resent `FIN`, and stray packets die out before a
  future connection uses the same 4-tuple.
- A **reset (RST)** aborts a connection at once, without a handshake. It says "I have no such
  connection, stop."

Under the hood, TCP tracks these phases with an 11-state finite state machine (defined in RFC 9293
§3.3.2): `CLOSED`, `LISTEN`, `SYN-SENT`, `SYN-RECEIVED`, `ESTABLISHED`,
`FIN-WAIT-1`, `FIN-WAIT-2`, `CLOSE-WAIT`, `CLOSING`, `LAST-ACK`, and `TIME-WAIT`. You will see these
exact state names in Linux's socket table:

```play
zoom: next
say: >-
  Under the hood, TCP tracks these phases with an 11-state finite state machine, defined in RFC 9293, and
  you'll see these exact state names in Linux's socket table. Opening first. A server starts in closed, and
  a passive open puts it in listen. A client sends a syn and goes to syn-sent. The server receives the syn,
  sends a syn-ack, and goes to syn-received. When the handshake finishes, both sides reach established.
mark: [(none), CLOSED, [CLOSED, LISTEN], SYN_SENT, SYN_RCVD, ESTABLISHED]
```

```mermaid
stateDiagram-v2
  direction LR
  [*] --> CLOSED
  CLOSED --> LISTEN: passive open
  CLOSED --> SYN_SENT: send SYN
  LISTEN --> SYN_RCVD: recv SYN / send SYN-ACK
  SYN_SENT --> ESTABLISHED: recv SYN-ACK / send ACK
  SYN_RCVD --> ESTABLISHED: recv ACK
```

```play
zoom: next
think: 4
wait: 1
say: >-
  Then closing. The side that closes first, the active close, walks through fin-wait-1, fin-wait-2 and
  time-wait. The side that receives the first fin, the passive close, walks through close-wait, last-ack and
  closed. If both sides send a fin at the exact same instant, both pass through closing into time-wait.
  Time-wait ends after a timeout of two maximum segment lifetimes. So here's a question: a server shows
  hundreds of sockets stuck in close-wait. What does that tell you?
mark: [ESTABLISHED, [FIN_WAIT_1, FIN_WAIT_2, TIME_WAIT], [CLOSE_WAIT, LAST_ACK, CLOSED], [CLOSING, TIME_WAIT], [TIME_WAIT, "timeout (2 MSL)"], CLOSE_WAIT, ~]
```

```mermaid
stateDiagram-v2
  direction LR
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

```play
zoom: same
say: >-
  The clients closed, but the server's application never closed its side. Close-wait means the peer's fin
  arrived and was acknowledged, and the socket leaves it only when the local application calls close. Piles
  of them point at an application bug.
mark: [CLOSE_WAIT, [CLOSE_WAIT, LAST_ACK], ~]
```

<details class="deeper"><summary>Going deeper: the transitions the diagram leaves out, and when a RST is believed</summary>

**Simultaneous open.** Two hosts can send each other a SYN at the same moment. Each is in SYN-SENT
when the other's SYN arrives, so each moves to SYN-RECEIVED and answers with a SYN-ACK; one
connection results, not two (RFC 9293 §3.5, Figure 7). It's rare in practice, but some peer-to-peer
Network Address Translation (NAT) traversal tricks ("TCP hole punching", RFC 5128 §3.4) rely on it.

**Timeouts out of a state.** A socket in SYN-SENT that runs out of SYN retries goes to CLOSED and the
application gets "connection timed out". A socket in FIN-WAIT-2 waits for the peer's FIN; if the
application has already closed it, Linux drops it after `net.ipv4.tcp_fin_timeout` (60 seconds)
rather than wait forever. CLOSE-WAIT has no timer at all: only the local application can end it.

**Which RST is real.** A RST ends a connection at once, so a forged one is a cheap attack. The
original TCP specification (RFC 793) required only that the RST's sequence number fall inside the
receive window. RFC 5961 §3
tightened it: a RST is accepted only if its sequence number is **exactly** the next byte expected
(`RCV.NXT` in the RFC). One that is in the window but not exact draws a **challenge ACK**, an ACK carrying the
real numbers; a genuine peer that really did reset answers with a RST at the exact number, and a
blind attacker never sees it.

A SYN arriving on an ESTABLISHED connection also draws a challenge ACK
(§4). Linux implements both. A global rate limit on those challenge ACKs turned out to leak
information to off-path attackers (CVE-2016-5696). Linux has changed how that limit works since; current
kernels leave the global limit off by default (`net.ipv4.tcp_challenge_ack_limit` is unlimited) and
rate-limit challenge ACKs per socket instead.

</details>

```show
title: One connection's life in states
text: Step through one short connection from a real run, with the state ss showed on each side after every packet.
simplifies: "A throwaway run in tcp-connections-closing: a Python client sends 3 bytes and closes after a second; the Python server closes 2 seconds after it reads the end. The routers are left out. Times are when client's capture saw each packet; the states come from ss, polled on both hosts."
scene:
  type: ladder
  parties: [client, server]
  from: "tcp-connections-closing, tcpdump 4.99 and ss polled on both hosts (throwaway run, Dec 20)"
start:
  mark: {client: {text: no socket yet, tone: muted}, server: {text: waiting (LISTEN), tone: info}}
simulate:
  - caption: client sends a SYN and is now calling, SYN-SENT. server answers from LISTEN; its new connection is half open, SYN-RECV, until the last packet of the handshake arrives.
    send: [{from: client, to: server, label: "open (SYN)", time: "0 ms"}]
    mark: {client: {text: calling (SYN-SENT), tone: info}, server: {text: half open, tone: info}}
  - caption: The SYN-ACK and client's ACK finish the handshake. ss shows ESTAB on both sides, ESTABLISHED in the RFC's words.
    send:
      - {from: server, to: client, label: "agree (SYN-ACK)", time: "+41.4 ms"}
      - {from: client, to: server, label: "got it (ACK)", time: "+41.4 ms"}
    mark: {client: {text: connected, tone: ok}, server: {text: connected, tone: ok}}
  - caption: client sends its 3 bytes and server acknowledges them. The states don't change while data flows.
    send:
      - {from: client, to: server, label: "3 bytes", time: "+41.6 ms"}
      - {from: server, to: client, label: "got 3 B (ACK)", time: "+82.0 ms"}
  - caption: A second later client's program closes the socket. client sends a FIN and waits for it to be acknowledged, FIN-WAIT-1.
    send: [{from: client, to: server, label: "close (FIN)", time: "+1.042 s"}]
    mark: {client: {text: closing, tone: warn}}
  - caption: server acknowledges the FIN. client is now half closed, FIN-WAIT-2. server knows the peer is done and waits for its own program to close, CLOSE-WAIT.
    send: [{from: server, to: client, label: "got your close (ACK)", time: "+1.122 s"}]
    mark: {client: {text: half closed, tone: warn}, server: {text: peer closed, tone: warn}}
  - caption: Two seconds later server's program closes too. server sends its own FIN and waits for the last ACK, LAST-ACK.
    send: [{from: server, to: client, label: "close (FIN)", time: "+3.083 s"}]
    mark: {server: {text: waits for ACK, tone: warn}}
  - caption: client acknowledges it and enters TIME-WAIT, ready to answer a resent FIN for 60 seconds. ss on server shows the connection gone 40 ms later, CLOSED; only its listener is left.
    send: [{from: client, to: server, label: "got your close (ACK)", time: "+3.083 s"}]
    mark: {client: {text: waits (TIME-WAIT), tone: muted}, server: {text: closed, tone: muted}}
```

```quiz
question: "A server shows hundreds of sockets stuck in `CLOSE-WAIT`. What does that tell you?"
choices:
  - text: "The clients never acknowledged the server's FIN"
    why: "A server waiting on the ACK for its own FIN is in LAST-ACK, not CLOSE-WAIT."
  - text: "The clients closed, but the server's application never closed its side"
    correct: true
    why: "CLOSE-WAIT means the peer's FIN arrived and was acknowledged; the socket leaves it only when the local application calls close. Piles of them point at an application bug."
  - text: "It is normal TIME-WAIT behavior on the passive side"
    why: "TIME-WAIT belongs to the side that closed first. The passive side goes CLOSE-WAIT, LAST-ACK, CLOSED."
```

**Why three packets, not two?** The third packet mainly stops an old, delayed connection request from
being taken for a new one ([RFC 9293
§3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5)).

## The header, field by field

Every TCP segment begins with a mandatory 20-byte header, followed by 0 to 40 bytes of optional
fields (always padded to a 4-byte boundary). You will read these fields directly in packet captures
throughout the module.

```play
zoom: next
say: >-
  Every TCP segment begins with a mandatory 20-byte header, followed by 0 to 40 bytes of optional fields,
  always padded to a 4-byte boundary. The source and destination ports name the two sockets, from 0 to 65535
  each. The sequence number is the byte number of the first payload byte, or the ISN when syn is set. The
  acknowledgment number is the next sequence number expected from the peer, and it's valid when the ack flag
  is set. Data offset is the header length in 32-bit words: 5 means 20 bytes with no options, and 15 means 60
  bytes, the maximum. Then come eight one-bit flags. Congestion Window Reduced and ECN Echo are for
  congestion signaling, urgent says the urgent pointer is valid, and ack says the acknowledgment number is
  valid. Push asks the receiver to hand buffered bytes to the application now, reset aborts the connection,
  syn synchronizes sequence numbers, and fin says there's no more data from this sender. The window is the
  receive window in bytes, or in scaled units once window scaling is agreed. The checksum covers the TCP
  header, the payload, and a pseudo-header of IP addresses and length, to catch corruption. The urgent
  pointer is rarely used in modern applications. And the options carry negotiated capabilities and
  per-segment metadata, padded to 4 bytes.
mark: [[Options + Padding], [Source Port, Destination Port], Sequence Number, Acknowledgment Number, "Off", [a, b, c, d, e, f, g, h], [a, b, c, d], [e, f, g, h], Window, Checksum, Urgent Pointer, Options + Padding]
```

```figure
type: header
title: TCP header
note: "Layout from RFC 9293 §3.1."
fields:
  - {name: Source Port, bits: 16, about: "Sending application's socket port (0–65535)"}
  - {name: Destination Port, bits: 16, about: "Receiving service or client socket port (0–65535)"}
  - {name: Sequence Number, bits: 32, about: "Byte number of the first payload byte (or ISN on SYN)"}
  - {name: Acknowledgment Number, bits: 32, about: "Next sequence number expected from the peer"}
  - {name: Data Offset, bits: 4, short: Off, about: "Header length in 32-bit words (5 = 20 bytes, 15 = 60 bytes)"}
  - {name: Reserved, bits: 4, short: Res, value: 0, about: "Must be zero for future use"}
  - {name: CWR, bits: 1, about: "Congestion Window Reduced"}
  - {name: ECE, bits: 1, about: "Explicit Congestion Notification (ECN) Echo: signals congestion back to sender"}
  - {name: URG, bits: 1, about: "Urgent pointer field is valid"}
  - {name: ACK, bits: 1, about: "Acknowledgment number field is valid"}
  - {name: PSH, bits: 1, about: "Push buffered data to application immediately"}
  - {name: RST, bits: 1, about: "Reset: abort the connection immediately"}
  - {name: SYN, bits: 1, about: "Synchronize sequence numbers"}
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
| Acknowledgment number | 32 bits | next sequence number expected from the peer (valid when `ACK` is set) |
| Data offset | 4 bits | header length in 32-bit (4-byte) words: 5 means 20 bytes (no options), 15 means 60 bytes (maximum) |
| Reserved | 4 bits | set to zero for future use |
| Flags | 8 bits | Congestion Window Reduced (`CWR`) and Explicit Congestion Notification (ECN) Echo (`ECE`) for congestion signaling; `URG` (urgent pointer valid); `ACK` (ack field valid); `PSH` (deliver buffered bytes to application now); `RST` (abort); `SYN` (synchronize); `FIN` (no more data) |
| Window | 16 bits | receive window in bytes (or in scaled units once window scaling is negotiated) |
| Checksum | 16 bits | covers the TCP header, payload, and a pseudo-header of IP addresses and length to catch corruption |
| Urgent pointer | 16 bits | offset to urgent data when `URG` is set; rarely used in modern applications |
| Options | 0–40 bytes | negotiated capabilities and per-segment metadata (Maximum Segment Size (MSS), SACK, window scale, timestamps) |

Options use a simple Type-Length-Value layout (except single-byte `End of Options` = 0 and `No-Operation`
= 1, which pads options to 4-byte boundaries). The four options you will see in this module's
handshakes are:

- **MSS** (Kind 2, 4 bytes): the largest payload one segment may carry. Each
  side derives it from its own link's Maximum Transmission Unit (MTU) minus the IP and TCP headers:
  on a 1,500-byte Ethernet with IPv4 (20-byte IP + 20-byte TCP), `MSS = 1,460` bytes; with IPv6
  (40-byte IP + 20-byte TCP), `MSS = 1,440` bytes.
- **Window Scale** (Kind 3, 3 bytes): a shift count `n` (0–14) multiplying all future window values
  by 2ⁿ.
- **SACK-Permitted** (Kind 4, 2 bytes): offers Selective Acknowledgment; once agreed, SACK blocks
  themselves travel in Kind 5 options on data ACKs.
- **Timestamps** (Kind 8, 10 bytes, padded with two `nop` bytes to 12 bytes): carries a sender timestamp
  (`TSval`) and an echoed peer timestamp (`TSecr`) on every segment, giving accurate RTT samples even
  on retransmissions and protecting against wrapped 32-bit sequence numbers on high-speed links.
  Because timestamps occupy 12 bytes of every segment, they reduce the usable payload from 1,460 to
  1,448 bytes.

<details class="deeper"><summary>Going deeper: what the checksum covers, and the flags nobody uses</summary>

**The checksum** is the 16-bit ones'-complement of the ones'-complement sum of the TCP header, the
data and a **pseudo-header** borrowed from the IP layer (RFC 9293 §3.1). For IPv4 the pseudo-header
is 12 bytes: source address, destination address, a zero byte, protocol number 6 and the TCP length.
For IPv6 it is 40 bytes: both 128-bit addresses, a 32-bit length and the next-header value 6
(RFC 8200 §8.1).

Including the addresses means a segment delivered to the wrong host fails the
check. It is a weak check: because addition doesn't care about order, it can't detect two 16-bit
words being swapped (RFC 1071), so stacks rely on the link layer's frame check (the Ethernet cyclic
redundancy check) for most corruption. Network cards often compute it in hardware (checksum
offload), which is why a capture taken on the sending host can show "incorrect" checksums: the
packet was captured before the card filled them in.

**`PSH`** asks the receiver to hand data to the application without waiting for more. Linux sets it on
the last segment of each write; on receive it matters little (receive offload, for one, stops
merging segments at one carrying `PSH`). **`URG`** and the urgent pointer mark "urgent" data, used by applications such
as Telnet; RFC 6093 says new applications should not use it, and notes that some middleboxes clear
it (§3.4). **CWR** (Congestion Window Reduced) and **ECE** (ECN-Echo) belong to ECN, taught in the queues
lab series.

</details>

The options agreed in the first two packets shape every segment after them. The card follows two
of them, window scale and timestamps.

```play
show: next
say: >-
  Options use a simple type, length, value layout, and four of them turn up in almost every modern handshake.
  The client's syn offers a maximum segment size, an MSS, of 1460, Selective Acknowledgment, timestamps, and
  window scale 7. Its 16-bit window field says 64240, and in a syn it's never scaled. The server's syn-ack
  offers the same options, and because both sides offered each one, all of them are on for the whole
  connection. The MSS is the largest payload one segment may carry. Each side derives it from its own link's
  maximum transmission unit, minus the IP and TCP headers: on a 1,500-byte Ethernet with IPv4, that's 1,460
  bytes, and with IPv6, 1,440. Timestamps take 12 bytes of every segment, padded with two no-operation
  bytes, so the usable payload drops from 1,460 to 1,448 bytes. Window scale 7 means every later window value
  is multiplied by 2 to the 7th, which is 128. So from now on the window field is scaled: the client's ack
  says win 502, which means 502 times 128, or 64,256 bytes of room. Every data segment carries the sender's
  clock, and echoes the last clock value it saw. When the server echoes the client's clock value, the client
  subtracts it from its own clock, and has an exact RTT sample, even for a resent segment. Timestamps also
  protect against wrapped 32-bit sequence numbers on high-speed links.
card: [0, 1, ~, 2, ~, ~, ~, ~, 3, 4, ~, ~]
mark: [[MSS, window scale, timestamps], (none), ~, (none), [MSS, 1460 (1448 with TS)], ~, [timestamps, "on, 12 B per segment", 1460 (1448 with TS)], [window scale, "×128 (2⁷)"], ~, [timestamps, "on, 12 B per segment"], ~, ~]
```

```show
title: Options agreed once, used on every segment
text: Step through how window scale and timestamps change the fields of later segments.
simplifies: One router stands for the network; the numbers are the ones a Linux handshake really uses.
stage:
  nodes:
    client: {at: [40, 120], kind: host}
    r1: {at: [270, 120], label: the network}
    server: {at: [500, 120], kind: host}
  links: [client-r1, r1-server]
tables:
  "agreed for this connection":
    columns: [option, value]
    rows:
      - [MSS, "-"]
      - [window scale, "-"]
      - [timestamps, "-"]
simulate:
  - caption: client's SYN offers MSS 1460, SACK, timestamps and window scale 7. Its 16-bit window field says 64240 and, in a SYN, is never scaled.
    send: [{path: [client, r1, server], label: "SYN win 64240 wscale 7 TS", color: "#1c7ed6"}]
  - caption: server's SYN-ACK offers the same options. Both offered each one, so all are on for the whole connection.
    send: [{path: [server, r1, client], label: "SYN-ACK wscale 7 TS", color: "#1c7ed6"}]
    tables: {"agreed for this connection": {set: [[MSS, 1460 (1448 with TS)], [window scale, "×128 (2⁷)"], [timestamps, "on, 12 B per segment"]]}}
  - caption: From now on the window field is scaled. client's ACK says win 502, which means 502 × 128 = 64,256 bytes of room.
    send: [{path: [client, r1, server], label: "ACK win 502 (= 64,256 B)", color: "#1c7ed6"}]
  - caption: Every data segment carries the sender's clock, TSval, and echoes the last one it saw, TSecr. When server echoes client's TSval, client subtracts it from its clock and has an exact RTT sample, even for a resent segment.
    send:
      - {path: [client, r1, server], label: "data TSval=100", color: "#e8590c"}
      - {path: [server, r1, client], label: "ACK TSecr=100", color: "#c2255c", at: 0.9}
```

```quiz
question: "A captured segment's Data Offset field is 8. How many bytes of options does it carry?"
choices:
  - text: "8 bytes"
    why: "Data Offset counts 32-bit words of the whole header, not bytes of options."
  - text: "12 bytes, because the header is 8 × 4 = 32 bytes and the fixed part is 20"
    correct: true
    why: "32 − 20 = 12 bytes of options, which is exactly the timestamps option padded with two NOP bytes."
  - text: "28 bytes"
    why: "8 × 4 = 32 is the whole header; the mandatory 20 bytes are part of it."
```

```quiz
question: "A firewall removes the window scale option from client's SYN. What happens?"
choices:
  - text: "The handshake fails and the connection is refused"
    why: "Options are optional: the handshake completes without it, and nothing logs an error."
  - text: "The connection works, but its window can never exceed 65,535 bytes"
    correct: true
    why: "An option is on only if both sides offered it in the SYN and SYN-ACK. Without scaling, the 16-bit field caps the window, which throttles long, fast paths."
  - text: "server adds window scaling later, once it sees large transfers"
    why: "Options that change behavior can only be agreed in the SYN and SYN-ACK, never added halfway through."
```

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

```play
zoom: next
say: >-
  Almost every TCP failure leaves a clear signature in two places: the operating system's socket statistics,
  and a packet capture. A port with nothing listening answers a syn with an immediate reset, an RST. A
  firewall that silently drops packets leaves repeated, retransmitted syns with no answer. Packet loss shows
  up as duplicate acks and Selective Acknowledgment blocks, followed by fast retransmissions, and if the link
  goes completely dark, the sender stalls, and retries on a doubling RTO timer. A slow receiver or a tiny
  buffer advertises a shrinking or zero window: the sender pauses and sends periodic window probes, and socket
  statistics report the sender as receive-window limited. And a firewall or proxy that strips options such
  as window scaling from the syn silently caps throughput on long paths, without raising any error.
mark: [(none), [nothing listening, a SYN draws an immediate RST], [a firewall silently dropping packets, "repeated retransmitted SYNs, no answer"], [packet loss, "duplicate ACKs and SACK blocks, then fast retransmissions; a dark link: retries on a doubling RTO"], [slow receiver or tiny buffer, "shrinking or zero window, window probes; sender receive-window limited"], [middlebox interference, "options such as window scaling stripped from the SYN: capped throughput, no error"]]
```

| Cause | What you see |
|---|---|
| nothing listening | a SYN draws an immediate RST |
| a firewall silently dropping packets | repeated retransmitted SYNs, no answer |
| packet loss | duplicate ACKs and SACK blocks, then fast retransmissions; a dark link: retries on a doubling RTO |
| slow receiver or tiny buffer | shrinking or zero window, window probes; sender receive-window limited |
| middlebox interference | options such as window scaling stripped from the SYN: capped throughput, no error |

```play
show: next
say: >-
  Here are two failed connection attempts from a real run, and how differently they look to the client.
  First, the client opens a connection to port 7001, where nothing on the server listens. The server's
  kernel answers with a reset 43 milliseconds later, one round trip, and curl exits at once, with code 7.
  Now the client tries port 7009, and a rule on r1 drops the syn without a word. Nothing comes back at all,
  and the client waits in syn-sent. It resends the same syn every second, five times. Then the wait doubles
  each time: 2, 4 and 8 seconds. The user sees a hang, not an error. This run was stopped after 20 seconds;
  Linux would go on to about 131 seconds. So a reset means you reached a host with nothing listening, and
  silence means something in the path ate the packet.
card: [0, 1, ~, 2, ~, 3, 4, ~, ~, 5]
mark: [(none), ~, "refused at once", (none), "waiting (SYN-SENT)", (none), ~, ~, ~, "still waiting"]
```

```show
title: Refused, or silently dropped?
text: Step through two failed connection attempts from a real run, and how differently they look to the client.
simplifies: The second attempt was stopped after 20 seconds; Linux would go on to about 131 seconds. Times are when client's capture saw each SYN, counted from the first.
scene:
  type: ladder
  parties: [client, {r1: r1 (drops :7009)}, server]
  from: "tcp-connections-closing, tcpdump 4.99 on client, kernel 6.8 (throwaway run, Dec 19)"
simulate:
  - caption: client opens a connection to port 7001, where nothing on server listens. server's kernel answers with a RST 43 ms later, one round trip, and curl exits at once with code 7.
    send:
      - {from: client, to: server, label: "open (SYN) → :7001", time: "0 ms"}
      - {from: server, to: client, label: "refused (RST), ack ISN + 1", time: "+43 ms"}
    mark: {client: {text: refused at once, tone: bad}}
  - caption: Now client tries port 7009, and a rule on r1 drops it without a word. Nothing comes back at all.
    send: [{from: client, to: r1, label: "open (SYN) → :7009", time: "0 s", drop: dropped}]
    mark: {client: {text: waiting (SYN-SENT), tone: warn}}
  - caption: client resends the same SYN every second, five times.
    send:
      - {from: client, to: r1, label: retry, time: "+1.02 s", drop: dropped}
      - {from: client, to: r1, label: retry, time: "+2.04 s", drop: dropped}
      - {from: client, to: r1, label: retry, time: "+3.06 s", drop: dropped}
      - {from: client, to: r1, label: retry, time: "+4.09 s", drop: dropped}
      - {from: client, to: r1, label: retry, time: "+5.11 s", drop: dropped}
  - caption: Then the wait doubles each time, 2, 4 and 8 seconds. The user sees a hang, not an error.
    send:
      - {from: client, to: r1, label: retry, time: "+7.16 s", drop: dropped}
      - {from: client, to: r1, label: retry, time: "+11.19 s", drop: dropped}
      - {from: client, to: r1, label: retry, time: "+19.38 s", drop: dropped}
  - caption: A RST means you reached a host with nothing listening. Silence means something in the path ate the packet.
    mark: {client: {text: still waiting, tone: bad}}
```

## Seen in a running lab

In `tcp-connections-handshake`, the client (`192.168.1.10`) fetches a small web page from the server
(`192.168.2.10`, port 80) across a link with 20 ms of delay each way. Captured on the client, with
`-S` so tcpdump prints the real sequence numbers instead of counting from zero:

```text
client# tcpdump -nni eth1 -S tcp port 80
04:47:42.914300 IP 192.168.1.10.60572 > 192.168.2.10.80: Flags [S], seq 887250379, win 64240, options [mss 1460,sackOK,TS val 2617388855 ecr 0,nop,wscale 7], length 0
04:47:42.956997 IP 192.168.2.10.80 > 192.168.1.10.60572: Flags [S.], seq 2580427303, ack 887250380, win 65160, options [mss 1460,sackOK,TS val 1042488008 ecr 2617388855,nop,wscale 7], length 0
04:47:42.957140 IP 192.168.1.10.60572 > 192.168.2.10.80: Flags [.], ack 2580427304, win 502, options [nop,nop,TS val 2617388898 ecr 1042488008], length 0
04:47:42.957273 IP 192.168.1.10.60572 > 192.168.2.10.80: Flags [P.], seq 887250380:887250456, ack 2580427304, win 502, options [nop,nop,TS val 2617388898 ecr 1042488008], length 76: HTTP: GET / HTTP/1.1
04:47:43.002869 IP 192.168.2.10.80 > 192.168.1.10.60572: Flags [.], ack 887250456, win 509, options [nop,nop,TS val 1042488053 ecr 2617388898], length 0
04:47:43.003681 IP 192.168.2.10.80 > 192.168.1.10.60572: Flags [P.], seq 2580427304:2580427490, ack 887250456, win 509, options [nop,nop,TS val 1042488054 ecr 2617388898], length 186: HTTP: HTTP/1.0 200 OK
04:47:43.003716 IP 192.168.1.10.60572 > 192.168.2.10.80: Flags [.], ack 2580427490, win 501, options [nop,nop,TS val 2617388945 ecr 1042488054], length 0
04:47:43.003721 IP 192.168.2.10.80 > 192.168.1.10.60572: Flags [FP.], seq 2580427490:2580427508, ack 887250456, win 509, options [nop,nop,TS val 1042488054 ecr 2617388898], length 18: HTTP
04:47:43.003870 IP 192.168.1.10.60572 > 192.168.2.10.80: Flags [F.], seq 887250456, ack 2580427509, win 501, options [nop,nop,TS val 2617388945 ecr 1042488054], length 0
04:47:43.053168 IP 192.168.2.10.80 > 192.168.1.10.60572: Flags [.], ack 887250457, win 509, options [nop,nop,TS val 1042488096 ecr 2617388945], length 0
```

The first three lines are the handshake. The client's SYN (`[S]`) picks a random starting sequence
number, 887250379, and ephemeral port 60572; the server's SYN-ACK (`[S.]`, the dot is the ACK flag)
picks its own, 2580427303, and acknowledges 887250380, one more than the client's, because a SYN
counts as one byte. Both offer an MSS of 1,460 and a window scale of 7. From the third line on, `win`
is shown unscaled: 502 × 2^7 = 64,256 bytes of receive window.

```play
zoom: next
say: >-
  In the handshake lab, the client, 192.168.1.10, fetches a small web page from the server, 192.168.2.10,
  port 80, across a link with 20 milliseconds of delay each way. tcpdump on the client captured ten lines,
  with the real sequence numbers; here they are a few lines at a time. The first three lines are the
  handshake. The client's syn, flags S, picks a random starting sequence number, 887250379, and ephemeral
  port 60572. The server's syn-ack, flags S dot, where the dot is the ack flag, picks its own, 2580427303, and
  acknowledges 887250380, one more than the client's, because a syn counts as one byte. Both offer an MSS of
  1,460, and a window scale of 7. From the third line on, win is shown unscaled: 502 times 2 to the 7th is
  64,256 bytes of receive window.
mark: [(none), ~, ["1", "2", "3", "client, port 60572", "server, port 80", client, "[S]", "[S.]", "[.]", "887250379", "2580427303", "887250380", "2580427304", "64240", "65160", "502", "mss 1460, wscale 7", "—"], ["1", "[S]", "887250379", "client, port 60572", "64240"], ["2", "[S.]", "2580427303", "887250380", "65160"], "mss 1460, wscale 7", ["3", "[.]", "2580427304", "502"]]
```

| Line | From | Flags | seq | ack | win | options |
|---|---|---|---|---|---|---|
| 1 | client, port 60572 | `[S]` | 887250379 | — | 64240 | mss 1460, wscale 7 |
| 2 | server, port 80 | `[S.]` | 2580427303 | 887250380 | 65160 | mss 1460, wscale 7 |
| 3 | client | `[.]` | — | 2580427304 | 502 | — |

The request then carries bytes 887250380 to 887250455 (`length 76`), and the server's ACK of 887250456 means "everything up to here,
send the next one".

```play
zoom: next
say: >-
  The request then carries bytes 887250380 to 887250455, length 76: the GET. The server's ack of 887250456
  means: everything up to here arrived, send the next one. The server sends its answer in two pieces, and
  the first is 186 bytes, the HTTP/1.0 200 OK, bytes 2580427304 to 2580427489. The client acknowledges that
  piece with ack 2580427490.
mark: [["4", "887250380:887250456", "2580427304", "76: GET / HTTP/1.1"], ["5", "887250456"], ["6", "2580427304:2580427490", "186: HTTP/1.0 200 OK"], ["7", "2580427490", "501"]]
```

| Line | From | Flags | seq | ack | win | length |
|---|---|---|---|---|---|---|
| 4 | client | `[P.]` | 887250380:887250456 | 2580427304 | 502 | 76: GET / HTTP/1.1 |
| 5 | server | `[.]` | — | 887250456 | 509 | 0 |
| 6 | server | `[P.]` | 2580427304:2580427490 | 887250456 | 509 | 186: HTTP/1.0 200 OK |
| 7 | client | `[.]` | — | 2580427490 | 501 | 0 |

The server sends its answer in two pieces, the last with `F` (FIN): it has nothing
more to say. The client acknowledges the FIN (`ack 2580427509`, again one more than the last byte) and
sends its own FIN, which the server acknowledges in the last line.

```play
zoom: next
say: >-
  The second piece, the last 18 bytes, carries the F flag, fin: the server has nothing more to say. The
  client acknowledges the fin with ack 2580427509, again one more than the last byte, and sends its own fin.
  The server acknowledges it in the last line, with ack 887250457, and the connection is closed both ways.
mark: [["8", "[FP.]", "2580427490:2580427508", "18"], ["9", "[F.]", "2580427509"], ["10", "887250457"]]
```

| Line | From | Flags | seq | ack | win | length |
|---|---|---|---|---|---|---|
| 8 | server | `[FP.]` | 2580427490:2580427508 | 887250456 | 509 | 18 |
| 9 | client | `[F.]` | 887250456 | 2580427509 | 501 | 0 |
| 10 | server | `[.]` | — | 887250457 | 509 | 0 |

```show
title: The ten packets, one per step
text: Step through the capture above, each line beside the packet it records.
simplifies: Each line is trimmed with "..." to the fields the step is about, and tcpdump's "IP" word is cut; the routers between the hosts are left out.
scene:
  - {type: terminal, host: client, prompt: "client#", from: "tcp-connections-handshake, curl to port 80, tcpdump -S on client (capture above)"}
  - type: ladder
    parties: [{c: client}, {s: server}]
simulate:
  - caption: "client picks ISN 887250379 and port 60572, and offers MSS 1460 and window scale 7."
    send: [{from: c, to: s, label: "open (SYN) seq 887250379"}]
    run:
      cmd: tcpdump -nni eth1 -S tcp port 80
      out: "04:47:42.914300 192.168.1.10.60572 > 192.168.2.10.80: Flags [S], seq 887250379, win 64240, ..."
      hl: {"Flags [S]": info}
  - caption: "server picks its own ISN, 2580427303, and acknowledges 887250380: a SYN counts as one byte."
    send: [{from: s, to: c, label: "reply (SYN-ACK) ack 887250380"}]
    run:
      out: "04:47:42.956997 192.168.2.10.80 > 192.168.1.10.60572: Flags [S.], seq 2580427303, ack 887250380, ..."
      hl: {"ack 887250380": info}
  - caption: "client's ACK completes the handshake. From here win is scaled: 502 × 2⁷ = 64,256 bytes."
    send: [{from: c, to: s, label: "got it (ACK) ack 2580427304"}]
    run:
      out: "04:47:42.957140 192.168.1.10.60572 > 192.168.2.10.80: Flags [.], ack 2580427304, win 502, ..."
      hl: {"win 502": info}
  - caption: "The request carries bytes 887250380 to 887250455, 76 bytes."
    send: [{from: c, to: s, label: "GET, 76 B"}]
    run:
      out: "04:47:42.957273 192.168.1.10.60572 > 192.168.2.10.80: Flags [P.], ... length 76: HTTP: GET /"
      hl: {"length 76": info}
  - caption: "server's ACK of 887250456 means everything up to there arrived; send the next byte."
    send: [{from: s, to: c, label: "got 76 B (ack 887250456)"}]
    run:
      out: "04:47:43.002869 192.168.2.10.80 > 192.168.1.10.60572: Flags [.], ack 887250456, win 509, ..."
      hl: {"ack 887250456": info}
  - caption: "The reply comes in two pieces. The first is 186 bytes, the HTTP/1.0 200 OK."
    send: [{from: s, to: c, label: "200 OK, 186 B"}]
    run:
      out: "04:47:43.003681 192.168.2.10.80 > 192.168.1.10.60572: Flags [P.], ... length 186: HTTP: HTTP/1.0 200"
      hl: {"length 186": info}
  - caption: "client acknowledges the first piece."
    send: [{from: c, to: s, label: "got 186 B (ack 2580427490)"}]
    run:
      out: "04:47:43.003716 192.168.1.10.60572 > 192.168.2.10.80: Flags [.], ack 2580427490, win 501, ..."
      hl: {"ack 2580427490": info}
  - caption: "The last 18 bytes carry the F flag, FIN (finish): server has nothing more to say."
    send: [{from: s, to: c, label: "last 18 B + close (FIN)"}]
    run:
      out: "04:47:43.003721 192.168.2.10.80 > 192.168.1.10.60572: Flags [FP.], ... length 18: HTTP"
      hl: {"Flags [FP.]": info}
  - caption: "client acknowledges the FIN, ack 2580427509, one more than the last byte, and sends its own FIN."
    send: [{from: c, to: s, label: "close too (FIN), ack 2580427509"}]
    run:
      out: "04:47:43.003870 192.168.1.10.60572 > 192.168.2.10.80: Flags [F.], seq 887250456, ack 2580427509, ..."
      hl: {"ack 2580427509": info}
  - caption: "server acknowledges client's FIN in the last line. The connection is closed both ways."
    send: [{from: s, to: c, label: "got your close (ack 887250457)"}]
    run:
      out: "04:47:43.053168 192.168.2.10.80 > 192.168.1.10.60572: Flags [.], ack 887250457, win 509, ..."
      hl: {"ack 887250457": info}
```

## Summary

- TCP gives an application a stream of bytes that arrives in order, once each, over a network that may
  lose, reorder, duplicate or delay any packet. The two hosts do this work, not the routers between them.
- A connection is named by four numbers: the client's address and port, and the server's address and
  port. The kernel keeps one socket for each connection.
- TCP numbers bytes, not packets. An ACK names the next byte expected, and it is cumulative, so a later
  ACK covers a lost one.
- A sender finds a loss in two ways: the retransmission timeout expires, or three duplicate ACKs arrive.
  Duplicate ACKs are quicker, but they need later segments to get through.
- The receive window protects the receiver, and the congestion window protects the network. The data in
  flight may never exceed the smaller of the two.
- The congestion window doubles each round trip in slow start and then grows by one segment per round
  trip. Reno halves it when duplicate ACKs reveal a loss and restarts from one segment after a timeout.
- A connection opens with SYN, SYN-ACK and ACK, which announce both starting numbers and agree the
  options. It closes one direction at a time, each with a FIN and an ACK.
- The side that sends the first FIN waits in TIME-WAIT. A RST means there is no such connection, while
  silence usually means that something on the path dropped the packet.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Segment | A piece of the byte stream with its TCP header, carried in one packet | What TCP promises |
| 4-tuple | The client's address and port plus the server's, which together name one connection | Ports: which conversation is this? |
| Socket | The kernel's block of state for one connection: sequence numbers, buffers, timers and congestion state | Ports: which conversation is this? |
| Initial Sequence Number (ISN) | The random 32-bit number at which each side starts counting its bytes | Sequence numbers: counting bytes |
| Cumulative ACK | An acknowledgment that names the next byte expected and so covers every byte before it | Acknowledgments: "I have everything up to here" |
| Selective Acknowledgment (SACK) | Blocks on an ACK that list the byte ranges received beyond a gap | Acknowledgments: "I have everything up to here" |
| Retransmission timeout (RTO) | The wait, a little above the round-trip time, after which unacknowledged data is resent | Resending: the timer and the quicker clue |
| Fast retransmit | Resending a segment at once after three duplicate ACKs | Resending: the timer and the quicker clue |
| Receive window (rwnd) | The number of free bytes the receiver can still accept | The receive window: don't overfill my inbox |
| Congestion window (cwnd) | The sender's own limit on data in flight, based on what the network seems able to carry | The congestion window: don't overfill the road |
| Slow-start threshold (ssthresh) | The window size at which doubling gives way to one more segment per round trip | A worked trace: the congestion window, round trip by round trip |
| TIME-WAIT | The state in which the side that closed first waits, in case a FIN is resent or old packets arrive | The life of a connection and its state machine |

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
   starting at 3,001 in its receive buffer and, with SACK, reports that it holds bytes 3,001–4,000.
   On the wire that SACK block reads left edge 3001, right edge 4001: the right edge is the first
   byte *after* the block, the same "next byte" convention as the ACK number.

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
- `tcp-flow-control-receive-window`: a full buffer, zero windows and window probes.
- `tcp-flow-control-window-scaling`: the window scale option and windows past 64 KB.
- `tcp-flow-control-bdp`: the bandwidth-delay product, and a receive buffer that grows to reach it.
- `tcp-reading-congestion`: congestion collapse, where delay comes from, and how Reno, CUBIC and BBR decide.
- `tcp-congestion-control-slow-start`: the congestion window at work.
- `tcp-congestion-control-aimd`: Reno's sawtooth, and Reno sharing a link with CUBIC.
- `tcp-congestion-control-bbr`: a sender that models the path instead of waiting for loss.
- `tcp-queues-ecn-bufferbloat`: a big router queue that turns an upload into delay.
- `tcp-queues-ecn-fq-codel`: active queue management that keeps the round trip low under load.
- `tcp-queues-ecn-ecn`: marking packets instead of dropping them.
- `tcp-segments-latency-pmtud`: choosing the MSS, and learning the path's MTU from an ICMP message.
- `tcp-segments-latency-mss-clamping`: a path MTU black hole, and the smaller MSS that avoids it.
- `tcp-segments-latency-nagle`: delayed ACK meeting the Nagle algorithm.
- `tcp-segments-latency-keepalives`: probes that notice a dead path on a quiet connection.
- `tcp-segments-latency-offloads`: why a capture on the sender shows segments bigger than the link carries.
- `tcp-network-conditions`: what delay, jitter, loss and link rate each do to a transfer.
- `tcp-reading-performance`: the limits on a transfer, and a method to find which one applies.
- `tcp-troubleshooting`: reading the failure signatures above in sockets and captures.

## Reference

- [RFC 9293](https://www.rfc-editor.org/rfc/rfc9293.html): TCP, August 2022, which obsoletes RFC 793 (Abstract, Introduction); §3.1 header and checksum, §3.4.1 initial sequence numbers, §3.5 Figure 7 simultaneous open, §3.8.6.3 delayed acknowledgments
- [RFC 793](https://www.rfc-editor.org/rfc/rfc793.html): the original TCP specification, whose RST check needed only an in-window sequence number, dated September 1981 (§1.1: TCP assumes only an unreliable datagram service below it)
- Leiner, Cerf, Clark, Kahn, Kleinrock, Lynch, Postel, Roberts and Wolff, ["A Brief History of the Internet"](https://arxiv.org/html/cs/9901011), Internet Society 1997 (arXiv cs/9901011): NCP relied on the ARPANET and had no end-to-end error control; Kahn's ground rules (no internal changes, best effort, resend from the source, gateways keep no flow state); Cerf joins in spring 1973; the May 1974 paper's single TCP; the split into TCP, IP and UDP after packet voice work; the January 1, 1983 switch-over (Introduction, why TCP exists)
- [RFC 791](https://www.rfc-editor.org/rfc/rfc791.html): IP, September 1981; §1.2: no mechanisms for end-to-end reliability, flow control or sequencing (Introduction, why TCP exists)
- [RFC 6528 §1, §3](https://www.rfc-editor.org/rfc/rfc6528.html): sequence-number attacks (Morris 1985) and the ISN = M + F() formula with a 4-microsecond clock
- [Linux `net/core/secure_seq.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/core/secure_seq.c?h=v6.8): SipHash of the 4-tuple plus a clock in 64 ns ticks
- [RFC 7323 §2.3, §5](https://www.rfc-editor.org/rfc/rfc7323.html): the 2³⁰-byte window limit and PAWS
- [RFC 1122 §4.2.3.2](https://www.rfc-editor.org/rfc/rfc1122.html#page-96) and [RFC 5681 §4.2](https://www.rfc-editor.org/rfc/rfc5681.html#section-4.2): when to send ACKs, the 0.5 s limit and immediate ACKs for out-of-order data
- [Linux `include/net/tcp.h`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h?h=v6.8): `TCP_DELACK_MIN` 40 ms, `TCP_DELACK_MAX` 200 ms, `TCP_RTO_MIN` 200 ms, `TCP_RTO_MAX` 120 s
- [RFC 5681 §3.1–3.2](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.1) and [RFC 6928 §2](https://www.rfc-editor.org/rfc/rfc6928.html#section-2): the rules and the initial window behind the worked congestion-window trace; [RFC 9438 §4.6](https://www.rfc-editor.org/rfc/rfc9438.html#section-4.6): CUBIC's cut to 70%
- [RFC 6298 §2–3](https://www.rfc-editor.org/rfc/rfc6298.html): the RTO formula, the 1 s initial and minimum RTO, Karn's algorithm
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_retries2` (924.6 s), `tcp_syn_retries` (6), `tcp_syn_linear_timeouts` (4, read on the lab VM's kernel 6.8: the SYN retry card), `tcp_fin_timeout`, `tcp_challenge_ack_limit`
- [RFC 5961 §3–4](https://www.rfc-editor.org/rfc/rfc5961.html): exact-match RST, challenge ACKs, SYN on an established connection
- [CVE-2016-5696](https://nvd.nist.gov/vuln/detail/CVE-2016-5696): the challenge-ACK side channel
- [RFC 5128 §3.4](https://www.rfc-editor.org/rfc/rfc5128.html#section-3.4): TCP hole punching through NATs
- [RFC 8200 §8.1](https://www.rfc-editor.org/rfc/rfc8200.html#section-8.1): the IPv6 pseudo-header
- [RFC 1071](https://www.rfc-editor.org/rfc/rfc1071.html): computing the Internet checksum
- [RFC 6093 §3.4, §5](https://www.rfc-editor.org/rfc/rfc6093.html): the urgent mechanism, middleboxes that clear it, and advice not to use it
- [RFC 2018 §3](https://www.rfc-editor.org/rfc/rfc2018.html#section-3): SACK block edges
- V. Jacobson (Lawrence Berkeley Laboratory) and M. Karels (University of California at Berkeley), ["Congestion Avoidance and Control"](https://ee.lbl.gov/papers/congavoid.pdf), SIGCOMM 1988, slightly revised: why a fixed factor on the average round trip fails under load
- [RFC 9112 §9](https://www.rfc-editor.org/rfc/rfc9112.html#section-9): HTTP/1.1, a default connection of TCP over IP on port 80; [RFC 9113 §1](https://www.rfc-editor.org/rfc/rfc9113.html#section-1): HTTP/2 uses fewer TCP connections and doesn't address TCP head-of-line blocking; [RFC 9114 §1](https://www.rfc-editor.org/rfc/rfc9114.html#section-1): HTTP/3 over QUIC; [RFC 9000](https://www.rfc-editor.org/rfc/rfc9000.html): QUIC packets are carried in UDP datagrams (Introduction)
- [RFC 4253 §4.1](https://www.rfc-editor.org/rfc/rfc4253.html#section-4.1): SSH servers normally listen on TCP port 22; [RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3): BGP listens on TCP port 179 (Introduction)
