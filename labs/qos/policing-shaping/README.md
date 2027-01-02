# Policing and shaping

## Introduction

**What it is.** A network often has to hold traffic to an agreed rate: a provider sells a customer
less than the port can carry, and something must keep count. There are two ways to do it. A
**policer** drops or remarks what goes over the rate; a **shaper** makes it wait. Both measure the
traffic with the same counter, a token bucket. `qos-primer` tells the module's story, and
`qos-reading-rates-and-queues` explains the bucket and both tools in depth.

**Where it came from.** The bucket scheme is credited to Jonathan Turner, who described the leaky bucket
in 1986 ([Turner, 1986](https://doi.org/10.1109/MCOM.1986.1092946)). Its three-color versions, which
sort traffic into green, yellow and red instead of just conform or exceed, came in 1999: Juha Heinanen and Roch
Guerin wrote both, as [Request for Comments (RFC) 2697](https://www.rfc-editor.org/rfc/rfc2697.html)
and [RFC 2698](https://www.rfc-editor.org/rfc/rfc2698.html).

**Where this lab fits.** This is the second hands-on lab of the QoS module, after `qos-diffserv`
marked the calls. Here you police a customer to a contract, find out why that hurts Transmission
Control Protocol (TCP) uploads, and fix it twice. `qos-queuing-aqm` comes next and shares a busy
link between queues.

## Before you start

- `qos-diffserv`: class marks, a queue at a busy link, and building queues with `tc` on the office router.
- `tcp-reading-congestion` (optional): how a Transmission Control Protocol (TCP) sender reacts to loss.

## Scenario

The office has moved to a new fiber line. The port on `r1` runs at full speed, but the contract with
the provider is 4 megabits per second (Mbit/s). Nothing enforces it yet: an upload from `pc` runs at
whatever it likes.

You play both sides. First as the provider, you hold the office to 4 Mbit/s on `r2`. Then you find
out why uploads now crawl, and fix it twice: once on the provider's side, once on the customer's.

| Node | Role | Interfaces |
|---|---|---|
| `pc` | laptop (host) | eth1 `192.168.3.10/24`, gateway `192.168.3.1` |
| `r1` | office router (FRR) | eth1 `192.168.3.1/24` → pc; eth2 `10.0.1.0/31` → r2, unshaped |
| `r2` | provider router (FRR) | eth1 `10.0.1.1/31` → r1; eth2 `192.168.2.1/24` → server; adds 10 ms each way |
| `server` | head office server (host) | eth1 `192.168.2.10/24`, gateway `192.168.2.1` |

The round trip from `pc` to `server` is about 20 milliseconds (ms). As in `qos-diffserv`, rate
limits are built with Linux `tc` in each router's Linux shell.

## Concepts for this lab

This section covers what the Parts use. `qos-reading-rates-and-queues` goes deeper into token
buckets, schedulers and queue management, and `tcp-reading-congestion` into how TCP reacts to loss.

### Rates, bits and bytes

Contracts and line speeds are in **bits** per second. Packets and buckets are measured in
**bytes**. One byte is eight bits, so 4 Mbit/s is 500,000 bytes a second. At that rate a full-size
1,500-byte packet takes 3 ms to send.

A provider often connects a customer with a port far faster than what they pay for. The port's
speed is the **access rate**. The contract is the **Committed Information Rate** (CIR), and the
provider enforces it with a policer.

That arrangement is convenient for both sides. The fiber and the port are installed once, and a
larger contract later is a change of configuration, not a visit from an engineer. But it moves the
limit from physics to policy. A slow line can't carry more than its speed. A fast line with a small
contract can, so something has to keep count.

### The token bucket

Every rate limiter in this lab is built on the same counter:

- tokens are added at the **rate** *r* (here 500,000 bytes' worth a second);
- the bucket holds at most the **burst** *b* bytes of tokens;
- a packet of *n* bytes may pass only by taking *n* tokens.

The guarantee is simple and exact: over **any** stretch of time *T*, at most *r* × *T* + *b* bytes
get through. The rate sets the long-run average. The burst sets how far traffic may run ahead of
it for a moment.

Why allow a burst at all? Because a link has only two speeds, full and silent. Any packet on a fast
port arrives far above the contract rate while it lasts, so a limiter with no tolerance would refuse
everything. The bucket turns that tolerance into one number a contract can state.

You may also meet its mirror image, the **leaky bucket**. There the counter rises with every packet
a user sends and drains at the agreed rate ([Leaky
bucket](https://en.wikipedia.org/wiki/Leaky_bucket)). Filling with permission or draining what was
sent, the two reach the same verdicts.

A worked example at 4 Mbit/s with a 4,000-byte bucket. The bucket starts full. Two 1,500-byte
packets pass at once, taking 3,000 tokens. The third needs 500 more tokens, which drip in 1 ms
later. Part 1 builds this bucket step by step.

```mermaid
flowchart TD
  A["Bucket full<br/>4,000 bytes"] --> B["Packet 1: 1,500 bytes<br/>passes, 2,500 left"]
  B --> C["Packet 2: 1,500 bytes<br/>passes, 1,000 left"]
  C --> D{"Packet 3: 1,500 bytes<br/>enough tokens?"}
  D -- "no, policer" --> E["Policer: dropped"]
  D -- "no, shaper" --> F["Shaper: waits 1 ms<br/>refill 500 bytes per ms"]
  F --> G["Passes, 0 left"]
```

### Meters, colors and actions

A token bucket used to judge traffic is a **meter**. What happens to a packet that fails is the
**action**:

| Name | Buckets | Outcomes | Standard |
|---|---|---|---|
| single-rate two-color | one: CIR and Committed Burst Size (CBS) | conform (green) or exceed (red) | `tc police`, this lab |
| single-rate three-color | two: CBS, and an Excess Burst Size (EBS) for occasional extra | green, yellow, red | Request for Comments (RFC) 2697 |
| two-rate three-color | two: CIR, and a higher Peak Information Rate (PIR) | green, yellow, red | RFC 2698 |

Each color gets an action: **transmit**, **remark** or **drop**. A remark could move a packet to a
higher Assured Forwarding (AF) drop precedence, so it's dropped first if a queue later fills. The
policer this lab builds drops red packets.

The middle color exists because "over the contract" isn't the same as "harmful". If the network has
room, the extra packet can be carried for nothing. The policer can't see that far ahead, so it marks
the packet as the first to go and lets a busier router decide. The two three-color schemes suit
different contracts: one rate where only the length of a burst matters ([RFC 2697
§1](https://www.rfc-editor.org/rfc/rfc2697.html#section-1)), two where the peak needs a limit of its
own ([RFC 2698 §1](https://www.rfc-editor.org/rfc/rfc2698.html#section-1)).

A remark is a rewrite of the Differentiated Services Code Point (DSCP), the top six bits of the
IPv4 header's second byte. (`qos-diffserv` reads the whole byte.) The AF code points are laid out
so that a remark touches only two of those bits. In RFC 2597's table:

- the first three bits give the AF class;
- the next two give the drop precedence: `01` low, `10` medium, `11` high;
- the sixth bit is always 0.

Say a policer remarks an exceeding `AF11` packet to `AF12`. The packet keeps its class, and so its
queue further on. But RFC 2597 §2 has a congested router discard higher drop precedence first. So
the remarked packet is now among the first to go there:

```figure
type: header
width: 8
title: The DS byte of an AF11 packet a policer has remarked to AF12
note: "DSCP and ECN bits from RFC 2474 §3 and RFC 3168 §5; AF code points from RFC 2597 §6."
fields:
  - {name: AF class, short: Class, bits: 3, value: "001", about: "class 1, unchanged, so the same queue downstream"}
  - {name: Drop precedence, short: Drop, bits: 2, value: "10", highlight: true, about: "was 01 (AF11, low); now 10 (AF12, medium)"}
  - {name: Always 0 in AF, short: "0", bits: 1, value: 0}
  - {name: ECN, bits: 2, about: "Explicit Congestion Notification: a remark leaves it alone"}
```

`tcpdump` prints the whole byte as `tos`: `AF11` (`001010`) is `tos 0x28`, and after the remark
`AF12` (`001100`) is `tos 0x30`.

### Policer and shaper

The difference is one word: what happens to a packet that finds no tokens.

```mermaid
flowchart LR
  P["packet arrives"] --> M{"enough tokens?"}
  M -- yes --> S["sent now"]
  M -- "no, policer" --> D["dropped (or remarked)"]
  M -- "no, shaper" --> Q["waits in a queue<br/>until tokens arrive"]
  Q --> S
  Q -. "queue full" .-> D2["dropped"]
```

A **policer** keeps no queue, so it never adds delay, but every excess packet is lost. A **shaper**
holds excess packets back and releases them at the rate, so bursts become a smooth stream. The
price is delay while its queue holds packets. The shaper's queue has a limit too; when it's full,
it drops. Part 3 compares the two side by side.

The standards treat the two as close relatives. A policer is what is left of a shaper when you take
its buffer away ([RFC 2475 §2.3.3.4](https://www.rfc-editor.org/rfc/rfc2475.html#section-2.3.3.4)).
Cisco notes that shaping implies a queue and enough memory to buffer delayed packets, and policing
does not
([Cisco](https://www.cisco.com/c/en/us/support/docs/quality-of-service-qos/qos-policing/19645-policevsshape.html)).

The lesson's own reading is that this is why providers like policers: holding packets back for
thousands of customers takes memory and a queue for each, and counting takes a few numbers each.

On Linux, `tc police` is a policer. Two queueing disciplines (qdiscs) are shapers: the Token Bucket
Filter (`tbf`) and the Hierarchy Token Bucket (`htb`). Linux prints a `tbf`'s worst-case wait as
`lat`: the bytes its queue can hold beyond the burst, divided by the rate.

### How TCP sends, and how UDP differs

A TCP sender doesn't send at a rate. It keeps a **congestion window** of data in flight, sends it
as fast as its port allows, and sends more as acknowledgments come back, one window per round
trip. So TCP traffic arrives at a policer as **bursts**, once per round trip.

TCP reads every lost packet as congestion. It retransmits and cuts its window. Reno, the classic
version of TCP's congestion control, cuts it by half; CUBIC, the Linux default, cuts it to 70% (RFC
5681 §3.1, RFC 9438 §4.6). Then it grows the window again until the next loss. What that does
against a policer is Part 1's puzzle.

The User Datagram Protocol (UDP) has no congestion control. It sends at whatever rate the
application chooses and ignores loss.

TCP's reading of loss as congestion fits links where a full queue is the usual reason for a missing
packet (the lesson's own gloss). A policer breaks that assumption in two ways. The loss comes with
no warning, since no queue built up first and the round-trip time never rose. And it comes in
clumps, since a burst that empties the bucket loses everything behind it.

An Internet-wide study in 2016 found that policed transfers lost about six times as many packets on
average ([An Internet-Wide Analysis of Traffic
Policing](https://research.google/pubs/an-internet-wide-analysis-of-traffic-policing/)).

## Part 1 — The token bucket and the policer

### Holding a customer to a rate

A provider sells 4 Mbit/s on a port that can do far more. It can't slow the customer's sender down
directly. So it measures what arrives and acts on whatever is over the rate. That's a **policer**,
which the DiffServ standard calls a dropper (RFC 2475 §2.3.3.4). Before the policer, the line is a
free-for-all:

```bash on:pc
iperf3 -c 192.168.2.10 -t 8 -b 10M | grep -E 'sender|receiver'
```

```text
[  5]   0.00-8.00   sec  9.62 MBytes  10.1 Mbits/sec    0             sender
```

### How "over the rate" is measured

Measuring "4 Mbit/s" per packet needs a rule that allows small bursts but holds the average. Every
policer and shaper uses the same one, the **token bucket**:

- Tokens drop into a bucket at the agreed rate: 4 Mbit/s is 500,000 bytes' worth of tokens a second.
- The bucket holds at most **burst** bytes of tokens. Extra tokens spill over and are lost.
- A packet of 1,500 bytes needs 1,500 tokens. If they're there, it takes them and **conforms**.
  If not, it **exceeds**.

```mermaid
flowchart TD
  T["tokens: 500,000 bytes/s"] --> B["bucket: up to<br/>'burst' bytes"]
  P["packet: 1,500 bytes"] --> Q{"1,500 tokens<br/>in the bucket?"}
  B --> Q
  Q -->|yes| C["conforms: sent,<br/>tokens taken"]
  Q -->|no| X["exceeds: policer drops it"]
```

A bucket that has been idle for a while is full, so a burst up to its size goes through at full
speed. After that, packets pass only as fast as tokens arrive.

RFC 2697 builds its Single Rate
Three Color Marker from the same bucket, with names you'll meet on routers: the CIR and the CBS.
Linux `tc police`, as used here, is the simplest form: one bucket, conform or drop.

```show
title: A burst meets a small bucket
text: "A TCP sender's burst of packets arrives at r2's policer; the bucket holds 4,000 bytes. After Task 1, run Upload from pc (8 s) to watch the real duplicate ACKs come back across the line."
live: {link: "r1:eth2", filter: "tcp port 5201", match: "Dup ACK", label: "dup ACK", color: "#e8590c"}
start:
  ports:
    r2:eth1: {text: "bucket: 4000 B", tone: ok}
simulate:
  - caption: pc's TCP sends a window of packets back to back. r1's port is fast, so they reach r2 almost together.
    send:
      - {path: [pc, r1, r2], label: "packets 1-3", color: "#e8590c"}
    ports: {r2:eth1: {text: "bucket: 0 B", tone: warn}}
  - caption: The first two packets take the tokens. The third finds the bucket almost empty, and so do the rest of the burst.
    send:
      - {path: [pc, r1, r2], label: "packets 4-10", color: "#e8590c", drop: "no tokens"}
  - caption: server receives a gap. Its duplicate acknowledgments tell pc that data was lost.
    send:
      - {path: [server, r2, r1, pc], label: "dup ACKs", color: "#c2255c"}
  - caption: pc cuts its sending window and starts climbing again, towards the next burst and the next drop.
    ports: {r2:eth1: {text: "bucket refills", tone: info}}
```

**Predict:** the policer passes 4 Mbit/s on average. Roughly how much of that will the upload
get: close to 4 Mbit/s, about half, or less?

**Task 1.** As the provider, police everything arriving on `r2` eth1 to 4 Mbit/s with a 4,000-byte
burst (`4k`), then run the upload again and read the policer's counters:

```bash on:r2
tc qdisc add dev eth1 clsact
tc filter add dev eth1 ingress pref 10 protocol all matchall action police rate 4mbit burst 4k drop
tc -s filter show dev eth1 ingress
```

```vendors
ios-xe:
  cmd: |
    policy-map CUSTOMER-IN
     class class-default
      police 4000000 4000 conform-action transmit exceed-action drop
    interface GigabitEthernet0/1
     service-policy input CUSTOMER-IN
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-n1.html
```

Watch the damage live: in **Capture** on the r1–r2 link (or the card below), filter `tcp port 5201`
and look for `TCP Retransmission`.

```show
title: Retransmissions across the policed line
text: "Step through one lost segment, or start the card and run Upload from pc (8 s) in Tests to see the real retransmissions."
live:
  link: r1:eth2
  filter: tcp port 5201
  match: Retransmission
  label: retransmission
  color: "#c92a2a"
simulate:
  - caption: pc's upload sends a burst of segments faster than 4 Mbit/s. The first ones empty r2's 4,000-byte bucket; the next segment finds no tokens, and the policer on r2's eth1 drops it.
    send:
      - {path: [pc, r1, r2], label: "segment", color: "#e8590c", drop: "policed", pdu: {proto: TCP segment, Destination IP: 192.168.2.10, Destination port: 5201, Seq: x, Length: 1448}, tag: [Seq]}
    ports: {r2:eth1: {text: bucket empty, tone: bad}}
  - caption: The segments after it arrive, but server is missing one, so it keeps acknowledging the last byte before the gap. Duplicate ACKs tell pc a segment was lost.
    send:
      - {path: [server, r2, r1, pc], label: "dup ACK", color: "#c2255c", pdu: {proto: TCP ACK, Source port: 5201, Ack: x, Note: duplicate}, tag: [Ack]}
  - caption: pc sends the lost segment again, a retransmission the capture marks in red, and cuts its sending window. That's the time and throughput the policer costs.
    send:
      - {path: [pc, r1, r2, server], label: "retransmission", color: "#c92a2a", pdu: {proto: TCP segment, Destination IP: 192.168.2.10, Destination port: 5201, Seq: x, Length: 1448, Note: retransmission}, tag: [Seq, Note]}
```

### What happened

```text
[  5]   0.00-8.00   sec  1.00 MBytes  1.05 Mbits/sec  143             sender
[  5]   0.00-8.02   sec   896 KBytes   915 Kbits/sec                  receiver
	action order 1:  police 0x1 rate 4Mbit burst 4Kb mtu 2Kb action drop overhead 0b
	Sent 1299094 bytes 885 pkt (dropped 145, overlimits 145 requeues 0)
```

The contract says 4 Mbit/s; the upload gets less than 1. The policer dropped 145 packets, and TCP
resent 143 of them. Each drop told TCP "the network is congested", so it cut its window. Then it
climbed back and sent the next burst at full port speed. That burst met a bucket that holds under
three packets, and lost again.

The policer did exactly what it was told: it never let more than 4 Mbit/s through. It's TCP's
reaction to the drops that wastes three quarters of the contract.

```show
title: The policer's counters after Task 1
text: Step through what tc -s printed for r2's policer after pc's 8 s upload.
simplifies: "Only the policer's two lines and iperf3's Retr count; the byte totals and the ingress qdisc are left out."
scene: {type: table, from: "qos-policing-shaping Task 1, tc -s filter on r2 and iperf3 on pc (output above)"}
tables:
  "r2 eth1 policer":
    columns: [counter, value]
    rows:
      - [rate, 4Mbit]
      - [bucket size (burst), 4Kb]
simulate:
  - caption: Task 1's policer on r2's eth1 lets 4 Mbit/s through and holds tokens for 4 KB, under three full-size packets.
    mark: {"r2 eth1 policer": {bucket size (burst): warn}}
  - caption: During the upload it saw 885 packets (Sent ... 885 pkt) and dropped 145 of them, the ones that found the bucket empty.
    tables: {"r2 eth1 policer": {set: [[packets seen (Sent), "885"], [dropped, "145"]]}}
    mark: {"r2 eth1 policer": {dropped: bad}}
  - caption: overlimits is 145 too. Every packet over the rate was dropped, as action drop says; none was let through or remarked.
    tables: {"r2 eth1 policer": {set: [[over the rate (overlimits), "145"]]}}
  - caption: On pc, iperf3 counts 143 segments resent (Retr). Nearly every drop cost a retransmission, and a cut in TCP's window.
    tables: {"r2 eth1 policer": {set: [[resent by pc (Retr), "143"]]}}
    mark: {"r2 eth1 policer": {resent by pc (Retr): warn}}
```

<details class="deeper"><summary>Going deeper: one round trip at a 4,000-byte policer, in numbers</summary>

Follow one TCP burst into Task 1's policer: rate 500,000 bytes/s, bucket 4,000 bytes.

1. The upload's packets leave `r1` back to back at the veth's speed, far above 4 Mbit/s, so a burst
   of, say, ten 1,500-byte packets reaches `r2` within a fraction of a millisecond.
2. During that fraction of a millisecond the bucket refills almost nothing (500 bytes per ms). The
   full bucket pays for two packets (3,000 of its 4,000 tokens); the third finds 1,000 tokens and is
   dropped, and so are most of the rest.
3. Over the 20 ms round trip the bucket refills by 10,000 bytes, but it can only *hold* 4,000, so
   6,000 bytes of tokens spill away unused while TCP waits for acknowledgments.
4. TCP sees the losses, retransmits and shrinks its window, and the next burst meets the same
   small bucket.

So what limits the flow is not the rate but the bucket. Only a few packets of each burst get
through, and TCP shrinks its window after every loss. The measured rate ends far below the 4 Mbit/s
contract. A bucket that can hold a round trip's worth of tokens (10,000 bytes here) stops tokens
spilling. That is the sizing rule in Part 2.

**How vendors describe it.** Cisco's shaper expresses the burst as a "committed burst" (Bc), tied
to the CIR and a time interval (Tc = Bc ÷ CIR). A burst given in milliseconds is the same idea:
4 Mbit/s for 5 ms is 2,500 bytes, less than two packets. That's why Juniper adds the "at least ten
Maximum Transmission Units (MTUs)" floor.

</details>

### What if the sender doesn't slow down?

Run **UDP at 6 Mbit/s (5 s)** from **Tests**. UDP has no congestion control:

```text
[  5]   0.00-5.02   sec  2.34 MBytes  3.91 Mbits/sec  0.023 ms  894/2590 (35%)  receiver
```

Here the policer is exact: 3.9 Mbit/s arrive, and the 35% over the contract is simply lost. A
policer is a good fit for traffic that doesn't react to loss, and a poor one for traffic that does.

```show
title: UDP doesn't back off, so the policer is exact
text: "Step through 6 Mbit/s of UDP against r2's 4 Mbit/s policer. Or run UDP at 6 Mbit/s (5 s) after Task 1 to watch only the conforming packets reach server."
live: {link: "r2:eth2", filter: "udp port 5201", label: "conforms", color: "#2b8a3e"}
tables:
  "r2 eth1 policer":
    columns: [field, value]
    rows:
      - [arriving, 6 Mbit/s]
      - [passed, "0"]
      - [dropped, "0"]
simulate:
  - caption: pc sends UDP at a steady 6 Mbit/s. UDP has no congestion control, so it never reacts to loss.
    send:
      - {path: [pc, r1, r2], label: "UDP 6 Mbit/s", color: "#1c7ed6", pdu: {proto: IPv4 UDP, Source: 192.168.3.10, Destination: 192.168.2.10, Dst port: "5201"}}
  - caption: Tokens arrive at 500,000 bytes a second, so two thirds of the packets find enough and pass, and a third don't.
    send:
      - {path: [r2, server], label: conforms, color: "#2b8a3e"}
      - {path: [pc, r1, r2], label: exceeds, color: "#c92a2a", at: 0.3, drop: no tokens}
    tables: {"r2 eth1 policer": {set: [[passed, 3.9 Mbit/s], [dropped, "35%"]]}}
  - caption: The sender keeps going at 6 Mbit/s. server gets almost exactly the contract, and the excess is simply lost.
    ports: {r2:eth1: {text: "exact: 3.9 Mbit/s", tone: info}}
```

```show
title: The same policer, TCP against UDP
text: Step through pc's two runs through r2's 4 Mbit/s policer with a 4,000-byte burst.
simplifies: Each run is cut to its summary lines.
scene: {type: terminal, host: pc, prompt: "#", from: "qos-policing-shaping Task 1, iperf3 on pc (outputs above)"}
simulate:
  - caption: TCP backs off at every drop. The server receives 915 kbit/s of a 4 Mbit/s contract, and TCP resent 143 segments.
    run:
      cmd: "iperf3 -c 192.168.2.10 -t 8 -b 10M | grep -E 'sender|receiver'"
      out: |
        [  5]   0.00-8.00   sec  1.00 MBytes  1.05 Mbits/sec  143             sender
        [  5]   0.00-8.02   sec   896 KBytes   915 Kbits/sec                  receiver
      hl: {915 Kbits/sec: bad, "143": warn}
  - caption: UDP at 6 Mbit/s never slows down, so it keeps the bucket busy. 3.91 Mbit/s arrive, just under the contract, and the 35% over it is lost.
    run:
      cmd: "iperf3 -u -c 192.168.2.10 -t 5 -b 6M | grep -E 'receiver'"
      out: "[  5]   0.00-5.02   sec  2.34 MBytes  3.91 Mbits/sec  0.023 ms  894/2590 (35%)  receiver"
      hl: {3.91 Mbits/sec: ok, 894/2590 (35%): warn}
```

```quiz
question: "Task 1's policer passes 4 Mbit/s on average. Why does the TCP upload get under 1 Mbit/s?"
choices:
  - text: "Each burst finds a 4,000-byte bucket that holds under three packets, so TCP loses packets every round trip and keeps cutting its window"
    correct: true
    why: "The policer never lets more than 4 Mbit/s through; TCP's reaction to repeated drops wastes the rest."
  - text: "The policer only allows 1 Mbit/s"
    why: "It's configured at 4 Mbit/s, and UDP gets 3.9 through it."
  - text: "The policer adds delay that slows TCP"
    why: "A policer never queues, so it adds no delay; drops are the problem."
```

```quiz
question: "Why does UDP at 6 Mbit/s get 3.9 Mbit/s through the same policer, while TCP got under 1?"
choices:
  - text: "UDP doesn't slow down on loss, so it keeps the bucket busy; TCP backs off after every drop"
    correct: true
    why: "A policer suits traffic that doesn't react to loss and fights traffic that does."
  - text: "UDP packets are smaller"
    why: "iperf3 sends full-size UDP datagrams; the difference is how the sender reacts."
  - text: "Policers skip UDP"
    why: "The filter is `protocol all`; UDP lost 35%."
```

## Part 2 — Sizing the burst

### The bucket must hold a burst

TCP doesn't send smoothly. It sends a window's worth of packets as fast as the port allows, then waits
for acknowledgments: bursts, once per round trip. For a policer to let a TCP flow reach the rate, its
bucket must absorb those bursts.

Two rules of thumb land in the same range here:

- **Juniper's guidance:** allow at least 5 ms of traffic at the interface's line rate, and never less
  than ten times the Maximum Transmission Unit (MTU). This virtual port has no fixed line speed, so
  use the second part: ten 1,500-byte packets is 15,000 bytes.
- **A round trip's worth of data at the rate:** 500,000 bytes/s × 0.02 s = 10,000 bytes.

The two come from different directions. The first asks what the port can throw at the bucket in a
moment. The second asks how long TCP goes quiet between bursts: tokens that arrive during that pause
are lost if the bucket has no room for them. Neither is a law, and Juniper itself calls its result a
first setting to test and adjust.

Too big a bucket has the opposite problem: it lets a long burst through at port speed.

```mermaid
flowchart TD
  A["rate: 4 Mbit/s = 500 KB/s"] --> B["× round trip 20 ms<br/>= 10,000 bytes"]
  A --> C["10 × MTU<br/>= 15,000 bytes"]
  B --> D["burst ≥ 15 KB"]
  C --> D
```

**Predict:** with a 16-kilobyte (KB) bucket, will the upload reach 4 Mbit/s, and will the drops stop?

**Task 2.** Replace `r2`'s policer with the same rate and a 16 KB burst:

```bash on:r2
tc filter del dev eth1 ingress pref 10
tc filter add dev eth1 ingress pref 10 protocol all matchall action police rate 4mbit burst 16k drop
tc -s filter show dev eth1 ingress
```

Run the upload again, and **Ping server during an upload**.

### What happened

```text
[  5]   0.00-8.00   sec  3.62 MBytes  3.80 Mbits/sec  122             sender
[  5]   0.00-8.02   sec  3.50 MBytes  3.66 Mbits/sec                  receiver
	Sent 4128478 bytes 2772 pkt (dropped 124, overlimits 124 requeues 0)
rtt min/avg/max/mdev = 20.113/21.014/22.988/0.927 ms
```

The upload jumps from 0.9 to 3.7 Mbit/s: most bursts now fit. But the policer still drops about as
many packets as before. TCP keeps probing for more bandwidth until it loses a packet, and a policer is
the only thing telling it where the limit is. The ping, though, is untouched: a policer never queues,
so it adds no delay.

```show
title: A 16 KB bucket swallows a TCP burst
text: "Step through one burst arriving at r2 after Task 2. Or run Upload from pc (8 s) to watch the real segments that pass the policer reach server."
live: {link: "r2:eth2", filter: "tcp port 5201", label: "passed", color: "#2b8a3e"}
simplifies: The burst is ten full-size packets; refill during the burst is ignored.
tables:
  "r2 eth1 bucket (4 Mbit/s)":
    columns: [field, value]
    rows:
      - [tokens, "16,384 B (full)"]
simulate:
  - caption: pc's TCP sends ten 1,500-byte packets back to back, 15,000 bytes. All ten find tokens and pass.
    send:
      - {path: [pc, r1, r2, server], label: "10 × 1,500 B", color: "#2b8a3e"}
    tables: {"r2 eth1 bucket (4 Mbit/s)": {set: [[tokens, "1,384 B"]]}}
  - caption: Between bursts, 20 ms of round trip refill 10,000 bytes, so most of the next burst fits too.
    tables: {"r2 eth1 bucket (4 Mbit/s)": {set: [[tokens, "11,384 B"]]}}
  - caption: TCP still grows until it loses a packet, so drops continue, but spread out. TCP recovers from each in time to reach 3.7 Mbit/s. No queue, so the ping stays at 21 ms.
    send:
      - {path: [pc, r1, r2], label: one too many, color: "#c92a2a", drop: no tokens}
    ports: {r2:eth1: {text: "3.7 Mbit/s · 21 ms", tone: ok}}
```

```quiz
question: "With the 16 KB burst the upload reaches 3.7 Mbit/s, yet the policer still drops about as many packets. Why?"
choices:
  - text: "TCP keeps probing for more until it loses a packet; the bigger bucket just spaces the losses so TCP recovers between them"
    correct: true
    why: "The policer is the only signal of the limit TCP gets, and its signal is a drop."
  - text: "The drop counter didn't reset"
    why: "The filter was replaced, so its counters started from zero."
  - text: "16 KB is still under one packet"
    why: "16 KB holds about ten full-size packets."
  - text: "TCP ignores drops from a policer"
    why: "TCP can't tell a policer drop from any other loss; it reacts the same way."
```

```quiz
question: "How big should a policer's burst be for TCP, by the rules of thumb in this Part?"
choices:
  - text: "At least a round trip's worth at the rate, and at least about ten MTUs: here around 15 KB"
    correct: true
    why: "500,000 B/s × 20 ms is 10,000 bytes; ten 1,500-byte packets is 15,000."
  - text: "As small as possible, one packet"
    why: "That's Task 1's mistake: every burst loses packets."
  - text: "As large as possible"
    why: "Too big a bucket lets a long burst through at port speed."
```

## Part 3 — Shaping on the customer's side

### Send at the rate instead of being punished for it

The office can't change the provider's policer, but it can stop sending more than the policer
allows. A **shaper** uses the same token bucket, with one difference: a packet that finds too few
tokens **waits in a queue** until they arrive, instead of being dropped (RFC 2475 §2.3.3.3). The
queue turns bursts into an even stream at the rate.

What the sender gets in exchange for the wait is information. As the shaper's queue grows,
acknowledgments come back later, and since TCP sends when they arrive, it slows into step with the
line. Loss still marks the upper limit, when the queue is full. But most of the time the sender is
being paced and not punished.

| | Policer | Shaper |
|---|---|---|
| packet over the rate | dropped (or remarked) | held until tokens arrive |
| adds delay | no | yes, while its queue holds packets |
| needs a queue | no | yes, and drops when it's full |
| usual place | where traffic **arrives** (provider ingress) | where traffic **leaves** (customer egress) |
| typical owner | the provider | the customer |
| good for | enforcing a contract, protecting a network | fitting under a contract, smoothing bursts |
| costs | loss, and TCP retransmissions | delay while the queue holds packets |

```show
title: A shaper ahead of the policer
text: "r1 shapes to 3.8 Mbit/s, just under what r2 polices. After Task 3, run Upload from pc (8 s) to watch the real, evenly spaced stream leave r1."
live: {link: "r1:eth2", filter: "tcp port 5201", label: "shaped", color: "#1c7ed6"}
start:
  ports:
    r1:eth2: {text: "shaper 3.8M", tone: info}
    r2:eth1: {text: "policer 4M", tone: info}
simulate:
  - caption: pc's TCP sends a burst. r1's shaper has tokens for only the first few packets.
    send:
      - {path: [pc, r1], label: "burst", color: "#e8590c"}
    ports: {r1:eth2: {text: "queue: 8 pkts", tone: warn}}
  - caption: The rest wait in r1's queue and leave one by one as tokens arrive, a little under 4 Mbit/s.
    send:
      - {path: [r1, r2, server], label: "even stream", color: "#2b8a3e"}
  - caption: Packets arrive at r2 more slowly than its bucket refills, so the policer never runs dry.
    ports: {r2:eth1: {text: "0 drops", tone: ok}}
```

**Predict:** what will the shaper do to the upload's speed, its retransmissions, and the ping?

**Task 3.** Shape `r1`'s traffic to `r2` to 3.8 Mbit/s, about 5% under the contract, with a
Token Bucket Filter (TBF):

```bash on:r1
tc qdisc replace dev eth2 root handle 1: tbf rate 3800kbit burst 3000 limit 30000
tc qdisc show dev eth2
```

```vendors
ios-xe:
  cmd: |
    policy-map SHAPE-WAN
     class class-default
      shape average 3800000
    interface GigabitEthernet0/0
     service-policy output SHAPE-WAN
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html
```

`burst 3000` lets two packets leave back to back, well inside the policer's 16 KB. `limit 30000` is
the shaper's queue: 30,000 bytes, about 60 ms at this rate. Note `r2`'s drop counter, then run the
upload, the ping test, and read both counters again:

```bash on:r1
tc -s qdisc show dev eth2
```

```vendors
ios-xe:
  cmd: show policy-map interface GigabitEthernet0/0 output
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s4.html
```

### What happened

```text
[  5]   0.00-8.00   sec  3.50 MBytes  3.67 Mbits/sec   10             sender
[  5]   0.00-8.07   sec  3.38 MBytes  3.51 Mbits/sec                  receiver
qdisc tbf 1: root refcnt 9 rate 3800Kbit burst 2999b lat 56.8ms
 Sent 3832702 bytes 2551 pkt (dropped 10, overlimits 7605 requeues 0)
rtt min/avg/max/mdev = 61.559/70.412/76.501/4.620 ms
```

`r2`'s drop count didn't move: nothing reached the policer over the rate. The upload runs at the
shaped rate. Retransmissions fell from 122 to 10, and the shaper caused those 10 itself when its
own queue filled. `overlimits 7605` counts the times a packet had to wait for tokens.

The cost is the ping: 70 ms instead of 21, because it now waits in the shaper's queue behind the
upload. That's the trade: a policer drops and adds no delay; a shaper delays and drops little. A
shaper's queue is a queue like any other. The next lab, `qos-queuing-aqm`, splits it by class and
keeps it short.

Run **UDP at 6 Mbit/s** again: the shaper can't make UDP slow down either, so the excess is dropped
at `r1` instead of `r2` (38% here). Shaping helps senders that listen.

```show
title: The ping pays for the shaper
text: "Step through a ping during the upload, then UDP, after Task 3. Or run Ping server during an upload to watch the real pings leave r1's shaper."
live: {link: "r1:eth2", filter: "ICMP", match: "request|reply"}
tables:
  "after Task 3":
    columns: [measure, value]
    rows:
      - [upload, 3.5 Mbit/s]
      - [r2 policer drops, "0 new"]
simulate:
  - caption: The upload keeps r1's 30,000-byte shaper queue busy. A ping arrives on ingress interface eth1 and joins the back of it.
    send:
      - {path: [pc, r1], label: ping, color: "#1c7ed6", pdu: {proto: ICMP Echo, Source: 192.168.3.10, Destination: 192.168.2.10}}
    ports: {r1:eth2: {text: "queue ~50 ms", tone: warn}}
  - caption: It leaves only when the packets ahead of it have, at 3.8 Mbit/s. The round trip grows from 21 to about 70 ms.
    send:
      - {path: [r1, r2, server], label: ping (late), color: "#1c7ed6"}
    tables: {"after Task 3": {set: [[ping, about 70 ms]]}}
  - caption: UDP at 6 Mbit/s fills the shaper's queue and keeps it full. The excess is now dropped at r1, not r2. A shaper can't slow a sender that doesn't listen.
    send:
      - {path: [pc, r1], label: UDP excess, color: "#c92a2a", drop: shaper queue full}
    tables: {"after Task 3": {set: [[UDP dropped, "38% at r1"]]}}
```

```quiz
question: "After Task 3, r2's drop counter stops moving. Why?"
choices:
  - text: "r1 never sends faster than 3.8 Mbit/s, so packets reach r2 slower than its bucket refills"
    correct: true
    why: "Shaping just under the contract means the policer always has tokens."
  - text: "The shaper turned r2's policer off"
    why: "The policer is still there; it just never runs out of tokens."
  - text: "The shaper drops everything over 4 Mbit/s instead"
    why: "A shaper queues; it drops only when its own queue is full."
```

```quiz
question: "What does the shaper cost, and why?"
choices:
  - text: "Delay: the ping waits in the shaper's queue behind the upload, about 70 ms instead of 21"
    correct: true
    why: "A shaper trades drops for queueing; the next lab splits and manages that queue."
  - text: "Throughput: the upload drops to 1 Mbit/s"
    why: "The upload runs at about 3.5 Mbit/s, near the shaped rate."
  - text: "Nothing at all"
    why: "Every queue that fills adds delay for whatever waits in it."
```

## Part 4 — Explore: levers and runs

### Change one thing, run, compare

You built the policer and the shaper by hand. Now ask what-ifs without typing `tc`: open the
**Viewer** and its **Experiments** tab. Along the top is a strip of levers for this lab:

| Lever | What it sets | The command it runs |
|---|---|---|
| **Policer rate**, **Policer burst** | `r2`'s policer on its ingress interface `eth1` | `tc filter add dev eth1 ingress pref 10 protocol all matchall action police rate 4mbit burst 16k drop` |
| **Shaper on r1**, **Shaper rate**, **Shaper queue** | `r1`'s token bucket filter on its egress interface `eth2` | `tc qdisc replace dev eth2 root handle 1: tbf rate 3800kbit burst 3000 limit 30000` |
| **Sender**, **Offered** | What `pc` sends during a run: a TCP upload or UDP, and how fast | `iperf3 -c 192.168.2.10 -t 8 -b 10M` (or `-u` for UDP) |

**▶ Run** does three things. It sets the levers. It sends from `pc` for 8 seconds, with a ping probe
beside it (five a second). And it reads `r1`'s queue and `r2`'s policer once a second. **Commands
run** shows every command it typed. **Reset** puts back the finished design: 4 Mbit/s, a 16 KB
burst, the shaper on at 3,800 kbit/s with a 30 KB queue.

A run gives one row for `pc`'s traffic:

- **data delivered**: what `server` received, in Mbit/s;
- **queue delay**: each probe's round trip minus the idle round trip;
- **drops**: in `r1`'s queue and by `r2`'s policer;
- **Explicit Congestion Notification (ECN) marks**.

Above the row is a verdict in plain words; open **Why** for the reasons. **Pin this run** keeps a
run. The next one is drawn over it, the pinned run in gray, and every cell says "pinned: …".

**Predict:** with the shaper off, how much will a TCP upload get through a 4 Mbit/s policer with a 4
KB burst, and with a 64 KB one? And what does a 300 KB shaper queue cost?

1. **Reset**, then **▶ Run**, then **Pin this run**: the finished design is your baseline.
2. **Shaper on r1** Off, **Policer burst** 4 KB, **▶ Run**.
3. **Policer burst** 64 KB, **▶ Run**.
4. **Shaper on r1** On, **Policer burst** 16 KB, **Shaper queue** 300 KB, **▶ Run**.
5. **Shaper on r1** Off, **Sender** UDP, **Offered** 6 Mbit/s, **▶ Run**.

Pick any earlier run from the list to read it again, and pin a different one to compare against.
**Reset** when you're done, so the checks see the finished design.

### What happened

| Run | Levers | Data delivered | Queue delay | Drops |
|---|---|---|---|---|
| 1 | Finished design | 3.51 Mbit/s | 47 ms | 10 in `r1`'s queue, 0 by the policer |
| 2 | No shaper, 4 KB burst | 1.05 Mbit/s | 0.3 ms | 149 by the policer |
| 3 | No shaper, 64 KB burst | 3.79 Mbit/s | 0.7 ms | 167 by the policer |
| 4 | Shaper, 300 KB queue | 3.53 Mbit/s | 258 ms (max 489) | 31 in `r1`'s queue |
| 5 | No shaper, UDP at 6 Mbit/s | 3.97 Mbit/s | 0 ms | 1,393 by the policer (34%) |

```show
title: A policer drops, a shaper waits
text: "With the numbers of runs 2 and 4 above: pc's TCP upload against r2's 4 Mbit/s policer. Run Upload from pc (8 s) to watch the real retransmissions: many before Task 3, few after."
live: {link: "r1:eth2", filter: "tcp port 5201", match: "Retransmission", label: "retransmission", color: "#c92a2a"}
start:
  ports:
    r2:eth1: {text: "police 4 Mbit/s", tone: info}
    r1:eth2: {text: "no shaper", tone: muted}
tables:
  "pc's upload":
    columns: [setting, delivered, queue delay, drops]
    rows:
      - [no shaper, "–", "–", "–"]
simulate:
  - caption: Without a shaper, r1 sends pc's packets as fast as they come, in bursts. The first packets of a burst find tokens in r2's bucket and pass.
    send:
      - {path: [pc, r1, r2, server], label: "upload", color: "#e8590c"}
      - {path: [pc, r1, r2, server], label: "upload", color: "#e8590c", at: 0.15}
  - caption: A 4 KB bucket holds under three full-size packets, so the rest of the burst finds it empty and is dropped on r2's ingress interface eth1.
    send:
      - {path: [pc, r1, r2], label: "upload", color: "#e8590c", drop: "no tokens"}
      - {path: [pc, r1, r2], label: "upload", color: "#e8590c", at: 0.15, drop: "no tokens"}
    ports: {r2:eth1: {text: "dropping", tone: bad}}
  - caption: TCP sees the losses and cuts its window, again and again. It delivers 1.05 Mbit/s of a 4 Mbit/s contract.
    tables: {"pc's upload": {set: [[no shaper, "1.05 Mbit/s", "0.3 ms", "149 by the policer"]]}}
  - caption: Now r1 shapes to 3,800 kbit/s on its egress interface eth2. Packets over the rate wait in r1's queue instead, and leave evenly spaced.
    ports: {r1:eth2: {text: "tbf 3800 kbit/s", tone: ok}, r2:eth1: {text: "police 4 Mbit/s", tone: ok}}
    send:
      - {path: [pc, r1], label: "upload waits", color: "#e8590c"}
      - {path: [r1, r2, server], label: "upload", color: "#e8590c", at: 0.4}
      - {path: [r1, r2, server], label: "upload", color: "#e8590c", at: 0.9}
    tables: {"pc's upload": {set: [[shaper on, "3.53 Mbit/s", "258 ms (300 KB queue)", "0 by the policer"]]}}
```

```show
title: Task 1 and Task 3, run against run
text: Step through the upload with the policer alone, then with r1's shaper ahead of it.
simplifies: The Task 2 run between them is left out; outputs are cut to the lines that matter.
scene:
  - {type: terminal, host: "pc and r1", prompt: "#", from: "qos-policing-shaping Tasks 1 and 3, iperf3, tc and ping (outputs above)"}
  - type: table
tables:
  "pc's upload":
    columns: [run, server got, resent (Retr)]
    rows: []
simulate:
  - caption: Policer alone, 4,000-byte burst. Each burst loses packets, so TCP keeps cutting its window.
    run:
      cmd: "iperf3 -c 192.168.2.10 -t 8 -b 10M | grep -E 'sender|receiver'"
      out: |
        [  5]   0.00-8.00   sec  1.00 MBytes  1.05 Mbits/sec  143             sender
        [  5]   0.00-8.02   sec   896 KBytes   915 Kbits/sec                  receiver
      hl: {915 Kbits/sec: bad}
    tables: {"pc's upload": {set: [[Task 1 policer, 915 Kbits/sec, "143"]]}}
  - caption: With r1 shaping to 3.8 Mbit/s ahead of the policer, the upload runs near the shaped rate and resends only 10 segments.
    run:
      cmd: "iperf3 -c 192.168.2.10 -t 8 -b 10M | grep -E 'sender|receiver'"
      out: |
        [  5]   0.00-8.00   sec  3.50 MBytes  3.67 Mbits/sec   10             sender
        [  5]   0.00-8.07   sec  3.38 MBytes  3.51 Mbits/sec                  receiver
      hl: {3.51 Mbits/sec: ok}
    tables: {"pc's upload": {set: [[Task 3 shaper, 3.51 Mbits/sec, "10"]]}}
    mark: {"pc's upload": {Task 3 shaper: ok, Task 1 policer: bad}}
  - caption: On r1, the shaper dropped those 10 itself, when its own queue filled. overlimits counts the 7,605 times a packet waited for tokens.
    run:
      cmd: tc -s qdisc show dev eth2
      out: |
        qdisc tbf 1: root refcnt 9 rate 3800Kbit burst 2999b lat 56.8ms
         Sent 3832702 bytes 2551 pkt (dropped 10, overlimits 7605 requeues 0)
      hl: {dropped 10: warn, overlimits 7605: info}
  - caption: The cost is delay. A ping during the upload waits in the shaper's queue, 70 ms on average instead of 21.
    run:
      cmd: "iperf3 -c 192.168.2.10 -t 8 -b 10M >/dev/null & sleep 3; ping -c 10 -i 0.3 192.168.2.10 | tail -1"
      out: rtt min/avg/max/mdev = 61.559/70.412/76.501/4.620 ms
      hl: {61.559/70.412/76.501: warn}
```

Run 2 is Part 1 again: "The policer's drops cut the upload short: 1.05 Mbit/s of a 4.00 Mbit/s
contract". A 4 KB bucket holds under three full-size packets, so one TCP burst loses several
packets in a row and TCP backs off hard. Run 3 is Part 2: the same policer with a 64 KB bucket
dropped about as many packets, but spread out, and TCP recovered from each in time to use 95% of
the contract.

Run 1 is Part 3: the policer dropped nothing, because `r1` never sent over the rate. Run 4 shows what
that costs when the shaper's queue is deep: the same 3.5 Mbit/s, but the probes waited a quarter of a
second, because TCP keeps a deep queue full. A shaper's queue should be short, or managed, which is
the next lab.

Run 5: UDP doesn't slow down. The policer passes the contract rate and drops the rest, a third of
what `pc` sent; with no queue, nothing waits.

```show
title: Run 4, a deep shaper queue
text: Step through why the same throughput came with a quarter second of delay.
tables:
  "r1 shaper":
    columns: [queue limit, queue delay]
    rows:
      - [30 KB, 47 ms]
simulate:
  - caption: Run 1. r1's 30 KB queue fills, a few packets are dropped there, and TCP stays near the rate with a short queue.
    send:
      - {path: [pc, r1, r2, server], label: upload, color: "#e8590c"}
  - caption: Run 4 raises the queue to 300 KB. TCP sees no loss until 300 KB are waiting, so it keeps them waiting.
    ports: {r1:eth2: {text: "300 KB full", tone: bad}}
    tables: {"r1 shaper": {set: [[300 KB, "258 ms (max 489)"]]}}
  - caption: Every probe waits behind it. Throughput is the same 3.5 Mbit/s; only the delay grew.
    send:
      - {path: [pc, r1, r2, server], label: probe (+258 ms), color: "#1c7ed6"}
```

```quiz
question: "Runs 2 and 3 differ only in the policer's burst, 4 KB and 64 KB. Why does run 3 deliver 3.8 Mbit/s with about as many drops?"
choices:
  - text: "The drops are spread out instead of several in a row, so TCP recovers from each and keeps its window up"
    correct: true
    why: "Losing several packets from one burst makes TCP back off hard; a single loss is cheap."
  - text: "The 64 KB bucket raises the contract rate"
    why: "The rate stays 4 Mbit/s; the burst only changes how bursts are treated."
  - text: "Run 3 used UDP"
    why: "Both are TCP uploads; run 5 is the UDP one."
```

```quiz
question: "Run 4 gets the same throughput as run 1 but 258 ms of queue delay. What's the lesson?"
choices:
  - text: "A shaper's queue should be short or managed, because TCP fills whatever queue it's given"
    correct: true
    why: "That's bufferbloat inside the shaper; qos-queuing-aqm splits the queue by class and keeps it short."
  - text: "Bigger queues always help throughput"
    why: "Throughput didn't change; only delay grew."
  - text: "The policer caused the delay"
    why: "Run 4's policer dropped nothing; the delay is all in r1's queue."
```

## Implementation notes

- **Linux units.** In `tc`, `mbit` is megabits and `mbps` is mega*bytes* per second; `burst 16k` is
  16 kibibytes, printed as `16Kb`. A policer typed as `4mbps` lets 32 Mbit/s through.
- **`tc filter replace` and matchall.** Replacing a `matchall` policer in place failed with "File
  exists" on this kernel, so the lab deletes it by priority (`pref 10`) and adds it again.
- **Policer statistics.** `tc -j` (JavaScript Object Notation, JSON) prints a policer's counters but not its rate or burst, so this
  lab's checks read the text output.
- **Two colors or three.** `tc police`, as used here, has one bucket and two outcomes (it adds a
  peak-rate bucket only when given a peak rate). RFC 2697 and RFC 2698 add a
  second bucket and a third outcome (yellow), usually remarked to a higher drop precedence rather than
  dropped; Cisco's `police` takes `violate-action` for it.

## Summary

- A token bucket lets at most r × T + b bytes through in any time T: the rate sets the long-run average,
  the burst sets how far traffic may run ahead of it.
- You policed an upload to 4 Mbit/s with a 4,000-byte burst, and it got under 1 Mbit/s. TCP sends in
  bursts, and the small bucket dropped most of each one.
- UDP doesn't react to loss, so the same policer held it to just under the contract and dropped the
  rest.
- You raised the burst to 16 KB, about ten full-size packets, and the upload came close to the contract.
  The drops didn't stop, because TCP probes until it loses a packet.
- You shaped on the customer's side to just under the contract. Nothing reached the policer over the
  rate, and retransmissions nearly vanished.
- The price of shaping is delay: a ping during the upload waits in the shaper's queue. A policer never
  queues, so it adds no delay.
- A deeper shaper queue adds delay and no throughput, because TCP fills whatever queue it is given.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Access rate | The speed of the port that connects a customer | Rates, bits and bytes |
| Committed Information Rate (CIR) | The rate the contract allows | Rates, bits and bytes |
| Token bucket | A counter that fills at the rate, holds at most the burst, and is spent by packets | The token bucket |
| Burst | The most tokens the bucket can hold, in bytes | The token bucket |
| Meter | A token bucket used to judge traffic | Meters, colors and actions |
| Remark | Rewriting the class mark, for example to a higher drop precedence | Meters, colors and actions |
| Policer | Drops or remarks packets that find no tokens, and keeps no queue | Policer and shaper, Part 1 |
| Shaper | Holds packets that find no tokens in a queue until tokens arrive | Policer and shaper, Part 3 |
| Congestion window | The data a TCP sender keeps in flight | How TCP sends, and how UDP differs |
| Conform / exceed | A packet finds enough tokens, or it doesn't | Part 1 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check qos-policing-shaping
```

## Further consideration

1. The provider could shape instead of police on its side. Why do providers usually police what
   arrives from customers, and what would shaping thousands of customers cost them?
2. You shaped to 3.8 Mbit/s for a 4 Mbit/s contract. What overhead might the provider count that
   your shaper doesn't (Ethernet headers, Virtual LAN (VLAN) tags, tunnels), and how would you find out?
3. A policer that remarks instead of dropping (exceeding packets marked `AF12`) gives the burst a
   chance. Where in the network would those packets then be dropped, and when?
4. A 10 Gbit/s port policed to 1 Gbit/s with a round trip of 80 ms: what burst would the rules of
   thumb give, and what does a bucket that size let through at port speed?

## Reference

- [RFC 2597 §2, §6](https://www.rfc-editor.org/rfc/rfc2597.html#section-6): AF drop precedence within a class, and the AF code point table (Meters, colors and actions)
- [RFC 2474 §3](https://www.rfc-editor.org/rfc/rfc2474.html#section-3) and [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5): the DS field and the two ECN bits (Meters, colors and actions)
- [RFC 2697](https://www.rfc-editor.org/rfc/rfc2697.html): Single Rate Three Color Marker, CIR, CBS and EBS; its authors, 1999 (Introduction, Concepts, Part 1)
- [RFC 2698](https://www.rfc-editor.org/rfc/rfc2698.html): Two Rate Three Color Marker, CIR and PIR; its authors, 1999 (Introduction, Concepts, Implementation notes)
- [RFC 9438 §4.6](https://www.rfc-editor.org/rfc/rfc9438.html#section-4.6): CUBIC's multiplicative decrease, β = 0.7 (Concepts)
- [RFC 2475 §2.3.3](https://www.rfc-editor.org/rfc/rfc2475.html#section-2.3.3): meters, markers, shapers and droppers (Parts 1, 3)
- [Juniper: determining proper burst size for traffic policers](https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/policer-mx-m120-m320-burstsize-determining.html): at least 5 ms at the interface's line rate, at least ten times the MTU (Part 2)
- [tc-police(8)](https://man7.org/linux/man-pages/man8/tc-police.8.html), [tc-tbf(8)](https://man7.org/linux/man-pages/man8/tc-tbf.8.html), [tc-matchall(8)](https://man7.org/linux/man-pages/man8/tc-matchall.8.html): the policer and shaper used here
- [Cisco IOS QoS command reference, N–P](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-n1.html) and [S](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html): `police`, `shape average`, `service-policy`
- [Cisco: Comparing Traffic Policing and Traffic Shaping](https://www.cisco.com/c/en/us/support/docs/quality-of-service-qos/qos-policing/19645-policevsshape.html): token buckets, Bc, CIR and Tc (Going deeper: one round trip)
- Jonathan S. Turner, ["New directions in communications (or which way to the information age?)"](https://doi.org/10.1109/MCOM.1986.1092946), IEEE Communications Magazine 24(10), October 1986, pp. 8-15 (bibliographic record confirmed at Crossref); Wikipedia, ["Leaky bucket"](https://en.wikipedia.org/wiki/Leaky_bucket), credits Turner with the original description (Introduction, Concepts)
- [RFC 5681 §3.1](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.1): Reno halves the window on loss (Concepts)
- iproute2 [lib/utils_math.c](https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/tree/lib/utils_math.c): how tc reads the mbit, mbps and k units (Implementation notes)
- Tobias Flach and others, ["An Internet-Wide Analysis of Traffic Policing"](https://research.google/pubs/an-internet-wide-analysis-of-traffic-policing/), SIGCOMM 2016 (Concepts)
- [RFC 2697 §1](https://www.rfc-editor.org/rfc/rfc2697.html#section-1) and [RFC 2698 §1](https://www.rfc-editor.org/rfc/rfc2698.html#section-1): what each three-color marker is for (Concepts)
- [RFC 2475 §2.3.3.4](https://www.rfc-editor.org/rfc/rfc2475.html#section-2.3.3.4): a dropper is a shaper with little or no buffer (Concepts)
