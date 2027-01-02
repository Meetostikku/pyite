# Telephony troubleshooting

## Introduction

**What this lab is.** A working phone system breaks in ways no one announces. A user reports a
symptom, in a user's words, and someone has to turn it into a cause: which part of a call failed,
on which device, and why. This lab is practice at that job. You get tickets, a change log and the
same tools as the earlier labs, and no one tells you what is wrong.

**Where it came from.** The method comes from `voip-reading-troubleshooting-voip`: start from the
symptom, check the layers from the ground up, and let a packet capture and the call's ladder
diagram settle the question. The module's first reading, `voip-reading-voice-over-ip-basics`, tells
the longer story of voice in packets; every part you check here was built in an earlier lab.

**Where this lab fits.** It is the first of the Internet Protocol (IP) telephony module's two troubleshooting labs,
after `voip-voice-vlan` and before `voip-troubleshooting-2`. Its phone system is the two-office one
built in `voip-sip-trunk-between-pbxs`.

## Before you start

- `voip-sip-registration-and-first-call`: registration, digest authentication and the call ladder.
- `voip-rtp-quality-jitter-and-loss`: `phone quality` and the voice packet counts.
- `voip-sip-trunk-between-pbxs`: the trunk, its endpoints and the dial plans.

## Scenario

You look after the company's two-office phone system, built the way `voip-sip-trunk-between-pbxs`
built it:

- Each office has an Asterisk PBX (Private Branch Exchange), its own phone switch, and its own
  phones.
- A SIP (Session Initiation Protocol) trunk joins the two PBXs across r1. A trunk is the standing
  link over which one PBX hands calls to the other.

Since that lab, the security team has put a firewall on r1. It lets only the trunk pass between
the offices' servers.

Three tickets are waiting. The change log says only:

- "Phones re-provisioned with this quarter's passwords (Monday)"
- "pbx-b's trunk to office A rebuilt from the head office template (Thursday)"
- "pbx-b's media settings tidied up (Friday)"

1. **Ticket 1, the help desk:** "alice's desk phone (1001) says it isn't registered, since Monday.
   She can't call anyone, not even inside office A."
2. **Ticket 2, office A:** "Calls to office B end the moment they're dialed. bob's phone never
   rings. Calls inside each office are fine."
3. **Ticket 3, office B:** "Once calls between the offices work again: bob can hear nothing. alice
   hears bob perfectly."

Work them in order. Until alice is registered, nobody can call her. And until a call crosses the
trunk, Ticket 3 can't be reproduced.

| Node | Role | Address |
|---|---|---|
| `alice` | office A desk phone, 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `pbx-a` | office A's Asterisk 20 | `10.0.10.10/24`, gateway `10.0.10.1` |
| `r1` | router between the offices (FRR), and the trunk firewall (nftables) | eth1 → pbx-a, eth2 → alice, eth3 → pbx-b, eth4 → bob |
| `pbx-b` | office B's Asterisk 20 | `10.0.20.10/24`, gateway `10.0.20.1` |
| `bob` | office B desk phone, 2001 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |

The design you must keep:

| Policy | Where you met it |
|---|---|
| Every phone authenticates to its PBX with its own password | `voip-sip-registration-and-first-call` |
| The trunk between the PBXs uses G.711 u-law, as the phones do | `voip-sip-trunk-between-pbxs` |
| Between the offices' server networks, r1 passes only the PBXs' SIP (UDP, User Datagram Protocol, port 5060), their RTP (Real-time Transport Protocol) range for the voice (UDP 10000–10099) and ping; everything else is dropped | this lab (security team) |

You may change any device. But you may not close a ticket by switching a control off:

- the phones keep their passwords;
- the trunk keeps its codec (the voice format, here G.711 u-law);
- r1's firewall stays as it is.

The phones' current settings are in `/etc/pyite/phone.cfg` on each phone. The PBXs' settings are
in `/etc/asterisk/`.

### What's real here

Both PBXs run the real Asterisk, r1 runs a real nftables firewall, and every packet you capture
really crossed the links. Some things are simpler than in two real offices:

- **The phones are programs, not handsets.** `alice` and `bob` run `pjsua`, a command-line phone
  with no speaker or microphone. Each one answers calls by itself and plays a test tone into the
  call, as in the earlier labs.
- **The two offices are one router apart.** `r1` joins them on private addresses. Real offices
  would be joined over a wide area network or the internet.
- **The tickets are an exercise.** The faults behind them were put there for this lab, and the
  change log is part of the story.

The `show` cards marked **Simulated** are animations you step through; they show what to look
for, not the answer. The cards marked **Live** show the real packets as they cross a link.

### Your tools

Useful commands, with the node they run on in brackets:

```text
phone status                                    (a phone) its account and last registration result
phone register                                  (a phone) register again now
phone quality 8 1001                            (a phone) call 1001 for 8 s, then print the RTP counts
asterisk -rx "pjsip show contacts"              (a PBX) registered phones and the trunk's contact
asterisk -rx "pjsip show endpoint <name>"       (a PBX) one endpoint's settings
asterisk -rx "pjsip set logger on"              (a PBX) print every SIP message (off to stop)
asterisk -rx "rtp show settings"                (a PBX) its RTP settings
asterisk -rx "core reload"                     (a PBX) reread its configuration files after an edit
nft list table inet trunk                       (r1) the trunk firewall, with counters
```

How to read them:

- `asterisk -rx "<command>"` connects to the Asterisk already running on that PBX (`-r`), runs
  the one command in quotes (`-x`), and prints the answer.
- `pjsip` commands are about phones and trunks. Asterisk calls each one an *endpoint*: the
  phone `1001` is one, and so is each PBX's trunk to the other office.
- `nft list table inet trunk` prints r1's firewall table named `trunk` (in the `inet` family, which
  covers IPv4 and IPv6). Each rule shows a counter: how many packets and bytes it has matched.

Asterisk writes its log to `/var/log/asterisk/messages`. In the **Capture** panel, the **SIP**
preset shows the signaling, and **Voice** shows SIP and RTP together.

## Concepts for this lab

This lab teaches no new protocol. It uses the series' earlier labs, and adds a way to work.
`voip-reading-troubleshooting-voip` explains the method in more depth.

### Signaling and media are two different paths

**The gist:** a call is two conversations. One sets the call up; the other carries the voice.

- **The signaling** is SIP: REGISTER, INVITE and the responses. It goes between each phone and
  its PBX, and between the PBXs over the trunk, on UDP (User Datagram Protocol) port 5060.
- **The voice** is RTP (Real-time Transport Protocol). It goes to the ports the two ends agree on
  in their SDP (Session Description Protocol) offer and answer: the description of the voice that
  rides inside the SIP messages.

So a call can be set up perfectly and still carry no sound. And a fault in the voice can be in
only one direction.

**Why the two are separate.** Request for Comments (RFC) 3261 says SIP "is not a vertically
integrated communications system", but a component to use with other protocols: RTP to carry the
voice, the Session Description Protocol (SDP) to describe it. SIP itself only delivers the session
description so the ends can agree; it doesn't carry the media. The spec adds that SIP's basic
operation "does not depend on any of these protocols"
([RFC 3261 §2](https://www.rfc-editor.org/rfc/rfc3261.html#section-2)). For you, that means a call has
two parts to check, not one.

The first question for any phone ticket is which of the two is broken:

1. Did the SIP exchange end the way it should?
2. If it did, does RTP flow both ways?

```show
title: Two conversations in one call
text: Simulated. The signaling and the voice of one call from alice to bob, on the lab's own links.
simplifies: Each leg's 100 Trying, the ACKs and alice's 401 challenge are left out, and one arrow each way stands for the whole voice stream.
simulate:
  - caption: The signaling. alice's INVITE goes to her own PBX; pbx-a places a new call to pbx-b over the trunk, and pbx-b rings bob. All of it is SIP on UDP port 5060, and each INVITE carries an SDP offer naming the codecs and the port its sender will receive voice on.
    send:
      - path: [alice, r1, pbx-a]
        label: INVITE 2001
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:2001@10.0.10.10", Source address: 10.0.1.11, Destination port: 5060, Body: SDP offer}
        tag: [Request-URI, Body]
      - {path: [pbx-a, r1, pbx-b], label: "INVITE 2001", color: "#1c7ed6", at: 0.9}
      - {path: [pbx-b, r1, bob], label: "INVITE 2001", color: "#1c7ed6", at: 1.8}
  - caption: The answers come back the same way, one leg at a time, each 200 OK with an SDP answer. The call is now set up, and no voice has moved yet.
    send:
      - {path: [bob, r1, pbx-b], label: "200 OK + SDP", color: "#2b8a3e"}
      - {path: [pbx-b, r1, pbx-a], label: "200 OK + SDP", color: "#2b8a3e", at: 0.9}
      - {path: [pbx-a, r1, alice], label: "200 OK + SDP", color: "#2b8a3e", at: 1.8}
  - caption: The voice. RTP packets, 50 a second each way, go to the ports the SDP named, on each leg. They are separate streams from the signaling, and from each other. So every call gives you two things to check, in order. Did the signaling finish? And does each voice stream arrive?
    send:
      - path: [alice, r1, pbx-a, r1, pbx-b, r1, bob]
        label: RTP
        color: "#e8590c"
        pdu: {proto: RTP, Payload type: 0 (PCMU), Packet interval: 20 ms, Payload: 160 bytes, Destination port: from the SDP}
        tag: [Payload type, Destination port]
      - {path: [bob, r1, pbx-b, r1, pbx-a, r1, alice], label: RTP, color: "#c2255c", at: 0.4}
```

```show
title: A healthy call, leg by leg
text: What a working call between the two offices looks like, as a ladder. This is the baseline to compare a ticket's capture with, one leg at a time.
simplifies: "A healthy call from the lab voip-sip-trunk-between-pbxs, which has the same two offices and addresses; it is not this lab's run. alice's 401 challenge, the 100 Trying responses and the ACKs are left out."
scene:
  type: ladder
  parties: [alice, pbx-a, pbx-b, bob]
  from: "voip-sip-trunk-between-pbxs capture (a healthy call), Asterisk 20 and pjsua"
simulate:
  - caption: Three INVITEs, one per leg, each with its own Call-ID. Each PBX ends one leg and starts the next, so each leg is a dialog of its own to check.
    send:
      - {from: alice, to: pbx-a, label: call 2001 (INVITE), pdu: {proto: SIP INVITE, Request-URI: "sip:2001@10.0.10.10", Call-ID: "3c67bb1b-…"}}
      - {from: pbx-a, to: pbx-b, label: call 2001 (INVITE), at: 0.8, pdu: {proto: SIP INVITE, Request-URI: "sip:2001@10.0.20.10:5060", Call-ID: "IVE7Wk4e…"}}
      - {from: pbx-b, to: bob, label: call 2001 (INVITE), at: 1.6, pdu: {proto: SIP INVITE, Request-URI: "sip:2001@10.0.2.12:5060;ob", Call-ID: "2dQy3h1U…"}}
  - caption: Healthy means every leg ends in 200 OK, answered from bob's end back towards alice. On a ticket, find the first leg whose final response is something else.
    send:
      - {from: bob, to: pbx-b, label: answered (200 OK)}
      - {from: pbx-b, to: pbx-a, label: answered (200 OK), at: 0.8}
      - {from: pbx-a, to: alice, label: answered (200 OK), at: 1.6}
    mark: {alice: {text: call up, tone: ok}, bob: {text: call up, tone: ok}}
  - caption: Then the voice. Both PBXs keep the media, so RTP runs on the same three legs, about 600 packets each way on each leg in the measured call. On a ticket, count the packets on each hop of a silent direction.
    send:
      - {from: alice, to: pbx-a, label: voice (RTP)}
      - {from: pbx-a, to: pbx-b, label: voice (RTP), at: 0.8}
      - {from: pbx-b, to: bob, label: voice (RTP), at: 1.6}
```

### Work a ticket leg by leg

**The gist:** a call between the offices is really three calls in a row. Check them one at a time.

A *dialog* is one SIP conversation between two ends, with its own Call-ID. A call between the
offices crosses three of them:

1. alice ↔ pbx-a;
2. pbx-a ↔ pbx-b, over the trunk;
3. pbx-b ↔ bob.

The voice follows the same three legs, and each leg carries voice both ways. That makes six one-way
media legs.

**Why a PBX splits the call.** Each PBX here is what RFC 3261 calls a back-to-back user agent
(B2BUA): it receives a request as a server and, to decide how to answer it, sends its own request
as a client. Unlike a proxy server, a B2BUA "maintains dialog state and must participate in all
requests sent on the dialogs it has established"
([RFC 3261 §6](https://www.rfc-editor.org/rfc/rfc3261.html#section-6)). So each leg is a dialog of its
own, with its own Call-ID, as the capture below shows.

Each PBX ends one leg and starts the next. So the response the caller sees may have come from any
leg. Look at each leg on its own, starting from the one nearest the symptom, until you find the
first one that misbehaves. The flowchart is the whole method on one page:

```mermaid
flowchart TD
  T[A phone ticket] --> Q1{Did the SIP exchange end<br/>the way it should?}
  Q1 -- no --> L[Find the first leg whose<br/>final response is a failure]
  L --> R[Read the response, then<br/>the request it answers]
  Q1 -- yes --> M{Does RTP flow<br/>both ways?}
  M -- no --> C[Count packets on each hop<br/>of the silent direction]
  M -- yes --> Q[Look at quality:<br/>loss, jitter, codec]
```

### Read the response, then read what it answers

**The gist:** a failure response says *what* went wrong; the request it answers shows *why*.

A SIP failure response names its reason in a few words. Three examples, from RFC 3261 §21:

- `401 Unauthorized`: prove who you are.
- `404 Not Found`: no such number.
- `488 Not Acceptable Here`: the offered session isn't acceptable (§21.4.26).

The response is only half the story. Read it together with the request it answers. For example,
look at the credentials in a REGISTER's `Authorization` header, or the codecs in an INVITE's SDP.

### Count the packets, hop by hop

**The gist:** for the voice, counting packets is enough.

`phone quality` shows how many RTP packets a phone sent and received during a call. If one side
receives nothing, follow that direction one hop at a time:

1. capture on the sender's link;
2. then on r1;
3. then on the receiver's link.

Find the last place the packets are seen. A firewall's counters tell you which rule saw them.

### One change at a time

Change one thing, test, and only then change the next. A ticket closed by three changes at once
leaves you not knowing which one fixed it, and two that you didn't need.

## Part 1 — Ticket 1: alice isn't registered

Registration comes first because everything else depends on it. A phone that isn't registered
can't make calls through its PBX, and the PBX doesn't know where to send calls for it.

A registration uses *digest authentication*: the PBX challenges, and the phone proves it knows the
password without sending it. The card steps through a normal registration, and marks where to
look at each step:

```show
title: Where does a registration stop?
text: Simulated. A registration with digest authentication, and the evidence at each step.
simplifies: The hash also covers the realm, the method and the URI, not only the username, password and nonce; Via, To and Call-ID are left out.
simulate:
  - caption: alice's phone sends a REGISTER. pbx-a doesn't know who is asking yet, so it answers 401 with a challenge, a nonce.
    send:
      - path: [alice, r1, pbx-a]
        label: REGISTER
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, Request-URI: "sip:10.0.10.10", From: "Alice <sip:1001@10.0.10.10>", CSeq: 4921 REGISTER, Authorization: none}
        tag: [CSeq, Authorization]
      - path: [pbx-a, r1, alice]
        label: 401 Unauthorized
        color: "#c92a2a"
        at: 1.2
        pdu: {proto: SIP 401 Unauthorized, CSeq: 4921 REGISTER, Realm: asterisk, Nonce: 1797084640/c788…, Algorithm: MD5}
        tag: [Realm, Nonce]
  - caption: The phone sends the REGISTER again, with an Authorization header, a hash of its username, password and the nonce. pbx-a computes the same hash from what it has stored.
    send:
      - path: [alice, r1, pbx-a]
        label: REGISTER + Authorization
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, CSeq: 4922 REGISTER, Username: "1001", Realm: asterisk, URI: "sip:10.0.10.10", Response: (an MD5 hash)}
        new: [CSeq, Username, Realm, URI, Response]
        tag: [CSeq, Username]
  - caption: A 200 OK means the two hashes matched. Another 401 means they didn't. pbx-a's log says which account failed, and from where.
    send:
      - {path: [pbx-a, r1, alice], label: "200 OK? 401 again?", color: "#868e96"}
```

```show
title: Watch alice register
text: Live. Every REGISTER alice sends and every answer pbx-a gives, on alice's link. Run phone register on alice to send one now.
live:
  link: alice:eth1
  filter: udp port 5060
  match: REGISTER|Unauthorized|200 OK
  color: "#1c7ed6"
```

Gather the evidence from both ends, in this order:

1. **The phone's view.** Run **alice: phone status** from Tests.
2. **The wire.** Capture alice's link with the **SIP** preset, run `phone register` on alice, and
   read both REGISTERs and both answers.
3. **The PBX's view.** Run **pbx-a: last log lines**: the last 8 lines of
   `/var/log/asterisk/messages`.

From a run of this lab, before any fix:

```text
 *[ 1] Alice <sip:1001@10.0.10.10>: 401/Unauthorized (expires=-1)
```

```text
REGISTER sip:10.0.10.10 SIP/2.0          CSeq 4921 REGISTER
SIP/2.0 401 Unauthorized                 CSeq 4921 REGISTER
REGISTER sip:10.0.10.10 SIP/2.0          CSeq 4922 REGISTER
SIP/2.0 401 Unauthorized                 CSeq 4922 REGISTER
```

How to read them:

- In `phone status`, `[ 1]` is alice's SIP account, and `401/Unauthorized` is the last answer it
  got to a REGISTER.
- In the capture, each request line (`REGISTER sip:10.0.10.10 SIP/2.0`) is followed by its
  response (`SIP/2.0 401 Unauthorized`).
- `CSeq` is the request's sequence number. It goes up by one for each new request, and a response
  carries the same CSeq as the request it answers. So 4921 pairs with 4921, and 4922 with 4922.
- Open each REGISTER in the capture to see its headers; the summary lines above leave them out.

**Predict.** A phone that never sends credentials and a phone that sends the wrong ones both end
with a 401. Which header in the second REGISTER tells the two apart? And if it is there, what can
be wrong on each side for the hashes not to match?

**Task 1.** Get alice's phone registered with pbx-a, with her extension still asking for a
password.

## Part 2 — Ticket 2: calls to office B end at once

alice is registered now, and calls inside each office work. So the phones, their PBXs and the SIP
basics are fine. What's left is the path *between* the offices. A call from alice to bob is three
dialogs in a row, and alice's phone only ever sees the first one. The card shows why that hides
where a call was refused:

```show
title: Which leg said no?
text: Simulated. One call through two PBXs is three dialogs; the caller only sees the first.
simplifies: ACKs, bob's leg and the SDP answer are left out; only the messages that matter for finding the refusing leg are drawn.
simulate:
  - caption: alice's INVITE reaches pbx-a, with her credentials after the usual 401. pbx-a answers 100 Trying.
    send:
      - path: [alice, r1, pbx-a]
        label: INVITE 2001
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:2001@10.0.10.10", Source address: 10.0.1.11, Body: SDP offer}
        tag: [Request-URI]
      - {path: [pbx-a, r1, alice], label: 100 Trying, color: "#2b8a3e", at: 1.0}
  - caption: pbx-a places its own call to pbx-b over the trunk, a new dialog with a new Call-ID and its own SDP offer. The offer lists, in order, the formats pbx-a can send and receive.
    send:
      - path: [pbx-a, r1, pbx-b]
        label: INVITE + SDP offer
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE + SDP, Request-URI: "sip:2001@10.0.20.10:5060", m=audio: 10078 RTP/AVP 0 101, rtpmap 0: PCMU/8000, rtpmap 101: telephone-event/8000, ptime: 20}
        tag: [m=audio, rtpmap 0]
  - caption: Somewhere a leg is refused. pbx-a passes a failure back to alice, and she only sees that. So the failure alice sees tells you a call failed, not where. Your job in Task 2 is to find which leg refused, and what it answered.
    send:
      - {path: [pbx-b, r1, pbx-a], label: "final response?", color: "#c92a2a"}
      - {path: [pbx-a, r1, alice], label: "failure", color: "#c92a2a", at: 1.0}
```

```mermaid
sequenceDiagram
  participant alice
  participant pbx-a
  participant pbx-b
  participant bob
  Note over alice,pbx-a: dialog 1 (Call-ID 1)
  alice->>pbx-a: INVITE 2001 + SDP
  pbx-a-->>alice: 100 Trying
  Note over pbx-a,pbx-b: dialog 2 (Call-ID 2), the trunk
  pbx-a->>pbx-b: INVITE 2001 + SDP offer
  pbx-b-->>pbx-a: 100 Trying
  Note over pbx-b,bob: dialog 3 (Call-ID 3), only if pbx-b accepts
  pbx-b-->>pbx-a: final response
  pbx-a-->>alice: final response
```

<details class="deeper"><summary>Going deeper: reading the SDP offer in the card</summary>

The trunk INVITE's body is an SDP offer. Its lines describe the voice pbx-a is offering:

- `m=audio 10078 RTP/AVP 0 101`: an audio stream, to be received on port 10078, as RTP. The
  numbers at the end are payload types: the formats pbx-a can send and receive, in order of
  preference.
- `rtpmap 0: PCMU/8000`: payload type 0 is PCMU (PCM mu-law, also written G.711 u-law; PCM is
  pulse code modulation), 8000 samples a second (RFC 3551).
- `rtpmap 101: telephone-event/8000`: payload type 101 carries keypad digits, not voice.
- `ptime: 20`: each packet holds 20 ms of sound.

`voip-reading-sdp-and-rtp` explains offer and answer in depth.

</details>

```show
title: Watch the trunk's signaling
text: Live. Every SIP message on pbx-a's link, alice's leg and the trunk leg both. Call 2001 from alice, then read which messages crossed to 10.0.20.10 and what came back.
live:
  link: pbx-a:eth1
  filter: udp port 5060
  color: "#1c7ed6"
```

Now gather the evidence:

1. Capture on alice's link and on the trunk (pbx-a's link or pbx-b's), both with the **SIP**
   preset.
2. Run **alice calls bob (2001) for 5 seconds** from Tests.
3. Write down each leg's INVITE and its final answer, in order.
4. Find the first leg that ends in a failure response, then open the request that response
   answers.

The first leg that ends in a failure response is where the call was refused. The legs after it
only pass that refusal on.

A failure response can also carry a `Reason` header (RFC 3326). It gives the same failure as a
Q.850 cause code: the numbered causes the traditional telephone network uses. Q.850 is a
recommendation of the ITU-T (the International Telecommunication Union's standardization sector).
If you see a `Reason` header on alice's leg, look up the cause. Then find the leg where the refusal
began.

**Predict.** In SDP offer/answer, the answering side picks from what the offer lists (RFC 3264). If
nothing in the offer is acceptable, the answer is a refusal. Once you have found the refusing leg,
which two things would you put side by side to see why it refused?

**Task 2.** Make calls between the offices connect over the trunk, keeping G.711 u-law as the
trunk's codec.

## Part 3 — Ticket 3: bob hears nothing

Calls between the offices now connect, so the signaling is done. Ticket 3 is about the voice: one
side hears, the other doesn't. This is the second branch of the flowchart: RTP doesn't flow both
ways, so count packets on each hop of the silent direction.

```show
title: Six one-way legs
text: Simulated. The media of one call between the offices; every arrow is its own stream, and the table is what the two phones report.
simplifies: One arrow stands for a whole stream of packets, and the RTCP (RTP Control Protocol) reports that travel beside the voice are left out.
tables:
  "RTP per phone (phone quality 8)":
    columns: [phone, sent, received]
    rows:
      - [alice, "?", "?"]
      - [bob, "?", "?"]
simulate:
  - caption: alice's voice goes to pbx-a, pbx-a sends it on to pbx-b, and pbx-b to bob. Each hop sends to the address and port the next one gave in its SDP.
    send:
      - path: [alice, r1, pbx-a, r1, pbx-b, r1, bob]
        label: RTP to bob
        color: "#e8590c"
        pdu: {proto: RTP, Payload type: 0 (PCMU), Packet interval: 20 ms, Payload: 160 bytes, Destination port: from the next hop's SDP}
        tag: [Payload type, Destination port]
  - caption: bob's voice takes the same path the other way. If one direction works, the PBXs and the call are fine; look only at the direction that doesn't.
    send:
      - {path: [bob, r1, pbx-b, r1, pbx-a, r1, alice], label: "RTP to alice", color: "#c2255c"}
  - caption: What the phones counted in one run of this lab, after Tickets 1 and 2. phone quality 8 keeps the call up about 10 seconds (8 s, then 2 s for the report), so 500 packets at 50 a second.
    tables: {"RTP per phone (phone quality 8)": {set: [[alice, "500", "499"], [bob, "500", "0"]]}}
  - caption: So follow the silent direction, one hop at a time. Count the packets leaving pbx-a's link, crossing r1, and arriving on pbx-b's link. What you have now is a direction and a list of hops. Task 3 is finding the last place the packets are seen.
    send:
      - {path: [pbx-a, r1, pbx-b], label: "seen where?", color: "#868e96"}
```

```show
title: Watch media arrive at pbx-b
text: Live. Every non-SIP UDP packet on pbx-b's link, both directions. Place a call between the offices and watch which way the packets move.
live:
  link: pbx-b:eth1
  filter: udp and not port 5060
  label: RTP
  color: "#e8590c"
```

First measure the symptom from both phones. Run **bob: call alice, then count the RTP** from Tests,
and the same from alice (`phone quality 8 2001`). `phone quality 8 <number>` calls that number for
8 seconds, then prints what the phone received and sent.

From a run of this lab, after Tickets 1 and 2 were fixed, bob's side of one `phone quality 8` call:

```text
 RX pt=0, last update:00h:00m:00.667s ago
    total 0pkt 0B (0B +IP hdr) @avg=0bps/0bps
 TX pt=0, ptime=20, last update:00h:00m:04.988s ago
    total 500pkt 80.0KB (100.0KB +IP hdr) @avg=64.0Kbps/80.0Kbps
```

and alice's side of a call to 2001, for comparison: `RX … total 499pkt`, `TX … total 500pkt`.

Read bob's output in two blocks:

- **`RX`** is what bob received. `pt=0` is payload type 0, G.711 u-law (PCMU). `total 0pkt 0B`:
  nothing arrived at all, so the average rate is `0bps`.
- **`TX`** is what bob sent: `ptime=20` means 20 ms of sound per packet. `total 500pkt 80.0KB` is
  500 packets of 160 bytes. `(100.0KB +IP hdr)` adds the 40 bytes of Internet Protocol (IP), UDP
  and RTP headers on
  each packet (20 + 8 + 12). `@avg=64.0Kbps/80.0Kbps` is the same as an average rate, without and
  with those headers.

So bob sent a full call's worth of voice, and received none. alice's numbers show the other
direction working: 499 of 500 packets arrived.

Now follow the silent direction:

1. Capture with the **Voice** preset on pbx-a's link, during one call.
2. Then on pbx-b's link, during another call.
3. Read r1's counters before and after a call (**r1: trunk firewall with counters**; `nft reset
   rules inet trunk` on r1 zeroes them first: these counters sit inside the table's rules, and
   `reset rules` sets rule counters back to 0).

**Predict.** If r1 drops the packets, which of its counters goes up? Which port are those packets
sent to, and who chose that port?

**Task 3.** Make bob hear alice, with r1's firewall unchanged.

## Summary

- A call is two conversations. The signaling sets it up, the voice travels separately, and each is
  checked on its own.
- The first question for a phone ticket is whether the signaling ended the way it should. The second
  is whether the voice flows both ways.
- A call through two PBXs is three dialogs in a row. The caller sees only the first, so check them
  one at a time.
- A failure response says what went wrong. Read it together with the request it answers.
- For the voice, count the packets on each hop, in each direction, and compare them with a healthy
  call.
- Change one thing, test, and only then change the next.
- You worked three tickets this way, gathering evidence from both ends before changing anything, and
  kept every policy in place.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Signaling | the SIP messages that set up and end a call | Signaling and media are two different paths |
| Media | the voice itself, carried in RTP packets | Signaling and media are two different paths |
| Leg | one stretch of a call, between two neighbors on its path | Work a ticket leg by leg |
| Dialog | one SIP conversation between two ends, with its own Call-ID | Work a ticket leg by leg |
| Back-to-back user agent (B2BUA) | a system that ends one leg and starts the next | Work a ticket leg by leg |
| Failure response | an answer that refuses a request and names a reason | Read the response, then read what it answers |
| Hop-by-hop count | counting one direction's packets on each link in turn | Count the packets, hop by hop |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-troubleshooting
```

## Further consideration

1. Each ticket followed a change that "looked right". What test, run right after each change,
   would have caught it?
2. In Ticket 2, alice only ever saw the first leg's answer. What would you log on each PBX so the
   help desk can see which leg refused a call?
3. Ticket 3 showed silence in one direction only. Why would one-way audio be a common symptom of
   firewalls and NAT (network address translation) in voice networks, rather than no audio at all?
4. The security team's firewall rule and the PBXs' settings are kept by different people. How
   would you make sure a change on one side is checked against the other before it goes live?

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html): SIP: not a vertically integrated system, used with RTP and SDP (§2), the back-to-back user agent (§6), response codes (§21), digest authentication (§22)
- [RFC 3264](https://www.rfc-editor.org/rfc/rfc3264.html): the SDP offer/answer model
- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html): RTP, its 12-byte header (Part 3)
- [RFC 3551](https://www.rfc-editor.org/rfc/rfc3551.html): RTP audio profile: payload type 0 is PCMU, G.711 u-law
- [RFC 3326](https://www.rfc-editor.org/rfc/rfc3326.html): the SIP `Reason` header, carrying Q.850 causes
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): endpoints, their codecs and authentication
- [Asterisk 20 sample rtp.conf](https://github.com/asterisk/asterisk/blob/20/configs/samples/rtp.conf.sample): Asterisk's RTP settings
- [ITU-T Recommendation Q.850](https://www.itu.int/rec/T-REC-Q.850): cause codes
- [nftables wiki: Counters](https://wiki.nftables.org/wiki-nftables/index.php/Counters): rule counters
