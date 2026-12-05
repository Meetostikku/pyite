# Ping, traceroute and ICMP

## Scenario

`client` can't reach `server`. Between them are three routers: `r1` (the client's gateway),
`r2` and `r3`, all running FRR. Traffic to the server is meant to go the long way, through
`r2`. There's also a direct cable from `r3` back to `r1`, meant for traffic coming back.

Ping and traceroute are the first two tools anyone reaches for when "it doesn't work". You'll learn
what they really send, how to read every line they print, and how to tell "the packet didn't get
there" from "the answer couldn't get back". Then you'll fix the network and decode the error
messages it sends you.

| Node | Role | Addresses |
|---|---|---|
| `client` | a PC | `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | gateway router (FRR) | eth1 `192.168.1.1/24` → client; eth2 `10.0.1.0/31` → r2; eth3 `10.0.3.0/31` → r3 |
| `r2` | router (FRR) | eth1 `10.0.1.1/31` → r1; eth2 `10.0.2.0/31` → r3 |
| `r3` | router (FRR) | eth1 `10.0.2.1/31` → r2; eth2 `192.168.2.1/24` → server; eth3 `10.0.3.1/31` → r1 |
| `server` | a server | `192.168.2.10/24`, gateway `192.168.2.1` |

`r1` sends everything it doesn't know to `r2` (a default route). `r2` knows both local area networks (LANs). `r3`'s own
setup is part of the puzzle.

## Concepts for this lab

Ping and traceroute both rely on the **Internet Control Message Protocol (ICMP)** and the Internet
Protocol version 4 (IPv4) **Time to Live (TTL)** field. IPv4 itself is best-effort and silent: if a
router has no route or a packet's TTL expires, IPv4 simply drops the packet. ICMP (Request for
Comments, RFC, 792) is the diagnostic companion that lets routers and hosts report reachability,
timing, and delivery failures back to the sender. For the wider header and encapsulation picture,
see `basics-reading-headers-encapsulation`.

### The ICMP header, Echo messages and error payloads (RFC 792)

ICMP rides directly inside IPv4 with **Protocol number `1`** (no Transmission Control Protocol or
User Datagram Protocol header). Every ICMP message begins with a 4-byte common header followed by
4 bytes whose meaning depends on the message type:

```figure
type: header
title: ICMP message (RFC 792)
fields:
  - {name: Type, bits: 8, highlight: true, about: "Kind of message: 8 Echo Request, 0 Echo Reply, 3 Unreachable, 11 Time Exceeded"}
  - {name: Code, bits: 8, highlight: true, about: "Reason within the type"}
  - {name: Checksum, bits: 16, about: "Covers the whole ICMP message"}
  - {name: Rest of Header, bits: 32, about: "Echo: Identifier and Sequence Number. Errors: unused, or next-hop MTU"}
  - {name: Data, bytes: var, about: "Echo: the ping payload. Errors: the original IPv4 header and first 8 bytes"}
```

| Field | Size | Purpose |
|---|---|---|
| `Type` | 1 byte | Category of message (`0` Echo Reply, `3` Destination Unreachable, `8` Echo Request, `11` Time Exceeded) |
| `Code` | 1 byte | Subtype explaining the exact reason (e.g., under Type `3`: `0` Net, `1` Host, `3` Port, `4` Fragmentation Needed, `13` Administratively Prohibited) |
| `Checksum` | 2 bytes | Covers the entire ICMP header and payload |
| `Rest of Header` | 4 bytes | For Echo: 16-bit **Identifier** (matches a specific `ping` process) + 16-bit **Sequence Number** (`1, 2, 3…`). For errors: unused (`0`) or Next-Hop Maximum Transmission Unit (MTU) |

`ping` sends an **ICMP Echo Request** (`Type 8, Code 0`) with an Identifier, an incrementing
Sequence Number, and a 56-byte payload (64 bytes of ICMP total). Every IPv4 stack is required to
answer with an **ICMP Echo Reply** (`Type 0, Code 0`) copying the Identifier, Sequence Number, and
payload verbatim (RFC 1122 §3.2.2). In `ping` output (`64 bytes from 192.168.1.1: icmp_seq=1 ttl=64
time=0.522 ms`), `icmp_seq` detects lost or reordered packets, `time` measures round-trip delay, and
`ttl` reveals how many hops remained on the *return* packet. Because the kernel answers Echo itself,
a successful ping proves Layer 3 reachability—not that any application port is open.

Every ICMP **error** message (`Type 3` Destination Unreachable and `Type 11` Time Exceeded) embeds
the **original IPv4 header plus at least the first 8 bytes of the original payload** (RFC 792; RFC
1812 §4.3.2.3). Those 8 bytes hold the original UDP or TCP source and destination ports (or the
original ICMP Identifier and Sequence Number), which is how `ping` and `traceroute` match an
incoming error from a middle router back to the exact probe that triggered it. Each Destination
Unreachable code isolates a different failure point: `3/0` (**Net Unreachable**) means a router has
no route, `3/1` (**Host Unreachable**) means the last-hop router's Address Resolution Protocol
(ARP) failed on the destination LAN, and `3/3` (**Port Unreachable**) means the packet reached the
destination host but nothing is listening on that UDP port.

### How traceroute maps a path

Every IPv4 packet starts with a **TTL** (64 on Linux, 128 on Windows). Each router decrements TTL
by 1 before forwarding; if TTL reaches `0`, the router discards the packet and sends **ICMP Time
Exceeded** (`Type 11, Code 0`) back to the source (RFC 1812 §5.3.1). `traceroute` turns that
loop-prevention counter into a hop-by-hop map by sending probes with `TTL = 1`, then `2`, then `3`,
and recording which router expires each probe:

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

- On Linux, `traceroute` sends **UDP** probes to high unused ports (`33434` and incrementing). Each
  intermediate router returns **Time Exceeded** (`11/0`). When a probe finally reaches the
  destination host, nothing listens on that UDP port, so the host replies with **Port Unreachable**
  (`3/3`)—signalling `traceroute` to stop. (`traceroute -I` and Windows `tracert` use ICMP Echo
  Requests and stop on Echo Reply `0/0` instead.)
- Each router sets the source IP of its ICMP error to the **outgoing interface** toward the sender
  (RFC 1812 §4.3.2.4). Flags such as `-n` (skip Domain Name System, DNS, lookups), `-q1` (one probe
  per hop), and `-w1` (1-second wait) keep traces fast, while annotations like `!N` (Net
  Unreachable) and `!H` (Host Unreachable) show the exact ICMP error returned on that line.

### Asymmetric routing, stars (`*`) and rate limiting

IP routing is **independent in each direction**: packets can take `r1 → r2 → r3` on the way out and
`r3 → r1` on the way back. Three diagnostic clues follow directly from this:

- **Missing return route:** If a router along the path has no route back to the sender, it cannot
  deliver its Time Exceeded message, so `traceroute` prints `*` even though the forward link works.
  Running `traceroute` from *both* ends immediately separates a forward break from a missing return
  route.
- **ICMP rate limiting:** Generating ICMP errors consumes router control-plane processor time, so
  routers and Linux hosts rate-limit them (`icmp_ratelimit = 1000 ms` after a short burst). Stars
  (`* * *`) on intermediate hops followed by a successful final hop mean rate limiting or filtering,
  **not** packet loss on the data path.
- **Reply TTL clue:** Because the destination starts its Echo Reply at its own initial TTL (64 on
  Linux), subtracting the received `ttl=` value from 64 counts the routers on the *return* path. For
  example, `ttl=62` means two return hops (`r3` and `r1`), even when the forward trace crosses three
  routers (`r1`, `r2`, and `r3`).

## Before you start

- `basics-packets-frr`: layers, the time to live (TTL) and what a router changes in a packet.
- `basics-ipv4-addressing-frr`: subnets, gateways and Address Resolution Protocol (ARP).

Two tasks ask you to write an answer into a file under `/root/answers/` on `client`; the checks
read it. Every host also has an `eth0` on the `172.20.20.x` management network. Ignore it.

## Part 1 — What ping sends

### The idea

Ping asks a computer "are you there?" and times the answer. It's like a sonar ping: send a sound,
wait for the echo, and the delay tells you how far away it is.

Ping doesn't use a special program on the other end. Every Internet Protocol (IP) device
understands the Internet Control Message Protocol (ICMP), a small set of messages that IP uses to talk about itself. Ping
sends an ICMP **echo request**, and the target sends back an **echo reply** carrying the same data
(Request for Comments (RFC) 792).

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

```text
64 bytes from 192.168.1.1: icmp_seq=1 ttl=64 time=0.522 ms
64 bytes from 192.168.1.1: icmp_seq=2 ttl=64 time=0.127 ms
64 bytes from 192.168.1.1: icmp_seq=3 ttl=64 time=0.061 ms
--- 192.168.1.1 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2064ms
```

| Part of the line | Means |
|---|---|
| `64 bytes` | the size of the reply's ICMP message (56 bytes of data plus an 8-byte header) |
| `icmp_seq=1` | the sequence number this reply matches |
| `ttl=64` | the TTL left in the *reply* when it arrived; Part 3 uses this |
| `time=0.522 ms` | the round trip: request out, reply back |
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

## Part 2 — TTL and how traceroute finds each router

### The idea

Ping tells you whether the far end answers, but not where a packet goes on the way. Traceroute
does, by misusing a safety feature.

Every IP packet carries a TTL. Each router takes one off, and a router that takes it to zero
throws the packet away and sends the sender an ICMP **time exceeded** message (type 11) from its
own address (`basics-packets-frr`). Traceroute sends packets with TTL 1, then 2, then 3, so each one
dies one router further along, and each router that kills one tells you its address.

It's like finding out how far a letter gets by paying for one stop, then two, then three, and
asking each post office to send you a postcard when the postage runs out.

```show
title: Traceroute, one TTL at a time
text: Each probe dies one router further on, and that router sends back "time exceeded".
simulate:
  - {from: client, to: r1, label: "probe TTL 1", color: "#e8590c"}
  - {from: r1, to: client, label: "time exceeded", at: 0.8, color: "#c92a2a"}
  - {path: [client, r1, r2], label: "probe TTL 2", at: 2, color: "#e8590c"}
  - {from: r2, to: r1, label: "time exceeded", at: 3.4, color: "#c92a2a"}
  - {from: r1, to: client, label: "time exceeded", at: 4.1, color: "#c92a2a"}
```

On Linux, the probes are User Datagram Protocol (UDP) packets sent to unusual port numbers
(33434 and up), which nothing listens on. That's on purpose: Part 4 shows how it lets traceroute
recognise when it has reached the end.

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

```text
 1  192.168.1.1  0.430 ms
 2  10.0.1.1  0.058 ms
 3  *
 4  *
```

Line 2 is `10.0.1.1`, `r2`'s side of the `r1`–`r2` link. Each line is one TTL: the address that
sent "time exceeded", and how long that took. The trace never reaches the server, and from hop 3
on there's only `*`. That's the subject of Part 3.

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

```text
 1  192.168.2.1  0.083 ms !N
```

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_pi/command/iri-cr-book/iri-s8.html
```

Read FRR's `show ip route` output left to right: the leading letter is the route source (`C` =
connected interface subnet, `L` = local, the router's own address on that subnet, `S` = static
route), `>` means the route is selected as best, `*` means
it is installed in the kernel forwarding table, `[AD/metric]` is the Administrative Distance and
metric (`[1/0]` for a static route), and the rest shows `is directly connected, ethX` or `via
<next-hop>, ethX`. There's nothing for `192.168.1.0/24`. `r3` is meant to send traffic for `client`
straight back to `r1` over the `r1`–`r3` link.

**Task 3.** Give `r3` a route to `client`'s LAN, `192.168.1.0/24`, via `r1`'s end of the
`r1`–`r3` link, `10.0.3.0`. Then ping and trace again:

```on:r3
configure terminal
ip route 192.168.1.0/24 10.0.3.0
end
show ip route 192.168.1.0/24
```

```bash on:client
ping -c2 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
```

### What happened

```text
64 bytes from 192.168.2.10: icmp_seq=1 ttl=62 time=0.156 ms
...
 1  192.168.1.1  0.024 ms
 2  10.0.1.1  0.017 ms
 3  10.0.3.1  1.403 ms
 4  192.168.2.10  0.048 ms
```

Two clues show the way back is different from the way there:

- **Hop 3 is `10.0.3.1`,** `r3`'s address on the `r1`–`r3` link, a cable your probes never
  crossed. A router signs its "time exceeded" with the address of the interface it sends the
  message *out of*, and `r3` now sends everything for `client` out of that cable.
- **The reply's `ttl=62`.** The server starts at 64. The trace shows three routers on the way
  there, but only two took one off the reply: `r3` and `r1`.

The forward path was fine all along. A real network with a missing return route looks exactly like
a broken link until you trace from both ends.

### What if you trace with the defaults?

Run a plain traceroute, with three probes per hop and the usual timeout. Then run the quick one and
the plain one again, straight after each other:

```bash on:client
traceroute -n 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10; traceroute -n 192.168.2.10
```

The first plain trace may well come out clean. The last one, run hard on the heels of another, looks
like this:

```text
 1  192.168.1.1  0.014 ms  0.006 ms *
 2  10.0.1.1  0.015 ms  0.007 ms *
 3  10.0.3.1  0.010 ms  0.005 ms *
 4  * * *
 5  * * *
 ...
 9  * 192.168.2.10  0.273 ms  0.045 ms
```

Now the server appears to be at hop 9, with stars in between. Traceroute sends many probes at once
to save time. The server answers each one with an ICMP error, and Linux limits how fast it sends
those to any one destination: a small burst, then about one per second. The trace just before used
up the burst, so most answers were dropped. The routers' third answers went missing for the same
reason.

Routers do the same, so answering probes can't keep them from forwarding traffic. Stars on hops
*after* a working one usually mean "too busy to answer", not "broken": if the last line reaches the
target, the path works.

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

`r3` owns `192.168.2.0/24`, so it tried to deliver: it sent ARP requests for `.99` for about three
seconds, got no answer, and gave up with host unreachable. It signed the message `10.0.3.1`, the
address facing `r1`, for the same reason as hop 3 in Part 3: that's the interface it sends
`client`'s traffic out of. Before Task 3, `r3` couldn't have told you at all.

> **Think about it:** many firewalls drop all ICMP "to be safe". Which of the messages in this
> lab would a user behind one never see, and what would they see instead?

## Implementation notes

- **Probes.** Linux `traceroute` sends UDP probes by default; `traceroute -I` sends ICMP echo
  requests instead, and Windows `tracert` always does. The TTL trick and the "time exceeded"
  answers are the same; only the way the trace ends differs (an echo reply instead of port
  unreachable).
- **Source address.** All three routers run FRR, which leaves ICMP to the Linux kernel, so they
  all sign their ICMP errors with the address of the interface they send them out of. That's why
  a trace from `server` shows `r1` as `10.0.1.0`: `r1` sends its answers to the server out of its
  `r2` link. Some routers can be set to use the address the probe arrived on instead.
- **Rate limits.** Linux limits ICMP errors to about one per second per destination
  (`/proc/sys/net/ipv4/icmp_ratelimit`, 1000 ms), after a short burst. Big routers limit them too,
  because every answer is work their control software has to do.
- **The management network.** All three routers delete their default route to the lab's management
  network (`eth0`) when they start. On `r1` that lets its own default route to `r2` win; on `r2`
  and `r3` it means a packet with no route gets a real "net unreachable".

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check basics-ping-traceroute-frr
```

## Further consideration

1. A trace to a website shows stars at hops 5 to 9 and then reaches the site at hop 10. A friend
   says hops 5 to 9 are "down". How would you explain what's really going on?
2. Your ping replies arrive with `ttl=52` but the trace shows 14 routers on the way there. What can
   you say about the way back?
3. A firewall team wants to drop all ICMP at the network edge. Which useful things break? (Think
   about "time exceeded", "unreachable", and `basics-packets-frr` Part 4.)
4. If routers signed "time exceeded" with the address the probe *arrived on*, would traceroute's
   output be easier or harder to read? What would you lose?

## Reference

- [RFC 792](https://www.rfc-editor.org/rfc/rfc792): ICMP message types and codes, echo, unreachable and time exceeded (Parts 1, 2 and 4)
- [RFC 1122 §3.2.2](https://www.rfc-editor.org/rfc/rfc1122#section-3.2.2): what hosts must do with ICMP, and that echo must be answered (Parts 1 and 4)
- [RFC 1812 §4.3](https://www.rfc-editor.org/rfc/rfc1812#section-4.3): ICMP from routers, source address choice and rate limiting (Parts 3 and 4)
- [traceroute(8)](https://man7.org/linux/man-pages/man8/traceroute.8.html): probe types, `-q`, `-w`, `-m` and the `!N`/`!H` markers (Parts 2 and 3)
- [icmp(7)](https://man7.org/linux/man-pages/man7/icmp.7.html): Linux ICMP rate limiting, `icmp_ratelimit` and `icmp_ratemask` (Part 3)
