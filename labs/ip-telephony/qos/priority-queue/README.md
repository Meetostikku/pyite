# A priority queue for voice on a slow WAN

## Introduction

**Where we are.** This series, *Voice QoS on the routers*, protects a branch office's calls on a
slow Wide Area Network (WAN) line. In `voip-qos-marking` the voice got the Expedited Forwarding
(EF) mark and the signaling Class Selector 5 (CS5). A mark on its own changes nothing: a router
still has to act on it.

**The problem.** When a line is full, packets wait in a queue, and a voice packet stuck behind a
file upload arrives late or not at all. Voice needs a lane of its own that is always served first,
and that lane must be capped so that marked traffic can't take the whole line.

**Where it came from.** That lane is what EF was defined for, first in RFC 2598 (Request for
Comments 2598) in 1999 and again in RFC 3246 in 2002; `voip-reading-voice-quality-and-qos` tells
who wrote them and why the second replaced the first.

**Where this lab fits.** It is the second and last lab in the qos series of the Internet Protocol
(IP) telephony module, after `voip-qos-marking`. The pbx-features series comes next, from
`voip-pbx-features-voicemail`.

## Before you start

This lab assumes you know how packets get their priority marks, and have seen a router hold packets in more
than one queue. These lessons cover that:

- `voip-qos-marking`: the marks this lab acts on (its solution is applied).
- `qos-queuing-aqm`: the same scheduler, with more classes and AQM (Active Queue Management).

Use two terminals: `pc` for the upload, `alice` for the call. Uploads are bounded: the commands below
run iperf3 for at most 22 seconds, offering at most 10 Mbit/s, and the shaped line carries 2.

## Scenario

The branch's packets now cross the WAN (Wide Area Network) with marks this network chose. They sit
in the DS (Differentiated Services) byte of each IP (Internet Protocol) header:

- alice's voice and the PBX's (Private Branch Exchange) voice, carried as RTP (the Real-time
  Transport Protocol), are marked EF (Expedited Forwarding).
- Signaling, SIP (the Session Initiation Protocol), is marked CS5 (Class Selector 5).
- Everything else is CS0, the default.

Nothing acts on the marks yet, and the line to head office has been plenty fast.

In this lab the line becomes what a real branch has: 2 Mbit/s. You'll shape `r1`'s WAN interface to
that rate, fill it with an upload from `pc`, and listen to the call fall apart. Then you'll give EF a
strict-priority lane in front of the upload, and cap that lane so it can't take the whole line.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua, marks EF and CS3, Class Selector 3) | `10.0.1.11/24` (voice LAN, local area network) |
| `pc` | branch computer, the bulk sender | `10.0.3.10/24` (data LAN) |
| `r1` | branch router (FRR): trust boundary, and now the WAN queue on eth2 | eth1 `10.0.1.1/24`; eth2 `10.0.0.0/31` → r2; eth3 `10.0.3.1/24` |
| `r2` | head office router (FRR) | eth1 `10.0.0.1/31`; eth2 `10.0.10.1/24`; eth3 `10.0.20.1/24` |
| `pbx` | Asterisk PBX, echo test on 600 | `10.0.10.10/24` |
| `srv` | head office file server, iperf3 on ports 5201 and 5202 | `10.0.20.10/24` |

The queue goes on `r1` eth2, so it acts on traffic from the branch towards head office: alice's
voice, her SIP and pc's upload. The way back is not shaped in this lab.

**What's real here, and what stands in.** The delays, losses and counters in this lab are measured
on real packets. What stands in:

- **The slow line is made, not bought.** The `r1`–`r2` link is a virtual cable between containers,
  much faster than 2 Mbit/s. Task 1 makes r1 *send* no faster than 2 Mbit/s, which builds the same
  queue a real slow line would. Only the branch-to-head-office direction is slowed.
- **The queue is Linux's.** `r1` runs FRR (the FRRouting suite) for routing, but the queue is built
  by the Linux kernel's traffic control, `tc`. A vendor router builds the same thing with its own
  commands; the `vendors` blocks show Cisco's.
- **The phone is software.** alice is pjsua with no speaker or microphone: it plays a test tone into
  each call. You "listen" by reading its statistics, not with your ears.
- **The traffic is generated.** iperf3, a network throughput tester, plays the part of a backup job
  or a big upload.

## Concepts for this lab

`qos-reading-rates-and-queues` and `voip-reading-voice-quality-and-qos` cover these in depth; this
lab reuses the tc layout of `qos-queuing-aqm`.

### Where the queue forms

**The gist:** when packets arrive faster than a line can send them, they wait in line.

A router can only send as fast as its outgoing line. When packets arrive faster than that, the extra
wait in a **queue** on the outgoing interface. A first-in, first-out (FIFO) queue serves them in
arrival order, whatever their mark. It's a single checkout lane: a voice packet that arrives behind
100 packets of an upload waits for all 100.

**Why the queue is the part worth fixing.** The Expedited Forwarding (EF) specification, Request for Comments (RFC) 3246,
names two main causes of delay in a packet network: the fixed time a signal takes to cross a long
link, and the time packets spend queued in routers and switches. The first is a fixed property of the
topology. So delay and jitter are smallest when queuing delay is smallest.

EF's aim is that its packets usually meet short or empty queues. To get that, EF packets must be served at
least as fast as they arrive at an interface, whatever the load of other traffic
([RFC 3246 §1](https://www.rfc-editor.org/rfc/rfc3246.html#section-1)).

In a real branch the slow part is often the provider's access line. The queue then forms in the
provider's box, where you can't control it. So the branch router **shapes**: it sends no faster than
the contracted rate itself. The queue then forms on `r1`, where you can decide how it is served.

### Scheduling

**The gist:** with several queues, something must choose which one sends next.

That something is a **scheduler**. A **strict-priority** scheduler always serves its top queue first.
It serves the next queue only when the one above is empty. A voice packet in the top queue then waits
for at most one packet: the one already on the wire.

The price: anything in the top queue can starve everything below it. So the top queue must be
**policed**: held to a rate, with the excess dropped. That pair, a strict queue plus a policer, is
what the reading calls LLQ (Low-Latency Queuing).

The EF specification makes the policer part of the deal. If EF is built with something that can
preempt other traffic without limit, a priority queue for example, the device must also have a way
to limit the damage EF can do to the rest, such as a token bucket rate limiter, and traffic over the
limit must be discarded ([RFC 3246 §2.10](https://www.rfc-editor.org/rfc/rfc3246.html#section-2.10)).

Its implementation notes call a priority queue the canonical way to build EF, and name the one
delay it can't remove: a full-size packet of other traffic that has already started onto the wire when
the EF packet arrives. A weighted round robin scheduler also works, but usually adds more delay,
because of the time it spends serving the other queues
([RFC 3246, Appendix: Implementation Examples](https://www.rfc-editor.org/rfc/rfc3246.html)).

### The tools on r1

Linux traffic control (`tc`) builds the queue from **qdiscs** (queueing disciplines). A qdisc is one
building block of a queue. They nest: each sits under a parent, named by a number like `1:` or
`10:`.

- `htb` (Hierarchical Token Bucket, tc-htb(8)): a class with `rate 2mbit ceil 2mbit` sends no faster
  than 2 Mbit/s. It is the shaper.
- `pfifo limit 100`: a plain FIFO of up to 100 packets.
- `prio` (tc-prio(8)): strict priority between bands 10:1, 10:2 and 10:3, served in that order.
- `flower` filters pick a band by the DS byte (`ip_tos 0xb8/0xfc` is EF). A `police` action on a
  filter drops what exceeds a rate.

## Part 1 — A slow line and one queue

### The idea

Shape `r1`'s WAN interface to 2 Mbit/s with a single FIFO under it, as many branch routers are set up
by default. Then see what one TCP (Transmission Control Protocol) upload does to it.

```show
title: One queue, an upload and a voice packet
text: Step through r1's WAN queue as pc's upload fills it.
simplifies: The queue is drawn with a handful of packets; r1's holds up to 100.
start:
  ports: {r1:eth2: {text: "FIFO · 2 Mbit/s", tone: info}}
tables:
  "r1 eth2: the queue":
    columns: [place in line, packet, mark]
    rows: []
simulate:
  - caption: pc's upload sends faster than 2 Mbit/s. r1 can't forward it all at once, so the extra waits in the queue on eth2.
    send:
      - {from: pc, to: r1, label: "TCP · CS0", color: "#868e96"}
      - {from: pc, to: r1, label: "TCP · CS0", color: "#868e96", at: 0.3}
    tables: {"r1 eth2: the queue": {set: [["1", upload, CS0], ["2", upload, CS0], ["…", upload, CS0]]}}
  - caption: An RTP packet from alice arrives marked EF. A FIFO doesn't read marks, so it joins the back of the queue, here the 100th and last place.
    send:
      - {from: alice, to: r1, label: "RTP · EF", color: "#e8590c"}
    tables: {"r1 eth2: the queue": {set: [["100", "alice's RTP", EF]]}}
  - caption: It leaves only after every upload packet ahead of it. The next voice packet finds the queue full and is dropped. Late voice and lost voice are what break up the call.
    send:
      - {from: r1, to: r2, label: "TCP · CS0", color: "#868e96"}
      - {from: r1, to: r2, label: "RTP · EF (late)", color: "#e8590c", at: 0.6}
      - {from: alice, to: r1, label: "RTP · EF", color: "#e8590c", at: 0.3, drop: "queue full"}
    ports: {r1:eth2: {text: "FIFO · full", tone: bad}}
```

### See it

**Task 1.** Shape `r1` eth2 to 2 Mbit/s, with one FIFO of 100 packets under the shaper:

```bash on:r1
tc qdisc del dev eth2 root 2>/dev/null || true
tc qdisc add dev eth2 root handle 1: htb default 10
tc class add dev eth2 parent 1: classid 1:10 htb rate 2mbit ceil 2mbit
tc qdisc add dev eth2 parent 1:10 handle 10: pfifo limit 100
tc -s class show dev eth2
```

```vendors
ios-xe:
  cmd: |
    policy-map WAN-SHAPE
     class class-default
      shape average 2000000
    interface Gi0/0
     service-policy output WAN-SHAPE
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html
```

| Line | What it does |
|---|---|
| `tc qdisc del dev eth2 root … \|\| true` | remove whatever queue eth2 had, and carry on if there was none, so the block can run again |
| `qdisc add dev eth2 root handle 1: htb default 10` | put an htb qdisc at the top (`root`) of eth2, named `1:`; packets no filter claims go to its class 10 |
| `class add … parent 1: classid 1:10 htb rate 2mbit ceil 2mbit` | create class `1:10` under it, guaranteed 2 Mbit/s (`rate`) and never more (`ceil`): the shaper |
| `qdisc add … parent 1:10 handle 10: pfifo limit 100` | under that class, a FIFO named `10:` holding up to 100 packets |
| `tc -s class show dev eth2` | list the classes with their statistics (`-s`): bytes, packets, drops |

Now start an upload on `pc`, and while it runs, ping the PBX and make a call from `alice`:

```bash on:pc
iperf3 -c 10.0.20.10 -b 5M -t 22
```

`-c 10.0.20.10` is the iperf3 server (srv) to send to, `-b 5M` the rate to offer (5 Mbit/s, more
than the line carries), and `-t 22` the run time in seconds.

```bash on:alice
ping -c 5 -i 0.3 10.0.10.10 | tail -1
phone quality 15 600
```

`ping` sends 5 echo requests (`-c 5`), 0.3 s apart, and `tail -1` keeps only its summary line.
`phone quality 15 600` calls 600, the echo test, for 15 seconds, then prints the call's statistics.

**Predict:** a full FIFO holds 100 packets of up to 1514 bytes. Roughly how long does the last one
wait at 2 Mbit/s, and what will that do to the ping and to the call?

### What happened

The upload got what the line carries: `1.82 Mbits/sec` at the receiver over 22 seconds in this lab.
Without load, a ping from alice to the PBX took 0.1 ms. During the upload, the ping summary read:

```text
rtt min/avg/max/mdev = 310.886/346.056/374.215/21.553 ms
```

That is the round-trip time (rtt) in milliseconds: minimum, average, maximum and mean deviation. The
call's statistics:

```text
    Call time: 00h:00m:14s, 1st res in 2540 ms, conn in 2540ms
 RX pt=0 …
    pkt loss=31 (4.4%), discrd=0 (0.0%), dup=0 (0.0%), reord=0 (0.0%)
    jitter     :   0.375   4.422   6.375   5.750   1.009
 TX pt=0, ptime=20 …
    pkt loss=23 (3.2%), dup=0 (0.0%), reorder=0 (0.0%)
 RTT msec      : 357.000 398.000 439.000 439.000  32.767
```

Read it as `voip-rtp-quality-jitter-and-loss` taught:

- **`Call time`** is how long the call lasted. `1st res` is how long the first response to the
  INVITE took, and `conn` how long until the call was connected.
- **`RX`** is what alice received; `pt=0` is the codec, G.711 PCM mu-law (PCMU). `pkt loss`, `discrd`
  (discarded), `dup` (duplicated) and `reord` (reordered) count problems.
- **`jitter`** columns are in milliseconds: minimum, average, maximum, last, deviation.
- **`TX`** is what alice sent, 20 ms of sound per packet (`ptime=20`). Its loss is what the PBX
  reported back.
- **`RTT msec`** is the round trip to the PBX, in the same five columns.

What each number means:

- **Delay.** 100 full-size packets of 1514 bytes are 1514 × 100 × 8 = 1.2 million bits: 0.6 s of
  sending at 2 Mbit/s. TCP keeps pushing until packets are lost, so the queue sits near full. Every
  packet behind it, voice included, waits a third of a second or more. Call quality guidelines (ITU-T
  G.114, from the International Telecommunication Union) prefer under 150 ms one way.
- **Call setup.** alice's INVITE queued behind the same upload, and its first response took 2540 ms in this run.
- **Loss.** When the queue is full, the next packet is dropped, whatever it carries. Some of alice's
  voice never arrived: 4.4% in this run. The echo test sent back what it received, so alice's own
  receive figures show the loss on the way in.
- **Jitter.** The queue's length changes as TCP speeds up and backs off, so the wait changes packet
  to packet: 4.4 ms on average here.

`tc -s class show dev eth2` shows the drops in class 1:10: the queue dropped what it couldn't hold,
voice or not.

```quiz
question: "The upload alone fills r1's 100-packet FIFO. Why does the call's round trip go from under a millisecond to about 400 ms?"
choices:
  - text: "Each voice packet waits behind the upload's packets already queued on eth2"
    correct: true
    why: "A FIFO serves in arrival order. A full queue of 1514-byte packets is about 0.6 s of sending at 2 Mbit/s."
  - text: "The shaper slows voice packets down to 2 Mbit/s each"
    why: "Every packet is sent at the line rate; the shaper only spaces packets out. The delay is the wait in the queue."
  - text: "TCP retransmissions crowd the line"
    why: "Retransmissions are a small part of the upload. The delay is from the queue the upload keeps full."
```

## Part 2 — A strict-priority lane for EF

### The idea

Put a `prio` scheduler under the shaper with three bands: EF into band 10:1, CS5 into 10:2, the rest
into 10:3. The two parts have separate jobs. The shaper still decides *when* r1 may send. The
scheduler decides *what* it sends.

Band 10:1 has nothing above it. So a voice packet waits only for the upload packet already being
sent: 1514 × 8 bits at 2 Mbit/s is about 6 ms.

```show
title: The priority scheduler on r1's WAN interface
text: Step through r1 choosing what to send next once the queue has three bands. Each line into r1 is a band, labeled with its name.
simplifies: One packet per band is drawn. SIP is drawn as its own sender to give it a line; in the lab it comes from alice too. The policer of Part 3 is not shown yet.
stage:
  nodes:
    alice: {at: [40, 40], kind: phone, label: "RTP · EF"}
    sig: {at: [40, 140], kind: phone, label: "SIP · CS5"}
    pc: {at: [40, 240], kind: host, label: "upload · CS0"}
    r1: {at: [300, 140], label: "prio under htb"}
    wan: {at: [560, 140], kind: cloud, label: "2 Mbit/s to r2"}
  links:
    - {alice-r1: "10:1"}
    - {sig-r1: "10:2"}
    - {pc-r1: "10:3"}
    - r1-wan
start:
  ports:
    r1:alice: {text: "band 1 · empty", tone: muted}
    r1:pc: {text: "band 3 · backlog", tone: warn}
tables:
  "r1: what goes next":
    columns: [band, holds, served]
    rows:
      - ["10:1", EF, "first, always"]
      - ["10:2", CS5, "when 10:1 is empty"]
      - ["10:3", everything else, "when both are empty"]
simulate:
  - caption: Band 10:1 is empty, so r1 sends the upload's next packet from band 10:3.
    send: [{from: r1, to: wan, label: "TCP · CS0", color: "#868e96"}]
  - caption: A voice packet arrives. The filter for ip_tos 0xb8 puts it in band 10:1, ahead of every upload packet waiting in band 10:3.
    send: [{from: alice, to: r1, label: "RTP · EF", color: "#e8590c"}]
    ports: {r1:alice: {text: "band 1 · 1 pkt", tone: ok}}
  - caption: As soon as the upload packet on the wire is finished, r1 sends the voice packet. It waited at most one packet, about 6 ms at 2 Mbit/s.
    send: [{from: r1, to: wan, label: "RTP · EF", color: "#e8590c"}]
    ports: {r1:alice: {text: "band 1 · empty", tone: muted}}
  - caption: With bands 10:1 and 10:2 empty, the upload goes on. It still has the line whenever voice is quiet, so voice gets its few milliseconds and the upload keeps nearly all of the line.
    send: [{from: r1, to: wan, label: "TCP · CS0", color: "#868e96"}]
```

### See it

**Task 2.** Replace the FIFO under the shaper with a three-band `prio` scheduler, EF in band 10:1 and
CS5 in band 10:2:

```bash on:r1
tc qdisc del dev eth2 parent 1:10 2>/dev/null || true
tc qdisc add dev eth2 parent 1:10 handle 10: prio bands 3 priomap 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2
tc filter add dev eth2 parent 10: pref 10 handle 1 protocol ip flower ip_tos 0xb8/0xfc classid 10:1
tc filter add dev eth2 parent 10: pref 20 handle 1 protocol ip flower ip_tos 0xa0/0xfc classid 10:2
tc qdisc add dev eth2 parent 10:1 handle 101: pfifo limit 100
tc qdisc add dev eth2 parent 10:2 handle 102: pfifo limit 100
tc qdisc add dev eth2 parent 10:3 handle 103: pfifo limit 100
```

```vendors
ios-xe:
  cmd: |
    policy-map WAN-QUEUE
     class VOICE
      priority percent 25
     class SIGNALLING
      bandwidth percent 5
    policy-map WAN-SHAPE
     class class-default
      shape average 2000000
      service-policy WAN-QUEUE
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-n1.html
```

| Line | What it does |
|---|---|
| `qdisc del dev eth2 parent 1:10` | remove the FIFO under the shaper class; the shaper stays |
| `prio bands 3 priomap 2 2 … 2` | in its place, a `prio` qdisc `10:` with three bands, 10:1 to 10:3; the `priomap` (sixteen 2s) sends every packet no filter claims to the third band (bands count from 0), 10:3 |
| `filter add … parent 10: pref 10` | a filter on the `prio` qdisc; filters are tried in `pref` order, lowest first |
| `handle 1 protocol ip` | the filter's number, and that it looks at IPv4 packets |
| `flower ip_tos 0xb8/0xfc` | match a DS byte of 0xb8 (EF), comparing only the bits the mask `0xfc` keeps: the six DSCP (Differentiated Services Code Point) bits, not the two ECN (Explicit Congestion Notification) bits |
| `classid 10:1` | send matches to band 10:1 |
| `ip_tos 0xa0/0xfc … classid 10:2` | the same for CS5, into band 10:2 |
| `qdisc add … parent 10:1 handle 101: pfifo limit 100` | a 100-packet FIFO inside each band |

**Predict:** the call will improve. Will alice's ping to the PBX improve too?

Run the upload and the call again, and watch the bands fill with `tc -s class show dev eth2`. To
watch the voice cross the WAN, use this card:

```show
title: EF on the WAN, live
text: Press ▶ Live during a call. Only packets marked EF are drawn on r1–r2.
live:
  link: r1:eth2
  filter: DSCP EF
  label: EF
```

### What happened

From this lab, with the same upload running:

```text
    Call time: 00h:00m:16s, 1st res in 16 ms, conn in 17ms
 RX pt=0 …
    pkt loss=0 (0.0%), discrd=0 (0.0%), dup=0 (0.0%), reord=0 (0.0%)
    jitter     :   0.000   1.565   2.125   1.500   0.184
 RTT msec      :   4.211   5.361   6.729   6.729   1.039
```

Compared with Part 1:

| | Part 1 (one FIFO) | Part 2 (priority) |
|---|---|---|
| loss received | 4.4% | 0 |
| average jitter | 4.4 ms | 1.6 ms |
| average round trip | 398 ms | about 5 ms |
| first response to the INVITE | 2540 ms | 16 ms |

The round trip of about 5 ms is the one upload packet on the wire ahead of each voice packet.

The ping did *not* improve: it took 347 ms on average, as before. ICMP (Internet Control Message
Protocol) is CS0, so it sits in band 10:3 behind the upload. The upload kept its speed,
`1.81 Mbits/sec`. Voice is a small, steady stream, and the bulk gets every moment the voice band is
empty.

The class counters show where each packet went; from this lab:

```text
class prio 10:1 parent 10: leaf 101:
 Sent 204354 bytes 959 pkt (dropped 0, overlimits 0 requeues 0)
class prio 10:2 parent 10: leaf 102:
 Sent 3664 bytes 7 pkt (dropped 0, overlimits 0 requeues 0)
class prio 10:3 parent 10: leaf 103:
 Sent 5773420 bytes 3844 pkt (dropped 48, overlimits 0 requeues 0)
```

Each band reports what it sent, in bytes and packets, and how many packets it dropped. 10:1 carried
959 EF packets (alice's RTP and RTCP, the RTP Control Protocol), 10:2 the 7 SIP messages, and 10:3 the upload and everything else. Only band 10:3
dropped packets.

```show
title: r1's three bands, by their counters
text: Step through r1's class counters after the call and the upload of Task 2. Each band reports what it sent and what it had to throw away.
simplifies: "The three prio bands as printed above; tc's other classes and lines are cut. The counts are from one run of this lab."
scene:
  type: terminal
  host: r1
  prompt: "#"
  from: "this lab's run after Task 2, tc -s on r1 (FRR image)"
simulate:
  - caption: "The voice band, served first (class 10:1, EF): 959 packets, alice's RTP and RTCP. It dropped nothing."
    run:
      cmd: tc -s class show dev eth2
      out: |
        class prio 10:1 parent 10: leaf 101:
         Sent 204354 bytes 959 pkt (dropped 0, overlimits 0 requeues 0)
      hl: {"959 pkt": ok, "dropped 0": ok}
  - caption: "The signaling band, served when the voice band is empty (class 10:2, CS5): the 7 SIP messages, none dropped."
    run:
      out: |
        class prio 10:2 parent 10: leaf 102:
         Sent 3664 bytes 7 pkt (dropped 0, overlimits 0 requeues 0)
      hl: {"7 pkt": ok}
  - caption: "Everything else, served last (class 10:3): the upload and the ping. It sent the most by far, 5773420 bytes, and it is the only band that dropped packets, 48. The line was full, and the bulk paid for it, not the voice."
    run:
      out: |
        class prio 10:3 parent 10: leaf 103:
         Sent 5773420 bytes 3844 pkt (dropped 48, overlimits 0 requeues 0)
      hl: {"5773420 bytes": info, "dropped 48": warn}
```

This is why the trust boundary in `voip-qos-marking` mattered: the scheduler trusts the DS byte
blindly.

```quiz
question: "After Task 2 the call is clean, but a ping from alice still takes about 350 ms. Why?"
choices:
  - text: "The ping is CS0, so it waits in band 10:3 behind the upload"
    correct: true
    why: "r1's trust boundary marks only alice's RTP and SIP; ICMP from the voice LAN is set to CS0, and the priomap sends CS0 to the third band."
  - text: "The shaper delays ICMP on purpose"
    why: "The shaper treats every packet alike. The difference is which band a packet waits in."
  - text: "pjsua answers pings slowly during a call"
    why: "The ping goes to the PBX, and without the upload it took 0.1 ms."
```

## Part 3 — Keeping the priority lane honest

### The idea

Strict priority has no limit of its own. If a lot of EF arrives, band 10:1 is never empty, and bands
10:2 and 10:3 get nothing.

That can happen here. r1's trust boundary gives EF to any UDP (User Datagram Protocol) traffic from
ports 4000 to 4099 on the voice LAN. So a broken phone, or a program on its port, can fill band
10:1.

A **policer** on the EF filter caps the band: here at 500 kbit/s, a quarter of the line. How many
calls fit under it?

- One G.711 call at 20 ms is 50 packets a second.
- Each is 214 bytes as r1's tc counts them: the 200-byte IP packet plus a 14-byte Ethernet header.
- 50 × 214 × 8 is about 86 kbit/s, so the cap leaves room for five calls.

### See it

First see the problem. On `pc`, start an upload; on `alice`, send 1.9 Mbit/s from UDP port 4050 for
10 seconds, which r1 marks EF:

```bash on:pc
iperf3 -c 10.0.20.10 -b 10M -t 8
```

```bash on:alice
iperf3 -u -c 10.0.20.10 -p 5202 --cport 4050 -b 1900K -t 10 | grep receiver
```

On alice, `-u` sends UDP instead of TCP, `-p 5202` uses srv's second iperf3 server (the first is busy
with pc's upload), `--cport 4050` sends from port 4050, inside r1's EF range, and `-b 1900K` offers
1.9 Mbit/s. `grep receiver` keeps the line with what srv actually received.

**Predict:** with strict priority and no cap, what does the upload get while the flood runs?

**Task 3.** Police EF to 500 kbit/s on the filter that feeds band 10:1:

```bash on:r1
tc filter replace dev eth2 parent 10: pref 10 handle 1 protocol ip flower ip_tos 0xb8/0xfc classid 10:1 action police rate 500kbit burst 10k drop
tc -s filter show dev eth2 parent 10:
```

`tc filter replace` swaps the EF filter from Task 2 (same `pref 10 handle 1`) for one with an
action. `action police rate 500kbit` lets EF through at up to 500 kbit/s. `burst 10k` is the size of
the policer's bucket: up to 10 kilobytes may pass in a quick burst before the rate applies. `drop` discards whatever
exceeds the rate. `tc -s filter show` lists the filters with the policer's counters.

Run both again, then make a normal call with the upload running.

### What happened

In this lab:

- **Without the policer,** the upload got `0.00 bits/sec` at the receiver. The EF stream got
  1.86 Mbit/s with no loss. Strict priority served the flood first, every time.
- **With the policer,** the EF stream got 470 kbit/s (74% of it dropped), and the upload
  1.32 Mbit/s.
- **A normal call,** at 86 kbit/s, is far under the cap and stays clean.

The policer's own counters show what it dropped: `Sent 643726 bytes 433 pkt (dropped 216,
overlimits 216 requeues 0)` for a 1 Mbit/s EF test in this lab. `overlimits` counts packets that
arrived over the rate; with the `drop` action, each of them was dropped.

```show
title: A flood of EF, without and with a policer
text: Step through a 1.9 Mbit/s UDP stream from alice's port 4050, which r1 marks EF, while pc uploads.
simplifies: Each flow is drawn as one dot; the numbers in the table are the ones measured in this lab.
start:
  ports: {r1:eth2: {text: "prio · no cap", tone: warn}}
tables:
  "measured on r1–r2":
    columns: [EF police, EF delivered, upload delivered]
    rows: []
simulate:
  - caption: Without a policer every EF packet goes first. The flood takes the whole line and the upload gets nothing.
    send:
      - {from: alice, to: r1, label: "1.9 Mbit/s · port 4050", color: "#c92a2a"}
      - {from: r1, to: r2, label: "EF", color: "#c92a2a", at: 0.8}
      - {from: pc, to: r1, label: "upload", color: "#868e96", at: 0.2, drop: "starved"}
    tables: {"measured on r1–r2": {set: [["none", "1.86 Mbit/s", "0"]]}}
  - caption: With police rate 500kbit on the EF filter, r1 drops what exceeds the cap before it enters band 10:1. The upload gets the rest of the line, and a normal call, far under the cap, still goes first.
    ports: {r1:eth2: {text: "EF ≤ 500 kbit/s", tone: ok}}
    send:
      - {from: alice, to: r1, label: "1.9 Mbit/s · port 4050", color: "#c92a2a"}
      - {from: r1, to: r2, label: "EF ≤ 500k", color: "#c92a2a", at: 0.8}
      - {from: pc, to: r1, label: "upload", color: "#868e96", at: 0.2}
      - {from: r1, to: r2, label: "upload", color: "#868e96", at: 1.0}
    tables: {"measured on r1–r2": {set: [["500 kbit/s", "470 kbit/s", "1.32 Mbit/s"]]}}
```

```show
title: The policer's counters, before and after a flood
text: Step through r1's EF filter while alice floods 1.9 Mbit/s from port 4050 and pc uploads. The filter's own counters show what the policer threw away.
simplifies: "A fresh run of this lab (Dec 21) with Tasks 1–3 applied, so the numbers differ a little from the ones above. tc prints the CS5 filter after the EF one; only its first lines are kept, and iperf3's other lines are cut."
scene:
  - type: terminal
    id: r1
    host: "root@r1"
    prompt: "#"
    from: "voip-qos-priority-queue run, Dec 21: tc -s on r1 (FRR image)"
  - type: terminal
    id: alice
    host: "root@alice"
    prompt: "#"
    from: "voip-qos-priority-queue run, Dec 21: iperf3 3 on alice"
simulate:
  - caption: "Before the flood. The EF filter (ip_tos 184, the DS byte 0xb8) sends voice to the priority band 10:1, through a policer that allows 500 kbit/s. Nothing has passed yet: Sent 0, dropped 0."
    run:
      r1:
        cmd: "tc -s filter show dev eth2 parent 10:"
        out: |
          filter protocol ip pref 10 flower chain 0 handle 0x1 classid 10:1
            eth_type ipv4
            ip_tos 184/0xfc
            not_in_hw
          	action order 1:  police 0x1 rate 500Kbit burst 10Kb mtu 2Kb action drop overhead 0b
          	ref 1 bind 1  installed 5 sec used 5 sec
          	Action statistics:
          	Sent 0 bytes 0 pkt (dropped 0, overlimits 0 requeues 0)
        hl: {"police 0x1 rate 500Kbit": info, "Sent 0 bytes 0 pkt": muted}
  - caption: "alice sends 1.9 Mbit/s of UDP from port 4050 for 10 s. r1 marks it EF, so all of it is voice as far as the scheduler knows. srv received only 493 kbit/s of it: 1214 of 1640 packets, 74%, never arrived."
    run:
      alice:
        cmd: "iperf3 -u -c 10.0.20.10 -p 5202 --cport 4050 -b 1900K -t 10 | grep -E \"receiver|sender\""
        out: |
          [  5]   0.00-10.00  sec  2.27 MBytes  1.90 Mbits/sec  0.000 ms  0/1641 (0%)  sender
          [  5]   0.00-10.00  sec   602 KBytes   493 Kbits/sec  0.155 ms  1214/1640 (74%)  receiver
        hl: {"1.90 Mbits/sec": info, "493 Kbits/sec": warn, "1214/1640 (74%)": bad}
  - caption: "The same filter after the flood. It matched 1642 packets and the policer dropped 1215 of them: every packet that came over the 500 kbit/s rate (overlimits) was thrown away. That is where alice's 74% went, not into the queue."
    run:
      r1:
        cmd: "tc -s filter show dev eth2 parent 10:"
        out: |
          filter protocol ip pref 10 flower chain 0 handle 0x1 classid 10:1
            eth_type ipv4
            ip_tos 184/0xfc
            not_in_hw
          	action order 1:  police 0x1 rate 500Kbit burst 10Kb mtu 2Kb action drop overhead 0b
          	ref 1 bind 1  installed 24 sec used 2 sec firstused 12 sec
          	Action statistics:
          	Sent 2445136 bytes 1642 pkt (dropped 1215, overlimits 1215 requeues 0)
        hl: {"dropped 1215, overlimits 1215": bad, "1642 pkt": info}
  - caption: "The bands show the result. The voice band 10:1 sent only the 427 packets the policer let through, and dropped none itself. The bulk band 10:3, pc's upload, still got 1854 packets out: the flood could not starve it."
    run:
      r1:
        cmd: tc -s class show dev eth2
        out: |
          class prio 10:1 parent 10: leaf 101:
           Sent 634786 bytes 427 pkt (dropped 0, overlimits 0 requeues 0)
          class prio 10:3 parent 10: leaf 103:
           Sent 2749328 bytes 1854 pkt (dropped 42, overlimits 0 requeues 0)
        hl: {"427 pkt": ok, "1854 pkt": ok}
```

RFC (Request for Comments) 3246 §2.10 requires exactly this of a priority queue: some means to limit
the damage EF can do, with the excess discarded. The cap turns a bad sender's mistake into its own
problem: it loses its excess packets, and everything else keeps its share.

Choosing the number is the design work. Too low, and the call that pushes the band over the cap
breaks every call in the band, since the policer can't tell them apart. Too high, and a flood still
squeezes the rest. `qos-queuing-aqm` goes further, sharing what is left by weight.

```quiz
question: "Six G.711 calls (about 86 kbit/s each) share EF on r1 with its 500 kbit/s policer. What happens?"
choices:
  - text: "About 516 kbit/s offered against a 500 kbit/s cap: some packets of every call are dropped"
    correct: true
    why: "The policer sees one EF stream, not calls. Once the total exceeds the cap, it drops from whichever packets arrive over it."
  - text: "The sixth call is refused, the other five are fine"
    why: "Refusing a call is call admission control, done by the PBX. A policer only drops packets."
  - text: "The extra calls fall back to band 10:3"
    why: "This policer's action is drop. Remarking the excess to a lower class would need a different action."
```

## Security lens

- **Stealing the line.** Anything marked EF is served first, so a host that gets EF can starve every
  other class, as the flood in Part 3 did. Watch `tc -s filter show dev eth2 parent 10:` on r1: a
  rising `dropped` count on the EF policer means someone sends more EF than the voice can.
- **Police, don't trust.** Cap the priority band (Task 3), keep the trust boundary at the edge
  (`voip-qos-marking`), and size the cap to the calls you expect.
- **Denial of service by bulk.** Without a priority lane, any user with a big upload degrades every
  call at the branch, as Part 1 showed. It needs no attack, only a backup job.
- **Admission control is not here.** The policer can't refuse a call. A PBX that limits how many calls
  cross the WAN (in Asterisk, `GROUP()` and `GROUP_COUNT()` in the dial plan) keeps the band within
  its cap.

## Summary

- When packets arrive faster than a line can send them, they wait in a queue. In a single first-in, first-out queue, voice waits behind bulk traffic, whatever its mark.
- In Part 1, one upload filled the queue: the call lost packets, jitter rose, and the average round trip was 398 ms.
- The branch router shapes to the line's rate, so the queue forms where you can decide how it is served.
- A strict-priority scheduler always serves the voice queue first. With it, the same upload cost the call no packets and the round trip fell to about 5 ms, while the upload kept its speed.
- A strict-priority queue can starve everything below it. A flood of EF traffic stopped the upload completely.
- A policer caps the priority queue and drops the excess, so a flood hurts only itself and the rest keeps its share.
- The scheduler trusts the mark, so priority is only safe behind a trust boundary.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Queue | The packets that wait to be sent on an interface | Where the queue forms |
| FIFO | First in, first out: packets leave in the order they arrived | Where the queue forms |
| Shaping | Sending no faster than a set rate, so that the excess waits in a queue | Where the queue forms |
| Scheduler | What chooses which of several queues sends next | Scheduling |
| Strict priority | Serving a lower queue only when the one above is empty | Scheduling |
| Starvation | A lower queue that never gets to send | Scheduling; Part 3 |
| Policing | Holding traffic to a rate by dropping the excess | Scheduling; Part 3 |
| LLQ | Low-Latency Queuing: a strict-priority queue plus a policer | Scheduling |
| Qdisc | Queueing discipline, one building block of a queue in Linux | The tools on r1 |
| Band | One of the queues of the Linux strict-priority scheduler | The tools on r1 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-qos-priority-queue
```

## Further consideration

1. This lab shapes only the branch's upstream. Where would you put the queue for traffic from head
   office to the branch, and why can't `r1` do it?
2. SIP has its own band, 10:2, with no policer. What could flood it, and would you police it or give
   it a weighted share instead?

## Reference

- [RFC 3246 §2.1, §2.10, §3](https://www.rfc-editor.org/rfc/rfc3246.html#section-2.10): EF served at least at a configured rate whatever the other load; a priority queue MUST limit EF and discard the excess; police EF at the edge (Parts 2, 3); §1 the causes of delay and EF's aim, the Appendix on priority queues and weighted round robin (Concepts)
- [RFC 4594 §1.4.1.1, §4.1](https://www.rfc-editor.org/rfc/rfc4594.html#section-4.1): priority queuing, and the telephony class on EF in a priority queue (Part 2)
- [tc(8)](https://man7.org/linux/man-pages/man8/tc.8.html): qdiscs, classes, handles and `-s` (Part 1)
- [tc-htb(8)](https://man7.org/linux/man-pages/man8/tc-htb.8.html): `rate`, `ceil` and `default` (Part 1)
- [tc-pfifo(8)](https://man7.org/linux/man-pages/man8/tc-pfifo.8.html): `limit` (Parts 1, 2)
- [tc-prio(8)](https://man7.org/linux/man-pages/man8/tc-prio.8.html): bands and the priomap (Part 2)
- [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html): `ip_tos` matching (Part 2)
- [tc-police(8)](https://man7.org/linux/man-pages/man8/tc-police.8.html): `rate`, `burst` and the drop action (Part 3)
- [iperf3 options](https://software.es.net/iperf/invoking.html): `-c`, `-b`, `-t`, `-u`, `-p`, `--cport` (Parts 1, 3)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-c`, `-i` and the rtt summary (Part 1)
- [ITU-T G.114](https://www.itu.int/rec/T-REC-G.114): one-way delay for voice (Part 1)
