# Marking voice and signaling

## Introduction

**What this series is about.** A voice call needs its packets to arrive steadily and soon; a file
upload only needs them to arrive. When both share a slow line, a router that treats every packet the
same lets the upload ruin the call. This series, *Voice QoS on the routers*, gives voice its
Quality of Service (QoS): first a mark on each packet that says what it is, then a queue that acts
on the mark.

**The problem in this lab.** A router can't hear that a packet is voice. Something has to write a
class into the packet's Internet Protocol (IP) header, and the network has to decide whose writing
to believe.

**Where it came from.** The label has two generations. RFC 791 (Request for Comments, the
Internet's numbered standards) had described a three-bit IP Precedence field as "an independent
measure of the importance of this datagram". Early commercial routers mostly ignored it, but by
1998 it was widely deployed, if not quite as RFC 791 intended
([RFC 2474 §4.2.1, §4.2.2](https://www.rfc-editor.org/rfc/rfc2474.html#section-4.2.1)).

In December 1998 Differentiated Services (DiffServ) redefined that byte, in RFC 2474. It didn't
start from a blank byte: it kept the old precedence values working, as the Concepts section shows.
The recommended marks for voice came in RFC 4594 in 2006; `voip-reading-voice-quality-and-qos` says
who wrote both.

**Where this lab fits.** It is the first of two labs in the qos series of the Internet Protocol
telephony module, after the nat series (`voip-nat-ice-turn`) and before `voip-qos-priority-queue`,
which builds the queue that acts on these marks. The reading `voip-reading-voice-quality-and-qos`
covers the markings in depth.

## Before you start

This lab assumes you know the voice packets of a call and the reports beside them, and have seen a
router sort traffic into classes. These lessons cover that:

- `voip-rtp-quality-jitter-and-loss`: RTP (Real-time Transport Protocol), RTCP (RTP Control
  Protocol) and `phone quality`.
- `qos-diffserv`: classes and remarking on a router with tc.

Use the **Capture** panel with the **Voice** preset; the **DSCP EF** preset shows only packets
marked EF (Expedited Forwarding, the voice class; DSCP stands for Differentiated Services Code
Point, the class number, explained below). `phone call 600` on alice calls the PBX's (Private Branch Exchange's) echo test, `phone hangup` ends it.

## Scenario

A branch office has one desk phone, `alice` (1001), and a computer, `pc`. The phone registers across
a WAN (Wide Area Network) line, `r1`–`r2`, with the Asterisk PBX at head
office. Today nothing on the path tells voice apart from a file upload: every packet leaves with
the same unmarked header.

In this lab you give the PBX's voice and its signaling their DiffServ (Differentiated Services)
marks. You see what the phone marks by itself. Then you decide at `r1`, the edge of the network,
which marks to believe. The next lab (`voip-qos-priority-queue`) builds the queue that acts on them.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` (voice LAN, local area network) |
| `pc` | branch computer | `10.0.3.10/24`, gateway `10.0.3.1` (data LAN) |
| `r1` | branch router (FRR) | eth1 `10.0.1.1/24` → alice; eth2 `10.0.0.0/31` → r2; eth3 `10.0.3.1/24` → pc |
| `r2` | head office router (FRR) | eth1 `10.0.0.1/31` → r1; eth2 `10.0.10.1/24` → pbx; eth3 `10.0.20.1/24` → srv |
| `pbx` | Asterisk 20 PBX; relays all voice; echo test on 600 | `10.0.10.10/24`, gateway `10.0.10.1` |
| `srv` | head office file server (iperf3) | `10.0.20.10/24`, gateway `10.0.20.1` |

**What's real here, and what stands in.** The marks, the captures and the counters are real: every
`tos` value in this lab was read off real packets. Three things stand in for the real thing:

- **The phone is software.** `alice` runs pjsua, the command-line phone from the pjproject SIP
  (Session Initiation Protocol) library, driven by the `phone` command. It has no speaker or microphone: it plays a test tone
  file into each call. A desk phone marks its packets the same way, from its own settings.
- **The routers are Linux.** `r1` and `r2` run FRR (the FRRouting suite) for routing, but the
  marking in Part 4 is done by the Linux kernel underneath, with nftables. A branch router from a
  vendor does the same job with its own commands; the `vendors` block in Part 4 shows Cisco's.
- **The WAN is a virtual cable** between containers, much faster than a real branch line. In this
  lab that doesn't matter, since nothing queues yet. The next lab slows it down to 2 Mbit/s.

## Concepts for this lab

`voip-reading-voice-quality-and-qos` and `qos-reading-diffserv-classes` cover these in depth. Here
is the short version this lab needs.

### The DS field: a label in every packet

**The gist:** a router can't hear that a packet is voice. So the sender, or a router on the way,
writes a small class number into the packet's header. Routers further on read that number and decide
how to treat the packet. Making those decisions is QoS (Quality of Service).

The number lives in the second byte of every IPv4 (Internet Protocol version 4) header. RFC (Request
for Comments) 791 called that byte Type of Service (TOS). RFC 2474 §3 redefined it as the **DS
field**:

- Its top six bits are the **DSCP** (Differentiated Services Code Point): a number from 0 to 63 that
  names a class.
- Its bottom two bits are ECN (Explicit Congestion Notification). This lab leaves them at 0.

A DSCP is not a request that a router must honor. It is a label. Each router along the path can
read it, act on it, keep it or overwrite it.

**Reading it in a capture.** Tools often print the whole byte rather than the DSCP. tcpdump writes
`tos 0xb8`. In binary, 0xb8 is 10111000. Its top six bits, 101110, are 46. Because the DSCP sits
two bits up, the byte is always the DSCP times four: 46 × 4 = 184 = 0xb8.

| Class | Use in this lab | DSCP | DS byte (`tos`) |
|---|---|---|---|
| EF, Expedited Forwarding (RFC 3246) | voice (RTP) | 46 | `0xb8` |
| CS5, Class Selector 5 (RFC 4594 §4.2) | call signaling (SIP) | 40 | `0xa0` |
| CS3, Class Selector 3 | SIP in Cisco's designs and Asterisk's sample | 24 | `0x60` |
| CS0, default | everything else | 0 | `0x0` |

RFC 4594 recommends **EF** for the voice itself (RTP) and **CS5** for call signaling (SIP). Many
networks use CS3 for SIP instead. What matters is that one network agrees on one value.

**Why the class selectors look like old numbers.** RFC 791 had already put a three-bit IP Precedence
field at the top of the TOS byte. To keep partial compatibility with it, RFC 2474 set aside the DSCPs
whose last three bits are 0, the Class Selector codepoints. Each old precedence value then still selects
a comparable treatment
([RFC 2474 §4.2.1, §4.2.2](https://www.rfc-editor.org/rfc/rfc2474.html#section-4.2.1)). That is why CS5
is 40: precedence 5 followed by three zero bits.

### Who marks, and who is believed

The sender sets the DSCP when it opens its socket. Every router after it then has two choices:

- **Trust** the mark: keep it and act on it.
- **Remark**: overwrite it with what the network's own policy says.

RFC 2475 §2.3.4.2 puts this job at the edge of a DiffServ domain. An ingress node "must assume that
the incoming traffic may not conform" and enforce the policy itself. That edge is the **trust
boundary**. Here it is `r1`, the first router the branch's packets meet.

**Why not simply trust every mark?** RFC 2474's security section answers. The whole point of
DiffServ is that some packets get better service than others, and the DSCP is what picks the
service. So anyone who sets a better DSCP, or injects packets with one, can steal better service.

Taken far enough, theft of service becomes denial of service, when the extra traffic uses up what
other traffic needed. The defense it names is conditioning at the domain boundary: boundary nodes
must make sure every packet entering is marked with a value right for that traffic and that domain,
remarking it if necessary ([RFC 2474 §7.1](https://www.rfc-editor.org/rfc/rfc2474.html#section-7.1)).

## Part 1 — Marking the PBX's voice EF

### The idea

The PBX sends the voice towards alice. It knows which of its packets are voice, so it is the right
place to mark them.

PJSIP, the SIP stack Asterisk uses, splits its configuration into objects. The **endpoint** describes one
phone, and it owns the media options. So the voice mark, `tos_audio`, goes on the endpoint. Here it
goes on the `[phone]` template that every phone's endpoint inherits.

```show
title: Before and after tos_audio
text: Step through one RTP packet from the PBX to alice, before and after the endpoint marks it.
simplifies: One packet stands for the PBX's whole RTP stream. Its RTCP and alice's own packets are left out; they stay unmarked.
start:
  ports: {pbx:eth1: {text: "tos 0x0", tone: muted}}
simulate:
  - caption: Today the PBX's RTP for alice leaves with DS byte 0x0, the same as any upload. No router on the way can tell it is voice.
    send:
      - path: [pbx, r2, r1, alice]
        label: "RTP · CS0"
        color: "#c2255c"
        pdu: {proto: IPv4 + RTP, source: 10.0.10.10, destination: 10.0.1.11, DS byte: "0x00", DSCP: "0 (CS0)"}
  - caption: With tos_audio=ef on the endpoint, Asterisk sets the DS byte on its RTP socket. Every voice packet now carries DSCP 46, and any router on the path can pick it out.
    ports: {pbx:eth1: {text: "RTP: EF", tone: ok}}
    send:
      - path: [pbx, r2, r1, alice]
        label: "RTP · EF"
        color: "#c2255c"
        pdu: {proto: IPv4 + RTP, source: 10.0.10.10, destination: 10.0.1.11, DS byte: "0xb8", DSCP: "46 (EF)"}
        new: [DS byte, DSCP]
```

### See it

**Task 1.** Mark the PBX's RTP EF. Add `tos_audio=ef` to the `[phone]` template and reload PJSIP:

```bash on:pbx
sed -i 's/^rtp_symmetric=yes$/rtp_symmetric=yes\ntos_audio=ef/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "pjsip show endpoint 1001" | grep tos_audio
```

What each line does:

| Piece | Meaning |
|---|---|
| `sed -i 's/A/B/' file` | edit the file in place (`-i`), replacing text that matches A with B |
| `^rtp_symmetric=yes$` | the whole line `rtp_symmetric=yes`, which appears once, in the `[phone]` template |
| `rtp_symmetric=yes\ntos_audio=ef` | the same line, then a new line (`\n`) with `tos_audio=ef` |
| `asterisk -rx "…"` | connect to the running Asterisk (`-r`) and run one console command (`-x`) |
| `module reload res_pjsip.so` | make the PJSIP module read `pjsip.conf` again |
| `pjsip show endpoint 1001 \| grep tos_audio` | print alice's endpoint and keep only the `tos_audio` line |

**Predict:** the endpoint now says EF. Which of the call's four streams (RTP and RTCP, each way) will
carry it?

Capture on the `r1`–`r2` link with the **Voice** preset, call 600 from alice for a few seconds, and
open one RTP packet from 10.0.10.10.

### What happened

`pjsip show endpoint 1001` prints `tos_audio : 184`. Asterisk stores the whole DS byte as a decimal
number: 184 is 0xb8. On the wire, in this lab's capture on `r1`–`r2`:

```text
IP (tos 0x0, ...)   10.0.1.11.4006 > 10.0.10.10.10050      alice's RTP
IP (tos 0x0, ...)   10.0.10.10.10051 > 10.0.1.11.4007      the PBX's RTCP
IP (tos 0xb8, ...)  10.0.10.10.10050 > 10.0.1.11.4006      the PBX's RTP
```

Read each line as: the DS byte, then source address.port `>` destination address.port.

Only the PBX's RTP (port 10050) now carries EF. Each of those packets is 200 bytes of IP: 160 bytes
of G.711 sound (the uncompressed telephone codec, built on pulse code modulation (PCM);
here its PCM mu-law (PCMU) flavor) plus the RTP, UDP (User Datagram
Protocol) and IP headers. Two things did not change:

- **The PBX's RTCP** (port 10051, the next one up) still leaves with `tos 0x0`. `tos_audio` marked
  the RTP socket only. The quality reports are not voice, and a lost one costs nothing audible.
- **alice's own packets** are unmarked. The PBX can only mark what it sends.

So of the four streams, one is marked. The reload was enough: the next call's RTP was marked.

```show
title: The mark on each stream, as the capture shows it
text: Step through the three streams the capture saw on r1–r2 after Task 1. Read the tos value first, then who sent the packet.
simplifies: "The lines are this lab's capture as printed above, cut to the DS byte (tos) and the addresses; tcpdump prints more fields where the ... is. The PBX's RTCP to alice is the fourth stream and is left out of the capture here."
scene:
  type: terminal
  host: "Capture panel: r1–r2"
  prompt: "preset"
  from: "this lab's capture on r1–r2 after Task 1, Voice preset, Asterisk 20 and pjsua"
simulate:
  - caption: "alice's voice going to the PBX (her RTP, from port 4006): tos 0x0, no mark. The PBX can only mark what it sends itself."
    run:
      cmd: Voice
      out: "IP (tos 0x0, ...)   10.0.1.11.4006 > 10.0.10.10.10050"
      hl: {"tos 0x0": muted}
  - caption: "The PBX's quality reports to alice (its RTCP, from port 10051, one above its RTP): still tos 0x0. tos_audio marks the voice socket only."
    run:
      out: "IP (tos 0x0, ...)   10.0.10.10.10051 > 10.0.1.11.4007"
      hl: {"tos 0x0": muted}
  - caption: "The PBX's voice to alice (its RTP, from port 10050): tos 0xb8. That is DSCP 46, Expedited Forwarding (EF), the voice class. One stream of four carries the mark."
    run:
      out: "IP (tos 0xb8, ...)  10.0.10.10.10050 > 10.0.1.11.4006"
      hl: {"tos 0xb8": ok, "10.0.10.10.10050": ok}
```

<details class="deeper"><summary>Going deeper: EF and Linux permissions</summary>

Asterisk's QoS page warns that on Linux, EF needs Asterisk built with libcap when it doesn't run as
root. This PBX runs as user `asterisk` and marked EF, as the capture shows.

</details>

```quiz
question: "After Task 1, which packets on r1–r2 carry DSCP EF?"
choices:
  - text: "Only the RTP the PBX sends towards alice"
    correct: true
    why: "tos_audio marks the PBX's RTP socket. Its RTCP stays at 0x0, and alice's packets are marked by alice, not by the PBX."
  - text: "Everything belonging to the call, in both directions"
    why: "A mark is set by whoever sends the packet. The PBX can't mark what alice sends."
  - text: "The PBX's RTP and RTCP"
    why: "In the capture the PBX's RTCP, one port above its RTP, still carries tos 0x0."
```

## Part 2 — Marking SIP CS5 on the transport

### The idea

SIP belongs to a different PJSIP object: the **transport**. A transport is the socket that sends and
receives signaling, here UDP port 5060. Its `tos` option marks every SIP message sent over it.

The socket matters. Asterisk opens it once, at start-up, and the mark is a property of the open
socket. So the question is when a change to the transport reaches the socket.

### See it

**Predict:** you add `tos=cs5` to the transport and reload, as in Task 1. Will the PBX's next SIP
message leave marked?

Try it, then call 600 with a capture on `r1`–`r2` and look at the `tos` of the PBX's SIP:

```bash on:pbx
sed -i 's/^bind=0.0.0.0:5060$/bind=0.0.0.0:5060\ntos=cs5/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "pjsip show transport udp" | grep tos
```

The `sed` works as in Task 1. It finds the line `bind=0.0.0.0:5060`, which appears only in the
`[udp]` transport, and adds `tos=cs5` after it. `pjsip show transport udp` prints what Asterisk now
holds for that transport.

**Task 2.** Make the mark take effect: restart Asterisk. `alice` stays registered across it; the PBX
keeps its contacts in its own database.

```bash on:pbx
asterisk -rx "core restart now"
```

`core restart now` stops Asterisk at once, without waiting for calls to end, and starts it again.

Call 600 again with the capture running.

### What happened

After the reload, `pjsip show transport udp` already said `tos : 160` (160 is 0xa0, CS5). Yet in
this lab's capture the PBX's SIP still left with `tos 0x0`. Only after `core restart now` did it
change:

```text
IP (tos 0xa0, ...)  10.0.10.10.5060 > 10.0.1.11.5060: SIP
```

Asterisk's documentation says so in plain words: changes to a transport "will only be effected on a
complete restart of Asterisk. A module reload will not suffice." The reload updated what Asterisk
had read, but the socket stayed open with its old setting. The restart opened a new one.

```show
title: What the configuration says, and what the wire says
text: Step through a reload and a restart on the PBX. Each time, read what Asterisk reports, then make it send one SIP message and read the mark it really leaves with.
simplifies: "From a fresh start of this lab, with tcpdump on the PBX's own eth1 instead of r1–r2. Each capture ran next to `pjsip qualify 1001`, which makes the PBX send one OPTIONS to alice, so there is a SIP message of its own to look at; only the tcpdump command and the first three lines of its output are shown. The reload's sed is shortened in the caption."
scene:
  - type: terminal
    host: "root@pbx"
    prompt: "#"
    from: "this lab, Dec 21 run, Asterisk 20 and tcpdump on pbx eth1"
  - type: table
    from: "this lab, Dec 21 run"
tables:
  "pbx: SIP's mark":
    columns: [where you look, tos it shows]
    rows:
      - ["pjsip show transport", "0"]
      - ["on the wire", ""]
simulate:
  - caption: "Before any change, the [udp] transport's tos is 0: no mark."
    run:
      cmd: asterisk -rx "pjsip show transport udp" | grep tos
      out: |
         tos                         : 0
      hl: {": 0": muted}
  - caption: "You add tos=cs5 to the transport (the sed) and reload res_pjsip. Asterisk now reports 160, the byte 0xa0 written in decimal: CS5."
    run:
      cmd: asterisk -rx "module reload res_pjsip.so"; asterisk -rx "pjsip show transport udp" | grep tos
      out: |
        Module 'res_pjsip.so' reloaded successfully.
         tos                         : 160
      hl: {": 160": ok}
    tables: {"pbx: SIP's mark": {set: [["pjsip show transport", "160"]]}}
  - caption: "But the wire disagrees. The PBX's OPTIONS to alice still leaves with tos 0x0: the socket was opened at start-up with the old setting, and a reload doesn't reopen it."
    run:
      cmd: 'timeout 6 tcpdump -c 1 -nv -i eth1 "udp src port 5060"'
      out: |
        08:43:14.024955 IP (tos 0x0, ttl 64, id 57670, offset 0, flags [DF], proto UDP (17), length 420)
            10.0.10.10.5060 > 10.0.1.11.5060: SIP, length: 392
        	OPTIONS sip:1001@10.0.1.11:5060;ob SIP/2.0
      hl: {"tos 0x0": bad}
    tables: {"pbx: SIP's mark": {set: [["on the wire", "0x0"]]}}
    mark: {"pbx: SIP's mark": {"on the wire": bad}}
  - caption: "A full restart (core restart now) opens the transport again. The show command still says 160, as it did after the reload."
    run:
      cmd: asterisk -rx "core restart now"; sleep 20; asterisk -rx "pjsip show transport udp" | grep tos
      out: |
         tos                         : 160
      hl: {": 160": ok}
  - caption: "Now the wire agrees: the next OPTIONS leaves with tos 0xa0. So a show command reports what Asterisk read; only a capture proves the mark."
    run:
      cmd: 'timeout 6 tcpdump -c 1 -nv -i eth1 "udp src port 5060"'
      out: |
        08:43:41.089104 IP (tos 0xa0, ttl 64, id 17526, offset 0, flags [DF], proto UDP (17), length 420)
            10.0.10.10.5060 > 10.0.1.11.5060: SIP, length: 392
        	OPTIONS sip:1001@10.0.1.11:5060;ob SIP/2.0
      hl: {"tos 0xa0": ok}
    tables: {"pbx: SIP's mark": {set: [["on the wire", "0xa0"]]}}
    mark: {"pbx: SIP's mark": {"on the wire": ok}}
```

A show command tells you what Asterisk *read*, not what its sockets *do*. When a mark matters, check
the wire.

<details class="deeper"><summary>Going deeper: allow_reload</summary>

A transport can be made reloadable (`allow_reload=yes`). Its documentation explains why that is off
by default: reloading a transport "may disrupt in-progress calls".

</details>

> **Think about it:** why does a SIP message deserve a mark at all, if a lost one is simply resent?

```quiz
question: "After the reload, pjsip show transport udp printed tos 160, but the SIP on the wire was still 0x0. Why?"
choices:
  - text: "The transport's socket was opened at start-up and a reload doesn't reopen it"
    correct: true
    why: "Asterisk's documentation says transport changes need a full restart. The show command prints what Asterisk read from pjsip.conf."
  - text: "r1 removed the mark"
    why: "The capture was on r1–r2, and r1 has no QoS policy yet. After the restart the same path carried 0xa0."
  - text: "cs5 is not a valid value for tos"
    why: "Asterisk accepts cs0 to cs7, af11 to af43 and ef; after the restart the same setting worked."
```

## Part 3 — What the phone marks by itself

### The idea

The PBX marks its half of the call. The other half starts at the phone.

pjsua has one switch for it: `--set-qos`. Its help text says "Enable QoS tagging for SIP and media".
It doesn't say which values. So you'll measure them.

```show
title: alice's packets, live
text: Press ▶ Live, then call 600 from alice. Only packets marked EF are drawn, from either side.
live:
  link: alice:eth1
  filter: DSCP EF
  label: EF
```

### See it

**Task 3.** Turn on `--set-qos` in alice's phone configuration, restart the phone, and find the
DSCP it gives its SIP. Write that DSCP as a decimal number (not the DS byte) into
`/root/answers/phone-sip-dscp` on alice:

```bash on:alice
echo --set-qos >> /etc/pyite/phone.cfg
phone restart
```

`/etc/pyite/phone.cfg` holds pjsua's options, one per line. `echo … >>` adds `--set-qos` as a new
last line. `phone restart` stops pjsua and starts it again with the file, so the new option is read.

**Predict:** will a phone pick the same classes as the PBX?

Capture on the `alice`–`r1` link with the **Voice** preset, call 600 for a few seconds, and read the
DS field of alice's REGISTER or INVITE and of her RTP.

```bash on:alice
echo <the DSCP of alice's SIP> > /root/answers/phone-sip-dscp
```

### What happened

In this lab's capture on `alice`–`r1`:

```text
IP (tos 0x60, ...)  10.0.1.11.5060 > 10.0.10.10.5060: SIP       alice's INVITE
IP (tos 0xa0, ...)  10.0.10.10.5060 > 10.0.1.11.5060: SIP      the PBX's answer
IP (tos 0xb8, ...)  10.0.1.11.4000 > 10.0.10.10.10048          alice's RTP
IP (tos 0xb8, ...)  10.0.1.11.4001 > 10.0.10.10.10049          alice's RTCP
```

pjsua marks its RTP **and** its RTCP EF (0xb8). It marks its SIP **CS3**: 0x60 is 96, and 96 ÷ 4 is
DSCP 24. The PBX sends SIP as CS5.

Both are common choices, so the two ends of one call now disagree about what signaling looks like.
A router that gives CS5 a guaranteed share would leave alice's SIP in the best-effort pile.

This is normal. Phones, PBXs and gateways each ship with their own defaults, and some phones mark
nothing until told to. That is one reason a network doesn't leave marking to the endpoints.

```show
title: "What happened: alice's marks with --set-qos"
text: "Step through the call to 600 as the capture on alice–r1 saw it: the DS byte of each packet, and the DSCP it carries."
tables:
  "capture on alice–r1":
    columns: [packet, tos, DSCP]
    rows: []
simulate:
  - caption: "alice's INVITE leaves with tos 0x60. The DSCP is the top six bits: 96 ÷ 4 is 24, CS3. r1 and r2 don't change marks yet."
    send: [{path: [alice, r1, r2, pbx], label: "INVITE · CS3", color: "#e8590c"}]
    tables: {"capture on alice–r1": {set: [[alice's INVITE, "0x60", "24 (CS3)"]]}}
  - caption: "The PBX answers with the mark you gave its SIP in Part 2: tos 0xa0, DSCP 40, CS5."
    send: [{path: [pbx, r2, r1, alice], label: "SIP · CS5", color: "#1c7ed6"}]
    tables: {"capture on alice–r1": {set: [[the PBX's answer, "0xa0", "40 (CS5)"]]}}
  - caption: "The call is up. alice's RTP from port 4000 and her RTCP from port 4001 both leave with tos 0xb8: EF."
    send: [{path: [alice, r1, r2, pbx], label: "RTP · EF", color: "#2b8a3e"}, {path: [alice, r1, r2, pbx], label: "RTCP · EF", color: "#2b8a3e", at: 0.8}]
    tables: {"capture on alice–r1": {set: [[alice's RTP, "0xb8", "46 (EF)"], [alice's RTCP, "0xb8", "46 (EF)"]]}}
  - caption: "Voice agrees at both ends. Signaling doesn't: one call, SIP marked CS3 one way and CS5 the other."
```

```quiz
question: "With --set-qos, alice marks SIP CS3 while the PBX marks it CS5. What does that mean for a router whose policy guarantees bandwidth to CS5?"
choices:
  - text: "alice's SIP gets no guarantee: the router reads her packets as a different class"
    correct: true
    why: "Routers act on the number in the packet. DSCP 24 isn't 40, so her REGISTERs and INVITEs land wherever that router puts CS3, often best effort."
  - text: "The router treats both alike because both are signaling"
    why: "A router doesn't look at what the packet is, only at its DSCP, unless it is told to classify by other fields."
  - text: "The PBX corrects alice's mark when it answers"
    why: "The PBX marks what it sends. The mark on alice's packets is set by alice, or by a router on the way."
```

## Part 4 — The trust boundary at r1

### The idea

Anyone can set a DSCP. `pc` can mark a file upload EF with one option to iperf3 or ping. From then
on, every router that trusts marks would serve that upload ahead of the calls.

So the branch router decides for itself, by where a packet comes from and what it is:

- From the **voice LAN** (eth1), it classifies by the traffic itself. UDP from alice's RTP ports
  (pjsua uses 4000 and up) becomes EF. UDP from port 5060 becomes CS5. Whatever the phone wrote
  is overwritten.
- Everything else from the branch, the data LAN (eth3) included, is set back to CS0.

nftables, the Linux packet filter, can do this in its `prerouting` hook: the point where a packet
has just arrived, before r1 decides where to send it. `ip dscp set ef` rewrites the six DSCP bits
and fixes the IP header checksum.

```show
title: r1 rewrites marks at the edge
text: Step through three packets entering r1 from the branch, and the mark each one leaves with.
simplifies: One packet stands for each flow; r1 sees every packet of it the same way.
start:
  ports:
    r1:eth1: {text: "classify", tone: info}
    r1:eth3: {text: "untrusted", tone: warn}
simulate:
  - caption: alice's INVITE arrives marked CS3. It comes from the voice LAN and UDP port 5060, so r1 sets CS5, the network's class for signaling.
    send:
      - {from: alice, to: r1, label: "SIP · CS3", color: "#1c7ed6", pdu: {proto: SIP over UDP, source port: 5060, DS byte: "0x60"}}
      - {from: r1, to: r2, label: "SIP · CS5", color: "#1c7ed6", at: 0.8, pdu: {proto: SIP over UDP, source port: 5060, DS byte: "0xa0"}, new: [DS byte]}
  - caption: alice's RTP comes from port 4000 on the voice LAN, so r1 sets EF on it.
    send:
      - {from: alice, to: r1, label: "RTP · EF", color: "#e8590c"}
      - {from: r1, to: r2, label: "RTP · EF", color: "#e8590c", at: 0.8}
  - caption: pc marks a ping EF. It comes from the data LAN, so r1 sets it back to CS0. The ping still gets through; it just gets no special treatment. From r1 on, every mark is the one this network chose.
    send:
      - {from: pc, to: r1, label: "ping · EF", color: "#c92a2a", pdu: {proto: ICMP echo request, source address: 10.0.3.10, DS byte: "0xb8"}}
      - {from: r1, to: r2, label: "ping · CS0", color: "#c92a2a", at: 0.8, pdu: {proto: ICMP echo request, source address: 10.0.3.10, DS byte: "0x00"}, new: [DS byte]}
```

### See it

First see what an untrusted host can do today. srv's echo replies copy the DS byte of the request
(measured in this lab). So `pc` can see what arrived at srv by reading the replies:

```bash on:pc
(sleep 1; ping -c 3 -i 0.3 -Q 0xb8 10.0.20.10 >/dev/null) & timeout 5 tcpdump -c 1 -nv -i eth1 'icmp[icmptype]=icmp-echoreply'
```

The line runs two things at once:

| Piece | Meaning |
|---|---|
| `( … ) &` | run the bracketed part in the background, so tcpdump can start listening first |
| `sleep 1;` | wait a second for tcpdump to be ready |
| `ping -c 3 -i 0.3 -Q 0xb8 10.0.20.10` | send 3 echo requests (`-c`), 0.3 s apart (`-i`), with the DS byte set to 0xb8, EF (`-Q`) |
| `timeout 5 tcpdump …` | capture, but give up after 5 seconds |
| `-c 1 -nv -i eth1` | stop after one packet, print numbers not names (`-n`), verbosely so the `tos` shows (`-v`), on eth1 |
| `'icmp[icmptype]=icmp-echoreply'` | only ICMP (Internet Control Message Protocol) echo replies |

The reply comes back `tos 0xb8`: pc's EF reached head office intact.

**Task 4.** Build r1's trust boundary:

```bash on:r1
nft -f - <<'NFT'
table ip qos
delete table ip qos
table ip qos {
	chain prerouting {
		type filter hook prerouting priority mangle; policy accept;
		iifname { "eth1", "eth3" } jump from_branch
	}
	chain from_branch {
		iifname "eth1" udp sport 4000-4099 counter ip dscp set ef return
		iifname "eth1" udp sport 5060 counter ip dscp set cs5 return
		ip dscp != cs0 counter ip dscp set cs0
	}
}
NFT
nft list table ip qos
```

```vendors
ios-xe:
  cmd: |
    ip access-list extended RTP-FROM-PHONES
     permit udp 10.0.1.0 0.0.0.255 range 4000 4099 any
    class-map match-all VOICE-RTP
     match access-group name RTP-FROM-PHONES
    policy-map BRANCH-IN
     class VOICE-RTP
      set dscp ef
     class class-default
      set dscp default
    interface Gi0/1
     service-policy input BRANCH-IN
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos_mqc/configuration/xe-16/qos-mqc-xe-16-book/qos-mrkg.html
```

Read it from the top:

| Piece | Meaning |
|---|---|
| `nft -f - <<'NFT' … NFT` | load the rules typed between the two `NFT` markers |
| `table ip qos` then `delete table ip qos` | create the table if it's missing, then delete it, so running the block again starts clean |
| `table ip qos { … }` | a table named `qos` for IPv4 (`ip`) |
| `type filter hook prerouting priority mangle; policy accept;` | run this chain on every packet as it arrives, before routing, at the priority meant for changing packets (`mangle`); packets that match no rule pass (`accept`) |
| `iifname { "eth1", "eth3" } jump from_branch` | packets that came in on eth1 or eth3 (from the branch) go through `from_branch` |
| `iifname "eth1" udp sport 4000-4099` | from the voice LAN, UDP with source port 4000 to 4099: alice's RTP and RTCP |
| `iifname "eth1" udp sport 5060` | from the voice LAN, UDP from port 5060: SIP |
| `counter` | count the packets and bytes this rule matches |
| `ip dscp set ef` / `set cs5` | overwrite the DSCP with EF or CS5 |
| `return` | stop here, so later rules don't touch the packet |
| `ip dscp != cs0 counter ip dscp set cs0` | anything else from the branch with a mark: set it back to CS0 |

**Predict:** suppose alice turned `--set-qos` off again. What would her RTP carry on `r1`–`r2`?

Run the ping from pc again, and call 600 from alice with a capture on `r1`–`r2`.

### What happened

pc's reply now comes back `tos 0x0`: r1 rewrote the request before it left. On `r1`–`r2`, alice's
SIP crosses as `tos 0xa0` (CS5) instead of the 0x60 she sent, and her RTP as `0xb8`.

The counters show each rule at work. From this lab, after one call and pc's pings:

```text
iifname "eth1" udp sport 4000-4099 counter packets 406 bytes 80604 ip dscp set ef return
iifname "eth1" udp sport 5060 counter packets 7 bytes 3563 ip dscp set cs5 return
ip dscp != cs0 counter packets 3 bytes 252 ip dscp set cs0
```

- **Line 1:** 406 packets of alice's RTP and RTCP, set to EF.
- **Line 2:** 7 SIP messages from alice, set to CS5.
- **Line 3:** 3 packets: pc's three EF pings, set back to CS0.

```show
title: r1's counters, rule by rule
text: Step through r1's from_branch chain after one call from alice and pc's three pings. Each rule counts what it rewrote.
simplifies: "Only the three rules of from_branch are kept from nft's listing; the table and chain lines around them are cut. The counts are from one run of this lab."
scene:
  type: terminal
  host: r1
  prompt: "#"
  from: "this lab's run after Task 4, nftables on r1 (FRR image)"
simulate:
  - caption: "Voice from the phone LAN, by its port (UDP 4000–4099): 406 packets of alice's RTP and RTCP, each set to EF, the voice class."
    run:
      cmd: nft list table ip qos
      out: |
        iifname "eth1" udp sport 4000-4099 counter packets 406 bytes 80604 ip dscp set ef return
      hl: {"packets 406": ok, "ip dscp set ef": ok}
  - caption: "Call signaling from the phone LAN (UDP port 5060): 7 SIP messages from alice, set to CS5, the class this network gives signaling, instead of the CS3 she sent."
    run:
      out: |
        iifname "eth1" udp sport 5060 counter packets 7 bytes 3563 ip dscp set cs5 return
      hl: {"packets 7": ok, "ip dscp set cs5": ok}
  - caption: "Anything else from the branch that came with a mark: 3 packets, pc's three EF pings, set back to CS0, no special treatment. From r1 on, a mark means what this network decided."
    run:
      out: |
        ip dscp != cs0 counter packets 3 bytes 252 ip dscp set cs0
      hl: {"packets 3": warn, "ip dscp set cs0": warn}
```

The policy no longer depends on what each phone ships with. The EF rule matches alice's port, not
her mark, so it would mark her RTP EF with `--set-qos` off too. That is the point of a trust
boundary: from r1 onwards, a DSCP means what *this network* decided, so the routers behind it can
simply trust it.

Classifying by port is only as good as the port. A program on the voice LAN that sends from UDP port
4000 gets EF too. The next lab's policer limits what that can cost.

```quiz
question: "After Task 4, pc sends an upload marked EF. What do the routers after r1 see?"
choices:
  - text: "CS0: r1 rewrote the mark as the packet entered from the data LAN"
    correct: true
    why: "The last rule of from_branch sets any non-zero DSCP from the branch back to CS0, and pc's port isn't one of alice's voice ports."
  - text: "EF, because r1 only adds marks and never removes them"
    why: "ip dscp set overwrites the six bits; that is what remarking means."
  - text: "Nothing: r1 drops packets with a forged mark"
    why: "The rule changes the mark and lets the packet through. Dropping would need a drop verdict."
```

```quiz
question: "alice's phone sends RTP marked EF, and r1 sets EF on it again. Why classify by port instead of trusting the phone's mark?"
choices:
  - text: "So the class depends on the network's policy, not on each phone's settings or on whoever is plugged into the port"
    correct: true
    why: "A phone with marking off, or a laptop on the phone's port marking EF, would otherwise decide how the WAN treats its packets."
  - text: "Because pjsua's EF is a different EF from Asterisk's"
    why: "EF is DSCP 46 whoever sets it; the bits are the same."
  - text: "Because nftables can't read a DSCP"
    why: "It can: the last rule matches ip dscp != cs0."
```

## Security lens

- **Stealing priority.** Any host can mark its traffic EF (`ping -Q 0xb8`, `iperf3 --dscp EF`).
  Behind a router that trusts marks, that traffic is served ahead of every call. Notice it with r1's
  counters (`nft list chain ip qos from_branch`): a growing third line is somebody marking from the
  branch.
- **Stop it at the edge.** Remark untrusted ports to CS0 at the first router (Task 4), and trust
  marks only inside the network you control (RFC 2475 §2.3.4.2).
- **The voice LAN is not a proof of identity.** A laptop plugged into a phone's port gets EF for UDP
  from port 4000 and up. Keep phones on their own VLAN (virtual LAN) with 802.1X or port security,
  and police the EF class (next lab) so a fake phone can only take a phone's share.
- **Marks leak information.** A DSCP tells anyone on the path which packets are voice. Encryption
  (SRTP, the Secure Real-time Transport Protocol) hides the sound but not the DS field, which stays
  outside the encrypted payload.

## Summary

- The DSCP is a six-bit class number in every IP header. It is a label, not a request a router must honor.
- This network marks voice EF (46) and call signaling CS5 (40). What matters is that one network agrees on one value.
- You made the PBX mark its voice EF. That marked only the PBX's own RTP, not its RTCP reports and not alice's packets.
- The mark for SIP belongs to the transport, and it reached the wire only after Asterisk was restarted. A show command says what was read, not what is sent.
- alice's phone marks by itself, and its SIP carried CS3 rather than CS5, so the two ends of one call disagreed.
- At the trust boundary, r1 rewrites every mark from the branch by its own policy: voice to EF, SIP to CS5, everything else to CS0.
- Behind that boundary, routers can trust the marks. Classifying by port is only as good as the port.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| DS field | The second byte of the IPv4 header, which holds the DSCP and ECN | The DS field: a label in every packet |
| DSCP | Differentiated Services Code Point: a class number from 0 to 63 | The DS field: a label in every packet |
| ECN | Explicit Congestion Notification, the bottom two bits of the DS field | The DS field: a label in every packet |
| EF | Expedited Forwarding, DSCP 46, the class for voice | The DS field: a label in every packet |
| Class Selector | A DSCP whose last three bits are 0, such as CS3 (24) and CS5 (40) | The DS field: a label in every packet |
| QoS | Quality of Service: treating packets differently by class | The DS field: a label in every packet |
| Trust | To keep a packet's mark and act on it | Who marks, and who is believed |
| Remark | To overwrite a mark with what the network's policy says | Who marks, and who is believed |
| Trust boundary | The edge where a network stops believing marks and sets its own | Who marks, and who is believed; Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-qos-marking
```

## Further consideration

1. r1 classifies alice's RTP by source port. What would you match on instead if the phones used
   random RTP ports, and what would that cost the router?
2. The ISP (Internet Service Provider) behind r2 may remark everything to CS0 on its own network. What
   would still be worth marking, and where?

## Reference

- [RFC 2474 §3](https://www.rfc-editor.org/rfc/rfc2474.html#section-3): the DS field and the DSCP (Concepts); December 1998: §4.2.1 IP Precedence history (Introduction), §4.2.2 the Class Selector codepoints for backward compatibility, §7.1 theft and denial of service, conditioning at the boundary (Concepts)
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246.html): Expedited Forwarding (Part 1)
- [RFC 4594 §4.1, §4.2](https://www.rfc-editor.org/rfc/rfc4594.html#section-4.2): telephony as EF, signaling as CS5 (Parts 1, 2); August 2006 (Introduction)
- [RFC 2475 §2.3.4.2](https://www.rfc-editor.org/rfc/rfc2475.html#section-2.3.4.2): conditioning at the boundary of a DS domain (Part 4)
- [Asterisk: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): endpoint `tos_audio`, transport `tos`, transport changes need a restart, `allow_reload` (Parts 1, 2)
- [Asterisk: IP Quality of Service](https://docs.asterisk.org/Configuration/Channel-Drivers/IP-Quality-of-Service/): accepted values, which PJSIP object owns each option, the sample cs3 for signaling (Parts 1, 2)
- `asterisk -h` (in the lab): `-r` connects to the running Asterisk, `-x` runs one command (Parts 1, 2)
- `pjsua --help` (pjproject 2.14.1, in the lab): `--set-qos`; the values it sets were measured in this lab (Part 3)
- [GNU sed manual](https://www.gnu.org/software/sed/manual/sed.html): `-i` and the `s` command (Parts 1, 2)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-c`, `-i`, `-Q` (Part 4)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): `-c`, `-n`, `-v`, `-i` (Part 4)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `ip dscp set`, the `prerouting` hook and the `mangle` priority (Part 4)
