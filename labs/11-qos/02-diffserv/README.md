# DiffServ classification and marking

## Before you start

- `qos-primer`: queues, marks, per-hop behaviours and trust boundaries.
- `routing-static`: the routers here forward with static routes.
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

The line is a veth pair, so `r1` uses a Linux traffic shaper to make it behave like a 4 Mbit/s
line: everything Linux does with queues is set up with `tc` ("traffic control") in each router's
Linux shell, not in `vtysh`.

## Concepts for this lab

This section covers what the Parts rely on. `qos-reading-diffserv-classes` goes deeper into the
DiffServ model and its classes, and `qos-primer` has the overview.

### Where a packet's delay comes from

A packet crossing a router to a slower line meets four delays:

| Delay | What it is | On this lab's 4 Mbit/s line |
|---|---|---|
| **serialisation** | putting the bits on the wire, one after another | a 1,500-byte packet is 12,000 bits: 3 ms |
| **queueing** | waiting for the packets ahead of it | 100 full-size packets ahead: 300 ms |
| **propagation** | the signal travelling the distance | `r2` adds 10 ms each way to stand in for it |
| **processing** | the router deciding where it goes | microseconds, ignored here |

Only queueing changes with load, and only where traffic arrives faster than the line can send:
the **bottleneck**. Here that's `r1` eth2, fed by a LAN far faster than the 4 Mbit/s line. Quality
of Service (QoS) is the art of deciding *who waits* in that one queue. It can't create capacity.

**Jitter** is the variation in delay from packet to packet. A call sends a small packet every
20 ms; if one arrives after 25 ms and the next after 300 ms, the phone's playout buffer runs dry
and the speech breaks up, even with no packet lost.

### What a call needs

A typical voice call (the G.711 codec) sends 50 packets a second, each 160 bytes of sound plus 40
bytes of Internet Protocol (IP), User Datagram Protocol (UDP) and Real-time Transport Protocol (RTP) headers: about 80 kbit/s, two percent of
this line. Voice needs almost no bandwidth, but it needs it *now*: under about 150 ms one way
(recommendation G.114 of the International Telecommunication Union, ITU-T), with little jitter and almost no loss. A file upload is the opposite: it wants all
the bandwidth and doesn't mind waiting. Treating them the same is what breaks the call.

### The DS field

The second byte of every IPv4 header (and the Traffic Class byte of IPv6) was once the Type of
Service byte. DiffServ redefined it (Request for Comments (RFC) 2474 and RFC 3168):

| Bits | Name | Used for |
|---|---|---|
| top 6 | **DSCP**, Differentiated Services Code Point | the class: which treatment the packet should get |
| bottom 2 | **ECN**, Explicit Congestion Notification | routers marking congestion instead of dropping |

Tools print the whole byte, so the DSCP appears shifted left by two: DSCP × 4 = the ToS byte.
Expedited Forwarding (EF), DSCP 46, is `0xb8`; `AF41`, DSCP 34, is `0x88`; best effort is `0x00`.

### The classes a network agrees on

DSCP is a number; what it means is a convention. RFC 4594 suggests a set most networks start from:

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

### Edge and interior

A **DiffServ domain** is a network that agrees on these meanings. Its routers have two jobs:

```mermaid
flowchart LR
  H["hosts:<br/>marks not trusted"] --> E["edge router:<br/>classify, mark,<br/>police, remark"]
  E --> I1["interior router:<br/>reads the DSCP,<br/>queues by class"]
  I1 --> I2["interior router:<br/>reads the DSCP,<br/>queues by class"]
```

- **Edge** routers **classify** each packet (by the port it arrived on, addresses, ports, or a
  trusted mark), **mark** the DSCP, and **condition** traffic: police it to a rate or remark it. This
  is the slow, careful work, done once. Where the edge decides whose marks to believe is the
  **trust boundary**.
- **Interior** routers only read the six bits and give each class its **per-hop behaviour** (PHB):
  which queue, what priority, what share, which drops first.

A mark alone changes nothing. It becomes a treatment only at a router that has queues configured to
read it, and only matters at a router where a queue actually forms.

### How Linux builds it: qdiscs, classes and filters

On a Linux router, `tc` (traffic control) builds the queues:

- A **qdisc** (queueing discipline) is attached to an interface. The **root** qdisc handles packets
  leaving it; the special `clsact` qdisc adds hooks for packets **arriving** (ingress), where marking
  and remarking happen.
- Some qdiscs have **classes** under them, each with its own qdisc: a tree. In this lab, `htb`
  shapes the whole line to 4 Mbit/s, `prio` under it has two bands, and each band is a simple
  first-in, first-out queue (`pfifo`) of up to 100 packets.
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
effort**, the Default Per-Hop Behaviour (PHB) of Request for Comments (RFC) 2474 §4.1.

```show
title: A call's packet waits behind an upload
text: "Simulated. One queue at r1 eth2, first come, first served. Run the two tests below to see it for real."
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

A phone call tolerates about 150 ms one way (recommendation G.114) before people talk over each other. A quarter of a
second each way, plus jitter, is the "breaking up" staff hear.

### The mark: six bits in the IP header

To treat the call better, `r1` must first know which packets are the call. Looking deep into every
packet at every router is slow, so Differentiated Services (DiffServ) does it once, at the edge, and
writes the answer into the packet: the **Differentiated Services Code Point (DSCP)**, the top six
bits of the second byte of the Internet Protocol (IP) header (RFC 2474 §3). The bottom two bits
belong to Explicit Congestion Notification (ECN), so a marker must leave them alone.

```figure
type: header
title: The first 32 bits of the IPv4 header (RFC 791 §3.1, RFC 2474 §3, RFC 3168 §5)
fields:
  - {name: Version, bits: 4, value: 4, about: "IP version"}
  - {name: IHL, bits: 4, short: IHL, about: "Internet Header Length, in 32-bit words"}
  - {name: DSCP, bits: 6, highlight: true, about: "Differentiated Services Code Point: the traffic class"}
  - {name: ECN, bits: 2, about: "Explicit Congestion Notification: left alone by a marker"}
  - {name: Total Length, bits: 16, about: "Size of the whole packet in bytes"}
```

Tools often print the whole byte, the old Type of Service (ToS) byte, so learn to read it. DSCP 46,
**Expedited Forwarding (EF)** in RFC 3246 §2.7, is binary `101110`; shifted up past the two ECN bits
it's `10111000`, which `tcpdump` prints as `tos 0xb8`. DSCP 34, `AF41`, prints as `tos 0x88`.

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
text: "Live: phone's pings crossing the WAN. After Task 1 they leave r1 marked EF; the capture shows tos 0xb8."
live:
  link: r1:eth2
  filter: icmp
  match: request
  label: "ICMP from phone"
  color: "#1c7ed6"
simulate:
  - {from: phone, to: r1, label: "DSCP 0", color: "#1c7ed6"}
  - {path: [r1, r2, server], label: "DSCP 46 (EF)", color: "#2b8a3e", at: 0.8}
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

## Part 2 — Giving the mark a meaning

### Per-hop behaviour

DiffServ doesn't say "EF goes first". It says each DSCP selects a **per-hop behaviour**, the
treatment every router in the network agrees to give it (RFC 2474 §2, §4), and each router builds that
treatment from its own queues. For EF, RFC 3246 §2 asks that the class leave each router at least as
fast as an agreed rate, whatever else is queued, so its packets barely wait. The usual way to build
it is a strict priority queue.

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
title: EF takes the priority band
text: "Simulated: what Task 2 changes in r1's queue."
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

**Predict:** what will the phone's ping be during the upload once EF has its own band? And what does
the upload lose?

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
Every busy queue after it (Task 2) reads six bits and applies the behaviour the network agreed for
them. `r2` and any router beyond it can do the same with no knowledge of phones.

> **Think about it:** band `10:1` always goes first. What happens to the upload if something sends
> 5 Mbit/s of EF?

## Part 3 — The trust boundary

### Anyone can write six bits

The DSCP is just bits, and any program can set them. A backup tool that marks its own traffic EF,
because a forum said it makes backups faster, now jumps ahead of every call. So a network decides
where marks are believed: the **trust boundary** (RFC 2474 §7.1: boundary nodes must make sure
traffic entering is marked appropriately). Inside it, routers act on marks without question. At it,
marks from untrusted sources are **remarked**, rewritten to what policy says they should be.

Like priority boarding at an airport: the airline prints "priority" on the boarding pass at check-in,
and the gate believes the pass. Passengers don't get to write it on themselves.

The marks `r1` writes on the voice LAN are trustworthy. Marks arriving from the data LAN are not.

```show
title: A laptop marks itself EF
text: "Simulated. The backup's own EF marks, before and after Task 3."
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
`10:1`. Strict priority made it worse than best effort could: if the backup could send 5 Mbit/s,
band `10:2` would never be served at all (the scheduling lab, `qos-queuing-aqm`, shows that
starvation and how to cap it).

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
   boundaries, for example between a campus and a data centre?

## Reference

- [RFC 4594 §2.3, Figure 3](https://www.rfc-editor.org/rfc/rfc4594#section-2.3): service classes and their recommended DSCPs (Concepts)
- [RFC 2597](https://www.rfc-editor.org/rfc/rfc2597): Assured Forwarding classes and drop precedence (Concepts)
- [RFC 8622](https://www.rfc-editor.org/rfc/rfc8622): the Lower-Effort PHB, DSCP 1 (Concepts)
- [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168#section-5): the two ECN bits (Concepts)
- [RFC 2474 §3, §4, §7](https://www.rfc-editor.org/rfc/rfc2474): the DS field and DSCP, the Default PHB and class selectors, boundary nodes (Parts 1–3)
- [RFC 2475 §2.3](https://www.rfc-editor.org/rfc/rfc2475): classifiers and markers at the edge of a DiffServ domain (Part 1)
- [RFC 3246 §2, §2.7, §3](https://www.rfc-editor.org/rfc/rfc3246): Expedited Forwarding, codepoint 101110, and why EF must be policed at the boundary (Parts 2–3)
- [RFC 2597 §6](https://www.rfc-editor.org/rfc/rfc2597): the Assured Forwarding codepoints such as AF41 (Part 1)
- [RFC 4594 §1.5, §4](https://www.rfc-editor.org/rfc/rfc4594): which applications go in which class: telephony EF, conferencing AF4x (Parts 1, 3)
- [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168#section-5): the two ECN bits a marker must leave alone (Part 1)
- [G.114](https://www.itu.int/rec/T-REC-G.114): one-way delay a conversation tolerates (Part 1)
- [tc-pedit(8)](https://man7.org/linux/man-pages/man8/tc-pedit.8.html), [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html), [tc-prio(8)](https://man7.org/linux/man-pages/man8/tc-prio.8.html), [tc-csum(8)](https://man7.org/linux/man-pages/man8/tc-csum.8.html): rewriting the DSCP, matching it, the priority scheduler
- [Cisco IOS QoS command reference, S](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html) and [N–P](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-n1.html): `set dscp`, `service-policy`, `priority`
