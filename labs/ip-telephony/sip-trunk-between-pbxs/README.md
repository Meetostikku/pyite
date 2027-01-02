# A SIP trunk between two PBXs

## Introduction

**The problem.** A PBX (Private Branch Exchange), an office's own phone switch, reaches only the
phones that register with it. An office that wants to call a second office, or the outside world,
needs a standing connection from its PBX to another system: a **trunk**. In the Session Initiation
Protocol (SIP), a trunk is a connection between two systems, here two PBXs, each configured with
the other's address.

**Where it came from.** `voip-sip-registration-and-first-call` told the story of Asterisk, the PBX
on both sides of this trunk. Asterisk is a back-to-back user agent (B2BUA): it ends each incoming
call and places a new one. Such middle boxes behave in widely different ways, which is why
they were given names. Hadriel Kaplan and Victor Pascual wrote Request for Comments (RFC) 7092 in December 2013, to give
other documents names for the common B2BUA roles ([RFC
7092](https://www.rfc-editor.org/rfc/rfc7092.html)).

**Where this lab fits.** This is the fourth hands-on lab of the Internet Protocol (IP) telephony module, after
`voip-sip-proxy-kamailio`, whose proxy keeps a call one call; here each PBX splits it into dialogs
of its own. `voip-reading-pbx-trunks-and-numbering` covers trunks to carriers in depth, and the
`voip-dial-plans-e164`, `voip-dial-plans-trunk-failover` and `voip-dial-plans-caller-id` labs build
on this trunk. Next come the call-flow labs, from `voip-call-flow-ringing-and-cancel`.

## Before you start

- `voip-sip-registration-and-first-call`: the phones, the `phone` command, digest authentication
  and the call ladder.

On either phone switch, `asterisk -rx "<command>"` connects to the Asterisk that is already running, runs
the one command in quotes, and prints the answer. You'll use these:

```text
asterisk -rx "pjsip show contacts"               registered phones, and the trunk's fixed contact
asterisk -rx "pjsip show endpoint office-a"      one endpoint's settings (on pbx-b)
asterisk -rx "dialplan show office"              the [office] context of extensions.conf
asterisk -rx "dialplan reload"                   reread extensions.conf
asterisk -rx "module reload res_pjsip.so"        reread pjsip.conf
```

`pjsip` commands are about phones and trunks (`pjsip.conf`); `dialplan` commands are about call
routing (`extensions.conf`). After you edit a file, the matching reload makes Asterisk read it again.

The configuration of both phone switches is in `/etc/asterisk/pjsip.conf` and
`/etc/asterisk/extensions.conf`; edit them with `vi`.

Task 1 asks you to write a value into a file on `alice`, under `/root/answers/`.

## Scenario

The company has opened a second office. Each office has its own Asterisk PBX (Private Branch
Exchange), the office's own phone switch, and its own numbers. Office A's phones are 1XXX, office
B's are 2XXX, where X is any digit. Today a phone can only call phones in its own office.

Your job is to join the two phone systems with a **SIP (Session Initiation Protocol)
trunk**, so that alice (1001, office A) and bob (2001, office B) can call each other. Then you'll
stop the trunk from trusting anyone who merely sends from the right address.

Office A's side of the trunk is already set up. Office B's is not quite.

| Node | Role | Addresses |
|---|---|---|
| `alice` | office A desk phone, 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `pbx-a` | office A's Asterisk 20 | `10.0.10.10/24`, gateway `10.0.10.1` |
| `r1` | router between the offices (FRR) | eth1 → pbx-a, eth2 → alice, eth3 → pbx-b, eth4 → bob |
| `pbx-b` | office B's Asterisk 20 | `10.0.20.10/24`, gateway `10.0.20.1` |
| `bob` | office B desk phone, 2001 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |

**What's real here.** Both PBXs run the real Asterisk, and every SIP message you capture is real.
Three things are simpler than between two real offices:

- The phones are `pjsua`, a command-line phone, with no speaker or microphone. Each one answers
  calls by itself and plays a test tone into the call, as in the first lab.
- The two "offices" are joined by one router, `r1`, on private addresses. Real offices would be
  joined over a wide area network or the internet.
- The trunk runs over plain UDP (User Datagram Protocol), unencrypted. A trunk to a phone carrier
  over the internet would normally use TLS (Transport Layer Security) for the signaling and SRTP
  (Secure Real-time Transport Protocol) for the voice. Some carriers also have the PBX register,
  like a phone; `voip-reading-pbx-trunks-and-numbering` covers both.

The `show` cards that you step through are animations of calls measured in this lab. The card
marked **live** shows the real packets as they cross a link.

## Concepts for this lab

`voip-reading-sip-fundamentals`, `voip-reading-sip-call-flow` and
`voip-reading-pbx-trunks-and-numbering` explain these in depth. Here is what this lab uses.

### A trunk

A phone *registers*: it tells its PBX where it is, and the PBX can reach it only because of that.
A **trunk** is a different kind of SIP connection, between two systems: here two PBXs, or a PBX and
a phone carrier. In this lab neither side registers. Each side is simply configured with the
other's address and sends calls straight there.

Think of two offices that each keep the other's phone number on a sticky note. Nobody has to
announce where they are; the address is written down in advance.

In Asterisk, a trunk is one more **endpoint** in `pjsip.conf`: the same kind of entry a phone has.
The difference is in its **aor** (address of record) section. A phone's aor gets its contact
address from a registration. The trunk's aor has a fixed `contact` written into the file.

### The dial plan decides

An Asterisk PBX picks where each call goes by the number dialed. The rules are in
`extensions.conf`, and they are called the **dial plan**.

A rule matches numbers with a **pattern**. `_1XXX` matches any four-digit number that starts with 1:
the `_` says "this is a pattern", and each `X` is any digit 0–9. Each rule then calls `Dial()`,
which names the destination:

- `PJSIP/1001` is a registered phone.
- `PJSIP/2001@office-b` means "call 2001 through the endpoint `office-b`": the trunk.

The rules are grouped into **contexts**, named in square brackets like `[office]`. Each caller is
assigned one context, and only the rules in that context apply to their calls. A number that
matches no pattern in the caller's context is refused with `404 Not Found`.

A context also limits what callers can reach. Calls arriving over the trunk land in a separate
context, `from-trunk`, which only reaches this office's own phones. So the other office can't use
your trunk to call a third place.

### Two PBXs, three dialogs

A **dialog** is one SIP call between two ends, and every message in it carries the same
**Call-ID**. Asterisk is a back-to-back user agent (B2BUA, Request for Comments (RFC) 3261 §6). It
ends each incoming call and places a new one of its own.

So a call that crosses two PBXs is three separate dialogs, each with its own Call-ID:

1. alice to pbx-a
2. pbx-a to pbx-b
3. pbx-b to bob

RFC 7092 describes the different kinds of B2BUA and gives them names, since real ones behave in
"widely varying" ways. Some act as pure proxies and only step in to send a BYE for a dead session;
others are full user agent stacks on both sides.

The RFC adds that as more SIP domains interconnect, a single session is ever more likely to cross
several B2BUAs ([RFC 7092 §1](https://www.rfc-editor.org/rfc/rfc7092.html#section-1)).

It also says that a "SIP PBX" is a market term, not a standard: a PBX can play any of these roles,
depending on how it is built and configured ([RFC 7092
§4.1](https://www.rfc-editor.org/rfc/rfc7092.html#section-4.1)).

Because the PBX places its own call, it can pick a route and apply its own dial plan. RFC 7092 puts
the cost plainly for a B2BUA that also handles media: no SIP header is guaranteed to be copied from the incoming call to
the outgoing one ([RFC 7092 §3.2](https://www.rfc-editor.org/rfc/rfc7092.html#section-3.2)).

For you, when you troubleshoot, each leg has its own Call-ID. In Part 1's capture you match the
three legs by their times and the number dialed.

### Who is calling?

When a request arrives, a PBX first has to decide which endpoint it comes from, so it knows which
settings and context to use. For the trunk, Asterisk's **`identify`** section does this by source
address: anything from `10.0.20.10` is the `office-b` endpoint.

That alone is *trust by address*: anyone who can send from that address is treated as the other
PBX. Adding `auth=` to the endpoint makes Asterisk also challenge the trunk's INVITEs with digest
authentication (RFC 3261 §22), as it already does for the phones. The calling side answers with the
username and password named in its `outbound_auth`.

## Part 1 — One call, three dialogs

### The idea

Office A already sends 2XXX over the trunk, and office B already accepts calls from it for its own
phones. So alice can call bob. Follow that call across all three links and count the dialogs.

### See it

First, on pbx-a, see how it knows where to send things:

```bash on:pbx-a
asterisk -rx "pjsip show contacts"
```

```text
  Contact:  1001/sip:1001@10.0.1.11:5060;ob                e8419280b5 NonQual         nan
  Contact:  office-b/sip:10.0.20.10:5060                   f08f083f84 NonQual         nan
```

Each line is one contact, read left to right:

| Field | Meaning |
|---|---|
| `1001/…`, `office-b/…` | the aor's name, then the SIP address calls are sent to |
| `e8419280b5` | a short hash Asterisk uses to label the contact; you can ignore it |
| `NonQual` | the PBX isn't sending its own keep-alive checks to this contact; nothing here asks it to |
| `nan` | the round-trip time in milliseconds; with no checks, there is nothing measured ("not a number") |

alice's contact came from her registration. `office-b`'s is the fixed address written in
`pjsip.conf`.

```show
title: A phone registers; a trunk is configured
text: Step through how pbx-a learns its two contacts.
simplifies: alice's 401 challenge is left out; it works as in the first lab.
tables:
  "pbx-a: contacts":
    columns: [endpoint, contact, learned from]
    rows: [["office-b", "sip:10.0.20.10:5060", "pjsip.conf"]]
simulate:
  - caption: The trunk's contact is in pbx-a's configuration from the start. Nothing is sent to learn it.
    ports: {"pbx-a:eth1": {text: "trunk → 10.0.20.10", tone: info}}
  - caption: alice registers, so pbx-a learns where 1001 is.
    send:
      - path: [alice, r1, pbx-a]
        label: REGISTER 1001
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, Contact: "sip:1001@10.0.1.11:5060"}
      - {path: [pbx-a, r1, alice], label: 200 OK, color: "#2b8a3e", at: 1.2}
    tables: {"pbx-a: contacts": {set: [["1001", "sip:1001@10.0.1.11:5060", "REGISTER"]]}}
  - caption: A call for 2001 matches _2XXX in pbx-a's dial plan, whose Dial() names the office-b endpoint, so the INVITE goes to the fixed contact. pbx-a reached office B without office B ever registering.
    send:
      - {path: [alice, r1, pbx-a], label: INVITE 2001, color: "#1c7ed6"}
      - path: [pbx-a, r1, pbx-b]
        label: INVITE 2001
        color: "#1c7ed6"
        at: 1.4
        pdu: {proto: SIP INVITE, Request-URI: "sip:2001@10.0.20.10:5060", destination: 10.0.20.10}
```

```show
title: Signaling across the trunk, live
text: Press ▶ Live, then call bob from alice. The pbx-a–r1 link carries alice's leg and the trunk leg.
live:
  link: pbx-a:eth1
  filter: udp port 5060
  match: INVITE|200|ACK|BYE|401
```

Open three captures with the **SIP** preset: on the `alice`–`r1`, `pbx-a`–`r1` and `bob`–`r1` links.
(The `pbx-b`–`r1` link carries the same trunk messages as `pbx-a`'s, plus bob's leg.) Then run
**alice calls bob (2001) for 5 seconds** in **Tests**, or call and hang up by hand. `phone call`
dials the number you give it; `phone hangup` ends the call.

```bash on:alice
phone call 2001
```

```bash on:alice
phone hangup
```

**Task 1.** How many different Call-IDs does this one call use? Write the number into
`/root/answers/call-ids` on `alice`. (`echo` prints what follows it, and `>` writes that into the
file. Replace `<the number>` with your answer.)

```bash on:alice
echo <the number> > /root/answers/call-ids
```

### What happened

The INVITEs and their answers, from a run of this lab. Each line gives the time in seconds, who sent
it to whom, the message, and for requests the Call-ID (shortened):

```text
0.0000  alice → pbx-a   INVITE sip:2001@10.0.10.10              Call-ID 3c67bb1b-…
0.0006  pbx-a → alice   401 Unauthorized
          (alice sends the INVITE again, with her password digest)
0.0015  pbx-a → alice   100 Trying
0.0040  pbx-a → pbx-b   INVITE sip:2001@10.0.20.10:5060         Call-ID IVE7Wk4e…
0.0045  pbx-b → pbx-a   100 Trying
0.0060  pbx-b → bob     INVITE sip:2001@10.0.2.12:5060;ob       Call-ID 2dQy3h1U…
0.0071  bob → pbx-b     200 OK
0.0079  pbx-b → pbx-a   200 OK
0.0088  pbx-a → alice   200 OK
0.0091  alice → pbx-a   ACK
6.0004  alice → pbx-a   BYE                                     Call-ID 3c67bb1b-…
6.0013  pbx-a → pbx-b   BYE                                     Call-ID IVE7Wk4e…
6.0022  pbx-b → bob     BYE                                     Call-ID 2dQy3h1U…
```

**Three Call-IDs: three dialogs, one per leg.** Read the `200 OK` lines from bob back to alice.
Each PBX answered the leg in front of it only once the leg behind it was answered. The hang-up
works the same way: each BYE went one leg at a time.

**The trunk INVITE is pbx-a's own request, not alice's.** Its headers:

```text
From: "Alice" <sip:1001@10.0.10.10>;tag=wFradkCPptHtTQOnZnS0dGgtx2LE2dQy
To: <sip:2001@10.0.20.10>
Contact: <sip:asterisk@10.0.10.10:5060>
User-Agent: PYITE-PBX-A
```

- `From` carries alice's name and number, as caller ID, but at pbx-a's address `10.0.10.10`.
- `To` is the number being called, at pbx-b.
- `Contact` is where to send later requests in this dialog: pbx-a itself, not alice.
- `User-Agent` names the software that sent it, here office A's PBX.

So bob's side learns who is calling but never learns alice's address.

**The voice crosses both PBXs.** The trunk endpoints are set to keep the media
(`direct_media=no`). Counting the non-SIP packets in this call, each of the six one-way legs carried
about 600 RTP (Real-time Transport Protocol) packets of voice: alice ↔ pbx-a,
pbx-a ↔ pbx-b, pbx-b ↔ bob. Every packet of voice crosses both PBXs.

```show
title: One call, three dialogs
text: Step through alice's call to bob. Each PBX answers the leg in front of it only once the leg behind it is answered.
simplifies: alice's 401 challenge and the 100 Trying responses are left out; one RTP packet stands for each stream.
tables:
  "dialogs":
    columns: [leg, Call-ID, state]
    rows: []
simulate:
  - caption: alice's INVITE ends at pbx-a. That's the first dialog.
    send:
      - path: [alice, r1, pbx-a]
        label: INVITE 2001
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Call-ID: "3c67bb1b-…", Request-URI: "sip:2001@10.0.10.10"}
    tables: {"dialogs": {set: [["alice–pbx-a", "3c67bb1b-…", being set up]]}}
  - caption: pbx-a places its own call over the trunk, with a new Call-ID and its own Contact. pbx-b ends it too.
    send:
      - path: [pbx-a, r1, pbx-b]
        label: INVITE 2001
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Call-ID: "IVE7Wk4e…", Contact: "sip:asterisk@10.0.10.10:5060", User-Agent: PYITE-PBX-A}
        new: [Call-ID]
    tables: {"dialogs": {set: [["pbx-a–pbx-b", "IVE7Wk4e…", being set up]]}}
  - caption: pbx-b places a third call, to the address bob registered.
    send:
      - path: [pbx-b, r1, bob]
        label: INVITE 2001
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Call-ID: "2dQy3h1U…", Request-URI: "sip:2001@10.0.2.12:5060;ob"}
        new: [Call-ID]
    tables: {"dialogs": {set: [["pbx-b–bob", "2dQy3h1U…", being set up]]}}
  - caption: bob answers. Only then does pbx-b answer the trunk leg, and only then pbx-a answer alice.
    send:
      - {path: [bob, r1, pbx-b], label: 200 OK, color: "#2b8a3e"}
      - {path: [pbx-b, r1, pbx-a], label: 200 OK, color: "#2b8a3e", at: 1.0}
      - {path: [pbx-a, r1, alice], label: 200 OK, color: "#2b8a3e", at: 2.0}
    tables: {"dialogs": {set: [["alice–pbx-a", "3c67bb1b-…", confirmed], ["pbx-a–pbx-b", "IVE7Wk4e…", confirmed], ["pbx-b–bob", "2dQy3h1U…", confirmed]]}}
  - caption: The voice follows the same three legs, because both PBXs keep the media. Each leg carried about 600 packets each way in the measured call.
    send:
      - {path: [alice, r1, pbx-a], label: RTP, color: "#e8590c"}
      - {path: [pbx-a, r1, pbx-b], label: RTP, color: "#e8590c", at: 1.0}
      - {path: [pbx-b, r1, bob], label: RTP, color: "#e8590c", at: 2.0}
  - caption: alice hangs up. The BYE goes one leg at a time, and each dialog ends. One phone call was three SIP dialogs from start to finish.
    send:
      - {path: [alice, r1, pbx-a], label: BYE, color: "#c92a2a"}
      - {path: [pbx-a, r1, pbx-b], label: BYE, color: "#c92a2a", at: 1.0}
      - {path: [pbx-b, r1, bob], label: BYE, color: "#c92a2a", at: 2.0}
    tables: {"dialogs": {del: ["alice–pbx-a", "pbx-a–pbx-b", "pbx-b–bob"]}}
```

```show
title: Three dialogs, message by message
text: The same call as a ladder, in the order the capture saw it. Each PBX answers the leg in front of it only once the leg behind it is answered.
simplifies: The ACKs on the trunk and bob's legs, and the 200 OK to each BYE, are left out. Call-IDs are cut to their first characters; times are seconds from alice's first INVITE.
scene:
  type: ladder
  parties: [alice, pbx-a, pbx-b, bob]
  from: "this lab's capture (both PBX links), Asterisk 20 and pjsua"
simulate:
  - caption: "0.0000 s: alice's INVITE ends at pbx-a, which challenges it. She sends it again with her digest (a hash that proves she knows the password), and pbx-a says 100 Trying at 0.0015 s. That is the first conversation, or dialog."
    send:
      - {from: alice, to: pbx-a, label: call 2001 (INVITE), time: "0.0000 s", pdu: {proto: SIP INVITE, Request-URI: "sip:2001@10.0.10.10", Call-ID: "3c67bb1b-…"}}
      - {from: pbx-a, to: alice, label: "prove it's you (401 Unauthorized)", time: "0.0006 s", at: 0.6}
      - {from: alice, to: pbx-a, label: "call again, with proof (INVITE)", at: 1.2}
      - {from: pbx-a, to: alice, label: working on it (100 Trying), time: "0.0015 s", at: 1.8}
    mark: {pbx-a: {text: conversation 1 (dialog), tone: info}}
  - caption: "0.0040 s: pbx-a places its own call over the trunk, with a new Call-ID and its own Contact. pbx-b answers 100 Trying."
    send:
      - from: pbx-a
        to: pbx-b
        label: call 2001 (INVITE)
        time: "0.0040 s"
        pdu: {proto: SIP INVITE, Request-URI: "sip:2001@10.0.20.10:5060", Call-ID: "IVE7Wk4e…", Contact: "sip:asterisk@10.0.10.10:5060", User-Agent: PYITE-PBX-A}
        new: [Call-ID, Contact]
      - {from: pbx-b, to: pbx-a, label: working on it (100 Trying), time: "0.0045 s", at: 0.9}
    mark: {pbx-a: {text: conversations 1 and 2, tone: info}}
  - caption: "0.0060 s: pbx-b places a third call, to the address bob registered."
    send:
      - from: pbx-b
        to: bob
        label: call 2001 (INVITE)
        time: "0.0060 s"
        pdu: {proto: SIP INVITE, Request-URI: "sip:2001@10.0.2.12:5060;ob", Call-ID: "2dQy3h1U…"}
        new: [Request-URI, Call-ID]
    mark: {pbx-b: {text: conversations 2 and 3, tone: info}}
  - caption: "bob answers at 0.0071 s. pbx-b answers the trunk at 0.0079 s, pbx-a answers alice at 0.0088 s, and alice's ACK at 0.0091 s confirms her dialog."
    send:
      - {from: bob, to: pbx-b, label: answered (200 OK), time: "0.0071 s"}
      - {from: pbx-b, to: pbx-a, label: answered (200 OK), time: "0.0079 s", at: 0.6}
      - {from: pbx-a, to: alice, label: answered (200 OK), time: "0.0088 s", at: 1.2}
      - {from: alice, to: pbx-a, label: got it (ACK), time: "0.0091 s", at: 1.8}
  - caption: "6.0004 s: alice hangs up. The BYE goes one leg at a time, 6.0013 s on the trunk and 6.0022 s to bob, each with that leg's own Call-ID. Three Call-IDs, three dialogs, one phone call."
    send:
      - {from: alice, to: pbx-a, label: hang up (BYE), time: "6.0004 s", pdu: {proto: SIP BYE, Call-ID: "3c67bb1b-…"}}
      - {from: pbx-a, to: pbx-b, label: hang up (BYE), time: "6.0013 s", at: 0.6, pdu: {proto: SIP BYE, Call-ID: "IVE7Wk4e…"}}
      - {from: pbx-b, to: bob, label: hang up (BYE), time: "6.0022 s", at: 1.2, pdu: {proto: SIP BYE, Call-ID: "2dQy3h1U…"}}
    mark: {pbx-a: null, pbx-b: null}
```

```quiz
question: "bob's phone shows the caller as Alice, 1001. Does bob's side know alice's address?"
choices:
  - text: "Yes: it's in the From header"
    why: "The From carries alice's name and number with pbx-a's address, `sip:1001@10.0.10.10`. Her phone's address appears nowhere on the trunk."
  - text: "No: every request bob's side receives comes from a PBX, with a PBX's own Contact"
    correct: true
    why: "Each PBX ends the call in front of it and places a new one, so only the caller ID crosses. pbx-a's INVITE has `Contact: <sip:asterisk@10.0.10.10:5060>`."
  - text: "Yes: the RTP comes straight from alice"
    why: "Both PBXs keep the media here, so bob's RTP comes from pbx-b."
```

```quiz
question: "A third PBX sits between the two offices, also keeping the media. How many dialogs does a call from alice to bob use?"
choices:
  - text: "3"
    why: "That's two PBXs. Every back-to-back user agent in the path adds one more dialog."
  - text: "4"
    correct: true
    why: "alice to the first PBX, then one dialog between each pair of PBXs (two), then the last PBX to bob."
  - text: "1"
    why: "That would need SIP proxies, which forward requests within one dialog."
```

## Part 2 — The missing route

### The idea

Now the other direction. Office B's dial plan is meant to mirror office A's: its own numbers to its
own phones, the other office's numbers over the trunk. A trunk only works in a direction if the
calling PBX has a rule that sends those numbers to it.

### See it

**Predict:** what will bob hear, and what SIP response explains it?

```bash on:bob
phone call 1001
```

From a run of this lab:

```text
bob → pbx-b   INVITE sip:1001@10.0.20.10
pbx-b → bob   401 Unauthorized
     (bob sends the INVITE again, with his password digest)
pbx-b → bob   404 Not Found
```

bob authenticated fine: the `401` and his retry are the normal password check. pbx-b then had
nowhere to send 1001, so it answered `404 Not Found`. To see why, compare the two offices' `[office]`
contexts:

```show
title: A number with no pattern
text: Step through bob's call to 1001, and where pbx-b's dial plan looks for it.
simplifies: The dial plan is shown as a table of patterns; bob's 401 challenge is drawn in one step.
tables:
  "pbx-b: [office] patterns":
    columns: [pattern, goes to]
    rows: [["_2XXX", "PJSIP/2001 (a phone here)"]]
simulate:
  - caption: bob calls 1001. pbx-b challenges him, and he authenticates, as every phone does.
    send:
      - {path: [bob, r1, pbx-b], label: INVITE 1001, color: "#1c7ed6"}
      - {path: [pbx-b, r1, bob], label: 401 Unauthorized, color: "#c92a2a", at: 0.9}
      - {path: [bob, r1, pbx-b], label: INVITE + Authorization, color: "#1c7ed6", at: 1.8}
  - caption: pbx-b looks for a pattern matching 1001 in bob's context. _2XXX doesn't match a number starting with 1, and there is no other pattern, so the call ends here with 404 and never reaches the trunk. Task 2 adds the missing pattern.
    send:
      - path: [pbx-b, r1, bob]
        label: 404 Not Found
        color: "#c92a2a"
        pdu: {proto: SIP 404 Not Found, CSeq: INVITE}
```

```show
title: The two dial plans, as Asterisk prints them
text: The same comparison in each PBX's own words. Read which patterns each office has, then ask pbx-b about 1001 directly.
simplifies: Output from a fresh start of this lab, before Task 2. Nothing is trimmed but the blank lines.
scene:
  - type: terminal
    id: a
    host: "root@pbx-a"
    prompt: "#"
    from: "this lab, Dec 21 run, Asterisk 20 on pbx-a"
  - type: terminal
    id: b
    host: "root@pbx-b"
    prompt: "#"
    from: "this lab, Dec 21 run, Asterisk 20 on pbx-b"
simulate:
  - caption: "Office A's rules (its [office] context). Numbers of 1 and three more digits ring a phone here; numbers of 2 and three more go to office B over the trunk (office-b)."
    run:
      a:
        cmd: asterisk -rx "dialplan show office"
        out: |
          [ Context 'office' created by 'pbx_config' ]
            '_1XXX' =>        1. Dial(PJSIP/${EXTEN},20)                    [extensions.conf:4]
                              2. Hangup()                                   [extensions.conf:5]
            '_2XXX' =>        1. Dial(PJSIP/${EXTEN}@office-b,30)           [extensions.conf:7]
                              2. Hangup()                                   [extensions.conf:8]
          -= 2 extensions (4 priorities) in 1 context. =-
        hl: {"'_2XXX' =>        1. Dial(PJSIP/${EXTEN}@office-b,30)": info}
  - caption: "Office B's rules. One pattern only: numbers of 2 and three more ring a phone here. There is no rule that sends anything over the trunk."
    run:
      b:
        cmd: asterisk -rx "dialplan show office"
        out: |
          [ Context 'office' created by 'pbx_config' ]
            '_2XXX' =>        1. Dial(PJSIP/${EXTEN},20)                    [extensions.conf:4]
                              2. Hangup()                                   [extensions.conf:5]
          -= 1 extension (2 priorities) in 1 context. =-
        hl: {"-= 1 extension (2 priorities) in 1 context. =-": warn}
  - caption: "Ask pbx-b what it would do with 1001 in that context. It has nothing that matches: that is the 404 bob got. A good first check whenever a call ends in 404 before it leaves the PBX."
    run:
      b:
        cmd: asterisk -rx "dialplan show 1001@office"
        out: |
          There is no existence of 1001@office extension
          Command 'dialplan show 1001@office' failed.
        hl: {"There is no existence of 1001@office extension": bad}
```

```bash on:pbx-a
asterisk -rx "dialplan show office"
```

```bash on:pbx-b
asterisk -rx "dialplan show office"
```

```vendors
ios-xe:
  cmd: show dial-peer voice summary
  doc: https://www.cisco.com/c/en/us/support/docs/voice/ip-telephony-voice-over-ip-voip/211306-In-Depth-Explanation-of-Cisco-IOS-and-IO.html
```

In `extensions.conf` each rule is one line of the form `exten => <pattern>,<priority>,<application>`.
The priority is the step number: `1` is the first step, and a following `same => n,…` line is the
next step for the same pattern (`n` stands for "next"). For example, pbx-a's route to office B is:

```text
exten => _2XXX,1,Dial(PJSIP/${EXTEN}@office-b,30)
 same => n,Hangup()
```

`${EXTEN}` is the number that was dialed, and `30` is how many seconds to try before giving up. If
the call doesn't connect, the next step hangs up.

**Task 2.** Give office B a route for office A's numbers, so bob can call alice. Edit
`/etc/asterisk/extensions.conf` on `pbx-b`, then reload the dial plan:

```bash on:pbx-b
asterisk -rx "dialplan reload"
```

```vendors
ios-xe:
  cmd: |
    # a dial peer plays the part of the _1XXX pattern: numbers of 1 and three more digits go over the trunk (each . matches one digit or key)
    dial-peer voice 10 voip
     destination-pattern 1...
     session protocol sipv2
     session target ipv4:10.0.10.10
  doc: https://www.cisco.com/c/en/us/support/docs/voice/ip-telephony-voice-over-ip-voip/211306-In-Depth-Explanation-of-Cisco-IOS-and-IO.html
```

Call alice from bob again, or run **bob calls alice (1001) for 5 seconds** in **Tests**.

### What happened

With the route in place, the same call goes pbx-b → pbx-a (`INVITE sip:1001@10.0.10.10:5060`) and
on to alice.

Notice what pbx-a did *not* do: ask for a password. Its `identify` section recognized the source
address `10.0.20.10` as the `office-b` endpoint, and that endpoint has no `auth`. So anyone who can
send from that address gets the same trust. Part 3 deals with that.

```show
title: bob calls alice across the trunk
text: Step through the same call with office B's new route.
simplifies: The 401 challenges and the 100 Trying responses are left out.
tables:
  "pbx-b: [office] patterns":
    columns: [pattern, goes to]
    rows: [["_1XXX", "PJSIP/1001@office-a (trunk)"], ["_2XXX", "PJSIP/2001 (a phone here)"]]
simulate:
  - caption: 1001 now matches _1XXX, so pbx-b sends the call over the trunk.
    send:
      - {path: [bob, r1, pbx-b], label: INVITE 1001, color: "#1c7ed6"}
      - path: [pbx-b, r1, pbx-a]
        label: INVITE 1001
        color: "#1c7ed6"
        at: 1.2
        pdu: {proto: SIP INVITE, Request-URI: "sip:1001@10.0.10.10:5060", source: 10.0.20.10}
  - caption: pbx-a matches the source address 10.0.20.10 to its office-b endpoint, which has no auth, so it asks for nothing and calls alice. The trunk now works both ways, but on trust by address alone.
    ports: {"pbx-a:eth1": {text: "identify 10.0.20.10", tone: info}}
    send:
      - {path: [pbx-a, r1, alice], label: INVITE 1001, color: "#1c7ed6"}
```

```quiz
question: "pbx-b has the _1XXX route, but pbx-a's `from-trunk` context only reaches 1XXX. bob dials 3001. What happens?"
choices:
  - text: "The call goes over the trunk and pbx-a forwards it on"
    why: "pbx-b has no pattern for 3XXX at all, so the call never leaves office B."
  - text: "pbx-b refuses it with 404 Not Found"
    correct: true
    why: "Neither _1XXX nor _2XXX matches 3001, so it fails in bob's own PBX, exactly as 1001 did before Task 2."
  - text: "pbx-b rings bob's own phone"
    why: "A pattern has to match the dialed number; nothing sends unknown numbers to 2001."
```

## Part 3 — A trunk that asks for a password

### The idea

Office B now wants the trunk to prove who it is. A source address is easy to claim; a shared
secret is not. So pbx-b will challenge INVITEs from office A just as it challenges bob, and pbx-a
will answer with a shared username and password.

```show
title: Trust by address
text: How pbx-b decides a request is the trunk's today.
simplifies: Only the identify step is drawn; the dial plan runs after it.
start:
  ports: {"pbx-b:eth1": {text: "identify 10.0.10.10", tone: info}}
simulate:
  - caption: pbx-a's INVITE arrives from 10.0.10.10. pbx-b's identify section matches that address to its office-a endpoint, which has no auth, so the call goes straight to the dial plan.
    send:
      - path: [pbx-a, r1, pbx-b]
        label: INVITE 2001
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, source: 10.0.10.10, Authorization: (none)}
  - caption: Anything else that can send from 10.0.10.10 gets the same treatment. Nothing in the request proves it came from office A's PBX. That is the gap Task 3 closes.
```

### See it

In pbx-b's `pjsip.conf`, three sections are named `[office-a]`. Their `type=` line tells them apart:
`type=endpoint` (the trunk's settings), `type=aor` (its fixed contact) and `type=identify` (the
source-address match).

**Task 3.** On `pbx-b`, add an auth section for the trunk and point the `office-a` endpoint at it:

```text
[office-a-auth]
type=auth
auth_type=userpass
username=office-a
password=trunk-secret
```

| Line | Meaning |
|---|---|
| `[office-a-auth]` | the section's name, which the endpoint will point at |
| `type=auth` | this section holds credentials |
| `auth_type=userpass` | the credentials are a username and a plain password |
| `username=office-a`, `password=trunk-secret` | what the trunk must prove it knows |

Then add `auth=office-a-auth` in the `[office-a]` section that has `type=endpoint`. Reload:

```bash on:pbx-b
asterisk -rx "module reload res_pjsip.so"
```

**Predict:** alice calls bob now. What does she get?

```bash on:alice
phone call 2001
```

Then do the other half on `pbx-a`: an auth section with the same username and password (call it
`office-b-auth`), and `outbound_auth=office-b-auth` in its `[office-b]` endpoint. `auth=` says
"challenge whoever calls in on this endpoint"; `outbound_auth=` says "use these credentials when the
other side challenges me". Reload `res_pjsip` on pbx-a and call again.

### What happened

With the challenge on pbx-b but no credentials on pbx-a, from a run of this lab:

```text
alice → pbx-a   INVITE sip:2001@10.0.10.10
pbx-a → alice   401 Unauthorized                (alice authenticates, as always)
pbx-a → pbx-b   INVITE sip:2001@10.0.20.10:5060
pbx-b → pbx-a   401 Unauthorized
pbx-a → pbx-b   ACK
pbx-a → alice   403 Forbidden
```

pbx-b challenged the trunk with `401 Unauthorized`. pbx-a had nothing to answer the challenge with,
so it acknowledged the `401` (the `ACK`) and gave up on the trunk leg. Then it refused alice's call
with `403 Forbidden`. alice never learns why: the challenge was on a dialog she isn't part of.

With `outbound_auth` on pbx-a, pbx-a answers the challenge and the call goes through. The trunk's
retried INVITE carries:

```text
Authorization: Digest username="office-a", realm="asterisk",
  nonce="1797054468/b89b90fda9c9a17e5c9ad3eaafd31d4c", uri="sip:2001@10.0.20.10:5060",
  response="81383dc1b8ec27b72bfb7e92fbfa45cd", algorithm=MD5, qop=auth, nc=00000001, …
```

Read it field by field:

- `username` is the trunk's username from the auth section.
- `realm` and `nonce` were chosen by pbx-b in its `401`. The nonce is a fresh value from the
  server, so an answer made for one challenge doesn't fit the next (RFC 2617 §3.2.1).
- `uri` is the request being authorized.
- `response` is the proof: a hash, made with MD5 (Message Digest 5), of the password together with
  the nonce and the request.
- `qop=auth` ("quality of protection": authentication only) and `nc=00000001` (the nonce count:
  the first request sent with this nonce) are digest options from RFC 2617 §3.2.2.

As with a phone, the password itself never crosses the network: only the `response` does. pbx-b
still uses the source address to decide the request is the trunk's (the `identify`). Now it also
checks the trunk knows the secret.

```show
title: The trunk challenged, without and with credentials
text: Step through alice's call after Task 3's first half, then after the second.
simplifies: alice's own 401 challenge and the 100 Trying responses are left out.
scene:
  type: ladder
  parties: [alice, pbx-a, pbx-b, bob]
  from: "this lab's capture on the trunk, Asterisk 20 and pjsua"
start:
  mark: {pbx-b: {text: auth=office-a-auth, tone: warn}}
simulate:
  - caption: pbx-b now asks the trunk for a password (auth=office-a-auth) and challenges its INVITE, as it challenges bob.
    send:
      - {from: alice, to: pbx-a, label: call 2001 (INVITE), color: "#1c7ed6"}
      - {from: pbx-a, to: pbx-b, label: call 2001 (INVITE), color: "#1c7ed6", at: 1.2}
      - from: pbx-b
        to: pbx-a
        label: "prove it's you (401 Unauthorized)"
        color: "#c92a2a"
        at: 2.4
        pdu: {proto: SIP 401 Unauthorized, realm: asterisk, algorithm: MD5, qop: auth}
  - caption: pbx-a has no password to send for the trunk (no outbound_auth), so it has nothing to answer with. It acknowledges the 401, gives up on the trunk leg and refuses alice's call.
    send:
      - {from: pbx-a, to: pbx-b, label: got it (ACK), color: "#1c7ed6"}
      - {from: pbx-a, to: alice, label: refused (403 Forbidden), color: "#c92a2a", at: 1.0}
  - caption: With outbound_auth on pbx-a, the retried INVITE carries a digest, a hash of the trunk's password and pbx-b's nonce (the random challenge).
    mark: {pbx-a: {text: outbound_auth, tone: ok}}
    send:
      - from: pbx-a
        to: pbx-b
        label: "call again, with proof (INVITE)"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, username: office-a, realm: asterisk, response: "81383dc1b8ec27b7…"}
        new: [username, response]
  - caption: pbx-b checks the digest and goes on to the dial plan, which calls bob. His 200 OK is answered back along both legs. The trunk now needs both the right address and the shared secret.
    send:
      - {from: pbx-b, to: bob, label: call 2001 (INVITE), color: "#1c7ed6"}
      - {from: bob, to: pbx-b, label: answered (200 OK), color: "#2b8a3e", at: 1.0}
      - {from: pbx-b, to: pbx-a, label: answered (200 OK), color: "#2b8a3e", at: 2.0}
```

```quiz
question: "With pbx-b challenging the trunk and pbx-a holding no credentials, why did alice get `403 Forbidden` and not the `401`?"
choices:
  - text: "pbx-a is a back-to-back user agent: the 401 belongs to its own call to pbx-b, and alice's leg failed for her"
    correct: true
    why: "The challenge was addressed to pbx-a. alice couldn't answer it with the trunk's password even if she were asked, so pbx-a ends her call with its own final response."
  - text: "alice's password was wrong"
    why: "alice's own challenge on her leg succeeded; the call reached the trunk before it failed."
  - text: "pbx-b sent the 403 straight to alice"
    why: "pbx-b only talks to pbx-a on the trunk. It never sees alice's leg."
```

```quiz
question: "Office B adds auth but keeps the identify section. What does the identify still do?"
choices:
  - text: "Nothing: auth replaces it"
    why: "pbx-b still has to pick which endpoint's settings, context and password apply to the request, and it does that by source address."
  - text: "It picks the office-a endpoint by source address; the password then proves the sender knows the trunk's secret"
    correct: true
    why: "identify decides who the request claims to be, auth checks it. Together, a spoofed address alone no longer gets a call through."
```

## Implementation notes

- Each PBX is configured by the shell script that started its node; the same `pjsip.conf` endpoint
  type serves phones and the trunk. The trunk endpoints use `direct_media=no`, so each PBX stays in
  the media path.
- The trunk runs over plain UDP between private addresses. A trunk to a carrier over the internet
  would normally use TLS for signaling and SRTP for media; this lab does neither.

## Summary

- A trunk joins two phone systems. Neither side registers here: each PBX has the other's address in
  its configuration.
- The dial plan decides where a call goes. A number that matches no pattern in the caller's context
  is refused with 404.
- You followed one call across two PBXs and counted three dialogs, each with its own Call-ID,
  because every PBX ends the call and places a new one.
- Only the caller's name and number cross the trunk. The other office never learns the phone's own
  address.
- A trunk works in a direction only if the calling PBX has a rule for it, and you added the one that
  was missing.
- You made the trunk prove a shared secret as well as come from the right address. One side sets the
  challenge, the other holds the credentials.
- A challenge on the trunk is between the two PBXs. A caller whose PBX cannot answer it sees only
  that the call was refused.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Trunk | a SIP connection between two phone systems | A trunk |
| Endpoint | Asterisk's entry for a phone or a trunk, with its settings | A trunk |
| Fixed contact | an address written in the configuration instead of learned from a registration | A trunk; Part 1 |
| Dial plan | the rules that decide where each number goes | The dial plan decides |
| Pattern | a rule's description of the numbers it matches | The dial plan decides; Part 2 |
| Context | a named group of rules, and the limit of what a caller can reach | The dial plan decides |
| Dialog | one SIP call between two ends, with one Call-ID | Two PBXs, three dialogs |
| Back-to-back user agent (B2BUA) | a server that ends one call and places another | Two PBXs, three dialogs |
| Trust by address | accepting a request because of where it was sent from | Who is calling?; Part 3 |
| Digest challenge | the 401 that asks the sender to prove it knows a secret | Who is calling?; Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-sip-trunk-between-pbxs
```

## Further consideration

1. In Part 3, pbx-a told alice `403 Forbidden`, not `401`. Why would passing on pbx-b's 401 to alice
   be wrong?
2. Office B's `from-trunk` context only reaches 2XXX. What could office A do with the trunk if it
   reached a carrier line instead?
3. Both PBXs keep the media. What would change in the RTP counts with `direct_media=yes` on both
   trunk endpoints, and what might stop it working between real offices?
4. A third office opens with numbers 3XXX. What do pbx-a and pbx-b each need?

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html): SIP: user agents and B2BUAs (§6), dialogs and Call-ID (§12), 401/403/404 (§21.4), digest authentication (§22) (Parts 1–3)
- [RFC 2617](https://www.rfc-editor.org/rfc/rfc2617.html): HTTP digest authentication, which SIP digest reuses: `nonce`, `qop`, `nc` (§3.2.1, §3.2.2) (Part 3)
- H. Kaplan and V. Pascual, ["A Taxonomy of Session Initiation Protocol (SIP) Back-to-Back User Agents", RFC 7092](https://www.rfc-editor.org/rfc/rfc7092.html), December 2013: §1 why the taxonomy was written (widely varying B2BUAs, calls crossing several); §3.2 no header guaranteed to be copied; §4.1 "SIP PBX" is a market term and can take any role (Concepts, Part 1, Introduction)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `endpoint`, `aor` with `contact`, `identify` with `match`, `auth` and `outbound_auth` (Parts 1–3)
- [Asterisk documentation: pattern matching in the dialplan](https://docs.asterisk.org/Configuration/Dialplan/Pattern-Matching/): `_` patterns and `X` (Part 2)
- [Asterisk documentation: contexts, extensions and priorities](https://docs.asterisk.org/Configuration/Dialplan/Contexts-Extensions-and-Priorities/): the `exten =>` line, priorities and `n` (Part 2)
- [Asterisk documentation: the Dial application](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/Dial/): the timeout argument in seconds (Part 2)
- [Asterisk source: `pjsip show contacts`](https://github.com/asterisk/asterisk/blob/master/res/res_pjsip/location.c): the Contact, Hash, Status and RTT(ms) columns (Part 1)
