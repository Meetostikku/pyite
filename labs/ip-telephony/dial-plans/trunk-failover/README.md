# Trunk failover: when a carrier says no, or nothing

## Introduction

**Where we are.** This series, *Dial plans, E.164, trunk failover and caller identity*, follows an
office PBX (private branch exchange) with trunks to two carriers. In `voip-dial-plans-e164` every
outside call learned to leave as an E.164 number, the international form with a `+`.

**The problem.** A trunk can fail two ways. The carrier can say no: it has no room for another
call, and answers at once with an error. Or it can say nothing at all, and the caller hears silence
while the PBX waits and resends. An office with two carriers wants the second one tried in both
cases, and wants to know a trunk is dead before a caller finds out.

**Where it came from.** Trying the next server when one fails is part of the Session Initiation
Protocol (SIP) itself. J. Rosenberg and H. Schulzrinne wrote RFC 3263 (Request for Comments 3263), on
finding and trying a domain's SIP servers, in June 2002
([RFC 3263](https://www.rfc-editor.org/rfc/rfc3263.html)). Its §2 makes high availability the job of
the sender, which detects a failure and moves on; the Concepts section shows what counts as one.

**Where this lab fits.** It is the second of three labs in the dial-plans series of the Internet
Protocol (IP) telephony module, after `voip-dial-plans-e164` and before `voip-dial-plans-caller-id`.

## Before you start

- `voip-dial-plans-e164`: the two trunks and the E.164 rewrites, which this lab starts from.
- `voip-reading-pbx-trunks-and-numbering` explains private branch exchanges (PBXs), trunks and dial plans in more depth.

The commands you'll use most, all on `pbx`:

```text
grep DIALSTATUS /var/log/asterisk/messages | tail -n 3      how the last calls ended (on pbx)
asterisk -rx "pjsip show contacts"                          the trunks' contacts and their status
asterisk -rx "module reload res_pjsip.so"                   reread pjsip.conf
```

- `asterisk -rx "<command>"` runs one command in the running Asterisk and prints its answer.
- `/var/log/asterisk/messages` is the PBX's log. Every route in this lab writes a
  `DIALSTATUS=` line there after each attempt, so `grep DIALSTATUS` finds them and `tail -n 3` keeps
  the last three.

Task 2 asks you to write a value into a file on `pbx`, under `/root/answers/`.

## Scenario

Every outside call now leaves the PBX as an E.164 number, and UK (United
Kingdom) calls go to carrier-a. But the office bought only **one voice channel** from carrier-a. A
channel is room for one call at a time, so a second UK call at the same moment is refused. And one
day carrier-a's SIP (Session Initiation Protocol) edge will stop answering altogether.

carrier-b takes UK numbers too. In this lab you:

1. make the dial plan fall back to carrier-b when carrier-a refuses a call;
2. see what the PBX sees when carrier-a says nothing at all;
3. let the PBX watch its trunks, so a dead one costs nobody a wait.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, 1002 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |
| `pbx` | the office's Asterisk 20 | `10.0.10.10/24`, gateway `10.0.10.1` |
| `r1` | the office router (FRR) | eth1 → pbx, eth2 → alice, eth3 → bob, eth4 → carrier-a, eth5 → carrier-b |
| `carrier-a` | UK carrier, one channel for the office | `198.51.100.10/24` |
| `carrier-b` | international carrier, also takes `+44` | `203.0.113.10/24` |

### What's real here

The PBX, the SIP messages and the timers are real: Asterisk and the phones
(pjsua, a command-line SIP phone) behave as they would in an office. The carriers are stand-ins.
Each is another Asterisk in a container, not a telephone network.

- carrier-a's **one-channel limit** is a few lines of its own dial plan: it counts the office's
  calls in progress and refuses one too many. A real carrier enforces this in its own systems.
- The **outage** in Part 2 is a firewall rule (nftables, Linux's packet filter) on carrier-a that
  drops every SIP packet for 60 seconds. A real outage might be a hung server or a cut link; to
  the PBX they look the same: silence.
- The **Two UK calls at once** test places both calls from the PBX itself (Asterisk's `Local/`
  channels), so you don't need two people dialing. That's why its log lines name `Local/…`
  instead of a phone.

## Concepts for this lab

### How a route ends: DIALSTATUS

In the dial plan, the `Dial()` application places a call. `Dial(PJSIP/+442079460123@carrier-a,30)`
means: call this number through the trunk endpoint `carrier-a`, and give up after 30 seconds.

If nobody answers, `Dial()` returns and the dial plan carries on with its next line. Before it does,
Asterisk sets the variable `DIALSTATUS` to say **why** there was no answer. The dial plan can read
`${DIALSTATUS}` on the line after `Dial()` and decide what to do.

The values that matter here, from the Dial documentation, with what this lab measured for each:

| DIALSTATUS | Documented meaning | Measured here when… |
|---|---|---|
| `CONGESTION` | channel or switching congestion | the carrier answered `503 Service Unavailable` (Part 1) |
| `CHANUNAVAIL` | the peer exists but isn't reachable | the carrier answered `404 Not Found` (the E.164 lab), or the trunk was marked unreachable (Part 3) |
| `NOANSWER` | the called party did not answer | nothing came back for the whole Dial timeout (Part 2) |
| `BUSY` | the called party was busy | a phone answered `486 Busy Here` |

Read the last column carefully: a status is a summary. Two quite different failures (a 404 and a dead
trunk) both give `CHANUNAVAIL`, and a silent carrier looks like a person who didn't pick up.

### Failover in the dial plan

There is no special failover feature: the dial plan just tries again. Here is the route you'll use,
then each line explained:

```text
exten => _0[1-9]XXXXXXXXX,1,Set(NUM=+44${EXTEN:1})
 same => n,Dial(PJSIP/${NUM}@carrier-a,30)
 same => n,NoOp(carrier-a: DIALSTATUS=${DIALSTATUS})
 same => n,GotoIf($["${DIALSTATUS}" = "CONGESTION" | "${DIALSTATUS}" = "CHANUNAVAIL"]?backup)
 same => n,Hangup()
 same => n(backup),Dial(PJSIP/${NUM}@carrier-b,30)
 same => n,NoOp(carrier-b: DIALSTATUS=${DIALSTATUS})
 same => n,Hangup()
```

| Line | What it does |
|---|---|
| `exten => _0[1-9]XXXXXXXXX,1,Set(NUM=+44${EXTEN:1})` | For a UK national number (the E.164 lab's pattern), step 1: store the E.164 form in `NUM`. `${EXTEN:1}` is the dialed number without its first `0`. |
| `same => n,Dial(PJSIP/${NUM}@carrier-a,30)` | Next step (`n`): call `NUM` through carrier-a, for up to 30 s. |
| `same => n,NoOp(carrier-a: DIALSTATUS=…)` | `NoOp` does nothing but write its text to the log. This is the line `grep DIALSTATUS` finds. |
| `same => n,GotoIf($[…]?backup)` | If the condition is true, jump to the step named `backup`; if not, go on to the next line. |
| `same => n,Hangup()` | Not a trunk failure: end the call. |
| `same => n(backup),Dial(PJSIP/${NUM}@carrier-b,30)` | The step named `backup`: the same number through carrier-b. |
| the last two lines | Log carrier-b's result and end the call. |

Each step of a route is called a **priority**: `1` is the first, and `n` means "the next one".
`n(backup)` is a next priority that also has a name, so `GotoIf` can jump to it.

The condition is an Asterisk expression inside `$[ … ]`. In it, `=` compares two strings and `|`
means "or". So the `GotoIf` reads: "if `DIALSTATUS` is `CONGESTION`, or it is `CHANUNAVAIL`, go to
`backup`".

The hard part is choosing *which* statuses mean "the trunk failed". `BUSY` means the person is busy.
Trying another carrier just reaches the same busy person, so `BUSY` isn't in the list.

SIP draws a similar line in its own rules. Request for Comments (RFC) 3263, which says how a SIP
client tries a domain's servers one after another, counts as a failure these three things: a 503
response, a transport error, or a transaction that times out with no response at all (Timer B).
After one of those, the client should try the next server ([RFC 3263
§4.3](https://www.rfc-editor.org/rfc/rfc3263.html#section-4.3)).

Its reasoning is that SIP gets high availability by having the element upstream notice the failure
and retry elsewhere ([RFC 3263 §2](https://www.rfc-editor.org/rfc/rfc3263.html#section-2)).

A 404 or a 486 is not on that list: it is an answer, not a failure (this lab's own reading of that
list, not a sourced claim). That is worth remembering when you read the table above.

RFC 3261 says what a 503 asks of the sender: the server is overloaded or in maintenance, and a
client receiving it should try an alternate server. If the 503 carries a Retry-After header, the
client should send that server nothing else for that long
([RFC 3261 §21.5.4](https://www.rfc-editor.org/rfc/rfc3261.html#section-21.5.4)).

### When nothing answers

SIP usually runs over UDP (the User Datagram Protocol), which can lose a packet without telling
anyone. So a SIP client that hears nothing back sends its INVITE again (RFC 3261 §17.1.1.2):

- the first repeat after **T1**, 0.5 s;
- then at doubling intervals: 1 s, 2 s, 4 s and so on (this is **Timer A**);
- it gives up after **Timer B**, 64 × T1 = 32 s.

Normally the far end quickly sends a **provisional response**, a `1xx` such as `100 Trying`, meaning
"got it, working on it". That stops the repeats. And only after one has arrived may the caller send
`CANCEL` to abandon the attempt (§9.1). A silent carrier never sends one, so the PBX can't cancel the
INVITE early. It can only wait.

Why 0.5 s and 32 s? T1 is the RFC's estimate of the round-trip time, 500 ms by default, and nearly
every transaction timer is a multiple of it, so changing T1 scales them all
([RFC 3261 §17.1.1.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-17.1.1.1)). The RFC
says only that 64 × T1 is the time needed to send seven requests over UDP
([RFC 3261 §17.1.1.2](https://www.rfc-editor.org/rfc/rfc3261.html#section-17.1.1.2)); it doesn't say why seven.

What it means for a silent trunk is plain, though: the caller hears nothing until the Dial timeout
or Timer B ends the attempt, whichever comes first.

### Asking a trunk "are you there?"

A SIP `OPTIONS` request asks a server what it supports. For this lab, the useful part is that any
answer at all shows the server is alive (RFC 3261 §11).

In Asterisk, a trunk's address lives in an **aor** section (address of record, AOR): its `contact=`
line says where to send calls. If the aor has `qualify_frequency`, Asterisk sends an OPTIONS to that
contact every `qualify_frequency` seconds. When no answer arrives within `qualify_timeout` (3 s by
default), it marks the contact unavailable.

`pjsip show contacts` shows the result in its status column:

| Status | Means |
|---|---|
| `Avail` | the last OPTIONS was answered; the number after it is the round-trip time in milliseconds |
| `Unavail` | the last OPTIONS went unanswered |
| `NonQual` | nobody asks: the aor has no `qualify_frequency` |

## Part 1 — A carrier that says no

### The idea

carrier-a counts the office's calls in progress (with Asterisk's `GROUP_COUNT()` function, against its
own setting `CHANNELS=1`). A call beyond that one channel gets `503 Service Unavailable`, the answer a
carrier gives when a trunk is full. A 503 is a **final response**: the carrier is alive and is saying
"not now".

Today the PBX's route only knows carrier-a, so the refusal goes straight back to the caller.

### See it

**Predict:** alice is on a call to `020 7946 0123`. bob dials `020 7946 0124`. What does bob get?

```show
title: Two calls, one channel, live
text: Press ▶ Live, then run Two UK calls at once. Watch for the second INVITE's answer.
live:
  link: carrier-a:eth1
  filter: SIP
  match: INVITE|503|200
```

Capture with the **SIP** preset on the `carrier-a`–`r1` link. Call from alice and keep the call up,
then call from bob (`phone` drives each desk phone; `phone call <number>` dials):

```bash on:alice
phone call 02079460123
```

```bash on:bob
phone call 02079460124
```

Hang up on both with `phone hangup`, or run **Two UK calls at once** in **Tests**, which places both
calls from the PBX itself. From a run of this lab:

```text
03:39:28.4098  INVITE sip:+442079460123@198.51.100.10:5060
03:39:28.4103  SIP/2.0 100 Trying
03:39:28.4116  SIP/2.0 200 OK
03:39:29.4126  INVITE sip:+442079460124@198.51.100.10:5060
03:39:29.4128  SIP/2.0 100 Trying
03:39:29.4136  SIP/2.0 503 Service Unavailable
```

Read it in two groups of three lines:

- **First call (03:39:28):** INVITE for `+442079460123`, then `100 Trying`, then `200 OK`. The call is
  up and holds carrier-a's one channel.
- **Second call, one second later:** INVITE for `+442079460124`, `100 Trying`, and then
  `503 Service Unavailable`. From INVITE to 503 took about one millisecond (`.4126` to `.4136`).

The logs agree:

- carrier-a: `carrier-a: all 1 channels in use - refusing +442079460124`.
- The PBX: `Everyone is busy/congested at this time (1:0/1/0)` and `carrier-a: DIALSTATUS=CONGESTION`.

So bob's phone got `503 Service Unavailable`, while carrier-b sat idle.

**Task 1.** Make the national route fall back to carrier-b. In `/etc/asterisk/extensions.conf` on
`pbx`, replace the national route (the `exten => _0[1-9]XXXXXXXXX` line and its `same =>` lines) with
the failover route from **Concepts**. Then reload the dial plan, so Asterisk reads the edited file,
and repeat the two calls:

```bash on:pbx
asterisk -rx "dialplan reload"
```

```vendors
ios-xe:
  cmd: |
    # two dial peers for the same pattern: the lower preference is tried first, the next on failure
    dial-peer voice 10 voip
     destination-pattern 0T
     preference 0
     session target ipv4:198.51.100.10
    dial-peer voice 11 voip
     destination-pattern 0T
     preference 1
     session target ipv4:203.0.113.10
  doc: https://www.cisco.com/c/en/us/support/docs/voice/ip-telephony-voice-over-ip-voip/211306-In-Depth-Explanation-of-Cisco-IOS-and-IO.html
```

### What happened

From a run of this lab after Task 1, the second call in the PBX's log:

```text
Executing [02079460124@office:3] NoOp("Local/02079460124@office-00000003;2", "carrier-a: DIALSTATUS=CONGESTION")
```

| Part of the line | Means |
|---|---|
| `02079460124@office:3` | number dialed, the dial plan context (`office`), and priority 3: the `NoOp` after the first `Dial()` |
| `Local/02079460124@office-00000003;2` | the channel running the route: a `Local/` channel, because the test placed the call from the PBX |
| `carrier-a: DIALSTATUS=CONGESTION` | the NoOp's text: carrier-a's 503 became `CONGESTION` |

Next came the `Dial()` to carrier-b, and `core show channels concise` listed a `PJSIP/carrier-b-…`
channel `Up` next to carrier-a's. Two calls were now up: alice's through carrier-a, bob's through
carrier-b.

The 503 was a final answer from a carrier that was alive and talking. It said "not now" within a
millisecond, so the fallback cost bob nothing.

Be careful what else goes to the backup. In the E.164 lab, carrier-a's `404 Not Found` (a number it
doesn't know) also gave `CHANUNAVAIL`, so this route sends such a number to carrier-b as well. That
is reasonable for two carriers that both reach the whole country, and wrong if the second one is
dearer.

```show
title: A full trunk, and the fallback
text: Step through bob's call while alice holds carrier-a's one channel.
simplifies: The 401 challenges, 100 Trying and the RTP are left out.
tables:
  "carrier-a: office calls":
    columns: [call, channel]
    rows: []
simulate:
  - caption: alice's call goes to carrier-a and takes the office's one channel.
    send:
      - {path: [pbx, r1, carrier-a], label: INVITE +442079460123, color: "#1c7ed6"}
      - {path: [carrier-a, r1, pbx], label: 200 OK, color: "#2b8a3e", at: 1.2}
    tables: {"carrier-a: office calls": {set: [["+442079460123", "1 of 1"]]}}
  - caption: bob's call arrives a second later. carrier-a counts the office's calls, GROUP_COUNT(office), and gets 2, more than its CHANNELS=1, so it refuses the call with 503.
    send:
      - {path: [pbx, r1, carrier-a], label: INVITE +442079460124, color: "#1c7ed6"}
      - path: [carrier-a, r1, pbx]
        label: 503 Service Unavailable
        color: "#c92a2a"
        at: 1.2
        pdu: {proto: SIP 503 Service Unavailable, CSeq: INVITE, Server: PYITE-CARRIER-A}
  - caption: The PBX sets DIALSTATUS=CONGESTION. The GotoIf condition is true, so the route jumps to the step named backup.
    ports: {"pbx:eth1": {text: CONGESTION, tone: warn}}
  - caption: The same E.164 number goes to carrier-b, which answers. bob's call is up through carrier-b, and he never hears the 503.
    send:
      - {path: [pbx, r1, carrier-b], label: INVITE +442079460124, color: "#1c7ed6"}
      - {path: [carrier-b, r1, pbx], label: 200 OK, color: "#2b8a3e", at: 1.2}
```

```quiz
question: "bob calls a colleague who is on the phone, and the carrier answers `486 Busy Here`. With Task 1's route, what happens?"
choices:
  - text: "bob gets the busy answer; the route doesn't try carrier-b"
    correct: true
    why: "486 gives `DIALSTATUS=BUSY`, which the `GotoIf` doesn't list. The person is busy whichever carrier rings them."
  - text: "The PBX tries carrier-b, which rings the colleague again"
    why: "That would happen only if the route failed over on `BUSY` too, which is why it doesn't."
  - text: "The PBX retries carrier-a until the line is free"
    why: "Nothing in the dial plan loops; after the GotoIf the route hangs up."
```

```quiz
question: "Why did the 503 cost bob almost no time, when a dead trunk can cost much more (Part 2)?"
choices:
  - text: "carrier-a answered at once with a final response, so `Dial()` returned at once"
    correct: true
    why: "A 503 ends the INVITE transaction: the PBX knew within a millisecond that carrier-a had refused."
  - text: "The PBX had already marked carrier-a as full"
    why: "The PBX doesn't know carrier-a's channel limit; it found out from the 503."
  - text: "carrier-b was tried at the same time"
    why: "The route tries carrier-b only after carrier-a's `Dial()` has returned."
```

## Part 2 — A carrier that says nothing

### The idea

A carrier whose edge has hung, or whose link is down, sends no answer at all. No 503, no 100 Trying:
nothing. The PBX can't tell "slow" from "dead", so it falls back on SIP's retransmission timers and on
the Dial timeout.

To make carrier-a silent, run **carrier-a goes silent for 60 seconds** in **Tests**. It adds an
nftables rule on carrier-a that drops every SIP packet arriving on UDP port 5060, waits 60 seconds,
and removes the rule.

### See it

**Predict:** within that minute, alice calls `020 7946 0123`. How long until something happens, and
what `DIALSTATUS` does the PBX log?

```show
title: An INVITE into silence, live
text: Press ▶ Live, run carrier-a goes silent for 60 seconds, then call 020 7946 0123 from alice. Count the INVITEs.
live:
  link: carrier-a:eth1
  filter: SIP
  match: INVITE
```

Capture with the **SIP** preset on the `carrier-a`–`r1` link, then run **alice calls 020 7946 0123 and
waits up to 35 seconds**, or call by hand and wait.

**Task 2.** When alice's call has ended, find the `DIALSTATUS` the PBX logged for carrier-a and write
it into `/root/answers/silent-dialstatus` on `pbx`:

```bash on:pbx
grep DIALSTATUS /var/log/asterisk/messages | tail -n 2
```

```bash on:pbx
echo <the DIALSTATUS> > /root/answers/silent-dialstatus
```

### What happened

From a run of this lab, on the `carrier-a`–`r1` link:

```text
03:39:45.1358  INVITE sip:+442079460123@198.51.100.10:5060
03:39:45.6360  INVITE   (again: +0.5 s)
03:39:46.6363  INVITE   (+1 s)
03:39:48.6364  INVITE   (+2 s)
03:39:52.6375  INVITE   (+4 s)
03:40:00.6384  INVITE   (+8 s)
03:40:16.6383  INVITE   (+16 s)
```

Seven copies of one INVITE, each gap twice the one before: 0.5, 1, 2, 4, 8 and 16 seconds. That is
RFC 3261's Timer A, exactly. The last copy left 31.5 s after the first.

The PBX, 30 s after the first INVITE:

```text
[03:40:15] Executing [02079460123@office:3] NoOp("PJSIP/1001-00000008", "carrier-a: DIALSTATUS=NOANSWER")
```

Putting the two together:

- **alice heard nothing for 30 seconds,** then got `603 Decline` from the PBX.
- **The Dial timeout ran out first.** It is 30 s; Timer B would have been 32 s. So `Dial()` gave up
  and reported `NOANSWER`, as if a phone had rung unanswered. (The 16-second retransmission at
  03:40:16 still went out, a second after the PBX had logged the result.)
- **No CANCEL went out.** carrier-a had never sent a provisional response, so there was nothing the
  PBX was allowed to cancel.
- **A stopped carrier looked the same.** With carrier-a's Asterisk stopped instead, carrier-a's kernel
  answered each INVITE with an Internet Control Message Protocol (ICMP) "port unreachable". The PBX
  kept retransmitting anyway, and logged `NOANSWER` after 30 s.

Failing over on `NOANSWER` with a shorter timeout is tempting, and wrong: a person who lets their
phone ring would get rung a second time through carrier-b. The PBX needs to know the trunk is down
*before* it dials. That is Part 3.

```show
title: Thirty seconds of nothing
text: Step through alice's call while carrier-a drops all SIP. Each column is a moment from the capture, counted from the first INVITE.
simplifies: "Times are rounded to 0.1 s (python3 on the capture timestamps); the PBX log has whole seconds, so its 30 s is about 30 s. alice's 401 challenge is left out."
scene:
  type: lanes
  lanes: [{trunk: pbx → carrier-a}, {alice: alice}]
  slots: [{t0: 0 s}, {t05: 0.5 s}, {t15: 1.5 s}, {t35: 3.5 s}, {t75: 7.5 s}, {t155: 15.5 s}, {t30: about 30 s}, {t315: 31.5 s}]
  from: "this lab's capture on carrier-a–r1 and the PBX log, Asterisk 20"
simulate:
  - caption: The PBX sends the INVITE for +442079460123. carrier-a's nftables rule drops it, so nothing comes back, not even 100 Trying. alice hears silence.
    pins: {now: t0}
    mark: {trunk.t0: {text: INVITE 1 dropped, tone: bad}, alice.t0: {text: silence, tone: muted}}
  - caption: With no answer, the PBX sends the same INVITE again after 0.5 s, then 1 s later, then 2 s later. Each gap is twice the one before. That is RFC 3261's Timer A.
    pins: {now: t35}
    mark: {trunk.t05: {text: INVITE 2 dropped, tone: bad}, trunk.t15: {text: INVITE 3 dropped, tone: bad}, trunk.t35: {text: INVITE 4 dropped, tone: bad}}
  - caption: The gaps go on doubling, 4 s and then 8 s. Every copy is dropped.
    pins: {now: t155}
    mark: {trunk.t75: {text: INVITE 5 dropped, tone: bad}, trunk.t155: {text: INVITE 6 dropped, tone: bad}}
  - caption: About 30 s after the first INVITE, the Dial timeout runs out first (Timer B would be 32 s). The PBX logs DIALSTATUS=NOANSWER and alice gets 603 Decline.
    pins: {now: t30}
    mark: {trunk.t30: {text: gave up (NOANSWER), tone: warn}, alice.t30: {text: refused (603 Decline), tone: bad}}
  - caption: "At 31.5 s, after a 16 s gap, the seventh copy still goes out, after the PBX has given up. In all: half a minute of silence for alice, and no CANCEL, because carrier-a never sent a provisional response."
    pins: {now: t315}
    mark: {trunk.t315: {text: INVITE 7 dropped, tone: bad}}
```

```quiz
question: "Why didn't the PBX send a CANCEL when it gave up on carrier-a?"
choices:
  - text: "carrier-a never sent a provisional response, and a CANCEL may only follow one"
    correct: true
    why: "RFC 3261 §9.1: a client must not cancel an INVITE until it has received a provisional response. Here it had nothing but silence."
  - text: "The nft rule dropped the CANCEL"
    why: "The capture on the link shows no CANCEL at all: the PBX never sent one."
  - text: "Asterisk never sends CANCEL"
    why: "It does when a ringing call is abandoned; this call never rang."
```

```quiz
question: "carrier-a's Asterisk is stopped, so its kernel answers each INVITE with ICMP port unreachable. How long does alice wait?"
choices:
  - text: "The full 30 s Dial timeout, as with the nft drop"
    correct: true
    why: "Measured: the PBX ignored the ICMP errors, kept retransmitting, and logged NOANSWER after 30 s."
  - text: "Under a second: the ICMP error tells the PBX at once"
    why: "That would be sensible, but this PBX didn't act on it; the log shows NOANSWER at 30 s."
  - text: "32 s, until Timer B"
    why: "The Dial timeout, 30 s, ends the attempt first."
```

## Part 3 — Knowing before the call

### The idea

If the PBX keeps asking each trunk "are you there?", a dead trunk is marked unavailable before
anyone calls. Then `Dial()` doesn't wait at all: it fails at once with `CHANUNAVAIL`, which Task 1's
route already fails over on. No change to the dial plan is needed.

**Task 3.** On `pbx`, open `/etc/asterisk/pjsip.conf`. Find the two trunk sections with `type=aor`:
`[carrier-a]` and `[carrier-b]`. In each, add the line `qualify_frequency=10` after its `contact=`
line, so the PBX sends an OPTIONS every 10 seconds. Then reload `res_pjsip` (the module that reads
`pjsip.conf`) and look at the contacts:

```bash on:pbx
asterisk -rx "module reload res_pjsip.so"
```

```bash on:pbx
asterisk -rx "pjsip show contacts"
```

```show
title: OPTIONS to carrier-a, live
text: Press ▶ Live after Task 3. An OPTIONS every 10 s, each answered with 200 OK.
live:
  link: carrier-a:eth1
  filter: SIP
  match: OPTIONS|200
```

**Predict:** now run **carrier-a goes silent for 60 seconds** again, wait 15 seconds, and call `020
7946 0123` from alice. Who answers, and how fast?

### What happened

From a run of this lab, the contacts after Task 3:

```text
  Contact:  carrier-a/sip:198.51.100.10:5060               ddcb674e38 Avail         0.463
  Contact:  carrier-b/sip:203.0.113.10:5060                6706891e9a Avail         1.236
```

| Column | carrier-a's line |
|---|---|
| contact | `carrier-a/sip:198.51.100.10:5060`: the aor's name, then the `contact=` address |
| hash | `ddcb674e38`: an identifier Asterisk gives the contact |
| status | `Avail`: the last OPTIONS was answered |
| RTT | `0.463`: the round trip of that OPTIONS, in milliseconds |

Both trunks now show `Avail` instead of `NonQual`: the PBX is asking, and both answer.

With carrier-a silenced at 03:41:35, an OPTIONS went out at 03:41:42.33, unanswered, and the PBX
logged at 03:41:45:

```text
Contact carrier-a/sip:198.51.100.10:5060 is now Unreachable.  RTT: 0.000 msec
```

That was about 10 s after the outage began: the OPTIONS round came 7 s in, plus the 3 s
`qualify_timeout`. In the worst case it takes `qualify_frequency` + `qualify_timeout`, 13 s.

A call placed while carrier-a's contact was unavailable failed over within the same second:

```text
[03:44:16] Executing [02079460123@office:2] Dial("PJSIP/1001-00000010", "PJSIP/+442079460123@carrier-a,30")
[03:44:16] Executing [02079460123@office:3] NoOp("PJSIP/1001-00000010", "carrier-a: DIALSTATUS=CHANUNAVAIL")
[03:44:16] Executing [02079460123@office:6] Dial("PJSIP/1001-00000010", "PJSIP/+442079460123@carrier-b,30")
```

Priority 2 is the `Dial()` to carrier-a, priority 3 logs `CHANUNAVAIL`, and priority 6 is the step
named `backup`: the `Dial()` to carrier-b. All three in the same second.

- **No INVITE went to carrier-a at all.** Asterisk logged `Could not create dialog to invalid URI
  'carrier-a'. Is endpoint registered and reachable?`, because the trunk's only contact was
  unavailable.
- **Recovery is automatic.** When the nft rule went away, the next OPTIONS was answered and the PBX
  logged `is now Reachable` about 2 s later.
- **Qualify helps the next calls, not the current one.** A call that was already ringing into silence
  when the trunk died still waits out its timeout.

```show
title: The PBX finds out first
text: Step through carrier-a going silent with qualify_frequency=10, then alice's call.
simplifies: OPTIONS retransmissions are left out; one OPTIONS stands for each 10 s round.
tables:
  "pbx: contacts":
    columns: [contact, status]
    rows: [["carrier-a", "Avail 0.463 ms"], ["carrier-b", "Avail 1.236 ms"]]
simulate:
  - caption: Every 10 s the PBX sends OPTIONS to each trunk, and each answers 200 OK. Both contacts are Avail, with their round-trip time.
    send:
      - {path: [pbx, r1, carrier-a], label: OPTIONS, color: "#1c7ed6"}
      - {path: [carrier-a, r1, pbx], label: 200 OK, color: "#2b8a3e", at: 1.2}
  - caption: carrier-a goes silent. The next OPTIONS is dropped, and after qualify_timeout (3 s) the PBX marks the contact Unavail.
    ports: {"carrier-a:eth1": {text: drop udp 5060, tone: bad}}
    send:
      - {path: [pbx, r1, carrier-a], label: OPTIONS, color: "#1c7ed6", drop: "nft drop"}
    tables: {"pbx: contacts": {set: [["carrier-a", "Unavail"]]}}
  - caption: alice dials 020 7946 0123. Dial() to carrier-a fails at once with CHANUNAVAIL, because its only contact is Unavail; no INVITE is sent.
    ports: {"pbx:eth1": {text: CHANUNAVAIL, tone: warn}}
    send:
      - {path: [alice, r1, pbx], label: INVITE 02079460123, color: "#1c7ed6"}
  - caption: The route jumps to the backup step and carrier-b answers in the same second. alice's call goes through with no wait, although carrier-a is still down.
    send:
      - {path: [pbx, r1, carrier-b], label: INVITE +442079460123, color: "#1c7ed6"}
      - {path: [carrier-b, r1, pbx], label: 200 OK, color: "#2b8a3e", at: 1.2}
```

```show
title: The PBX finds out first, as it prints it
text: The same outage on the PBX's own screen, from a fresh run with Task 3 done. Step through the contacts and the log as carrier-a goes silent and comes back.
simplifies: "A second run of this lab, so the times and round-trip figures differ from the ones above. Only the two carriers' contact lines are kept (the phones' lines say NonQual), and each log line goes through cut to drop the log level and the source file, so it fits."
scene:
  type: terminal
  host: "root@pbx"
  prompt: "#"
  from: "this lab, Dec 21 run, Asterisk 20, qualify_frequency=10"
simulate:
  - caption: "08:39:33: both carriers answer the PBX's OPTIONS. Avail means the last one was answered; the number after it is the round trip in milliseconds."
    run:
      cmd: asterisk -rx "pjsip show contacts"
      out: |
        Contact:  carrier-a/sip:198.51.100.10:5060               ddcb674e38 Avail         1.887
        Contact:  carrier-b/sip:203.0.113.10:5060                6706891e9a Avail         1.465
      hl: {"Avail         1.887": ok}
  - caption: "At 08:39:35 carrier-a starts dropping all SIP (the outage test). At 08:39:54 the PBX already shows carrier-a Unavail: an OPTIONS went unanswered. carrier-b is still fine, so the next call fails over at once."
    run:
      cmd: asterisk -rx "pjsip show contacts"
      out: |
        Contact:  carrier-a/sip:198.51.100.10:5060               ddcb674e38 Unavail         nan
        Contact:  carrier-b/sip:203.0.113.10:5060                6706891e9a Avail         1.520
      hl: {"Unavail         nan": bad}
  - caption: "The log says when: 08:39:47, 12 s after the outage began (the next OPTIONS round, plus the 3 s qualify timeout)."
    run:
      cmd: grep "Contact carrier-a.*Unreachable" /var/log/asterisk/messages | cut -d" " -f1-3,6-
      out: |
        [Dec 21 08:39:47] Contact carrier-a/sip:198.51.100.10:5060 is now Unreachable.  RTT: 0.000 msec
      hl: {"is now Unreachable.  RTT: 0.000 msec": bad}
  - caption: "carrier-a's rule is removed at 08:39:58. At 08:40:04 the next OPTIONS is answered and the PBX logs it Reachable again, with no one touching the PBX."
    run:
      cmd: grep "Contact carrier-a.*Reachable" /var/log/asterisk/messages | tail -1 | cut -d" " -f1-3,6-
      out: |
        [Dec 21 08:40:04] Contact carrier-a/sip:198.51.100.10:5060 is now Reachable.  RTT: 3.045 msec
      hl: {"is now Reachable.  RTT: 3.045 msec": ok}
  - caption: "08:40:15: both Avail again. Qualify noticed the outage and the recovery by itself, between calls."
    run:
      cmd: asterisk -rx "pjsip show contacts"
      out: |
        Contact:  carrier-a/sip:198.51.100.10:5060               ddcb674e38 Avail         0.872
        Contact:  carrier-b/sip:203.0.113.10:5060                6706891e9a Avail         1.380
      hl: {"Avail         0.872": ok}
```

```quiz
question: "carrier-a goes silent at 12:00:00. With `qualify_frequency=10` and `qualify_timeout=3`, what is the latest a call could still be sent into the silence?"
choices:
  - text: "About 12:00:13: until an OPTIONS has gone unanswered for 3 s"
    correct: true
    why: "The last OPTIONS answered could be just before 12:00:00; the next goes out by 12:00:10 and is declared lost 3 s later."
  - text: "12:00:00: qualify notices at once"
    why: "The PBX only learns at its next OPTIONS round; until then the contact still shows `Avail`."
  - text: "12:00:30, the Dial timeout"
    why: "The Dial timeout applies to a call in progress; qualify works between calls."
```

```quiz
question: "Why does qualify make the failover instant, with the same dial plan as Task 1?"
choices:
  - text: "An unavailable contact makes `Dial()` return `CHANUNAVAIL` at once, which the route already fails over on"
    correct: true
    why: "Asterisk didn't even send an INVITE; it logged that the endpoint had no reachable contact and the GotoIf took over."
  - text: "The PBX now sends INVITEs to both carriers at the same time"
    why: "The capture shows a single INVITE, to carrier-b."
  - text: "qualify shortens the INVITE's retransmission timers"
    why: "Timer A and Timer B are unchanged; the call never reaches carrier-a to need them."
```

## Security lens

- **The channel limit is also a fraud brake.** A stolen phone password can only make as many calls as
  the trunk carries. Failover to carrier-b removes that brake. Count calls on the PBX too (`GROUP()`
  and `GROUP_COUNT()`, as carrier-a does) so one account can't open every channel.
- **Failover can be steered.** Anyone who can make carrier-a look dead, by dropping its SIP or by
  forging a `503` on this unencrypted UDP trunk, moves the office's calls to carrier-b: perhaps
  dearer, perhaps a path they can watch. SIP over TLS (Transport Layer Security, RFC 3261 §26)
  between PBX and carrier stops forged responses.
- **Notice it.** `grep -c 'carrier-a: DIALSTATUS=CONGESTION' /var/log/asterisk/messages` counts the
  refusals, and the `is now Unreachable` lines on pbx record the outages. A trunk that flaps or fills
  up at odd hours is worth a look.

## Summary

- When a call through a trunk is not answered, the dial plan learns why from one variable, and can
  try another trunk.
- Fail over only on results that mean the trunk failed. A busy person is busy through any carrier.
- A 503 is a final answer from a live carrier. It came back in about a millisecond, so your fallback
  route cost the caller nothing.
- A silent carrier is different. SIP repeats the INVITE at doubling gaps, and the caller waits until
  the dial timeout or Timer B ends the attempt.
- With no provisional response the PBX may not send a CANCEL, so it can only wait.
- You made the PBX send OPTIONS to each trunk every 10 seconds. It then marked the dead trunk before
  the next call, and that call went to the other carrier within the same second.
- The status is a summary. Different failures can share one value: a 404 and a dead trunk both give
  CHANUNAVAIL.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Dial status | the variable where the dial plan finds how a call attempt ended | How a route ends: DIALSTATUS |
| Failover | trying the next trunk when the first one fails | Failover in the dial plan |
| Priority | one numbered or named step of a route | Failover in the dial plan |
| Timer A | the doubling gap between copies of an unanswered INVITE | When nothing answers |
| Timer B | the limit, 32 seconds by default, after which SIP gives up | When nothing answers |
| Provisional response | a 1xx answer: received, still working on it | When nothing answers |
| Final response | an answer that ends the attempt, such as a 503 | Part 1 |
| OPTIONS | the request used here to ask whether a server is alive | Asking a trunk "are you there?" |
| Qualify | Asterisk's regular OPTIONS check of a contact | Asking a trunk "are you there?"; Part 3 |
| Channel | room on a trunk for one call at a time | Scenario; Part 1 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-dial-plans-trunk-failover
```

## Further consideration

1. The route fails over on `CHANUNAVAIL`, which also covers a carrier's `404 Not Found`. How would
   you fail over on a full or dead trunk but not on a number the carrier says doesn't exist?
   (Asterisk also sets `HANGUPCAUSE`.)
2. Both trunks are watched every 10 s. What does a shorter `qualify_frequency` buy, and what does it
   cost, with a hundred trunks or a carrier that limits OPTIONS?

## Reference

- [Asterisk documentation: Dial](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/Dial/): `DIALSTATUS` values and the timeout (Concepts, Parts 1–3)
- [Asterisk documentation: GROUP_COUNT](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Functions/GROUP_COUNT/): counting calls in a group, used by carrier-a (Part 1, Security lens)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `aor` `qualify_frequency` and `qualify_timeout` (Part 3)
- [RFC 3261 §17.1.1.2](https://www.rfc-editor.org/rfc/rfc3261.html#section-17.1.1.2): INVITE retransmissions (Timer A) and Timer B, 64×T1 (Part 2)
- [RFC 3261 §17.1.1.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-17.1.1.1): T1 as the round-trip-time estimate, 500 ms by default, and the timers that scale with it; §17.1.1.2 Timer B, 64 × T1, the time to send seven requests over UDP (Concepts)
- J. Rosenberg and H. Schulzrinne, ["Session Initiation Protocol (SIP): Locating SIP Servers", RFC 3263](https://www.rfc-editor.org/rfc/rfc3263.html), June 2002 (Introduction): §2 high availability by upstream failure detection (Introduction, Concepts), §4.3 what counts as a failure (503, transport error, Timer B or F) (Concepts)
- [RFC 3261 §9.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-9.1): no CANCEL before a provisional response (Part 2)
- [RFC 3261 §11](https://www.rfc-editor.org/rfc/rfc3261.html#section-11): OPTIONS (Part 3)
- [RFC 3261 §21.5.4](https://www.rfc-editor.org/rfc/rfc3261.html#section-21.5.4): `503 Service Unavailable`, try an alternate server, Retry-After (Concepts); §21.4.5 `404 Not Found`; §21.4.24 `486 Busy Here` (Part 1)
- [RFC 3261 §26](https://www.rfc-editor.org/rfc/rfc3261.html#section-26): security considerations, TLS (Security lens)
- [Cisco: In-Depth Explanation of Cisco IOS and IOS-XE Call Routing](https://www.cisco.com/c/en/us/support/docs/voice/ip-telephony-voice-over-ip-voip/211306-In-Depth-Explanation-of-Cisco-IOS-and-IO.html): dial peers and preference (vendor tab)
