# SIP registration and a first call

## Introduction

**What it is and the problem it solves.** A phone call over an Internet Protocol (IP) network is two
separate conversations. One sets the call up and tears it down: that is signaling, and in this
module it is the Session Initiation Protocol (SIP). The other carries the sound, in
Real-time Transport Protocol (RTP) packets. Before any call, though, the phone system has to know
where each phone is, because a phone's IP address can change. So a SIP phone first registers: it
tells the phone system where it can be reached, and proves who it is.

**Where it came from.** The readings told the background. `voip-reading-voice-over-ip-basics` told
how packet voice began on the Advanced Research Projects Agency Network
(ARPANET) in the 1970s, and `voip-reading-sip-fundamentals` how SIP
grew from a 1996 protocol for inviting people to conferences into Request for Comments (RFC) 3261, published in June
2002.
This lab adds the story of the phone system you'll use in most labs of the module. Asterisk began
in 1999, when Mark Spencer, then finishing a computer engineering degree, wrote his own phone
system. His company, Linux Support Services, became Digium in 2001, and Sangoma Technologies
completed its acquisition of Digium in 2018.

**Where it's used today.** The SIP you capture here is not only an office protocol. Voice over LTE
(VoLTE), the voice service of 4G mobile networks, carries its calls through the IP Multimedia
Subsystem (IMS), and a VoLTE phone reaches the IMS with SIP, as the mobile industry's
voice profile sets out (`voip-reading-mobile-voice` tells that story).

**Where this lab fits.** This is the first hands-on lab of the IP telephony module, after the twelve
readings that end with `voip-reading-mobile-voice`. It captures for real the registration, the call
ladder and the offer and answer those readings describe. Next come `voip-rtp-quality-jitter-and-loss`,
which measures call quality, and `voip-sip-proxy-kamailio`, which puts a SIP proxy between the phones.

## Before you start

- `voip-reading-sip-call-flow`: the call ladder this lab captures for real.
- `basics-linux`: enough shell to run commands and write an answer into a file.

## Scenario

A small office has just got a phone system that runs over its data network: an IP (Internet
Protocol) phone system. It has two desk phones, `alice` (extension 1001) and `bob` (extension
1002). Each sits on its own LAN (local area network).

A third box runs the phone system itself: a PBX (private branch exchange). A PBX is the office's own
phone switch. It knows every extension and connects the calls. Here it is Asterisk, and it sits on
the server LAN. One router, `r1`, joins the three LANs.

Everything is configured and working: both phones register when the lab starts, and alice can call
bob. Your job is to look inside. You'll do four things:

1. Watch a phone prove who it is to the PBX (Part 1).
2. Follow a call from the first message to the last (Part 2).
3. Read how the two ends agree where the voice goes (Part 3).
4. Change one setting on the PBX and see the voice take a completely different path (Part 4).

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 `10.0.1.1/24` → alice; eth3 `10.0.2.1/24` → bob |
| `pbx` | Asterisk 20 PBX: keeps the registrations, connects the calls, relays the voice | `10.0.10.10/24`, gateway `10.0.10.1` |

### What's real here

The signaling and the voice packets in this lab are real. Asterisk is the same PBX software many
offices run, and every message you capture really crossed the links. Two things stand in for the
real world:

- **The phones are programs, not handsets.** `alice` and `bob` run `pjsua`, a command-line phone
  from the open-source pjproject. They have no speakers or microphones. Each one plays a test tone
  into its calls instead: alice a 440 Hz tone and bob a 660 Hz tone, so a capture can always tell
  whose voice is whose.
- **Nobody picks up.** bob's phone answers every call by itself, at once. A real desk phone would
  ring and wait for a person. Part 2 shows what that changes in the call.

Everything runs on one computer, over short virtual links. So the times you'll measure are tiny,
fractions of a millisecond. Across a real office or the Internet they would be longer.

### Your tools

- **Terminals.** Click a node to open its shell. On `alice` and `bob`, the `phone` command drives
  the phone. On `pbx`, `asterisk -rx "<command>"` runs one Asterisk command (Part 1 explains the
  options), or `asterisk -rvvv` opens its live console; leave it with `exit`.
- **Capture.** Pick a link and watch the packets crossing it, decoded. The **SIP** preset shows
  only the call signaling, the Session Initiation Protocol (SIP) messages; **Voice** shows the signaling and the voice packets together (the
  Concepts below explain both). Start the capture *before* the call: the decoder recognizes the
  voice packets from the call setup it saw first.
- **Tests.** One-click buttons that run a command for you, such as **Who is registered?**.

The `phone` command on `alice` and `bob`:

```text
phone status            registration state and calls in progress
phone call 1002         call a number at the PBX (600: echo test, 700: a greeting)
phone hangup            hang up
phone register          send a fresh REGISTER now
```

Tasks 1 and 2 ask you to find a value and write it into a file on `alice`, under `/root/answers/`.
Task 3 changes the PBX.

## Concepts for this lab

This is the short version, just what this lab uses. The readings `voip-reading-sip-fundamentals`,
`voip-reading-sip-call-flow` and `voip-reading-sdp-and-rtp` explain each idea in depth.

### Signaling and media are separate

**The gist:** a phone call over IP is two separate conversations. One sets the call up and tears it
down. The other carries the sound.

The first conversation is the *signaling*. It finds the other phone, rings it, answers and hangs
up. Its protocol is **SIP** (Session Initiation Protocol), defined in Request for Comments
(RFC) 3261. SIP messages are lines of plain text that look a lot like the requests a web browser
sends, in HTTP (Hypertext Transfer Protocol). SIP carries no sound at all.

The second conversation is the *media*: the sound itself. It travels in **RTP** (Real-time Transport
Protocol, RFC 3550). RTP is a steady stream of small UDP (User Datagram Protocol) packets. Each one
holds a few milliseconds of voice, encoded by a **codec** (the coder-decoder that turns sound into
bytes and back).

Think of booking a table at a restaurant by phone, then driving there. The booking call and the
drive go by different routes. In the same way, SIP and RTP don't have to take the same path. In
this lab SIP always goes through the PBX. Where the RTP goes is the question of Part 4.

### Requests, responses and dialogs

SIP works in questions and answers. A **request** asks for something, and its first word is the
*method*. This lab uses four:

| Method | Asks for |
|---|---|
| `REGISTER` | "Note where I can be reached." |
| `INVITE` | "Start a call with me." |
| `ACK` | "I got your final answer to my INVITE." (acknowledgment) |
| `BYE` | "End this call." |

A **response** answers a request with a three-digit status code, grouped like the web's codes:

- `1xx` *provisional*, "working on it": `100 Trying`, `180 Ringing`.
- `2xx` *success*: `200 OK`.
- `4xx` *client error*: `401 Unauthorized`.

Each message carries a `CSeq` header: a sequence number and the method, such as `CSeq: 7384 INVITE`.
A request and all its responses share the same `CSeq`, so you can pair them up in a capture.

A successful INVITE creates a **dialog**: the lasting relationship between the two ends for the
length of the call. The `ACK` confirms it and the `BYE` ends it. Each dialog has its own `Call-ID`
header and its own run of `CSeq` numbers.

**Why the INVITE needs three messages when other requests need two.** Most SIP requests are
answered at once, so a request and its response are enough. An INVITE is different: a person has to
pick up, and that can take many seconds. The authors of RFC 3261 say these long delays "argue for a
three-way handshake", which is why the caller closes every INVITE with an ACK
([RFC 3261 §17](https://www.rfc-editor.org/rfc/rfc3261.html#section-17)).

The spec also explains a detail you will see in Part 2's capture. After a 200 OK, the ACK is not
part of the INVITE's transaction but counts as its own. The reason is that every 200 OK must reach
the caller: the answering side alone keeps resending it until the ACK arrives, and the caller alone
sends that ACK.

**Where SIP's look comes from.** RFC 3261 says SIP is "based on an HTTP-like request/response
transaction model" and reuses much of HTTP/1.1's message syntax, which is why the messages in this
lab read like web requests. It adds at once that "SIP is not an extension of HTTP" ([RFC 3261 §4 and
§7](https://www.rfc-editor.org/rfc/rfc3261.html#section-7)).

### Registration: the PBX's address book

A phone's number doesn't change, but the address of the device answering it can. So the PBX keeps
an address book that the phones themselves keep up to date.

- The phone's lasting name is its *address of record*: `sip:1001@10.0.10.10` for alice.
- A `REGISTER` request tells the PBX's **registrar** (the part that keeps the address book): "you
  can reach 1001 at `sip:1001@10.0.1.11:5060` for the next 300 seconds".
- The registrar stores that pairing, called a *binding*. Asterisk calls each binding a *contact*.
- When someone calls 1001, the PBX looks up the contact and sends the call there.
- The phone sends a fresh REGISTER before the 300 seconds run out.

**Why a binding runs out instead of lasting until the phone says goodbye.** RFC 3261 calls
registrations "soft state": they expire unless refreshed, and a phone can also remove one early by
asking for an expiry of 0 ([RFC 3261 §10.2.2](https://www.rfc-editor.org/rfc/rfc3261.html#section-10.2.2)).
That choice means a phone that loses power or its network simply drops out of the address book on
its own, with no message needed. The registrar also gets a say in the interval. It may answer a
request for too short an interval with 423 Interval Too Brief and a Min-Expires header.

The spec's reason is that letting the registrar set the interval protects it against excessively
frequent refreshes, while limiting the state it must keep and making stale registrations less
likely. The same section asks registrars
to accept brief registrations, since services such as follow-me depend on them
([RFC 3261 §10.3](https://www.rfc-editor.org/rfc/rfc3261.html#section-10.3)). The trade-off is traffic
against freshness: a short interval means more REGISTERs, a long one means calls sent to a phone
that left long ago.

### SDP offer and answer

Before any voice flows, the two ends must agree on two things: *where* to send the RTP, and *which
codec* to encode it in. They agree with **SDP** (Session Description Protocol, RFC 8866). SDP is a
short text description carried in the body of a SIP message.

The agreement takes two steps (RFC 3264):

1. The caller's INVITE holds an *offer*: "send my audio to this address and port, in one of these
   codecs".
2. The `200 OK` that answers it holds the *answer*: the other side's own address and port, and the
   codec it picks from the list.

Each side then sends RTP to the address the *other* side gave.

## Part 1 — A phone proves who it is

### The idea

**The problem.** Anyone can send a REGISTER saying "I'm 1001, send my calls here". If the PBX
believed it, a stranger could steal alice's calls. But the phone can't simply send its password
either: SIP here is plain text, so anyone on the LAN could read it.

**The fix.** The PBX asks a question that only someone who knows the password can answer, without
the password ever crossing the wire. This is **digest authentication** (RFC 3261 §22, which borrows
the HTTP digest scheme of RFC 7616). It works in three moves:

1. The PBX replies to the first REGISTER with a *challenge*. The challenge holds a **nonce**: a
   random value used once, so an old answer can't be replayed.
2. The phone feeds its username, its password, the nonce and the request into a **hash**: a
   calculation that turns any input into a fixed-length fingerprint and can't be run backwards. It
   sends only the result.
3. The PBX does the same calculation with the password it has on file. If the two results match,
   the phone knew the password.

It's like a bank teller who reads you a random word and asks you to mix it with your secret code
in your head and say the result. The teller can check the answer, and an eavesdropper learns
nothing reusable. Unlike the teller, though, the eavesdropper could still try guessing a weak
password offline from what they heard (the second quiz below comes back to this).

```show
title: A REGISTER, challenged and answered
text: Step through alice's registration. Each step shows one SIP message and the fields that matter.
simplifies: Only the headers this Part is about; Via, From, To and Call-ID are left out.
scene:
  type: ladder
  parties: [alice, pbx]
  from: "this lab's capture on alice–r1, Asterisk 20 and pjsua"
tables:
  "pbx: contacts":
    columns: [number, "where it is (contact)", "time left (expires)"]
    rows: []
simulate:
  - caption: alice asks the PBX to send calls for 1001 to her address, for the next 300 seconds. This first REGISTER carries no credentials.
    send:
      - from: alice
        to: pbx
        label: here I am (REGISTER)
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, CSeq: 45430 REGISTER, Contact: "sip:1001@10.0.1.11:5060", Expires: 300}
        tag: [CSeq, Expires]
  - caption: Anyone could have sent that. The PBX answers 401 with a challenge, a fresh random nonce the phone must mix into its answer.
    send:
      - from: pbx
        to: alice
        label: "prove it's you (401 Unauthorized)"
        color: "#c92a2a"
        pdu: {proto: SIP 401 Unauthorized, CSeq: 45430 REGISTER, nonce: "1797051806/e710c52c…", algorithm: MD5, qop: auth}
        tag: [CSeq, nonce]
  - caption: alice sends the same REGISTER again, one CSeq higher, with a hash of her username, password, the nonce and the request. The password stays on the phone.
    send:
      - from: alice
        to: pbx
        label: again, with proof (REGISTER)
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, CSeq: 45431 REGISTER, username: "1001", nonce: "1797051806/e710c52c…", response: "9282a8ffaa3ac3cf9f…"}
        new: [CSeq, username, response]
        tag: [CSeq, response]
  - caption: The PBX computes the same hash from the password it has on file and gets the same response. It stores the binding and answers 200 OK. alice is registered, so calls for 1001 now go to 10.0.1.11.
    send:
      - from: pbx
        to: alice
        label: registered (200 OK)
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, CSeq: 45431 REGISTER, Contact: "sip:1001@10.0.1.11:5060", expires: 299}
    tables: {"pbx: contacts": {set: [["1001", "sip:1001@10.0.1.11:5060", "299 s"]]}}
```

### See it

First, look at the PBX's address book: which phones has it heard from, and where are they?
Run **Who is registered?** from the **Tests** panel, or type:

```bash on:pbx
asterisk -rx "pjsip show contacts"
```

```vendors
ios-xe:
  cmd: |
    # Cisco Unified CME, registering SIP phones
    show voice register all
  doc: https://www.cisco.com/c/en/us/support/docs/unified-communications/unified-communications-manager-express/213929-troubleshoot-ip-phone-registration-issue.html
```

```text
  Contact:  1001/sip:1001@10.0.1.11:5060;ob                e8419280b5 NonQual         nan
  Contact:  1002/sip:1002@10.0.2.12:5060;ob                7cdecc7b02 NonQual         nan
```

The command has three parts:

| Part | Meaning |
|---|---|
| `asterisk -r` | connect to the Asterisk that is already running, instead of starting a new one |
| `-x "…"` | run this one Asterisk command, print its output and exit |
| `pjsip show contacts` | list every binding the registrar holds (`pjsip` is Asterisk's SIP module) |

Each output line is one binding, read left to right:

| Column | alice's line | Meaning |
|---|---|---|
| address of record / contact | `1001/sip:1001@10.0.1.11:5060;ob` | extension `1001` can be reached at `10.0.1.11`, port 5060. The `;ob` is part of the contact address the phone sent; this lab doesn't use it. |
| hash | `e8419280b5` | the start of an identifier Asterisk computes for this binding; ignore it |
| status | `NonQual` | the PBX isn't sending its own keep-alive checks to the phone; nothing here asks it to |
| round-trip time | `nan` | "not a number": with no keep-alive checks, there is no time to show |

That's the result of a registration. Now watch one happen. Open **Capture** on the `alice`–`r1`
link with the **SIP** preset, then:

```show
title: alice registers, live
text: Press ▶ Live, then run phone register on alice. The four messages cross the alice–r1 link.
live:
  link: alice:eth1
  filter: udp port 5060
  match: REGISTER|401|200
```

```bash on:alice
phone register
```

`phone register` makes alice's phone send a fresh REGISTER now, instead of waiting for its
300 seconds to run low. Four messages appear, all within about a millisecond. Each line shows the
first line of the message, its `CSeq`, and which way it went:

```text
REGISTER sip:10.0.10.10        CSeq: 45430 REGISTER     alice → pbx
SIP/2.0 401 Unauthorized       CSeq: 45430 REGISTER     pbx → alice
REGISTER sip:10.0.10.10        CSeq: 45431 REGISTER     alice → pbx
SIP/2.0 200 OK                 CSeq: 45431 REGISTER     pbx → alice
```

Notice the pairs: the first REGISTER and the `401` share CSeq 45430; the second REGISTER and the
`200 OK` share 45431. Open the `401 Unauthorized`. Its challenge is one header (the nonce will
differ):

```text
WWW-Authenticate: Digest realm="asterisk",nonce="1797051806/e710c52c2f4fb2d020b149a95f666d3d",
                  opaque="676ebd4e6b28ffac",algorithm=MD5,qop="auth"
```

The header lists its settings as `name=value` pairs, separated by commas. `Digest` names the
scheme; the other fields are explained under "What happened" below.

**Task 1.** Write the challenge's `realm` into `/root/answers/realm` on `alice`. Replace
`<the realm>` with the value between the quotes; `echo` prints it and `>` writes it into the file:

```bash on:alice
echo <the realm> > /root/answers/realm
```

### What happened

The first REGISTER carried no credentials, so the PBX answered `401` with a challenge. Its two
key fields:

- **realm:** a name for the set of usernames and passwords to use. Here it is `asterisk`,
  Asterisk's default.
- **nonce:** the fresh random value the phone must mix into its answer.

The phone sent the same REGISTER again with the next CSeq number (45430 → 45431) and a new
header:

```text
Authorization: Digest username="1001", realm="asterisk", nonce="1797051806/e710…", uri="sip:10.0.10.10",
               response="9282a8ffaa3ac3cf9f…", …
```

The PBX computed the same hash from the password it has on file (`alice-secret`, in
`/etc/asterisk/pjsip.conf`), got the same `response`, and accepted: `200 OK`. That reply carries
the binding the PBX stored and how long it lasts:

```text
Contact: <sip:1001@10.0.1.11:5060;ob>;expires=299
```

The phone asked for 300 seconds (its `Expires: 300` header), and the PBX's reply gives the time
left on the binding: 299 seconds. Before it runs out, the
phone registers again, challenge and all. That's the whole of registration: the PBX now knows
where 1001 is, and Part 2 uses it.

<details class="deeper"><summary>Going deeper: the other fields in the challenge</summary>

- `algorithm=MD5` names the hash: MD5 (Message Digest 5).
- `qop="auth"` ("quality of protection") asks the phone to mix two more values into the hash: its
  own random value (`cnonce`, the client nonce) and a counter (`nc`). Both appear in the
  `Authorization` header (RFC 7616 §3.4).
- `opaque` is a value the PBX hands out and expects back unchanged in the answer (RFC 7616 §3.3).

</details>

```quiz
question: "alice's very first REGISTER got `401 Unauthorized`. What does that tell you?"
choices:
  - text: "alice's password is wrong"
    why: "The first REGISTER carried no credentials at all, so the PBX can't have checked a password yet. A wrong password shows up as a 401 to the *second*, answered REGISTER."
  - text: "Nothing is wrong: the PBX challenges every REGISTER that arrives without credentials"
    correct: true
    why: "Digest authentication starts with a challenge. The phone answers it in its next REGISTER, and that one gets `200 OK`."
  - text: "The PBX doesn't know number 1001"
    why: "The very same request succeeds once it carries a correct answer, so the PBX knows 1001 and has its password on file."
```

```quiz
question: "Someone on alice's LAN captures her second REGISTER. What do they get?"
choices:
  - text: "alice's password, in the Authorization header"
    why: "The header carries `response`, a hash of the password mixed with the nonce and the request, never the password itself."
  - text: "Nothing: SIP is encrypted"
    why: "SIP here is plain UDP. They can read every header: the numbers, the addresses, the realm, the nonce and the hash."
  - text: "The hash and everything around it, but not the password"
    correct: true
    why: "A fresh nonce makes that hash useless for a later challenge. A weak password could still be guessed offline from it, which is why real systems add encryption on top."
```

## Part 2 — A call, from INVITE to BYE

### The idea

**Setting up a call** takes three messages, a three-way handshake:

1. The caller sends **INVITE**.
2. The callee eventually answers **200 OK**.
3. The caller confirms with **ACK**.

**Hanging up** is a **BYE** and its `200 OK`.

**The PBX in the middle.** You might expect the PBX to pass alice's INVITE on to bob. It doesn't.
A PBX is a *back-to-back user agent* (B2BUA). It answers alice's call itself, places a second,
separate call to bob, and joins the two. Think of a receptionist who takes your call on one line,
dials bob on another, and connects the two lines. So you'll see two dialogs, alice–PBX and
PBX–bob, each with its own Call-ID and its own CSeq numbers.

```show
title: One call, two dialogs
text: Step through alice's call to bob. The table follows the two conversations the PBX holds, one with each phone. SIP calls each one a dialog.
simplifies: Each request's responses are drawn right after it; the real gaps are fractions of a millisecond (the capture below has the times). bob's 100 Trying is left out.
scene:
  type: ladder
  parties: [alice, pbx, bob]
  from: "this lab's capture on pbx–r1, Asterisk 20 and pjsua"
tables:
  "pbx: dialogs":
    columns: ["conversation (dialog)", "request no. (CSeq)", state]
    rows: []
simulate:
  - caption: alice's first call request (INVITE) is challenged, like her REGISTER. Every final answer to an INVITE is acknowledged, so she sends an ACK, then the INVITE again with credentials.
    send:
      - from: alice
        to: pbx
        label: call 1002 (INVITE)
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:1002@10.0.10.10", CSeq: 7383 INVITE}
      - {from: pbx, to: alice, label: "prove it's you (401 Unauthorized)", color: "#c92a2a", at: 0.9}
      - {from: alice, to: pbx, label: got it (ACK), color: "#1c7ed6", at: 1.8}
  - caption: The authenticated INVITE (CSeq 7384) gets 100 Trying at once. That only means "the PBX has it, stop resending".
    send:
      - from: alice
        to: pbx
        label: "call again, with proof (INVITE)"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:1002@10.0.10.10", CSeq: 7384 INVITE}
        new: [CSeq]
      - {from: pbx, to: alice, label: working on it (100 Trying), color: "#868e96", at: 0.9}
    tables: {"pbx: dialogs": {set: [["alice–pbx", "7384", "being set up"]]}}
  - caption: The PBX doesn't pass alice's INVITE on. It works as a back-to-back user agent (B2BUA) and places its own call to the address bob registered, with its own CSeq and Call-ID.
    send:
      - from: pbx
        to: bob
        label: call bob (INVITE)
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:1002@10.0.2.12:5060;ob", CSeq: 25763 INVITE}
        new: [Request-URI, CSeq]
    tables: {"pbx: dialogs": {set: [["pbx–bob", "25763", "being set up"]]}}
  - caption: bob answers 200 OK, and the PBX acknowledges with ACK. The pbx–bob dialog is up.
    send:
      - {from: bob, to: pbx, label: answered (200 OK), color: "#2b8a3e"}
      - {from: pbx, to: bob, label: got it (ACK), color: "#1c7ed6", at: 0.9}
    tables: {"pbx: dialogs": {set: [["pbx–bob", "25763", "confirmed"]]}}
  - caption: Only now does the PBX answer alice. Her ACK confirms the second dialog.
    send:
      - {from: pbx, to: alice, label: answered (200 OK), color: "#2b8a3e"}
      - {from: alice, to: pbx, label: got it (ACK), color: "#1c7ed6", at: 0.9}
    tables: {"pbx: dialogs": {set: [["alice–pbx", "7384", "confirmed"]]}}
  - caption: alice hangs up. Her BYE ends her dialog, and the PBX ends its own dialog with bob. Each BYE gets a 200 OK (not drawn). Both dialogs are gone, and the call is over.
    send:
      - {from: alice, to: pbx, label: hang up (BYE), color: "#c92a2a", pdu: {proto: SIP BYE, CSeq: 7385 BYE}}
      - {from: pbx, to: bob, label: hang up (BYE), color: "#c92a2a", at: 0.9, pdu: {proto: SIP BYE, CSeq: 25764 BYE}}
    tables: {"pbx: dialogs": {del: ["alice–pbx", "pbx–bob"]}}
```

### See it

Capture on the `pbx`–`r1` link with the **SIP** preset. Every message to or from the PBX crosses
this link, so it sees both legs of the call. Then run **alice calls bob for 5 seconds** from the
**Tests** panel, or type the two commands below: `phone call 1002` dials bob's extension, and
`phone hangup` ends the call a few seconds later.

```show
title: Both legs of a call, live
text: Press ▶ Live, then run the alice calls bob test. Both dialogs cross the pbx–r1 link.
live:
  link: pbx:eth1
  filter: udp port 5060
  match: INVITE|100|200|ACK|BYE|401
```

```bash on:alice
phone call 1002
```

```bash on:alice
phone hangup
```

The capture, trimmed to one line per message. The columns are: the time in seconds from the first
message, who sent it to whom, the message's first line, and its CSeq number.

```text
0.0000  alice → pbx    INVITE sip:1002@10.0.10.10             CSeq 7383
0.0005  pbx → alice    401 Unauthorized                        CSeq 7383
0.0006  alice → pbx    ACK                                     CSeq 7383
0.0007  alice → pbx    INVITE sip:1002@10.0.10.10             CSeq 7384
0.0013  pbx → alice    100 Trying                              CSeq 7384
0.0035  pbx → bob      INVITE sip:1002@10.0.2.12:5060;ob      CSeq 25763
0.0042  bob → pbx      100 Trying                              CSeq 25763
0.0046  bob → pbx      200 OK                                  CSeq 25763
0.0052  pbx → bob      ACK                                     CSeq 25763
0.0057  pbx → alice    200 OK                                  CSeq 7384
0.0059  alice → pbx    ACK                                     CSeq 7384
7.0015  alice → pbx    BYE                                     CSeq 7385
7.0018  pbx → alice    200 OK                                  CSeq 7385
7.0025  pbx → bob      BYE                                     CSeq 25764
7.0026  bob → pbx      200 OK                                  CSeq 25764
```

**Predict:** bob's phone answers by itself, at once (see "What's real here"). Compare this ladder
with the one in `voip-reading-sip-call-flow`. Which response that a real desk phone sends is
missing from bob, and why?

### What happened

- **The INVITE is challenged too.** The PBX won't place a call for just anyone, so alice's first
  INVITE gets the same `401` as her REGISTER did. Alice acknowledges the failed INVITE (every
  final response to an INVITE gets an ACK, RFC 3261 §17.1.1.3) and sends it again with
  credentials, CSeq 7384.
- **`100 Trying` is hop-by-hop.** The PBX sends it at once to tell alice "got it, stop
  retransmitting". It means nothing about bob yet.
- **The PBX places its own call.** Its INVITE to bob goes to the address in bob's registration,
  `10.0.2.12:5060`, with new CSeq numbers (25763) and a new Call-ID. That's the B2BUA at work: two
  dialogs, alice–PBX and PBX–bob.
- **No ringing.** bob's phone is set to answer at once (`--auto-answer 200` in its
  `/etc/pyite/phone.cfg`), so it goes straight from `100 Trying` to `200 OK`. A real desk phone
  would send `180 Ringing` and wait for a person.
- **Only then does alice get her 200 OK.** The PBX answers alice once bob has answered it. Both
  dialogs are up about 5 milliseconds after the authenticated INVITE (0.0059 − 0.0007 = 0.0052 s).
- **Hanging up mirrors it.** alice's BYE ends her dialog; the PBX ends its dialog with bob. In this
  capture the call lasted about 7 seconds, from the last ACK at 0.0059 s to the BYE at 7.0015 s.

Those times are short because nothing here is slow: no person picking up, no wide-area links. In
all, the ladder has 15 messages: 5 on alice's leg before the PBX turns to bob, 4 for bob's leg, 2 to
finish alice's leg, and 4 to hang up.

```quiz
question: "The PBX's INVITE to bob had CSeq 25763; alice's authenticated INVITE had 7384. Why are they unrelated?"
choices:
  - text: "The PBX is a back-to-back user agent: it placed a separate call, a new dialog with its own numbering"
    correct: true
    why: "Each dialog numbers its own requests. The PBX ended alice's INVITE at itself and started a second dialog with bob."
  - text: "CSeq is renumbered at every hop"
    why: "A device that only forwards SIP leaves CSeq alone (the proxy lab shows one). These differ because there are two dialogs."
  - text: "bob's phone chose the number"
    why: "The sender of a request picks its CSeq. bob only copies it into his responses."
```

```quiz
question: "When did alice receive her `200 OK`?"
choices:
  - text: "As soon as the PBX accepted her authenticated INVITE"
    why: "That moment produced `100 Trying`, which means only that the PBX has the request."
  - text: "Only after bob had answered the PBX"
    correct: true
    why: "The PBX answers alice's leg once its own leg to bob is answered, about 5 ms later here."
  - text: "Before the PBX sent its INVITE to bob"
    why: "Then alice would be connected to a call nobody had answered. The ladder shows the PBX's INVITE to bob first."
```

## Part 3 — Offer, answer and the voice packets

### The idea

The signaling is done, but no sound has moved yet. Where does the voice go? The answer is
already in the capture. The INVITE and the `200 OK` each carried an SDP body below their headers.
Read together, they tell you exactly which addresses and ports the RTP will use, and in which
codec, before a single voice packet is sent.

### See it

In the same capture, open alice's authenticated INVITE (CSeq 7384) and find its message body.
Each SDP line is one letter, `=`, and a value. The lines that matter (your ports may differ):

```text
c=IN IP4 10.0.1.11
m=audio 4000 RTP/AVP 0 96 97 98 3 99 8 9 120 121 122
a=rtpmap:0 PCMU/8000
a=rtpmap:8 PCMA/8000
a=rtpmap:9 G722/8000
a=rtpmap:120 telephone-event/8000
```

Read it line by line:

| Line | Says |
|---|---|
| `c=IN IP4 10.0.1.11` | *connection*: send media to the Internet (`IN`) IPv4 address `10.0.1.11` |
| `m=audio 4000 RTP/AVP 0 96 …` | *media*: an audio stream, to port 4000, carried as RTP under its standard profile for audio and video (`RTP/AVP`, RFC 3551); then the list of formats alice accepts, by number |
| `a=rtpmap:0 PCMU/8000` | *attribute*: format 0 is the codec PCM mu-law (PCMU), at 8000 samples a second |

The PBX's answer, in its `200 OK` to alice:

```text
c=IN IP4 10.0.10.10
m=audio 10052 RTP/AVP 0 120
a=rtpmap:0 PCMU/8000
a=ptime:20
```

**Predict:** to which address and port will alice send her voice? From which address and port
will she receive bob's?

Now capture on the `alice`–`r1` link with the **Voice** preset, call bob again, and open one RTP
packet. The decode shows its layers one under the other: Ethernet, IPv4, UDP, RTP. The UDP layer
has four fields: source port, destination port, `Length` and checksum (RFC 768).

```show
title: Signaling, then voice, live
text: Press ▶ Live, then call bob from alice. The INVITE and its answer come first; then the voice runs both ways, 50 packets a second each.
live:
  link: alice:eth1
  filter: udp
  match: INVITE|BYE|PCMU
```

**Task 2.** Write the `Length` field of one voice packet's UDP header into
`/root/answers/rtp-udp-length` on `alice`. Replace `<the UDP length>` with the number:

```bash on:alice
echo <the UDP length> > /root/answers/rtp-udp-length
```

### What happened

**The offer** (`m=` line) says: "send my audio to `10.0.1.11` port 4000, as RTP, in any of these
payload types". A *payload type* is the number that names a format. Two kinds exist:

- **Static numbers** have a fixed meaning. Payload type 0 is PCMU at 8000 samples per second,
  fixed by RFC 3551. PCMU is the G.711 codec in its mu-law form. G.711 is pulse code modulation
  (PCM): the plain digital voice of the traditional phone network.
- **Dynamic numbers**, 96 and up, mean whatever the `rtpmap` lines in this SDP say they mean.

alice offered eleven formats: voice codecs, plus `telephone-event` for sending keypad digits
(RFC 4733).

**The answer** picked one codec, PCMU, because the PBX allows only that for these phones
(`allow=ulaw` in `pjsip.conf`), and gave the PBX's own address: `10.0.10.10` port 10052. So alice
sends her voice *to the PBX*, and receives bob's voice *from the PBX*. The PBX's INVITE to bob
offered `10.0.10.10` port 10098, and bob answered with `10.0.2.12` port 4000. The PBX holds both
legs.

**The packet.** `a=ptime:20` asks for 20 ms of sound per packet. G.711 sends 8000 samples a
second, one byte each (64 kbit/s), so 20 ms is 160 bytes of voice. Add the 12-byte RTP header and
the 8-byte UDP header:

```text
UDP header   8 bytes
RTP header  12 bytes
G.711 voice 160 bytes  (20 ms × 8000 samples/s × 1 byte)
UDP Length  180 bytes
```

```figure
type: stack
title: One of alice's voice packets on the alice–r1 link
note: "RTP from RFC 3550 §5.1; 20 ms of G.711 is 160 bytes."
layers:
  - {name: Ethernet, bytes: 14}
  - {name: IPv4, bytes: 20, note: "10.0.1.11 → 10.0.10.10"}
  - {name: UDP, bytes: 8, note: "Length 180", highlight: true}
  - {name: RTP, bytes: 12, note: "payload type 0 (PCMU)"}
  - {name: G.711 voice, bytes: 160, note: "20 ms of sound"}
```

```figure
type: header
title: The RTP header on alice's voice packets
note: "Layout from RFC 3550 §5.1."
fields:
  - {name: Version, short: V, bits: 2, value: 2, about: "RTP version 2"}
  - {name: Padding, short: P, bits: 1, value: 0, about: "padding bytes at the end"}
  - {name: Extension, short: X, bits: 1, value: 0, about: "a header extension follows"}
  - {name: CSRC count, short: CC, bits: 4, value: 0, about: "contributing sources listed (a mixer's inputs)"}
  - {name: Marker, short: M, bits: 1, about: "set on the first packet of a talkspurt"}
  - {name: Payload type, short: PT, bits: 7, value: 0, highlight: true, about: "the codec: 0 is PCMU"}
  - {name: Sequence number, bits: 16, about: "one higher for every packet: shows loss and reordering"}
  - {name: Timestamp, bits: 32, about: "sampling instant: 160 higher every 20 ms packet at 8000 samples/s"}
  - {name: SSRC, bits: 32, about: "synchronization source: which stream this is"}
```

One packet every 20 ms is 1000 ÷ 20 = 50 packets a second in each direction. Measured over a
7-second call in this lab, the packets arrived on average 20.00 ms apart, with no loss. The
Ethernet frame is 214 bytes: 180 plus 20 bytes of IPv4 header and 14 of Ethernet.

So the two SDP bodies decided everything about the voice before it started: the codec (PCMU), the
packet size (20 ms, 180 bytes of UDP) and the addresses (each phone talks only to the PBX). Part 4
changes the addresses.

```show
title: Offer, answer, and where the voice goes
text: Step through the two SDP exchanges, then the voice they set up.
simplifies: The 401 challenge and the SIP headers are left out; only the SDP each message carries is shown.
tables:
  "RTP: who sends to where":
    columns: [sender, sends to]
    rows: []
simulate:
  - caption: alice's INVITE offers "send my audio to 10.0.1.11 port 4000", in any of eleven formats.
    send:
      - path: [alice, r1, pbx]
        label: INVITE (SDP offer)
        color: "#1c7ed6"
        pdu: {proto: SDP offer in INVITE, c=: IN IP4 10.0.1.11, m=: audio 4000, formats: "0 PCMU, 8 PCMA, 9 G722, … (11)"}
  - caption: Before it can answer alice, the PBX places its own call to bob, offering its own address. bob answers with his.
    send:
      - path: [pbx, r1, bob]
        label: INVITE (SDP offer)
        color: "#1c7ed6"
        pdu: {proto: SDP offer in INVITE, c=: IN IP4 10.0.10.10, m=: audio 10098}
      - path: [bob, r1, pbx]
        label: 200 OK (SDP answer)
        color: "#2b8a3e"
        at: 0.9
        pdu: {proto: SDP answer in 200 OK, c=: IN IP4 10.0.2.12, m=: audio 4000, format: 0 PCMU}
  - caption: The PBX answers alice with its own address too, and picks one format, PCMU, the only one it allows.
    send:
      - path: [pbx, r1, alice]
        label: 200 OK (SDP answer)
        color: "#2b8a3e"
        pdu: {proto: SDP answer in 200 OK, c=: IN IP4 10.0.10.10, m=: audio 10052, format: 0 PCMU, ptime: 20}
  - caption: Each side now sends RTP to the address the other side gave. alice's voice goes to the PBX, which relays it to bob; bob's comes back the same way. The table shows the result, the four one-way streams; every one of them starts or ends at the PBX.
    send:
      - path: [alice, r1, pbx]
        label: RTP
        color: "#e8590c"
        pdu: {proto: RTP, payload type: 0 PCMU, payload: 160 bytes, UDP length: 180}
      - {path: [pbx, r1, bob], label: RTP, color: "#e8590c", at: 0.9}
      - {path: [bob, r1, pbx], label: RTP, color: "#c2255c", at: 0.2}
      - {path: [pbx, r1, alice], label: RTP, color: "#c2255c", at: 1.1}
    tables:
      "RTP: who sends to where":
        set:
          - ["alice", "pbx 10.0.10.10:10052"]
          - ["pbx (alice's voice)", "bob 10.0.2.12:4000"]
          - ["bob", "pbx 10.0.10.10:10098"]
          - ["pbx (bob's voice)", "alice 10.0.1.11:4000"]
```

```show
title: The SDP each side wrote, as tcpdump prints it
text: A fresh capture on the PBX's link of one call from alice to bob. Each step is one message's first line, its CSeq and the SDP lines that pick the address, the port and the codec.
simplifies: "A second run of this lab, so the CSeq numbers and the PBX's ports differ from the capture above. tcpdump -A prints every header and SDP line; only these are kept, and the packet bytes before each message are cut."
scene:
  type: terminal
  host: "root@pbx"
  prompt: "#"
  from: "this lab, tcpdump -A on pbx eth1, Asterisk 20 and pjsua 2.14.1"
simulate:
  - caption: alice's authenticated INVITE. Her offer says "send my audio to 10.0.1.11 port 4000", in any of eleven formats; 0 is PCMU.
    run:
      cmd: tcpdump -l -n -A -i eth1 udp port 5060
      out: |
        18:22:31.414147 IP 10.0.1.11.5060 > 10.0.10.10.5060: SIP: INVITE sip:1002@10.0.10.10 SIP/2.0
        CSeq: 7031 INVITE
        m=audio 4000 RTP/AVP 0 96 97 98 3 99 8 9 120 121 122
        c=IN IP4 10.0.1.11
        a=rtpmap:0 PCMU/8000
        a=rtpmap:8 PCMA/8000
        a=rtpmap:9 G722/8000
        a=rtpmap:120 telephone-event/8000
      hl: {"m=audio 4000 RTP/AVP 0 96 97 98 3 99 8 9 120 121 122": info, "c=IN IP4 10.0.1.11": info}
  - caption: The PBX's own INVITE to bob, a new dialog. Its offer names the PBX's address and one voice codec, the only one it allows.
    run:
      out: |
        18:22:31.443707 IP 10.0.10.10.5060 > 10.0.2.12.5060: SIP: INVITE sip:1002@10.0.2.12:5060;ob SIP/2.0
        CSeq: 13175 INVITE
        c=IN IP4 10.0.10.10
        m=audio 10062 RTP/AVP 0 101
        a=rtpmap:0 PCMU/8000
        a=ptime:20
      hl: {"c=IN IP4 10.0.10.10": warn, "m=audio 10062 RTP/AVP 0 101": warn}
  - caption: bob answers with his own address and port.
    run:
      out: |
        18:22:31.450367 IP 10.0.2.12.5060 > 10.0.10.10.5060: SIP: SIP/2.0 200 OK
        CSeq: 13175 INVITE
        m=audio 4000 RTP/AVP 0 101
        c=IN IP4 10.0.2.12
        a=rtpmap:0 PCMU/8000
      hl: {"c=IN IP4 10.0.2.12": info}
  - caption: "Only then does the PBX answer alice, with its own address, a port of its own, and one codec: PCMU. alice will send her voice to 10.0.10.10 port 10056, the PBX, not to bob."
    run:
      out: |
        18:22:31.453310 IP 10.0.10.10.5060 > 10.0.1.11.5060: SIP: SIP/2.0 200 OK
        CSeq: 7031 INVITE
        c=IN IP4 10.0.10.10
        m=audio 10056 RTP/AVP 0 120
        a=rtpmap:0 PCMU/8000
        a=ptime:20
      hl: {"c=IN IP4 10.0.10.10": ok, "m=audio 10056 RTP/AVP 0 120": ok, "a=rtpmap:0 PCMU/8000": ok}
```

```quiz
question: "alice's INVITE said `c=IN IP4 10.0.1.11` and `m=audio 4000`. What does that ask for?"
choices:
  - text: "That alice will send her voice from 10.0.1.11 port 4000"
    why: "An SDP describes where its sender wants to *receive*. Where alice sends comes from the other side's answer."
  - text: "That the other side send its audio to 10.0.1.11 port 4000"
    correct: true
    why: "Each side sends RTP to the address the other side gave: here the PBX sends bob's voice to alice's port 4000."
  - text: "That bob's phone call alice back on port 4000"
    why: "SDP sets up the media stream, not another call; and bob never sees alice's SDP, because the PBX answers her itself."
```

```quiz
question: "With 40 ms of G.711 per packet (`ptime` 40) instead of 20, what would the UDP Length be?"
choices:
  - text: "180 bytes, the same"
    why: "The voice part doubles: 40 ms × 8000 samples/s × 1 byte is 320 bytes."
  - text: "340 bytes"
    correct: true
    why: "8 bytes of UDP header + 12 of RTP + 320 of voice. The headers stay the same size, which is why bigger packets waste less."
  - text: "360 bytes, twice as much"
    why: "Only the voice doubles. The UDP and RTP headers are the same 20 bytes on every packet."
```

## Part 4 — Which way does the voice go?

### The idea

**Why the voice detours today.** Signaling has to go through the PBX: it holds the
registrations and the *dial plan* (its rules for which number reaches whom). Voice doesn't. But
right now the PBX put *its own* address in both SDP answers, so every voice packet goes alice →
PBX → bob. Asterisk relays them in its `native_rtp` *bridge* (the piece that joins two call legs).
It forwards the packets between the legs without decoding them, but each one still crosses the
server LAN twice.

**How the PBX can step aside.** One setting changes this: `direct_media=yes`. Once both legs are
answered, Asterisk sends each phone a new INVITE on the dialog it already has. That is a
*re-INVITE*: same dialog, new SDP. Its SDP points at the *other phone*. The voice then flows phone
to phone, while SIP stays with the PBX.

### See it

Both phones use `direct_media=no` today. Check it for alice's endpoint (1001). `pjsip show
endpoint 1001` prints every setting of that phone's entry in the PBX, one per line. The `|` hands
that output to `grep`, which keeps only the line containing ` direct_media ` (the spaces around it
skip similar names):

```bash on:pbx
asterisk -rx "pjsip show endpoint 1001" | grep " direct_media "
```

```show
title: Today's voice path
text: With direct_media=no, every voice packet crosses the pbx–r1 link twice, once in and once out.
simplifies: One packet each way is drawn; the real stream is 50 a second in each direction.
start:
  ports: {"pbx:eth1": {text: relays RTP, tone: warn}}
simulate:
  - caption: alice's voice goes to the PBX, which sends it on to bob.
    send:
      - {path: [alice, r1, pbx], label: RTP, color: "#e8590c"}
      - {path: [pbx, r1, bob], label: RTP, color: "#e8590c", at: 1.6}
  - caption: bob's voice takes the same way back. So each second of the call, 50 packets each way cross the pbx–r1 link twice.
    send:
      - {path: [bob, r1, pbx], label: RTP, color: "#c2255c"}
      - {path: [pbx, r1, alice], label: RTP, color: "#c2255c", at: 1.6}
```

Capture on the `alice`–`r1` link with the **Voice** preset, call bob, and look at the RTP addresses.
Every packet is to or from `10.0.10.10`. Hang up.

**Task 3.** Let the phones send their voice to each other directly. On `pbx`, set
`direct_media=yes` for both phones and reload Asterisk's SIP stack:

- `sed -i 's/^direct_media=no/direct_media=yes/' …` edits the file in place (`-i`). The
  `s/old/new/` command replaces `direct_media=no` with `direct_media=yes`; `^` means "only at the
  start of a line". Both phones' sections have that line, so both change.
- `module reload res_pjsip.so` tells the running Asterisk to reload its SIP module
  (`res_pjsip`), which rereads `pjsip.conf`.

```bash on:pbx
sed -i 's/^direct_media=no/direct_media=yes/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
```

```vendors
ios-xe:
  cmd: |
    # CUBE: signaling stays on the router, media flows directly between the endpoints
    voice service voip
     media flow-around
  doc: https://cisco.com/c/en/us/support/docs/unified-communications/unified-border-element/214622-troubleshoot-no-audio-issues-with-hairpi.html
```

**Predict:** with the capture still running on the `alice`–`r1` link, what changes when alice
calls bob? Which SIP messages will be new?

Call bob again and watch both the SIP and the RTP. Run **Which bridge is the PBX using?** from the
**Tests** panel while the call is up; it runs `bridge show all` (the bridges joining call legs)
and `core show channels` (the call legs) on the PBX.

### What happened

The call starts exactly as before: the same INVITE, 401, 100, 200 and ACK on both legs, with the
PBX's own address in the SDP. Then, half a millisecond after the last ACK, the PBX sends two more
INVITEs on the dialogs that already exist:

```text
0.0055  pbx → alice    INVITE sip:1001@10.0.1.11:5060;ob   SDP: c=IN IP4 10.0.2.12  m=audio 4006
0.0056  pbx → bob      INVITE sip:10.0.2.12:5060           SDP: c=IN IP4 10.0.1.11  m=audio 4006
0.0059  alice → pbx    200 OK
0.0060  bob → pbx      200 OK
```

Each re-INVITE hands one phone the other phone's address: alice is told "send to `10.0.2.12`" (bob)
and bob "send to `10.0.1.11`" (alice). Each phone accepts with `200 OK`. From then on, on the
`alice`–`r1` link, RTP runs between `10.0.1.11` and `10.0.2.12` directly. In the call measured for this lab, about
400 packets went each way phone to phone, and the PBX saw none of them until the hangup.

The hangup has one new step too. Before ending bob's dialog, the PBX sends bob a re-INVITE that
points his media back at the PBX, and only then the BYE.

The bridge type in `bridge show all` still reads `native_rtp`: in Asterisk that one bridge
technology covers both cases, relaying packets locally or, with direct media, asking the phones to
send them to each other.

Why isn't direct media always on? Anything the PBX does *to* the voice needs the voice: recording a
call, playing music on hold, conferencing, converting between codecs, or relaying for a phone
behind NAT (network address translation) whose address the other side can't reach. With direct media the PBX can no longer see
or touch the audio: in the measured call, not one voice packet reached it.

```show
title: "Direct media: the PBX steps out of the voice path"
text: Step through what the PBX does once both legs are answered, and at the hangup.
simplifies: The call's first INVITEs and the 401 are left out, and one RTP packet stands for each stream.
start:
  ports: {"pbx:eth1": {text: relays RTP, tone: warn}}
tables:
  "alice sends RTP to":
    columns: [when, address]
    rows: [[after the answer, "10.0.10.10 (pbx)"]]
simulate:
  - caption: The call is answered exactly as before, with the PBX's address in both SDP answers, so the first voice packets go through the PBX.
    send:
      - {path: [alice, r1, pbx], label: RTP, color: "#e8590c"}
      - {path: [pbx, r1, bob], label: RTP, color: "#e8590c", at: 1.2}
  - caption: Half a millisecond after the last ACK, the PBX sends each phone a re-INVITE on its existing dialog. Each SDP points at the *other* phone.
    send:
      - path: [pbx, r1, alice]
        label: re-INVITE
        color: "#1c7ed6"
        pdu: {proto: SDP offer in re-INVITE, c=: IN IP4 10.0.2.12, m=: audio 4006}
      - path: [pbx, r1, bob]
        label: re-INVITE
        color: "#1c7ed6"
        pdu: {proto: SDP offer in re-INVITE, c=: IN IP4 10.0.1.11, m=: audio 4006}
  - caption: Both phones accept with 200 OK.
    send:
      - {path: [alice, r1, pbx], label: 200 OK, color: "#2b8a3e"}
      - {path: [bob, r1, pbx], label: 200 OK, color: "#2b8a3e"}
    tables: {"alice sends RTP to": {set: [[after the re-INVITE, "10.0.2.12 (bob)"]]}}
  - caption: Now the voice runs phone to phone through r1. The PBX still holds both dialogs, but no voice packet reaches it.
    ports: {"pbx:eth1": {text: SIP only, tone: ok}}
    send:
      - {path: [alice, r1, bob], label: RTP, color: "#e8590c"}
      - {path: [bob, r1, alice], label: RTP, color: "#c2255c", at: 0.3}
  - caption: At the hangup, the PBX first points bob's media back at itself with one more re-INVITE, then sends the BYE. In the end SIP never left the PBX, but for the whole conversation the voice went phone to phone.
    send:
      - {path: [alice, r1, pbx], label: BYE, color: "#c92a2a"}
      - {path: [pbx, r1, bob], label: re-INVITE, color: "#1c7ed6", at: 0.9}
      - {path: [pbx, r1, bob], label: BYE, color: "#c92a2a", at: 1.8}
```

```quiz
question: "With direct media on, a capture on the alice–r1 link during the call shows RTP between which addresses?"
choices:
  - text: "10.0.1.11 and 10.0.10.10"
    why: "That's before the re-INVITE, or with direct media off: the PBX's address in the SDP pulls the voice through it."
  - text: "10.0.1.11 and 10.0.2.12"
    correct: true
    why: "The re-INVITE gave alice bob's address, so her voice goes straight to him through r1, and his to her."
  - text: "No RTP at all: the voice no longer crosses that link"
    why: "alice is on that link, so her voice always crosses it. Only its other end changed, from the PBX to bob."
```

```quiz
question: "The office wants the PBX to record calls. Can it, with direct media on?"
choices:
  - text: "Yes: the PBX still has both dialogs"
    why: "The dialogs are signaling only. Recording needs the voice packets, and with direct media none reach the PBX."
  - text: "No, because the voice no longer passes through the PBX"
    correct: true
    why: "Recording, music on hold, conferencing and codec conversion all need the PBX in the media path, which is what direct_media=no keeps."
```

## Implementation notes

- The phones are `pjsua`, the command-line phone from pjproject 2.14, built without sound devices.
  `phone` writes pjsua's own command-line interface (CLI) commands (`call new`, `call hangup_all`, `acc reg`) to it; run
  `phone cli "?"` for the full list. pjsua's settings are in `/etc/pyite/phone.cfg`.
- The PBX's whole configuration is four files in `/etc/asterisk`: `pjsip.conf` (transport, phones,
  passwords), `extensions.conf` (the dial plan: 1001, 1002, 600 echo test, 700 greeting),
  `rtp.conf` (RTP ports 10000–10099) and `modules.conf`. Asterisk's own log is
  `/var/log/asterisk/messages`.
- The phones offer only UDP for SIP (`--no-tcp`): RFC 3261 §18.1.1 lets a phone switch to TCP
  (Transmission Control Protocol) for a large request, and the PBX here listens on UDP only.
- Timings in this workbook were measured in this lab. Yours will be close, not identical.

## Summary

- A phone call over IP is two conversations: SIP sets the call up and ends it, and RTP carries the
  voice.
- You watched alice's phone register. The PBX challenged the first request, the phone answered with
  a hash, and the password never crossed the wire.
- A registration is a binding from a lasting number to a current address. It runs out unless the
  phone refreshes it.
- You followed one call and found two dialogs, because the PBX ends alice's call and places its own
  call to bob.
- The offer and the answer said where the voice goes and in which codec before the first voice
  packet was sent.
- You worked out the size of a voice packet from its parts: 8 bytes of UDP, 12 of RTP and 160 of
  G.711 for 20 ms.
- With direct media on, the PBX re-invites both phones to send to each other. The signaling stays
  with the PBX, which can then no longer record or change the voice.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Signaling | the messages that set up and end a call | Signaling and media are separate |
| Media | the voice itself, carried in RTP | Signaling and media are separate |
| Registrar | the part of the PBX that keeps the address book of phones | Registration: the PBX's address book |
| Binding | one entry in that book: a number, an address and a lifetime | Registration: the PBX's address book |
| Digest authentication | proving a password with a hash of a fresh challenge | Part 1 |
| Nonce | the random value in the challenge, used once | Part 1 |
| Dialog | the relationship between two ends for the length of a call | Requests, responses and dialogs; Part 2 |
| Back-to-back user agent (B2BUA) | a box that ends one call and places a second one, then joins them | Part 2 |
| Offer and answer | the two SDP bodies that agree on addresses, ports and codec | SDP offer and answer; Part 3 |
| Payload type | the number in an RTP packet that names the codec | Part 3 |
| Direct media | voice that flows phone to phone while the PBX keeps the signaling | Part 4 |
| Re-INVITE | an INVITE on a dialog that already exists, to change its media | Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-sip-registration-and-first-call
```

## Further consideration

1. The registration lasts 300 seconds. What happens to calls for alice if her phone's address
   changes one minute after it registered? What could shorten that gap?
2. The MD5 (Message Digest 5) digest stops the password crossing the wire, but SIP here is plain UDP. What can someone
   on alice's LAN still see and do? Which reading in this module covers the fix?
3. With direct media on, the PBX can't record calls. Name two other features that break, and why.
4. alice offered eleven formats and the PBX accepted one. What would happen if the PBX allowed
   only `alaw` (payload type 8), and alice hadn't offered it?

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html): SIP: REGISTER (§10), INVITE and dialogs (§12–13), ACK for non-2xx responses (§17.1.1.3), UDP and TCP choice (§18.1.1), digest authentication (§22) (Parts 1, 2)
- J. Rosenberg, H. Schulzrinne, G. Camarillo, A. Johnston, J. Peterson, R. Sparks, M. Handley and E. Schooler, ["SIP: Session Initiation Protocol", RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html), June 2002: authors, obsoletes RFC 2543; §4 HTTP-like request/response model; §7 syntax shared with HTTP/1.1, "not an extension of HTTP"; §10.2.2 soft state and expiry 0; §10.3 423 and Min-Expires and their rationale; §17 why INVITE uses a three-way handshake and why the ACK to a 2xx is its own transaction (Concepts; Introduction)
- [RFC 7616](https://www.rfc-editor.org/rfc/rfc7616.html): HTTP digest access authentication: realm, nonce, qop (Part 1)
- [RFC 8866](https://www.rfc-editor.org/rfc/rfc8866.html): SDP: `c=`, `m=`, `a=rtpmap`, `a=ptime` (Part 3)
- [RFC 768](https://www.rfc-editor.org/rfc/rfc768.html): UDP header fields, including `Length` (Part 3)
- [RFC 3264](https://www.rfc-editor.org/rfc/rfc3264.html): the offer/answer model with SDP (Parts 3, 4)
- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html): RTP, the 12-byte fixed header (Part 3)
- [RFC 3551](https://www.rfc-editor.org/rfc/rfc3551.html): RTP audio profile: static payload types 0 (PCMU) and 8 (PCMA), 20 ms packets (Part 3)
- [ITU-T G.711](https://www.itu.int/rec/T-REC-G.711): pulse code modulation of voice: 8000 samples/s, 8 bits each (Part 3)
- [RFC 4733](https://www.rfc-editor.org/rfc/rfc4733.html): RTP payload for DTMF digits (`telephone-event`) (Part 3)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `direct_media`, `allow`, `rtp_symmetric` (Part 4)
- [asterisk(8) manual page](https://manpages.debian.org/testing/asterisk/asterisk.8.en.html): the `-r`, `-x` and `-v` options (Part 1)
- [Asterisk 20 source, `res/res_pjsip/location.c`](https://github.com/asterisk/asterisk/blob/20/res/res_pjsip/location.c): the columns of `pjsip show contacts` (contact, hash, status, RTT) (Part 1)
- [GNU sed manual](https://www.gnu.org/software/sed/manual/sed.html): `-i` (edit in place) and the `s` command (Part 4)
- [pjsua source and usage](https://github.com/pjsip/pjproject/tree/master/pjsip-apps/src/pjsua): the phone application the `phone` command drives (Implementation notes)
- [GSMA IR.92 v24.0](https://www.gsma.com/newsroom/wp-content/uploads//IR.92-v24.0-2.pdf): IMS Profile for Voice and SMS, §4.4.1: the phone reaches the IMS for SIP over the IMS well-known APN (Introduction)
- [A Brief History of the Asterisk Project](https://docs.asterisk.org/About-the-Project/A-Brief-History-of-the-Asterisk-Project/): 1999, Mark Spencer, a computer engineering student, wrote his own phone system; Linux Support Services renamed Digium in 2001 (Introduction)
- [Sangoma Completes Acquisition of Digium, The Fast Mode](https://www.thefastmode.com/solution-vendors-m-a/13296-uc-vendor-sangoma-completes-acquisition-of-digium): Sangoma completed its acquisition of Digium (reported 7 September 2018); Digium is the originator and main developer of Asterisk (Introduction)
