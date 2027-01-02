# Transfer: REFER and NOTIFY

## Introduction

**Where we are.** This series, *SIP call flow, message by message*, follows a Session Initiation
Protocol (SIP) call through its life. `voip-call-flow-ringing-and-cancel` made a phone ring and
give up, and `voip-call-flow-hold` changed a call in progress with a re-INVITE. The last step is to
hand a call to someone else.

**The problem.** A transfer asks one side of a call to go and call a third party: "please call
carol instead of me". Someone has to place that new call, the person transferring wants to know
whether it worked, and the phone system has to decide whether to obey at all.

**Where it came from.** SIP does it with the REFER request. RFC 3515 (Request for Comments 3515),
by Robert Sparks in April 2003, says the method "was initially motivated by the call-transfer
application". It started as a request named TRANSFER and was then made general as REFER. It replaced
an older idea from an expired draft, BYE/Also, which tied transfers to the processing of BYE.
Separating the two, the RFC says, makes failed transfers easier to recover and the state of each
party clearer ([RFC 3515 §6](https://www.rfc-editor.org/rfc/rfc3515.html#section-6)).

The SIP events framework was later revised in RFC 6665, and RFC 7647, by Robert Sparks and Adam
Roach in September 2015, carried the change over to REFER. That is why a REFER is now answered with
`200` where older systems sent `202` ([RFC 7647 §5](https://www.rfc-editor.org/rfc/rfc7647.html#section-5)).

**Where this lab fits.** It is the last of three labs in the call-flow series of the Internet Protocol (IP) telephony
module, after `voip-call-flow-ringing-and-cancel` and `voip-call-flow-hold`. The same three phones
and PBX (private branch exchange) carry on into the media series, from
`voip-media-codec-negotiation`.

## Before you start

- `voip-call-flow-hold`: re-INVITE in a dialog, the two legs of a call through the PBX (private branch exchange).

## Scenario

alice calls bob, but it's carol she needs. bob wants to hand the call on: press transfer, dial 1003,
hang up, and let carol take it.

The office's PBX was set up with transfers turned off for everyone. You'll
watch it refuse bob's transfer (Part 1). Then you'll allow transfers for bob alone, and follow the new
call's progress as the PBX reports it back to bob (Part 2).

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua), answers at once | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua), rings until answered | `10.0.2.12/24`, gateway `10.0.2.1` |
| `carol` | desk phone, extension 1003 (pjsua), answers at once | `10.0.3.13/24`, gateway `10.0.3.1` |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 → alice; eth3 → bob; eth4 → carol |
| `pbx` | Asterisk 20 PBX | `10.0.10.10/24`, gateway `10.0.10.1` |

To keep the tasks short, bob places the call to alice (her phone answers at once) and then transfers
her. Which phone dialed first doesn't change the transfer.

### What's real here

The SIP (Session Initiation Protocol) messages are real, and Asterisk is the PBX software many offices
run. What stands in for the real world:

- **The phones are programs.** Each phone node runs `pjsua`, a command-line phone from the open-source
  pjproject, with no handset. alice and carol answer every call by themselves.
- **Transfer is a command.** On a desk phone bob would press a transfer key and dial; here you type
  `phone cli "call transfer sip:1003@10.0.10.10"`. The phone then sends what a desk phone would.
- **Everything runs on one computer**, so the whole transfer takes milliseconds.

The `show` cards animate the same exchanges, and each lists what it leaves out.

### Your tools

`phone cli "call transfer sip:1003@10.0.10.10"` on a phone transfers its current call to carol. `phone
cli` passes one command to pjsua's own command line; `call transfer` takes the address to send the call
to. `phone call 1001` calls alice and `phone hangup` hangs up.

Capture on the `bob`–`r1` link with the **SIP** preset. Task 1 writes an answer into
`/root/answers/refer-refused` on `bob`; Task 2 changes the PBX.

## Concepts for this lab

The reading `voip-reading-sip-call-flow` covers the call flow; this lab adds the two requests a transfer
uses.

### REFER: "go and call this address"

A transfer is bob saying to the other side: "please call carol instead of me". SIP has a request for
exactly that, **REFER**. It's defined in RFC 3515 (Request for Comments 3515), an extension to SIP.

REFER asks the receiver to send a request of its own to an address. The address is a URI (uniform
resource identifier), carried in the **Refer-To** header.

For a transfer, bob sends REFER inside his call with `Refer-To: sip:1003@10.0.10.10`: "connect the other
side of this call to carol". RFC 5589 describes how REFER is used for transfers and names the three
roles: bob is the *transferor*, alice the *transferee*, carol the *transfer target*.

Handing the call on without first talking to carol is a **blind** (unattended) transfer.

**Why a PBX may say no.** A REFER asks the receiver to send a request on someone else's say-so, and
the Refer-To can hold any kind of URI, not only a phone address. RFC 3515 therefore asks the
receiver to get authorization before acting on it.

For call transfer it allows that authorization to be given ahead of time, as policy: a properly
authenticated REFER inside an existing dialog, to a SIP or telephone address, may be accepted
without asking anyone ([RFC 3515 §5.2](https://www.rfc-editor.org/rfc/rfc3515.html#section-5.2)). A
PBX setting that allows or refuses transfers per phone is that policy, and Part 1 starts with it set
to refuse.

### Getting progress reports: a subscription and NOTIFY

bob wants to know whether the transfer worked. So an accepted REFER comes with a promise to report back.

When the receiver accepts the REFER (`202 Accepted`), it also sets up a **subscription** to the `refer`
event (RFC 3515 §2.4.4, using the event framework of RFC 6665). A subscription is like asking a courier
for tracking updates: you get a message at each step until the parcel arrives.

Each update is a **NOTIFY** request. Its body is a **sipfrag** (`message/sipfrag`, RFC 3420): a fragment
of a SIP message, here just the status line of the latest response the new call got, such as
`SIP/2.0 180 Ringing`. The last NOTIFY is marked `Subscription-State: terminated`: no more updates.

The 202 response is now on its way out. Under RFC 7647, an element accepting a REFER must answer
200, not 202, and must treat a 202 it receives as a 200 ([RFC 7647
§5](https://www.rfc-editor.org/rfc/rfc7647.html#section-5)). Implementations may still send 202, as
this lab's PBX does, so expect to see either in captures.

### A transfer through a B2BUA

alice's and bob's legs both end at the PBX, a B2BUA (back-to-back user agent): it ends each phone's call
itself and joins them. So bob's REFER goes to the PBX, not to alice, and the PBX does the work. It places
a new call to carol and joins alice's leg to it. alice's phone needn't know a transfer happened at all.

## Part 1 — A transfer the PBX refuses

### The idea

A PBX doesn't have to carry out a REFER. A phone that can transfer can make the PBX call anywhere the
dial plan reaches, so some offices allow transfers only for some phones.

Asterisk's switch for this is `allow_transfer`. It's set on the *endpoint*, the PBX's record of one phone
(in Asterisk's res_pjsip configuration, `/etc/asterisk/pjsip.conf`). Here every phone inherits
`allow_transfer=no` from a shared template called `phone`.

```show
title: bob tries to transfer, and the PBX says no
text: Step through a REFER the PBX turns down.
simplifies: The call between bob and alice is already up; its setup is left out.
scene:
  type: ladder
  parties: [bob, pbx]
  from: "this lab's capture on bob–r1, Asterisk 20 and pjsua"
tables:
  "bob's call":
    columns: [leg, state]
    rows: [["alice–pbx", "Up"], ["pbx–bob", "Up"]]
simulate:
  - caption: bob presses transfer and dials 1003. His phone asks the PBX to transfer the call (a REFER), inside his call to the PBX, naming carol in Refer-To.
    send:
      - from: bob
        to: pbx
        label: transfer to 1003 (REFER)
        color: "#1c7ed6"
        pdu: {proto: SIP REFER, Request-URI: "sip:10.0.10.10:5060", CSeq: 29113 REFER, Refer-To: "sip:1003@10.0.10.10", Referred-By: "Bob <sip:1002@10.0.10.10>"}
        tag: [Refer-To]
  - caption: Transfers are off for bob's endpoint, so the PBX refuses the REFER with a final error, 603 Decline. Nothing is sent to carol. Both legs stay Up; the call itself carries on untouched.
    send:
      - {from: pbx, to: bob, label: refused (603 Decline), color: "#c92a2a", pdu: {proto: SIP 603 Decline, CSeq: 29113 REFER}}
```

### See it

Capture on the `bob`–`r1` link with the **SIP** preset. Call alice from bob, then transfer:

```show
title: A REFER, live
text: Press ▶ Live, call 1001 from bob, then transfer to 1003. Watch for the REFER and its answer.
live:
  link: bob:eth1
  filter: udp port 5060
  match: REFER|NOTIFY|202|603|INVITE|200
```

```bash on:bob
phone call 1001
```

```bash on:bob
phone cli "call transfer sip:1003@10.0.10.10"
```

The capture, one line per message: the time, who sent it, the message and its CSeq, and for the REFER
its two transfer headers:

```text
0.0011  bob → pbx   INVITE sip:1001@10.0.10.10   CSeq 29112 INVITE
0.0025  pbx → bob   100 Trying                   CSeq 29112 INVITE
0.0726  pbx → bob   200 OK                       CSeq 29112 INVITE
0.0728  bob → pbx   ACK                          CSeq 29112 ACK
3.9828  bob → pbx   REFER sip:10.0.10.10:5060    CSeq 29113 REFER    Refer-To: sip:1003@10.0.10.10
                                                                    Referred-By: Bob <sip:1002@10.0.10.10>
3.9830  pbx → bob   603 Decline                  CSeq 29113 REFER
```

(The 401 challenge to bob's first INVITE is trimmed.)

**Predict:** the PBX refused the REFER. Will bob and alice still be connected afterwards?

**Task 1.** Write the three-digit code of the PBX's response to bob's REFER into
`/root/answers/refer-refused` on `bob`. Replace `<code>` with the number:

```bash on:bob
echo <code> > /root/answers/refer-refused
```

Hang up (`phone hangup` on bob).

### What happened

- **REFER is a request inside the call.** It went to the PBX's Contact (`sip:10.0.10.10:5060`), like a
  re-INVITE, with the call's next CSeq number (29113) and method `REFER`. `Refer-To` names carol;
  `Referred-By` (RFC 3892) names who asked.
- **The PBX said no in 0.2 ms** (3.9828 to 3.9830), with `603 Decline`. RFC 3261 §21.6.2 defines 603 as
  the callee saying it "does not wish to participate". Asterisk refuses the REFER before doing anything
  else when the endpoint's `allow_transfer` is false. `asterisk -rx "pjsip show endpoint 1002"` on `pbx`
  shows the value bob's endpoint inherited.
- **The call carried on.** That answers the Predict. No BYE, no new INVITE: bob and alice were still
  connected until bob hung up.

```quiz
question: "The PBX refused bob's REFER. What happened to the call between alice and bob?"
choices:
  - text: "Nothing: the REFER was its own transaction, and its failure left the dialog as it was"
    correct: true
    why: "A refused request inside a dialog doesn't end the dialog. bob and alice are still connected until one sends BYE."
  - text: "The PBX hung up both legs"
    why: "The capture shows no BYE after the error response."
  - text: "The call moved to carol anyway"
    why: "Nothing was sent to carol; the PBX refused before placing any call."
```

## Part 2 — Allowing it, and following the new call

### The idea

Once the PBX accepts a REFER, it answers `202 Accepted`. That means "I'll try", not "it worked".

Then it calls carol and keeps bob informed. It sends a NOTIFY for each step of the new call, each carrying
the status line from carol's leg in a sipfrag body. bob's phone hangs up its own leg when the last NOTIFY
says `200 OK`: carol answered, and bob's job is done.

```show
title: A blind transfer that works
text: Step through the accepted REFER, the new call to carol and the NOTIFY reports to bob.
simplifies: carol's 100 Trying, the ACK on carol's leg and the PBX's 200 OK to bob's BYE are left out. The real capture is on two links, so the order of carol's call against the NOTIFYs is drawn, not measured. Subscription-State is shortened to Sub-State.
scene:
  type: ladder
  parties: [bob, pbx, alice, carol]
  from: "this lab's capture on bob–r1 and carol–r1, Asterisk 20 and pjsua"
start:
  mark: {alice: {text: talking to bob, tone: info}}
tables:
  "refer subscription (bob)":
    columns: ["update says (NOTIFY body)", "reports (Sub-State)"]
    rows: []
simulate:
  - caption: bob sends the same REFER. This time the PBX accepts it with 202 Accepted, which also signs bob up for progress reports on the transfer (a subscription to the refer event).
    send:
      - {from: bob, to: pbx, label: transfer to 1003 (REFER), color: "#1c7ed6", pdu: {proto: SIP REFER, CSeq: 11963 REFER, Refer-To: "sip:1003@10.0.10.10"}}
      - {from: pbx, to: bob, label: will do (202 Accepted), color: "#2b8a3e", at: 0.9, pdu: {proto: SIP 202 Accepted, CSeq: 11963 REFER}}
  - caption: The first progress report (NOTIFY) tells bob the job has started. Its body is the status line SIP/2.0 100 Trying; the subscription is active. bob's phone answers each NOTIFY with 200 OK.
    send:
      - {from: pbx, to: bob, label: "update: trying (NOTIFY)", color: "#7048e8", pdu: {proto: SIP NOTIFY, CSeq: 3895 NOTIFY, Event: refer, Sub-State: "active;expires=599", body: "SIP/2.0 100 Trying"}}
      - {from: bob, to: pbx, label: got it (200 OK), color: "#2b8a3e", at: 0.9}
    tables: {"refer subscription (bob)": {set: [["SIP/2.0 100 Trying", "active"]]}}
  - caption: The PBX places a new call to carol, with its own Call-ID. Her phone answers at once (a ringing phone would add a NOTIFY with 180 Ringing here).
    send:
      - {from: pbx, to: carol, label: call carol (INVITE), color: "#1c7ed6", pdu: {proto: SIP INVITE, Request-URI: "sip:1003@10.0.3.13:5060;ob", CSeq: 3665 INVITE}}
      - {from: carol, to: pbx, label: answered (200 OK), color: "#2b8a3e", at: 0.9}
  - caption: The last NOTIFY carries carol's 200 OK and ends the subscription. bob's phone, done, hangs up its leg. alice is now talking to carol, and her phone never saw a transfer.
    send:
      - {from: pbx, to: bob, label: "update: carol answered (NOTIFY)", color: "#7048e8", pdu: {proto: SIP NOTIFY, CSeq: 3896 NOTIFY, Sub-State: "terminated;reason=noresource", body: "SIP/2.0 200 OK"}}
      - {from: bob, to: pbx, label: hang up (BYE), color: "#c92a2a", at: 0.9, pdu: {proto: SIP BYE, CSeq: 11964 BYE}}
    tables: {"refer subscription (bob)": {set: [["SIP/2.0 200 OK", "terminated"]]}}
    mark: {alice: {text: talking to carol, tone: ok}}
```

### See it

**Task 2.** Allow transfers for bob's phone only. Give his endpoint its own `allow_transfer=yes` (a
setting on the endpoint itself overrides the template's), then reload the PBX's SIP stack:

```bash on:pbx
sed -i '/^\[1002\](phone)/a allow_transfer=yes' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "pjsip show endpoint 1002" | grep allow_transfer
```

| Part | Meaning |
|---|---|
| `sed -i` | edit the file in place |
| `/^\[1002\](phone)/` | find the line that starts with `[1002](phone)`: bob's endpoint section, built from the `phone` template (the `\[` and `\]` stop `sed` reading the brackets as special) |
| `a allow_transfer=yes` | append this line right after it, inside bob's section |
| `module reload res_pjsip.so` | make Asterisk's SIP module read `pjsip.conf` again, without a restart |
| `pjsip show endpoint 1002 \| grep allow_transfer` | show bob's endpoint and keep only the `allow_transfer` line, to confirm the change |

Keep the capture on the `bob`–`r1` link, add one on the `carol`–`r1` link, and transfer again:

```bash on:bob
phone call 1001
```

```bash on:bob
phone cli "call transfer sip:1003@10.0.10.10"
```

On the `bob`–`r1` link (after bob's call to alice was set up, as in Part 1):

```text
4.0002  bob → pbx   REFER sip:10.0.10.10:5060           CSeq 11963 REFER
4.0004  pbx → bob   202 Accepted                        CSeq 11963 REFER
4.0034  pbx → bob   NOTIFY sip:1002@10.0.2.12:5060;ob   CSeq 3895 NOTIFY   Event: refer
                                                                           Subscription-State: active;expires=599
                                                                           body: SIP/2.0 100 Trying
4.0035  bob → pbx   200 OK                              CSeq 3895 NOTIFY
4.0035  pbx → bob   NOTIFY sip:1002@10.0.2.12:5060;ob   CSeq 3896 NOTIFY   Event: refer
                                                                           Subscription-State: terminated;reason=noresource
                                                                           body: SIP/2.0 200 OK
4.0036  bob → pbx   200 OK                              CSeq 3896 NOTIFY
4.0037  bob → pbx   BYE sip:10.0.10.10:5060             CSeq 11964 BYE
4.0038  pbx → bob   200 OK                              CSeq 11964 BYE
```

Each NOTIFY has `Content-Type: message/sipfrag;version=2.0`. Read the three extra lines on each NOTIFY:

| Line | Meaning |
|---|---|
| `Event: refer` | this NOTIFY reports on a REFER |
| `Subscription-State: active;expires=599` | more updates will follow; the subscription lasts up to 599 more seconds |
| `Subscription-State: terminated;reason=noresource` | this is the last update; `reason` is one of the reason codes RFC 6665 defines |
| `body: SIP/2.0 …` | the sipfrag: the latest status line from the new call |

Note the NOTIFYs have their own CSeq numbers (3895, 3896). They are requests from the PBX to bob, so they
count on the PBX's side of the dialog: each side numbers its own requests (RFC 3261 §12.2.1.1).

On the `carol`–`r1` link, a brand new call from the PBX:

```text
0.0000  pbx → carol   INVITE sip:1003@10.0.3.13:5060;ob   CSeq 3665 INVITE
0.0005  carol → pbx   100 Trying                          CSeq 3665 INVITE
0.0007  carol → pbx   200 OK                              CSeq 3665 INVITE
0.0009  pbx → carol   ACK                                 CSeq 3665 ACK
```

bob's phone logs the subscription as it goes (`grep "transfer status" /var/log/phone.log` on bob):

```text
transfer status=100 (Accepted)
transfer status=100 (Trying)
transfer status=200 (OK) [final]
```

Now the PBX's calls: alice and carol are joined, and bob's leg is gone.

```bash on:pbx
asterisk -rx "core show channels"
```

```text
Channel                          Location          State   Application(Data)
PJSIP/1001-00000015              1003@office:2     Up      Dial(PJSIP/1003,20)
PJSIP/1003-00000016              (None)            Up      AppDial((Outgoing Line))
2 active channels
```

Asterisk calls each leg a *channel*. `PJSIP/1001-…` is alice's: the SIP driver, her endpoint `1001`, and a
running number. Its Location `1003@office:2` means number 1003, dial-plan context `office`, step 2, the
step that runs `Dial()`. `PJSIP/1003-…` is carol's leg, the outgoing line that `Dial()` opened. Both are
`Up`: answered.

**Predict:** did anything cross the `alice`–`r1` link during the transfer?

### What happened

- **202, then the work.** The PBX accepted the REFER at once and reported in two NOTIFYs, 3 ms later
  (4.0004 to 4.0034). First `100 Trying` while the subscription was `active`, then carol's `200 OK` with
  `Subscription-State: terminated`. Each NOTIFY is a request from the PBX to bob, inside bob's call, and
  bob's phone answered each with `200 OK` (RFC 3515 §2.4.4).
- **bob's phone hung up its own leg** with BYE as soon as the final NOTIFY said `200 OK`. pjsua's log
  shows it read the sipfrags: status 100, then `200 (OK) [final]`.
- **The PBX ran alice's channel through the dial plan again.** alice's channel now sits at `1003@office`
  in `Dial(PJSIP/1003,20)`. Asterisk treated the Refer-To number as an extension in the transferor's
  context and dialed it for alice: a new call to carol with its own Call-ID.
- **Nothing reached alice.** That answers the Predict. A capture on the `alice`–`r1` link shows only the
  original call's INVITE: her leg stayed up and was simply joined to carol's. That's the B2BUA at work.
  Through a proxy, alice's phone would have received the REFER and called carol itself.

```quiz
question: "bob's REFER got `202 Accepted`. What does that tell bob?"
choices:
  - text: "The PBX will try to call carol and report back; it says nothing yet about whether that works"
    correct: true
    why: "202 only accepts the job. The NOTIFY bodies carry the new call's real progress, ending with 200 OK when carol answers."
  - text: "carol has answered"
    why: "That comes later, in the last NOTIFY's sipfrag body."
  - text: "The call has been moved and bob can forget it"
    why: "bob's phone waited for the final NOTIFY before hanging up its leg."
```

```quiz
question: "What is in the body of each NOTIFY the PBX sent to bob?"
choices:
  - text: "The status line of the latest response the new call to carol received"
    correct: true
    why: "That's a message/sipfrag body (RFC 3420): a fragment of a SIP message, here just its first line."
  - text: "A copy of carol's whole INVITE"
    why: "A sipfrag may carry headers too, but the PBX sends only the status line."
  - text: "carol's SDP"
    why: "The media is negotiated on carol's own leg; bob doesn't need it."
```

## Security lens

- A transfer makes the PBX place a call to any number the transferor names. If outside numbers are
  reachable, a phone allowed to transfer can send a caller to an expensive destination. That's a known
  toll-fraud pattern (`voip-reading-sip-security`).
- Asterisk checks a REFER against the endpoint's rights, as you saw. Keep `allow_transfer` on only for the
  phones that need it, and limit what the transfer's dial-plan context can reach.
- `grep -i refer /var/log/phone.log` on a phone, or `pjsip set logger on` on `pbx`, shows every transfer
  request and who sent it.

## Summary

- A transfer is a request: REFER asks the other side to place a call to the address it names.
- A PBX may refuse. You saw the refusal end only the REFER, while the call itself carried on.
- Whether a phone may transfer is a policy, and you allowed it for one phone only.
- Accepting a REFER means "I'll try". The result comes in NOTIFY requests, each with the latest
  status line of the new call.
- The transferring phone hangs up its own leg when the last report says that the new call was
  answered.
- Through a PBX, the transferred phone sees nothing. The PBX places the new call and joins the
  waiting leg to it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| REFER | the request that asks the receiver to send a request to another address | REFER: "go and call this address" |
| Refer-To | the header that names that address | REFER: "go and call this address" |
| Transferor, transferee, transfer target | who hands the call on, who is moved, and who receives them | REFER: "go and call this address" |
| Blind transfer | a transfer made without first talking to the target | REFER: "go and call this address" |
| Subscription | the agreement to receive updates about an event | Getting progress reports |
| NOTIFY | the request that carries one update | Getting progress reports; Part 2 |
| Sipfrag | a fragment of a SIP message, used as the body of an update | Getting progress reports |
| Decline | the 603 answer that refuses the request | Part 1 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-call-flow-transfer
```

## Further consideration

1. In an *attended* transfer bob first calls carol, talks to her, then joins the two calls. Which header
   in the REFER tells the PBX which of bob's two calls to replace (RFC 3891)?
2. The PBX handled the REFER itself. If alice and bob were connected through a proxy instead (the
   Kamailio lab), who would receive the REFER, and who would call carol?

## Reference

- [RFC 3515](https://www.rfc-editor.org/rfc/rfc3515.html): REFER, Refer-To (§2.1), 202 Accepted (§2.4.2), the implicit subscription and NOTIFY (§2.4.4) (Concepts, Parts 1, 2)
- R. Sparks, ["The Session Initiation Protocol (SIP) Refer Method", RFC 3515](https://www.rfc-editor.org/rfc/rfc3515.html), April 2003: §5.2 authorization before acting on a REFER, and pre-provided policy for call transfer; §6 historic material: TRANSFER, then REFER, replacing BYE/Also (Concepts, Introduction)
- R. Sparks and A. B. Roach, ["Clarifications for the Use of REFER with RFC 6665", RFC 7647](https://www.rfc-editor.org/rfc/rfc7647.html), September 2015: §5 the 202 response to REFER is deprecated; send 200 and treat 202 as 200 (Concepts, Introduction)
- [RFC 3892](https://www.rfc-editor.org/rfc/rfc3892.html): the Referred-By header (Part 1)
- [RFC 3420](https://www.rfc-editor.org/rfc/rfc3420.html): the `message/sipfrag` body (Part 2)
- [RFC 5589](https://www.rfc-editor.org/rfc/rfc5589.html): SIP call control: transfer, roles and the blind transfer flow (Concepts, Part 2)
- [RFC 6665](https://www.rfc-editor.org/rfc/rfc6665.html): SIP events, subscriptions, Subscription-State and its reason codes (Part 2)
- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html): each side's own CSeq numbers in a dialog (§12.2.1.1, Part 2), 603 Decline (§21.6.2, Part 1)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `allow_transfer` on an endpoint (Parts 1, 2)
