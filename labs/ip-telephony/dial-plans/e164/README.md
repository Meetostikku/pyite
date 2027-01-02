# From what people dial to E.164

## Introduction

**What this series is about.** An office phone system, a PBX (Private Branch Exchange), reaches the
outside world over trunks to phone carriers. Before a call can leave, the PBX's dial plan has to
decide three things: what number to send, which carrier to send it to, and who to say is calling.
This series, *Dial plans, E.164, trunk failover and caller identity*, takes them one at a time, on
an office with trunks to two carriers.

**The problem in this lab.** People dial numbers the way their country taught them: `020 7946
0123` in London, `00 1 202 555 0123` for the United States. A carrier on the other end of a Session
Initiation Protocol (SIP) trunk usually wants one form only, the international E.164 form with a
`+` in front. Something has to rewrite every number before it leaves.

**Where it came from.** E.164 is a Recommendation of the ITU-T (the International Telecommunication
Union's standards sector), and its own edition list tells the history. E.164 replaced an older
numbering plan, E.163. Its 1988 and 1991 editions were titled "Numbering plan for the ISDN era", the
Integrated Services Digital Network. The 1997 edition took today's title, "The international public
telecommunication numbering plan", and the edition in force is dated February 2026 ([ITU-T: E.164
editions](https://www.itu.int/rec/T-REC-E.164/en)). On the Internet side, the `tel` URI (uniform
resource identifier) that writes such numbers in SIP is RFC 3966 (Request for Comments 3966), which
H. Schulzrinne wrote in December 2004 to replace RFC 2806
([RFC 3966](https://www.rfc-editor.org/rfc/rfc3966.html)).

**Where this lab fits.** It is the first of three labs in the dial-plans series of the Internet
Protocol (IP) telephony module, after the pbx-features series (`voip-pbx-features-cdr`) and before
`voip-dial-plans-trunk-failover` and `voip-dial-plans-caller-id`. The reading
`voip-reading-pbx-trunks-and-numbering` covers numbering and trunks in more depth.

## Before you start

- `voip-sip-trunk-between-pbxs`: trunks as `endpoint` + `aor` with a fixed `contact`, the dial plan,
  and `asterisk -rx`.

On `pbx`, `carrier-a` and `carrier-b`, `asterisk -rx "<command>"` runs one Asterisk command and
prints its answer. The ones you'll use:

```text
asterisk -rx "dialplan show office"            the office's routes (on pbx)
asterisk -rx "dialplan reload"                 reread extensions.conf after an edit
tail -n 5 /var/log/asterisk/messages           the last log lines (pbx, carrier-a, carrier-b)
```

The office's dial plan is `/etc/asterisk/extensions.conf` on `pbx`; edit it with `vi`. Task 2 asks you
to write a value into a file on `alice`, under `/root/answers/`.

## Scenario

The office's phone switch is an Asterisk PBX (Private Branch Exchange). It reaches the outside
world over SIP (Session Initiation Protocol) **trunks**: standing connections to two phone
carriers.

- **carrier-a** carries calls inside the United Kingdom (UK).
- **carrier-b** carries calls abroad.

Both carriers take numbers in one form only: the international E.164 form, with a `+` in front.
But the PBX sends them numbers exactly as people dial them, `020 7946 0123` or `00 1 202 555
0123`, so every outside call fails. In this lab you make the dial plan rewrite each number into
E.164 before it leaves, and read the result on the wire.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, 1002 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |
| `pbx` | the office's Asterisk 20 | `10.0.10.10/24`, gateway `10.0.10.1` |
| `r1` | the office router (FRR) | eth1 → pbx, eth2 → alice, eth3 → bob, eth4 → carrier-a, eth5 → carrier-b |
| `carrier-a` | UK carrier's SIP edge (Asterisk) | `198.51.100.10/24`, gateway `198.51.100.1` |
| `carrier-b` | international carrier's SIP edge (Asterisk) | `203.0.113.10/24`, gateway `203.0.113.1` |

The carriers' addresses come from the ranges RFC (Request for Comments) 5737 sets aside for
documentation. Every phone number here is fictional too: `020 7946 0xxx` is in the London range
that Ofcom, the UK regulator, keeps for television and radio drama and never gives to a customer, and
`202 555 0100`–`0199` is in the block the North American Numbering Plan (NANP) Administrator
reserves for fiction. Never test with a real person's number.

### What's real here

The office side is real: Asterisk 20 as the PBX, and `pjsua`, a command-line SIP phone, as alice's
and bob's desk phones. The phones have no speaker or microphone; they play a test sound into their
calls.

The carriers are stand-ins. A real carrier's SIP edge is a large system run by a phone company. Here each "carrier" is one more small Asterisk on the
lab network, with just enough dial plan to act like one:

- it accepts only numbers that start with `+` (carrier-a only `+44` numbers);
- it answers an accepted call with an echo, so the caller hears their own audio back;
- it writes each call's Request-URI (Concepts explains it) into its log, so you can check what
  arrived.

Real carriers do much more, such as capping what a trunk may spend (Security lens). The number format,
the `404` for a number they don't recognize, and the SIP messages are the same as on a real trunk.

## Concepts for this lab

`voip-reading-pbx-trunks-and-numbering` covers numbering, trunks and the dial plan in more depth;
`voip-sip-trunk-between-pbxs` built the first trunk.

### An E.164 number

ITU-T (the International Telecommunication Union's standardization sector) Recommendation E.164 is
the world's telephone numbering plan. It gives every public phone number one global form, the way
a postal address with the country on the last line works from anywhere.

An E.164 number has two parts:

1. A **country code (CC)**, one to three digits: `44` for the UK, `1` for North America.
2. The **national significant number (NSN)**: the number inside that country.

Together they are at most 15 digits. The NSN in turn starts with a **national destination code
(NDC)**, much like an area code. Written in international form with a leading `+`, the London
drama number is:

```text
+44 20 7946 0123
 │  │  └──────── subscriber number
 │  └─────────── NDC 20 (London)
 └────────────── CC 44 (United Kingdom)
                 NSN = 2079460123 (10 digits)
```

`+12025550123` is a NANP number the same way: CC 1, area code 202, then `555 0123`.

### What people actually dial

Nobody in London dials `+44`. They dial a **prefix** that tells their own network what kind of
number follows, then part of the E.164 number. ITU-T's dialing notes (based on E.164) name two:

- the **national (trunk) prefix**, dialed before an area code for a call inside the country; ITU-T
  recommends a single `0`, and the UK uses it: `0` + `20 7946 0123`;
- the **international prefix**, dialed before a country code; ITU-T recommends `00`, and the UK uses
  it: `00` + `1 202 555 0123`.

Neither prefix is part of the number. They are local habits, like saying "next door" instead of
giving an address. A carrier receiving `02079460123` has to guess which country the caller was in
when they dialed it. `+442079460123` means the same thing everywhere.

That is why carriers ask for E.164 on their trunks. It is also why RFC 3966 says phone numbers
"MUST use the global form" (a leading `+`, the CC and the NSN) unless they can't (§5.1, §5.1.4).
RFC 3966 defines `tel:` Uniform Resource Identifiers (URIs), the web-address-like way to write a
phone number. A SIP URI's user part, before the `@`, can carry the same digits:
`sip:+442079460123@198.51.100.10`.

**A number is not a dial string.** RFC 3966 separates two things people both call "a phone number".
One is the identifier: the number a subscriber publishes so they can be reached wherever the caller
is, following E.164 for public numbers. The other is the dial string: the digits, symbols and pauses
a person actually enters, which only make sense to the equipment they are dialing into, a PBX
included.

A tel URI names the first and leaves the second out of scope ([RFC 3966
§1](https://www.rfc-editor.org/rfc/rfc3966.html#section-1)). Its rationale section gives the same
kind of example as this lab: "+1-212-555-3141" is dialed as 00-1-212-555-3141 in many countries, and
the 00 is not part of the number ([RFC 3966
§7.4](https://www.rfc-editor.org/rfc/rfc3966.html#section-7.4)).

### Rewriting in the dial plan

The PBX chooses a route by pattern in `extensions.conf`, as in the trunk lab. A leading `_` marks
an entry as a pattern rather than one fixed number. Two patterns matter here:

| Pattern | Matches | Today it sends |
|---|---|---|
| `_0[1-9]XXXXXXXXX` | `0`, a digit 1–9, nine more digits: a UK national number | `${EXTEN}` to carrier-a |
| `_00X.` | `00` and at least two more digits: an international number | `${EXTEN}` to carrier-b |

In a pattern, `[1-9]` is one digit from the set, `X` any digit and `.` one or more characters.

To change the number, the route uses a variable. `${EXTEN}` is the number as dialed. Asterisk can
cut characters off the front of a variable:

| Written | Means | For `02079460123` |
|---|---|---|
| `${EXTEN}` | the number as dialed | `02079460123` |
| `${EXTEN:1}` | without its first character | `2079460123` |
| `${EXTEN:2}` | without its first two characters | `079460123` |

Text written next to a variable is simply joined to it. So `+44${EXTEN:1}` turns `02079460123` into
`+442079460123`.

### The Request-URI

The first line of a SIP request is the **request line**. It has three parts:

```text
INVITE sip:02079460123@198.51.100.10:5060 SIP/2.0
│      │                                  └─ version
│      └─ Request-URI: whom the request is for
└─ method
```

The **Request-URI** is like the address on an envelope: it is what the receiving side routes on
(RFC 3261 §7.1, §8.1.1.1). A carrier's Asterisk looks up the Request-URI's user part (the digits
before `@`) in its own dial plan. That is exactly what the office PBX does with what alice dials.

Here each carrier only has patterns that start with `+`: carrier-a `_+44X.`, carrier-b `_+X.`. A
number without a `+` matches nothing. An Asterisk with no matching extension answers `404 Not
Found`.

## Part 1 — A national number becomes +44

### The idea

alice wants to call `020 7946 0123`, a London number. She dials it the way it is written, with the
national prefix `0`. The PBX matches `_0[1-9]XXXXXXXXX` and sends the call to carrier-a. First you'll
watch the call fail as the lab starts, then fix the route.

### See it

**Predict:** carrier-a takes `+44` numbers only. What will it answer, and what will alice hear?

```show
title: Watch the trunk to carrier-a
text: Press ▶ Live, then run alice calls 020 7946 0123 for 5 seconds. Read the Request-URI of each INVITE.
live:
  link: carrier-a:eth1
  filter: SIP
  match: INVITE|404|200|BYE
```

Open a capture with the **SIP** preset on the `carrier-a`–`r1` link, then run **alice calls 020 7946
0123 for 5 seconds** in **Tests**, or:

```bash on:alice
phone call 02079460123
```

`phone call <number>` makes alice's phone dial the number; `phone hangup` ends the call.

From a run of this lab, on the `carrier-a`–`r1` link (each line: sender → receiver, then the
message's first line):

```text
10.0.10.10 → 198.51.100.10   INVITE sip:02079460123@198.51.100.10:5060 SIP/2.0
198.51.100.10 → 10.0.10.10   SIP/2.0 404 Not Found
10.0.10.10 → 198.51.100.10   ACK sip:02079460123@198.51.100.10:5060 SIP/2.0
```

carrier-a's log says why:

```text
NOTICE[125] res_pjsip_session.c:  office: Call (UDP:10.0.10.10:5060) to extension '02079460123'
  rejected because extension not found in context 'from-office'.
```

and the PBX's:

```text
Executing [02079460123@office:1] Dial("PJSIP/1001-00000000", "PJSIP/02079460123@carrier-a,30")
Everyone is busy/congested at this time (1:0/0/1)
Executing [02079460123@office:2] NoOp("PJSIP/1001-00000000", "carrier-a: DIALSTATUS=CHANUNAVAIL")
```

Read the three outputs in order:

1. **The capture.** The PBX (`10.0.10.10`) sent carrier-a an INVITE whose Request-URI is the number
   exactly as dialed, `02079460123`. carrier-a answered `404 Not Found`, and the PBX confirmed that
   final answer with an ACK (acknowledgment).
2. **carrier-a's log.** The call came from `office` (the PBX's trunk) over UDP, the User Datagram
   Protocol that carries SIP here. It was rejected because its dial-plan context `from-office` has
   no extension `02079460123`.
3. **The PBX's log.** Step 1 of the route ran `Dial()` to carrier-a with the number unchanged. The
   `Everyone is busy/congested` line is `Dial()` reporting that its one attempt failed. Step 2 then
   logged `DIALSTATUS=CHANUNAVAIL`: `DIALSTATUS` is the variable where `Dial()` records how it went,
   and `CHANUNAVAIL` means the call couldn't be placed (Asterisk docs: Dial).

alice's phone got `404 Not Found` from the PBX. So the PBX routed the call correctly; the carrier
refused the number's form.

```show
title: A number as dialed, refused by the carrier
text: Step through alice's call before the fix.
simplifies: alice's 401 challenge and the 100 Trying responses are left out.
tables:
  "carrier-a: from-office patterns":
    columns: [pattern, does]
    rows: [["_+44X.", "answer (UK numbers in E.164)"]]
simulate:
  - caption: alice dials 02079460123. The PBX matches _0[1-9]XXXXXXXXX and dials ${EXTEN} through the carrier-a trunk, unchanged.
    send:
      - path: [alice, r1, pbx]
        label: INVITE 02079460123
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:02079460123@10.0.10.10"}
  - caption: The PBX's own INVITE carries the number exactly as alice dialed it.
    send:
      - path: [pbx, r1, carrier-a]
        label: INVITE 02079460123
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:02079460123@198.51.100.10:5060"}
  - caption: carrier-a looks up 02079460123 in its from-office context. Only +44 numbers are there, so it answers 404 Not Found.
    send:
      - path: [carrier-a, r1, pbx]
        label: 404 Not Found
        color: "#c92a2a"
        pdu: {proto: SIP 404 Not Found, CSeq: INVITE}
  - caption: "The PBX logs DIALSTATUS=CHANUNAVAIL for the trunk leg and refuses alice's call with its own 404. The outcome: the call fails because of the number's form, not its route. Task 1 changes the form."
    ports: {"pbx:eth1": {text: CHANUNAVAIL, tone: bad}}
    send:
      - {path: [pbx, r1, alice], label: 404 Not Found, color: "#c92a2a"}
```

**Task 1.** Make the national route send E.164: drop the leading `0` and put `+44` in front. On `pbx`,
change the route's `Dial()` in `/etc/asterisk/extensions.conf` from `PJSIP/${EXTEN}@carrier-a` to:

```text
exten => _0[1-9]XXXXXXXXX,1,Dial(PJSIP/+44${EXTEN:1}@carrier-a,30)
```

Only the part inside `Dial()` changes. Read the new line piece by piece:

| Piece | Meaning |
|---|---|
| `exten => _0[1-9]XXXXXXXXX,1,` | for a UK national number, step 1 (unchanged) |
| `PJSIP/` | place the call with PJSIP, the SIP stack Asterisk uses |
| `+44${EXTEN:1}` | the number to send: `+44`, then the dialed number without its first digit, the `0` |
| `@carrier-a` | through the trunk named `carrier-a` |
| `,30` | give up after 30 seconds without an answer (unchanged) |

then reload the dial plan and call again:

```bash on:pbx
asterisk -rx "dialplan reload"
```

```vendors
ios-xe:
  cmd: |
    # a voice translation rule plays the part of +44${EXTEN:1}: replace a leading 0 with +44
    voice translation-rule 1
     rule 1 /^0\(.*\)/ /+44\1/
    voice translation-profile TO-CARRIER-A
     translate called 1
  doc: https://www.cisco.com/c/en/us/support/docs/voice/call-routing-dial-plans/61083-voice-transla-rules.html
```

**Task 2.** In the capture, find the INVITE that carrier-a received for this call and write its
Request-URI (the request line without `INVITE` and `SIP/2.0`) into `/root/answers/request-uri` on
`alice`:

```bash on:alice
echo '<the Request-URI>' > /root/answers/request-uri
```

Replace `<the Request-URI>` with what you found, keeping the single quotes. `echo … >` writes it
into the file the check reads.

### What happened

From a run of this lab after Task 1, on the `carrier-a`–`r1` link:

```text
10.0.10.10 → 198.51.100.10   INVITE sip:+442079460123@198.51.100.10:5060 SIP/2.0
                             From: "Alice" <sip:1001@10.0.10.10>;tag=sJa8M2Yx…
                             To: <sip:+442079460123@198.51.100.10>
                             User-Agent: PYITE-PBX
198.51.100.10 → 10.0.10.10   SIP/2.0 100 Trying
198.51.100.10 → 10.0.10.10   SIP/2.0 200 OK                    Server: PYITE-CARRIER-A
10.0.10.10 → 198.51.100.10   ACK sip:198.51.100.10:5060 SIP/2.0
```

and carrier-a's log, which prints the Request-URI it routed on:

```text
carrier-a: call for +442079460123 - Request-URI sip:+442079460123@198.51.100.10:5060
```

Read the capture message by message:

| Line | What it shows |
|---|---|
| `INVITE sip:+442079460123@…:5060 SIP/2.0` | the Request-URI now carries the E.164 number: the answer to Task 2 is this line without `INVITE` and `SIP/2.0` |
| `From: "Alice" <sip:1001@…>` | the caller: still alice's extension, 1001 |
| `To: <sip:+442079460123@…>` | the called number, in the same E.164 form |
| `User-Agent: PYITE-PBX` | the software that sent it: the office PBX |
| `100 Trying`, then `200 OK` | carrier-a took the request, then answered; `Server: PYITE-CARRIER-A` names its software |
| `ACK` | the PBX confirms the answer; the call is up |

carrier-a's log line confirms it from the other side: the call for `+442079460123` matched its
`_+44X.` pattern.

Why did the number change between alice and the trunk? The PBX is a back-to-back user agent
(B2BUA): it ends alice's call on itself and places a new call on the trunk. alice's INVITE still
said `sip:02079460123@10.0.10.10`. But the PBX built a new request for the trunk leg, and the dial
plan decided its Request-URI.

Notice what the rewrite did *not* touch: `From` still says `1001`, the extension. The called number
is now global; the caller's number isn't (see Further consideration).

```show
title: The same call in E.164
text: Step through alice's call after Task 1.
simplifies: alice's 401 challenge, 100 Trying and the RTP are left out.
tables:
  "pbx: national route":
    columns: [dialed, sent to carrier-a]
    rows: [["02079460123", "02079460123"]]
simulate:
  - caption: The national route now cuts the first digit (${EXTEN:1} is 2079460123) and writes +44 in front.
    tables: {"pbx: national route": {set: [["02079460123", "+442079460123"]]}}
    send:
      - {path: [alice, r1, pbx], label: INVITE 02079460123, color: "#1c7ed6"}
  - caption: The trunk INVITE's Request-URI is now a global number. carrier-a's _+44X. pattern matches it.
    send:
      - path: [pbx, r1, carrier-a]
        label: INVITE +442079460123
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:+442079460123@198.51.100.10:5060", To: "sip:+442079460123@198.51.100.10", From: "sip:1001@10.0.10.10"}
        new: [Request-URI, To]
  - caption: "carrier-a answers, and the PBX answers alice. The carrier's echo sends her own audio back. The outcome: the national route now works, because the carrier received the one form it accepts. Part 2 does the same for the international route."
    send:
      - {path: [carrier-a, r1, pbx], label: 200 OK, color: "#2b8a3e"}
      - {path: [pbx, r1, alice], label: 200 OK, color: "#2b8a3e", at: 1.0}
```

```show
title: From what alice dials to what the carrier sees
text: The same two calls as a chain of lookups. Each arrow goes from a value to the row it picks in the next table.
simplifies: Only the national route and carrier-a; the PBX's other routes and the call signaling are left out.
scene:
  type: table
  refs: {"alice dials": {matches: "pbx: national route"}, "pbx: national route": {trunk: "trunk: what arrives"}}
  from: "this lab's run: extensions.conf, the trunk capture and the carriers' logs"
tables:
  "alice dials":
    columns: [number, matches]
    rows: [["02079460123", "_0[1-9]XXXXXXXXX"]]
  "pbx: national route":
    columns: [pattern, Dial() sends, trunk]
    rows: [["_0[1-9]XXXXXXXXX", "${EXTEN}", carrier-a]]
  "trunk: what arrives":
    columns: [trunk, number received, answer]
    rows: [[carrier-a, "", ""]]
simulate:
  - caption: alice dials 02079460123, the way the number is written. It matches the national pattern, which sends it to carrier-a.
    mark: {"alice dials": {"02079460123": {matches: info}}}
  - caption: Before Task 1 the route sends ${EXTEN}, the number exactly as dialed. That is the number carrier-a receives (the user part of the Request-URI). carrier-a has only _+44X., so it answers not found (404 Not Found).
    tables: {"trunk: what arrives": {set: [[carrier-a, "02079460123", "404 Not Found"]]}}
    mark: {"trunk: what arrives": {carrier-a: bad}}
  - caption: Task 1 changes one thing, what Dial() sends. +44${EXTEN:1} drops the first digit, the 0, and puts +44 in front.
    tables: {"pbx: national route": {set: [["_0[1-9]XXXXXXXXX", "+44${EXTEN:1}", carrier-a]]}}
    mark: {"pbx: national route": {"_0[1-9]XXXXXXXXX": {"Dial() sends": warn}}}
  - caption: "The same dialed number now reaches carrier-a as +442079460123. Its _+44X. pattern matches, and it answers 200 OK. Same pattern, same trunk: only the form of the number changed."
    tables: {"trunk: what arrives": {set: [[carrier-a, "+442079460123", "200 OK"]]}}
    mark: {"trunk: what arrives": {carrier-a: ok}}
```

```quiz
question: "After Task 1, alice dials 020 7946 0456. What user part does carrier-a see in the Request-URI?"
choices:
  - text: "`+442079460456`"
    correct: true
    why: "`${EXTEN:1}` drops the national prefix `0`, leaving the NSN `2079460456`, and the route writes `+44` in front."
  - text: "`+4402079460456`"
    why: "That keeps the national prefix. The `0` is not part of the E.164 number, which is why the route cuts it with `${EXTEN:1}`."
  - text: "`02079460456`"
    why: "That was the starting dial plan. alice's INVITE still carries it, but the PBX writes a new Request-URI for the trunk leg."
```

```quiz
question: "Before Task 1, carrier-a answered `404 Not Found`. Which side decided the number didn't exist?"
choices:
  - text: "carrier-a: no pattern in its `from-office` context matched `02079460123`"
    correct: true
    why: "The PBX did route the call; the carrier looked up the Request-URI's user part and found only `_+44X.`."
  - text: "The PBX: `02079460123` matched no pattern in `[office]`"
    why: "It did match `_0[1-9]XXXXXXXXX`; the PBX's log shows the `Dial()` to carrier-a. The 404 came back over the trunk."
  - text: "alice's phone: it can't dial numbers longer than four digits"
    why: "The phone sends any number in its INVITE; the PBX's log shows `02079460123` arriving."
```

## Part 2 — An international number: 00 becomes +

### The idea

The international prefix works the same way. `00 1 202 555 0123` breaks into three pieces:

- `00`, the international prefix: "a country code follows";
- `1`, the country code (CC) of the North American Numbering Plan;
- `202 555 0123`, the number inside it.

The E.164 form drops the `00` and writes `+` in its place: `+12025550123`. carrier-b takes any
number that starts with `+`.

### See it

**Predict:** after Task 1, what does carrier-b receive when alice dials `0012025550123`?

```bash on:alice
phone call 0012025550123
```

From a run of this lab (carrier-b's log):

```text
office: Call (UDP:10.0.10.10:5060) to extension '0012025550123' rejected because extension not found
  in context 'from-office'.
```

It's the same refusal you read in Part 1, now from carrier-b: no extension `0012025550123` in its
`from-office` context. The PBX logged `carrier-b: DIALSTATUS=CHANUNAVAIL`, as before.

```show
title: Two routes, two rewrites
text: Step through how each kind of number becomes E.164 before its trunk.
simplifies: The dial plan is drawn as a table; signaling inside the office is left out.
tables:
  "pbx: [office] routes":
    columns: [pattern, prefix, rewrite, trunk]
    rows:
      - ["_0[1-9]XXXXXXXXX", "national 0", "+44${EXTEN:1}", carrier-a]
      - ["_00X.", "international 00", "${EXTEN} (unchanged)", carrier-b]
simulate:
  - caption: A national number loses its 0 and gains +44, so carrier-a sees +442079460123 (Part 1).
    send:
      - path: [pbx, r1, carrier-a]
        label: INVITE +442079460123
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:+442079460123@198.51.100.10:5060"}
  - caption: The international route still sends 0012025550123. carrier-b only knows numbers that start with +, so it answers 404.
    send:
      - path: [pbx, r1, carrier-b]
        label: INVITE 0012025550123
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:0012025550123@203.0.113.10:5060"}
      - {path: [carrier-b, r1, pbx], label: 404 Not Found, color: "#c92a2a", at: 1.4}
  - caption: "Task 3's fix: with ${EXTEN:2}, the 00 goes and + takes its place. The CC that follows (1) is already the start of the E.164 number, so carrier-b answers 200 OK. The outcome: both routes now send E.164, each by its own rewrite."
    tables: {"pbx: [office] routes": {set: [["_00X.", "international 00", "+${EXTEN:2}", carrier-b]]}}
    send:
      - path: [pbx, r1, carrier-b]
        label: INVITE +12025550123
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:+12025550123@203.0.113.10:5060"}
        new: [Request-URI]
      - {path: [carrier-b, r1, pbx], label: 200 OK, color: "#2b8a3e", at: 1.4}
```

```show
title: Two prefixes, two rewrites, two carriers
text: Each route as one row, with an arrow to the trunk it uses and what that carrier answered.
simplifies: The two routes only; what alice dials inside the office is left out.
scene:
  type: table
  refs: {"pbx: [office] routes": {trunk: "carriers"}}
  from: "this lab's run: extensions.conf on pbx, carrier-a and carrier-b, and their logs"
tables:
  "pbx: [office] routes":
    columns: [pattern, Dial() sends, trunk]
    rows:
      - ["_0[1-9]XXXXXXXXX", "+44${EXTEN:1}", carrier-a]
      - ["_00X.", "${EXTEN}", carrier-b]
  "carriers":
    columns: [trunk, accepts, received, answer]
    rows:
      - [carrier-a, "_+44X.", "+442079460123", "200 OK"]
      - [carrier-b, "_+X.", "", ""]
simulate:
  - caption: After Task 1 the national route already sends E.164, and carrier-a answers (Part 1).
    mark: {"carriers": {carrier-a: ok}}
  - caption: The international route still sends the number as dialed. carrier-b's only pattern, _+X., needs a +, so 0012025550123 gets 404.
    tables: {"carriers": {set: [[carrier-b, "_+X.", "0012025550123", "404 Not Found"]]}}
    mark: {"carriers": {carrier-b: bad}}
  - caption: Task 3's rewrite, +${EXTEN:2}, drops the two characters 00 and writes + in their place.
    tables: {"pbx: [office] routes": {set: [["_00X.", "+${EXTEN:2}", carrier-b]]}}
    mark: {"pbx: [office] routes": {"_00X.": {"Dial() sends": warn}}}
  - caption: "carrier-b now receives +12025550123, its _+X. pattern matches, and the call is answered. Each route rewrites by its prefix: +44 for a single 0, just + for 00."
    tables: {"carriers": {set: [[carrier-b, "_+X.", "+12025550123", "answered"]]}}
    mark: {"carriers": {carrier-b: ok}}
```

**Task 3.** Make the international route send E.164: drop the `00` and put `+` in front. On `pbx`,
change its `Dial()` to `PJSIP/+${EXTEN:2}@carrier-b`, reload the dial plan, and call
`0012025550123` again.

As in Task 1, only the number inside `Dial()` changes: `+` followed by `${EXTEN:2}`, the dialed
number without its first two characters, the `00`. The trunk name `@carrier-b` and the `,30`
timeout stay as they are.

```bash on:pbx
asterisk -rx "dialplan reload"
```

```vendors
ios-xe:
  cmd: |
    # the same idea for the international prefix: replace a leading 00 with +
    voice translation-rule 2
     rule 1 /^00\(.*\)/ /+\1/
  doc: https://www.cisco.com/c/en/us/support/docs/voice/call-routing-dial-plans/61083-voice-transla-rules.html
```

### What happened

From a run of this lab after Task 3, carrier-b's log:

```text
carrier-b: call for +12025550123 - Request-URI sip:+12025550123@203.0.113.10:5060
```

and alice's call was answered. carrier-b received `+12025550123`: the dialed `0012025550123`
minus its `00`, plus a `+`. Its `_+X.` pattern matched, so it answered.

Both routes now hand the carriers the one form that means the same in every country. Notice that
each route rewrites by its *prefix*, not by the country:

- The national route always adds `+44`, because a number dialed with a single `0` is always a UK
  number, here.
- The international route adds nothing but the `+`, because whoever dials `00` dials the country
  code themselves.

```quiz
question: "After Task 3, alice dials `00 44 20 7946 0123`, a London number written internationally. What happens?"
choices:
  - text: "It matches `_00X.`, goes to carrier-b as `+442079460123`, and is answered"
    correct: true
    why: "The PBX routes by what was dialed: `00` picks the international route and carrier-b, which takes any `+` number. carrier-a never sees it."
  - text: "It goes to carrier-a, because the number is in the UK"
    why: "The dial plan has no idea what country a number is in; it only sees the pattern. Routing by country code would need a `_0044X.` route."
  - text: "It fails: `+44` numbers can only be sent to carrier-a"
    why: "carrier-b's `_+X.` pattern accepts every E.164 number, including UK ones."
```

```quiz
question: "Why do carriers ask for `+442079460123` rather than `02079460123`?"
choices:
  - text: "Without the `+` and the CC, the carrier has to guess which country the caller dialed from"
    correct: true
    why: "Prefixes are local habits: `0` and `00` in the UK, `1` and `011` in the NANP. Only the E.164 form names the country itself."
  - text: "Asterisk can't route numbers that start with 0"
    why: "The office PBX routes `_0[1-9]XXXXXXXXX` fine. The carrier chose to list only `+` patterns."
  - text: "Numbers without a `+` are longer than 15 digits"
    why: "`02079460123` is 11 digits. The limit of 15 applies to the CC plus the NSN."
```

## Security lens

- An international route is the most expensive thing a PBX can do. Anyone who reaches it can run
  up a bill on premium-rate numbers abroad: **toll fraud**. The way in might be a guessed phone
  password, a careless `from-carrier` context, or a pattern that matches too much. Asterisk's own
  guidance is to "isolate outgoing or toll services from any incoming connections" in separate
  contexts. Here `[from-carrier]`, where calls from the carriers land, reaches only the office's two
  direct numbers.
- `_00X.` lets a phone dial any length to any country. Asterisk's security best-practices notes warn
  against broad wildcards (`.` and `!`) in patterns that outside input reaches. A tighter plan lists
  the countries the office calls, or sends `00` to a context only some phones may use.
- Notice it: international calls in the PBX's log (`grep 'Dial(.*@carrier-b' /var/log/asterisk/messages`
  on pbx), especially at night or many at once.
- Stop it at the carrier too: carriers can cap spending or block destinations on a trunk; the PBX
  can cap simultaneous calls, as carrier-a does in the next lab.

## Summary

- An E.164 number is a country code and a national number, at most 15 digits together. With a
  leading plus sign it means the same thing everywhere.
- The prefixes people dial, 0 and 00 in the UK, are local habits. They are not part of the number.
- The carrier routes on the Request-URI. A number in a form it doesn't list gets a 404, even when
  the route to the carrier is right.
- The PBX places its own call on the trunk, so the dial plan decides which number that call carries.
- You rewrote the national route to drop the 0 and add +44, and the international route to turn 00
  into a plus sign. The capture and the carriers' logs showed the new form arriving.
- An international route can cost a lot of money if the wrong person reaches it, so keep it away
  from incoming calls.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| E.164 | the world's telephone numbering plan, and the number form it defines | An E.164 number |
| Country code (CC) | the first one to three digits, naming the country or area | An E.164 number |
| National significant number (NSN) | the number inside that country | An E.164 number |
| National prefix | the digit dialed before an area code inside a country | What people actually dial |
| International prefix | the digits dialed before a country code | What people actually dial |
| Dial string | what a person enters, which only their own equipment understands | What people actually dial |
| Request-URI | whom a SIP request is for, and what the receiver routes on | The Request-URI |
| Dial-plan pattern | an entry that matches many numbers by their shape | Rewriting in the dial plan |
| Toll fraud | running up a bill on someone else's phone system | Security lens |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-dial-plans-e164
```

## Further consideration

1. The trunk's `From` still says `sip:1001@10.0.10.10`. A carrier that wants E.164 caller ID too
   would see an extension. What would you set on the trunk leg, and which number is alice's to show?
   (`[from-carrier]` has her direct number.)
2. A user dials `+442079460123` straight from a phone's contact list. Which route matches today, and
   what would you add so the dial plan accepts numbers that are already E.164?

## Reference

- [ITU-T Recommendation E.164](https://www.itu.int/rec/T-REC-E.164): the international numbering plan, CC and NSN, 15 digits at most (Concepts)
- [ITU-T: Dialling procedures (based on E.164)](https://www.itu.int/en/ITU-T/inr/forms/Pages/dialling.aspx): international prefix (`00` recommended) and national (trunk) prefix (`0` recommended), not dialed on international calls (Concepts)
- [RFC 3966 §5.1, §5.1.4](https://www.rfc-editor.org/rfc/rfc3966.html#section-5.1): `tel` URIs; numbers MUST use the global form, `+`, CC and NSN (Concepts); H. Schulzrinne, December 2004, obsoletes RFC 2806 (Introduction); §1 identifier versus dial string, §7.4 numbers versus how they are dialed (Concepts)
- [ITU-T: E.164 editions](https://www.itu.int/rec/T-REC-E.164/en): replaces E.163; the 1988 and 1991 editions "Numbering plan for the ISDN era", the 1997 title, the edition in force dated 02/26 (Introduction)
- [RFC 3261 §7.1, §8.1.1.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-8.1.1.1): the request line and the Request-URI; §21.4.5 `404 Not Found` (Parts 1–2)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): the documentation address ranges used for the carriers (Scenario)
- [Ofcom: Telephone numbers for drama](https://www.ofcom.org.uk/phones-and-broadband/phone-numbers/numbers-for-drama): London `020 7946 0000`–`0999`, never allocated (Scenario)
- [NANPA: 555 line numbers](https://nanpa.com/numbering/555-line-numbers): `555-0100`–`0199` reserved for fiction (Scenario)
- [Asterisk documentation: pattern matching](https://docs.asterisk.org/Configuration/Dialplan/Pattern-Matching/): `_`, `X`, `[1-9]` and `.` (Concepts)
- [Asterisk documentation: Manipulating Variables Basics](https://docs.asterisk.org/Configuration/Dialplan/Variables/Manipulating-Variables-Basics/): `${EXTEN:1}`, `${EXTEN:2}` (Concepts)
- [Asterisk documentation: Dialplan Security](https://docs.asterisk.org/Deployment/Important-Security-Considerations/Dialplan-Security/): isolating toll services from incoming connections (Security lens)
- [Asterisk README-SERIOUSLY.bestpractices](https://github.com/asterisk/asterisk/blob/master/README-SERIOUSLY.bestpractices.md): strict pattern matching, expensive international calls (Security lens)
- [Cisco: Voice translation rules](https://www.cisco.com/c/en/us/support/docs/voice/call-routing-dial-plans/61083-voice-transla-rules.html): `rule N /match/ /replace/` with `\( \)` and `\1`, profiles that translate called numbers (vendor tabs)
