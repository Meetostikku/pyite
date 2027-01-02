# Voice quality: RTCP, loss, jitter and packet size

## Introduction

**The problem.** A phone call's voice crosses the network in Real-time Transport Protocol (RTP)
packets, and the network can lose some of them or deliver them unevenly. The listener hears the
result, but the talker's phone can't: neither phone can hear the other end's speaker. So RTP comes
with a companion, the RTP Control Protocol (RTCP), in which each end reports every few seconds on
the voice it is receiving, defined in the same Request for Comments (RFC) 3550.

**Where it came from.** `voip-reading-sdp-and-rtp` told how RTP was designed in 1992 and first
published as RFC 1889 in January 1996. RFC 3550, the specification this lab reads, was published in
July 2003 by Henning Schulzrinne, Stephen Casner, Ron Frederick and Van Jacobson, replacing RFC
1889. How those reports measure loss and jitter is the subject of `voip-reading-voice-quality-and-qos`.

**Where this lab fits.** This is the second hands-on lab of the Internet Protocol (IP) telephony module, after
`voip-sip-registration-and-first-call`, whose office it reuses. Here you make calls worse on purpose
and watch the reports notice. Next comes `voip-sip-proxy-kamailio`; the `voip-qos-marking` and
`voip-qos-priority-queue` labs later protect voice from the loss and jitter you cause here.

## Before you start

This lab assumes you can place a call in the lab and find its voice packets in a capture. This lesson
covers that:

- `voip-sip-registration-and-first-call`: the call flow, SDP (Session Description Protocol) and
  Real-time Transport Protocol (RTP) packets this lab builds on.

## Scenario

The office from `voip-sip-registration-and-first-call` is back. Two desk phones, `alice` (extension
1001) and `bob` (1002), register with an Asterisk PBX (Private Branch Exchange: the office's own
phone switch). Every call's voice runs through the PBX.

Calls sound fine today. The two ends of each call also send each other reports on how the voice is
arriving, and those reports say so too.

Your job is to make the calls worse on purpose, one problem at a time, and watch how the two ends
notice:

1. Read the quality reports the phones and the PBX send each other (Part 1).
2. Drop some of the packets on their way to alice (Part 2).
3. Make the packets arrive unevenly (Part 3).
4. Change how much sound each packet carries (Part 4).

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |
| `r1` | router (FRR); its eth2 faces alice | eth1 `10.0.10.1/24` → pbx; eth2 `10.0.1.1/24` → alice; eth3 `10.0.2.1/24` → bob |
| `pbx` | Asterisk 20 PBX; relays all voice (`direct_media=no`) | `10.0.10.10/24`, gateway `10.0.10.1` |

### What's real here

The calls, the voice packets and the quality reports are all real. Three things stand in for the
real world:

- **The phones are programs.** `alice` and `bob` run `pjsua`, a command-line phone, with no
  speakers or microphones. Each plays a test tone into its calls. Nobody listens, so you judge
  quality from the phones' own counters, not by ear.
- **The bad network is made to order.** In a real office, loss and jitter come from busy links,
  full queues and long paths. Here all the links are short and quiet. So you add the trouble
  yourself, with **netem** (Linux's network emulator) on `r1`. It drops and delays packets at
  random, at the rates you set.
- **Only one direction is damaged.** netem goes on `r1`'s eth2, the interface that sends towards
  alice. It touches only packets traveling *towards* alice: bob's voice as the PBX relays it, and
  the PBX's reports to alice. Packets from alice travel clean. That one-sidedness is deliberate:
  it lets you see which end notices what.

Because netem picks packets at random, your counts will differ a little from the ones in this
workbook.

### Your tools

Use the terminals and the **Capture** panel as in the previous lab. The **Voice** preset shows the
call signaling (Session Initiation Protocol, SIP), the voice packets and the quality reports
together. Start a capture before the call. Two new tools:

- `phone quality 15` on alice calls bob for 15 seconds, then prints what alice's phone measured.
  The **alice calls bob for 15 seconds** test runs the same thing.
- `tc` ("traffic control") on `r1` puts netem on an interface. `tc qdisc show dev eth2` shows
  what is set on eth2; `tc -s qdisc show dev eth2` adds its counters (`-s` for statistics). Part 2
  explains the rest of the command.

## Concepts for this lab

This is the short version, just what this lab uses. `voip-reading-sdp-and-rtp` and
`voip-reading-voice-quality-and-qos` cover these in depth.

### RTP carries the voice, RTCP reports on it

The voice travels in RTP (Real-time Transport Protocol, Request for Comments (RFC) 3550) packets.
Two fields in each packet let the receiver rebuild the sound:

- A **sequence number** goes up by one per packet. A gap means a packet went missing; a number
  out of order means packets overtook each other.
- A **timestamp** counts audio samples, 8000 a second for G.711. It tells the receiver *when* each
  packet's sound should play.

**Why two counters, not one.** They answer different questions. The sequence number is for finding
loss and restoring order. The timestamp marks the sampling instant, and it keeps counting through
silence: an audio block of 160 samples moves it on by 160 "regardless of whether the block is
transmitted in a packet or dropped as silent". So a gap in sequence numbers means loss, while a jump
in timestamps alone means the sender paused. Both start at random values, which makes
known-plaintext attacks on encryption harder
([RFC 3550 §5.1](https://www.rfc-editor.org/rfc/rfc3550.html#section-5.1)).

Neither phone can hear the other end's speaker. So alongside every RTP stream runs **RTCP** (RTP
Control Protocol, same RFC), on the next port up. Every few seconds each end sends a report:

- a **Sender Report** (packet type 200) if it is sending audio,
- a **Receiver Report** (packet type 201) if it is only listening.

Both carry a *report block* about what the reporter has *received*: how many packets went missing,
and how unevenly they arrived. That's how a phone learns about problems on the path *to the other
end*.

**Why "every few seconds" and not every packet.** RTP was designed for sessions from a few people
to thousands. Voice limits itself, since only one or two people talk at once, but reports don't:
sent at a fixed rate, they would grow with every new listener. So each end works out its interval
from the number of participants, keeping RTCP to a "small and known fraction" of the session's
bandwidth, recommended at 5%, with a recommended minimum interval of 5 seconds
([RFC 3550 §6.2](https://www.rfc-editor.org/rfc/rfc3550.html#section-6.2)).

The trade-off for a call:
a problem shows up in the reports seconds after it starts, never at once.

### Loss, jitter and the jitter buffer

**Loss** is a packet that never arrives.

**Jitter** is variation in how long packets take. Packets sent every 20 ms might arrive 12 ms
apart, then 31, then 17.

A phone can't play each packet's sound the instant it arrives, or every late packet would leave a
gap. So it holds a few packets in a **jitter buffer** and plays them out at the steady rate they
were sent. Think of a bus that waits at the stop for a fixed time before leaving, so passengers who
arrive a bit late still make it. A packet that arrives after its turn to play is as good as lost.

### Packet size: ptime

**ptime** (packetization time) is how many milliseconds of sound go in one RTP packet. It's a
trade-off:

- **More sound per packet** means fewer packets, so less overhead from the IP (Internet Protocol),
  UDP (User Datagram Protocol) and RTP headers.
- **But** each lost packet takes a bigger bite out of the sound, and the sender waits longer
  before it can send the first one.

## Part 1 — The reports both ends send

### The idea

A sender only knows what it sent. Whether its packets arrived, and how evenly, only the far end
knows. So the two ends tell each other. Every few seconds, RTCP carries the receiving side's view
back to the sender: "of the packets you sent me since my last report, this share went missing, and
this is how uneven they were".

```show
title: RTCP rides alongside the voice
text: Step through the first seconds of a call between alice and the PBX. The voice never stops; every few seconds each end adds a report.
simplifies: One RTP packet stands for the 50 a second each way, and the report intervals are shortened.
tables:
  "RTCP sent so far":
    columns: [time, sender, report]
    rows: []
simulate:
  - caption: The call is answered and voice starts flowing both ways, RTP from alice's port 4000 and from an even port on the PBX.
    send:
      - {path: [alice, r1, pbx], label: RTP, color: "#e8590c"}
      - {path: [pbx, r1, alice], label: RTP, color: "#c2255c", at: 0.3}
  - caption: 4 ms in, alice has received voice but sent none yet. Her first report is a Receiver Report, with a Source Description naming her stream, from port 4001.
    send:
      - path: [alice, r1, pbx]
        label: RTCP RR + SDES
        color: "#1c7ed6"
        pdu: {proto: RTCP RR + SDES, source port: 4001, packet type: 201, fraction lost: 0/256, SDES: CNAME}
    tables: {"RTCP sent so far": {set: [["0.004 s", alice, Receiver Report]]}}
  - caption: Once she is sending too, alice's reports become Sender Reports, a receiver report plus counts of what she sent.
    send:
      - path: [alice, r1, pbx]
        label: RTCP SR + SDES
        color: "#1c7ed6"
        pdu: {proto: RTCP SR + SDES, source port: 4001, packet type: 200, fraction lost: 0/256}
    tables: {"RTCP sent so far": {set: [["0.243 s", alice, Sender Report]]}}
  - caption: At 4.559 s alice sends her next Sender Report, and at 5.019 s the PBX sends its first, from the port one above its RTP port. Each end picks its own randomized gap, so the reports never line up. From here on, each end sends a Sender Report every few seconds until the call ends.
    send:
      - path: [pbx, r1, alice]
        label: RTCP SR + SDES
        color: "#1c7ed6"
        pdu: {proto: RTCP SR + SDES, source port: 10083, packet type: 200, fraction lost: 0/256}
    tables: {"RTCP sent so far": {set: [["4.559 s", alice, Sender Report], ["5.019 s", pbx, Sender Report]]}}
```


### See it

Capture on the `alice`–`r1` link with the **Voice** preset. Then, on alice:

```show
title: RTCP reports, live
text: Press ▶ Live, then run phone quality 15 on alice. Only the RTCP packets are drawn; the RTP between them is left out.
live:
  link: alice:eth1
  filter: udp
  match: Sender Report|Receiver Report
  label: RTCP
```


```bash on:alice
phone quality 15
```

`phone quality 15` makes a 15-second call to bob and prints alice's measurements at the end.
While it runs, look at the capture. Next to the steady RTP, a packet goes each way every few
seconds, between port 4001 on alice (one above her RTP port 4000) and an odd port on the PBX (one
above its RTP port). In the capture for this lab, with the time since the call started, the
sender and port, and the RTCP packet types inside:

```text
time (s)  from              type
0.004     alice:4001        201 Receiver Report + 202 Source Description
0.243     alice:4001        200 Sender Report  + 202 Source Description
4.559     alice:4001        200 Sender Report  + 202
5.019     pbx:10083         200 Sender Report  + 202
9.100     alice:4001        200 Sender Report  + 202
10.018    pbx:10083         200 Sender Report  + 202
13.640    alice:4001        200 Sender Report  + 202
15.020    pbx:10083         200 Sender Report  + 202
```

**Task 1.** Write the RTCP packet type that both ends report with during the call into
`/root/answers/rtcp-type` on `alice`. Replace `<the packet type number>` with the number:

```bash on:alice
echo <the packet type number> > /root/answers/rtcp-type
```

### What happened

Each RTCP datagram here is a *compound* packet: a report, then a **Source Description** (type 202)
that names the stream with a `CNAME`. RFC 3550 §6.1 requires both in every compound packet.

alice's very first packet is a **Receiver Report** (201): sent 4 ms into the call, before she had sent
any audio of her own, so she had nothing to describe as a sender. From then on both ends send
**Sender Reports** (200), because both are sending: a Sender Report is a Receiver Report plus a
block about the sender's own stream (its packet and byte counts, and a wall-clock timestamp).

The PBX reported every 5.0 seconds; alice about every 4.5 seconds, never exactly the same gap.
RFC 3550 §6.3 has senders spread their reports out at random around their interval, so thousands
of phones that started together don't all report at once.

`phone quality` printed alice's own measurements. With nothing wrong, from a 16-second call in
this lab:

```text
RX pt=0, last update:00h:00m:00.845s ago
   total 849pkt 135.8KB (169.8KB +IP hdr) @avg=63.9Kbps/79.9Kbps
   pkt loss=0 (0.0%), discrd=0 (0.0%), dup=0 (0.0%), reord=0 (0.0%)
   jitter     :   0.000   0.641   1.750   0.500   0.334
TX pt=0, ptime=20, last update:00h:00m:01.985s ago
   total 850pkt 136.0KB (170.0KB +IP hdr) @avg=64.0Kbps/80.0Kbps
RTT msec      :   0.305   0.574   0.808   0.610   0.206
```

Read it in three blocks:

- **`RX`** is what alice received. `pt=0` is the payload type: 0, the G.711 codec PCM mu-law (PCMU).
  - `total 849pkt 135.8KB` counts the voice bytes: 849 packets × 160 bytes = 135.8 kilobytes (KB).
    `(169.8KB +IP hdr)` adds 40 bytes of IP, UDP and RTP headers per packet: 849 × 200 =
    169.8 KB.
  - `@avg=63.9Kbps/79.9Kbps` is the same as an average rate, without and with those headers.
  - `pkt loss`, `discrd` (discarded), `dup` (duplicated) and `reord` (reordered) count problems.
    All are 0 here.
  - The jitter columns are in milliseconds: minimum, average, maximum, last, deviation.
- **`TX`** is what alice sent: 850 packets, 20 ms each (`ptime=20`). Its loss and jitter figures
  are the ones the PBX reported back to her over RTCP.
- **`RTT`** is the round-trip time to the PBX, in milliseconds, worked out from RTCP timestamps:
  well under a millisecond on these local area networks (LANs).

So the baseline is clean: nothing lost, under 2 ms of jitter at worst. Parts 2 and 3 change that.

```quiz
question: "alice's first RTCP packet was a Receiver Report, and every later one a Sender Report. Why?"
choices:
  - text: "She had received the PBX's voice but not yet sent any of her own"
    correct: true
    why: "A Sender Report adds counts of what the sender sent. With nothing sent yet, a Receiver Report is all she can give."
  - text: "The first report of a call is always a Receiver Report"
    why: "The PBX's first report in this capture was a Sender Report: it was already sending when it first reported."
  - text: "The PBX asked her to switch"
    why: "Nothing asks for it: each end picks the report type from whether it has sent RTP since its last report."
```

```quiz
question: "The PBX reported every 5.0 s, alice about every 4.5 s, never exactly the same gap. Why vary it?"
choices:
  - text: "Her clock drifts"
    why: "A clock drift of that size would wreck the voice too. The spread is deliberate."
  - text: "RFC 3550 has each sender randomize its interval, so many phones that started together don't report at once"
    correct: true
    why: "Spreading the reports out keeps RTCP from arriving in bursts at a server handling many calls."
  - text: "Reports are only sent when the call is quiet"
    why: "The voice never stops in this lab, and the reports still come every few seconds."
```

## Part 2 — Losing packets

### The idea

Real networks lose packets: a link that is full drops what it can't queue. Here you'll cause it on
purpose. Drop one packet in twenty (5%) on the way to alice. alice will count the gaps in the
sequence numbers herself, and her RTCP reports will tell the PBX.

On Linux, every interface sends its outgoing (*egress*) packets through a **queueing discipline**,
or *qdisc*: the rules for how packets wait their turn to leave. netem is one such qdisc. Instead of
only queueing, it can drop and delay packets. Because it sits on the way *out* of an interface, it
only touches packets leaving by that interface.

```show
title: Where the loss happens
text: r1's netem qdisc sits on eth2, the interface that sends towards alice. Only traffic leaving that way is touched.
simplifies: One packet in twenty is drawn as dropped; netem picks them at random.
start:
  ports: {"r1:eth2": {text: netem loss 5%, tone: bad}}
simulate:
  - caption: The PBX's voice for alice leaves r1 by eth2, so it meets the netem qdisc.
    send:
      - {path: [pbx, r1, alice], label: RTP, color: "#c2255c"}
      - {path: [pbx, r1, alice], label: RTP, color: "#c2255c", at: 0.5, drop: "netem: lost"}
  - caption: alice's own voice enters r1 on eth2 and leaves by eth1 towards the PBX. An egress qdisc on eth2 never sees it. So only the stream towards alice suffers, and only alice can see the loss.
    send:
      - {path: [alice, r1, pbx], label: RTP, color: "#e8590c"}
```

### See it

**Task 2.** Make `r1` drop 5% of the packets it sends towards alice. The first command, word by
word:

| Word | Meaning |
|---|---|
| `tc qdisc add` | add a queueing discipline |
| `dev eth2` | on interface eth2, the one facing alice |
| `root` | as the interface's main (top-level) qdisc for outgoing packets |
| `netem loss 5%` | use netem, dropping each packet with a 5% chance |

The second command shows what is now set, so you can check it took.

```bash on:r1
tc qdisc add dev eth2 root netem loss 5%
tc qdisc show dev eth2
```

Capture on the `alice`–`r1` link again, then run `phone quality 15` on alice. While the call is up,
run **The PBX's view of the calls in progress** from the **Tests** panel, or type the command
below. `pjsip show channelstats` lists each call leg in progress with its RTP counters, one line
per leg:

```bash on:pbx
asterisk -rx "pjsip show channelstats"
```

```vendors
ios-xe:
  cmd: |
    # LostPackets, LatePackets and ReceiveDelay per call in progress
    show call active voice
  doc: https://www.cisco.com/c/en/us/support/docs/voice/voice-quality/40309-show-call-act-voice.html
```

**Predict:** which counters move on alice's phone, and which on the PBX?

### What happened

alice counted the gaps herself. In the run measured for this lab:

```text
RX pt=0 …
   pkt loss=45 (5.3%), discrd=0 (0.0%), dup=0 (0.0%), reord=0 (0.0%)
TX pt=0, ptime=20 …
   pkt loss=0 (0.0%)
```

Her `RX` side counted 45 missing packets, 5.3% of what the PBX sent: close to the 5% you set, but
not exact, because netem drops at random. Her `TX` side shows no loss: nothing is dropped on the
way *from* alice.

The PBX can't see the loss on its own: its packets left it fine. It learns from alice's reports.
Here is its line for its leg to alice (`1001-…`), 17 seconds into a call. After the channel name,
call time and codec (`ulaw` is Asterisk's name for PCMU), the counters come in two sets of four:
first what the PBX *received* on this leg, then what it *transmitted*.

```text
 ChannelId ........ UpTime.. Codec.   Count    Lost Pct  Jitter   Count    Lost Pct  Jitter RTT....
 1001-00000002      00:00:17 ulaw      832       0    0   0.001    832      34    4   0.001   0.000
```

The receive set shows 832 packets and nothing lost: alice's voice arrives clean. The transmit set
shows 832 packets sent and 34 lost, 4% (34 ÷ 832 = 4.1%, shown as a whole number). The PBX has that
figure only because alice reported it. Its loss counter only moves when one of alice's reports
arrives, so it lags a few seconds behind her own count.

Open one of alice's Sender Reports in the capture. Its report block is about the PBX's stream:

```text
Fraction lost: 13 / 256
Cumulative number of packets lost: 23
Extended highest sequence number received: 21323
Interarrival jitter: 4
```

- **Fraction lost** is the share lost *since the previous report*, in 256ths (RFC 3550 §6.4.1). Between
  this report and the one before, the highest sequence number went from 21057 to 21323: 266 packets
  expected, 14 missing. 14 ÷ 266 × 256 = 13.5, rounded down: 13/256, about 5%.
- **Cumulative number of packets lost** keeps counting from the start of the call: 9, then 23, then
  39, then 54 in the reports measured here.
- **Extended highest sequence number received** is the highest RTP sequence number alice has seen
  so far. Comparing it with the previous report's gives the number of packets expected.
- **Interarrival jitter** is in timestamp units, 8000 a second: 4 is 4 ÷ 8000 s, half a
  millisecond. Part 3 makes it grow.

```show
title: How the PBX learns about loss it can't see
text: Step through the PBX's voice to alice and alice's reports back. The PBX's loss figure only moves when one of her reports arrives.
simplifies: "One RTP message stands for the 266 packets between two reports, 14 of which netem dropped on r1. Only the report block's fields are shown, and only the cumulative count for the later reports. The counts are from the run measured for this lab."
scene:
  type: ladder
  parties: [{alice: alice (phone)}, {pbx: PBX (Asterisk)}]
  from: "this lab's capture on alice–r1 (RTCP), netem loss 5% on r1, Asterisk 20 and pjsua"
start:
  mark: {pbx: {text: "lost, as told: 9", tone: info}}
simulate:
  - caption: "The PBX sends its voice to alice, 266 packets between two of her reports. r1's netem drops 14 of them on the way. The PBX can't tell: every packet left it fine."
    send:
      - {from: pbx, to: alice, label: "voice (RTP): 266 sent, 14 lost at r1", color: "#c2255c"}
    mark: {alice: {text: "sees 14 gaps", tone: bad}}
  - caption: "alice's next report (an RTCP Sender Report) carries a block about the PBX's stream: 13/256 lost since the last report (14 of 266, about 5%), 23 lost since the call began, highest sequence number 21323, jitter 4 timestamp units (half a millisecond)."
    send:
      - from: alice
        to: pbx
        label: "loss report (RTCP SR)"
        color: "#1c7ed6"
        pdu: {proto: RTCP report block, fraction lost: 13/256, cumulative lost: 23, highest seq: 21323, jitter: 4}
        new: [fraction lost, cumulative lost, highest seq]
  - caption: "Only now does the PBX's figure move, from 9 to 23. It counts nothing itself; it repeats what alice told it."
    mark: {pbx: {text: "lost, as told: 23", tone: warn}, alice: null}
  - caption: "The next reports say 39, then 54 lost since the start. Between reports the PBX's figure stands still, so it always lags a few seconds behind alice's own count."
    send:
      - {from: alice, to: pbx, label: "loss report (RTCP SR)", color: "#1c7ed6", pdu: {proto: RTCP report block, cumulative lost: 39}, new: [cumulative lost]}
      - {from: alice, to: pbx, label: "loss report (RTCP SR)", color: "#1c7ed6", at: 0.6, pdu: {proto: RTCP report block, cumulative lost: 54}, new: [cumulative lost]}
    mark: {pbx: {text: "lost, as told: 54", tone: warn}}
```

```figure
type: header
title: The report block in one of alice's Sender Reports
note: "Layout from RFC 3550 §6.4.1. One block per stream the reporter receives."
fields:
  - {name: SSRC of the source, bits: 32, about: "which stream this block is about: the PBX's"}
  - {name: Fraction lost, bits: 8, value: 13, highlight: true, about: "lost since the last report, in 256ths"}
  - {name: Cumulative packets lost, bits: 24, value: 23, about: "lost since the call began"}
  - {name: Extended highest sequence number, bits: 32, value: 21323, about: "the highest sequence number received, with a count of wrap-arounds on top"}
  - {name: Interarrival jitter, bits: 32, value: 4, about: "in timestamp units, 8000 a second"}
  - {name: Last SR timestamp, short: LSR, bits: 32, about: "middle 32 bits of the last Sender Report's timestamp"}
  - {name: Delay since last SR, short: DLSR, bits: 32, about: "how long ago that Sender Report arrived: the sender uses LSR and DLSR to work out the round-trip time"}
```

At 50 packets a second, 5% loss is a gap of 20 ms about every 0.4 seconds. pjsua's decoder covers a
single missing packet with **packet loss concealment**, rebuilding a plausible 20 ms from the sound
around it (the International Telecommunication Union, Telecommunication Standardization Sector (ITU-T)
standardizes one such method in G.711 Appendix I); a run of lost packets is much harder
to hide.

```quiz
question: "With netem dropping on r1's eth2, why does alice's TX line show no loss at all?"
choices:
  - text: "pjsua doesn't measure loss on what it sends"
    why: "It does: its TX figures come from the PBX's reports about alice's stream. They show 0 because nothing on that path drops."
  - text: "netem on eth2 only touches packets leaving r1 by eth2, towards alice"
    correct: true
    why: "alice's voice enters r1 on eth2 and leaves by eth1, so the egress qdisc never sees it."
  - text: "The PBX hides loss from alice"
    why: "The PBX reports what it received. It received all of alice's packets."
```

```quiz
question: "Between two reports alice expected 266 packets and 14 were missing. What fraction lost does she report?"
choices:
  - text: "14"
    why: "That's the count. The field is a fraction, in 256ths of the packets expected."
  - text: "13/256"
    correct: true
    why: "14 ÷ 266 × 256 is 13.5, and the field keeps the whole part: 13."
  - text: "5%"
    why: "netem was set to 5%, but RTCP carries what really went missing in that interval, as an 8-bit fraction."
```

## Part 3 — Packets arriving unevenly

### The idea

On a real network, packets queue behind other traffic, and each one waits a different time. Here
you'll copy that. Keep the loss and make the delay vary: every packet towards alice waits 40 ms,
give or take up to 20 ms, so anything from 20 to 60 ms. Packets sent 20 ms apart can now arrive in
the wrong order.

```show
title: Sent evenly, arriving unevenly
text: Step through eight of the PBX's voice packets to alice, with netem holding each for 40 ms, give or take up to 20. Each column is one packet, by its RTP sequence number; times are milliseconds after the PBX sent the first.
simplifies: "Eight packets of one real call, captured at once on pbx and on alice (Dec 21) and timed with python3; the PBX's own sending already wanders by a millisecond or two around 20 ms. Times are rounded to 0.1 ms."
scene:
  type: lanes
  lanes: [{sent: sent (pbx)}, {arr: arrived (alice)}]
  slots: [{p1: seq 24601}, {p2: seq 24602}, {p3: seq 24603}, {p4: seq 24604}, {p5: seq 24605}, {p6: seq 24606}, {p7: seq 24607}, {p8: seq 24608}]
  from: "voip-rtp-quality-jitter-and-loss run, Dec 21: tcpdump -T rtp on pbx and alice, netem on r1"
start:
  mark: {sent.p1: "0.0 ms", sent.p2: "20.3 ms", sent.p3: "38.5 ms", sent.p4: "58.0 ms", sent.p5: "79.0 ms", sent.p6: "100.3 ms", sent.p7: "118.5 ms", sent.p8: "138.5 ms"}
simulate:
  - caption: "The PBX sends a packet about every 20 ms: 0, 20.3, 38.5, 58.0 ms and so on, eight packets in 138.5 ms. That is the even spacing alice's phone would like to see. (Just before this window, packet 24600 never arrived: netem's 5% loss.)"
    pins: {now: p1}
    mark: {sent.p1: {text: "0.0 ms", tone: info}}
  - caption: "The first two arrive after 39.5 and 36.0 ms in the network, so they land 16.8 ms apart instead of 20.3: already uneven."
    pins: {now: p2}
    mark: {arr.p1: {text: "39.5 ms", tone: ok}, arr.p2: {text: "56.3 ms", tone: warn}}
  - caption: "The next three are held longer, 40.5, 49.7 and 47.3 ms. Gaps of 22.7, 28.6 and 18.7 ms: the spacing the PBX sent is gone. That variation is jitter."
    pins: {now: p5}
    mark: {arr.p3: {text: "79.0 ms", tone: ok}, arr.p4: {text: "107.6 ms", tone: warn}, arr.p5: {text: "126.3 ms", tone: ok}}
  - caption: "Packet 24606 is held 50.4 ms and arrives at 150.8 ms."
    pins: {now: p6}
    mark: {arr.p6: {text: "150.8 ms", tone: ok}}
  - caption: "Packet 24608 is held only 21.9 ms, so it arrives at 160.4 ms, before 24607, sent 20 ms earlier."
    pins: {now: p8}
    mark: {arr.p8: {text: "160.4 ms (first)", tone: warn}}
  - caption: "24607, held 51.9 ms, comes in at 170.4 ms, after the packet that followed it. The jitter buffer must hold 24608 until 24607 is there, and play them back in order, 20 ms apart."
    pins: {now: p7}
    mark: {arr.p7: {text: "170.4 ms (late)", tone: bad}}
```

### See it

**Task 3.** Change the netem qdisc on `r1` so it keeps the loss and adds the delay. `tc qdisc
change` edits the qdisc you added in Task 2 instead of adding a second one. It lists
`loss 5%` again so the loss stays:

| Word | Meaning |
|---|---|
| `delay 40ms` | hold each packet 40 ms on average |
| `20ms` | the *jitter*: each packet's delay varies up to 20 ms either way |
| `loss 5%` | keep dropping 5% |

```bash on:r1
tc qdisc change dev eth2 root netem delay 40ms 20ms loss 5%
tc qdisc show dev eth2
```

Run `phone quality 15` on alice again and look at the `RX` lines.

### What happened

From the run measured for this lab:

```text
RX pt=0 …
   pkt loss=33 (5.6%), discrd=0 (0.0%), dup=0 (0.0%), reord=53 (8.9%)
             (msec)    min     avg     max     last    dev
   jitter     :   0.125  10.558  15.375   9.875   2.023
```

The loss is still there (33 packets, 5.6%). Two things are new: 53 packets (8.9%) arrived out of
order, and the jitter went from under a millisecond to about 10.5 ms on average.

- **Reordering.** netem gives each packet its own random delay, so a packet can overtake the one sent
  20 ms before it. 8.9% arrived out of order here. The jitter buffer puts them back in sequence
  before playing them, which only works if it holds enough packets.
- **Jitter, the RFC 3550 way.** For each packet the receiver compares the change in *arrival* time
  with the change in RTP *timestamp* since the packet before. If packets arrived exactly as spaced as
  they were sent, the difference is zero. The jitter figure is a running average of the size of that
  difference, each new packet moving it 1/16 of the way (RFC 3550 §6.4.1). Here it averaged about
  10.5 ms. In alice's RTCP reports it goes out in timestamp units, 8000 a second: a reported 80 means
  10 ms.
- **Why 1/16.** The spec fixes the formula so that a monitor can read reports from any phone the
  same way. It calls the method "the optimal first-order estimator", and says the 1/16 gain gives
  good noise reduction while still following real changes at a reasonable speed
  ([RFC 3550 §6.4.1](https://www.rfc-editor.org/rfc/rfc3550.html#section-6.4.1)). The cost is lag: one
  late packet moves the figure only a little, so a short burst of jitter shows up smoothed.

Jitter with no loss at all still costs sound: a packet that arrives after the jitter buffer has
already played its slot is thrown away, just like a lost one. A bigger buffer catches later packets
but delays every word you hear; that trade-off is why phones adapt the buffer's size to the jitter
they measure.

```quiz
question: "On a path with jitter but no loss, can a packet still be lost to the listener?"
choices:
  - text: "No: every packet arrives"
    why: "It arrives, but a packet that comes after the jitter buffer already played its 20 ms slot is useless and is thrown away."
  - text: "Yes: a packet that arrives after its playout time is discarded, like a lost one"
    correct: true
    why: "That's the trade-off a jitter buffer makes: hold more and add delay, or hold less and drop late packets."
```

```quiz
question: "alice's RTCP reports carry interarrival jitter in timestamp units. A reported value of 80 means what?"
choices:
  - text: "80 ms"
    why: "The units are RTP timestamp ticks, 8000 a second for G.711, not milliseconds."
  - text: "10 ms"
    correct: true
    why: "80 ticks ÷ 8000 ticks per second is 0.01 s."
  - text: "80 packets out of order"
    why: "Reordering is counted separately. Jitter is a running average of how unevenly packets arrive."
```

## Part 4 — How much sound per packet

### The idea

G.711 makes 8000 bytes of sound a second (8000 samples of one byte each), whatever the packet
size. What changes with ptime is how many packets carry those bytes. Every packet needs its own
headers, so fewer packets means fewer header bytes for the same sound. This Part measures the
saving and names its price.

### See it

First remove the impairment, so the numbers are clean. `tc qdisc del dev eth2 root` deletes the
netem qdisc, and eth2 goes back to its normal queueing:

```bash on:r1
tc qdisc del dev eth2 root
```

**Predict:** at 40 ms per packet, how many packets a second does alice send, how big is each one's
UDP payload, and what is the UDP Length?

**Task 4.** Give alice's endpoint 40 ms packets. In `/etc/asterisk/pjsip.conf` on the PBX, alice's
`[1001]` endpoint section has `allow=ulaw`; make it `allow=ulaw:40` and reload. The `:40` after a
codec name sets its packet size in milliseconds.

The `sed` command, piece by piece:

- `-i` edits the file in place.
- `/^\[1001\]$/,/^\[/` picks a range of lines: from a line that is exactly `[1001]` to the next line
  that starts a section (any line beginning with `[`). The first such range is alice's endpoint
  section, up to `[1001-auth]`. (`\[` is a literal bracket; `^` and `$` mean the start and end of the
  line.) The file has a second `[1001]` section further down, the aor that holds where alice's phone
  is registered, so the range opens again there and closes at `[1002]`. The aor has no `allow=` line,
  so nothing changes in it, and bob's `[1002]` section is never inside a range.
- `s/^allow=ulaw$/allow=ulaw:40/` replaces the line `allow=ulaw` with `allow=ulaw:40`, only inside
  that range.

Then `module reload res_pjsip.so` makes Asterisk reread the file, as in the previous lab.

```bash on:pbx
sed -i '/^\[1001\]$/,/^\[/s/^allow=ulaw$/allow=ulaw:40/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
```

Capture on the `alice`–`r1` link with the **Voice** preset and run `phone quality 15` on alice.
Open one RTP packet and write its UDP Length into `/root/answers/rtp-udp-length-40` on `alice`.
Replace `<the UDP length>` with the number:

```bash on:alice
echo <the UDP length> > /root/answers/rtp-udp-length-40
```

Then put the loss from Part 2 back and the delay from Part 3 (Tasks 2 and 3 check them again at the
end). This is one `add` with all the settings, because the `del` above removed the qdisc:

```bash on:r1
tc qdisc add dev eth2 root netem delay 40ms 20ms loss 5%
```

### What happened

The PBX's answer to alice's INVITE now carries `a=ptime:40`, and both directions switch:

```text
TX pt=0, ptime=40 …
   total 350pkt 112.0KB (126.0KB +IP hdr) @avg=64.0Kbps/72.0Kbps
```

Read it as in Part 1: 350 packets × 320 bytes of voice = 112.0 KB. With 40 bytes of headers on
each, 350 × 360 = 126.0 KB. Side by side with the 20 ms call:

| | 20 ms per packet | 40 ms per packet |
|---|---|---|
| packets per second | 50 | 25 |
| voice bytes per packet | 160 | 320 |
| UDP Length (8 UDP + 12 RTP + voice) | 180 | 340 |
| rate with IP headers (pjsua's figure) | 80 kbit/s | 72 kbit/s |

The voice itself is 64 kbit/s either way. Every packet adds 40 bytes of IP, UDP and RTP headers:
50 × 40 bytes × 8 = 16 kbit/s at 20 ms, half that at 40 ms. On Ethernet each packet also carries
a frame header, so the saving on the wire is bigger still.

The price: the phone has to collect 40 ms of sound before sending the first packet, which adds
20 ms to every word's delay, and each lost packet now cuts out 40 ms of speech instead of 20. That
is why 20 ms is the common default (RFC 3551 §4.5 names it the default for G.711).

```show
title: The same second of sound, in 20 ms and 40 ms packets
text: Step through 40 ms of alice's voice sent both ways. The voice bytes are the same; the headers are not.
simplifies: Only 40 ms of the stream is drawn; the table scales it to one second.
tables:
  "per second of voice":
    columns: [ptime, packets, voice bytes, header bytes]
    rows: []
simulate:
  - caption: At 20 ms, 40 ms of sound takes two packets, each 160 bytes of voice plus 40 bytes of IP, UDP and RTP headers.
    send:
      - {path: [alice, r1, pbx], label: "20 ms · UDP 180", color: "#e8590c", pdu: {proto: RTP (ptime 20), payload type: 0 PCMU, payload: 160 bytes, UDP length: 180}}
      - {path: [alice, r1, pbx], label: "20 ms · UDP 180", color: "#e8590c", at: 0.8}
    tables: {"per second of voice": {set: [["20 ms", "50", "8000", "2000"]]}}
  - caption: At 40 ms, the same 40 ms of sound is one packet with 320 bytes of voice and still 40 bytes of headers. The table shows the outcome per second, the same 8000 voice bytes with half the header bytes, which is the 8 kbit/s pjsua's rate dropped by.
    send:
      - {path: [alice, r1, pbx], label: "40 ms · UDP 340", color: "#e8590c", pdu: {proto: RTP (ptime 40), payload type: 0 PCMU, payload: 320 bytes, UDP length: 340}}
    tables: {"per second of voice": {set: [["40 ms", "25", "8000", "1000"]]}}
```

```figure
type: stack
title: One of alice's voice packets at 40 ms per packet
note: "320 bytes is 40 ms × 8000 samples/s × 1 byte."
layers:
  - {name: IPv4, bytes: 20}
  - {name: UDP, bytes: 8, note: "Length 340", highlight: true}
  - {name: RTP, bytes: 12}
  - {name: G.711 voice, bytes: 320, note: "40 ms of sound"}
```

```quiz
question: "Moving alice from 20 ms to 40 ms packets cut pjsua's rate from 80 to 72 kbit/s. Where did the 8 kbit/s go?"
choices:
  - text: "The voice was compressed harder"
    why: "G.711 is 64 kbit/s at any packet size. The codec didn't change."
  - text: "Half as many packets means half as many 40-byte headers"
    correct: true
    why: "25 packets × 40 bytes × 8 is 8 kbit/s of headers, against 16 kbit/s at 50 packets a second."
  - text: "Fewer packets were lost"
    why: "The impairment was removed before Task 4, and loss doesn't change the rate a phone sends at."
```

```quiz
question: "Why not use 100 ms packets and save even more?"
choices:
  - text: "Every word would wait 100 ms before it is sent, and each lost packet would cut out 100 ms of speech"
    correct: true
    why: "The phone must collect a packet's worth of sound before sending it, and loss takes whole packets. 20 ms balances that against header overhead."
  - text: "UDP can't carry more than 320 bytes of payload"
    why: "A UDP datagram can be far larger; 100 ms of G.711 is only 800 bytes."
```

## Implementation notes

- `phone quality` asks pjsua for its call quality dump (`call dump_q`), which pjsua writes to its log,
  `/var/log/phone.log`.
- netem is part of the Linux kernel's traffic control. `delay 40ms 20ms` gives each packet its own
  delay around 40 ms, up to 20 ms either way.
- The numbers in this workbook come from runs in this lab. Loss and jitter are random, so yours will
  differ a little run to run.

## Summary

- Each RTP packet has a sequence number, which shows loss and order, and a timestamp, which says when its sound should play.
- Beside every voice stream, RTCP carries reports. Each end tells the other what it received, every few seconds, so a problem shows up in the reports seconds after it starts, never at once.
- You dropped 5% of the packets on one link. alice's phone counted the loss itself, but the PBX learned of it only from her reports.
- Uneven arrival is jitter. A jitter buffer evens it out, but a packet that arrives after its turn to play is as good as lost.
- The reported jitter is a running average that moves only 1/16 of the way with each packet, so short bursts look smoothed.
- Putting 40 ms of sound in each packet instead of 20 ms halved the header overhead, but it adds delay and makes each lost packet cost more sound.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Sequence number | The RTP counter that goes up by one per packet and shows loss and order | RTP carries the voice, RTCP reports on it |
| Timestamp | The RTP counter of audio samples that says when a packet's sound should play | RTP carries the voice, RTCP reports on it |
| RTCP | RTP Control Protocol, the reports that run beside each voice stream | RTP carries the voice, RTCP reports on it |
| Sender Report and Receiver Report | The RTCP reports of an end that sends audio, or only listens | RTP carries the voice, RTCP reports on it |
| Loss | A packet that never arrives | Loss, jitter and the jitter buffer |
| Jitter | Variation in how long packets take to arrive | Loss, jitter and the jitter buffer; Part 3 |
| Jitter buffer | The few packets a phone holds so that it can play sound at a steady rate | Loss, jitter and the jitter buffer |
| Fraction lost | The share of packets lost since the previous report, in 256ths | Part 2 |
| Packet loss concealment | Rebuilding a missing piece of sound from the sound around it | Part 2 |
| ptime | How many milliseconds of sound go in one RTP packet | Packet size: ptime; Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-rtp-quality-jitter-and-loss
```

## Further consideration

1. The PBX learned about the loss towards alice only from her RTCP reports. What would it know if
   alice's reports were lost too?
2. Loss of 5% spread evenly and 5% in bursts of five packets give the same `Fraction lost`. Which
   sounds worse, and why?
3. A WAN (Wide Area Network) link carries 30 calls. How much bandwidth does moving from 20 ms to 40 ms packets save at
   the IP layer, and what does it cost the callers?
4. Where in this network would you apply QoS so that bob's voice to alice gets through a congested
   link first? Which reading covers it?

## Reference

- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html): RTP and RTCP: compound packets (§6.1), report intervals and randomization (§6.3), sender and receiver reports, fraction lost, cumulative loss and interarrival jitter (§6.4), the jitter estimator (§6.4.1, §A.8) (Parts 1–3)
- H. Schulzrinne, S. Casner, R. Frederick and V. Jacobson, ["RTP: A Transport Protocol for Real-Time Applications", RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html), July 2003: authors, obsoletes RFC 1889 (Introduction); §5.1 sequence number for loss and order, timestamp counting through silence, random initial values; §6.2 why the RTCP interval scales, 5% of session bandwidth, 5-second minimum; §6.4.1 why the jitter gain is 1/16 (Concepts, Part 3)
- [RFC 3551 §4.5](https://www.rfc-editor.org/rfc/rfc3551.html#section-4.5): audio encodings and the default packetization time (Part 4)
- [RFC 8866 §6.4](https://www.rfc-editor.org/rfc/rfc8866.html#section-6.4): the `ptime` attribute (Part 4)
- [ITU-T G.711 Appendix I](https://www.itu.int/rec/T-REC-G.711): packet loss concealment for G.711 (Part 2)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): netem delay, jitter and loss (Parts 2, 3)
- [tc(8)](https://man7.org/linux/man-pages/man8/tc.8.html): `tc qdisc add`, `change` and `del`, the `root` qdisc and `-s` statistics (Parts 2–4)
- [GNU sed manual](https://www.gnu.org/software/sed/manual/sed.html): `-i`, address ranges and the `s` command (Part 4)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `allow` with a per-codec packetization time (Part 4)
