# Ring groups: several phones, one number

## Introduction

**Where we are.** This series, *PBX features*, builds the everyday features of an office phone
system, a PBX (private branch exchange). In `voip-pbx-features-voicemail` every phone got a mailbox.
Now one number should reach whoever is free.

**The problem.** Callers don't know who is at their desk. A shared number can ring several phones at
once (a ring group) or try them one after another (a hunt group). When one phone answers, the others
must stop ringing, and the people at those phones should not be told they missed a call.

**Where it came from.** Stopping the other phones uses the Session Initiation Protocol (SIP)
`CANCEL` and its `Reason` header, whose story `voip-call-flow-ringing-and-cancel` tells. For this
lab, one sentence of RFC 3326 (Request for Comments 3326, H. Schulzrinne, D. Oran and G.
Camarillo, December 2002) matters most: a `CANCEL` can mean the call was answered elsewhere or
abandoned, and only the second should look like a missed call
([RFC 3326 §1](https://www.rfc-editor.org/rfc/rfc3326.html#section-1)).

**Where this lab fits.** It is the second of four labs in the pbx-features series of the Internet
Protocol (IP) telephony module, after `voip-pbx-features-voicemail` and before
`voip-pbx-features-call-queue` and `voip-pbx-features-cdr`.

## Before you start

This lab assumes you can read a short dial plan, and know how a ringing phone is told to stop. These
lessons cover that:

- `voip-pbx-features-voicemail`: the dial plan, Dial() and its timeout.
- `voip-call-flow-ringing-and-cancel`: CANCEL and `487 Request Terminated` on a single call.

## Scenario

Every phone now has voicemail. Next the office wants two shared numbers, so a caller doesn't have
to know who is at their desk:

- **2000**, the sales line, rings bob and carol together. Whoever is free picks up.
- **2001**, the support line, tries bob first. It rings carol only if bob doesn't answer.

You'll build both on the office's phone switch, an Asterisk PBX (private branch exchange). You'll
also watch what the phone that *didn't* get the call is told, and why that matters to its user.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001, answers at once (the caller) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002, rings until answered | `10.0.2.12/24`, gateway `10.0.2.1` |
| `carol` | desk phone, extension 1003, rings until answered | `10.0.3.13/24`, gateway `10.0.3.1` |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 → alice; eth3 → bob; eth4 → carol (`.1` in each phone's local area network, LAN) |
| `pbx` | Asterisk 22 PBX | `10.0.10.10/24`, gateway `10.0.10.1` |

bob and carol's phones ring and wait. To pick up, run **bob answers** or **carol answers** from
**Tests**, or on the phone:

```bash on:carol
phone cli "call answer 200"
```

`phone cli "<command>"` passes one command to the phone program's own command line. `call answer
200` answers the ringing call with the Session Initiation Protocol (SIP) response `200 OK`, which
means "picked up".

### What's real here

The PBX is real Asterisk 22, and every SIP message you capture really crossed the links. Two things
stand in for the real world:

- **The phones are programs, not handsets.** Each phone node runs `pjsua`, a command-line phone from
  the open-source pjproject. It has no speaker or microphone; it plays a test sound into its calls.
- **You are the person at the desk.** A real phone rings until someone picks it up. Here bob's and
  carol's phones ring until you run **bob answers** or **carol answers**. The messages that follow
  are the ones a desk phone would send.

The `show` cards in each Part animate the same exchanges; each card says what it leaves out.

## Concepts for this lab

The reading `voip-reading-pbx-trunks-and-numbering` explains PBXs and dial plans in more depth.
Here is the short version this lab uses.

### Ring group and hunt group

A **ring group** (some systems say *simultaneous ring*) is one number that rings several phones at
the same time. The first to answer gets the call. Think of a shop counter bell: everyone hears it,
and whoever is nearest comes.

A **hunt group** rings the phones *in turn*: the first phone for a few seconds, then the next. It's
like knocking on office doors one at a time until someone opens.

Neither needs special hardware. Both are just a few lines in the PBX's **dial plan**, the rule
table that decides what happens to each number dialed.

### One call, several legs

The PBX is a **back-to-back user agent (B2BUA)**. It doesn't pass alice's call through to a phone.
It answers alice's call itself, then places a call of its own to each phone it rings. Each of these
separate calls is a **leg**: one leg alice–pbx, one leg pbx–bob, one leg pbx–carol. When someone
answers, the PBX joins (**bridges**) that leg to alice's.

SIP has its own way to ring several phones at once, without a B2BUA: a **forking** proxy sends one
INVITE down several branches. The rule for the losers is the same as here. Once the proxy
forwards a final response, it must send a CANCEL on every branch still ringing
([Request for Comments (RFC) 3261 §16.7](https://www.rfc-editor.org/rfc/rfc3261.html#section-16.7), step 10).

The RFC warns
that this doesn't guarantee a single answer: two phones can both send 200 OK before the CANCELs
arrive. In this lab each answer reaches the PBX on a leg of its own, and, as below, the PBX
bridges the first and hangs up the rest.

### Dial() with &

`Dial()` is the dial-plan step that places an outgoing call. `Dial(PJSIP/1002&PJSIP/1003,15)` reads
like this:

| Piece | Meaning |
|---|---|
| `PJSIP/1002` | call the phone registered as 1002 (bob) through PJSIP, the SIP stack Asterisk uses |
| `&` | "and also": every device joined by `&` rings at the same time |
| `PJSIP/1003` | carol's phone |
| `15` | give up after 15 seconds without an answer |

The first phone to answer is bridged to the caller, and the others are hung up
([Asterisk docs: Dial](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/Dial/)).
For a phone that is still ringing, "hung up" means a SIP **CANCEL**.

### CANCEL, 487 and Reason

A **CANCEL** asks a phone to stop working on a call invitation (an INVITE) it hasn't answered yet.
The phone replies twice:

1. `200 OK` to the CANCEL: "I got your CANCEL".
2. `487 Request Terminated` to the INVITE: "that call is now over, unanswered" (RFC 3261 §9.2).

The PBX confirms the 487 with an ACK (acknowledgment), as it does for every final answer to an
INVITE.

A CANCEL can also carry a **Reason** header (RFC 3326) that says *why* it was sent. With it, a phone
can tell "the caller gave up" (a missed call) from "someone else answered" (not missed).

That distinction is the example RFC 3326 opens with. It notes that the same request can be issued for many reasons: a CANCEL can be sent
because the call completed on another branch or because it was abandoned before answer. The protocol behaves the same
either way, and the ringing stops. But a phone may log the second as a missed call, which would be
wrong for the first. SIP responses already said why a request failed; Reason does roughly the same
for requests ([RFC 3326 §1](https://www.rfc-editor.org/rfc/rfc3326.html#section-1)).

## Part 1 — Two phones at once

### The idea

Today 2000 doesn't exist, so a call to it goes nowhere. With a ring group, alice's single INVITE
becomes two INVITEs from the PBX, one to bob and one to carol. Both phones ring. When carol
answers, the PBX connects her to alice and cancels the INVITE it sent to bob.

```show
title: One call, two phones ringing
text: Step through alice's call to 2000, answered by carol.
simplifies: The INVITE's digest challenge and the 100 Trying responses are left out.
tables:
  "pbx: legs of alice's call":
    columns: [leg, state]
    rows: []
simulate:
  - caption: "alice dials 2000. The dial plan runs Dial(PJSIP/1002&PJSIP/1003,15), so the PBX sends two INVITEs at once. The table lists the PBX's legs: alice's incoming leg is in state Ring (the call has arrived and is waiting); each outgoing leg is calling (INVITE sent, no reply yet)."
    send:
      - {path: [alice, r1, pbx], label: INVITE 2000, color: "#1c7ed6"}
      - {path: [pbx, r1, bob], label: INVITE, color: "#1c7ed6", at: 0.9}
      - {path: [pbx, r1, carol], label: INVITE, color: "#1c7ed6", at: 0.9}
    tables: {"pbx: legs of alice's call": {set: [["alice–pbx", "Ring"], ["pbx–bob", "calling"], ["pbx–carol", "calling"]]}}
  - caption: Both phones ring and say so with 180 Ringing, so their legs become Ringing. The PBX passes ringing on to alice, so she hears it ring.
    send:
      - {path: [bob, r1, pbx], label: 180 Ringing, color: "#868e96"}
      - {path: [carol, r1, pbx], label: 180 Ringing, color: "#868e96"}
      - {path: [pbx, r1, alice], label: 180 Ringing, color: "#868e96", at: 0.9}
    tables: {"pbx: legs of alice's call": {set: [["pbx–bob", "Ringing"], ["pbx–carol", "Ringing"]]}}
  - caption: carol answers first (200 OK). The PBX confirms with ACK and answers alice's leg too. Both legs are now Up, and the PBX bridges them so alice and carol hear each other.
    send:
      - {path: [carol, r1, pbx], label: 200 OK, color: "#2b8a3e"}
      - {path: [pbx, r1, carol], label: ACK, color: "#1c7ed6", at: 0.9}
      - {path: [pbx, r1, alice], label: 200 OK, color: "#2b8a3e", at: 0.9}
    tables: {"pbx: legs of alice's call": {set: [["alice–pbx", "Up"], ["pbx–carol", "Up"]]}}
  - caption: "bob's phone is still ringing for a call that's already taken, so the PBX cancels its INVITE to him and drops his leg. The end result: two legs, alice–pbx and pbx–carol, bridged into one conversation. Part 2 looks closely at what bob's phone is told."
    send:
      - {path: [pbx, r1, bob], label: CANCEL, color: "#c92a2a"}
    tables: {"pbx: legs of alice's call": {del: ["pbx–bob"]}}
```

### See it

The dial plan lives in `/etc/asterisk/extensions.conf`. Its phones' calls run in the context
`[office]`, the only section in the file, so new lines added at the end belong to it.

**Task 1.** On `pbx`, add the sales line to the dial plan and reload it:

```bash on:pbx
cat >> /etc/asterisk/extensions.conf <<'CONF'

; 2000: ring group, both phones at once for up to 15 s
exten => 2000,1,Dial(PJSIP/1002&PJSIP/1003,15)
 same => n,Hangup()
CONF
asterisk -rx "dialplan reload"
asterisk -rx "dialplan show 2000@office"
```

```vendors
ios-xe:
  cmd: |
    ! Cisco Unified CME: a parallel hunt group (ring group) on pilot number 2000
    voice hunt-group 1 parallel
     pilot 2000
     list 1002,1003
     timeout 15
    show voice hunt-group 1
  doc: https://www.cisco.com/c/en/us/support/docs/unified-communications/unified-communications-manager-express/213925-troubleshoot-hunt-groups-on-cucme.html
```

What each piece does:

| Piece | Meaning |
|---|---|
| `cat >> … <<'CONF'` … `CONF` | append the lines in between to the end of `extensions.conf` |
| `; 2000: …` | a comment; Asterisk ignores lines from `;` on |
| `exten => 2000,1,Dial(…)` | for number `2000`, step (priority) `1`: run `Dial()` as in Concepts |
| ` same => n,Hangup()` | the same number's next step (`n`): hang up, reached when `Dial()` returns without an answer |
| `asterisk -rx "dialplan reload"` | tell the running Asterisk to read `extensions.conf` again; `-rx` runs one command and prints its answer |
| `asterisk -rx "dialplan show 2000@office"` | print number 2000 in context `office`, to check Asterisk read it |

The last command should list both steps of 2000. If it says there is no such extension, the reload
didn't pick up the new lines.

Now call it from alice, and while it rings, ask the PBX what it is doing:

```bash on:alice
phone call 2000
```

```bash on:pbx
asterisk -rx "core show channels concise" | cut -d! -f1,5,6,7
```

Asterisk calls each leg a **channel**. `core show channels concise` prints one line per channel,
with its fields separated by `!`. `cut -d! -f1,5,6,7` keeps four of them: the channel's name, its
state, the dial-plan application it is running, and that application's arguments.

**Predict:** how many channels will the PBX list, and in which states?

### What happened

Three channels, measured in this lab (`channel!state!application!data`):

```text
PJSIP/1001-00000004!Ring!Dial!PJSIP/1002&PJSIP/1003,15
PJSIP/1002-00000005!Ringing!AppDial!(Outgoing Line)
PJSIP/1003-00000006!Ringing!AppDial!(Outgoing Line)
```

Read them one at a time:

- `PJSIP/1001-00000004` is alice's leg: a SIP channel from 1001, with a running number on the end.
  Its state is `Ring` (her call has arrived and is waiting), and it is running `Dial()` with the
  arguments you wrote.
- `PJSIP/1002-…` and `PJSIP/1003-…` are the two legs the PBX placed, one per phone. Both are
  `Ringing`: the phone at the far end is alerting. `AppDial` and `(Outgoing Line)` mark them as legs
  that `Dial()` created.

So one call from alice became three channels on the PBX, as the B2BUA picture in Concepts said.

Now run **carol answers**, then list the channels again. Only alice's and carol's legs are left,
both `Up` and in the same bridge. bob's leg is gone. The PBX log says it in one line:

```text
app_dial.c: PJSIP/1003-00000006 answered PJSIP/1001-00000004
```

That reads "carol's leg answered alice's leg": `app_dial.c` is the part of Asterisk that runs
`Dial()`.

Hang up with **alice hangs up**. If nobody answers in 15 seconds, `Dial()` cancels both INVITEs and
the dial plan goes on to its next step, `Hangup()`. A real office would send the call on to a
shared mailbox instead, as in the voicemail lab.

```quiz
question: "alice calls 2000 and both phones ring. How many SIP dialogs does the PBX try to set up for this one call?"
choices:
  - text: "Three: alice–pbx, pbx–bob and pbx–carol"
    correct: true
    why: "The PBX answers alice's leg itself and places its own call to every device in the Dial() list, each a separate INVITE."
  - text: "One: the PBX forks alice's INVITE, so all three share a dialog"
    why: "A forking proxy would pass one INVITE on to several places, but Asterisk is a B2BUA: its INVITEs to bob and carol are new requests with their own Call-IDs."
  - text: "Two: one to bob and one to carol"
    why: "alice's own call to the PBX is a dialog too; it's the one that ends up bridged to whoever answers."
```

## Part 2 — The phone that lost

### The idea

When carol answers, bob's phone still has an INVITE it hasn't answered. The PBX cancels it. What
bob's phone is told matters: a phone that logs "missed call" every time a colleague answers the
sales line is a phone people learn to ignore.

```show
title: CANCEL to the phone that lost
text: Step through what bob's phone sees once carol has answered.
simplifies: Only the pbx–bob leg is drawn; the other legs carry on as in Part 1.
start:
  ports: {"bob:eth1": {text: ringing, tone: warn}}
simulate:
  - caption: The PBX sends CANCEL for its INVITE to bob. The CANCEL carries the INVITE's sequence number (CSeq 27643) so bob's phone knows which call it means, and Reason headers that say the call was answered elsewhere.
    send:
      - path: [pbx, r1, bob]
        label: CANCEL
        color: "#c92a2a"
        pdu: {proto: SIP CANCEL, CSeq: 27643 CANCEL, Reason (SIP): cause=200 completed elsewhere, Reason (Q.850): cause=26}
        tag: [CSeq, Reason (SIP)]
  - caption: bob's phone confirms the CANCEL with 200 OK, on the CANCEL's own CSeq.
    send:
      - {path: [bob, r1, pbx], label: 200 OK (CANCEL), color: "#2b8a3e", pdu: {proto: SIP 200 OK, CSeq: 27643 CANCEL}}
  - caption: "Then it ends the INVITE itself with a final response, 487, and the PBX confirms that with ACK. The outcome: bob's phone stops ringing and is idle again. Because the Reason said the call was answered elsewhere, it need not log a missed call."
    send:
      - {path: [bob, r1, pbx], label: 487 Request Terminated, color: "#c92a2a", pdu: {proto: SIP 487 Request Terminated, CSeq: 27643 INVITE}}
      - {path: [pbx, r1, bob], label: ACK, color: "#1c7ed6", at: 0.9}
    ports: {"bob:eth1": {text: idle, tone: muted}}
```

```show
title: The whole call, message by message
text: The same ring-group call as a ladder, from alice's INVITE to the CANCEL that stops bob's phone. Watch the two phones on the right.
simplifies: "The digest challenge and the 100 Trying responses are left out. The order of the first steps follows the PBX's channel states and log; the CANCEL and bob's answers are from bob's phone log, CSeq and Reason as printed."
scene:
  type: ladder
  parties: [alice, pbx, bob, carol]
  from: "this lab's run: core show channels, the PBX log and bob's /var/log/phone.log, Asterisk 20"
simulate:
  - caption: "alice dials 2000. The dial plan runs Dial(PJSIP/1002&PJSIP/1003,15): the PBX places two calls of its own, one to each phone."
    send:
      - {from: alice, to: pbx, label: call 2000 (INVITE), color: "#1c7ed6"}
      - {from: pbx, to: bob, label: call (INVITE), color: "#1c7ed6", at: 0.6}
      - {from: pbx, to: carol, label: call (INVITE), color: "#1c7ed6", at: 1.2}
    mark: {pbx: {text: 3 legs, tone: info}}
  - caption: "Both phones ring and say so (180 Ringing). The PBX passes ringing on to alice, so she hears it ring."
    send:
      - {from: bob, to: pbx, label: ringing (180), color: "#868e96"}
      - {from: carol, to: pbx, label: ringing (180), color: "#868e96", at: 0.6}
      - {from: pbx, to: alice, label: ringing (180), color: "#868e96", at: 1.2}
    mark: {bob: {text: Ringing, tone: warn}, carol: {text: Ringing, tone: warn}}
  - caption: "carol answers first. The PBX confirms, answers alice's leg too and bridges the two. Its log says: PJSIP/1003-00000006 answered PJSIP/1001-00000004."
    send:
      - {from: carol, to: pbx, label: answered (200 OK), color: "#2b8a3e"}
      - {from: pbx, to: carol, label: got it (ACK), color: "#1c7ed6", at: 0.6}
      - {from: pbx, to: alice, label: answered (200 OK), color: "#2b8a3e", at: 1.2}
    mark: {carol: {text: Up, tone: ok}}
  - caption: "bob's phone is still ringing, so the PBX asks it to stop (CANCEL). Same CSeq number as the INVITE, 27643, and two Reason headers: the call was taken elsewhere."
    send:
      - from: pbx
        to: bob
        label: stop ringing (CANCEL)
        color: "#c92a2a"
        pdu: {proto: SIP CANCEL, CSeq: 27643 CANCEL, Reason (SIP): "cause=200, Call completed elsewhere", Reason (Q.850): cause=26}
        tag: [CSeq, Reason (SIP)]
  - caption: "bob's phone answers twice in the same millisecond: OK to the CANCEL, then 487 to end the INVITE unanswered. The PBX acknowledges the 487. bob's phone is idle, and need not log a missed call."
    send:
      - {from: bob, to: pbx, label: "ok, stopping (200 OK)", color: "#2b8a3e", pdu: {proto: SIP 200 OK, CSeq: 27643 CANCEL}}
      - {from: bob, to: pbx, label: ended unanswered (487), color: "#c92a2a", at: 0.6, pdu: {proto: SIP 487 Request Terminated, CSeq: 27643 INVITE}}
      - {from: pbx, to: bob, label: got it (ACK), color: "#1c7ed6", at: 1.2}
    mark: {bob: {text: idle, tone: muted}}
```

### See it

Capture on the `bob`–`r1` link with the **SIP** preset, run **alice calls the ring group (2000)**,
then **carol answers**:

```show
title: bob's leg is canceled, live
text: Press ▶ Live, call 2000 from alice and answer on carol. bob's link carries the INVITE, the CANCEL and its answers.
live:
  link: bob:eth1
  filter: SIP
  match: INVITE|180|CANCEL|487|200|ACK
```

bob's phone logs every message it sends and receives in `/var/log/phone.log`. The CANCEL it
received, measured in this lab:

```text
CANCEL sip:1002@10.0.2.12:5060;ob SIP/2.0
From: "Alice" <sip:1001@10.0.10.10>;tag=Kyl-g55FIe49cKRLXNYzjxzmTEHhGiTb
To: <sip:1002@10.0.2.12;ob>
Call-ID: ceivBYAdTzzBqcBIHA1VOjzboTgwmlef
CSeq: 27643 CANCEL
Reason: SIP;cause=200;text="Call completed elsewhere"
Reason: Q.850;cause=26
```

Line by line:

| Line | What it says |
|---|---|
| `CANCEL sip:1002@10.0.2.12:5060;ob SIP/2.0` | the request: CANCEL, addressed to bob's phone at its registered address |
| `From`, `To`, `Call-ID` | copied from the INVITE being canceled, so the phone can match the two |
| `CSeq: 27643 CANCEL` | the command sequence number: the same number as the INVITE, with the method CANCEL |
| `Reason: SIP;cause=200;…` | why, in SIP terms: cause 200, "Call completed elsewhere" |
| `Reason: Q.850;cause=26` | the same reason as an older telephone-network cause code (What happened explains it) |

**Predict:** bob's phone must answer both the CANCEL and the INVITE it cancels. With which status
codes?

**Task 2.** Find the status code bob's phone sent as the final response to the INVITE (CSeq
`… INVITE`) right after this CANCEL, and write it on `bob`:

```bash on:bob
grep -A5 "^SIP/2.0 " /var/log/phone.log | grep -E "^SIP/2.0 |^CSeq" | tail -4
mkdir -p /root/answers; echo <the code> > /root/answers/cancelled-invite
```

- `grep -A5 "^SIP/2.0 " /var/log/phone.log` finds every response in bob's phone log (a response's
  first line starts with `SIP/2.0` and a code) and prints it with the 5 lines after it (`-A5`). In
  this log the `CSeq` header is among those 5 lines.
- `| grep -E "^SIP/2.0 |^CSeq"` keeps only two kinds of line: the response's first line, with its
  code, and its `CSeq`, which says which request it answers.
- `| tail -4` keeps the last four lines: the last two responses bob's phone sent, each followed by
  its `CSeq`. The code you write is the one whose `CSeq` ends in `INVITE`.
- `mkdir -p /root/answers` makes the answers folder if it isn't there. Replace `<the code>` with the
  three-digit code you found; `echo … >` writes it into the file the check reads.

### What happened

bob's phone sent two responses, both within the same millisecond:

1. `200 OK` with `CSeq: 27643 CANCEL`. This confirms the CANCEL.
2. `487 Request Terminated` with `CSeq: 27643 INVITE`. This ends the INVITE, unanswered.

The CSeq method tells the two apart: same number, different request. CANCEL is the one SIP request
that gets an answer of its own *and* makes the request it cancels end with a final response too.
The PBX then sent an ACK for the 487, as for any final response to an INVITE. So the answer for
Task 2 is the code on the `INVITE` line, not the one on the `CANCEL` line.

The two Reason headers give the same reason twice, for two kinds of reader:

- **In SIP terms:** `cause=200` means the call was answered, "Call completed elsewhere" (RFC 3326
  §2).
- **In telephone-network terms:** Q.850 is the International Telecommunication Union (ITU-T)
  Recommendation that lists the cause codes of the older digital phone network, ISDN (Integrated
  Services Digital Network). Its cause 26 is "non-selected user clearing": another phone was chosen.

Phones that read the header don't log a missed call. In this lab, a CANCEL for any other reason (a
`Dial()` that ran out of time, for instance) carried only `Reason: Q.850;cause=0`, and that *is* a
missed call.

```quiz
question: "On bob's link, which two responses follow the CANCEL?"
choices:
  - text: "200 OK for the CANCEL, then 487 Request Terminated for the INVITE"
    correct: true
    why: "The CANCEL gets its own 200 OK; the INVITE it canceled still needs a final response, which is 487 (RFC 3261 §9.2)."
  - text: "Only 487 Request Terminated"
    why: "The CANCEL is a request of its own and is answered with 200 OK; the 487 answers the INVITE."
  - text: "200 OK for the INVITE, then BYE"
    why: "That would answer the call and then hang it up. A canceled INVITE is never answered."
```

```quiz
question: "Why does the PBX put `Reason: SIP;cause=200;text=\"Call completed elsewhere\"` in the CANCEL?"
choices:
  - text: "So bob's phone knows another phone took the call, and doesn't list it as missed"
    correct: true
    why: "The Reason header (RFC 3326) carries why the request ended; cause 200 means it was answered somewhere else."
  - text: "Because bob's phone answered with 200 OK"
    why: "bob's phone never answered the INVITE; the 200 in the header is carol's answer, elsewhere."
  - text: "It is required in every CANCEL"
    why: "The header is optional (RFC 3326). In this lab a Dial() that ran out of time sent `Reason: Q.850;cause=0` instead, and that is a missed call."
```

## Part 3 — One after the other

### The idea

The support line should ring bob first, and carol only if he doesn't pick up. That's two `Dial()`
steps in a row, each ringing one phone with its own timeout.

When a `Dial()` ends, it records how it went in a variable, `DIALSTATUS`. `NOANSWER` means the
phone rang for the whole timeout and nobody picked up. The dial plan then goes on to its next step,
the second `Dial()`.

What if bob *does* answer? Then the call is bridged to him. When that call ends, the caller is hung
up; the dial plan doesn't carry on to carol. (Dial()'s `g` option would change that, but this lab
doesn't use it; see Asterisk docs: Dial.)

```show
title: A hunt group, 6 seconds each
text: Step through a call to 2001 that nobody answers. Each column is a moment of the test call, counted from its start; the clock times are the PBX log's.
simplifies: "The test call was placed on the PBX itself, so the caller is a Local channel, not alice's phone. The PBX's view at 2 s and 8 s comes from core show channels; the log has whole seconds."
scene:
  type: lanes
  lanes: [{bob: bob (1002)}, {carol: carol (1003)}]
  slots: [{t0: 0 s}, {t2: 2 s}, {t6: "03:47:56 (6 s)"}, {t8: 8 s}, {t12: "03:48:02 (12 s)"}]
  from: "this lab's run, Asterisk 20 log and core show channels on pbx"
simulate:
  - caption: "The call to 2001 arrives. Step 1 of the dial plan, Dial(PJSIP/1002,6), rings bob only, for up to 6 seconds."
    pins: {now: t0}
    mark: {bob.t0: {text: ringing, tone: info}}
  - caption: "At 2 s the PBX lists one outgoing leg, bob's, in state Ringing. carol's phone is quiet."
    pins: {now: t2}
    mark: {bob.t2: {text: Ringing, tone: info}, carol.t2: {text: quiet, tone: muted}}
  - caption: "At 6 s: \"Nobody picked up in 6000 ms\". The PBX cancels bob's call with Reason Q.850 cause=0, not \"completed elsewhere\", so his phone may show a missed call. The dial plan moves to step 2."
    pins: {now: t6}
    mark: {bob.t6: {text: "canceled, cause=0", tone: warn}, carol.t6: {text: ringing, tone: info}}
  - caption: "Step 2, Dial(PJSIP/1003,6), rings carol alone. At 8 s her leg is the only one Ringing."
    pins: {now: t8}
    mark: {carol.t8: {text: Ringing, tone: info}}
  - caption: "At 12 s nobody has answered again, so step 3, Hangup(), ends the call: 6 + 6 seconds. The caller heard ringing the whole time."
    pins: {now: t12}
    mark: {carol.t12: {text: no answer, tone: warn}, bob.t12: {text: call over, tone: muted}}
```

### See it

**Task 3.** Add the support line as a hunt group:

```bash on:pbx
cat >> /etc/asterisk/extensions.conf <<'CONF'

; 2001: hunt group, one phone after the other, 6 s each
exten => 2001,1,Dial(PJSIP/1002,6)
 same => n,Dial(PJSIP/1003,6)
 same => n,Hangup()
CONF
asterisk -rx "dialplan reload"
```

This is the same shape as Task 1, with one phone per `Dial()`: step `1` rings bob (`PJSIP/1002`)
for `6` seconds; the next step (`n`) rings carol for 6 seconds; the last step hangs up.

**Predict:** alice calls 2001 and nobody answers. Who rings at 2 seconds, who at 8, and when does
alice's call end?

Run **alice calls the hunt group (2001)**, don't answer, and list the channels twice, a few seconds
apart, or watch the log:

```bash on:pbx
tail -f /var/log/asterisk/messages
```

`tail -f` prints the end of the PBX's log and keeps printing new lines as they arrive. Stop it with
Ctrl+C.

### What happened

Measured in this lab with a test call that nobody answered (the PBX's view at 2 and 8 seconds).
That test call was started on the PBX itself, not from alice's phone, so in the log the caller is a
`Local/2001@office-…` channel instead of `PJSIP/1001`:

```text
2 s   PJSIP/1002-00000007!Ringing!AppDial!(Outgoing Line)
8 s   PJSIP/1003-00000008!Ringing!AppDial!(Outgoing Line)

[03:47:56] app_dial.c: Nobody picked up in 6000 ms
[03:47:56] Executing [2001@office:2] Dial("Local/2001@office-00000000;2", "PJSIP/1003,6")
[03:48:02] app_dial.c: Nobody picked up in 6000 ms
[03:48:02] Executing [2001@office:3] Hangup("Local/2001@office-00000000;2", "")
```

Read it in time order:

1. **0–6 s:** bob rang alone. At 2 s, only his leg (`PJSIP/1002`) is `Ringing`.
2. **At 6 s:** `Nobody picked up in 6000 ms`. The PBX canceled bob's INVITE, with `Reason:
   Q.850;cause=0`, not "completed elsewhere", so his phone may show a missed call. The log's
   `Executing [2001@office:2]` line is the dial plan moving to step 2.
3. **6–12 s:** carol rang alone. At 8 s, only her leg (`PJSIP/1003`) is `Ringing`.
4. **At 12 s:** nobody again, so step 3, `Hangup()`, ended the call: 6 + 6 = 12 seconds in all.

The caller heard ringing throughout, because the PBX kept passing ringing on to her leg. Answer on
carol in the second window and the call is bridged to her, just as in Part 1.

A ring group is quicker for the caller; a hunt group spreads calls by order of preference. Both are
fixed lists: Asterisk doesn't remember who took the last call or who is already on the phone. That
is what the next lab's queue adds.

```quiz
question: "alice calls 2001 and bob answers after 3 seconds. What happens to carol's phone?"
choices:
  - text: "It never rings: the dial plan never reaches the second Dial()"
    correct: true
    why: "Step 1 was answered, so the call is bridged to bob; without the `g` option the caller is hung up when the call ends, so step 2 never runs."
  - text: "It rings at 6 seconds anyway"
    why: "The second Dial() only runs once the first returns without an answer."
  - text: "It rings with bob, as in the ring group"
    why: "2001 dials one device per step; only 2000 lists both with &."
```

## Summary

- A ring group rings several phones at once, and the first to answer gets the call. A hunt group rings them one after the other.
- Both are a few lines in the dial plan. One step can ring several phones at once, and several steps in a row make a hunt.
- The PBX places a separate call to each phone it rings, so one call from alice became three channels on the PBX.
- When one phone answers, the PBX cancels the others. A canceled phone sends 200 OK to the CANCEL and 487 to the INVITE.
- A Reason header on the CANCEL says that the call was answered elsewhere, so the phone does not log a missed call.
- In the hunt group, the CANCEL after a timeout carried no such reason, so the phone may show a missed call.
- Both kinds of group are fixed lists. The PBX does not remember who took the last call or who is busy.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Ring group | One number that rings several phones at the same time | Ring group and hunt group |
| Hunt group | One number that rings phones in turn | Ring group and hunt group |
| Back-to-back user agent (B2BUA) | A device that answers a call itself and places calls of its own | One call, several legs |
| Leg | One of the separate calls that the PBX joins | One call, several legs |
| Bridge | To join two answered legs so that their voice flows between them | One call, several legs |
| Forking | Sending one INVITE down several branches, as a SIP proxy can | One call, several legs |
| CANCEL | The SIP request that stops an unanswered INVITE | CANCEL, 487 and Reason |
| 487 Request Terminated | The final answer to an INVITE that was canceled | CANCEL, 487 and Reason; Part 2 |
| Reason header | The line that says why a request was sent (RFC 3326) | CANCEL, 487 and Reason; Part 2 |
| Channel | Asterisk's record of one leg while it exists | Part 1 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-pbx-features-ring-groups
```

## Security lens

- **A group number widens who can be reached.** A ring group lets an outside caller make several
  phones ring with one call; a flood of calls to 2000 ties up every phone in it. Watch for it with
  `asterisk -rx "core show channels"` (many `AppDial` legs from one caller) and limit calls per
  source at the PBX's edge.
- **Groups leak who works where.** A hunt group answers in a fixed order, so a caller who rings
  repeatedly learns who answers first and when they are away. Don't expose internal extension
  numbers on the public trunk; route outside calls to group numbers only.
- **Missed-call logs as a signal.** A CANCEL that isn't "completed elsewhere" shows as a missed call.
  Bursts of short calls that are canceled before anyone answers ("wangiri", one-ring scams that bait
  a call-back to a premium number) are a known fraud pattern
  ([Europol and Trend Micro, Cyber-Telecom Crime Report 2019](https://eucrim.eu/news/cyber-telecom-crime-report-2019-published)).
- **Spotting them in the log.** Asterisk records why each `Dial()` ended in `DIALSTATUS`: `CANCEL` when the caller hung up before anyone answered ([Asterisk docs: Dial](https://docs.asterisk.org/Asterisk_20_Documentation/API_Documentation/Dialplan_Applications/Dial/)). Logging it, as the `NoOp` on this lab's `_100X` route does, and watching for bursts of short calls ending in `CANCEL` is one way to spot them.

## Further consideration

1. bob is already on a call when 2000 rings. Should his phone ring too? What would the dial plan
   need to know about bob to skip him, and where would it get that from?
2. A hunt group with 6 seconds per phone and five phones keeps a caller ringing for 30 seconds.
   How would you decide between a longer ring group and a shorter hunt?

## Reference

- [Asterisk docs: Dial](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/Dial/): devices joined by `&` ring in parallel, the timeout, the `g` option, `DIALSTATUS` (Parts 1, 3)
- [RFC 3261 §9](https://www.rfc-editor.org/rfc/rfc3261.html#section-9): CANCEL, its 200 OK and the 487 for the INVITE (Part 2)
- [RFC 3326](https://www.rfc-editor.org/rfc/rfc3326.html): the Reason header, SIP and Q.850 causes (Part 2); H. Schulzrinne, D. Oran and G. Camarillo, December 2002, §1 why it exists: a CANCEL for an answered-elsewhere call versus an abandoned one (Concepts, Introduction)
- [RFC 3261 §16.7](https://www.rfc-editor.org/rfc/rfc3261.html#section-16.7): step 10, a forking proxy cancels the other pending branches after a final response, and why that can't rule out two 200 OKs (Concepts)
- [ITU-T Q.850](https://www.itu.int/rec/T-REC-Q.850): cause 26, non-selected user clearing (Part 2)
- [eucrim: Europol and Trend Micro's Cyber-Telecom Crime Report 2019](https://eucrim.eu/news/cyber-telecom-crime-report-2019-published): wangiri call-back fraud (Security lens)
