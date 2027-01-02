# PBX, SIP trunks and numbering: dial plans, E.164, ENUM, PAI and emergency calls

## Introduction

**The problem.** A Session Initiation Protocol (SIP) proxy can connect `sip:alice@atlanta.example.com` to
`sip:bob@biloxi.example.com`, but real companies need more than that. They need four-digit desk
extensions, voicemail, call queues, "Press 1 for Sales" menus, and a bridge to ordinary telephone
numbers on the **Public Switched Telephone Network (PSTN)**.

That is the job of a **Private Branch Exchange (PBX)** connected to a carrier over a **SIP trunk**.
The PBX sits in the middle of every call, matches dialed digits against a **dial plan**, and
hands external calls to the carrier. This lesson explains the pieces that tie an enterprise Voice
over Internet Protocol (IP) system—or VoIP—to the global phone network:

- how PBXs like Asterisk and FreeSWITCH route calls with dial-plan contexts and pattern rules;
- how SIP trunks and Direct Inward Dialing (DID) replace physical phone circuits, and how a PBX finds
  the carrier's servers in the Domain Name System (DNS), through Naming Authority Pointer (NAPTR)
  records and service records (SRV);
- how global numbering (**E.164**) and **E.164 Number Mapping (ENUM)** work;
- how carriers pass verified caller ID with **`P-Asserted-Identity`**, and how forwarded calls keep
  their history (`Diversion`, `History-Info`);
- how call limits, `OPTIONS` pings and failover keep trunks working, and how emergency calls reach
  the right dispatch center.

**Where it came from.** The module's first reading, `voip-reading-voice-over-ip-basics`, tells how
voice came to ride in packets, and the SIP readings show how a call is set up. The numbers those
calls end at are much older. AT&T created the North American Numbering Plan in 1947, and its use
began in 1951 ([NANPA](https://nanpa.com/about)). A PBX and its trunks still have to fit that plan,
and the world numbering plan, E.164, it sits inside. The newer pieces have their own histories:
ENUM, caller identity and VoIP emergency calling each get a "Going deeper" fold in their section.

**Where this lesson fits.** It is the seventh reading of the IP telephony module, after
`voip-reading-voice-quality-and-qos` and before `voip-reading-emergency-calling`, which takes the
emergency outline here much further. The hands-on side is `voip-sip-trunk-between-pbxs` and the
dial-plans series: `voip-dial-plans-e164`, `voip-dial-plans-trunk-failover` and
`voip-dial-plans-caller-id`.

## Before you start

- The SIP fundamentals and SIP call flow readings: registration with a digest challenge, a B2BUA and
  its two Call-IDs, provisional and final responses, and Timer B.
- What DNS does: a name is looked up and records of different types come back.
- The PSTN, the ordinary telephone network, as the network on the other side of a carrier.

## What a PBX does and how dial plans work

**The problem.** A company has 200 employees. They want to dial `1002` to reach Bob, hear voicemail
after 20 seconds, transfer calls to Accounting, and dial outside numbers—without exposing internal
IP addresses or letting outside callers abuse the company's phone bill.

**The fix.** A **PBX** (such as open-source **Asterisk** or **FreeSWITCH**) sits in the middle as
a **Back-to-Back User Agent (B2BUA)**. It hosts extensions, voicemail, Interactive Voice Response
(IVR) menus, and call queues. Every call ends on the PBX as one leg, and the PBX starts a second
leg by following its **dial plan**—a rule table that matches dialed digits, transforms them, and
picks the destination.

Two dial-plan ideas matter on every PBX:

1. **Contexts (security boundaries):** think of contexts as separate rooms with different doors.
   Internal desk phones sit in an `[internal]` context that can reach extensions *and* outbound
   trunks. Incoming trunk calls land in a separate `[from-trunk]` context that can **only** reach
   published external numbers—**Direct Inward Dialing (DID)**—or reception, never outbound trunks.
   Mixing those two contexts creates a classic toll-fraud relay.
2. **Pattern matching and digit manipulation:** if a user dials `9` plus a 10-digit North American
   number (`92065550100`), the dial plan strips the leading `9` and adds `+1`. That produces a
   standard E.164 number (`+12065550100`) before the PBX sends the `INVITE` to the carrier.

Here is an example Asterisk `extensions.conf` dial plan (adapted from the Asterisk documentation):

```text
Example — Asterisk dial plan (extensions.conf)
[internal]
; 4-digit internal extensions: ring for 20 s, then send to voicemail
exten => _1XXX,1,Dial(PJSIP/${EXTEN},20)
 same => n,VoiceMail(${EXTEN}@default,u)
 same => n,Hangup()

; Outbound North American call: dial 9 + 10 digits → strip 9, prepend +1
exten => _9NXXNXXXXXX,1,Set(CALLERID(num)=+12065550100)
 same => n,Dial(PJSIP/+1${EXTEN:1}@itsp-trunk)
 same => n,Hangup()

[from-trunk]
; Inbound DID +12065550199 routes only to Sales queue (cannot dial outbound!)
exten => +12065550199,1,Queue(sales)
 same => n,Hangup()
```

A quick key for reading those Asterisk pattern rules:

| Syntax | Meaning |
|---|---|
| `_` (leading underscore) | Marks a pattern rather than a literal extension number |
| `X` / `N` | `X` matches any digit `0`–`9`; `N` matches `2`–`9` (North American area and exchange codes cannot start with `0` or `1`) |
| `${EXTEN}` / `${EXTEN:1}` | The dialed number; `:1` slices off the first digit (stripping the leading `9`) |
| `1` / `same => n` | Step `1` runs first; `n` means "next step" in order |

### When two patterns match the same number

A real dial plan has many patterns, and one dialed number often matches several of them. Asterisk
does not take the first one written in the file. Its documentation on pattern matching gives the
rules it uses to sort them, so that **the most specific match wins**:

1. An exact extension (no `_`) always comes before any pattern.
2. Patterns are compared digit by digit, and the one with fewer possible matches for that digit sorts
   first. `N` (eight digits, 2 to 9) is more specific than `X` (ten digits), and a set like `[45]`
   (two digits) is more specific still.
3. The wildcard `.` (one or more of anything) sorts after every character set, and `!` (zero or more)
   sorts last of all.

The documentation's own example: with `_6XX1`, `_64XX`, `_640X`, `_6.`, `_64NX`, `_6[45]NX` and
`_6[34]NX` in one context, a caller dialing `6421` gets `_64NX`. `_640X` sorts first but needs a `0`
as the third digit, so it does not match; `_64NX` is the next one in the sorted list. The command
`dialplan show 6421@users` lists the matches in that order, best first, which is the quickest way to
check a dial plan you did not write.

Two habits follow from the same page. First, be careful with `.` and `!`: they match any character,
not only digits, so a caller can sometimes use them to reach routes you did not mean to open. Second,
end every extension with `Hangup()`. If Asterisk can't find the next step of the matched extension,
it looks for the same step in a *less* specific pattern, and the call can fall into a route meant for
other numbers.

```show
title: "Internal PBX call: B2BUA dialplan bridging ext 1001 to ext 1002"
text: "Extension 1001 dials 1002. Watch the PBX answer Alice's call as one SIP call and place a second, separate SIP call to Bob."
simplifies: "Both phones registered first. In this run the context is called office and the pattern is _100X (the example above uses [internal] and _1XXX). 100 Trying from Bob is left out, and … marks a shortened Call-ID. Times are seconds from Alice's first INVITE in a capture on the PBX."
scene:
  type: ladder
  parties: [{alice: "ext 1001 · alice"}, {pbx: "PBX · Asterisk 20"}, {bob: "ext 1002 · bob"}]
  from: "throwaway run: Asterisk 20.9.3 and pjsua 2.14.1 phones on pyite/voip, capture on the PBX"
tables:
  "PBX: two calls":
    columns: [leg, Call-ID, CSeq, state]
    rows: []
simulate:
  - caption: "Alice's phone sends INVITE sip:1002. The PBX doesn't know yet that it's her, so it challenges with 401 Unauthorized; her phone acknowledges."
    send:
      - {from: alice, to: pbx, label: "call 1002 (INVITE)", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, Request-URI: "sip:1002@192.0.2.2", Call-ID: "27591ac1-4ada…", CSeq: 3295 INVITE}}
      - {from: pbx, to: alice, label: "who are you? (401)", time: "0.0017 s", color: "#e8590c", at: 0.5}
      - {from: alice, to: pbx, label: "got it (ACK)", time: "0.0019 s", color: "#1c7ed6", at: 0.9}
  - caption: "She sends the INVITE again with her password digest, CSeq 3296. The PBX accepts it, says 100 Trying, and runs the dial plan: 1002 matches _100X, so Dial(PJSIP/1002,20)."
    send:
      - {from: alice, to: pbx, label: "call 1002, with credentials", time: "0.0021 s", color: "#1c7ed6"}
      - {from: pbx, to: alice, label: "working on it (100)", time: "0.0056 s", color: "#868e96", at: 0.6}
    tables: {"PBX: two calls": {set: [["leg 1: from alice", "27591ac1-4ada…", "3296", "running dial plan"]]}}
  - caption: "The PBX now places its own call to Bob's registered contact. It is a brand-new INVITE, with its own Call-ID, its own tags and its own CSeq, 20302. Bob's phone sees a call from the PBX, not from Alice's phone."
    send:
      - {from: pbx, to: bob, label: "call (new INVITE)", time: "0.0123 s", color: "#2b8a3e", pdu: {proto: SIP INVITE, Request-URI: "sip:1002@192.0.2.20:5060;ob", Call-ID: "f5JuptRFKX6EmZ…", CSeq: 20302 INVITE}, new: [Call-ID, CSeq]}
    tables: {"PBX: two calls": {set: [["leg 2: to bob", "f5JuptRFKX6EmZ…", "20302", "ringing"]]}}
  - caption: "Bob's phone answers 200 OK on leg 2, and the PBX acknowledges it."
    send:
      - {from: bob, to: pbx, label: "answered (200 OK)", time: "0.0142 s", color: "#2b8a3e"}
      - {from: pbx, to: bob, label: "got it (ACK)", time: "0.0149 s", color: "#2b8a3e", at: 0.6}
    tables: {"PBX: two calls": {set: [["leg 2: to bob", "f5JuptRFKX6EmZ…", "20302", answered]]}}
  - caption: "Only now does the PBX answer Alice, on leg 1, with its own 200 OK, and her phone acknowledges. The audio flows phone to PBX to phone."
    send:
      - {from: pbx, to: alice, label: "answered (200 OK)", time: "0.0169 s", color: "#1c7ed6"}
      - {from: alice, to: pbx, label: "got it (ACK)", time: "0.0173 s", color: "#1c7ed6", at: 0.6}
    tables: {"PBX: two calls": {set: [["leg 1: from alice", "27591ac1-4ada…", "3296", "answered, bridged"]]}}
  - caption: "Alice hangs up after 5 s. Her BYE ends leg 1 only; the PBX then sends its own BYE on leg 2. What you end with: one phone call, two SIP calls with two Call-IDs, and the PBX in the middle of both. That is what lets the dial plan do more, such as send Alice to voicemail if Bob doesn't answer in 20 seconds."
    send:
      - {from: alice, to: pbx, label: "hang up (BYE)", time: "5.0065 s", color: "#1c7ed6"}
      - {from: pbx, to: alice, label: "ok (200)", time: "5.0082 s", color: "#1c7ed6", at: 0.4}
      - {from: pbx, to: bob, label: "hang up (BYE)", time: "5.0106 s", color: "#2b8a3e", at: 0.6}
      - {from: bob, to: pbx, label: "ok (200)", time: "5.0113 s", color: "#2b8a3e", at: 1.0}
    tables: {"PBX: two calls": {set: [["leg 1: from alice", "27591ac1-4ada…", "3296", ended], ["leg 2: to bob", "f5JuptRFKX6EmZ…", "20302", ended]]}}
```

## SIP trunks and Direct Inward Dialing (DID)

**The problem.** Historically, connecting a company PBX to the PSTN meant leasing physical copper
or fiber circuits — Integrated Services Digital Network Primary Rate Interface (ISDN PRI, 23 or 30
voice channels per circuit). Adding capacity meant waiting weeks for a truck roll.

**The fix.** A **SIP trunk** replaces the physical PRI with a logical SIP and Real-time Transport
Protocol (RTP) link over an existing IP Wide Area Network (WAN) or Internet connection to an
**Internet Telephony Service Provider (ITSP)**. Capacity scales in software by changing
concurrent-call limits. SIP trunks authenticate in two common ways:

- **IP-based authentication (Access Control List, ACL):** preferred for static-IP enterprise
  Session Border Controllers (SBCs). The carrier only accepts `INVITE`s from the company's
  allowlisted public IP, often over Transport Layer Security (TLS) with mutual certificates.
- **Registration + Digest auth:** used when the PBX sits on a dynamic IP. The PBX sends `REGISTER`
  to the ITSP just like a phone, and authenticates outbound `INVITE`s with `407 Proxy
  Authentication Required`.

### Registration or IP authentication, in more detail

The two methods answer the same question, "is this really our customer?", from opposite ends.

**With registration**, the PBX behaves like a very large phone. Asterisk's outbound registration
module needs only two settings at minimum: `server_uri`, the registrar to send `REGISTER` to (often
just the provider's domain, such as `sip:sip.example.com`), and `client_uri`, the account's address of
record, the Uniform Resource Identifier (URI) that goes in the `To` header.

The registrar challenges the first `REGISTER`, the PBX answers with the account's digest credentials
(`outbound_auth`), and the registration then lasts for its `expiration`, 3,600 seconds by default,
before the PBX renews it. It proves who the PBX is and tells the carrier where to send incoming
calls, so it suits a PBX whose public address can change.

When registration fails, the retry settings decide what happens next. By default Asterisk waits
`retry_interval` (60 s) between attempts and stops after `max_retries` (10). A `403 Forbidden` is
different: with the default `forbidden_retry_interval` of 0, Asterisk does not try again at all,
because Request for Comments (RFC) 3261 says a client should not repeat a request the server has refused. A trunk that was
told "forbidden" stays down until someone fixes the account and reloads.

**With IP authentication**, nothing is registered. The carrier has the company's public address in a
list, and the PBX has the carrier's addresses in its own list. In Asterisk that list is an `identify`
section whose `match` setting takes addresses or whole networks (`192.0.2.40`, or `198.51.100.0/24`),
and it decides which endpoint, and so which dial-plan context, an arriving `INVITE` belongs to. That
is what put the carrier's call into `from-trunk` in the card below. It needs a fixed public address,
and it has no renewal traffic that can quietly stop.

For incoming calls, the carrier sends `INVITE sip:+12065550199@pbx.example.com` (putting the
**DID** in the Request-URI or `To:` header). The PBX's `[from-trunk]` dial plan then routes that
DID to a person, IVR, or call queue.

```show
title: "Inbound DID call from a SIP trunk into a PBX queue"
text: "An outside caller, +1 415 555 0199, dials the company's number, +1 206 555 0199. Watch the carrier deliver the call over the trunk, and the PBX route it by the dialed number to the sales queue."
simplifies: "The carrier is a Kamailio proxy standing in for an ITSP, and the caller is a pjsua phone on its far side; the PSTN part is not there. 100 Trying and the ACKs are left out. Times are seconds from the caller's INVITE in a capture on the carrier; the PBX-to-agent messages have no time there."
scene:
  type: ladder
  parties: [{caller: "caller +14155550199"}, {itsp: "carrier · Kamailio"}, {pbx: "PBX · Asterisk"}, {agent: "agent · ext 2001"}]
  from: "throwaway run: Asterisk 20.9.3, Kamailio 5.8.8, pjsua 2.14.1 on pyite/voip, captures on carrier"
tables:
  "PBX: where the DID goes":
    columns: [DID, context, step, application]
    rows: []
simulate:
  - caption: "The caller dials the company's published number. The INVITE goes to the carrier with the dialed number, the DID, in the Request-URI."
    send:
      - {from: caller, to: itsp, label: "call +12065550199 (INVITE)", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, Request-URI: "sip:+12065550199@192.0.2.40", From: "\"Caller\" <sip:+14155550199@…>"}}
  - caption: "The carrier sends the call down the trunk to the PBX, keeping the DID in the Request-URI. The PBX recognizes the carrier by its address (an identify section, match=192.0.2.40), so the call lands in the trunk's context, from-trunk."
    send:
      - {from: itsp, to: pbx, label: "call +12065550199 (INVITE)", time: "0.0090 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, Request-URI: "sip:+12065550199@192.0.2.2:5060", From: "\"Caller\" <sip:+14155550199@…>"}, new: [Request-URI]}
    tables: {"PBX: where the DID goes": {set: [["+12065550199", from-trunk, "1", "NoOp(DID … from +14155550199)"]]}}
  - caption: "In from-trunk, extension +12065550199 runs Queue(sales). The sales queue rings all its members; here that is one agent, PJSIP/2001. The PBX places a new call to the agent's phone."
    send:
      - {from: pbx, to: agent, label: "call (INVITE sip:2001)", color: "#2b8a3e", pdu: {proto: SIP INVITE, Request-URI: "sip:2001@192.0.2.21:5060;ob", From: "\"Caller\" <sip:+14155550199@192.0.2.2>"}}
    tables: {"PBX: where the DID goes": {set: [["+12065550199", from-trunk, "2", "Queue(sales) → PJSIP/2001"]]}}
  - caption: "The agent answers. Asterisk logs \"PJSIP/2001-00000001 answered PJSIP/itsp-00000000\" and answers the trunk call too; the carrier passes the 200 OK back to the caller."
    send:
      - {from: agent, to: pbx, label: "answered (200 OK)", color: "#2b8a3e"}
      - {from: pbx, to: itsp, label: "answered (200 OK)", time: "0.0237 s", color: "#1c7ed6", at: 0.4}
      - {from: itsp, to: caller, label: "answered (200 OK)", time: "0.0239 s", color: "#1c7ed6", at: 0.8}
  - caption: "Five seconds in, core show channels lists two channels in one call: PJSIP/itsp-00000000 in Queue(sales) at from-trunk step 2, and PJSIP/2001-00000001 up. What you end with: a phone-network call answered by an extension, routed only by the number that was dialed. The from-trunk context has nothing that dials out, so a caller from outside can't use the PBX to call elsewhere."
    tables: {"PBX: where the DID goes": {set: [["+12065550199", from-trunk, "2", "Queue(sales): in a call"]]}}
```

## Finding the carrier's servers: NAPTR and SRV (RFC 3263)

**The problem.** The carrier says "send your calls to `sip:example.com`": a domain, not a server.
Behind it may be several servers that accept the User Datagram Protocol (UDP), the Transmission
Control Protocol (TCP) and Transport Layer Security (TLS), some meant to be used more than others. The PBX needs one transport, one address and one port, and a
plan for when that server fails.

**The fix.** RFC 3263, "Locating SIP Servers", turns the domain into that answer with up to three
Domain Name System (DNS) lookups, each narrowing the choice.

1. **NAPTR: which transport?** If the URI names no transport and no port, the client asks DNS for
   **Naming Authority Pointer (NAPTR)** records for the domain (§4.1). Each record names a service:
   `SIP+D2U` is SIP over UDP, `SIP+D2T` is SIP over TCP, and `SIPS+D2T` is SIP over TLS over TCP. The
   client throws away services it can't use and takes the record with the lowest **order** value
   (then the lowest **preference**, RFC 3403 §4.1). The record's replacement field names the next
   lookup, such as `_sip._tcp.example.com`.
2. **SRV: which servers, and which port?** A **service (SRV)** record (RFC 2782) lists servers, each
   with a **priority**, a **weight** and a port. The client must try the lowest priority first;
   among servers with the same priority, it picks by weight, so a server with weight 2 is chosen
   about twice as often as one with weight 1.
3. **A or AAAA (quad-A): which address?** Finally the client looks up the chosen server's name for an IPv4
   (A) or IPv6 (AAAA) address.

If there are no NAPTR records, the client asks for SRV records directly; if there are no SRV records
either, it looks up the domain's own address and uses the default port, 5060 for UDP and TCP (§4.2).
And if the URI already gives a port, such as `sip:example.com:5060`, the client skips the SRV step
entirely and goes straight to A or AAAA. That small detail surprises people: adding `:5060` to a trunk
address that works can switch off the carrier's load sharing and failover.

**What counts as failure.** RFC 3263 §4.3 says a server has failed if it answers `503 Service
Unavailable`, if the transport fails, or if the request times out with no response at all (Timer B
or Timer F of RFC 3261 fires). The client then builds a new request, identical except for a new
`Via` branch so that it is a new transaction, and sends it to the next server in the SRV list.

```show
title: "Resolving sip:example.com with NAPTR, SRV and failover"
text: "A PBX that speaks UDP and TCP, but not TLS, needs to send a request to sip:example.com. Step through RFC 3263's own example records, then lose one server."
simplifies: "The records are the example in RFC 3263 §4.1. The A/AAAA lookups are one step, and the servers' addresses are not shown. The weighted choice is random; this run happens to pick server2."
stage:
  nodes:
    pbx: {at: [40, 130], kind: pbx, label: "PBX (UDP, TCP)"}
    dns: {at: [260, 30], kind: server, label: "DNS"}
    s1: {at: [500, 80], kind: server, label: "server1.example.com"}
    s2: {at: [500, 200], kind: server, label: "server2.example.com"}
  links: [pbx-dns, pbx-s1, pbx-s2]
tables:
  "what DNS said":
    columns: [lookup, record, "chosen?"]
    rows: []
simulate:
  - caption: "The URI sip:example.com has no transport and no port, so the PBX starts with a NAPTR query for example.com."
    send:
      - path: [pbx, dns]
        label: "NAPTR? example.com"
        color: "#1c7ed6"
        pdu: {proto: DNS query, Type: NAPTR, Name: example.com}
  - caption: "Three records come back: order 50 SIPS+D2T, order 90 SIP+D2T, order 100 SIP+D2U. The PBX has no TLS, so it drops SIPS+D2T. The lowest order left is 90, SIP over TCP, pointing at _sip._tcp.example.com."
    send:
      - path: [dns, pbx]
        label: "3 NAPTR records"
        color: "#2b8a3e"
        pdu: {proto: DNS answer, "order 50": "SIPS+D2T → _sips._tcp", "order 90": "SIP+D2T → _sip._tcp", "order 100": "SIP+D2U → _sip._udp"}
    tables: {"what DNS said": {set: [["NAPTR 50", "SIPS+D2T", "no: needs TLS"], ["NAPTR 90", "SIP+D2T", "yes: TCP"], ["NAPTR 100", "SIP+D2U", "no: higher order"]]}}
  - caption: "The SRV query for _sip._tcp.example.com returns two servers, both priority 0, both port 5060: server1 with weight 1 and server2 with weight 2. Same priority, so the PBX picks by weight: server2 about two times in three."
    send:
      - path: [pbx, dns]
        label: "SRV? _sip._tcp"
        color: "#1c7ed6"
      - path: [dns, pbx]
        label: "2 SRV records"
        color: "#2b8a3e"
        at: 0.6
        pdu: {proto: DNS answer, server1: "priority 0, weight 1, port 5060", server2: "priority 0, weight 2, port 5060"}
    tables: {"what DNS said": {set: [["SRV server1", "prio 0, weight 1, 5060", "second choice"], ["SRV server2", "prio 0, weight 2, 5060", "first choice"]]}}
  - caption: "One A/AAAA lookup later, the PBX has server2's address. It sends the INVITE over TCP to port 5060."
    send:
      - path: [pbx, s2]
        label: "INVITE (TCP 5060)"
        color: "#e8590c"
    ports: {pbx:s2: {text: "TCP 5060", tone: info}}
  - caption: "server2 answers 503 Service Unavailable. RFC 3263 §4.3 counts that as a failure (so would a transport error or a Timer B timeout). The PBX builds the same INVITE with a new Via branch and sends it to the next server in the list."
    send:
      - path: [s2, pbx]
        label: "503 Service Unavailable"
        color: "#c92a2a"
      - path: [pbx, s1]
        label: "INVITE (new branch)"
        color: "#e8590c"
        at: 0.6
    ports: {pbx:s2: {text: "failed: 503", tone: bad}, pbx:s1: {text: "next in list", tone: ok}}
  - caption: "What you end with: the carrier chose the transport (NAPTR order), the servers and their shares (SRV priority and weight), and the backup order, all in DNS. The PBX only had to know sip:example.com, and nothing in its own configuration changed when server2 failed."
```

## E.164 numbering and ENUM

**The problem.** Local phone numbers vary wildly by country (`020 7946 0000` in the U.K., `(206)
555-0100` in the U.S.). International routing and SIP trunks need one unambiguous format — and
ideally a way for two IP networks to discover each other directly without paying PSTN transit fees.

**The fix.** The International Telecommunication Union Telecommunication Standardization Sector
(ITU-T) **E.164** standard defines one global format: a leading `+` followed by **at most 15
digits**, with no spaces or punctuation on the wire. It splits into a 1–3 digit **Country Code
(CC)** and a **National Significant Number** (area code plus subscriber number):

```figure
type: stack
title: "Structure of an ITU-T E.164 telephone number (+12065550100)"
note: "ITU-T E.164: maximum 15 digits total (excluding the leading + prefix)."
layers:
  - {name: Prefix, note: "+ (signals international E.164 format)"}
  - {name: Country Code (CC), note: "1–3 digits (e.g. 1 = NANP, 44 = UK, 49 = Germany)", highlight: true}
  - {name: National Destination Code (NDC), note: "Area or mobile prefix (e.g. 206)"}
  - {name: Subscriber Number (SN), note: "Local subscriber digits (e.g. 5550100)"}
```

E.164 also defines number structures for global services, networks and groups of countries, not
only geographic areas, so a dial plan should not assume every `+` number is "country, area, number".

### The North American Numbering Plan, one example of a national plan

Inside a country code, each country runs its own national plan. Country code `1` belongs to the
**North American Numbering Plan (NANP)**, which its administrator says serves 20 countries sharing
its numbers, among them the United States and its territories, Canada, Bermuda and Jamaica.

NANP numbers are ten digits: a three-digit **Numbering Plan Area (NPA)** code, the area code, then a
seven-digit local number. The administrator writes the format as `NXX-NXX-XXXX`, where `N` is any digit
from 2 to 9 and `X` is any digit from 0 to 9. That is exactly the rule behind Asterisk's `N` pattern
letter, and why the outbound pattern earlier in this lesson was `_9NXXNXXXXXX`: a `9` to get an
outside line, then an area code and an exchange that each start with 2 to 9.

Read `+12065550100` with both plans at once:

| Digits | E.164 role | NANP role |
|---|---|---|
| `1` | country code (CC) | the NANP's country code |
| `206` | first part of the national significant number | NPA (area code), `NXX` |
| `555` | rest of the national significant number | exchange code, `NXX` |
| `0100` | | line number, `XXXX` |

A PBX turns what users dial into this `+` form before the trunk, by its own country's rules;
`voip-dial-plans-e164` practices it with United Kingdom numbers.

**ENUM** (Request for Comments (RFC) 6116) turns any E.164 number into a Domain Name System (DNS)
name so a SIP server can check whether the destination is reachable directly over IP as a SIP
Uniform Resource Identifier (URI):

1. Strip everything except digits: `+1-206-555-0100` → `12065550100`.
2. Reverse the digits, put dots between them, and append **`e164.arpa.`** (or a private carrier
   suffix):
   ```text
   0.0.1.0.5.5.5.6.0.2.1.e164.arpa.
   ```
3. Query DNS for **Naming Authority Pointer (NAPTR)** records with service `E2U+sip`:
   ```text
   Example — RFC 6116 ENUM NAPTR record
   0.0.1.0.5.5.5.6.0.2.1.e164.arpa. IN NAPTR 100 10 "u" "E2U+sip"
     "!^.*$!sip:alice@atlanta.example.com!" .
   ```

**Why DNS.** The first ENUM specification, RFC 2916, states the benefit in one sentence: turn the
number into a DNS name, use DNS's existing delegation, and one can look up services "in a
decentralized way with distributed management of the different levels in the lookup process" ([RFC
2916 §1](https://www.rfc-editor.org/rfc/rfc2916.html#section-1)). Listing policies are set per
subdomain of e164.arpa and, in the RFC's words, "may differ in different parts of the world" (§2).

The current version, RFC 6116, keeps that design. It also guards the name: a private dialing plan
may reuse the method, but under its own apex, not e164.arpa, and must not call itself "ENUM",
because the E stands for E.164 ([RFC 6116 §1,
§2](https://www.rfc-editor.org/rfc/rfc6116.html#section-2)).

A carrier can also run **private ENUM**, an internal DNS zone for its own routes. RFC 6116 says a
private dialing plan must not use `e164.arpa.` and must not be called "ENUM"
([RFC 6116 §2](https://www.rfc-editor.org/rfc/rfc6116.html#section-2)). How widely either kind is used
is not something this lab can source.

<details class="deeper"><summary>Going deeper: who wrote ENUM</summary>

**ENUM, 2000.** It began as RFC 2916, "E.164 number and DNS", by Patrik Faltstrom of Cisco Systems
in September 2000 ([RFC 2916](https://www.rfc-editor.org/rfc/rfc2916.html)). Scott Bradner, Lawrence
Conroy and Kazunori Fujiwara wrote the current version, RFC 6116, in March 2011 ([RFC
6116](https://www.rfc-editor.org/rfc/rfc6116.html)).

</details>

```show
title: "ENUM lookup routing an E.164 number directly over SIP"
text: "Bob's PBX at biloxi dials +1 206 555 0100. It turns the number into an e164.arpa name, gets the E2U+sip NAPTR record from the example above, and sends the INVITE straight over IP."
simplifies: "One ENUM DNS server (public e164.arpa or a carrier's private zone). If the lookup finds no record, the PBX would send the call to its PSTN trunk instead; that branch is not drawn."
stage:
  nodes:
    pbx: {at: [40, 120], kind: pbx, label: "biloxi PBX"}
    dns: {at: [260, 30], kind: server, label: "ENUM DNS"}
    dest: {at: [480, 120], kind: server, label: "atlanta SIP edge"}
  links: [pbx-dns, pbx-dest]
tables:
  "ENUM resolution":
    columns: [step, value]
    rows: [[Dialed E.164, "+12065550100"]]
simulate:
  - caption: "The PBX keeps only the digits (12065550100), reverses them with a dot between each, adds e164.arpa., and asks DNS for NAPTR records with that name."
    send:
      - path: [pbx, dns]
        label: "NAPTR 0.0.1.0...e164.arpa"
        color: "#1c7ed6"
        pdu: {proto: DNS ENUM, Type: NAPTR, Query: "0.0.1.0.5.5.5.6.0.2.1.e164.arpa."}
    tables: {"ENUM resolution": {set: [["DNS query", "0.0.1.0.5.5.5.6.0.2.1.e164.arpa."]]}}
  - caption: "DNS answers with an E2U+sip record whose rule rewrites the number to sip:alice@atlanta.example.com. The number has a SIP address, so the PBX sends the INVITE straight to atlanta over IP."
    send:
      - path: [dns, pbx]
        label: "E2U+sip → alice@atlanta"
        color: "#2b8a3e"
        pdu: {proto: DNS NAPTR, Service: "E2U+sip", Result: "sip:alice@atlanta.example.com"}
      - path: [pbx, dest]
        label: "INVITE alice@atlanta"
        color: "#e8590c"
        at: 0.7
    ports: {pbx:dest: {text: "direct IP call", tone: ok}}
    tables: {"ENUM resolution": {set: [["Resolved URI", "sip:alice@atlanta.example.com"]]}}
  - caption: "What you end with: a call dialed as a phone number that never touched the PSTN, so no PSTN transit fee. A carrier can do the same for its own routes with a private zone."
```

## Caller ID, `P-Asserted-Identity` and `Privacy`

**The problem.** Anyone can type any phone number into a SIP `From:` header (`From: "Bank"
<sip:+18005550199@...>`). Meanwhile, a legitimate caller who wants to hide their number ("Caller ID
blocked") still needs their carrier to know who placed the call for billing and emergency trace.

**The fix.** **RFC 3325** defines the **P-Asserted-Identity (PAI)** header for use inside a **Trust Domain**
such as an enterprise PBX/SBC and its contracted ITSP. Think of telling the post office your real
return address for billing while asking them to keep it off the envelope:

- The PBX verifies the internal extension and inserts
  `P-Asserted-Identity: <sip:+12065550100@pbx.example.com>`.
- If the caller asked for privacy, the PBX sets
  `From: "Anonymous" <sip:anonymous@anonymous.invalid>` and adds **`Privacy: id`** (RFC 3323), while
  **still** sending the true number in `P-Asserted-Identity`.
- At the edge of the trust domain, the carrier uses PAI for billing and regulatory logging, sees
  `Privacy: id`, and **strips PAI** before handing the call to an untrusted callee so the caller's
  number stays hidden. For cryptographic caller-ID proof *across* untrusted carriers, see Secure
  Telephone Identity Revisited (STIR) and Signature-based Handling of Asserted information using
  toKENs (SHAKEN) in the SIP security reading.

```text
Example — Outbound trunk INVITE with P-Asserted-Identity and Privacy (RFC 3325 / RFC 3323)
INVITE sip:+14155550199@trunk.itsp.example.net SIP/2.0
From: "Anonymous" <sip:anonymous@anonymous.invalid>;tag=81a2
To: <sip:+14155550199@trunk.itsp.example.net>
P-Asserted-Identity: <sip:+12065550100@pbx.example.com>
Privacy: id
```

**Why a header that only works among friends.** RFC 3325 names the problem in its introduction:
providers running phone service over SIP had to deliver caller ID, let a caller block it, and still
trace who placed a call. A caller who hid their identity in From would not be identifiable by the
call's recipients, and services such as call trace would stop working ([RFC 3325
§3](https://www.rfc-editor.org/rfc/rfc3325.html#section-3)).

**What the simple design costs.** The RFC chose "a very limited, simple mechanism", and is frank
about the price. Its identities are not signed, so they are open to forgery, replay and falsification in any network that doesn't meet its trust requirements, and they don't say which node
asserted them.

Every node in the domain must follow one agreed set of rules, called Spec(T): how users are
authenticated, how links are secured, which hosts belong, and the default privacy handling. The RFC
is published as Informational, not as an Internet-wide identity model, and its example deployment is
a closed network that emulates the old circuit-switched phone network ([RFC 3325
§1](https://www.rfc-editor.org/rfc/rfc3325.html#section-1)).

**The signed answer, later.** RFC 8224 starts where RFC 3325 stopped. It calls SIP's baseline
security "inadequate for cryptographically assuring the identity" of callers, "especially in an
interdomain context", and adds a header that carries a signature over the caller's identity. A
signer may take that identity from P-Asserted-Identity in place of From where local policy says so
([RFC 8224 Abstract, §8](https://www.rfc-editor.org/rfc/rfc8224.html#section-8)). The SIP security
reading covers it, as STIR/SHAKEN.

<details class="deeper"><summary>Going deeper: who wrote the caller identity RFCs</summary>

**Caller identity, 2002 and 2018.** RFC 3325 (November 2002) came from Cullen Jennings of Cisco, Jon
Peterson of NeuStar and Mark Watson of Nortel Networks ([RFC
3325](https://www.rfc-editor.org/rfc/rfc3325.html)). Peterson and Jennings returned to the problem
in February 2018 with Eric Rescorla and Chris Wendt in RFC 8224 ([RFC
8224](https://www.rfc-editor.org/rfc/rfc8224.html)).

</details>

```show
title: "Outbound trunk call with P-Asserted-Identity and Privacy: id"
text: "Alice dials 9 4155550199 with her caller ID withheld. Watch the PBX send her real number to the carrier in P-Asserted-Identity, and the carrier remove it before the call reaches the callee."
simplifies: "The carrier is a Kamailio proxy standing in for an ITSP, set to log PAI and remove it when Privacy says id. The 401 challenge and 100 Trying are left out, and … marks a shortened URI. Times are seconds from Alice's first INVITE in a capture on the PBX."
scene:
  type: ladder
  parties: [{alice: "ext 1001 · alice"}, {pbx: "PBX · Asterisk"}, {itsp: "carrier · Kamailio"}, callee]
  from: "throwaway run: Asterisk 20.9.3, Kamailio 5.8.8, pjsua 2.14.1 on pyite/voip, captures on PBX"
tables:
  "caller identity at each hop":
    columns: [hop, From, P-Asserted-Identity, Privacy]
    rows: []
simulate:
  - caption: "Alice's phone sends INVITE sip:94155550199 to the PBX, with her own extension in From."
    send:
      - {from: alice, to: pbx, label: "call 94155550199 (INVITE)", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, Request-URI: "sip:94155550199@192.0.2.2", From: "\"Alice\" <sip:1001@192.0.2.2>"}}
    tables: {"caller identity at each hop": {set: [["alice → PBX", "Alice, 1001", "(none)", "(none)"]]}}
  - caption: "The dial plan matches _9NXXNXXXXXX, sets the caller ID to withheld (prohib_passed_screen) and dials +1 plus the number without the 9 over the trunk. The trunk is set to send_pai=yes, so the INVITE carries From: Anonymous, Privacy: id, and Alice's real number in P-Asserted-Identity."
    send:
      - {from: pbx, to: itsp, label: "call, number withheld", time: "0.0117 s", color: "#2b8a3e", pdu: {proto: SIP INVITE, Request-URI: "sip:+14155550199@192.0.2.40", From: "\"Anonymous\" <sip:anonymous@…invalid>", PAI: "\"Alice\" <sip:+12065550100@192.0.2.2>", Privacy: id}, new: [From, PAI, Privacy]}
    tables: {"caller identity at each hop": {set: [["PBX → carrier", Anonymous, "+12065550100", id]]}}
  - caption: "The carrier logs who really called: \"billing: call to +14155550199, PAI=\"Alice\" <sip:+12065550100@192.0.2.2>, Privacy=id\". Then, because Privacy says id, it removes P-Asserted-Identity and forwards the call."
    send:
      - {from: itsp, to: callee, label: "call, no PAI (INVITE)", color: "#c2255c", pdu: {proto: SIP INVITE, From: "\"Anonymous\" <sip:anonymous@…invalid>", Privacy: id}}
    tables: {"caller identity at each hop": {set: [["carrier → callee", Anonymous, "(removed)", id]]}}
  - caption: "The callee answers; the 200 OK comes back through the carrier to the PBX, and the PBX answers Alice. What you end with: the carrier knows who called, for billing and traces, and the person called does not."
    send:
      - {from: callee, to: itsp, label: "answered (200 OK)", color: "#c2255c"}
      - {from: itsp, to: pbx, label: "answered (200 OK)", time: "0.0252 s", color: "#2b8a3e", at: 0.4}
      - {from: pbx, to: alice, label: "answered (200 OK)", time: "0.0267 s", color: "#1c7ed6", at: 0.8}
```

## Forwarded calls: `Diversion` and `History-Info`

**The problem.** Alice calls Bob. Bob is on another call, so the PBX forwards Alice to voicemail.
The voicemail system now receives an `INVITE` whose Request-URI is the voicemail service, not Bob.
Which mailbox should it open, and should it play "Bob is on the phone" or "Bob is not answering"?
Ordinary SIP routing replaces the Request-URI at every retarget, so that history is lost.

**The fix.** Two headers carry the history, an older one and the standard one.

- **`Diversion`** (RFC 5806) was an early proposal that the Internet Engineering Task Force did not
  standardize; RFC 5806 was published in 2010 "for the historical record". Many PBXs and carriers
  still send it. Each `Diversion` value names the user the call was diverted *from*, with a `reason`
  (`user-busy`, `no-answer`, `unconditional` and others) and a `counter` of how many times it has
  been diverted. Asterisk sends it by default (`send_diversion=yes`).
- **`History-Info`** (RFC 7044, which replaced RFC 4244) is the standard. Instead of a list of who
  diverted the call, it records every Request-URI the request has had, as a tree of numbered
  entries. Asterisk sends it only when asked (`send_history_info`, off by default).

Three rules make `History-Info` readable. Each entry has an **index**: `1` for the first target, and
one more level (`1.1`) each time the request is forwarded or retargeted; a second retarget by the same
server adds a sibling (`1.2`) (RFC 7044 §10.3). An entry's tag says how its target was chosen: `rc`
when the Request-URI changed but the user is the same (a registered contact), `mp` when the call was
mapped to a different user, and `np` when nothing changed (§10.4). And when a target refuses, its
entry gets a `Reason` with the SIP response code (§10.2).

The voicemail system also needs to know which service to give. RFC 4458 puts that in the voicemail
Request-URI itself: a `target` parameter with the mailbox, and a `cause` parameter with a SIP code
used as a reason, `486` for "user busy", `408` for "no reply" and `302` for "unconditional". For a
voicemail system, RFC 7044 §12.1 says the original target is the entry that the first `rc` tag points
to.

```show
title: "Busy, forwarded to voicemail: Diversion and History-Info side by side"
text: "Alice calls bob@example.com. Bob's phone is busy, so the proxy forwards the call to voicemail. Watch what each header has recorded by the time the voicemail system gets the INVITE."
simplifies: "One proxy; Bob's contact address is from the example in RFC 7044 §5.1. Index and tag values follow RFC 7044 §10.3 and §10.4, the voicemail URI follows RFC 4458 §2. 100 Trying and the ACKs are left out."
stage:
  nodes:
    alice: {at: [40, 130], kind: phone, label: "alice"}
    proxy: {at: [250, 130], kind: server, label: "example.com proxy"}
    bob: {at: [480, 40], kind: phone, label: "bob (busy)"}
    vm: {at: [480, 220], kind: server, label: "voicemail"}
  links: [alice-proxy, proxy-bob, proxy-vm]
tables:
  "History-Info so far":
    columns: [index, target, tag, reason]
    rows: []
simulate:
  - caption: "Alice's phone sends INVITE sip:bob@example.com and starts the history with entry 1."
    send:
      - path: [alice, proxy]
        label: "INVITE bob@example.com"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:bob@example.com", History-Info: "<sip:bob@example.com>;index=1"}
    tables: {"History-Info so far": {set: [["1", "sip:bob@example.com", "-", "-"]]}}
  - caption: "The proxy looks up Bob's registered contact and forwards there. The Request-URI changed but the user is still Bob, so the new entry 1.1 gets rc=1."
    send:
      - path: [proxy, bob]
        label: "INVITE bob@192.0.2.3"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:bob@192.0.2.3", History-Info 1.1: "<sip:bob@192.0.2.3>;index=1.1;rc=1"}
        new: [Request-URI, History-Info 1.1]
    tables: {"History-Info so far": {set: [["1.1", "sip:bob@192.0.2.3", "rc=1", "-"]]}}
  - caption: "Bob's phone answers 486 Busy Here. The proxy notes the refusal in entry 1.1 as a Reason with the SIP code."
    send:
      - path: [bob, proxy]
        label: "486 Busy Here"
        color: "#c92a2a"
    ports: {proxy:bob: {text: "busy", tone: bad}}
    tables: {"History-Info so far": {set: [["1.1", "sip:bob@192.0.2.3", "rc=1", "SIP 486"]]}}
  - caption: "The proxy retargets to voicemail: a second retarget of entry 1, so index 1.2, and a different user, so mp=1. The Request-URI carries the mailbox and the reason the RFC 4458 way. A proxy that sends Diversion adds one value: Bob, reason user-busy, counter 1."
    send:
      - path: [proxy, vm]
        label: "INVITE voicemail"
        color: "#2b8a3e"
        pdu: {proto: SIP INVITE, Request-URI: "voicemail;target=bob;cause=486", History-Info 1.2: "voicemail…;index=1.2;mp=1", Diversion: "<sip:bob@…>;reason=user-busy;counter=1"}
        new: [Request-URI, History-Info 1.2, Diversion]
    tables: {"History-Info so far": {set: [["1.2", "voicemail (target=bob, cause=486)", "mp=1", "-"]]}}
  - caption: "What you end with: the voicemail system opens Bob's mailbox (rc=1 points back at entry 1, sip:bob@example.com) and plays the busy greeting (cause=486). Diversion says the same in one line; History-Info keeps the whole path, which matters when a call is forwarded more than once."
    ports: {proxy:vm: {text: "Bob's mailbox, busy", tone: ok}}
```

## Keeping a trunk healthy: call limits, `OPTIONS` pings and failover

**The problem.** A trunk fails in two ways. It can be **full**: the carrier has no more channels for
you, or your WAN link has no room for another call. Or it can be **gone**: nothing answers. A good
design notices both quickly and sends the call somewhere that works.

**Call admission control (CAC)** handles "full". The idea is simple: count the calls, and refuse the
one that would not fit, rather than let it in and spoil every call on the link. Cisco's CallManager
guide puts the reason plainly: audio and video quality can begin to degrade when too many active
calls exist on a link. A call that is refused there fails with reorder tone and a message on the
phone, or the dial plan can reroute it over the PSTN.

Carriers do the same at their edge: a trunk
bought with a fixed number of concurrent calls refuses the next one, usually with `503 Service
Unavailable`. On an Asterisk system the count can be as simple as the `GROUP_COUNT()` function, which
counts the channels in a named group. RFC 3261 §21.5.4 says a client that receives a 503 should try
an alternate server, and should not send that server more requests for the time in `Retry-After`, if
the 503 carries one.

**`OPTIONS` pings handle "gone".** RFC 3261 §11 says every SIP user agent must support `OPTIONS`,
which asks for capabilities without ringing anyone, and that a request with no response can mean the
target is unreachable. So a PBX can ask each trunk "are you there?" on a timer. In Asterisk this is
**qualify**: with `qualify_frequency` set on the trunk's address of record, Asterisk sends an `OPTIONS`
every that many seconds, and if no answer comes within `qualify_timeout` (3.0 seconds by default) it
marks the contact unavailable.

The default `qualify_frequency` is 0, which means never ask, so the check is off until you turn it
on. Kamailio's `dispatcher` module probes gateways it has marked inactive every `ds_ping_interval`
seconds.

Why bother, when the call itself would discover the failure? Because a silent server is slow to
discover. With no answer at all, a client keeps resending the `INVITE` until **Timer B**, 64 × T1, or
32 seconds with the default T1 of 500 ms (RFC 3261 §17.1.1.2). A caller who hears silence for half a
minute hangs up long before the dial plan tries the second carrier. A trunk already marked
unavailable by its pings fails at once, and the dial plan moves on.

```show
title: "Two carriers: a full trunk, then a dead one"
text: "The office PBX sends calls to carrier-a first and carrier-b second, and pings both with OPTIONS. Watch the two kinds of failure and how the PBX finds out about each."
simplifies: "One office phone and two carriers; the 30 s ping interval is an example setting, the 3 s timeout is Asterisk's default. carrier-a allows one call at a time. 100 Trying, ACKs and audio are left out."
stage:
  nodes:
    phone: {at: [40, 130], kind: phone, label: "office phone"}
    pbx: {at: [230, 130], kind: pbx, label: "office PBX"}
    ca: {at: [470, 40], kind: server, label: "carrier-a"}
    cb: {at: [470, 220], kind: server, label: "carrier-b"}
  links: [phone-pbx, pbx-ca, pbx-cb]
tables:
  "trunk state on the PBX":
    columns: [trunk, last OPTIONS, calls up]
    rows: [[carrier-a, "-", "0"], [carrier-b, "-", "0"]]
simulate:
  - caption: "Every 30 s the PBX sends OPTIONS to each carrier. Both answer 200 OK within the 3 s timeout, so both are available."
    send:
      - {path: [pbx, ca], label: "OPTIONS", color: "#868e96"}
      - {path: [pbx, cb], label: "OPTIONS", color: "#868e96"}
      - {path: [ca, pbx], label: "200 OK", color: "#2b8a3e", at: 0.5}
      - {path: [cb, pbx], label: "200 OK", color: "#2b8a3e", at: 0.5}
    tables: {"trunk state on the PBX": {set: [[carrier-a, "200 OK: available", "0"], [carrier-b, "200 OK: available", "0"]]}}
  - caption: "A first outside call goes to carrier-a, which has a channel free and answers."
    send:
      - {path: [phone, pbx, ca], label: "INVITE (call 1)", color: "#1c7ed6"}
    tables: {"trunk state on the PBX": {set: [[carrier-a, "200 OK: available", "1"]]}}
  - caption: "A second call arrives. carrier-a counts its calls, finds it would be one over its limit, and answers 503 Service Unavailable: alive, but full. The PBX's dial plan reads the failure and tries carrier-b, which answers."
    send:
      - {path: [pbx, ca], label: "INVITE (call 2)", color: "#1c7ed6"}
      - {path: [ca, pbx], label: "503 Service Unavailable", color: "#c92a2a", at: 0.4}
      - {path: [pbx, cb], label: "INVITE (call 2)", color: "#2b8a3e", at: 0.8}
    ports: {pbx:ca: {text: "full: 503", tone: warn}}
    tables: {"trunk state on the PBX": {set: [[carrier-b, "200 OK: available", "1"]]}}
  - caption: "Later carrier-a's server goes silent. The next OPTIONS gets no answer within 3 s, so the PBX marks carrier-a unavailable, before any caller has noticed."
    send:
      - {path: [pbx, ca], label: "OPTIONS", color: "#868e96", drop: "no answer"}
    ports: {pbx:ca: {text: "unavailable", tone: bad}}
    tables: {"trunk state on the PBX": {set: [[carrier-a, "no answer: unavailable", "0"]]}}
  - caption: "What you end with: the next call fails on carrier-a at once and goes to carrier-b, instead of waiting 32 s for Timer B. A 503 says full and comes back in milliseconds; silence has to be found by pinging. voip-dial-plans-trunk-failover builds this route and measures both."
    send:
      - {path: [phone, pbx, cb], label: "INVITE (call 3)", color: "#2b8a3e"}
    ports: {pbx:cb: {text: "takes the calls", tone: ok}}
    tables: {"trunk state on the PBX": {set: [[carrier-b, "200 OK: available", "2"]]}}
```

## Emergency calling on VoIP, in outline

**The problem.** On a copper landline, the phone company knows the exact street address of the
pair of wires plugged into the wall. On VoIP, an IP phone can be unplugged in Seattle, carried on
a plane to Chicago, plugged into a hotel Ethernet jack, and register right back to the Seattle PBX.
If that employee dials `911` (or `112` / `999`), sending the call to Seattle's Public Safety
Answering Point (PSAP) could cost a life.

In 2005 the U.S. Federal Communications Commission (FCC) made 911 a standard feature of VoIP services that
connect to the PSTN, wherever the customer uses them. (The fold below has the story; the emergency calling
reading has the rules.)

<details class="deeper"><summary>Going deeper: the day VoIP had to answer for 911, 2005</summary>

**The day VoIP had to answer for 911: 2005.** In its order of May 2005 the U.S. Federal
Communications Commission (FCC) said the characteristics of interconnected VoIP, meaning VoIP that
can call and be called from the PSTN, "threaten to compromise public safety". It cited reports from
the months before: a VoIP user in Texas whose `911` call was not completed during a home invasion,
and mothers in Connecticut and Florida who could not reach a dispatcher by dialing `911` when their
infants needed emergency care.

The FCC's decision was to **make 911 a standard feature of interconnected VoIP, from wherever the
customer uses it, not an optional extra**. Within 120 days of the order taking effect, providers had
to send every `911` call, with a callback number and the caller's **Registered Location**, to the
answering point serving that location.

Because a provider could not always find a nomadic user automatically, the customer had to give a
location before service began and be able to update it at will. The fix
below meets the same two needs inside a company network: the right center, and a
location attached.

```show
title: "2005: a VoIP 911 call with and without a Registered Location"
text: Step through a nomadic VoIP phone dialing 911 with no location, then the FCC's 2005 rule in action.
simplifies: One provider and two answering points; the real rule allows several ways to reach the 911 network, and the answering points are generic.
stage:
  nodes:
    phone: {at: [40, 120], kind: phone, label: VoIP phone (moved)}
    prov: {at: [280, 120], kind: server, label: VoIP provider}
    psap1: {at: [540, 30], kind: exchange, label: distant answering point}
    psap2: {at: [540, 220], kind: exchange, label: local answering point}
  links: [phone-prov, prov-psap1, prov-psap2]
tables:
  "what the dispatcher gets":
    columns: [case, call reaches, location]
    rows: []
simulate:
  - caption: "Before 2005: the phone has moved, and the provider has no location for it. The 911 call does not reach a dispatcher who can help."
    send:
      - {path: [phone, prov, psap1], label: "911", color: "#c92a2a", drop: no dispatcher}
    tables: {"what the dispatcher gets": {set: [[before 2005, "no dispatcher", none]]}}
  - caption: "The 2005 order: the customer gives a Registered Location before service starts and can update it at will."
    send:
      - {from: phone, to: prov, label: "update: new address", color: "#1c7ed6"}
  - caption: "Now the provider sends the 911 call with a callback number and the Registered Location to the answering point that serves that location."
    send:
      - {path: [phone, prov, psap2], label: "911 + callback + location", color: "#2b8a3e"}
    tables: {"what the dispatcher gets": {set: [[after 2005, "local center", Registered Location]]}}
    ports: {psap2:prov: {text: location known, tone: ok}}
```

</details>

**The fix.** Emergency calling on VoIP solves two problems: **routing** to the right local PSAP
(the emergency dispatch center for `911`, `112`, or `999`) and delivering a **dispatchable
location** (street address, floor, and room).

1. **Recognizing emergency calls:** PBXs match emergency numbers (`911`, `112`, `999`) or the
   standard SIP emergency Uniform Resource Name (URN) **`urn:service:sos`** (RFC 5031) with top
   priority. Users must never have to dial a `9` prefix first—a rule written into U.S. law by
   Kari's Law, in the Code of Federal Regulations (CFR) at 47 CFR 9.16(b)(1).
2. **Attaching location:** companies map each desk phone's subnet, switch port—learned via Link
   Layer Discovery Protocol (LLDP)—or user profile to a physical address. They pass that location
   in one of two ways:
   - An **Emergency Location Identification Number (ELIN)**: a callback number pre-registered in
     the carrier's Automatic Location Identification (ALI) database. ELIN is a vendor term; in
     Cisco Emergency Responder, the ELIN is the caller ID the PSAP sees for one emergency response
     location, matched to its ALI record and used to call back, and it must be a Direct Inward Dial
     (DID) number that routes to the PBX.
   - A **Presence Information Data Format Location Object (PIDF-LO, RFC 4119)**: an Extensible
     Markup Language (XML) location block attached right inside the SIP `INVITE` body, as used by
     Next Generation 9-1-1.

```mermaid
flowchart LR
  P["Phone dials 911 / 112"] --> X["PBX / SBC<br/>(attaches ELIN or PIDF-LO)"]
  X --> E["Emergency Routing Service<br/>(looks up local PSAP)"]
  E --> S["Local PSAP<br/>(receives call + floor/room)"]
```

```show
title: "Emergency call routing: registered location vs nomadic phone"
text: "Compare a properly located office phone (routed to the local PSAP with floor and room) against the same phone carried to Chicago without updating its location."
simplifies: "High-level E911 / NG911 outline: the carrier's location database and emergency routing service are one box, and the ELIN and PIDF-LO methods are shown as one 'location' the call carries."
stage:
  nodes:
    phone: {at: [40, 120], kind: phone, label: "IP phone"}
    pbx: {at: [200, 120], kind: pbx, label: "PBX (adds location)"}
    ers: {at: [360, 120], kind: server, label: "emergency routing"}
    psapA: {at: [560, 40], icon: "🚨", label: "Seattle PSAP"}
    psapB: {at: [560, 200], icon: "🚨", label: "Chicago PSAP"}
  links: [phone-pbx, pbx-ers, ers-psapA, ers-psapB]
tables:
  "Emergency dispatch":
    columns: [case, phone really in, location sent, PSAP reached]
    rows: []
simulate:
  - caption: "An office phone in Seattle dials 911, with no 9 prefix (Kari's Law). The PBX knows the phone's switch port or subnet, so it attaches Seattle HQ, floor 4 (as an ELIN or a PIDF-LO). The emergency routing service picks the PSAP for that address: Seattle."
    send:
      - path: [phone, pbx, ers, psapA]
        label: "INVITE 911 (Seattle Fl 4)"
        color: "#2b8a3e"
        pdu: {proto: SIP Emergency, Dialed: "911 / urn:service:sos", Location: "Seattle HQ, Fl 4"}
    ports: {psapA:ers: {text: "local dispatch", tone: ok}}
    tables: {"Emergency dispatch": {set: [["Office phone", "Seattle HQ", "Seattle HQ Fl 4", "Seattle (correct)"]]}}
  - caption: "The same phone is carried to a Chicago hotel and registers back to the Seattle PBX. Nobody updated its location, so the PBX still sends Seattle HQ, and the routing service, trusting it, sends the call to the Seattle PSAP."
    send:
      - path: [phone, pbx, ers, psapA]
        label: "INVITE 911 (stale Seattle)"
        color: "#c92a2a"
        pdu: {proto: SIP Emergency, Actual: "Chicago hotel", Sent: "Seattle HQ (stale)"}
        new: [Actual, Sent]
    ports: {psapA:ers: {text: "wrong city", tone: bad}, psapB:ers: {text: "never reached", tone: bad}}
    tables: {"Emergency dispatch": {set: [["Nomadic, not updated", "Chicago hotel", "Seattle HQ (stale)", "Seattle (wrong city)"]]}}
  - caption: "What you end with: an emergency call is routed by the location it carries, not by where the phone is. That is why nomadic phones need their location kept current, by subnet or LLDP mapping or by asking the user."
```

```quiz
question: "Why should a PBX place incoming SIP trunk calls in a separate [from-trunk] dial-plan context from internal desk phones?"
choices:
  - text: "Because SIP trunks only support G.729 while internal phones use G.711"
    why: "Codec selection is configured on the endpoint/trunk profile, not controlled by dial-plan contexts."
  - text: "So external callers arriving on the trunk can only reach published DIDs or queues and cannot dial back out through the company's outbound trunks (preventing toll fraud)"
    correct: true
    why: "Isolating [from-trunk] from outbound dial rules stops an attacker from bouncing calls through your PBX to expensive international numbers."
  - text: "Because Asterisk only allows one context per extension"
    why: "Contexts are a routing and security boundary, not a one-per-extension limit."
```

```quiz
question: "Which DNS query name corresponds to the E.164 phone number +44 20 7946 0000 in RFC 6116 ENUM?"
choices:
  - text: "44.20.7946.0000.e164.arpa."
    why: "ENUM reverses every individual digit (not groups of digits) so DNS delegation can happen on any digit boundary."
  - text: "0.0.0.0.6.4.9.7.0.2.4.4.e164.arpa."
    correct: true
    why: "RFC 6116 strips non-digits (442079460000), reverses every digit, separates them with dots, and appends e164.arpa."
  - text: "442079460000.enum.arpa."
    why: "The ENUM root domain is e164.arpa., and each digit must be its own reversed DNS label."
```

```quiz
question: "Alice places an outbound call with caller-ID blocking enabled. Her PBX sends From: Anonymous, Privacy: id, and P-Asserted-Identity: <sip:+12065550100@pbx.example.com> to the ITSP. What should the ITSP do before sending the INVITE to an untrusted callee?"
choices:
  - text: "Copy P-Asserted-Identity into the From header so the callee knows who is calling"
    why: "That would violate Alice's Privacy: id request."
  - text: "Keep P-Asserted-Identity for billing/logging inside its network, then strip P-Asserted-Identity before forwarding to the untrusted callee"
    correct: true
    why: "RFC 3325 §5: when the user asked for privacy (Privacy: id) and the next hop is outside the Trust Domain, the proxy MUST remove P-Asserted-Identity."
  - text: "Reject the call with 403 Forbidden because From and PAI do not match"
    why: "Having From: Anonymous with a verified PAI and Privacy: id is the exact standard mechanism RFC 3325 + RFC 3323 define."
```

```quiz
question: "A carrier publishes NAPTR records for example.com: order 50 SIPS+D2T, order 90 SIP+D2T, order 100 SIP+D2U. Your PBX supports UDP and TCP but not TLS, and the trunk is configured as sip:example.com. What does it do next?"
choices:
  - text: "An SRV lookup of _sip._tcp.example.com, because SIP+D2T is the lowest-order service it can use"
    correct: true
    why: "RFC 3263 §4.1: the client discards services it can't use (SIPS needs TLS) and follows the most preferred remaining NAPTR record; this is the RFC's own example, which leads to _sip._tcp.example.com."
  - text: "An SRV lookup of _sips._tcp.example.com, because order 50 is the lowest"
    why: "RFC 3263 §4.1: a client discards records for transports it does not support, so SIPS+D2T is dropped by a client without TLS."
  - text: "An A lookup of example.com and a call to port 5060 over UDP"
    why: "RFC 3263 §4.2 uses the A/AAAA records of the domain only when there are no NAPTR and no SRV records, or when the URI gives an explicit port."
```

```quiz
question: "Your PBX's trunk to carrier-a has qualify_frequency=30. carrier-a's server stops answering anything. Why do new calls fail over to carrier-b quickly instead of after about 32 seconds?"
choices:
  - text: "Because an unanswered OPTIONS marked the contact unavailable within qualify_timeout, so the call to carrier-a fails at once"
    correct: true
    why: "Asterisk's res_pjsip docs: a contact that does not answer the OPTIONS within qualify_timeout (3.0 s by default) is marked unavailable. Without that, an INVITE to a silent server waits for Timer B, 64 × T1 = 32 s (RFC 3261 §17.1.1.2)."
  - text: "Because carrier-a answers 503 Service Unavailable"
    why: "A silent server sends nothing at all; a 503 (RFC 3261 §21.5.4) comes from a server that is alive but refusing."
  - text: "Because Timer B is only 3 seconds on trunks"
    why: "Timer B is 64 × T1, 32 s with the default T1 of 500 ms (RFC 3261 §17.1.1.2), for trunks as for phones."
```

```quiz
question: "A voicemail system receives INVITE sip:voicemail@example.com;target=bob%40example.com;cause=486. Which greeting should it play?"
choices:
  - text: "Bob's busy greeting: target names the mailbox and cause=486 means user busy"
    correct: true
    why: "RFC 4458 §2: target carries the mailbox and cause carries the redirecting reason; 486 is User busy (408 is No reply, 302 Unconditional)."
  - text: "Bob's no-answer greeting, because 486 is a timeout"
    why: "In RFC 4458 §2.2, No reply is 408; 486 is User busy."
  - text: "The caller's own mailbox, because the From header names the caller"
    why: "RFC 4458 puts the mailbox in the target parameter of the Request-URI, not in From."
```

*In the labs:* `voip-sip-trunk-between-pbxs` joins two offices' PBXs with a SIP trunk and a dial
plan that sends the other office's numbers across it; the `voip-dial-plans` series rewrites what
people dial into +E.164 before the trunk (`voip-dial-plans-e164`) and falls back to a second carrier
when the first refuses a call or goes silent (`voip-dial-plans-trunk-failover`). The same series has
a caller identity lab, which sends `P-Asserted-Identity` on a trunk and reads it on the wire.

## Summary

- A PBX is a B2BUA with a dial plan: it ends each call on one leg, matches the dialed digits, and
  starts a second leg to the destination.
- Contexts are the security boundary. Calls from the trunk land in their own context, which must not
  reach the outbound routes.
- When several patterns match, Asterisk uses the most specific one, whatever their order in the
  file.
- A trunk proves who the PBX is either by registration with a password or by its public address.
  Registration suits an address that changes.
- DNS can choose the carrier's transport (NAPTR), server and port (SRV) and address. A port written
  in the URI switches the SRV step off.
- E.164 gives every number one international form of at most 15 digits. ENUM reverses the digits
  into a DNS name to find a SIP address.
- P-Asserted-Identity carries the real caller inside a trust domain, and Privacy: id tells the
  carrier to remove it at the edge.
- A full trunk says 503 at once. A silent one has to be found with OPTIONS pings, or each caller
  waits out Timer B.
- An emergency call is routed by the location it carries, so a phone that moves needs its location
  kept current.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Dial plan | the rule table that matches dialed digits, changes them and picks a destination | What a PBX does and how dial plans work |
| Context | a separate part of the dial plan that decides what a caller can reach | What a PBX does and how dial plans work |
| SIP trunk | a SIP and RTP link between a PBX and a carrier, in place of physical circuits | SIP trunks and Direct Inward Dialing |
| Direct Inward Dialing (DID) | published outside numbers that the PBX routes to a person, menu or queue | SIP trunks and Direct Inward Dialing |
| NAPTR and SRV | the DNS records that name a domain's transports, then its servers and ports | Finding the carrier's servers |
| E.164 | the international number format: a plus sign, a country code and the national number | E.164 numbering and ENUM |
| ENUM | looking up an E.164 number in DNS to get a SIP address | E.164 numbering and ENUM |
| P-Asserted-Identity (PAI) | the caller's identity as a trusted network vouches for it | Caller ID, P-Asserted-Identity and Privacy |
| Trust domain | the networks that agreed to accept each other's asserted identities | Caller ID, P-Asserted-Identity and Privacy |
| History-Info | the header that records every address a request was sent to | Forwarded calls |
| Call admission control (CAC) | counting calls and refusing the one that would not fit | Keeping a trunk healthy |
| Qualify | Asterisk's regular OPTIONS ping to a trunk or phone | Keeping a trunk healthy |

## Check your understanding

1. What is the maximum number of digits in an ITU-T E.164 telephone number (excluding the `+`)?

   <details class="deeper"><summary>Answer</summary>

   15 digits (Country Code + National Significant Number).

   </details>

2. Why does a PBX act as a B2BUA rather than a pure SIP proxy?

   <details class="deeper"><summary>Answer</summary>

   Acting as a B2BUA lets the PBX terminate one dialog and originate another, enabling dial-plan
   applications (voicemail, IVR, queues, call recording), codec transcoding, topology hiding and
   trunk interworking that a pure RFC 3261 proxy cannot perform.

   </details>

3. What is the difference between `From:` and `P-Asserted-Identity:` on a SIP trunk?

   <details class="deeper"><summary>Answer</summary>

   `From:` is supplied by the calling device (or anonymized when privacy is requested) and is not
   cryptographically trusted; `P-Asserted-Identity` (RFC 3325) is asserted by a trusted network
   element inside a Trust Domain to identify the verified caller for billing, routing and policy.

   </details>

4. Why does nomadic VoIP require dynamic location tracking or user-updated addresses for emergency
   calls?

   <details class="deeper"><summary>Answer</summary>

   Because an IP phone can register to the same PBX from a different building or city; without
   up-to-date location information (via switch/subnet mapping, ELIN or PIDF-LO), an emergency call
   can route to the wrong city's PSAP.

   </details>

## Where you'll see this

- `voip-reading-emergency-calling`: the whole emergency call, from the dial string to the PSAP's
  callback: `urn:service:sos`, PIDF-LO in the `Geolocation` header, LoST routing and the U.S. rules.

- `voip-reading-sip-security`: how toll fraud exploits misconfigured PBX dial plans, and how
  STIR/SHAKEN extends caller-ID trust beyond bilateral PAI trust domains.
- `voip-reading-troubleshooting-voip`: tracing two-legged B2BUA calls across a PBX when internal
  and trunk Call-IDs differ.

## Reference

- [Cisco: Understand Emergency Responder (CER 9.x and earlier)](https://www.cisco.com/c/en/us/support/docs/voice-unified-communications/emergency-responder/116058-cisco-emergency-responder-00.html): ELIN as the caller ID matched to the ALI record, callback through the ELIN, ELIN as a DID (sections ERLs, ALIs, Call Back Number (ELIN))
- [ITU-T E.164](https://www.itu.int/rec/T-REC-E.164): The international public telecommunication numbering plan (15-digit maximum)
- [RFC 6116](https://www.rfc-editor.org/rfc/rfc6116.html): The E.164 to Uniform Resource Identifiers (URI) Dynamic Delegation Discovery System (DDDS) Application (ENUM), S. Bradner, L. Conroy and K. Fujiwara, March 2011: §1 decentralized lookup and e164.arpa subdomain policies, §2 private dialing plans use another apex and must not be called ENUM (E.164 numbering and ENUM)
- P. Faltstrom, ["E.164 number and DNS", RFC 2916](https://www.rfc-editor.org/rfc/rfc2916.html), September 2000: §1 the first ENUM and why DNS, §2 e164.arpa divided into subdomains (E.164 numbering and ENUM)
- [RFC 3325](https://www.rfc-editor.org/rfc/rfc3325.html): Private Extensions to the Session Initiation Protocol (SIP) for Asserted Identity within Trusted Networks (`P-Asserted-Identity`), C. Jennings, J. Peterson and M. Watson, November 2002: §1 applicability, Spec(T), unsigned identities, closed networks; §3 caller ID, blocking and call trace (Caller ID)
- J. Peterson, C. Jennings, E. Rescorla and C. Wendt, ["Authenticated Identity Management in the Session Initiation Protocol (SIP)", RFC 8224](https://www.rfc-editor.org/rfc/rfc8224.html), February 2018: Abstract, baseline SIP inadequate across domains, a signature header; §8 identity taken from P-Asserted-Identity by local policy (Caller ID)
- [RFC 3323](https://www.rfc-editor.org/rfc/rfc3323.html): A Privacy Mechanism for the Session Initiation Protocol (SIP) (`Privacy: id`)
- [47 CFR 9.16](https://www.law.cornell.edu/cfr/text/47/9.16): MLTS 911 rules ((b)(1): 911 with no prefix such as 9)
- [RFC 4119](https://www.rfc-editor.org/rfc/rfc4119.html) and [RFC 5031](https://www.rfc-editor.org/rfc/rfc5031.html): PIDF-LO (Presence Information Data Format Location Object) and `urn:service:sos`
- [RFC 3263](https://www.rfc-editor.org/rfc/rfc3263.html): Locating SIP Servers (§4.1 NAPTR services SIP+D2U/D2T, SIPS+D2T and the example records; §4.2 explicit port skips SRV, A/AAAA fallback; §4.3 what counts as failure, new Via branch to the next server)
- [RFC 2782](https://www.rfc-editor.org/rfc/rfc2782.html): A DNS RR for specifying the location of services (DNS SRV): lowest priority first, weight within a priority
- [RFC 3403](https://www.rfc-editor.org/rfc/rfc3403.html): DDDS Part Three: The DNS Database (§4.1 NAPTR order and preference, lowest first)
- [RFC 7044](https://www.rfc-editor.org/rfc/rfc7044.html): An Extension to SIP for Request History Information (`History-Info`; §10.2 Reason, §10.3 indexing, §10.4 rc/mp/np, §12.1 PBX voicemail)
- [RFC 5806](https://www.rfc-editor.org/rfc/rfc5806.html): Diversion Indication in SIP (Historic; §4 syntax: reason values, counter)
- [RFC 4458](https://www.rfc-editor.org/rfc/rfc4458.html): SIP URIs for Applications such as Voicemail and Interactive Voice Response (§2 target and cause, §2.2 cause values 486, 408, 302)
- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html): SIP (§11 OPTIONS, §17.1.1.2 Timer B = 64 × T1, §21.4.4 403 "SHOULD NOT be repeated", §21.5.4 503 and Retry-After)
- [NANPA: About the NANP](https://nanpa.com/about): ten-digit NXX-NXX-XXXX format, N = 2–9 and X = 0–9, country code 1, 20 countries, created by AT&T in 1947 and used from 1951 (Introduction)
- [ITU-T E.164 (11/2010), contents](https://www.itu.int/dms_pubrec/itu-t/rec/e/T-REC-E.164-201011-I!!TOC-HTM-E.htm): number structures for geographic areas, global services, networks and groups of countries
- [Asterisk documentation — Pattern Matching](https://docs.asterisk.org/Configuration/Dialplan/Pattern-Matching/): sort order (most specific first), the _64NX example, wildcards and fall-through
- [Asterisk — res_pjsip_outbound_registration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip_outbound_registration/): server_uri, client_uri, expiration 3600, retry_interval 60, max_retries 10, forbidden_retry_interval 0
- [Asterisk — res_pjsip](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/) and [res_pjsip_endpoint_identifier_ip](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip_endpoint_identifier_ip/): qualify_frequency (default 0), qualify_timeout (3.0 s), send_diversion (default yes), send_history_info (default no); identify `match`
- [Asterisk — GROUP_COUNT()](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Functions/GROUP_COUNT/): counts the channels in a group
- [Kamailio 5.8 dispatcher module](https://www.kamailio.org/docs/modules/5.8.x/modules/dispatcher.html): ds_ping_interval (probing inactive gateways)
- [Cisco CallManager System Guide 4.2(1): Call Admission Control](https://www.cisco.com/en/US/docs/voice_ip_comm/cucm/admin/4_2_1/ccmsys/a02cac.html): quality degrades with too many calls on a link; rejected calls get reorder tone; PSTN reroute
- [Asterisk documentation — Dialplan](https://docs.asterisk.org/Configuration/Dialplan/) and [FreeSWITCH documentation — XML Dialplan](https://developer.signalwire.com/freeswitch/FreeSWITCH-Explained/Dialplan/XML-Dialplan/)
- Federal Communications Commission, ["IP-Enabled Services; E911 Requirements for IP-Enabled Service Providers, First Report and Order (FCC 05-116)"](https://docs.fcc.gov/public/attachments/FCC-05-116A1.pdf), adopted 19 May 2005, released 3 June 2005: para. 1 and note 2 (the Texas, Connecticut and Florida incidents), para. 37 (120 days, callback number and Registered Location), para. 46 (customer-provided, updatable Registered Location) (Emergency calling on VoIP, in outline, and its Going deeper fold)
