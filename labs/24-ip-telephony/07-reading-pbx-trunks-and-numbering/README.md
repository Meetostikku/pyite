# PBX, SIP trunks and numbering: dial plans, E.164, ENUM, PAI and emergency calls

A Session Initiation Protocol (SIP) proxy can connect `sip:alice@atlanta.example.com` to
`sip:bob@biloxi.example.com`, but real companies need more than that. They need four-digit desk
extensions, voicemail, call queues, "Press 1 for Sales" menus, and a bridge to ordinary telephone
numbers on the **Public Switched Telephone Network (PSTN)**.

That is the job of a **Private Branch Exchange (PBX)** connected to a carrier over a **SIP trunk**.
The PBX sits in the middle of every call, matches dialled digits against a **dial plan**, and
hands external calls to the carrier. This lesson explains the pieces that tie an enterprise Voice
over Internet Protocol (IP) system—or VoIP—to the global phone network:

- how PBXs like Asterisk and FreeSWITCH route calls with dial-plan contexts and pattern rules;
- how SIP trunks and Direct Inward Dialing (DID) replace physical phone circuits;
- how global numbering (**E.164**) and **E.164 Number Mapping (ENUM)** work;
- how carriers pass verified caller ID with **`P-Asserted-Identity`** and route emergency calls to
  the right dispatch centre.

## What a PBX does and how dial plans work

**The problem.** A company has 200 employees. They want to dial `1002` to reach Bob, hear voicemail
after 20 seconds, transfer calls to Accounting, and dial outside numbers—without exposing internal
IP addresses or letting outside callers abuse the company's phone bill.

**The fix.** A **PBX** (such as open-source **Asterisk** or **FreeSWITCH**) sits in the middle as
a **Back-to-Back User Agent (B2BUA)**. It hosts extensions, voicemail, Interactive Voice Response
(IVR) menus, and call queues. Every call ends on the PBX as one leg, and the PBX starts a second
leg by following its **dial plan**—a rule table that matches dialled digits, transforms them, and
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
| `${EXTEN}` / `${EXTEN:1}` | The dialled number; `:1` slices off the first digit (stripping the leading `9`) |
| `1` / `same => n` | Step `1` runs first; `n` means "next step" in order |

```show
title: "Internal PBX call: B2BUA dialplan bridging ext 1001 to ext 1002"
text: "Extension 1001 dials 1002. Asterisk matches _1XXX in [internal], terminates Leg 1, and originates Leg 2 with a new Call-ID."
simplifies: "Both phones are already registered to the PBX; 100 Trying and 180 Ringing are abbreviated."
stage:
  nodes:
    p1: {at: [40, 120], kind: phone, label: "ext 1001 (alice)"}
    pbx: {at: [260, 120], kind: pbx, label: "PBX (Asterisk)"}
    p2: {at: [480, 120], kind: phone, label: "ext 1002 (bob)"}
  links: [p1-pbx, pbx-p2]
tables:
  "PBX active legs":
    columns: [leg, Call-ID, context, action]
    rows: []
simulate:
  - caption: "Alice dials 1002. Her phone sends INVITE (Call-ID leg-A) to the PBX. The PBX looks up 1002 in Alice's [internal] context and matches _1XXX."
    send:
      - path: [p1, pbx]
        label: "INVITE 1002 (leg-A)"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Req-URI: "sip:1002@pbx", Call-ID: leg-A, Context: "[internal]"}
    tables: {"PBX active legs": {set: [["Leg 1 (in)", leg-A, "[internal]", "matched _1XXX"]]}}
  - caption: "As a B2BUA, the PBX originates a brand-new INVITE (Call-ID leg-B) to Bob's registered Contact. When Bob answers 200 OK on leg B, the PBX sends its own 200 OK to Alice on leg A and bridges the audio between the two legs."
    send:
      - path: [pbx, p2]
        label: "INVITE 1002 (leg-B)"
        color: "#2b8a3e"
        pdu: {proto: SIP INVITE, Req-URI: "sip:1002@bob-ip", Call-ID: leg-B}
      - path: [p2, pbx, p1]
        label: "200 OK → bridged RTP"
        color: "#2b8a3e"
        at: 0.7
    ports: {pbx:p1: {text: "bridged", tone: ok}, pbx:p2: {text: "bridged", tone: ok}}
    tables: {"PBX active legs": {set: [["Leg 2 (out)", leg-B, "(made by the dial plan)", "bridged to leg-A"]]}}
  - caption: "What you end with: one phone call, two SIP calls with two Call-IDs, and the PBX in the middle of both. That position is what lets it follow the rest of the dial plan, such as sending Alice to Bob's voicemail if he doesn't answer within 20 seconds."
```

## SIP trunks and Direct Inward Dialing (DID)

**The problem.** Historically, connecting a company PBX to the PSTN meant leasing physical copper
or fibre circuits — Integrated Services Digital Network Primary Rate Interface (ISDN PRI, 23 or 30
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

For incoming calls, the carrier sends `INVITE sip:+12065550199@pbx.example.com` (putting the
**DID** in the Request-URI or `To:` header). The PBX's `[from-trunk]` dial plan then routes that
DID to a person, IVR, or call queue.

```show
title: "Inbound DID call from a SIP trunk into a PBX queue"
text: "An external PSTN caller dials +1 206 555 0199. Watch the carrier's SIP trunk deliver the INVITE into [from-trunk] and route it to Sales."
simplifies: "IP-authenticated SIP trunk; RTP media anchoring on the PBX is shown as one bridged step."
stage:
  nodes:
    pstn: {at: [40, 120], kind: phone, label: "PSTN caller"}
    itsp: {at: [220, 120], kind: server, label: "ITSP SIP trunk"}
    pbx: {at: [400, 120], kind: pbx, label: "PBX [from-trunk]"}
    sales: {at: [580, 120], kind: phone, label: "Sales ext 2001"}
  links:
    - {pstn-itsp: PSTN}
    - {itsp-pbx: SIP trunk}
    - pbx-sales
tables:
  "PBX DID routing table":
    columns: [DID, context, destination]
    rows: [["+12065550199", "[from-trunk]", "Sales Queue (2001)"]]
simulate:
  - caption: "The caller dials the company's published number on the ordinary phone network. The ITSP, the carrier on the other end of the SIP trunk, turns that call into SIP and sends INVITE sip:+12065550199@pbx over the trunk. The dialled number (the DID) is in the Request-URI."
    send:
      - path: [pstn, itsp]
        label: "PSTN call"
        color: "#868e96"
      - path: [itsp, pbx]
        at: 0.6
        label: "INVITE +12065550199"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Req-URI: "+12065550199", From: "+14155550123", Context: "[from-trunk]"}
        tag: [Req-URI, From]
  - caption: "The PBX matches DID +12065550199 in [from-trunk] and rings Sales agent 2001. Because [from-trunk] has no outbound rules, external callers can never bounce back out to the PSTN. What you end with: a phone-network call answered by an extension on the PBX, routed by the number that was dialled."
    send:
      - path: [pbx, sales]
        label: "INVITE ext 2001"
        color: "#2b8a3e"
        pdu: {proto: SIP INVITE, Target: "ext 2001 (Sales)", Trunk: "isolated"}
    ports: {pbx:sales: {text: "DID matched", tone: ok}}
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

Why is public `e164.arpa.` rarely used for consumer calls today? Privacy concerns (publishing who
owns a phone number in public DNS) and spam kept public adoption small. However, **private /
carrier ENUM** (using an internal DNS zone shared among operators) is widely used inside telecom
cores to route calls directly IP-to-IP between carriers.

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
    rows: [[Dialled E.164, "+12065550100"]]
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
  - caption: "What you end with: a call dialled as a phone number that never touched the PSTN, so no PSTN transit fee. This is why carriers run private ENUM zones between themselves."
```

## Caller ID, `P-Asserted-Identity` and `Privacy`

**The problem.** Anyone can type any phone number into a SIP `From:` header (`From: "Bank"
<sip:+18005550199@...>`). Meanwhile, a legitimate caller who wants to hide their number ("Caller ID
blocked") still needs their carrier to know who placed the call for billing and emergency trace.

**The fix.** **RFC 3325** defines **`P-Asserted-Identity` (PAI)** for use inside a **Trust Domain**
such as an enterprise PBX/SBC and its contracted ITSP. Think of telling the post office your real
return address for billing while asking them to keep it off the envelope:

- The PBX verifies the internal extension and inserts `P-Asserted-Identity: <sip:+12065550100@pbx.example.com>`.
- If the caller asked for privacy, the PBX sets `From: "Anonymous" <sip:anonymous@anonymous.invalid>`
  and adds **`Privacy: id`** (RFC 3323), while **still** sending the true number in
  `P-Asserted-Identity`.
- At the edge of the trust domain, the carrier uses PAI for billing and regulatory logging, sees
  `Privacy: id`, and **strips PAI** before handing the call to an untrusted callee so the caller's
  number stays hidden. For cryptographic caller-ID proof *across* untrusted carriers, see Secure
  Telephone Identity Revisited (STIR) and Signature-based Handling of Asserted information using
  toKENs (SHAKEN) in Lesson 8.

```text
Example — Outbound trunk INVITE with P-Asserted-Identity and Privacy (RFC 3325 / RFC 3323)
INVITE sip:+14155550199@trunk.itsp.example.net SIP/2.0
From: "Anonymous" <sip:anonymous@anonymous.invalid>;tag=81a2
To: <sip:+14155550199@trunk.itsp.example.net>
P-Asserted-Identity: <sip:+12065550100@pbx.example.com>
Privacy: id
```

```show
title: "Outbound trunk call with P-Asserted-Identity and Privacy: id"
text: "Alice dials 9+4155550199 with caller-ID blocking on. Watch the PBX assert her true DID in PAI while Privacy: id tells the carrier to hide it from the callee."
simplifies: "Enterprise PBX and ITSP share a bilateral Trust Domain; the callee is outside that trust domain."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "ext 1001 (private)"}
    pbx: {at: [200, 120], kind: pbx, label: "PBX"}
    itsp: {at: [380, 120], kind: server, label: "ITSP (trust edge)"}
    callee: {at: [560, 120], kind: phone, label: "callee"}
  links: [alice-pbx, pbx-itsp, itsp-callee]
tables:
  "Caller identity at each hop":
    columns: [hop, From, PAI, Privacy]
    rows: []
simulate:
  - caption: "Alice dials 94155550199 with caller-ID blocking on. The PBX strips 9, prepends +1, sets From to Anonymous, adds Privacy: id, and asserts her verified number (+12065550100) in P-Asserted-Identity for the carrier."
    send:
      - path: [alice, pbx, itsp]
        label: "INVITE (PAI + Privacy: id)"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, From: "Anonymous", PAI: "+12065550100", Privacy: id}
        tag: [From, PAI, Privacy]
    tables: {"Caller identity at each hop": {set: [["PBX → ITSP", "Anonymous", "+12065550100", "id"]]}}
  - caption: "The ITSP logs PAI (+12065550100) for billing, honours Privacy: id, and strips P-Asserted-Identity before forwarding the call to the untrusted callee, who sees only 'Anonymous'. What you end with: the carrier knows exactly who called (for billing and traces), the person called does not."
    send:
      - path: [itsp, callee]
        label: "INVITE (Anonymous, no PAI)"
        color: "#2b8a3e"
        pdu: {proto: SIP INVITE, From: "Anonymous", PAI: "(stripped)"}
        new: [PAI]
    ports: {callee:itsp: {text: "sees Anonymous", tone: ok}}
    tables: {"Caller identity at each hop": {set: [["ITSP → Callee", "Anonymous", "stripped", "honoured"]]}}
```

## Emergency calling on VoIP, in outline

**The problem.** On a copper landline, the phone company knows the exact street address of the
pair of wires plugged into the wall. On VoIP, an IP phone can be unplugged in Seattle, carried on
a plane to Chicago, plugged into a hotel Ethernet jack, and register right back to the Seattle PBX.
If that employee dials `911` (or `112` / `999`), sending the call to Seattle's Public Safety
Answering Point (PSAP) could cost a life.

**The fix.** Emergency calling on VoIP solves two problems: **routing** to the right local PSAP
(the emergency dispatch centre for `911`, `112`, or `999`) and delivering a **dispatchable
location** (street address, floor, and room).

1. **Recognising emergency calls:** PBXs match emergency numbers (`911`, `112`, `999`) or the
   standard SIP emergency Uniform Resource Name (URN) **`urn:service:sos`** (RFC 5031) with top
   priority. Users must never have to dial a `9` prefix first—a rule written into U.S. law by
   Kari's Law.
2. **Attaching location:** companies map each desk phone's subnet, switch port—learned via Link
   Layer Discovery Protocol (LLDP)—or user profile to a physical address. They pass that location
   in one of two ways:
   - An **Emergency Location Identification Number (ELIN)**: a callback number pre-registered in
     the carrier's Automatic Location Identification (ALI) database.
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
        pdu: {proto: SIP Emergency, Dialled: "911 / urn:service:sos", Location: "Seattle HQ, Fl 4"}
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

*In the labs:* `voip-sip-trunk-between-pbxs` joins two offices' PBXs with a SIP trunk and a dial plan
that sends the other office's numbers across it; the `voip-dial-plans` series rewrites what people dial
into +E.164 before the trunk (`voip-dial-plans-e164`) and falls back to a second carrier when the first
refuses a call or goes silent (`voip-dial-plans-trunk-failover`). No lab reads `P-Asserted-Identity` on
the wire yet.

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

   `From:` is supplied by the calling device (or anonymised when privacy is requested) and is not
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

- `voip-reading-sip-security`: how toll fraud exploits misconfigured PBX dial plans, and how
  STIR/SHAKEN extends caller-ID trust beyond bilateral PAI trust domains.
- `voip-reading-troubleshooting-voip`: tracing two-legged B2BUA calls across a PBX when internal
  and trunk Call-IDs differ.

## Reference

- [ITU-T E.164](https://www.itu.int/rec/T-REC-E.164): The international public telecommunication numbering plan (15-digit maximum)
- [RFC 6116](https://www.rfc-editor.org/rfc/rfc6116): The E.164 to Uniform Resource Identifiers (URI) Dynamic Delegation Discovery System (DDDS) Application (ENUM)
- [RFC 3325](https://www.rfc-editor.org/rfc/rfc3325): Private Extensions to the Session Initiation Protocol (SIP) for Asserted Identity within Trusted Networks (`P-Asserted-Identity`)
- [RFC 3323](https://www.rfc-editor.org/rfc/rfc3323): A Privacy Mechanism for the Session Initiation Protocol (SIP) (`Privacy: id`)
- [RFC 4119](https://www.rfc-editor.org/rfc/rfc4119) and [RFC 5031](https://www.rfc-editor.org/rfc/rfc5031): PIDF-LO (Presence Information Data Format Location Object) and `urn:service:sos`
- [Asterisk documentation — Dialplan](https://docs.asterisk.org/Configuration/Dialplan/) and [FreeSWITCH documentation — XML Dialplan](https://developer.signalwire.com/freeswitch/FreeSWITCH-Explained/Dialplan/XML-Dialplan/)
