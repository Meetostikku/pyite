# STAMP: four timestamps instead of one round trip

## Introduction

**What STAMP is.** The Simple Two-way Active Measurement Protocol (STAMP, Request for Comments (RFC) 8762) is the standard way to
send a test packet across a path and get it back with timestamps from both ends. `ping` tells you how long
a round trip took; STAMP tells you which direction the time went, and how long the far end held the packet.

**The problem it solves.** A Software-Defined Wide Area Network (SD-WAN) edge moves calls when a path gets slow, so it needs to
know which path is slow, and which way. A round trip alone can blame the wrong side, and a measurement that
doesn't say which way it was slow can't say who should fix it.

**Where it came from.** STAMP's story, from the One-Way Active Measurement Protocol (OWAMP, 2006) through the Two-Way Active Measurement Protocol (TWAMP, 2008) to STAMP
(2020), is told in `paths-reading-measurement`. RFC 8762 was published in March 2020 by Greg Mirsky and Guo Jun of ZTE Corporation,
Henrik Nydell of Accedian Networks and Richard Foote of Nokia, after what it calls the
"invaluable experience" of developing and deploying TWAMP and its extensions ([RFC 8762 §1](https://www.rfc-editor.org/rfc/rfc8762.html#section-1)).
TWAMP itself dates from October 2008 ([RFC 5357](https://www.rfc-editor.org/rfc/rfc5357.html)).

**Where it's used today.** STAMP and TWAMP are in routers: Juniper's list of supported standards says its
router operating system (OS), Junos OS Evolved, supports RFC 8762, which it describes as standardizing and extending TWAMP Light, TWAMP's simpler mode,
and that both Junos OS and Junos OS Evolved support TWAMP
([Juniper, supported measurement standards](https://networkingdocs.hpe.com/documentation/us/en/software/junos/standards/topics/concept/rpm.html)).
SD-WAN products measure their tunnels all the time too: Cisco's Catalyst SD-WAN uses its Bidirectional
Forwarding Detection (BFD) hellos to measure loss, latency and jitter
([Cisco, Application-Aware Routing](https://www.cisco.com/c/en/us/td/docs/routers/sdwan/configuration/policies/ios-xe-17/policies-book-xe/application-aware-routing.html)).

**Where this lab fits.** This is the first hands-on lab of the SD-WAN paths module, and the first of eight in
the `paths-steer` series on one topology. You measure two tunnels by hand with STAMP here; the next lab,
`paths-steer-one-way`, uses it to find the slow direction, and `paths-steer-controller-loop` hands the
numbers to a controller.

## Before you start

- `paths-reading-measurement`: active measurement, the Simple Two-way Active Measurement Protocol (STAMP) sender and reflector, one-way delay and the clocks it needs.
- `wan-sd-wan-by-hand` and `wan-overlay-mesh-controller`: WireGuard tunnels per transport, and the lab's controller `sdwan-ctl`.
- `qos` (`tc` and the `netem` queueing discipline): this series slows and breaks links with `tc qdisc ... netem`.

## Scenario

This series has two sites: the branch `br1` with `pc1`, and head office `hq` with `srv`. Each edge has a
tunnel over the private Wide Area Network (WAN) `mpls` and one over the Internet `inet`, and runs the external Border Gateway Protocol (eBGP) over both. `br1` also has
a mobile link through `lte`, unused until `paths-steer-three-transports`. The lab's controller `ctl` built
the tunnels: each edge's `sdwan-agent` fetched its configuration at boot, as in
`wan-overlay-mesh-controller`. `pc1` and `srv` each run a softphone (`pjsua`) and `iperf3` servers.

| Edge | Local Area Network (LAN) | Private WAN | Internet | Tunnel over the private WAN | Tunnel over the Internet |
|---|---|---|---|---|---|
| `br1` | `10.1.0.0/24` (`pc1` .10) | `172.16.1.2` | `203.0.113.2` | `wgm-hq`, `10.201.0.3` | `wgi-hq`, `10.202.0.3` |
| `hq` | `10.0.0.0/24` (`srv` .10) | `172.16.0.2` | `198.51.100.2` | `wgm-br1`, `10.201.0.2` | `wgi-br1`, `10.202.0.2` |

Before the controller can choose between the two tunnels, something has to measure them. In this lab you
measure them by hand with `nf-stamp`, the lab's STAMP sender and reflector (Request for Comments (RFC) 8762), and compare it with `ping`.

## Concepts for this lab

### One number, or four

**The problem.** `ping` sends an Internet Control Message Protocol (ICMP) echo request and times the reply: one number, the round trip. If the path to `hq` is slow, `ping` can't say whether the request or the reply was held up, nor how much time the far host spent thinking before it answered. Worse, an ICMP echo is not a voice packet: RFC 2330 §13 notes that a metric's value depends on the packet type (Type-P); that routers and queues may handle ICMP differently from User Datagram Protocol (UDP) media is the lab's example, not the RFC's.

**Why STAMP was designed this way.** The Simple Two-way Active Measurement Protocol (STAMP, RFC 8762) defines a test packet more tightly than its predecessor, Two-Way Active Measurement Protocol (TWAMP) Light, did. It leaves configuration and management outside the protocol, so a controller or orchestrator can configure sessions (RFC 8762 §3).

A STAMP **sender** puts a sequence number and the time it sent the packet, **T1**, into a 44-octet UDP packet to port 862, padded with 30 must-be-zero octets so the request matches the size of the reply (§4.2). The **reflector** notes when it arrived, **T2**, and sends it back with T1, T2 and the time it sent the answer, **T3**. The sender notes when the answer arrived, **T4**. Reading those four timestamps separates the path into three distinct numbers:

| Figure | Formula | What it is |
|---|---|---|
| forward delay | T2 − T1 | sender to reflector |
| return delay | T4 − T3 | reflector back to the sender |
| round trip | (T4 − T1) − (T3 − T2) | both ways, without the time the reflector spent |

T2 − T1 subtracts a time read on `hq`'s clock from one read on `br1`'s. That is only meaningful when the two
clocks agree. In this lab every node runs on the same host and reads the same clock, so they agree to the
microsecond. Across the Internet they need the Network Time Protocol (NTP) or the Precision Time Protocol
(PTP), and the one-way figures are only as good as those clocks (`paths-reading-measurement`). The
round trip needs no agreement: T4 and T1 come from one clock, T3 and T2 from the other.

<details class="deeper"><summary>Going deeper: why T2 and T3 are both needed, and what happens when clocks disagree</summary>

If the reflector only stamped a single time, the sender could not tell whether a 15 ms jump happened on the wire or inside a busy reflector waiting for processor time. Recording T2 on arrival and T3 on transmission lets the sender subtract T3 − T2 from the total turnaround time T4 − T1.

Because T4 and T1 come from the sender's clock and T3 and T2 come from the reflector's clock, any fixed offset between the two clocks cancels out of the round-trip formula (this is arithmetic on the lab's formulas, not an RFC statement). In the one-way formulas (T2 − T1 and T4 − T3), however, a 5 ms clock offset adds 5 ms to one direction and subtracts 5 ms from the other—which is why a negative one-way delay is always a clock problem, never a fast link.

</details>

### nf-stamp

`nf-stamp` is about 200 lines of Python, written for PYITE (`less /usr/local/bin/nf-stamp`). It implements
RFC 8762's unauthenticated mode with the base packet formats.

| Command | Arguments | Does |
|---|---|---|
| `nf-stamp reflect -d` | `-d`: in the background | answers test packets on UDP port 862 |
| `nf-stamp send HOST -c 5 -i 1 -v` | `HOST` the reflector; `-c` how many; `-i` seconds between them; `-v` show T1 to T4 | sends test packets, prints each result and a summary, and adds the summary to `/var/log/nf-stamp.log` |

### Delay on one direction with netem

`tc qdisc replace dev eth1 root netem delay 40ms` on a router holds every packet that router **sends** out of
`eth1` for 40 ms. A queueing discipline sits on an interface's way out, so `netem` delays one direction
only. On `mpls`, `eth1` faces `hq`: delay there slows `br1`→`hq` and leaves `hq`→`br1` alone.

## Part 1: a reflector and the four timestamps

```show
title: One STAMP test packet over wgm-hq
text: Step through one test packet from br1 to hq's reflector and back.
simplifies: One packet; the private WAN had 40 ms of netem delay toward hq in this run, as in Part 2.
scene:
  type: ladder
  parties: [{br1: sender on br1}, {hq: reflector on hq}]
  from: "paths-steer-stamp, nf-stamp send 10.201.0.2 -c 3 -v on br1, run on Dec 24"
simulate:
  - caption: br1 writes T1 into the test packet and sends it to hq's tunnel address, UDP port 862.
    send: [{from: br1, to: hq, label: "seq 0, T1 04:06:54.087836", pdu: {proto: STAMP test packet, Dst port: "UDP 862", Length: "44 octets", T1: "04:06:54.087836"}}]
  - caption: hq's reflector notes T2 when it arrives, 04:06:54.128253, 40.416 ms later by the shared clock.
    mark: {hq: "T2"}
  - caption: It sends the packet back with T1, T2 and T3, the moment it answers.
    send: [{from: hq, to: br1, label: "T1, T2, T3 04:06:54.128269", pdu: {proto: STAMP reflected packet, T2: "04:06:54.128253", T3: "04:06:54.128269", Sender TTL: "64"}}]
  - caption: br1 notes T4, 04:06:54.128578. Forward 40.416 ms, return 0.310 ms, round trip 40.726 ms.
    mark: {br1: "T4"}
```

**Predict.** `nf-stamp send` sends to port 862. With no reflector running on `hq`, what will it print?

**Task 1.** Start a reflector on `hq`:

```bash on:hq
nf-stamp reflect -d
ss -uln
```

`ss -uln` lists the UDP sockets that listen: `0.0.0.0:862` is the reflector.

**Task 2.** On `br1`, send three test packets through each tunnel to `hq`'s end of it, with the timestamps:

```bash on:br1
nf-stamp send 10.201.0.2 -c 3 -v
nf-stamp send 10.202.0.2 -c 3
```

```text
seq 0: forward 0.354 ms  return 0.300 ms  round trip 0.654 ms
  T1 04:05:40.855294  T2 04:05:40.855648  T3 04:05:40.855663  T4 04:05:40.855963
seq 1: forward 0.266 ms  return 0.247 ms  round trip 0.513 ms
  T1 04:05:41.859099  T2 04:05:41.859365  T3 04:05:41.859390  T4 04:05:41.859637
seq 2: forward 0.341 ms  return 0.342 ms  round trip 0.683 ms
  T1 04:05:42.862698  T2 04:05:42.863039  T3 04:05:42.863059  T4 04:05:42.863401
--- 10.201.0.2: 3 sent, 3 answered, lost on the way there 0, on the way back 0
forward  min 0.266  avg 0.320  max 0.354 ms
return   min 0.247  avg 0.296  max 0.342 ms
rtt      min 0.513  avg 0.617  max 0.683 ms
seq 0: forward 0.348 ms  return 0.265 ms  round trip 0.613 ms
seq 1: forward 0.209 ms  return 0.288 ms  round trip 0.497 ms
seq 2: forward 0.320 ms  return 0.266 ms  round trip 0.585 ms
--- 10.202.0.2: 3 sent, 3 answered, lost on the way there 0, on the way back 0
forward  min 0.209  avg 0.292  max 0.348 ms
return   min 0.265  avg 0.273  max 0.288 ms
rtt      min 0.497  avg 0.565  max 0.613 ms
```

To see the packet itself, capture one inside the tunnel while you send:

```bash on:br1
tcpdump -ni wgm-hq -c2 -vv -X udp port 862 &
nf-stamp send 10.201.0.2 -c 1
```

```text
00:18:50.933999 IP (tos 0x0, ttl 64, id 24635, offset 0, flags [DF], proto UDP (17), length 72)
    10.201.0.3.48121 > 10.201.0.2.862: [bad udp cksum 0x15dc -> 0xcb55!] UDP, length 44
	0x0000:  4500 0048 603b 4000 4011 c4d3 0ac9 0003  E..H`;@.@.......
	0x0010:  0ac9 0002 bbf9 035e 0034 15dc 0000 0000  .......^.4......
	0x0020:  eed9 866a edfb 7000 8c01 0000 0000 0000  ...j..p.........
	0x0030:  0000 0000 0000 0000 0000 0000 0000 0000  ................
	0x0040:  0000 0000 0000 0000                      ........
00:18:50.946438 IP (tos 0x0, ttl 64, id 512, offset 0, flags [DF], proto UDP (17), length 72)
    10.201.0.2.862 > 10.201.0.3.48121: [udp sum ok] UDP, length 44
	0x0000:  4500 0048 0200 4000 4011 230f 0ac9 0002  E..H..@.@.#.....
	0x0010:  0ac9 0003 035e bbf9 0034 416f 0000 0000  .....^...4Ao....
	0x0020:  eed9 866a f1e7 9800 8c01 0000 eed9 866a  ...j...........j
	0x0030:  f172 5800 0000 0000 eed9 866a edfb 7000  .rX........j..p.
	0x0040:  8c01 0000 4000 0000                      ....@...
```

Each packet starts with 20 octets of Internet Protocol (IP) header and 8 of UDP header (up to `0034 15dc`). The test packet's
own 44 octets follow: `0000 0000` is the sequence number 0, `eed9 866a edfb 7000` the timestamp T1, `8c01`
the error estimate, then zeros. The answer carries its own sequence number (`0000 0000`), its timestamp T3
(`eed9 866a f1e7 9800`), its error estimate and two octets of zeros, then T2 (`eed9 866a f172 5800`). 

Then comes what it copied back from the test packet: the sender's sequence number (the `0000 0000` just before
the second `eed9 866a edfb 7000`), T1 and the sender's error estimate, two octets of zeros, and last the
Time to Live (TTL) the test packet arrived with (`40`, 64). The "bad udp cksum" on the outgoing packet is tcpdump looking at it before
the kernel has filled the checksum in (checksum offload); the answer, which arrived from outside, checks out.

### What happened

The answers to the Predict: without a reflector nothing answers, and `nf-stamp` reports every packet lost.
With one, every packet has four timestamps. The times are tiny here, about a third of a millisecond each way,
and they still differ from packet to packet: the containers share the host's processors, and a packet waits
whenever its turn hasn't come. On a busy host that noise grows to milliseconds. It is real measurement noise,
and the reason the controller later averages many probes rather than trusting one. 

The capture shows a test
packet as RFC 8762 lays it out: four octets of sequence number, eight of timestamp (seconds since 1900 and a
fraction, NTP's format), two of error estimate, then zeros to 44 octets.

The error estimate is the
sender's own claim about its clock (RFC 4656 §4.1.2, which STAMP reuses): `8c01` is S=1, "synchronized to an
external source", then a scale of 12 and a multiplier of 1, an error of 1 × 2^12 × 2^-32 s, about 1 µs.
In this lab every node reads the same host clock, so the two ends read the same time; across real
networks the figure should come from what NTP or PTP reports. The answer is 44 octets too.

```quiz
question: "Why does nf-stamp's round trip subtract T3 − T2?"
choices:
  - text: "T3 − T2 is the time the packet spent inside the reflector, which isn't part of the path"
    correct: true
    why: "The reflector's own processing would otherwise count as network delay. ping can't remove it; STAMP can, because the reflector reports both times."
  - text: "It corrects for the two clocks disagreeing"
    why: "The round trip never compares the two clocks: T4 and T1 are both br1's, T3 and T2 both hq's. Nothing in it corrects a clock."
  - text: "T3 − T2 is the return delay"
    why: "The return delay is T4 − T3: from the reflector's answer to its arrival at the sender."
```

## Part 2: slow down one direction

```show
title: 40 ms on the private WAN, toward hq only
text: Step through a ping and a STAMP test packet while mpls delays what it sends to hq.
simplifies: One packet each; the tunnel's encryption is not shown.
start:
  ports: {mpls:eth1: {text: "netem 40 ms", tone: warn}}
simulate:
  - caption: br1's echo request crosses mpls toward hq and waits 40 ms in mpls's eth1 queue.
    send: [{path: [br1, mpls, hq], label: "echo request", color: "#e8590c"}]
  - caption: hq's echo reply goes the other way, through mpls's eth2, with no delay. ping prints one number, about 40.5 ms.
    send: [{path: [hq, mpls, br1], label: "echo reply", color: "#e8590c"}]
  - caption: A STAMP test packet takes the same way. T2 − T1 is about 40.4 ms; T4 − T3 is about 0.3 ms.
    send: [{path: [br1, mpls, hq], label: "T1 → T2: 40.4 ms", color: "#1c7ed6"}, {path: [hq, mpls, br1], label: "T3 → T4: 0.3 ms", color: "#1c7ed6", at: 1}]
```

**Predict.** You add 40 ms on `mpls`'s link toward `hq`. What will `ping` from `br1` show, and what will
STAMP's forward and return delays show?

**Task 3.** On `mpls`, delay what it sends out of `eth1`, toward `hq`:

```bash on:mpls
tc qdisc replace dev eth1 root netem delay 40ms
tc qdisc show dev eth1
```

Then measure the tunnel over the private WAN both ways from `br1`:

```bash on:br1
ping -c3 10.201.0.2
nf-stamp send 10.201.0.2 -c 3 -v
```

```text
64 bytes from 10.201.0.2: icmp_seq=1 ttl=64 time=40.5 ms
64 bytes from 10.201.0.2: icmp_seq=2 ttl=64 time=40.5 ms
64 bytes from 10.201.0.2: icmp_seq=3 ttl=64 time=40.5 ms
seq 0: forward 40.416 ms  return 0.310 ms  round trip 40.726 ms
seq 1: forward 40.387 ms  return 0.265 ms  round trip 40.652 ms
seq 2: forward 40.432 ms  return 0.338 ms  round trip 40.770 ms
--- 10.201.0.2: 3 sent, 3 answered, lost on the way there 0, on the way back 0
forward  min 40.387  avg 40.412  max 40.432 ms
return   min 0.265  avg 0.304  max 0.338 ms
```

### What happened

`ping` and STAMP agree on the round trip, about 40.5 to 40.8 ms. Only STAMP says where the time went: all of it on
the way to `hq`, none on the way back. That is what the controller will need. A branch that knows its
traffic to `hq` is slow can move it, and it doesn't have to, and shouldn't, move traffic because the return
direction is slow, which is `hq`'s to fix. The next lab puts the delay on the other direction and shows what
that does to `ping`'s story.

```quiz
question: "mpls delays only what it sends out of eth1, toward hq. Why is the return direction not delayed?"
choices:
  - text: "netem is a queueing discipline on eth1's way out; packets toward br1 leave mpls through eth2"
    correct: true
    why: "A qdisc shapes what an interface sends. The reply from hq arrives on eth1 and leaves through eth2, which has no netem."
  - text: "WireGuard only encrypts one direction"
    why: "Both directions are encrypted. The reply is untouched because it never queues on mpls's eth1."
  - text: "STAMP's reflector removes the return delay"
    why: "The reflector removes only its own time (T3 − T2). The return delay T4 − T3 is measured, and it is small."
```

## Summary

- Ping gives one number, the round trip, and can't say which direction was slow or how long the far host took to answer.
- A STAMP exchange has four timestamps: the sender records T1 and T4, and the reflector records T2 and T3.
- Forward delay is T2 − T1 and return delay is T4 − T3. Both need clocks that agree, and in this lab every node reads the same clock.
- The round trip, (T4 − T1) − (T3 − T2), needs no agreement between the clocks and leaves out the reflector's own time.
- You started a reflector on head office's edge, sent test packets through both tunnels, and found T1, T2 and T3 in a capture of the packets.
- A queueing discipline works on what an interface sends. The 40 ms you added on the provider's port toward head office slowed only that direction.
- Ping and STAMP agreed on the round trip of about 40.5 ms, and only STAMP placed the delay on the way to head office.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| STAMP | the standard test packet and its answer, sent over UDP to port 862 | One number, or four |
| Sender | the end that sends test packets and records T1 and T4 | One number, or four |
| Reflector | the end that answers each test packet and records T2 and T3 | One number, or four |
| Forward delay | T2 − T1, the time from the sender to the reflector | One number, or four |
| Return delay | T4 − T3, the time from the reflector back to the sender | One number, or four |
| Error estimate | the sender's own claim about how good its clock is | Part 1 |
| netem | a Linux queueing discipline that delays or drops what an interface sends | Delay on one direction with netem |

## Verify

```console
labctl check paths-steer-stamp
```

## Security lens

- This lab's STAMP is unauthenticated: anyone who can reach UDP port 862 on an edge gets answers, and could
  forge answers to make a path look good or bad. RFC 8762's authenticated mode signs each packet with a
  Hash-based Message Authentication Code (HMAC); here the test packets run inside the encrypted tunnels,
  which stops outsiders, but not a compromised edge.
- A reflector answers everybody. Limit it to the tunnel addresses (an nftables rule on port 862) so it
  can't be used to send traffic at someone else.
- Measurements steer traffic. Whoever can change them can move your voice calls; treat the probe path as
  part of the control plane.

## Further consideration

1. The two clocks agree here because they are one. Two edges synced by NTP to different servers can
   disagree by a few milliseconds. What would that do to a 1 ms forward delay, and to a 40 ms one?
2. `ping` and STAMP both cross the same tunnel. Why might a router treat ICMP and UDP port 862 differently,
   and which one is closer to what a voice call sees?

## Reference

- [RFC 8762](https://www.rfc-editor.org/rfc/rfc8762.html): Mirsky, Jun (ZTE Corporation), Nydell (Accedian Networks) and Foote (Nokia), STAMP, March 2020; §1 (experience with TWAMP and its extensions, Introduction); the sender and reflector, symmetrical 44-octet unauthenticated base packets with must-be-zero padding (§4.2, §4.3), UDP port 862 (Concepts, Parts 1 and 2)
- [RFC 5357](https://www.rfc-editor.org/rfc/rfc5357.html): TWAMP, October 2008 (Introduction)
- Juniper, [Supported RPM, TWAMP, STAMP, and Benchmarking Test Standards](https://networkingdocs.hpe.com/documentation/us/en/software/junos/standards/topics/concept/rpm.html): STAMP (RFC 8762) on Junos OS Evolved, standardizing and extending TWAMP Light; TWAMP (RFC 5357) on Junos OS and Junos OS Evolved (Introduction)
- Cisco, [Catalyst SD-WAN: Application-Aware Routing](https://www.cisco.com/c/en/us/td/docs/routers/sdwan/configuration/policies/ios-xe-17/policies-book-xe/application-aware-routing.html): BFD hellos measure loss, latency and jitter on the tunnels (Introduction)
- [RFC 2330 §13](https://www.rfc-editor.org/rfc/rfc2330.html#section-13): Packets of Type-P, a metric's value depends on the packet type (Concepts)
- [RFC 5905 §6](https://www.rfc-editor.org/rfc/rfc5905.html#section-6): NTP's timestamp format, seconds since 1900 and a fraction (Part 1)
- [RFC 7679](https://www.rfc-editor.org/rfc/rfc7679.html): one-way delay and the clocks it needs (Concepts)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): delay on an interface's egress (Concepts, Part 2)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): ICMP echo and its round-trip time (Part 2)
- The lab's `nf-stamp` (`/usr/local/bin/nf-stamp` on the edges): the packet formats and formulas above, in code
- Lab runs on Dec 24: every `nf-stamp`, `ping` and `tcpdump` output above
