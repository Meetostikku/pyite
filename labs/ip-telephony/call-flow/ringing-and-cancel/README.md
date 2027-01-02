# Ringing, giving up and busy

## Introduction

**What this series is about.** The Session Initiation Protocol (SIP) sets up, changes and ends
calls by trading text messages between phones and servers. The first SIP lab,
`voip-sip-registration-and-first-call`, made one call from `INVITE` to `BYE`, with phones that
answered the moment they were called. This series, *SIP call flow, message by message*, follows the
other things a real call does: it rings, it is given up on or refused, it is put on hold, and it is
handed to someone else. The readings `voip-reading-sip-fundamentals` and `voip-reading-sip-call-flow`
tell where SIP came from; here you watch each step on the wire.

**The problem in this lab.** A ringing call is a question that can take many seconds to answer, and
the caller may stop waiting. SIP has to say "still ringing" without ending the request, let the
caller withdraw it, and let the called side say no. It does that with provisional responses such as
`180 Ringing`, a separate `CANCEL` request, and final responses such as `486 Busy Here`.

**Where it came from.** All three come from RFC 3261, the SIP standard of June 2002 (Request for
Comments, the numbered standards of the Internet Engineering Task Force). The `Reason` header you
will see on a `CANCEL` came six months later: Henning Schulzrinne, David Oran and Gonzalo Camarillo
wrote RFC 3326, published in December 2002, so that a request, like a response, could say why it was
sent ([RFC 3326](https://www.rfc-editor.org/rfc/rfc3326.html)).

**Where this lab fits.** It is the first of three labs in the call-flow series of the Internet Protocol (IP) telephony
module. It comes after `voip-sip-registration-and-first-call` and the readings, and before
`voip-call-flow-hold` (a re-INVITE) and `voip-call-flow-transfer` (REFER and NOTIFY), which use the
same three phones and PBX (private branch exchange, the office phone switch).

## Before you start

- `voip-sip-registration-and-first-call`: REGISTER, a call from INVITE to BYE, the two dialogs of a B2BUA (back-to-back user agent).
- `voip-reading-sip-call-flow`: the call ladder, CANCEL and re-INVITE in theory.

## Scenario

The office from the first SIP (Session Initiation Protocol) lab has grown. It now has three desk
phones: `alice` (extension 1001), `bob` (1002) and `carol` (1003). Each sits on its own LAN (local
area network). All three are registered with the office's phone switch, an Asterisk PBX (private
branch exchange).

So far every phone answers the moment it's called, which no real desk phone does. In this lab you make
bob's phone ring and wait for a person. Then you watch two ways a ringing call can end without being
answered: the caller gives up (Part 2), or bob says he's busy (Part 3).

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |
| `carol` | desk phone, extension 1003 (pjsua) | `10.0.3.13/24`, gateway `10.0.3.1` |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 `10.0.1.1/24` → alice; eth3 `10.0.2.1/24` → bob; eth4 `10.0.3.1/24` → carol |
| `pbx` | Asterisk 20 PBX: registrar, dial plan, media | `10.0.10.10/24`, gateway `10.0.10.1` |

### What's real here

The SIP messages are real: Asterisk is the PBX software many offices run, and every message you capture
really crossed the links. Three things stand in for the real world:

- **The phones are programs, not handsets.** Each phone node runs `pjsua`, a command-line phone from the
  open-source pjproject. It has no speaker or microphone. Instead each phone plays its own test tone into
  its calls: alice 440 Hz, bob 660 Hz, carol 880 Hz.
- **You are bob's hand.** A real phone rings and a person decides: pick up, or refuse. Here bob's phone
  waits for you to type the decision as a command (`call answer 200` to pick up, `call answer 486` to
  refuse). The messages that follow are the same ones a desk phone would send.
- **Everything runs on one computer.** The links are short and virtual, so the gaps between messages are
  fractions of a millisecond. Across a real network they'd be longer.

The `show` cards in each Part are animations of the same exchanges. Each card lists what it leaves out.

### Your tools

On a phone, the `phone` command drives it: `phone call 1002` calls bob, `phone hangup` hangs up every
call, `phone status` shows the registration and any calls. `phone cli "<command>"` passes one command to
pjsua's own command line, for example `phone cli "call answer 200"`.

On `pbx`, `asterisk -rx "<command>"` runs one Asterisk command and prints its answer.

To watch messages, open **Capture** on a link and choose the **SIP** preset. Tasks 2 and 3 write an
answer into a file on `alice`, under `/root/answers/`.

## Concepts for this lab

The reading `voip-reading-sip-call-flow` covers these in depth; here's the short version this lab uses.

### Requests and responses

SIP works like a conversation of requests and answers (RFC 3261, Request for Comments 3261, the SIP
standard). A phone sends a **request**, such as `INVITE` ("I'd like to call 1002"). The other side
answers with one or more **responses**, each a three-digit code and a short phrase.

The first digit says what kind of answer it is:

- **Provisional** responses (`1xx`) mean "still working on it". `100 Trying` says the next hop has the
  request. `180 Ringing` says the phone at the far end is alerting its user.
- **Final** responses (`2xx` to `6xx`) end the request. `200 OK` means answered; `486 Busy Here` and
  `487 Request Terminated` are two ways of saying no.

A request may get any number of provisional responses, but exactly one final one (RFC 3261 §8.2.6, §17).

**Why the 100 Trying.** Over UDP (User Datagram Protocol) the caller resends its INVITE until it
hears something back. The answering side must send 100 Trying at once unless it knows a real answer
will follow within 200 ms. The spec's reason: the 100 is "needed to quench request retransmissions
rapidly in order to avoid network congestion"
([RFC 3261 §17.2.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-17.2.1)).

It means only that the next hop has your request, and a stateful proxy never forwards it upstream
([RFC 3261 §21.1.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-21.1.1)), so every hop,
including the PBX, sends its own.

### Transactions and the CSeq header

One request plus all its responses is a **transaction**. Think of it as one question and its answers.
Every message carries a `CSeq` (command sequence) header: a number and a method, such as
`CSeq 16778 INVITE`. The responses copy the request's CSeq, so you can pair them up in a capture by eye.
The phones match them by the `branch` value in the top `Via` header as well (RFC 3261 §17).

An INVITE transaction has one extra step. When the caller gets the final response, it confirms it with
an `ACK` (acknowledgment). The answering side keeps resending its final response until that ACK
arrives (RFC 3261 §13.3.1.4, §17.2.1), so the ACK means "got it, you can stop".

<details class="deeper"><summary>Going deeper: two kinds of ACK</summary>

The ACK isn't the same in both cases. For a `2xx` (the call was answered), the ACK is a request of its
own, sent inside the new call. For any other final response (`486`, `487` and so on), the ACK belongs to
the INVITE transaction itself, keeps its CSeq number, and only goes to the next hop (RFC 3261
§17.1.1.3). In this lab the next hop is always the PBX.

</details>

### Dialogs: when a call exists

A **dialog** is SIP's name for the call itself: the relationship between two phones that lasts from
answer to hang-up. It's identified by the `Call-ID` header plus a *tag* from each side, one in the
`From` header and one in the `To` header (RFC 3261 §12).

The answering side adds its To tag to its responses. Once the final `200 OK` and its ACK have crossed,
the dialog is **confirmed**: the call is up. A `180 Ringing` that already carries a To tag starts only an
**early** dialog, a call that is still being set up (RFC 3261 §12.1).

**Why a separate request to give up.** A caller who hangs up before the answer wants to end the
whole attempt, not one early dialog. A BYE ends one specific dialog, but a non-2xx final response to
the INVITE ends every dialog the INVITE created, and RFC 3261 says this "makes the use of CANCEL
attractive" ([RFC 3261 §15](https://www.rfc-editor.org/rfc/rfc3261.html#section-15)). CANCEL asks the
other side to stop working on the request and answer it with an error, which for a ringing phone
means "stop ringing" and send 487.

CANCEL has no effect once a final response has been
sent, which is why the spec calls it most useful for INVITEs, the requests that can take a long
time to answer. CANCEL is also "hop-by-hop": each stateful hop answers it itself rather than
waiting for the far end ([RFC 3261 §9](https://www.rfc-editor.org/rfc/rfc3261.html#section-9)). Part 2
shows both: the PBX answers alice's CANCEL and sends its own to bob.

The Reason header you'll see on a CANCEL exists for the person, not the protocol. RFC 3326 gives the
example: a CANCEL can mean the call was answered on another phone or abandoned before answer. The
ringing stops the same way in both cases, but only the second should be logged as a missed call
([RFC 3326 §1](https://www.rfc-editor.org/rfc/rfc3326.html#section-1)).

### The PBX has two legs

The PBX is a back-to-back user agent (B2BUA). A B2BUA is like a receptionist with two phones: alice's
INVITE ends at the PBX, and the PBX places its own, separate call to bob. Each of these calls is a
**leg**.

So every message in this lab appears twice, once on each leg, with a different Call-ID and CSeq number on
each. What the PBX tells alice is its own decision, based on what bob told it.

### The PBX's dial plan

What the PBX does with a call is set by its **dial plan**, in `/etc/asterisk/extensions.conf` on `pbx`.
This lab's dial plan, in the *context* (a named group of rules) `office`, has four numbered steps for any
number from 1001 to 1009:

```text
[office]
; 1001 to 1003 ring the phone registered for that number for up to 20 s
exten => _100X,1,NoOp(call from ${CALLERID(all)} to ${EXTEN})
 same => n,Dial(PJSIP/${EXTEN},20)
 same => n,NoOp(DIALSTATUS=${DIALSTATUS})
 same => n,Hangup()
```

Step 1 writes a line to the log (`NoOp` does nothing else). Step 2, `Dial()`, calls the dialed phone
and waits up to 20 seconds. Step 3 logs how that went, in the variable `DIALSTATUS`. Step 4 hangs up.
You'll see these step numbers in the PBX's output in Parts 1 and 3.

## Part 1 — A phone that rings

### The idea

A real person can't answer instantly. So when bob's phone gets an INVITE, it tells the caller "I'm
alerting my user" with `180 Ringing`. Then it holds the INVITE open until bob answers (`200 OK`) or the
call is abandoned. Meanwhile alice's phone plays a ringback tone, the "ring-ring" a caller hears.

Nothing is connected yet. There's no confirmed dialog until the final `200 OK`; the INVITE transaction is
still in progress on both legs.

```show
title: A call that rings
text: Step through alice calling bob, whose phone now rings instead of answering. Watch the legs the PBX holds.
simplifies: The 401 challenge to alice's first INVITE and bob's 100 Trying are left out (the first SIP lab shows the challenge). Asterisk's state names are shown as it prints them. Times are seconds from the first message of the capture below.
scene:
  type: ladder
  parties: [alice, pbx, bob]
  from: "this lab's capture on pbx–r1, Asterisk 20 and pjsua"
tables:
  "pbx: call legs":
    columns: [leg, state]
    rows: []
simulate:
  - caption: alice's INVITE reaches the PBX, which answers 100 Trying at once and looks up bob. alice's leg is in state Ring, Asterisk's name for "a call came in, not answered yet".
    send:
      - {from: alice, to: pbx, label: call 1002 (INVITE), time: "0.0012 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, Request-URI: "sip:1002@10.0.10.10"}}
      - {from: pbx, to: alice, label: working on it (100 Trying), time: "0.0017 s", color: "#868e96", at: 0.9}
    tables: {"pbx: call legs": {set: [["alice–pbx", "Ring"]]}}
  - caption: The PBX places its own call to bob's registered address. This second leg starts in state Down, meaning not ringing and not answered yet.
    send:
      - {from: pbx, to: bob, label: call bob (INVITE), time: "0.0032 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, Request-URI: "sip:1002@10.0.2.12:5060;ob"}}
    tables: {"pbx: call legs": {set: [["pbx–bob", "Down"]]}}
  - caption: bob's phone starts ringing and says so with 180 Ringing. The PBX passes the news on to alice with its own 180, and her phone plays ringback.
    send:
      - {from: bob, to: pbx, label: it rings (180 Ringing), time: "0.0039 s", color: "#e67700"}
      - {from: pbx, to: alice, label: it rings (180 Ringing), time: "0.0045 s", color: "#e67700", at: 0.9}
    tables: {"pbx: call legs": {set: [["pbx–bob", "Ringing"]]}}
  - caption: Seconds pass and nothing crosses the wire. Both call requests stay open, each waiting for a final answer (each INVITE transaction is still open).
  - caption: bob picks up. 200 OK and ACK on his leg, then the PBX answers alice with its own 200 OK and she acknowledges.
    send:
      - {from: bob, to: pbx, label: answered (200 OK), time: "4.7272 s", color: "#2b8a3e"}
      - {from: pbx, to: bob, label: got it (ACK), time: "4.7277 s", color: "#1c7ed6", at: 0.5}
      - {from: pbx, to: alice, label: answered (200 OK), time: "4.7281 s", color: "#2b8a3e", at: 0.9}
      - {from: alice, to: pbx, label: got it (ACK), time: "4.7285 s", color: "#1c7ed6", at: 1.4}
    tables: {"pbx: call legs": {set: [["alice–pbx", "Up"], ["pbx–bob", "Up"]]}}
  - caption: Both legs are Up. Two confirmed dialogs, one per leg, and the PBX joins them so alice and bob hear each other.
```

### See it

bob's phone is set to answer at once. Its settings are in `/etc/pyite/phone.cfg` on `bob`, one option
per line. Look at the one that decides how it answers:

```bash on:bob
grep auto-answer /etc/pyite/phone.cfg
```

```text
--auto-answer 200
```

`--auto-answer 200` tells pjsua to answer every incoming call with `200 OK`. With `180` instead, it
answers `180 Ringing` and waits for a person (you) to decide.

**Task 1.** Make bob's phone ring: change that line to `--auto-answer 180`, then restart the phone so it
reads its settings again.

```bash on:bob
sed -i 's/^--auto-answer .*/--auto-answer 180/' /etc/pyite/phone.cfg
phone restart
```

| Part | Meaning |
|---|---|
| `sed -i` | edit the file in place (`-i`), instead of printing the changed copy |
| `s/…/…/` | substitute: find the first pattern on each line, replace it with the second |
| `^--auto-answer .*` | a line that starts (`^`) with `--auto-answer `, followed by anything (`.*`) |
| `--auto-answer 180` | what the whole matching line becomes |
| `phone restart` | stop pjsua and start it again; it reads `phone.cfg` only at start |

Now open **Capture** on the `pbx`–`r1` link with the **SIP** preset. That link carries both legs, so you
see everything. Then call bob:

```show
title: bob's phone rings, live
text: Press ▶ Live, then call 1002 from alice. Look for 180 Ringing on both legs.
live:
  link: pbx:eth1
  filter: udp port 5060
  match: INVITE|100|180|200|ACK|CANCEL|487
```

```bash on:alice
phone call 1002
```

**Predict:** while bob's phone rings, how many INVITE transactions are open, and on which legs?

While it rings, ask the PBX which calls it's holding:

```bash on:pbx
asterisk -rx "core show channels"
```

```text
Channel                          Location          State   Application(Data)
PJSIP/1002-00000002              1002@office:1     Ringing AppDial((Outgoing Line))
PJSIP/1001-00000001              1002@office:2     Ring    Dial(PJSIP/1002,20)
2 active channels
```

Asterisk calls each leg a **channel**. Read the columns:

| Column | Example | Meaning |
|---|---|---|
| Channel | `PJSIP/1001-00000001` | the SIP channel driver (`PJSIP`), the phone's endpoint (`1001`, alice), then a running number |
| Location | `1002@office:2` | where in the dial plan the channel is: number `1002`, context `office`, step 2 |
| State | `Ring`, `Ringing` | the leg's state (the card above explains both) |
| Application(Data) | `Dial(PJSIP/1002,20)` | the dial-plan step running, with its arguments |

alice's channel is at step 2, inside `Dial()`. bob's channel shows `AppDial((Outgoing Line))`: it runs no
dial-plan step of its own; it's the outgoing line that `Dial()` opened.

The capture, one line per message. Each line gives the seconds since the first message (your numbers will
differ), who sent it to whom, the request and its target (or the response code and phrase), and the
CSeq:

```text
0.0000  alice → pbx   INVITE sip:1002@10.0.10.10            CSeq 16777 INVITE
0.0010  pbx → alice   401 Unauthorized                      CSeq 16777 INVITE
0.0012  alice → pbx   ACK                                   CSeq 16777 ACK
0.0012  alice → pbx   INVITE sip:1002@10.0.10.10            CSeq 16778 INVITE
0.0017  pbx → alice   100 Trying                            CSeq 16778 INVITE
0.0032  pbx → bob     INVITE sip:1002@10.0.2.12:5060;ob     CSeq 21531 INVITE
0.0038  bob → pbx     100 Trying                            CSeq 21531 INVITE
0.0039  bob → pbx     180 Ringing                           CSeq 21531 INVITE
0.0045  pbx → alice   180 Ringing                           CSeq 16778 INVITE
4.7272  bob → pbx     200 OK                                CSeq 21531 INVITE
4.7277  pbx → bob     ACK                                   CSeq 21531 ACK
4.7281  pbx → alice   200 OK                                CSeq 16778 INVITE
4.7285  alice → pbx   ACK                                   CSeq 16778 ACK
```

The first three lines are the password check from the first SIP lab. The PBX challenges alice's first
INVITE with `401 Unauthorized`; she acknowledges it and sends the INVITE again with her credentials, one
CSeq higher (16778). The rest of the call uses that number on alice's leg.

Answer on bob (`call answer 200` tells pjsua to answer the ringing call with `200 OK`), then hang up from
alice:

```bash on:bob
phone cli "call answer 200"
```

```bash on:alice
phone hangup
```

### What happened

- **Two ringing messages, one per leg.** bob's phone sent `180 Ringing` on the PBX's leg (CSeq 21531).
  The PBX then sent its own `180 Ringing` to alice on hers (CSeq 16778). A B2BUA passes on the *news*,
  not the message.
- **Both legs wait.** For almost five seconds (0.0045 to 4.7272) nothing crossed the wire. That answers
  the Predict: two INVITE transactions were open, one per leg, and no dialog was confirmed yet. The PBX
  showed alice's channel in state `Ring` (she hears ringback) and bob's in `Ringing`. Its dial plan sat
  inside `Dial(PJSIP/1002,20)`, which gives up after 20 seconds.
- **The answer flowed back leg by leg.** bob's `200 OK` and the PBX's ACK set up bob's leg. Then the
  PBX's `200 OK` and alice's ACK set up hers, all within a millisecond.
- **Why the phone needed a restart.** pjsua reads `/etc/pyite/phone.cfg` once, when it starts.
  `phone restart` stops it and starts it again, and it registers again on the way.

From now on bob's phone rings until you answer it. Part 2 uses that to hang up before anyone answers.

```quiz
question: "bob's phone has sent `180 Ringing`. Is there a confirmed dialog between alice and the PBX yet?"
choices:
  - text: "No: the INVITE transaction is still open; the confirmed dialog starts with the 200 OK"
    correct: true
    why: "A 180 without a To tag creates nothing, and one with a tag starts only an early dialog (RFC 3261 §12.1). The confirmed dialog comes with the 2xx and its ACK."
  - text: "Yes: 180 Ringing creates the confirmed dialog"
    why: "Ringing is provisional. The call can still fail, be refused or be canceled."
  - text: "Yes, as soon as the PBX answered 100 Trying"
    why: "100 Trying is hop-by-hop and only stops the caller from retransmitting its INVITE."
```

## Part 2 — Giving up: CANCEL

### The idea

alice gets bored of the ringback and hangs up. How does her phone tell the PBX "forget it"?

The usual way to end a call is `BYE`, but `BYE` ends a dialog, and there's no confirmed dialog yet. RFC
3261 §15 does let the caller send `BYE` on an early dialog, but that would end only that one early
dialog. The normal way to stop a call that is still ringing is **CANCEL** (RFC 3261 §9): a request that
means "stop working on my INVITE".

Three things then happen on alice's leg:

1. CANCEL is a transaction of its own, so it gets its own `200 OK`: "I got your CANCEL".
2. The INVITE it canceled still needs its one final response: `487 Request Terminated`.
3. alice acknowledges the `487` with an ACK, as for any final response to an INVITE.

The PBX does the same on its leg to bob, whose phone stops ringing.

```show
title: alice gives up before bob answers
text: "Step through a CANCEL. Each leg has three request-and-answer exchanges (transactions) to finish: the INVITE, the CANCEL and the ACK for the 487."
simplifies: The 401 challenge, both 100 Trying responses and the ringing are left out. On the wire the PBX sent alice's 200 OK and 487 in the same instant, and started bob's CANCEL straight after; the card spaces them out so you can follow them. Times are seconds from the first message of the capture below.
scene:
  type: ladder
  parties: [alice, pbx, bob]
  from: "this lab's capture on pbx–r1, Asterisk 20 and pjsua"
tables:
  "pbx: call legs":
    columns: [leg, state]
    rows: [["alice–pbx", "Ring"], ["pbx–bob", "Ringing"]]
simulate:
  - caption: alice hangs up while bob's phone rings. The call was never answered, so instead of hanging up (BYE) she withdraws her request with CANCEL. The PBX confirms the CANCEL with its own 200 OK.
    send:
      - {from: alice, to: pbx, label: stop ringing (CANCEL), time: "5.0010 s", color: "#c92a2a", pdu: {proto: SIP CANCEL, CSeq: 27929 CANCEL}}
      - {from: pbx, to: alice, label: cancel noted (200 OK), time: "5.0013 s", color: "#2b8a3e", at: 0.9}
  - caption: The INVITE gets its one final response, 487 Request Terminated, and alice acknowledges it. alice's leg is gone.
    send:
      - {from: pbx, to: alice, label: canceled (487 Request Terminated), time: "5.0013 s", color: "#c92a2a", pdu: {proto: SIP 487 Request Terminated, CSeq: 27929 INVITE}}
      - {from: alice, to: pbx, label: got it (ACK), time: "5.0014 s", color: "#1c7ed6", at: 0.9}
    tables: {"pbx: call legs": {del: ["alice–pbx"]}}
  - caption: The PBX cancels its own INVITE to bob the same way, and bob's phone stops ringing. No leg is left, and no BYE was ever needed, because nothing was answered.
    send:
      - {from: pbx, to: bob, label: stop ringing (CANCEL), time: "5.0016 s", color: "#c92a2a", pdu: {proto: SIP CANCEL, CSeq: 19950 CANCEL, Reason: "Q.850;cause=127"}}
      - {from: bob, to: pbx, label: cancel noted (200 OK), time: "5.0018 s", color: "#2b8a3e", at: 0.6}
      - {from: bob, to: pbx, label: canceled (487), time: "5.0019 s", color: "#c92a2a", at: 1.2}
      - {from: pbx, to: bob, label: got it (ACK), time: "5.0019 s", color: "#1c7ed6", at: 1.8}
    tables: {"pbx: call legs": {del: ["pbx–bob"]}}
```

### See it

Keep the capture running on the `pbx`–`r1` link. Call bob, wait a few seconds while his phone rings, then
hang up:

```bash on:alice
phone call 1002
```

```bash on:alice
phone hangup
```

```text
0.0004  alice → pbx   INVITE sip:1002@10.0.10.10            CSeq 27929 INVITE
0.0006  pbx → alice   100 Trying                            CSeq 27929 INVITE
0.0019  pbx → bob     INVITE sip:1002@10.0.2.12:5060;ob     CSeq 19950 INVITE
0.0024  bob → pbx     180 Ringing                           CSeq 19950 INVITE
0.0027  pbx → alice   180 Ringing                           CSeq 27929 INVITE
5.0010  alice → pbx   CANCEL sip:1002@10.0.10.10            CSeq 27929 CANCEL
5.0013  pbx → alice   200 OK                                CSeq 27929 CANCEL
5.0013  pbx → alice   487 Request Terminated                CSeq 27929 INVITE
5.0014  alice → pbx   ACK                                   CSeq 27929 ACK
5.0016  pbx → bob     CANCEL sip:1002@10.0.2.12:5060;ob     CSeq 19950 CANCEL   Reason: Q.850;cause=127
5.0018  bob → pbx     200 OK                                CSeq 19950 CANCEL
5.0019  bob → pbx     487 Request Terminated                CSeq 19950 INVITE
5.0019  pbx → bob     ACK                                   CSeq 19950 ACK
```

(The 401 challenge and bob's `100 Trying` are trimmed; they're the same as in Part 1.)

**Predict:** the CANCEL has the same CSeq *number* as the INVITE it cancels. Why does it need its own
`200 OK`, separate from the INVITE's final response?

**Task 2.** Find the final response alice's INVITE got after she canceled it, and write its three-digit
code into `/root/answers/cancel-final` on `alice`. Look for the line whose CSeq method is `INVITE`, not
`CANCEL`. Replace `<code>` with the number:

```bash on:alice
echo <code> > /root/answers/cancel-final
```

### What happened

- **CANCEL points at the INVITE it cancels.** It reuses the INVITE's CSeq number (27929) with its own
  method, `CANCEL`. It also copies the INVITE's Request-URI, Call-ID and top Via branch. That's how the
  PBX knows which INVITE to stop (RFC 3261 §9.1).
- **Two separate answers.** The CANCEL's own `200 OK` has CSeq `27929 CANCEL`: it answers the CANCEL, not
  the INVITE. That's the answer to the Predict: CANCEL is a transaction of its own, and every transaction
  gets a final response. Its `200 OK` says only "your CANCEL arrived".
- **The INVITE got its own final answer.** `487 Request Terminated` (CSeq `27929 INVITE`) ended alice's
  INVITE transaction. Like every non-2xx final answer, it was acknowledged by an ACK with the same CSeq
  number, sent only to the next hop (RFC 3261 §17.1.1.3). Asterisk sent both responses in the same
  instant (5.0013).
- **The PBX repeated it all on bob's leg**, with bob's numbers (19950), 0.6 ms after alice's CANCEL
  arrived.
- **Nothing was ever answered**, so there's no BYE anywhere: no confirmed dialog was set up to end.

The PBX also added a `Reason` header to its CANCEL to bob, saying why it canceled:

<details class="deeper"><summary>Going deeper: the Reason header and Q.850</summary>

`Reason: Q.850;cause=127` carries a cause code from ITU-T (International Telecommunication Union,
Telecommunication Standardization Sector) recommendation Q.850. Q.850 is the numbering the telephone
network's ISDN (Integrated Services Digital Network) signaling uses for why a call ended. RFC 3326
defines the Reason header that carries it in SIP. You'll meet another cause, 17, in Part 3.

</details>

```quiz
question: "Why does alice send CANCEL and not BYE when she hangs up during ringing?"
choices:
  - text: "CANCEL ends the pending INVITE itself; BYE ends a dialog, and before a 2xx there's at most an early one"
    correct: true
    why: "RFC 3261 §15 lets the caller send BYE on an early dialog, but that ends only that early dialog. CANCEL is the request that ends a pending INVITE (§9), and a proxy passes it on to every branch it is still waiting on (§16.10)."
  - text: "BYE is only sent by the called phone"
    why: "Either side of a confirmed dialog can send BYE, and the called side must not send it on an early dialog (RFC 3261 §15)."
  - text: "CANCEL is faster because it skips the PBX"
    why: "CANCEL goes to the same next hop as the INVITE it cancels, here the PBX."
```

```quiz
question: "The CANCEL got `200 OK`. Does that mean the call was canceled?"
choices:
  - text: "No: it only says the CANCEL arrived; the 487 to the INVITE says the call was stopped"
    correct: true
    why: "The two are separate transactions. If bob had answered first, the INVITE would end in 200 OK despite the CANCEL, and alice would have to send BYE."
  - text: "Yes, 200 OK to CANCEL always means the call is gone"
    why: "A CANCEL can race a 200 OK to the INVITE. The INVITE's own final response decides."
  - text: "No: it means bob answered"
    why: "bob's answer would be a 200 OK to the INVITE, with CSeq method INVITE, not CANCEL."
```

## Part 3 — Busy here

### The idea

Now bob is ringing and doesn't want the call. A phone can refuse a call outright with a final error
response. `486 Busy Here` (RFC 3261 §21.4.24) means "this phone won't take the call now". The word *here*
matters: the call might still succeed elsewhere, which is why a separate `600 Busy Everywhere` also
exists.

The phone that refuses still waits for an ACK, since every final answer to an INVITE is acknowledged.

Then the PBX decides what alice hears. bob's refusal doesn't travel to alice. Instead `Dial()` (dial-plan
step 2) ends with the result `DIALSTATUS=BUSY`, and the dial plan carries on from there. In this office
it logs the result (step 3) and hangs up (step 4), and that hang-up is what alice's leg is answered with.

```show
title: bob is busy
text: Step through bob refusing a call with 486 while it rings.
simplifies: The 401 challenge, the 100 Trying responses and the PBX's 180 to alice are left out. Times are seconds from the first message of the capture below.
scene:
  type: ladder
  parties: [alice, pbx, bob]
  from: "this lab's capture on pbx–r1, Asterisk 20 and pjsua"
tables:
  "pbx: dial plan variables":
    columns: [variable, value]
    rows: []
simulate:
  - caption: alice calls bob; bob's phone rings and says so.
    send:
      - {from: alice, to: pbx, label: call 1002 (INVITE), color: "#1c7ed6"}
      - {from: pbx, to: bob, label: call bob (INVITE), time: "0.0021 s", color: "#1c7ed6", at: 0.6}
      - {from: bob, to: pbx, label: it rings (180 Ringing), time: "0.0026 s", color: "#e67700", at: 1.2}
  - caption: bob refuses the call (in this lab, you type call answer 486). His phone sends 486 Busy Here, and the PBX acknowledges it on that leg. Dial() ends with DIALSTATUS BUSY; HANGUPCAUSE 17 is the matching Q.850 cause, "user busy".
    send:
      - {from: bob, to: pbx, label: busy (486 Busy Here), time: "3.7247 s", color: "#c92a2a", pdu: {proto: SIP 486 Busy Here, CSeq: 24889 INVITE}}
      - {from: pbx, to: bob, label: got it (ACK), time: "3.7249 s", color: "#1c7ed6", at: 0.9}
    tables: {"pbx: dial plan variables": {set: [["DIALSTATUS", "BUSY"], ["HANGUPCAUSE", "17"]]}}
  - caption: The dial plan moves on to Hangup(). The PBX answers alice's INVITE from the cause it holds, 17, which Asterisk turns into SIP 486, and she acknowledges.
    send:
      - {from: pbx, to: alice, label: busy (486 Busy Here), time: "3.7252 s", color: "#c92a2a", pdu: {proto: SIP 486 Busy Here, CSeq: 2661 INVITE, Reason: "Q.850;cause=17"}}
      - {from: alice, to: pbx, label: got it (ACK), time: "3.7254 s", color: "#1c7ed6", at: 0.9}
  - caption: Both legs are over. alice got a 486, but it's the PBX's own message, built from the dial plan's result; a different dial plan could have sent her somewhere else.
```

### See it

Call bob, and while his phone rings, refuse the call on bob. `call answer 486` tells pjsua to answer the
ringing call with `486 Busy Here` instead of `200 OK`:

```bash on:alice
phone call 1002
```

```bash on:bob
phone cli "call answer 486"
```

Then read what the dial plan saw. `grep` finds every line in the PBX's log that mentions `DIALSTATUS`, and
`tail -1` keeps only the last one, this call's:

```bash on:pbx
grep DIALSTATUS /var/log/asterisk/messages | tail -1
```

```text
[Dec 16 03:35:33] VERBOSE[218][C-00000003] pbx.c: Executing [1002@office:3] NoOp("PJSIP/1001-00000005", "DIALSTATUS=BUSY") in new stack
```

Read it left to right:

| Piece | Meaning |
|---|---|
| `[Dec 16 03:35:33]` | when it was logged |
| `VERBOSE[218][C-00000003]` | the kind of log line, then Asterisk's own bookkeeping numbers for the thread and the call |
| `pbx.c:` | the part of Asterisk that wrote it, its dial-plan engine |
| `Executing [1002@office:3]` | running step 3 of number 1002 in context `office` |
| `NoOp("PJSIP/1001-00000005", "DIALSTATUS=BUSY")` | on alice's channel, the step that logs the result: `BUSY` |

The capture on the `pbx`–`r1` link (trimmed as before):

```text
0.0008  pbx → alice   100 Trying                            CSeq 2661 INVITE
0.0021  pbx → bob     INVITE sip:1002@10.0.2.12:5060;ob     CSeq 24889 INVITE
0.0026  bob → pbx     180 Ringing                           CSeq 24889 INVITE
0.0028  pbx → alice   180 Ringing                           CSeq 2661 INVITE
3.7247  bob → pbx     486 Busy Here                         CSeq 24889 INVITE
3.7249  pbx → bob     ACK                                   CSeq 24889 ACK
3.7252  pbx → alice   486 Busy Here                         CSeq 2661 INVITE    Reason: Q.850;cause=17
3.7254  alice → pbx   ACK                                   CSeq 2661 ACK
```

**Predict:** alice also receives a `486`. Is it bob's message passed through, or a new one? Which field in
the capture tells you?

**Task 3.** Find the final response *alice* received for this call (not the one bob sent), and write its
code into `/root/answers/busy-final` on `alice`.

### What happened

- **bob's phone refused with a final response**, `486 Busy Here`, and the PBX acknowledged it at once on
  that leg. bob's leg is over.
- **The dial plan learned the result.** `Dial()` returned with `DIALSTATUS=BUSY`, and step 3 logged it.
  Asterisk's Dial documentation lists the possible values: `ANSWER`, `BUSY`, `NOANSWER`, `CANCEL`,
  `CONGESTION`, `CHANUNAVAIL` and a few more.
- **The PBX built alice's answer from a cause code.** Step 4, `Hangup()`, ended alice's channel with cause
  17, "user busy". Asterisk's table of causes maps cause 17 to SIP `486`, and the `Reason: Q.850;cause=17`
  header on alice's 486 says so.
- **Same code, different message.** That answers the Predict: alice's 486 has a different CSeq (2661, not
  24889) and left the PBX 0.3 ms after bob's leg was acknowledged. It's the PBX's own decision.

```quiz
question: "The PBX sent alice the same 486 that bob sent it. Did bob's 486 travel through the PBX to alice?"
choices:
  - text: "No: the PBX ended bob's leg, then built its own response for alice's leg from the dial plan's result"
    correct: true
    why: "A B2BUA never forwards responses across legs. Asterisk mapped BUSY to cause 17 and cause 17 to 486; a different dial plan could have sent alice to voicemail instead."
  - text: "Yes: a PBX forwards every response unchanged"
    why: "That is what a proxy does. Here the Call-ID and CSeq differ on each leg, so the 486 on alice's leg is a new message."
  - text: "No: alice's phone made up the 486 itself"
    why: "alice's phone received it; the capture on the pbx–r1 link shows it leaving the PBX."
```

## Security lens

- A ringing phone reveals that an extension exists and is in use. Scanners send INVITEs to number after
  number and sort them by the answers (`180`, `486`, `404`). The reading `voip-reading-sip-security`
  covers scanning and toll fraud.
- Anyone who can send packets to the PBX can send a CANCEL. But a CANCEL must match an INVITE transaction
  the PBX knows: the Call-ID, tags, CSeq number and top Via branch among them (RFC 3261 §9.2 and
  §17.2.3). A blind attacker has to guess them. On this plain-UDP (User Datagram Protocol) LAN, someone
  who captures the INVITE has them all.
- Watch for a flood of failed calls. `grep DIALSTATUS /var/log/asterisk/messages` on `pbx` shows every
  call's outcome, and a burst of `CHANUNAVAIL` or `BUSY` from one source is worth a look.
- SIP over TLS (Transport Layer Security), in `voip-reading-sip-security`, encrypts the signaling and
  hides the headers an attacker needs to forge a CANCEL.

## Summary

- A real phone rings first. The provisional 180 Ringing says so, and the INVITE stays open until
  someone answers or the attempt ends.
- You made bob's phone ring and saw two INVITE transactions waiting at once, one on each side of the
  PBX.
- Hanging up before the answer sends CANCEL, not BYE, because no confirmed dialog exists yet.
- A CANCEL gets its own 200 OK. The INVITE it stops still needs a final response of its own, 487,
  and that one is acknowledged.
- A phone can refuse a call with 486 Busy Here. The PBX notes the result and the dial plan decides
  what happens next.
- The PBX never passes a response from one leg to the other. What the caller receives is the PBX's
  own message.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Provisional response | an answer in the 100s: still working on it | Requests and responses |
| Final response | the one answer that ends a request | Requests and responses |
| Transaction | one request and all its responses | Transactions and the CSeq header |
| CSeq | the number and method that pair a request with its responses | Transactions and the CSeq header |
| Early dialog | a call still being set up, marked by a tag in a provisional response | Dialogs: when a call exists |
| Confirmed dialog | a call that has been answered | Dialogs: when a call exists |
| Leg | one of the two calls that the PBX holds and joins | The PBX has two legs |
| CANCEL | the request that stops an INVITE still waiting for its answer | Part 2 |
| Channel | Asterisk's name for a leg | Part 1 |
| Dial status | the dial plan's record of how a call attempt ended | Part 3 |
| Cause code | a number from the telephone network that says why a call ended | Part 2; Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-call-flow-ringing-and-cancel
```

## Further consideration

1. A CANCEL and bob's `200 OK` cross on the wire. What does each side end up with, and what must alice
   do next? (RFC 3261 §9 has the answer.)
2. bob's phone sent `486`. What would you change in the PBX's dial plan so a busy bob sends alice to
   carol instead?

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html): provisional and final responses (§8.2.6, §17), dialogs (§12), early and confirmed dialogs (§12.1), CANCEL (§9), BYE on early dialogs (§15), a proxy passing CANCEL on (§16.10), ACK for non-2xx responses (§17.1.1.3), resending a final response until the ACK (§13.3.1.4, §17.2.1), 180 Ringing (§21.1.2), 486 Busy Here (§21.4.24), 487 Request Terminated (§21.4.25) (Concepts, Parts 1–3); June 2002 (Introduction)
- [RFC 3326](https://www.rfc-editor.org/rfc/rfc3326.html): the Reason header and its Q.850 cause (Parts 2, 3)
- H. Schulzrinne, D. Oran and G. Camarillo, ["The Reason Header Field for the Session Initiation Protocol (SIP)", RFC 3326](https://www.rfc-editor.org/rfc/rfc3326.html), December 2002: §1 why Reason exists: a CANCEL for a call answered elsewhere versus one abandoned, missed-call logging (Concepts, Introduction)
- [RFC 3261 §9, §15, §17.2.1 and §21.1.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-9): 100 Trying is never forwarded upstream by a stateful proxy; what CANCEL does, why it suits INVITE, hop-by-hop; a non-2xx final response ends all the INVITE's dialogs, which "makes the use of CANCEL attractive"; 100 Trying within 200 ms "to quench request retransmissions" (Concepts)
- [Asterisk documentation: Dial application](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/Dial/): `DIALSTATUS` values (Part 3)
- [Asterisk documentation: hangup cause mappings](https://docs.asterisk.org/Configuration/Miscellaneous/Hangup-Cause-Mappings/): cause 17 and SIP 486 (Part 3)
- [pjsua source](https://github.com/pjsip/pjproject/tree/master/pjsip-apps/src/pjsua): the phone application, its `--auto-answer` option and `call answer` command (Parts 1, 3)
