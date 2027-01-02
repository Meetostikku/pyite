# Telephony troubleshooting: a branch behind NAT

## Introduction

**What this lab is.** A branch office is where a phone system meets the real world: a small router,
a vendor who set up the phone, and a head office that runs the PBX (Private Branch Exchange), the
office's phone system. When a call goes wrong there, the ticket describes a symptom, not a cause.
This lab is practice at turning one into the other, with tickets, a change log and the capture
tools of the earlier labs, and no one telling you what is wrong.

**Where it came from.** The method is the one `voip-reading-troubleshooting-voip` teaches, and
`voip-troubleshooting` first put into practice: start from the symptom, check the layers from the
ground up, and let the capture and the call's ladder diagram decide. The module's first reading,
`voip-reading-voice-over-ip-basics`, tells the longer story of voice in packets.

**Where this lab fits.** It is the second and last troubleshooting lab of the Internet Protocol (IP) telephony module,
and its last lab, after `voip-troubleshooting`. It draws on the lessons listed under Before you start.

## Before you start

- `voip-call-flow-ringing-and-cancel`: reading a call's ladder of messages, on both sides of the phone system.
- `voip-reading-nat-traversal`: why address translation on a router breaks voice calls, and how phone systems work around it.
- `voip-reading-sdp-and-rtp`: how the two ends of a call agree on the voice stream, and the ways keypad digits travel.
- `voip-rtp-quality-jitter-and-loss`: reading the packet counts a phone prints after a call.
- `voip-media-dtmf`: sending keypad digits during a call.

## Scenario

The company has opened a small branch office. It has one desk phone: alice's, number 1001. The phone
sits on the branch LAN (local area network), behind the branch router, `nat1`.

`nat1` uses NAT (network address translation). Every device on the branch LAN shares the router's
single internet address: its one public IP (Internet Protocol) address. A packet leaving the branch gets that address as its source, and the
router remembers where to send the replies.

Head office has the PBX (private branch exchange): the phone system that registers the phones and
connects their calls. Here it is Asterisk 20. bob's phone, 1002, is at head office too, and `r1`
joins head office to the internet. The phone vendor set up alice's phone and manages it; head
office runs the PBX.

Phones and the PBX use SIP (Session Initiation Protocol) to set up and end calls. Three tickets are
waiting, and the PBX's change log says only:

- "SIP transport brought in line with the head office template (Tuesday)"
- "Extension 1001 created for the branch, with NAT settings (Wednesday)"
- "Help-desk menu on 500 opened to the branch (Thursday)"

1. **Ticket 1, alice:** "When I call bob, the call connects and bob hears me perfectly, but I hear
   nothing at all."
2. **Ticket 2, alice:** "Every call I make cuts off on its own after about half a minute."
3. **Ticket 3, the help desk:** "Branch staff can't get past the menu on 500. It asks for their staff
   number and never takes it. Head office staff are fine."

The tickets are independent: work them in any order.

| Node | Role | Address |
|---|---|---|
| `alice` | branch desk phone, 1001 (pjsua), managed by the vendor | `192.168.1.11/24`, gateway `192.168.1.1` |
| `nat1` | branch router (FRR) with NAT for the branch LAN | eth1 `192.168.1.1/24`, eth2 `203.0.113.2/24` |
| `r1` | head office router (FRR) | eth1 `203.0.113.1/24`, eth2 `10.0.10.1/24` → pbx, eth3 `10.0.2.1/24` → bob |
| `pbx` | head office's Asterisk 20 | `10.0.10.10/24`, gateway `10.0.10.1` |
| `bob` | head office desk phone, 1002 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |

### What's real here

The PBX, the routers, the NAT and every packet you capture are real. Asterisk really registers the
phones, connects the calls and runs the menu, and its log says what it did. Some things stand in for
the real world:

- **The phones are software.** `alice` and `bob` run `pjsua`, a command-line phone from the
  open-source pjproject, driven by the `phone` command. A real branch would have a vendor's desk
  phone; pjsua plays its part, settings file and all.
- **Nobody listens.** The phones have no microphone or speaker (`--null-audio` in their settings).
  Each plays a tone file into the call instead. So in this lab, "alice hears bob" means one thing:
  voice packets from bob's side reach alice's phone. You check it by counting packets, not by ear.
- **The internet is one link.** `nat1` and `r1` are Linux containers running FRRouting (FRR) for
  their addresses and routes. The link between them, `203.0.113.0/24`, stands in for the internet
  (Implementation notes says why that range). The NAT on `nat1` is the Linux firewall rewriting
  the source address of whatever the branch LAN sends out of eth2. Like the router in the first
  card below, it changes packet headers only, never the text inside a SIP message.

The animated cards are drawings of the method, not captures; each says what it leaves out.

The design you must keep:

| Policy | Why, or where you met it |
|---|---|
| alice's phone keeps the vendor's settings (`/etc/pyite/phone.cfg`); fix head office's side | the vendor manages the branch phones, and many desk phones can't be told to work around NAT |
| Every phone authenticates to the PBX with its own password | `voip-sip-registration-and-first-call` |
| The phones send keypad digits as RFC 4733 (Request for Comments 4733) telephone events | `voip-reading-sdp-and-rtp` |

## Concepts for this lab

This lab teaches no new protocol. It uses the lessons in Before you start, and adds a way to work.
Below is the short version of what the tickets touch; the readings have the rest.

### A call is two conversations

Every call has two parts that travel separately:

- **The signaling** sets the call up and ends it. It is SIP: an INVITE asks for a call, a
  `200 OK` answers it, an ACK (acknowledgment) confirms the answer, and a BYE ends the call.
- **The media** is the voice itself. It travels in RTP (Real-time Transport Protocol) packets,
  in both directions, on ports of its own.

How does each side know where to send its voice? Inside its SIP message, each side describes the
stream it wants to receive, in an SDP (Session Description Protocol) body. The `c=` line gives the
address and the `m=` line the port (`voip-reading-sdp-and-rtp`).

To read the signaling, draw it as a **ladder**: one upright line per party, and an arrow across
for each message, in time order. A capture with the **SIP** preset lists the messages you need.

### Three questions for every phone ticket

1. **Did the signaling finish the way it should?** Read the call's ladder. Every INVITE needs one
   final response: a `2xx` to `6xx` answer, not a progress note such as `100 Trying` or
   `180 Ringing` (RFC 3261). Every final response to an INVITE needs an ACK, and a dialog ends only
   with a BYE. A response that keeps coming back means its answer isn't arriving.
2. **Does the media flow both ways?** RTP packets go to the address and port each side named in its
   SDP, or, if the PBX is told to, back to wherever the other side's packets came from. Count them,
   per direction, per link.
3. **What did each side say, and what did the other side receive?** A phone writes its own address
   into SIP headers and SDP. Behind NAT that address is private, and what arrives at the PBX comes
   from the router's address instead. Compare a message as it leaves the phone with the same
   message as it reaches the PBX.

Two SIP headers carry a sender's own address, and the card below shows both. **Via** says where
the sender wants responses to this request. **Contact** says where it wants new requests in this
call to go (RFC 3261 §8.1.1.7, §8.1.1.8).

```show
title: A branch call, seen from both ends of the NAT
text: Simulated. One INVITE from alice to the PBX, before and after nat1 rewrites its packet headers.
simplifies: Only the fields this lab is about; the NAT mapping's ports are drawn as alice's own.
tables:
  "nat1: mappings":
    columns: [inside, outside]
    rows: []
simulate:
  - caption: alice's phone builds an INVITE. It writes its own address everywhere it is asked for one, in the Via and Contact headers and in the SDP's c= line.
    send:
      - path: [alice, nat1]
        label: INVITE
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, IP source: "192.168.1.11", Via: "192.168.1.11:5060", Contact: "1001@192.168.1.11", "SDP c=": "192.168.1.11"}
        tag: [IP source, Contact, "SDP c="]
  - caption: nat1 changes only the IP and UDP (User Datagram Protocol) headers, and remembers the mapping. The text inside the SIP message still names the private address.
    send:
      - path: [nat1, r1, pbx]
        label: INVITE
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, IP source: "203.0.113.2", Via: "192.168.1.11:5060", Contact: "1001@192.168.1.11", "SDP c=": "192.168.1.11"}
        new: [IP source]
    tables: {"nat1: mappings": {set: [["192.168.1.11:5060", "203.0.113.2:5060"]]}}
  - caption: Everything the PBX sends back must go to 203.0.113.2, the only address that reaches the branch. 192.168.1.11 means nothing on the internet; r1 has no route to it.
    send:
      - {path: [pbx, r1, nat1, alice], label: replies to 203.0.113.2, color: "#2b8a3e"}
```

### Timers that end a call

**The idea.** UDP (User Datagram Protocol) never tells a sender whether its packet arrived. So SIP
over UDP keeps resending a message until the answer it waits for comes back, and gives up after a
fixed time.

The answer to an INVITE works this way (RFC 3261 §13.3.1.4). The side that answers sends a
`200 OK` and waits for the ACK. Until the ACK arrives, it resends the `200 OK`: first after T1,
then with the gap doubling each time, up to a 4-second cap. T1 is SIP's estimate of the round-trip
time, 500 ms by default (§17.1.1.1). So the gaps are 0.5, 1, 2 and then 4 seconds, again and again.

If no ACK has come after 64 × T1 = 32 seconds, it gives up, and the call is ended with a BYE.

The ACK for a `200 OK` is a new request, so it goes where new requests go: to the address in the
`200 OK`'s **Contact** header (RFC 3261 §12.1.2, §13.2.2.4). That is not necessarily where the
INVITE went.

**Why the ACK to a 200 OK works differently.** For a failure response, the ACK is part of the
INVITE's transaction. For a 2xx it is not. RFC 3261 explains the split:
every 200 OK to an INVITE must reach the caller, so the answering side alone resends its 200 OK,
and the caller alone acknowledges it with an ACK, which "is effectively considered its own
transaction" ([RFC 3261 §17](https://www.rfc-editor.org/rfc/rfc3261.html#section-17)).

A call that always ends at the same time after it starts usually means a timer. A timer usually
means a message that never arrived.

### How two ends agree on digits

**The idea.** When you press a key during a call, the PBX has to learn which key it was. DTMF
(dual-tone multi-frequency) is the name for the keypad's tones. Over IP there are three ways to
carry them, and both ends must use the same one:

- as tones inside the audio itself;
- as SIP INFO requests, separate messages in the signaling;
- as RFC 4733 **telephone events**: special RTP packets in the voice stream, each naming a key.

A phone may only send telephone events if the other side offered or accepted them in SDP, with a
line like this one:

`a=rtpmap:<payload type> telephone-event/8000`

- `<payload type>` is a number the two sides agree on. It marks these RTP packets as digits, not
  voice.
- `telephone-event` names the format, from RFC 4733.
- `8000` is the clock rate: the packet timestamps count 8000 a second, as they do for the voice
  (`voip-rtp-quality-jitter-and-loss`).

A PBX that carries digits another way (SIP INFO requests, or tones inside the audio) leaves that
line out. A phone that only knows RFC 4733 then has no way to send the digits. Asterisk picks the
method per endpoint with `dtmf_mode` (Asterisk res_pjsip documentation).

### Your tools in this lab

On `alice` and `bob`, the `phone` command drives the phone:

| Command | What it does |
|---|---|
| `phone call <number>` | calls a number at the PBX, for example `phone call 1002` |
| `phone hangup` | hangs up every call |
| `phone status` | shows the phone's registration and the calls in progress |
| `phone quality <seconds> <number>` | makes a call for that many seconds, then prints its RTP counts |
| `phone cli "call d_2833 1234"` | keys digits during a call |

In `phone cli "call d_2833 1234"`, `phone cli` passes a command to pjsua itself. `call d_2833`
sends digits on the current call as RFC 4733 events; the name comes from RFC 2833, which RFC 4733
replaced. `1234` is the digits, sent one after another.

`phone quality` prints an `RX` block (what this phone received) and a `TX` block (what it sent).
Each has a `total` line, such as `total 849pkt`, counting the RTP packets. `voip-rtp-quality-jitter-and-loss`
reads the rest, field by field.

On `pbx`, `asterisk -rx "<command>"` runs one command in the running Asterisk: `-r` connects to the
Asterisk already running, and `-x` runs the command, prints its output and exits. The commands this
lab uses:

| Command | What it shows or does |
|---|---|
| `pjsip show contacts` | each registered phone, and the address the PBX reaches it at |
| `pjsip show endpoint 1001` | every setting of extension 1001 (an "endpoint" in Asterisk) |
| `pjsip show transport udp` | the settings of the PBX's SIP listener on UDP |
| `core show channels` | the calls in progress, one channel per call leg |

`asterisk -rx "pjsip set logger on"` writes every SIP message to `/var/log/asterisk/messages`.

After a change to the PBX: `asterisk -rx "core reload"`. A change to a transport needs
`asterisk -rx "core restart now"` instead; the phones' registrations are kept.

On any node, `tcpdump -nn -i eth1 udp` shows what crosses a link:

- `-nn` prints addresses and port numbers as numbers, not names.
- `-i eth1` listens on interface eth1.
- `udp` keeps only UDP packets. SIP and RTP both travel on UDP here.

**Capture** with the **SIP** or **Voice** preset decodes the same traffic for you.

## Part 1 — Ticket 1: alice hears nothing

### Method

One-way audio is a media fault: the call was set up, so the signaling worked. Prove which direction
is lost and where it stops. Then find out why that direction's packets go where they go.

```show
title: Following one direction of the voice
text: Simulated. A method for one-way audio, on the lab's own path, one link at a time.
simulate:
  - caption: Count the RTP alice sends, link by link towards the PBX. bob hears her, so you expect it to arrive.
    send:
      - {path: [alice, nat1, r1, pbx], label: "RTP alice → pbx: count it", color: "#1c7ed6"}
  - caption: Now the other direction, starting at the PBX. Is it sent at all? To which address and port? Does that address lead back to alice?
    send:
      - {path: [pbx, r1], label: "RTP pbx → ?: where to?", color: "#e67700"}
  - caption: Compare that destination with two things - what alice's SDP asked for, and where alice's own RTP arrived from.
```

1. **Reproduce it.** Start with the Tests panel's **alice: call bob, then count the RTP**. It runs
   `phone quality 6 1002`: a six-second call to bob, then alice's `RX` and `TX` counts. Compare
   the two.
2. **Follow each direction.** During a call, capture on each link in turn: alice–nat1, nat1–r1,
   r1–pbx.
3. **Ask the PBX.** While the call is up, `asterisk -rx "pjsip show channelstats"` lists each call
   leg in progress with its RTP counters, one line per leg. `asterisk -rx "core show channel <name>"`
   shows one channel in detail; take the name from `core show channels`.

**Predict:** bob hears alice. On which links do you expect to find alice's RTP? For the other
direction, what would you need to know to say where it stops?

**Task 1.** Make alice hear bob, without changing alice's phone.

### How you know it's fixed

Run **alice: call bob, then count the RTP** again, and look at alice's `RX` total. The check
**Ticket 1: alice hears the person she calls** makes a call and counts the voice packets that reach
alice from the PBX in 2 seconds. It passes at 40 or more. That leaves room: at one packet every
20 ms, a voice stream is 50 packets a second, so 100 in 2 seconds
(`voip-rtp-quality-jitter-and-loss` shows `ptime=20`).

Before you move on, say in one sentence where the PBX sent alice's half of the call before your
change, and why that address didn't reach her. That sentence is what the ticket's reply needs.

## Part 2 — Ticket 2: calls cut off after half a minute

### Method

"About half a minute, every time" is a clue: measure it exactly. Capture a whole call on alice's
link and on the PBX's, from the INVITE to the end. Then read the ladder message by message.

```show
title: Reading a call that ends on its own
text: Simulated. What to look for in a ladder when a call ends at a fixed time.
simulate:
  - caption: The call is set up as usual - INVITE, 100 Trying, 200 OK. Note the time of the 200 OK.
    send:
      - {path: [alice, nat1, r1, pbx], label: INVITE, color: "#1c7ed6"}
      - {path: [pbx, r1, nat1, alice], label: 200 OK, color: "#2b8a3e", at: 0.9}
  - caption: Does the same 200 OK appear again? At what intervals? Which message should stop it, and does it reach the PBX's link?
    send:
      - {path: [pbx, r1, nat1, alice], label: "200 OK again?", color: "#e67700"}
  - caption: Who sends the BYE at the end, and how long after the INVITE? Compare it with the timers in Concepts.
```

**Predict:** in a healthy call, how many times should the PBX's `200 OK` appear on alice's link?

When you know which message is missing, find where it went. The phone's log, `/var/log/phone.log`
on alice, records every message the phone sends. Search it with `grep "TX .*ACK"`: each line
starting `TX` is a message sent, and it says where the phone sent it. The headers of the response
it answered say why.

**Task 2.** Make alice's calls stay up, without changing alice's phone.

### How you know it's fixed

A call from alice now lasts until someone hangs up. The check **Ticket 2: a call alice makes is
confirmed at once** captures SIP on alice's link while she calls bob. It counts the `200 OK`s
that reach her from the PBX in 4 seconds, and passes when there is exactly one: the PBX sent it
once, got its answer, and stopped.

Before you move on, say where the missing message went before your change, and why it went there.

## Part 3 — Ticket 3: the menu never takes the staff number

### Method

Digits are media too, but which method carries them is agreed in the signaling. Reproduce the
ticket and read exactly what each side says. Then compare the branch with head office, where the
menu works.

```show
title: Where keypad digits can go wrong
text: Simulated. Three places to look when digits don't arrive.
simulate:
  - caption: The offer and the answer. Does the PBX's SDP answer to alice include a telephone-event payload type? Does its answer to bob?
    send:
      - {path: [pbx, r1, nat1, alice], label: "200 OK + SDP: telephone-event?", color: "#2b8a3e"}
  - caption: The phone. What does it print when you key the digits? A refusal there means the digits never left.
  - caption: The PBX. What does the menu log for the call? Compare alice's extension's settings with bob's (pjsip show endpoint).
    send:
      - {path: [alice, nat1, r1, pbx], label: "digits?", color: "#1c7ed6"}
```

Call 500 from alice, key `phone cli "call d_2833 1234"`, and read `/var/log/asterisk/messages` on the
PBX. Then do the same from bob. The Tests panel's **alice calls the help desk and keys 1234** does
alice's half for you.

**Predict:** bob's calls to the menu work and alice's don't. Before you look, list the places
where the two calls could differ.

**Task 3.** Make the menu take alice's staff number, keeping RFC 4733 as the phones' way to send digits.

### How you know it's fixed

The menu reads four digits, logs them and hangs up. So when it works, alice's call to 500 ends on
its own soon after she keys the digits. The PBX's log then has a line like this for her call:
`help desk: DIGITS=1234 READSTATUS=OK from 1001`.

- `DIGITS=1234` is what the menu heard.
- `READSTATUS=OK` means the menu's read finished normally, rather than with an error, a hang-up or
  a timeout (Asterisk `Read` documentation).
- `from 1001` is the caller: alice.

Two checks look for exactly this: **Ticket 3: alice keys her staff number, and the menu ends the
call**, and **Ticket 3: the PBX's log shows the menu took 1234 from alice**.

Before you move on, say what differed between alice's calls and bob's, and where you saw it.

## Implementation notes

- The phones are pjsua (pjproject 2.14). alice's phone is set never to rewrite its own Contact from
  what the PBX tells it (`--auto-update-nat 0`), like many desk phones. That's the vendor's setting
  you keep.
- Every public-looking address in this lab, such as the internet range between the offices,
  203.0.113.0/24, comes from the documentation ranges of RFC 5737 (192.0.2.0/24, 198.51.100.0/24 and
  203.0.113.0/24). They are never routed on the real internet.

## Summary

- A call is two conversations. SIP sets it up and ends it, and the voice travels separately in RTP.
- Three questions fit every phone ticket. Did the signaling finish? Does the media flow both ways?
  What did each side say, and what did the other side receive?
- A ladder drawn from a capture answers the first question. Packet counts, per direction and per
  link, answer the second.
- To answer the third, compare the same message as it leaves one end and as it reaches the other.
- You worked three independent tickets with this method, without changing the vendor's phone, and
  said for each one what had gone wrong before you closed it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Signaling | the SIP messages that set up and end a call | A call is two conversations |
| Media | the voice itself, carried in RTP packets in both directions | A call is two conversations |
| SDP | the text body in which each side describes the stream it wants to receive | A call is two conversations |
| Ladder | a drawing of a call's messages, in time order, with one line per party | A call is two conversations |
| Final response | an answer from 2xx to 6xx that settles a request | Three questions for every phone ticket |
| Via | the header that says where the sender wants responses | Three questions for every phone ticket |
| Contact | the header that says where the sender wants new requests in the call | Three questions for every phone ticket |
| Endpoint | an extension or trunk, with its settings, in Asterisk | Your tools in this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-troubleshooting-2
```

## Further consideration

1. A phone behind NAT can learn its public address itself: from the `received` and `rport` the PBX
   writes into its Via, or with STUN (Session Traversal Utilities for NAT). What would each way change
   in how a PBX must be set up for branch phones, and what would the PBX still have to do?
2. Head office later gets a real public address and a firewall in front of the PBX. Which PBX settings
   from this lab would you need again, and with which values?
3. The help desk could accept digits in more than one way. What would each extra way cost, and how
   would you make sure every phone and every extension agree on one?

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html): why the ACK for a 2xx is its own transaction (§17), final and provisional responses, the Via and Contact headers (§8.1.1.7, §8.1.1.8), the remote target and the Contact (§12.1.2), the ACK for a 2xx (§13.2.2.4), 2xx retransmission until the ACK and the 64 × T1 limit (§13.3.1.4), timer values (§17.1.1.1)
- [RFC 3581](https://www.rfc-editor.org/rfc/rfc3581.html): `rport` and `received`
- [RFC 4733](https://www.rfc-editor.org/rfc/rfc4733.html): RTP payload for DTMF digits, telephone events in SDP; replaces RFC 2833
- [RFC 4787](https://www.rfc-editor.org/rfc/rfc4787.html): how NATs map UDP
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): documentation address ranges
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): every endpoint, AOR and transport option, with its default
- [Asterisk documentation: the Read application](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/Read/): what the menu runs, and the values of `READSTATUS`
- [asterisk(8) manual page](https://manpages.debian.org/bookworm/asterisk/asterisk.8.en.html): the `-r` and `-x` options
- [tcpdump(1) manual page](https://www.tcpdump.org/manpages/tcpdump.1.html): `-n`, `-i` and filter expressions
- [pjsua source](https://github.com/pjsip/pjproject/tree/master/pjsip-apps/src/pjsua): the phone application and its options
