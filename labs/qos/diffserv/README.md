# DiffServ classification and marking

## Introduction

**What it is.** Differentiated Services (DiffServ) is how most networks give some traffic better
treatment than the rest. The edge of the network decides what each packet is, a call or an upload,
and writes that class into the packet's header as a six-bit number, the Differentiated Services Code
Point (DSCP). Every router after that treats the packet by its mark, with no list of calls to keep.
`qos-primer` tells the module's story, and `qos-reading-diffserv-classes` explains the model in full;
this lab builds it on real routers.

**Where it came from.** The byte the mark lives in is older than DiffServ. Early commercial routers
generally did not implement the 1981 precedence levels ([Request for Comments (RFC) 2474
§4.2.1](https://www.rfc-editor.org/rfc/rfc2474.html#section-4.2.1)). DiffServ redefined the byte in
December 1998, in [RFC 2474](https://www.rfc-editor.org/rfc/rfc2474.html). The authors of the
first specification of its voice class, Expedited Forwarding (EF), described it as a virtual leased
line ([RFC 2598 §1](https://www.rfc-editor.org/rfc/rfc2598.html#section-1)); Concepts explains what
that means.

**Where it's used today.** The guidance for web browsers that make calls with Web Real-Time
Communication (WebRTC) names three kinds of network where DSCP marks help: private wide-area
networks, home broadband uplinks, where home routers often support preferential treatment based on
DSCP, and wireless networks ([RFC 8837 §1](https://www.rfc-editor.org/rfc/rfc8837.html#section-1)).

**Where this lab fits.** This is the first hands-on lab of the QoS module. It marks calls, gives the
mark a meaning on a busy line, and guards the mark at the trust boundary. `qos-policing-shaping`
comes next and holds traffic to a rate, and `qos-queuing-aqm` builds the queues behind the marks.

## Before you start

- `qos-primer`: queues, marks, per-hop behaviors and trust boundaries.
- `routing-static`: static routes and next hops; the routers here forward with static routes.
- `tcp-queues-ecn-bufferbloat` (optional): why a full queue is delay for everyone.

## Scenario

A branch office has two Local Area Networks (LANs): a voice LAN for the desk phones and a data LAN
for laptops. Router `r1` connects both to head office over a 4 megabit per second (Mbit/s) Wide Area
Network (WAN) line to the provider's router `r2`. Calls go to the call server `server`. Staff say
calls break up whenever someone uploads a file.

In this lab you make the call's packets say what they are, give that label a meaning on the busy
line, and stop a laptop from claiming the same label for itself.

| Node | Role | Interfaces |
|---|---|---|
| `phone` | desk phone (host) | eth1 `192.168.1.10/24`, gateway `192.168.1.1` |
| `pc` | laptop (host) | eth1 `192.168.3.10/24`, gateway `192.168.3.1` |
| `r1` | office router (FRR) | eth1 `192.168.1.1/24` voice LAN; eth3 `192.168.3.1/24` data LAN; eth2 `10.0.1.0/31` WAN → r2, shaped to 4 Mbit/s |
| `r2` | provider router (FRR) | eth1 `10.0.1.1/31`; eth2 `192.168.2.1/24`; adds 10 ms each way |
| `server` | call server (host) | eth1 `192.168.2.10/24`, gateway `192.168.2.1` |

The line is a veth pair (two virtual Ethernet interfaces joined like the ends of a cable), so `r1`
uses a Linux traffic shaper to make it behave like a 4 Mbit/s line: everything Linux does with
queues is set up with `tc` ("traffic control") in each router's Linux shell, not in `vtysh`.

## Concepts for this lab

This section covers what the Parts rely on. `qos-primer` has the overview, and
`qos-reading-diffserv-classes` goes deeper into the Differentiated Services (DiffServ) model and its
classes.

### Where a packet's delay comes from

A packet crossing a router to a slower line meets four delays:

| Delay | What it is | On this lab's 4 Mbit/s line |
|---|---|---|
| **serialization** | putting the bits on the wire, one after another | a 1,500-byte packet is 12,000 bits: 3 ms |
| **queueing** | waiting for the packets ahead of it | 100 full-size packets ahead: 300 ms |
| **propagation** | the signal traveling the distance | `r2` adds 10 ms each way to stand in for it |
| **processing** | the router deciding where it goes | microseconds, ignored here |

Only queueing changes with load. And it changes only where traffic arrives faster than the line
can send it: the **bottleneck**. Here that's `r1` eth2, fed by a LAN far faster than the 4 Mbit/s
line. Quality of Service (QoS) is the art of deciding *who waits* in that one queue. It can't
create capacity.

That also explains why QoS is so often an *access line* story. Local networks and provider cores
tend to run with capacity to spare; the class guidelines, written in 2006, put their usual load at
10 percent at most. The line between them is the narrow part, and usually the expensive one, so that
is where queues form and where a few rules do the most good ([Request for Comments (RFC) 4594
§1.2](https://www.rfc-editor.org/rfc/rfc4594.html#section-1.2)).

**Jitter** is the variation in delay from packet to packet. A call sends a small packet every 20 ms.
Say one packet arrives after 25 ms and the next after 300 ms. The phone's playout buffer (the few
packets it holds back so that it can play them evenly) runs dry in the gap, and the speech breaks
up, even though no packet was lost.

### What a call needs

A typical voice call uses the G.711 codec (a codec turns sound into data and back). It sends 50
packets a second. Each one holds 160 bytes of sound plus 40 bytes of headers: Internet Protocol
(IP), User Datagram Protocol (UDP) and Real-time Transport Protocol (RTP). That's about 80 kilobits
per second (kbit/s), two percent of this line.

Voice needs almost no bandwidth, but it needs it *now*. Recommendation G.114 of the International
Telecommunication Union, ITU-T, says that if one-way delay (mouth to ear, for speech) stays under about
150 ms, most applications feel essentially transparent; its upper limit for network planning is 400 ms
([G.114 §4](https://itu.int/rec/T-REC-G.114-200305-I)).

Voice also wants little jitter and almost no loss. A file upload is the opposite: it wants all the
bandwidth and doesn't mind waiting. Treating them the same is what breaks the call.

### The DS field

The second byte of every IPv4 header was once the Type of Service (ToS) byte. IPv6 has the same
byte, called Traffic Class. DiffServ renamed it the Differentiated Services (DS) field and split it
in two (Request for Comments (RFC) 2474 and RFC 3168):

| Bits | Name | Used for |
|---|---|---|
| top 6 | **DSCP**, Differentiated Services Code Point | the class: which treatment the packet should get |
| bottom 2 | **ECN**, Explicit Congestion Notification | routers marking congestion instead of dropping |

The byte was renamed because DiffServ wanted to use it differently. The 1981 design let a packet ask
for a precedence level, and for low delay, high throughput or high reliability, from a fixed list
([RFC 791 §3.1](https://www.rfc-editor.org/rfc/rfc791.html#section-3.1)). DiffServ kept the byte and
dropped the fixed meanings. The six bits are now just a number that each network looks
up in its own table, so a new kind of service needs a new table entry and not a new header ([RFC
2474 §3](https://www.rfc-editor.org/rfc/rfc2474.html#section-3)).

Tools print the whole byte, so the DSCP appears shifted left by two bits: DSCP × 4 = the ToS byte.
Expedited Forwarding (EF), DSCP 46, prints as `0xb8`. `AF41`, DSCP 34, prints as `0x88`. Best
effort prints as `0x00`. Part 1 works through one of these bit by bit.

### The classes a network agrees on

DSCP is a number; what it means is a convention. RFC 4594 suggests a set most networks start from. In
the last column, **strict priority** means the class is always served first, and a cap is a limit on
its rate:

| Class | DSCP | Value | For | Typical treatment |
|---|---|---|---|---|
| Network Control | `CS6` | 48 | routing protocols | its own guaranteed share |
| Telephony | **`EF`** | 46 | voice | strict priority, with a cap |
| Signaling | `CS5` | 40 | call setup | a guaranteed share |
| Multimedia Conferencing | **`AF41`**, `AF42`, `AF43` | 34, 36, 38 | video calls | a guaranteed share |
| Low-Latency Data | `AF21`, `AF22`, `AF23` | 18, 20, 22 | interactive applications | a guaranteed share |
| High-Throughput Data | `AF11`, `AF12`, `AF13` | 10, 12, 14 | backups, transfers | a guaranteed share |
| Standard | `DF`, also `CS0` | 0 | everything else | best effort |
| Lower Effort | `LE` | 1 | bulk traffic that may starve (RFC 8622) | only what's left over |

Three families make up those names:

- **Class Selector** (`CS`) codepoints, `CS0` to `CS7`, are the old IP Precedence values with three zero bits
  after them (`CS`*x* = 8*x*), so old equipment that reads only three bits still sorts them sensibly.
- **Assured Forwarding**, `AF`*xy* (RFC 2597): four classes *x*, each with three **drop
  precedences** *y*. When a class's queue fills, `AF`*x*3 is dropped before `AF`*x*2, before `AF`*x*1.
  The value is 8*x* + 2*y*: `AF41` is 32 + 2 = 34.
- **Expedited Forwarding**, `EF` (RFC 3246): low delay, low jitter, low loss.

The families reflect different customers. Expedited Forwarding was first described as a virtual
leased line: a small, steady stream that crosses the network as if it had its own wire ([RFC 2598
§1](https://www.rfc-editor.org/rfc/rfc2598.html#section-1)). Assured Forwarding is for a company
that wants a certain rate assured and would also like to send more when there's room, knowing the
extra is the first to be dropped when there isn't ([RFC 2597
§1](https://www.rfc-editor.org/rfc/rfc2597.html#section-1)). And the class selectors are there so
that older equipment could join in from the start.

### Edge and interior

A **DiffServ domain** is a network that agrees on these meanings. Its routers have two jobs:

```mermaid
flowchart LR
  H["hosts:<br/>marks not trusted"] --> E["edge router:<br/>classify, mark,<br/>police, remark"]
  E --> I1["interior router:<br/>reads the DSCP,<br/>queues by class"]
  I1 --> I2["interior router:<br/>reads the DSCP,<br/>queues by class"]
```

- **Edge** routers **classify** each packet (by the port it arrived on, addresses, ports, or a
  trusted mark), **mark** the DSCP, and **condition** traffic: police it (drop what exceeds a rate) or
  remark it (rewrite its mark). This is the slow, careful work, done once. Where the edge decides whose marks to believe is the
  **trust boundary**.
- **Interior** routers only read the six bits and give each class its **per-hop behavior** (PHB):
  which queue, what priority, what share, which drops first.

The Parts build both jobs on `r1`: the edge's marking in Part 1, the interior's queueing in Part 2,
and the trust boundary's remarking in Part 3.

Splitting the work this way was the whole point of DiffServ. The design before it, Integrated
Services, reserved capacity for each call at every router, and the routers had to remember every
call. DiffServ's authors wanted a network that could grow, so they kept the complicated work at the
boundary, where there are fewer flows (separate conversations, such as one call), and left the busy
middle with one quick lookup ([RFC 2475
§1.1](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.1) and
[§1.4](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.4)).

What was lost is the guarantee for one call. DiffServ protects the *class*. If the voice class is
sized for ten calls and an eleventh starts, all eleven share the damage, unless something like the
call server turns it away.

### How Linux builds it: qdiscs, classes and filters

On a Linux router, `tc` (traffic control) builds the queues:

- A **qdisc** (queueing discipline) is attached to an interface. The **root** qdisc handles packets
  leaving it; the special `clsact` qdisc adds hooks for packets **arriving** (ingress), where marking
  and remarking happen.
- Some qdiscs have **classes** under them, each with its own qdisc: a tree. In this lab:
  - `htb` shapes the whole line to 4 Mbit/s;
  - `prio` under it has two **bands**, its name for classes ranked by priority;
  - each band is a simple first-in, first-out queue (`pfifo`) of up to 100 packets.
- **Filters** decide which class a packet goes to, here a `flower` filter that matches the DSCP.
- Every qdisc and class has a **handle**, `major:minor`: `10:` is the `prio` qdisc, `10:1` and
  `10:2` its bands.

```mermaid
flowchart TD
  R["root htb 1:<br/>r1 eth2"] --> C["class 1:10<br/>4 Mbit/s"]
  C --> P["prio 10:"]
  P --> B1["band 10:1<br/>pfifo 101:"]
  P --> B2["band 10:2<br/>pfifo 102:"]
  F["flower filter at 10:"] -. "EF" .-> B1
```

## Part 1 — Writing the class into the packet

### Best effort at a busy line

Every packet towards head office waits in one queue on `r1` eth2, first come, first served. While
the line is quiet, a packet waits for nobody. When `pc` uploads faster than 4 Mbit/s, the queue
fills up, and the phone's packets wait their turn behind up to 100 upload packets. That's **best
effort**, the Default PHB of RFC 2474 §4.1.

```show
title: A call's packet waits behind an upload
text: "One queue at r1 eth2, first come, first served. Run Upload from pc (10 s) and Phone pings server together to watch the real pings join the upload on r1's WAN link, or step through it."
live: {link: "r1:eth2", filter: "ICMP", match: "request", label: "call (phone's ping)", color: "#1c7ed6"}
start:
  ports:
    r1:eth2: {text: "1 queue · FIFO", tone: info}
simulate:
  - caption: pc uploads faster than the 4 Mbit/s line can carry, so packets pile up in r1's queue towards r2.
    send:
      - {path: [pc, r1], label: "upload", color: "#e8590c"}
    ports: {r1:eth2: {text: "queue: 100 pkts", tone: warn}}
  - caption: A packet from phone arrives. r1 can't tell it from the upload, so it joins the back of the same line.
    send:
      - {path: [phone, r1], label: "call", color: "#1c7ed6"}
  - caption: It leaves only after every upload packet ahead of it, a quarter of a second later.
    send:
      - {path: [r1, r2, server], label: "call (late)", color: "#1c7ed6"}
```

Use **Tests**: run **Phone pings server** alone, then start **Upload from pc (10 s)** and, while it
runs, **Phone pings server** again. Or by hand, in two terminals:

```bash on:pc
iperf3 -c 192.168.2.10 -t 10 -b 10M | grep -E 'sender|receiver'
```

```bash on:phone
ping -c 10 -i 0.3 192.168.2.10 | tail -1
```

```text
rtt min/avg/max/mdev = 21.062/23.140/24.944/1.281 ms                  line idle
rtt min/avg/max/mdev = 226.393/272.165/322.254/33.333 ms, pipe 2      during the upload
```

G.114 says that under about 150 ms one way, most applications feel essentially transparent. Only the
way out waits in `r1`'s busy queue, so most of this round trip is one-way delay: about a quarter of
a second. That, plus the jitter, is the "breaking up" staff hear.

```show
title: Where the call's quarter second comes from
text: "Step through the four delays on one call packet, line idle and then during the upload. Or run Phone pings server, alone and then with Upload from pc (10 s), to watch the real pings on r1's WAN link."
live: {link: "r1:eth2", filter: "ICMP", match: "request", label: "call (phone's ping)", color: "#1c7ed6"}
simplifies: Processing delay is left out; r2's 10 ms per direction stands in for distance.
tables:
  "one call packet, phone to server":
    columns: [delay, idle line, during upload]
    rows:
      - [serialization, "< 1 ms", "< 1 ms"]
      - [propagation, 10 ms, 10 ms]
      - [queueing at r1 eth2, 0 ms, "?"]
simulate:
  - caption: Line idle. The call packet is small, so putting it on the 4 Mbit/s wire takes well under a millisecond, and r2 adds its 10 ms.
    send:
      - {path: [phone, r1, r2, server], label: call, color: "#1c7ed6"}
  - caption: The upload arrives from the fast data LAN faster than 4 Mbit/s. The queue on r1 eth2, the bottleneck, fills with up to 100 packets of 1,500 bytes, 3 ms each.
    send:
      - {path: [pc, r1], label: "upload", color: "#e8590c"}
    ports: {r1:eth2: {text: 100 pkts queued, tone: warn}}
  - caption: The call packet waits for all of them, about 300 ms. Only queueing changed, and only at the bottleneck.
    send:
      - {path: [phone, r1, r2, server], label: "call (late)", color: "#1c7ed6"}
    tables: {"one call packet, phone to server": {set: [[queueing at r1 eth2, 0 ms, about 300 ms]]}}
```

### The mark: six bits in the IP header

To treat the call better, `r1` must first know which packets are the call. Looking deep into every
packet at every router is slow. So DiffServ does it once, at the edge, and writes the answer into
the packet: the **DSCP**, the top six bits of the second byte of the IP header (RFC 2474 §3). The
bottom two bits belong to ECN, so a marker must leave them alone.

Writing the answer into the packet has another benefit. Nobody has to tell the routers further on
about this call, and no phone has to learn a new protocol. The architecture's authors asked for
exactly that: it should work with applications as they are, and without signaling every router on
the path ([RFC 2475 §1.3](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.3)).

```figure
type: header
title: The first 32 bits of the IPv4 header
note: "Layout from RFC 791 §3.1, RFC 2474 §3 and RFC 3168 §5."
fields:
  - {name: Version, bits: 4, value: 4, about: "IP version"}
  - {name: IHL, bits: 4, short: IHL, about: "Internet Header Length, in 32-bit words"}
  - {name: DSCP, bits: 6, highlight: true, about: "Differentiated Services Code Point: the traffic class"}
  - {name: ECN, bits: 2, about: "Explicit Congestion Notification: left alone by a marker"}
  - {name: Total Length, bits: 16, about: "Size of the whole packet in bytes"}
```

Tools often print the whole byte, the old ToS byte, so learn to read it. DSCP 46, **EF** in
RFC 3246 §2.7, is binary `101110`. Shifted up past the two ECN bits it's `10111000`, which
`tcpdump` prints as `tos 0xb8`. DSCP 34, `AF41`, prints as `tos 0x88`.

### Classify where you can tell

`r1` can't see a "call" field, but it knows something better: everything on the voice LAN is a phone.
So the rule is "whatever arrives on eth1 is voice: mark it EF". Real networks classify the same way:
by the port or Virtual LAN (VLAN) a packet arrived on, or by addresses and ports when one LAN carries
both.

On Linux, `tc` attaches the rule to the interface's ingress hook (`clsact`). A `flower` filter
matches the packets, `pedit` rewrites the DSCP bits (`retain 0xfc` means "change only the top six"),
and `csum ip` fixes the IP header checksum the rewrite broke.

```show
title: r1 marks the voice LAN EF
text: "Step through one of phone's pings after Task 1, or start the card and run Phone pings server to see the real pings crossing the WAN; after Task 1 the capture shows tos 0xb8."
live:
  link: r1:eth2
  filter: icmp
  match: request
  label: "ICMP from phone"
  color: "#1c7ed6"
simulate:
  - caption: phone sends a ping to server. Like most hosts it leaves the DS field at 0, best effort, and the packet enters r1 on eth1, the voice LAN.
    send:
      - {from: phone, to: r1, label: "DSCP 0", color: "#1c7ed6", pdu: {proto: ICMP echo request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, DSCP: 0 (DF), ECN: "0", tos: "0x00"}, tag: [DSCP, tos]}
    ports: {r1:eth1: {text: "ingress: EF", tone: info}}
  - caption: The flower filter on eth1's ingress matches every IPv4 packet. pedit sets the top six bits to 101110, DSCP 46, Expedited Forwarding, keeps the two ECN bits, and csum fixes the header checksum. The packet leaves eth2 marked EF.
    send:
      - {path: [r1, r2, server], label: "DSCP 46 (EF)", color: "#2b8a3e", pdu: {proto: ICMP echo request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, DSCP: 46 (EF), ECN: "0", tos: "0xb8"}, new: [DSCP, tos], tag: [DSCP, tos]}
```

**Predict:** once the call is marked EF, will its delay during the upload improve?

**Task 1.** Mark everything that arrives on `r1` eth1 EF:

```bash on:r1
tc qdisc add dev eth1 clsact
tc filter replace dev eth1 ingress pref 10 handle 1 protocol ip flower \
  action pedit ex munge ip dsfield set 0xb8 retain 0xfc pipe action csum ip
tc -s filter show dev eth1 ingress
```

```vendors
ios-xe:
  cmd: |
    policy-map VOICE-IN
     class class-default
      set dscp ef
    interface GigabitEthernet0/1
     service-policy input VOICE-IN
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html
```

Check the mark from the far end. `server` pings `phone`, and you capture `phone`'s replies as they
arrive:

```bash on:server
timeout 4 tcpdump -lni eth1 -c1 -v "icmp and src host 192.168.1.10" & sleep 0.5; ping -c2 -W1 192.168.1.10 >/dev/null; wait
```

```text
IP (tos 0xb8, ttl 62, id 3164, offset 0, flags [none], proto ICMP (1), length 84)
    192.168.1.10 > 192.168.2.10: ICMP echo reply, id 533, seq 1, length 64
```

Now run the upload and the phone's pings again.

### What happened

Every packet from the voice LAN now carries `tos 0xb8`: `r1` wrote EF into it at the edge, and
`server`, two hops away, can read it with no knowledge of phones or LANs. The `pedit` statistics in
`tc -s filter show` count each packet rewritten.

But the ping during the upload is just as slow. That's the point of this Part: **a mark is only a
label**. `r1`'s queue on eth2 still serves one line, first come, first served, whatever the label
says. The label only helps where a router has been told what to do with it.

```show
title: pedit rewrites six bits and leaves ECN alone
text: "Step through one phone packet crossing r1 after Task 1. Or run Phone pings server to watch the real EF-marked pings leave r1 eth2."
live: {link: "r1:eth2", filter: "DSCP EF", label: "EF", color: "#2b8a3e"}
tables:
  "r1 eth1 ingress filter":
    columns: [field, value]
    rows:
      - [packets rewritten, "0"]
simulate:
  - caption: phone sends with DSCP 0. The packet enters r1 on ingress interface eth1, where the clsact hook runs the flower filter.
    send:
      - {path: [phone, r1], label: "DSCP 0", color: "#1c7ed6", pdu: {proto: IPv4 ICMP, Source: 192.168.1.10, Destination: 192.168.2.10, tos: "0x00", DSCP: "0", ECN: "00"}}
  - caption: pedit sets the byte to 0xb8 but retains only the top six bits (mask 0xfc), so the two ECN bits are untouched. csum ip fixes the header checksum.
    tables: {"r1 eth1 ingress filter": {set: [[packets rewritten, "1"]]}}
    ports: {r1:eth1: {text: "set EF", tone: ok}}
  - caption: The packet leaves on egress interface eth2 as tos 0xb8, which server can read two hops away.
    send:
      - {path: [r1, r2, server], label: "DSCP 46 (EF)", color: "#2b8a3e", pdu: {proto: IPv4 ICMP, Source: 192.168.1.10, Destination: 192.168.2.10, tos: "0xb8", DSCP: 46 (EF), ECN: "00"}, new: [tos, DSCP]}
  - caption: It still joins the one first-come queue on eth2. Nothing there reads the mark yet, so the call is just as late.
    send:
      - {path: [pc, r1], label: upload, color: "#e8590c"}
    ports: {r1:eth2: {text: "1 queue · FIFO", tone: warn}}
```

```show
title: The mark, as server's capture prints it
text: Step through the check from the far end after Task 1.
simplifies: The command is cut after tcpdump; the two pings that run beside it print nothing.
scene: {type: terminal, host: server, prompt: "#", from: "qos-diffserv Task 1, tcpdump on server (output above)"}
simulate:
  - caption: server captures one of phone's replies. The byte that carries the class (the DS field) reads tos 0xb8, 1011 1000 in binary. The top six bits are 46, the voice class (EF, expedited forwarding); the bottom two, the congestion bits (ECN), are still 00.
    run:
      cmd: timeout 4 tcpdump -lni eth1 -c1 -v "icmp and src host 192.168.1.10"
      out: "IP (tos 0xb8, ttl 62, id 3164, offset 0, flags [none], proto ICMP (1), length 84)"
      hl: {tos 0xb8: ok}
  - caption: The packet came from phone, two routers away (ttl 62 of 64). r1 wrote the mark at the edge, and r2 carried it unchanged.
    run:
      out: "    192.168.1.10 > 192.168.2.10: ICMP echo reply, id 533, seq 1, length 64"
      hl: {192.168.1.10 > 192.168.2.10: info}
```

```quiz
question: "After Task 1, server sees `tos 0xb8` on phone's packets, but the ping during the upload is still about 270 ms. Why?"
choices:
  - text: "A mark is only a label; r1's queue on eth2 is still one first-come queue that ignores it"
    correct: true
    why: "The mark becomes a treatment only where a queue is configured to read it, which is Task 2."
  - text: "pedit only marked the replies, not the requests"
    why: "It marks everything arriving on eth1, the requests included; server's capture shows them."
  - text: "EF only works on IPv6"
    why: "DSCP is in both the IPv4 DS byte and the IPv6 Traffic Class."
```

```quiz
question: "Why does the pedit rule use `retain 0xfc`?"
choices:
  - text: "So only the top six DSCP bits change and the two ECN bits are left alone"
    correct: true
    why: "ECN belongs to congestion signaling; a marker must not touch it."
  - text: "So the rule matches only EF packets"
    why: "Matching is the flower filter's job; retain is a mask on the rewrite."
  - text: "To keep the IP checksum valid"
    why: "That's what `action csum ip` is for; any rewrite of the byte breaks the checksum."
```

## Part 2 — Giving the mark a meaning

### Per-hop behavior

DiffServ doesn't say "EF goes first". It says each DSCP selects a **per-hop behavior**, the
treatment every router in the network agrees to give it (RFC 2474 §2, §4), and each router builds that
treatment from its own queues. For EF, RFC 3246 §2 asks that the class leave each router at least as
fast as an agreed rate, whatever else is queued, so its packets barely wait. The usual way to build
it is a strict priority queue.

The standard stops there on purpose. It says what the packet should experience and leaves the
queueing to the router. Queueing methods keep improving, and vendors build them differently, but the
behavior can stay the same through all of that ([RFC 2474
§1](https://www.rfc-editor.org/rfc/rfc2474.html#section-1)). It's why a Cisco configuration for this
looks nothing like the Linux one, and both are still EF.

`r1` already has two lanes on eth2, both empty of rules:

```bash on:r1
tc qdisc show dev eth2
```

```text
qdisc htb 1: root refcnt 9 r2q 10 default 0x10 direct_packets_stat 0 direct_qlen 1000
qdisc prio 10: parent 1:10 bands 2 priomap 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1
qdisc pfifo 101: parent 10:1 limit 100p
qdisc pfifo 102: parent 10:2 limit 100p
```

```mermaid
flowchart TD
  A["packet for r2"] --> C{"a filter<br/>picks a band?"}
  C -->|"no: priomap"| B2["band 10:2"]
  C -->|yes| B1["band 10:1"]
  B1 --> P["prio: 10:1 always first"]
  B2 --> P
  P --> S["htb: 4 Mbit/s"]
  S --> W["line to r2"]
```

The Hierarchy Token Bucket (HTB) shaper holds the line to 4 Mbit/s. Under it, the `prio` scheduler
always sends from band `10:1` first while it has a packet, and only then from `10:2`. Its `priomap`
sends every packet to `10:2` (band index 1) unless a filter says otherwise, so today the priority band
sits idle.

```show
title: Without a filter, every packet takes the priomap to band 10:2
text: Step through r1's tree on eth2 before Task 2, line by line.
simplifies: The tree's structure only; the shaper's rate and the packet counters are left out.
scene:
  - {type: terminal, host: r1, prompt: "#", from: "qos-diffserv, tc qdisc show on r1 before Task 2 (output above)"}
  - type: table
tables:
  "r1 eth2 tree":
    columns: [qdisc, parent, says]
    rows:
      - ["htb 1:", root, "default 0x10"]
      - ["prio 10:", "1:10", bands 2]
      - ["pfifo 101:", "10:1", limit 100p]
      - ["pfifo 102:", "10:2", limit 100p]
  "prio 10: priomap":
    columns: [priority, band index, band]
    rows:
      - ["0-15 (all 16)", "1", "10:2"]
      - [none, "0", "10:1"]
simulate:
  - caption: The root is htb 1:, the shaper. default 0x10 sends every packet it doesn't classify to its class 1:10.
    run:
      cmd: tc qdisc show dev eth2
      out: "qdisc htb 1: root refcnt 9 r2q 10 default 0x10 direct_packets_stat 0 direct_qlen 1000"
      hl: {default 0x10: info}
    mark: {"r1 eth2 tree": {"htb 1:": info}}
  - caption: Under 1:10 hangs prio 10, with two bands. Its priority map (priomap) has 16 entries, one per Linux priority, and every entry says band index 1.
    run:
      out: "qdisc prio 10: parent 1:10 bands 2 priomap 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1"
      hl: {priomap 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1: warn}
    mark: {"r1 eth2 tree": {"prio 10:": info}, "prio 10: priomap": {"0-15 (all 16)": warn}}
  - caption: Band index 1 is the second band, 10:2. With no filter, every packet, the call marked EF included, waits in the same queue, pfifo 102, behind the upload. No priority maps to 10:1, so it sits idle.
    run:
      out: |
        qdisc pfifo 101: parent 10:1 limit 100p
        qdisc pfifo 102: parent 10:2 limit 100p
      hl: {parent 10:2: warn, parent 10:1: muted}
    mark: {"r1 eth2 tree": {"pfifo 102:": warn, "pfifo 101:": muted}, "prio 10: priomap": {none: muted}}
```

```show
title: EF takes the priority band
text: "What Task 2 changes in r1's queue. After Task 2, run Upload from pc (10 s) and Phone pings server together to watch the real EF pings on r1's WAN link."
live: {link: "r1:eth2", filter: "DSCP EF", label: "call · EF", color: "#2b8a3e"}
start:
  ports:
    r1:eth2: {text: "10:2 full · 10:1 idle", tone: warn}
simulate:
  - caption: The upload fills band 10:2. A filter on r1 now reads each packet's DSCP before it's queued.
    send:
      - {path: [pc, r1], label: "upload · DSCP 0", color: "#e8590c"}
  - caption: phone's packet carries EF, so the filter puts it in band 10:1, which is empty.
    send:
      - {path: [phone, r1], label: "call · EF", color: "#2b8a3e"}
    ports: {r1:eth2: {text: "10:1 → first", tone: ok}}
  - caption: prio sends from 10:1 before 10:2, so the call's packet waits only for the one upload packet already on the wire.
    send:
      - {path: [r1, r2, server], label: "call · EF", color: "#2b8a3e"}
```

**Predict:** once EF has its own band, the call no longer waits behind the upload. How much of the
4 Mbit/s will the upload lose, and will any of its packets still be dropped?

**Task 2.** Add a filter on `r1`'s eth2 queue that sends packets with DSCP EF to band `10:1`. The
`flower` key `ip_tos 0xb8/0xfc` compares only the six DSCP bits:

```bash on:r1
tc filter replace dev eth2 parent 10: pref 10 handle 1 protocol ip flower ip_tos 0xb8/0xfc classid 10:1
tc filter show dev eth2 parent 10:
```

```vendors
ios-xe:
  cmd: |
    class-map match-any VOICE
     match dscp ef
    policy-map WAN-OUT
     class VOICE
      priority
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-n1.html
```

Run the upload and the phone's pings once more, then read the bands:

```bash on:r1
tc -s class show dev eth2
```

```vendors
ios-xe:
  cmd: show policy-map interface GigabitEthernet0/0 output
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s4.html
```

### What happened

```text
rtt min/avg/max/mdev = 20.628/22.091/23.227/0.948 ms         phone, during the upload
class prio 10:1 parent 10: leaf 101:
 Sent 2954 bytes 31 pkt (dropped 0, overlimits 0 requeues 0)
class prio 10:2 parent 10: leaf 102:
 Sent 4429382 bytes 2977 pkt (dropped 12, overlimits 0 requeues 0)
```

The call is back to the idle-line delay, and the upload still gets almost all of the 4 Mbit/s. The
two lanes show why: the phone's packets in `10:1` found an empty queue, while the upload's packets
in `10:2` waited, and lost 12 to a full queue. Nothing about the line changed; only the order
packets leave in.

That's the DiffServ bargain. The edge (Task 1) does the slow work of deciding what a packet is, once.
Every busy queue after it (Task 2) reads six bits and applies the behavior the network agreed for
them. `r2` and any router beyond it can do the same with no knowledge of phones.

<details class="deeper"><summary>Going deeper: how a packet moves through r1's eth2 tree</summary>

Linux queues are *pulled*, not pushed, and that explains why the priority band works even under a
shaper.

1. **Enqueue.** A packet routed out of eth2 is handed to the root qdisc, `htb 1:`. HTB has no
   filter of its own here, so `default 0x10` sends it to class `1:10`, whose child is `prio 10:`.
   `prio` runs its filters: the `flower` rule matches `ip_tos 0xb8/0xfc` (the DSCP bits only, so an
   EF packet with an ECN mark still matches) and picks band `10:1`; anything else falls through to
   the `priomap`, band `10:2`. The packet joins that band's `pfifo`. If the `pfifo` already holds
   100 packets, it is dropped: that's the `dropped 12`.
2. **Dequeue.** When the interface can send, it asks `htb` for a packet. HTB checks its token
   bucket: if class `1:10` has used its 4 Mbit/s, it says "nothing yet", and the packet waits. That
   wait *is* the shaping. If tokens are available, HTB asks `prio` for a packet, and `prio` always
   answers from `10:1` first if it's non-empty.

So the phone's packet never waits behind the upload's 100 packets; it waits at most for the one
packet already being sent (3 ms at 4 Mbit/s) and for HTB's next token. That residual wait is why
real voice designs also keep the *maximum packet size* on slow links small, or fragment big packets.

**Why the shaper must be on `r1`.** The veth "line" has no fixed rate of its own; it reports
10 Gb/s. Without HTB, no queue would ever form at eth2. Packets would leave at once, and the queue
would build somewhere you don't control. A QoS policy only works at the device that owns the
bottleneck queue. That's why routers in front of a slower provider line shape to just under the
line rate.

</details>

> **Think about it:** band `10:1` always goes first. What happens to the upload if something sends
> 5 Mbit/s of EF?

```quiz
question: "After Task 2, the phone's ping during the upload is back to about 22 ms. What did the upload lose?"
choices:
  - text: "Almost nothing: it still gets nearly all of the 4 Mbit/s; only the order packets leave in changed"
    correct: true
    why: "The call's 80 kbit/s goes first; the upload uses the rest, losing a few packets to its own full queue as before."
  - text: "Half the line, reserved for EF"
    why: "Strict priority reserves nothing; an idle 10:1 costs the upload nothing."
  - text: "All its packets in band 10:2 are dropped"
    why: "10:2 is served whenever 10:1 is empty, which is nearly always."
```

```quiz
question: "Which part of the network applies EF's per-hop behavior, and which part decides what is EF?"
choices:
  - text: "Every busy queue applies the behavior by reading six bits; the edge (Task 1) decides once what is EF"
    correct: true
    why: "That split is the DiffServ bargain: slow classification once, cheap treatment everywhere."
  - text: "The server decides, by asking for EF"
    why: "Hosts can ask, but the network decides what to believe."
  - text: "Only the first router; later routers ignore DSCP"
    why: "r2 and any router beyond can apply the same behavior by reading the mark."
```

## Part 3 — The trust boundary

### Anyone can write six bits

The DSCP is just bits, and any program can set them. A backup tool that marks its own traffic EF,
because a forum said it makes backups faster, now jumps ahead of every call.

So a network decides where marks are believed: the **trust boundary**. Inside it, routers act on marks
without question. At it, marks from untrusted sources are **remarked**, rewritten to what policy says
they should be. The boundary nodes must make sure that traffic entering is marked appropriately (RFC
2474 §7.1).

The standard calls the danger by its name: theft of service. Each class gets its good treatment from
capacity set aside for it, so a false mark takes from the packets the capacity was meant for.
Interior routers are not required to check codepoints, so the boundary nodes are the primary line of
defense ([RFC 2474 §7.1](https://www.rfc-editor.org/rfc/rfc2474.html#section-7.1)).

Like priority boarding at an airport: the airline prints "priority" on the boarding pass at check-in,
and the gate believes the pass. Passengers don't get to write it on themselves.

The marks `r1` writes on the voice LAN are trustworthy. Marks arriving from the data LAN are not.

```show
title: A laptop marks itself EF
text: "The backup's own EF marks, before and after Task 3. Run Upload from pc, marked EF (10 s) to watch real EF packets on r1's WAN link: the backup's before Task 3, none of them after."
live: {link: "r1:eth2", filter: "DSCP EF", label: "EF", color: "#c92a2a"}
start:
  ports:
    r1:eth3: {text: "trusted", tone: warn}
simulate:
  - caption: pc's backup marks every packet EF. r1 believes it, so the backup lands in the priority band.
    send:
      - {path: [pc, r1], label: "backup · EF", color: "#c92a2a"}
  - caption: Now the call shares band 10:1 with a full-speed upload, and waits behind it again.
    send:
      - {path: [phone, r1, r2, server], label: "call · EF (late)", color: "#1c7ed6"}
  - caption: After Task 3, r1 rewrites every mark arriving on eth3 to 0 before it reaches the queue.
    send:
      - {path: [pc, r1, r2], label: "backup · DSCP 0", color: "#e8590c"}
    ports: {r1:eth3: {text: "remark → 0", tone: ok}}
```

### What if the laptop marks itself?

Play the attacker first. Run **Upload from pc, marked EF (10 s)** and, while it runs, **Phone pings
server**:

```bash on:pc
iperf3 -c 192.168.2.10 -t 10 -b 10M --dscp EF | grep -E 'sender|receiver'
```

```text
rtt min/avg/max/mdev = 227.791/270.378/315.846/31.030 ms, pipe 2
```

The call is as bad as at the start, and `tc -s class show dev eth2` shows thousands of packets in
`10:1`. Strict priority made it worse than best effort could. If the backup could send 5 Mbit/s,
band `10:2` would never be served at all. The scheduling lab, `qos-queuing-aqm`, shows that
starvation and how to cap it.

**Predict:** you could remark on `r1` eth2, on the way out. Why is the data LAN's ingress, eth3, the
better place?

**Task 3.** Make `r1` eth3 a trust boundary: rewrite the DSCP of everything arriving from the data
LAN to 0.

```bash on:r1
tc qdisc add dev eth3 clsact
tc filter replace dev eth3 ingress pref 10 handle 1 protocol ip flower \
  action pedit ex munge ip dsfield set 0 retain 0xfc pipe action csum ip
```

Run the marked upload and the phone's pings again. To see the remark itself, ping `pc` from
`server` with an EF mark. `pc` answers with the mark it received, and its reply passes `r1` eth3 on
the way back:

```bash on:server
timeout 4 tcpdump -lni eth1 -c2 -v "icmp" & sleep 0.5; ping -c1 -Q 0xb8 -W1 192.168.3.10 >/dev/null; wait
```

### What happened

```text
IP (tos 0xb8, ttl 64, ...) 192.168.2.10 > 192.168.3.10: ICMP echo request
IP (tos 0x0, ttl 62, ...)  192.168.3.10 > 192.168.2.10: ICMP echo reply
```

`pc` still marks EF, but the mark dies at `r1` eth3: the reply leaves `pc` as `tos 0xb8` and reaches
`server` as `tos 0x0`. The backup is back in band `10:2`, and the call has `10:1` to itself again.

Remarking at ingress means the wrong mark never touches a queue on `r1`, and the policy is one rule
per untrusted port, not a list of exceptions on every WAN link. Rewriting to 0 isn't the only choice:
a policy could keep a known video app's `AF41` and reset only EF, or move bulk traffic to a
less-than-best-effort class. What matters is that the decision is made once, here, by the network.

```show
title: The EF mark dies at r1 eth3
text: "Step through the check after Task 3, server pinging pc with an EF mark. Or start the card and run Server pings pc, marked EF to watch the real request and reply cross r1's WAN link."
live: {link: "r1:eth2", filter: "ICMP", match: "request|reply"}
simplifies: The echo request also crosses r1 eth3, but egress; only ingress on eth3 remarks.
simulate:
  - caption: server sends an echo request marked EF, tos 0xb8.
    send:
      - {path: [server, r2, r1, pc], label: "request · EF", color: "#2b8a3e", pdu: {proto: IPv4 ICMP, Source: 192.168.2.10, Destination: 192.168.3.10, tos: "0xb8"}}
  - caption: pc, a Linux host, copies the request's mark into its reply, so the reply leaves pc as EF.
    send:
      - {path: [pc, r1], label: "reply · EF", color: "#e8590c", pdu: {proto: IPv4 ICMP, Source: 192.168.3.10, Destination: 192.168.2.10, tos: "0xb8"}}
  - caption: The reply enters r1 on ingress interface eth3, the trust boundary. pedit rewrites the DSCP to 0 before it reaches any queue.
    ports: {r1:eth3: {text: "remark → 0", tone: ok}}
  - caption: server receives it as tos 0x0. The backup's EF marks die the same way, and the call has 10:1 to itself again.
    send:
      - {path: [r1, r2, server], label: "reply · DSCP 0", color: "#868e96", pdu: {proto: IPv4 ICMP, Source: 192.168.3.10, Destination: 192.168.2.10, tos: "0x00"}, new: [tos]}
```

```show
title: Two lines of server's capture after Task 3
text: Step through the check as tcpdump on server prints it.
simplifies: The command is cut after tcpdump (the EF ping beside it prints nothing); fields after ttl are trimmed, as above.
scene: {type: terminal, host: server, prompt: "#", from: "qos-diffserv Task 3, tcpdump on server (output above)"}
simulate:
  - caption: server's ping, sent with -Q 0xb8, leaves marked with the voice class (EF), towards pc.
    run:
      cmd: timeout 4 tcpdump -lni eth1 -c2 -v "icmp"
      out: "IP (tos 0xb8, ttl 64, ...) 192.168.2.10 > 192.168.3.10: ICMP echo request"
      hl: {tos 0xb8: info}
  - caption: pc copied the mark into its reply, but the reply arrives as tos 0x0. r1's ingress rule on eth3, the trust boundary, rewrote it. ttl 62 shows it crossed r1 and r2.
    run:
      out: "IP (tos 0x0, ttl 62, ...)  192.168.3.10 > 192.168.2.10: ICMP echo reply"
      hl: {tos 0x0: ok}
```

```quiz
question: "Why remark at r1 eth3, the data LAN's ingress, rather than on eth2 on the way out?"
choices:
  - text: "The wrong mark never touches a queue on r1, and it's one rule per untrusted port instead of exceptions on every WAN link"
    correct: true
    why: "Remarking at egress would need the WAN rule to tell phone EF from laptop EF, which the packet itself can't show."
  - text: "Linux can't rewrite DSCP on egress"
    why: "It can; the reason is policy design, not capability."
  - text: "eth2 is shaped, so filters there are ignored"
    why: "Task 2's filter runs on eth2's tree; filters there work fine."
```

```quiz
question: "pc's backup marks itself EF and r1 trusts it. Why is that worse than best effort for the call?"
choices:
  - text: "The backup lands in the priority band with the call, so the call waits behind it, and the rest of the traffic could starve"
    correct: true
    why: "Strict priority serves 10:1 first; a 10 Mbit/s EF flood keeps it full, so the call is late again and 10:2 may never be served."
  - text: "r1 drops all EF packets once there are too many"
    why: "Nothing polices EF here; that cap comes in qos-queuing-aqm."
  - text: "It isn't; the backup simply runs faster"
    why: "The ping during the marked upload went back to about 270 ms."
```

## Implementation notes

- **Linux echo replies copy the request's mark.** A Linux host answers a ping with the same ToS byte
  the request carried, which is what made Task 3's check possible. Other systems may reply with 0;
  don't build a test on it without checking.
- **`tc` or nftables.** On a Linux router you can also mark with nftables (a rule ending in
  `ip dscp set ef`). This lab uses `tc pedit` so marking and queuing live in one tool; unlike
  nftables, `pedit` leaves the IP checksum to you (`action csum ip`).
- **`prio` and the old ToS bits.** Without filters, `prio` sorts by the socket priority Linux derives
  from the pre-DiffServ ToS bits, not from the DSCP. That's why this lab maps every value to one
  band (`priomap 1 1 …`) and uses explicit DSCP filters.
- **Vendors** do the same in a policy applied to an interface, for example `set dscp ef` in a Cisco
  policy-map. Many switches also have a per-port "trust DSCP" setting: the trust boundary as one
  line of switch config.

## Summary

- You saw a call's packets wait behind an upload. Only queueing delay changed, and only at the
  bottleneck, where traffic arrives faster than the line can send it.
- The DSCP is the top six bits of the DS byte. Tools print the whole byte, which is the DSCP times four.
- You marked everything from the voice LAN as Expedited Forwarding at the edge, and the call was just as
  slow. A mark is only a label.
- You gave the mark a meaning with a filter that sends it to a priority band. The call returned to the
  idle-line delay, and the upload kept almost all of the line.
- The edge classifies once. Every busy queue after it reads six bits and applies the behavior the
  network agreed on.
- A laptop that marks its own traffic lands in the priority band and spoils the call again.
- You made the data LAN's ingress a trust boundary, which rewrites its marks to 0 before they reach any
  queue.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Bottleneck | The place where traffic arrives faster than the line can send it | Where a packet's delay comes from |
| Jitter | The variation in delay from packet to packet | Where a packet's delay comes from |
| DSCP | The top six bits of the DS field, which name the packet's class | The DS field |
| Expedited Forwarding (EF) | The class for voice: low delay, low jitter, low loss | The classes a network agrees on |
| Assured Forwarding (AF) | Four classes, each with three drop precedences | The classes a network agrees on |
| Edge router | Classifies, marks and conditions traffic, once | Edge and interior |
| Per-hop behavior (PHB) | The treatment a router gives a class | Edge and interior, Part 2 |
| Qdisc | A queueing discipline, attached to an interface | How Linux builds it |
| Band | One of the ranked queues of the priority scheduler | How Linux builds it, Part 2 |
| Trust boundary | Where the network decides whose marks to believe | Part 3 |
| Remarking | Rewriting a mark to what policy says it should be | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check qos-diffserv
```

## Further consideration

1. A softphone runs on the laptop, on the data LAN. How would you classify its calls without
   trusting every mark from that LAN, and what could a user do to fool your rule?
2. Your traffic enters the provider's network at `r2`. What should the provider do with your EF marks,
   and what would you have to agree with them for your calls to keep priority across their core?
3. A Virtual Private Network (VPN) tunnel wraps your packets in a new IP header. Which DSCP does the
   outer header carry, and what does that mean for queues inside the tunnel's path?
4. If every class is marked at the edge, why do networks still reclassify at some internal
   boundaries, for example between a campus and a data center?

## Reference

- [RFC 4594 §1.5, §2.3 (Figure 3), §4](https://www.rfc-editor.org/rfc/rfc4594.html#section-2.3): service classes and their recommended DSCPs, and which applications go in which class: telephony EF, conferencing AF4x (Concepts, Parts 1, 3)
- [RFC 2597 §6](https://www.rfc-editor.org/rfc/rfc2597.html): Assured Forwarding classes, drop precedence and codepoints such as AF41 (Concepts, Part 1)
- [RFC 8622](https://www.rfc-editor.org/rfc/rfc8622.html): the Lower-Effort PHB, DSCP 1 (Concepts)
- [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5): the two ECN bits a marker must leave alone (Concepts, Part 1)
- [RFC 2474 §3, §4, §7](https://www.rfc-editor.org/rfc/rfc2474.html): the DS field and DSCP, the Default PHB and class selectors, boundary nodes (Parts 1–3)
- [RFC 2475 §2.3](https://www.rfc-editor.org/rfc/rfc2475.html): classifiers and markers at the edge of a DiffServ domain (Part 1)
- [RFC 3246 §2, §2.7, §3](https://www.rfc-editor.org/rfc/rfc3246.html): Expedited Forwarding, codepoint 101110, and why EF must be policed at the boundary (Parts 2–3)
- [ITU-T G.114 (05/2003)](https://itu.int/rec/T-REC-G.114-200305-I), §4: 400 ms planning limit; below about 150 ms one way most applications feel essentially transparent (Concepts, Part 1)
- [RFC 791 §3.1](https://www.rfc-editor.org/rfc/rfc791.html#section-3.1): the 1981 precedence and delay, throughput and reliability bits (Concepts)
- [RFC 2475 §1.4](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.4): comparison with Integrated Services/RSVP (Concepts)
- [tc-pedit(8)](https://man7.org/linux/man-pages/man8/tc-pedit.8.html), [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html), [tc-csum(8)](https://man7.org/linux/man-pages/man8/tc-csum.8.html): rewriting the DSCP, matching it, fixing the checksum
- [Cisco IOS QoS command reference, S](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html) and [N–P](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-n1.html): `set dscp`, `service-policy`, `priority`
- [tc-htb(8)](https://man7.org/linux/man-pages/man8/tc-htb.8.html) and [tc-prio(8)](https://man7.org/linux/man-pages/man8/tc-prio.8.html): the `default` class, and the priority scheduler's bands and `priomap` (Part 2 and its Going deeper fold)
- [Linux kernel `drivers/net/veth.c`](https://github.com/torvalds/linux/blob/master/drivers/net/veth.c): veth reports 10 Gb/s (Going deeper: r1's eth2 tree)
- [RFC 4594 §1.2](https://www.rfc-editor.org/rfc/rfc4594.html#section-1.2): where congestion usually is: access lines rather than local networks and backbones (Concepts)
- [RFC 2474 §4.2.1](https://www.rfc-editor.org/rfc/rfc2474.html#section-4.2.1), [§1](https://www.rfc-editor.org/rfc/rfc2474.html#section-1), [§7.1](https://www.rfc-editor.org/rfc/rfc2474.html#section-7.1): the history of IP Precedence, why behaviors are standardized, theft of service (Introduction, Concepts, Parts 2–3)
- [RFC 2475 §1.1](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.1), [§1.3](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.3): scaling by keeping complexity at the boundary, and the requirements behind the design (Concepts, Part 1)
- [RFC 2598 §1](https://www.rfc-editor.org/rfc/rfc2598.html#section-1) and [RFC 2597 §1](https://www.rfc-editor.org/rfc/rfc2597.html#section-1): what EF and AF were meant for (Introduction, Concepts)
- [RFC 8837 §1](https://www.rfc-editor.org/rfc/rfc8837.html#section-1): networks where DSCP marks help WebRTC traffic: private wide-area networks, residential broadband uplinks, wireless networks (Introduction)
