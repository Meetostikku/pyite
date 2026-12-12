# Voice quality: RTCP, loss, jitter and packet size

## Scenario

The office from `voip-sip-registration-and-first-call` is back: `alice` (1001) and `bob` (1002)
register with an Asterisk PBX (Private Branch Exchange), and every call's voice runs through the PBX.
Calls sound fine today, and the reports the two ends exchange in RTCP (RTP Control Protocol; RTP is
the Real-time Transport Protocol that carries the voice) say so.

Your job is to make them worse on purpose, one problem at a time, and watch how the two ends of a
call notice. You'll read the quality reports the phones and the PBX send each other, drop packets
on alice's link, then make them arrive unevenly, and finally change how much sound each packet
carries.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |
| `r1` | router (FRR); its eth2 faces alice | eth1 `10.0.10.1/24` → pbx; eth2 `10.0.1.1/24` → alice; eth3 `10.0.2.1/24` → bob |
| `pbx` | Asterisk 20 PBX; relays all voice (`direct_media=no`) | `10.0.10.10/24`, gateway `10.0.10.1` |

The impairments go on `r1`'s eth2, so they hit only packets travelling *towards* alice: bob's voice
as the PBX relays it, and the PBX's reports to alice. Packets from alice travel clean.

## Concepts for this lab

`voip-reading-voice-quality-and-qos` covers these in depth.

### RTP carries the voice, RTCP reports on it

Each RTP (Real-time Transport Protocol, Request for Comments (RFC) 3550) packet carries a **sequence number** that goes up
by one per packet, and a **timestamp** that counts audio samples (8000 a second for G.711). A
receiver uses the sequence numbers to spot missing and out-of-order packets, and the timestamps to
know *when* each packet's sound should play.

Alongside every RTP stream runs **RTCP** (RTP Control Protocol, same RFC), on the next port up. A few
times a minute each end sends a report: a **Sender Report** (packet type 200) if it is sending
audio, a **Receiver Report** (201) if it is only listening. Both carry a *report block* about what
the sender of the report has *received*: how many packets went missing, and how jittery they were.
That's how a phone learns about problems on the path *to the other end*.

### Loss, jitter and the jitter buffer

**Loss** is a packet that never arrives. **Jitter** is variation in how long packets take: packets
sent every 20 ms arrive 12 ms apart, then 31, then 17. A phone can't play sound the instant it
arrives, or every late packet would leave a gap. It holds a few packets in a **jitter buffer** and
plays them out at the steady rate they were sent. A packet that arrives after its turn to play is
as good as lost.

### Packet size: ptime

**ptime** (packetisation time) is how many milliseconds of sound go in one RTP packet. More sound per
packet means fewer packets, so less overhead from the IP (Internet Protocol), UDP (User Datagram Protocol) and RTP
headers, but each lost packet takes a bigger bite out of
the sound, and the sender waits longer before it can send the first one.

## Before you start

- `voip-sip-registration-and-first-call`: the call flow, SDP (Session Description Protocol) and RTP packets this
  lab builds on.

Use the terminals and the **Capture** panel as in that lab: the **Voice** preset shows SIP (Session Initiation Protocol), RTP and
RTCP together. Start a capture before the call. Two new tools:

- `phone quality 15` on alice calls bob for 15 seconds, then prints what alice's phone measured.
  The **alice calls bob for 15 seconds** test runs the same thing.
- `tc` on `r1` sets a **netem** queueing discipline (Linux's network emulator) on an interface:
  `tc qdisc show dev eth2` shows it, `tc -s qdisc show dev eth2` adds its counters.

## Part 1 — The reports both ends send

### The idea

Neither phone can see the other end's speaker, so they tell each other. Every few seconds, RTCP
carries the receiving side's view back to the sender: "of the packets you sent me since my last
report, this share went missing, and this is how uneven they were".

### See it

Capture on the `alice`–`r1` link with the **Voice** preset. Then, on alice:

```bash on:alice
phone quality 15
```

Next to the steady RTP, a packet goes each way every few seconds, between port 4001 on alice
(one above her RTP port 4000) and an odd port on the PBX (one above its RTP port). In the capture
for this lab:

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
`/root/answers/rtcp-type` on `alice`:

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

`RX` is what she received; `TX` is what she sent, with the loss and jitter figures the PBX reported
back to her over RTCP. The jitter columns are in milliseconds (minimum, average, maximum, last,
deviation), and the `RTT` line is the round-trip time to the PBX, worked out from RTCP timestamps:
well under a millisecond on these local area networks (LANs).

## Part 2 — Losing packets

### The idea

Drop one packet in twenty on the way to alice. alice will count the gaps in the sequence numbers
herself, and her RTCP reports will tell the PBX.

### See it

**Task 2.** Make `r1` drop 5% of the packets it sends towards alice:

```bash on:r1
tc qdisc add dev eth2 root netem loss 5%
tc qdisc show dev eth2
```

Capture on the `alice`–`r1` link again, then run `phone quality 15` on alice. While the call is up,
run **The PBX's view of the calls in progress** on the PBX:

```bash on:pbx
asterisk -rx "pjsip show channelstats"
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

Her `TX` side shows no loss: nothing is dropped on the way *from* alice. The PBX can't see the loss
on its own; it learns from alice's reports. On its leg to alice (`1001-…`), the loss shows up under
*Transmit* (the second set of columns), 17 seconds into a call:

```text
 ChannelId ........ UpTime.. Codec.   Count    Lost Pct  Jitter   Count    Lost Pct  Jitter RTT....
 1001-00000002      00:00:17 ulaw      832       0    0   0.001    832      34    4   0.001   0.000
```

Its loss counter only moves when one of alice's reports arrives, so it lags a few seconds behind
her own count.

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

At 50 packets a second, 5% loss is a gap of 20 ms about every 0.4 seconds. pjsua's decoder covers a
single missing packet with **packet loss concealment**, rebuilding a plausible 20 ms from the sound
around it (the International Telecommunication Union, Telecommunication Standardization Sector (ITU-T)
standardises one such method in G.711 Appendix I); a run of lost packets is much harder
to hide.

## Part 3 — Packets arriving unevenly

### The idea

Now keep the loss and make the delay vary: every packet towards alice waits 40 ms, give or take
up to 20 ms. Packets sent 20 ms apart can now arrive in the wrong order.

### See it

**Task 3.** Change the netem qdisc on `r1` so it keeps the loss and adds the delay:

```bash on:r1
tc qdisc change dev eth2 root netem delay 40ms 20ms loss 5%
tc qdisc show dev eth2
```

Run `phone quality 15` on alice again and look at the RX lines.

### What happened

From the run measured for this lab:

```text
RX pt=0 …
   pkt loss=33 (5.6%), discrd=0 (0.0%), dup=0 (0.0%), reord=53 (8.9%)
             (msec)    min     avg     max     last    dev
   jitter     :   0.125  10.558  15.375   9.875   2.023
```

- **Reordering.** netem gives each packet its own random delay, so a packet can overtake the one sent
  20 ms before it. 8.9% arrived out of order here. The jitter buffer puts them back in sequence
  before playing them, which only works if it holds enough packets.
- **Jitter, the RFC 3550 way.** For each packet the receiver compares the change in *arrival* time
  with the change in RTP *timestamp* since the packet before. If packets arrived exactly as spaced as
  they were sent, the difference is zero. The jitter figure is a running average of the size of that
  difference, each new packet moving it 1/16 of the way (RFC 3550 §6.4.1). Here it averaged about
  10.5 ms. In alice's RTCP reports it goes out in timestamp units, 8000 a second: a reported 80 means
  10 ms.

Jitter with no loss at all still costs sound: a packet that arrives after the jitter buffer has
already played its slot is thrown away, just like a lost one. A bigger buffer catches later packets
but delays every word you hear; that trade-off is why phones adapt the buffer's size to the jitter
they measure.

## Part 4 — How much sound per packet

### The idea

G.711 makes 8000 bytes of sound a second, whatever the packet size. What changes with ptime is how
many packets carry it, so how many headers go with it.

### See it

First remove the impairment, so the numbers are clean:

```bash on:r1
tc qdisc del dev eth2 root
```

**Predict:** at 40 ms per packet, how many packets a second does alice send, how big is each one's
UDP payload, and what is the UDP Length?

**Task 4.** Give alice's endpoint 40 ms packets. In `/etc/asterisk/pjsip.conf` on the PBX, alice's
`[1001]` endpoint section has `allow=ulaw`; make it `allow=ulaw:40` and reload:

```bash on:pbx
sed -i '/^\[1001\]$/,/^\[1001-auth\]$/s/^allow=ulaw$/allow=ulaw:40/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
```

Capture on the `alice`–`r1` link with the **Voice** preset and run `phone quality 15` on alice.
Open one RTP packet and write its UDP Length into `/root/answers/rtp-udp-length-40` on `alice`.

Then put the loss from Part 2 back and the delay from Part 3 (Tasks 2 and 3 check them again at the
end):

```bash on:r1
tc qdisc add dev eth2 root netem delay 40ms 20ms loss 5%
```

### What happened

The PBX's answer to alice's INVITE now carries `a=ptime:40`, and both directions switch:

```text
TX pt=0, ptime=40 …
   total 350pkt 112.0KB (126.0KB +IP hdr) @avg=64.0Kbps/72.0Kbps
```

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

## Implementation notes

- `phone quality` asks pjsua for its call quality dump (`call dump_q`), which pjsua writes to its log,
  `/var/log/phone.log`.
- netem is part of the Linux kernel's traffic control. `delay 40ms 20ms` gives each packet its own
  delay around 40 ms, up to 20 ms either way.
- The numbers in this workbook come from runs in this lab. Loss and jitter are random, so yours will
  differ a little run to run.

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

- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550): RTP and RTCP: compound packets (§6.1), report intervals and randomisation (§6.3), sender and receiver reports, fraction lost, cumulative loss and interarrival jitter (§6.4), the jitter estimator (§6.4.1, §A.8) (Parts 1–3)
- [RFC 3551 §4.5](https://www.rfc-editor.org/rfc/rfc3551#section-4.5): audio encodings and the default packetisation time (Part 4)
- [RFC 8866 §6.4](https://www.rfc-editor.org/rfc/rfc8866#section-6.4): the `ptime` attribute (Part 4)
- [ITU-T G.711 Appendix I](https://www.itu.int/rec/T-REC-G.711): packet loss concealment for G.711 (Part 2)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): netem delay, jitter and loss (Parts 2, 3)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `allow` with a per-codec packetisation time (Part 4)
