# QoS troubleshooting

## Introduction

**What it is.** This lab is about finding Quality of Service (QoS) faults. They rarely look like a
failure: nothing goes down. One kind of traffic just gets
worse treatment than the design promised, and the only way to see it is to measure. `qos-primer`
tells the module's story; this lab uses what the module's earlier labs built.

**Why the faults are quiet.** Differentiated Services (DiffServ) was built so that every packet is
still forwarded, whatever its mark: a router that doesn't recognize a value treats the
packet as best effort and passes it on ([Request for Comments (RFC) 2474
§3](https://www.rfc-editor.org/rfc/rfc2474.html#section-3)). That lets it be introduced one router
at a time (RFC 2475 §4 covers nodes that don't implement it).

It also means, by this lesson's own reasoning, that no error message appears when a network's
routers disagree. The design has to be checked by measuring what each class receives, because
nothing else will report it.

**Where this lab fits.** This is the last lab of the QoS module, after `qos-diffserv`,
`qos-policing-shaping` and `qos-queuing-aqm`. It adds no new mechanism: you work tickets on the same
branch office, with the same commands, and read what the router actually did.

## Before you start

Do these labs first. This one uses the same office, the same `tc` commands and the same tests:

- `qos-diffserv`: class marks, filters and the trust boundary.
- `qos-policing-shaping`: the token bucket, policers and shapers.
- `qos-queuing-aqm`: schedulers, bands and short queues.

This lab assumes you can read `tc -s` counters and capture packets with tcpdump.

## Scenario

You look after the branch office's network. Quality of Service (QoS) went in last month, built to
the design below, and three tickets are waiting. Everything is configured. Something still quietly
does the wrong thing.

1. **Ticket 1, from Alex (`pc`):** "Since the QoS change, my nightly backup crawls. The line is
   4 Mbit/s and the backup gets a tiny fraction of it, even at night."
2. **Ticket 2, from reception:** "Every call loses words, even at 7 a.m. when nobody else is in. The
   desk phones were replaced last month."
3. **Ticket 3, from the finance team:** "During the weekly all-hands video, our file transfers stop
   dead. They start again when the meeting ends."

The tickets are independent: work them in any order.

| Node | Role | Interfaces |
|---|---|---|
| `phone` | desk phone (host) | eth1 `192.168.1.10/24` |
| `cam` | video room system (host) | eth1 `192.168.4.10/24` |
| `pc` | Alex's laptop (host) | eth1 `192.168.3.10/24` |
| `r1` | office router (FRR) | eth1 `192.168.1.1/24` voice Local Area Network (LAN); eth3 `192.168.3.1/24` data LAN; eth4 `192.168.4.1/24` video room; eth2 `10.0.1.0/31` → r2 |
| `r2` | provider router (FRR) | eth1 `10.0.1.1/31`; eth2 `192.168.2.1/24`; adds 10 ms each way |
| `server` | head office (host) | eth1 `192.168.2.10/24`; iperf3 on ports 5201–5203 |

Each host's gateway is `r1`'s address on its LAN (`.1`). The design the office signed off:

| Policy | Where you met it |
|---|---|
| Everything from the voice LAN is marked Expedited Forwarding (EF), Differentiated Services Code Point (DSCP) 46 | `qos-diffserv` |
| Marks from the data LAN are not trusted: the trust boundary rewrites them to best effort | `qos-diffserv` |
| `cam` is trusted to mark its own video `AF41` | `qos-queuing-aqm` |
| `r1` eth2 is shaped to 4 megabits per second (Mbit/s) by a Hierarchy Token Bucket (HTB) class | `qos-diffserv` |
| Under it, Enhanced Transmission Selection (ETS): EF in a strict band, policed to fit the office's calls | `qos-queuing-aqm` |
| `AF41` and best effort share the rest by weight, 60/40; Random Early Detection (RED) keeps best effort's queue short | `qos-queuing-aqm` |

You may change any device. But you may **not** close a ticket by taking a protection away:

- voice keeps its policed strict lane;
- video keeps its class;
- the data LAN stays untrusted.

## Concepts for this lab

This lab adds no new mechanism. It uses the marking, policing, scheduling and queue management of
the module's earlier labs; `qos-reading-diffserv-classes` and `qos-reading-rates-and-queues` hold
the detail if you need it. What this lab adds is reading what the router actually did.

### What QoS faults look like

QoS problems rarely look like a failure. Nothing goes down. Instead, one kind of traffic gets worse
treatment than the design promised. Users describe a handful of symptoms, and each one is a
measurement you can repeat:

| Users say | You measure | With |
|---|---|---|
| "it lags" | delay | `ping` during the load, against `ping` on an idle line |
| "it stops dead" | starvation | throughput that falls to 0 in some intervals while other traffic runs |
| "it's only bad one way" | each direction on its own | `iperf3 -R`, which runs the same test from the server back to the client |
| "it breaks up" | jitter and loss | `iperf3 -u`'s jitter and lost/total, for a stream like a call |
| "it's slow" | throughput | `iperf3`'s Mbit/s, per interval, not only the total |

Always take two measurements: one with the line quiet, and one under the load the user describes.
Then compare them.

### Reading `tc` counters

Every queueing discipline (qdisc), class and filter action keeps counters, printed by `tc -s`:

| Counter | Meaning |
|---|---|
| `Sent … bytes … pkt` | what passed through, since it was created |
| `dropped` | packets this element threw away: a full queue, an early drop, or a policer |
| `overlimits` | times a packet hit a limit: for a shaper it had to wait for tokens, for a policer it was over the rate |
| `requeues` | packets the driver handed back; normally 0 |
| `backlog` | bytes and packets queued right now |

A policer action under a filter prints its own line, `police … rate … burst …`. It has its own
`Sent` and `dropped`, separate from the band's. Counters only go up, so read them before and after a
test, and use the difference.

It helps to remember what a counter is evidence of. A drop isn't a fault in itself. Several parts of
a QoS design drop on purpose, because dropping is how the network tells a sender to slow down ([RFC
7567 §1.2](https://www.rfc-editor.org/rfc/rfc7567.html#section-1.2)). So a number on its own says
little. Set it beside what the design says that element should do, and beside the same number on a
quiet line.

<details class="deeper"><summary>Going deeper: what each counter really counts</summary>

Each counter is a plain number the kernel adds to at one point in the code, so it means exactly
what that point sees, no more.

- **`pkt` counts buffers, not wire frames.** A sender can use Generic Segmentation Offload (GSO).
  A router can use its receive-side twin, Generic Receive Offload (GRO), which merges arriving
  segments. Either way, the qdisc can see one buffer of up to 64 kilobytes by default, which the driver later
  cuts into frames of the Maximum Transmission Unit (MTU) size. Bytes are right. Packets can be far
  fewer than `tcpdump` would show, and bytes divided by packets can exceed 1,500. Compare bytes
  between runs, not packets.
- **`overlimits` counts events, not packets.** In HTB a class adds one each time it goes over its
  ceiling and has to stop sending, and the `htb` qdisc's own counter adds one at the same moment.
  It shows that a limit was reached, not how many packets it delayed. Compare it only with itself.
- **`dropped` sits where the drop happened.** A full band queue counts it on that band's qdisc. A
  policer counts it on its action line, and the packet never reaches a band at all. So a band with
  no drops can still sit behind a policer that drops plenty.
- **`backlog` is a snapshot.** It is the queue at the instant you ran the command. Read it several
  times during the load. Read once after the load has stopped, it is always 0.

Two rules follow. Always use the difference between two readings. And before believing a 0, make
sure you're reading the element the traffic actually passed through.

</details>

### Reading the scheduler

<!-- leak-ok: ip_tos (a field of tc filter output this lab teaches to read) -->

`tc qdisc show` prints each scheduler's settings. For `ets`:

- `bands` is the number of bands (the scheduler's queues);
- `strict` is how many of the first bands are strict priority;
- `quanta` are the bytes each remaining band gets per round;
- `priomap` is the band a packet goes to when no filter matches.

For `htb`, a class's `rate` and `ceil` are its guaranteed and maximum rates.

`tc filter show` lists, per filter, what it matches (`ip_tos` value and mask) and the band it sends
to (`classid`). It also lists any actions, such as `police` or `pedit`.

### Where the mark is read

A packet's DSCP can be written at several points: by the sending host, by an ingress rule as it
enters the router, and again on the way out. What decides its treatment is the mark it carries **as
it reaches the busy queue**. The only reliable way to know that mark is to capture it there, or just
before.

A capture at the sender shows what the host asked for. A capture at the far end shows what survived.
Neither proves what the queue saw.

The queue has little else to go by. DiffServ gets its scalability by applying per-hop behaviors to
traffic aggregates marked in the DS field, with no per-application flow state kept in the core of
the network ([RFC 2475
§1.1](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.1)). So one capture at the right place
is worth more than any amount of reasoning about what the mark should have been.

<details class="deeper"><summary>Going deeper: where tcpdump sits relative to tc</summary>

On a Linux router, `tcpdump` and `tc` see the same packet at different moments. So where you
capture decides which mark you see.

1. A packet arriving on an ingress interface is copied to `tcpdump` first, then passes the
   interface's `ingress` filters, where an action such as `pedit` can rewrite the DSCP.
2. The router forwards it. On the egress interface, `clsact` egress filters run, then the root
   qdisc's filters pick a band, and the packet waits in that band.
3. It is copied to `tcpdump` only as the driver sends it, after every rewrite on this router.

So a capture on the ingress interface shows the mark **before** this router changed anything. A
capture on the egress interface shows the mark **after** everything this router did. Two captures,
one on each side of the router, bracket every rewrite on it.

The `tos` field that `tcpdump -v` prints is the whole second byte of the IPv4 header. It holds the
6-bit DSCP, followed by the 2-bit Explicit Congestion Notification (ECN) field. Divide by 4 to get
the DSCP:

- `0xb8` is 184, and 184 / 4 = 46 (EF);
- `0x88` is 136, and 136 / 4 = 34 (`AF41`).

A filter written as `ip_tos` value and mask compares that same byte after the mask. Mask `0xfc`
keeps the six DSCP bits and ignores ECN. A full worked table is in `qos-primer`.

</details>

## Part 1 — A method for QoS tickets

### Find the busy queue, then follow one packet

QoS faults rarely break anything. Most packets still arrive; some just arrive late, or not at all
while something else gets through. So "is it up?" tells you nothing. Three questions do:

1. **Where is the congestion?** Scheduling and queue drops happen only at a queue that fills.
   Here that's `r1` eth2. Policers and markers act on every packet, busy or not.
2. **What does the packet look like when it reaches that queue?** Its DSCP there, not at the sender
   or the far end, decides its treatment.
3. **What did the queue do with it?** Which band, which filter, which counters moved.

```mermaid
flowchart TD
  A["Reproduce it: a Tests entry"] --> B["Capture the mark on<br/>the way into the busy queue"]
  B --> C["Read the filters:<br/>which band, which policer?"]
  C --> D["Read the counters:<br/>sent, dropped, overlimits"]
  D --> E["Change one thing, retest"]
  E --> A
```

Here are the commands that answer them. Not every row matters for every ticket:

| Question | Where | Command |
|---|---|---|
| What is each band doing? | `r1` | `tc -s class show dev eth2` and `tc -s qdisc show dev eth2` |
| Is the shaper set to the line's real rate? | `r1` | `tc class show dev eth2`: the `htb` class's `rate` and `ceil` |
| What mark does a packet carry? | any node | `tcpdump -lni <iface> -c 5 -v <filter>`: the `tos` value (`0xb8` EF, `0x88` `AF41`, `0x0` best effort) |
| Is each band's queue a sensible length for the line? | `r1` | `tc qdisc show dev eth2`: each band's `limit` (100 full-size packets wait 300 ms at 4 Mbit/s, as `qos-queuing-aqm` worked out) |
| Which band does a mark go to, and is it policed? | `r1` | `tc -s filter show dev eth2 parent 10:` |
| Do replies come back with the marks you expect? | `r1` | `tcpdump -lni eth2 -c 5 -v src 192.168.2.10`: the `tos` of packets from `server` |
| Where are marks rewritten? | each router | `tc -s filter show dev <iface> ingress` |

Counters only count. Read them before and after a test, and work with the difference.

```bash on:r1
tc -s class show dev eth2
```

```vendors
ios-xe:
  cmd: show policy-map interface GigabitEthernet0/0 output
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s4.html
```

**Predict:** for each ticket, which of the three questions do you expect to answer it?

```show
title: The three questions, asked of one call packet
text: Simulated. A healthy call packet from phone to server, and where each question gets its answer.
tables:
  "Evidence":
    columns: [question, where, read]
    rows: []
simulate:
  - caption: "Question 1, where is the congestion? Scheduling and queue drops happen only at a queue that fills. Here that is r1 eth2, shaped to the 4 Mbit/s line. Policers and markers act on every packet, busy or not."
    ports: {r1:eth2: {text: busy queue, tone: warn}}
    tables: {"Evidence": {set: [["1 congestion", "r1 eth2", "tc -s qdisc: backlog, dropped"]]}}
  - caption: "phone sends a call packet. A capture on r1 eth1 shows its mark as it arrives, before any rule on r1 has touched it."
    send:
      - {from: phone, to: r1, label: "call packet", color: "#e8590c"}
    ports: {r1:eth1: {text: capture · before, tone: info}}
  - caption: "Question 2, what does the packet look like at the queue? A capture on r1 eth2 shows the mark after everything r1 did. By the design, a call carries EF there."
    send:
      - {from: r1, to: r2, label: "call · EF", color: "#e8590c", pdu: {proto: IPv4 / UDP, Source address: 192.168.1.10, Destination addr: 192.168.2.10, ToS: 0xb8 (DSCP 46 EF), Destination port: 5203}, tag: [ToS]}
    ports: {r1:eth2: {text: capture · after, tone: info}}
    tables: {"Evidence": {set: [["2 the mark", "r1 eth1, then eth2", "tcpdump -v: tos"]]}}
  - caption: "Question 3, what did the queue do with it? The filters under 10: pick the band (EF goes to strict band 10:1) and run any action attached; each band and action keeps its own counters."
    send:
      - {path: [r2, server], label: "call · EF", color: "#e8590c"}
    tables: {"Evidence": {set: [["3 the treatment", "r1 eth2, parent 10:", "tc -s filter / class: Sent, dropped"]]}}
  - caption: "Read the counters before and after one test and work with the difference. Then change one thing and repeat the same test."
    ports: {r1:eth1: null, r1:eth2: null}
```

```show
title: Counters before and after one healthy test
text: Step through r1's class counters around one test in a healthy run of qos-queuing-aqm, the same tree of bands as this lab.
simplifies: "A throwaway healthy run of qos-queuing-aqm, not this lab's tickets. The htb line, the red child class and the class settings are left out; the counters already held the lab's earlier tests."
scene: {type: terminal, host: "r1, then phone", prompt: "#", from: "qos-queuing-aqm after Task 4, tc -s on r1, ping and iperf3 on phone, cam and pc"}
simulate:
  - caption: "Before the test. These numbers hold every earlier test, so on their own they say little: 2204 drops in band 10:2 are old news."
    run:
      cmd: tc -s class show dev eth2
      out: |
        class ets 10:1 root leaf 101:
         Sent 0 bytes 0 pkt (dropped 0, overlimits 0 requeues 0)
        class ets 10:2 root leaf 102:
         Sent 3148416 bytes 2114 pkt (dropped 2204, overlimits 0 requeues 0)
        class ets 10:3 root leaf 13:
         Sent 8056591 bytes 5369 pkt (dropped 39, overlimits 115 requeues 0)
      hl: {dropped 2204: muted}
  - caption: "One test: phone pings with the voice mark (EF), cam sends 2 Mbit/s of video, and pc uploads, all at once for 10 s. The call sees no loss and about 22 ms."
    run:
      cmd: "ping -c 20 -i 0.3 -Q 0xb8 192.168.2.10 | tail -2"
      out: |
        20 packets transmitted, 20 received, 0% packet loss, time 5760ms
        rtt min/avg/max/mdev = 20.060/22.277/24.558/1.245 ms
      hl: {0% packet loss: ok}
  - caption: "After the test. The strict band 10:1 went from 0 to 20 packets, the phone's 20 pings, and dropped none."
    run:
      cmd: tc -s class show dev eth2
      out: |
        class ets 10:1 root leaf 101:
         Sent 1960 bytes 20 pkt (dropped 0, overlimits 0 requeues 0)
      hl: {20 pkt: ok, dropped 0: ok}
  - caption: "Band 10:2, the video: 1,728 more packets (3842 − 2114) and still 2204 drops, so none in this test. cam's receiver lost 0 of 1,727."
    run:
      out: |
        class ets 10:2 root leaf 102:
         Sent 5721692 bytes 3842 pkt (dropped 2204, overlimits 0 requeues 0)
      hl: {3842 pkt: info, dropped 2204: ok}
  - caption: "Band 10:3, the busy one: the upload filled the line, and RED dropped 42 more packets (81 − 39). pc's iperf3 counted 42 resent. That is a healthy busy queue: the bulk traffic pays, the call doesn't."
    run:
      out: |
        class ets 10:3 root leaf 13:
         Sent 10991859 bytes 7342 pkt (dropped 81, overlimits 157 requeues 0)
      hl: {dropped 81: warn}
```

## Part 2 — Ticket 1: the backup crawls

```show
title: How the backup should cross the line
text: "Simulated. The design's path for a best-effort backup from the data LAN."
simulate:
  - {from: pc, to: r1, label: "backup", color: "#e8590c"}
  - {path: [r1, r2, server], label: "best effort, band 10:3", color: "#2b8a3e", at: 0.9}
```

Reproduce it with **Nightly backup from pc (10 s)** in **Tests**, at a quiet time: nothing else
running.

```bash on:pc
iperf3 -c 192.168.2.10 -t 10 -b 10M | grep -E 'sender|receiver'
```

**Predict:** if the backup were in band `10:3` with the line idle, what rate should it get?

Then answer the method's three questions for one backup packet. Capture on `r1`'s data LAN side and
its Wide Area Network (WAN) side while the backup runs, and read the bands' counters before and after.

```bash on:r1
timeout 5 tcpdump -lni eth2 -c 3 -v "tcp port 5201"
```

**Task 1.** Make the backup travel as the design says, without trusting the data LAN.

**Close the ticket:** one sentence for Alex, and one for your team: what let this happen, and how
would you notice it sooner next time?

## Part 3 — Ticket 2: calls lose words

```show
title: How a call should cross the line
text: "Simulated. The design's path for a call from the voice LAN."
simulate:
  - {from: phone, to: r1, label: "call", color: "#1c7ed6"}
  - {path: [r1, r2, server], label: "EF, strict band 10:1", color: "#2b8a3e", at: 0.9}
```

Reproduce it with **A call from phone (5 s)**: 100 kilobits per second (kbit/s) of small packets,
about what one uncompressed call uses with its headers. Run it with nothing else on the line, so that
congestion can't be the cause.

```bash on:phone
iperf3 -u -c 192.168.2.10 -p 5203 -b 100k -l 200 -t 5 | grep receiver
```

The receiver line ends with lost/total datagrams. **Predict:** a call alone on an idle 4 Mbit/s line
should lose how much?

Then look at what stands between the call and the line: the filter that picks its band and anything
attached to it. Compare the counters before and after one call.

```bash on:r1
tc -s filter show dev eth2 parent 10:
```

**Task 2.** Make a call from `phone` arrive with under 2% loss, and keep voice's strict band policed.

**Close the ticket:** reception said the phones were replaced. What should the team that swapped them
have told the network team, and what would you ask next time?

## Part 4 — Ticket 3: transfers stop during the video

```show
title: How the line should be shared during the video
text: "Simulated. The design's sharing between video and best effort when both are busy."
simulate:
  - {from: cam, to: r1, label: "video · AF41", color: "#1c7ed6"}
  - {from: pc, to: r1, label: "transfer", color: "#e8590c", at: 0.3}
  - {path: [r1, r2, server], label: "video: 60%", color: "#1c7ed6", at: 1.2}
  - {path: [r1, r2, server], label: "transfer: 40%", color: "#e8590c", at: 1.6}
```

The all-hands video from the new room camera runs at about 5 Mbit/s, more than the line. Reproduce
the complaint with **Upload from cam during the video**. It starts the video, then a transfer a
second later.

```bash on:cam
iperf3 -u -c 192.168.2.10 -p 5202 -b 5M -t 9 --dscp AF41 >/dev/null & sleep 1
timeout 7 iperf3 -c 192.168.2.10 -t 5 -b 10M | grep -E 'sender|receiver' || echo "no transfer completed"; wait
```

**Predict:** with weights of 60/40, what should the transfer get while the video runs?

Read `r1`'s bands before and after, and compare the scheduler under class `1:10` with the design.

```bash on:r1
tc qdisc show dev eth2 parent 1:10
```

**Task 3.** Make a transfer keep moving during the video, while video keeps its own class.

**Close the ticket:** the video loses packets now, too. Is that a new fault, or the design working?
What would you tell the video team about their camera's settings?

## Summary

- Quality of Service faults rarely look like a failure. One kind of traffic gets worse treatment than the
  design promised, and nothing reports it.
- Each complaint is a measurement you can repeat. Take it once on a quiet line and once under the load the
  user describes.
- Three questions guide the work: where the congestion is, what mark the packet carries when it reaches
  that queue, and what the queue did with it.
- Capture the mark on both sides of the router. A capture at the sender or the far end doesn't prove what
  the queue saw.
- Counters only go up, so work with the difference between two readings, and compare it with what the
  design says that element should do.
- A drop isn't a fault in itself, because several parts of a design drop on purpose.
- Change one thing, repeat the same test, and leave every protection in the design in place.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Busy queue | The queue that fills, where scheduling and queue drops happen | Part 1 |
| Band | One of a scheduler's queues, with its own counters | Reading the scheduler |
| Backlog | The bytes and packets queued at the moment you look | Reading tc counters |
| Overlimits | How often a limit was reached | Reading tc counters |
| Quiet-line test | The same measurement with nothing else running, to compare against | What QoS faults look like |
| Before-and-after reading | Two readings of a counter around one test; the difference is what counts | Reading tc counters |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check qos-troubleshooting
```

The two **Baseline** checks must still pass when you finish: they confirm that voice and video kept
their protection.

## Further consideration

1. Which of these three faults would a test plan, run on the day QoS went in, have caught? What would
   that plan contain?
2. Every fault here was invisible to "is it up?" checks. Which counters would you export to a
   monitoring system for each class, and what alarm thresholds would you set?
3. The provider's router `r2` could rewrite or police your marks too. How would you prove, from your
   side only, whether a problem is in your queue or theirs?
4. A new application asks for its own class. What questions do you ask before giving it one, and what
   would you test before and after?

## Reference

- [RFC 2474 §7.1](https://www.rfc-editor.org/rfc/rfc2474.html#section-7.1): boundary nodes condition traffic entering the domain (the design)
- [RFC 3246 §2.10, §3](https://www.rfc-editor.org/rfc/rfc3246.html): EF policing, and why a priority queue needs a limit (the design)
- [RFC 4594 §4.1–4.3](https://www.rfc-editor.org/rfc/rfc4594.html): telephony and conferencing service classes, and sizing them (the design)
- [RFC 7567](https://www.rfc-editor.org/rfc/rfc7567.html): active queue management recommendations (the design)
- [tc-ets(8)](https://man7.org/linux/man-pages/man8/tc-ets.8.html), [tc-police(8)](https://man7.org/linux/man-pages/man8/tc-police.8.html), [tc-pedit(8)](https://man7.org/linux/man-pages/man8/tc-pedit.8.html), [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): the tools used here
- [Cisco IOS QoS command reference, show commands](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s4.html): `show policy-map interface`
- [Linux kernel `net/sched/sch_htb.c`, `htb_change_class_mode()`](https://github.com/torvalds/linux/blob/master/net/sched/sch_htb.c): class and qdisc `overlimits` both count entries into the can't-send mode (Going deeper: what each counter counts)
- [Linux kernel `net/core/dev.c`](https://github.com/torvalds/linux/blob/master/net/core/dev.c): packet taps run before `tc` ingress on receive, and after the egress filters and qdisc on send (Going deeper: where tcpdump sits)
- [RFC 2474 §3](https://www.rfc-editor.org/rfc/rfc2474.html#section-3): unknown codepoints are forwarded as Default (Introduction)
- [RFC 7567 §1.2](https://www.rfc-editor.org/rfc/rfc7567.html#section-1.2): queue management signals senders by dropping or marking (Concepts)
- [RFC 2475 §1.1](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.1): per-hop behaviors apply to marked aggregates, with no per-application flow state in the core (Concepts); [§4](https://www.rfc-editor.org/rfc/rfc2475.html#section-4): nodes that do not implement DiffServ (Introduction)
