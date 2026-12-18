# SIP fundamentals: roles, URIs, transactions, dialogs and registration

Real-time Transport Protocol (RTP) carries the audio of a phone call, but it has no way to find
the person you want to call, ring their phone, agree on a codec, or hang up. That is the job of
**signalling**.

In modern Internet Protocol (IP) telephony, signalling uses the **Session Initiation Protocol
(SIP)**, defined in Request for Comments (RFC) 3261. SIP borrows its plain-text request-and-reply
style from the Hypertext Transfer Protocol (HTTP) and email. Once you know its main parts, you can
read a call right off the wire:

- **who plays each role** (phones, proxies, registrars, redirect servers, and Back-to-Back User
  Agents);
- **how SIP names people and finds servers** with SIP addresses and Domain Name System (DNS)
  lookups;
- **what a SIP message looks like** and how SIP tells a single exchange (a transaction) apart from
  a whole call (a dialog);
- **how a phone registers its current IP address** safely using Digest authentication.

## SIP roles: who does what

**The problem.** Alice's laptop gets a new IP address every time she moves from her desk to a
coffee shop. Bob cannot know Alice's current IP address ahead of time. Two phones on different
networks need a way to find, verify, and route calls to each other.

**The fix.** RFC 3261 splits SIP into five logical roles. Think of an office receptionist handling
an incoming call: they can pass your message along (proxy), hand you a direct number to dial
yourself (redirect), or answer you on one line and place a separate call on another line
(Back-to-Back User Agent).

In practice, one server such as Kamailio or OpenSIPS often runs both the proxy and registrar roles
together. A **Private Branch Exchange (PBX)** such as Asterisk or FreeSWITCH—or a **Session Border
Controller (SBC)**—acts as a **Back-to-Back User Agent (B2BUA)**.

- **User Agent (UA):** a SIP endpoint such as a desk phone or softphone. It acts as a **User Agent
  Client (UAC)** when it sends a request and a **User Agent Server (UAS)** when it answers one.
- **Registrar:** a server that accepts `REGISTER` requests and saves a binding in its location
  table. That binding maps a user's permanent public name—their **Address of Record (AoR)**—to
  their device's current IP address (**Contact**).
- **SIP Proxy:** an intermediary that forwards requests and responses on behalf of endpoints
  without terminating the call itself.
- **Redirect server:** a server that replies with a `3xx` response telling the caller where to try
  next, instead of forwarding the request itself.
- **Back-to-Back User Agent (B2BUA):** a server that terminates an incoming call leg as a UAS and
  starts a brand-new outgoing call leg as a UAC.

| Role | What it does | Touches media (RTP)? | Example software |
|---|---|---|---|
| **User Agent (UAC / UAS)** | Originates or terminates calls; switches roles per request | Yes | Desk phone, `pjsua`, `sipp` |
| **Proxy (stateless or stateful)** | Routes requests/responses; adds `Via`, optionally `Record-Route` | No | Kamailio, OpenSIPS |
| **Registrar** | Maintains the location database (`AoR → Contact`) from `REGISTER` | No | Kamailio, OpenSIPS, Asterisk |
| **Redirect server** | Replies `302 Moved Temporarily` with a new `Contact` Uniform Resource Identifier (URI) | No | Routing engine, number-portability server |
| **B2BUA** | Terminates leg A (UAS) and starts independent leg B (UAC) | Usually (can anchor/transcode) | Asterisk, FreeSWITCH, SBCs |

Proxies come in two kinds. A **stateless proxy** forgets every request the instant it forwards it.
It is fast, but it cannot retransmit or ring multiple devices at once. A **stateful proxy**
remembers each active exchange so it can handle User Datagram Protocol (UDP) retransmissions,
timers, and parallel ringing (forking).

Neither kind of proxy terminates the call: both phones still share one `Call-ID` and talk to each
other. A **B2BUA** splits the call into two separate dialogs with different `Call-ID`s. That lets
it hide internal addresses, convert codecs, record calls, or track billing.

```mermaid
flowchart LR
  A["Alice (UA)"] -- "Leg 1 (Call-ID: aaa)" --> B["PBX / SBC<br/>(B2BUA: UAS + UAC)"]
  B -- "Leg 2 (Call-ID: bbb)" --> C["Bob (UA)"]
```

```show
title: Proxy vs Redirect vs B2BUA
text: Three separate calls from Alice to Bob, each through a different kind of SIP server. Watch who sends the INVITE to Bob, and how many Call-IDs the call ends up with.
simplifies: Only the INVITEs and the 302 are drawn; 100 Trying, 180 Ringing, 200 OK, ACK and the audio are left out. Call-IDs are short made-up labels; real ones are long random strings.
stage:
  nodes:
    srv: {at: [260, 30], kind: server, label: "SIP server"}
    alice: {at: [40, 200], kind: phone, label: "alice (caller)"}
    bob: {at: [480, 200], kind: phone, label: "bob (called)"}
  links: [alice-srv, srv-bob, alice-bob]
tables:
  "Who reaches Bob":
    columns: [server mode, INVITE to Bob sent by, Call-IDs in the call]
    rows: []
simulate:
  - caption: "Proxy: Alice sends her INVITE to the server. The proxy looks up where Bob is and passes the SAME request on, adding its own Via header so the replies come back through it. One request, one Call-ID (a1b2) end to end."
    send:
      - path: [alice, srv, bob]
        label: "INVITE (a1b2)"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Call-ID: a1b2, Via: "srv, alice"}
        tag: [Call-ID, Via]
    tables: {"Who reaches Bob": {set: [[Proxy, "the proxy (forwarding)", "1: a1b2"]]}}
  - caption: "Redirect: a new call (Call-ID c3d4). This time the server does not forward anything. It answers 302 Moved Temporarily with Bob's current address in Contact: 'call him there yourself'."
    send:
      - path: [alice, srv]
        label: "INVITE (c3d4)"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Call-ID: c3d4, To: "sip:bob@example.com"}
      - path: [srv, alice]
        label: "302 Moved"
        color: "#e8590c"
        at: 0.7
        pdu: {proto: SIP 302, Call-ID: c3d4, Contact: "sip:bob@192.0.2.50"}
        new: [Contact]
    tables: {"Who reaches Bob": {set: [[Redirect, "(not yet)", "1: c3d4"]]}}
  - caption: "Alice's phone sends a fresh INVITE straight to the Contact it was given. The redirect server has stepped out: it never sees this call again."
    send:
      - path: [alice, bob]
        label: "INVITE → 192.0.2.50"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:bob@192.0.2.50"}
    tables: {"Who reaches Bob": {set: [[Redirect, "alice herself", "1: c3d4"]]}}
  - caption: "B2BUA (a PBX or SBC): another new call. The server answers Alice's INVITE itself, as if it were Bob (leg 1, Call-ID e5f6), then places a brand-new call to Bob as if it were the caller (leg 2, Call-ID x9y8)."
    send:
      - path: [alice, srv]
        label: "INVITE (e5f6)"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Call-ID: e5f6, Role: "Leg 1"}
      - path: [srv, bob]
        label: "INVITE (x9y8)"
        color: "#2b8a3e"
        at: 0.7
        pdu: {proto: SIP INVITE, Call-ID: x9y8, Role: "Leg 2 (new)"}
        new: [Call-ID, Role]
    tables: {"Who reaches Bob": {set: [[B2BUA, "the B2BUA (its own call)", "2: e5f6 + x9y8"]]}}
  - caption: "What you end with: a proxy passes one call along, a redirect server only gives directions, and a B2BUA splits the call in two. Two separate legs are what let a PBX or SBC hide addresses, change codecs and record calls."
```

## SIP URIs and locating a SIP server

**The problem.** SIP addresses look like email addresses (`sip:bob@biloxi.example.com`), not IP
addresses. How does Alice's phone know whether to use UDP, Transmission Control Protocol (TCP), or
Transport Layer Security (TLS)? And which IP address and port handle `biloxi.example.com`?

**The fix.** A **SIP Uniform Resource Identifier (URI)** (RFC 3261 §19.1) follows this pattern:

```text
sip:user@host:port;uri-parameters?headers
```

Here are four common forms:
- `sip:alice@atlanta.example.com` — an Address of Record (public identity).
- `sips:alice@atlanta.example.com` — requires TLS protection on every hop (RFC 3261 §19.1.1;
  default port **5061** instead of **5060**).
- `sip:alice@192.0.2.10:5060;transport=tcp` — a device Contact URI asking for TCP transport.
- `sip:+12065550100@pbx.example.com;user=phone` — marks the user part as a telephone number.

To turn a domain like `biloxi.example.com` into a transport, IP address, and port, RFC 3263 uses a
three-step DNS lookup:

1. **Naming Authority Pointer (NAPTR):** asks which transports the domain supports and prefers
   (`SIPS+D2T` for TLS over TCP, `SIP+D2T` for TCP, `SIP+D2U` for UDP).
2. **Service (SRV) record:** resolves the chosen service (for example `_sips._tcp.biloxi.example.com`
   or `_sip._udp.biloxi.example.com`) to a priority, weight, port, and target hostname.
3. **A / AAAA:** resolves that hostname to an IPv4 or IPv6 address. If no NAPTR or SRV records
   exist, the client falls back to A/AAAA and defaults to UDP port 5060 (or TLS over TCP on 5061
   for `sips:`).

```show
title: Locating a SIP domain with RFC 3263 DNS lookups
text: Follow Alice's proxy resolving biloxi.example.com through NAPTR, SRV and A records before sending an INVITE.
simplifies: One DNS resolver stands in for the delegation chain; DNSSEC and AAAA fallback are omitted.
stage:
  nodes:
    p1: {at: [40, 120], kind: server, label: "atlanta proxy"}
    dns: {at: [260, 40], kind: host, label: "DNS resolver"}
    p2: {at: [480, 120], kind: server, label: "sip1.biloxi :5061"}
  links: [p1-dns, p1-p2]
tables:
  "Resolved target for biloxi.example.com":
    columns: [step, query, answer]
    rows: []
simulate:
  - caption: "Step 1: atlanta proxy queries NAPTR for biloxi.example.com. The domain advertises TLS over TCP (SIPS+D2T) as its top preference, pointing to _sips._tcp.biloxi.example.com."
    send:
      - path: [p1, dns]
        label: "NAPTR?"
        color: "#1c7ed6"
        pdu: {proto: DNS Query, Type: NAPTR, Name: biloxi.example.com}
      - path: [dns, p1]
        label: "SIPS+D2T"
        color: "#2b8a3e"
        at: 0.6
        pdu: {proto: DNS Reply, Service: "SIPS+D2T", Target: "_sips._tcp.biloxi.example.com"}
        new: [Service, Target]
    tables: {"Resolved target for biloxi.example.com": {set: [[1, NAPTR, "_sips._tcp.biloxi.example.com"]]}}
  - caption: "Step 2: atlanta proxy queries SRV for _sips._tcp.biloxi.example.com and learns priority 10, port 5061, host sip1.biloxi.example.com."
    send:
      - path: [p1, dns]
        label: "SRV?"
        color: "#1c7ed6"
        pdu: {proto: DNS Query, Type: SRV, Name: "_sips._tcp.biloxi.example.com"}
      - path: [dns, p1]
        label: "sip1:5061"
        color: "#2b8a3e"
        at: 0.6
        pdu: {proto: DNS Reply, Target: sip1.biloxi.example.com, Port: 5061}
        new: [Target, Port]
    tables: {"Resolved target for biloxi.example.com": {set: [[2, SRV, "sip1.biloxi.example.com:5061"]]}}
  - caption: "Step 3: An A lookup returns 198.51.100.20. atlanta proxy opens a TLS connection to 198.51.100.20:5061 and forwards the INVITE. Three lookups turned one name into a transport, an address and a port; with no NAPTR or SRV records it would have fallen back to A and UDP 5060."
    send:
      - path: [p1, dns]
        label: "A?"
        color: "#1c7ed6"
        pdu: {proto: DNS Query, Type: A, Name: sip1.biloxi.example.com}
      - path: [dns, p1]
        label: "198.51.100.20"
        color: "#2b8a3e"
        at: 0.5
        pdu: {proto: DNS Reply, Address: 198.51.100.20}
      - path: [p1, p2]
        label: "INVITE (TLS :5061)"
        color: "#e8590c"
        at: 1.1
        pdu: {proto: SIP/TLS, Dest: "198.51.100.20:5061", Method: INVITE}
    tables: {"Resolved target for biloxi.example.com": {set: [[3, A, "198.51.100.20:5061 (TLS)"]]}}
```

## Requests, responses and message anatomy

**The problem.** SIP must carry everything from "register my phone" to "ring Bob", "busy", and
"hang up". Proxies also need to read and route those messages without understanding the audio codec
inside.

**The fix.** Every SIP message is plain UTF-8 text made of four parts: a **start-line**, a set of
**headers** (`Name: value`), a blank line (Carriage Return Line Feed, `CRLF`), and an optional
**message body**. Most often that body is a **Session Description Protocol (SDP)** offer or answer
describing the audio stream.

```figure
type: stack
title: Anatomy of a SIP message on the wire (SIP over UDP)
note: "SIP message framing from RFC 3261 §7; transport over UDP/TCP/TLS on ports 5060/5061."
layers:
  - {name: IPv4 / IPv6, bytes: 20, note: "20 B IPv4 (or 40 B IPv6)"}
  - {name: UDP / TCP / TLS, bytes: 8, note: "UDP 5060, TCP 5060, or TLS 5061"}
  - {name: SIP start-line, bytes: var, note: "Method Request-URI SIP/2.0 (or SIP/2.0 Code Reason)", highlight: true}
  - {name: SIP headers, bytes: var, note: "Via, Max-Forwards, From, To, Call-ID, CSeq, Contact, Content-Length", highlight: true}
  - {name: Message body, bytes: var, note: "Optional (e.g. SDP media offer, Content-Type: application/sdp)"}
```

RFC 3261 defines **six core request methods** (and later RFCs add useful extensions):

| Method | RFC | What it does |
|---|---|---|
| `REGISTER` | 3261 | Binds a user's AoR to their device's Contact URI at a registrar |
| `INVITE` | 3261 | Starts a session (call) or modifies an existing one (re-INVITE) |
| `ACK` | 3261 | Confirms receipt of a final response to an `INVITE` (3-way handshake) |
| `BYE` | 3261 | Terminates an established call |
| `CANCEL` | 3261 | Aborts a pending `INVITE` before a final response is received |
| `OPTIONS` | 3261 | Queries a server or peer's capabilities (also widely used as a keepalive) |
| `PRACK`, `UPDATE`, `REFER`, `INFO`, `SUBSCRIBE`/`NOTIFY` | Extensions | Reliable provisionals (3262), early media updates (3311), call transfer (3515), mid-call info (6086), presence/Message Waiting Indicator (MWI) (6665) |

Every response carries a three-digit **status code** grouped into six classes (RFC 3261 §7.2):

| Class | Meaning | Final? | Common examples |
|---|---|---|---|
| `1xx` | **Provisional** (progress update) | No | `100 Trying`, `180 Ringing`, `183 Session Progress` |
| `2xx` | **Success** | Yes | `200 OK` |
| `3xx` | **Redirection** | Yes | `301 Moved Permanently`, `302 Moved Temporarily` |
| `4xx` | **Client Error** | Yes | `401 Unauthorized`, `403 Forbidden`, `404 Not Found`, `407 Proxy Auth Required`, `408 Request Timeout`, `486 Busy Here`, `487 Request Terminated` |
| `5xx` | **Server Error** | Yes | `500 Server Internal Error`, `503 Service Unavailable` |
| `6xx` | **Global Failure** | Yes | `603 Decline` |

## Transactions versus dialogs

**The problem.** During one phone call, two phones exchange many SIP messages: `INVITE`,
`100 Trying`, `180 Ringing`, `200 OK`, `ACK`, later a re-`INVITE` to put the call on hold, and
finally `BYE` and `200 OK`. How does a phone know which reply answers which request, and which
requests belong to the same call?

**The fix.** RFC 3261 separates **transactions** (§17) from **dialogs** (§12). Think of a
transaction as a single question-and-answer exchange, and a dialog as the entire conversation that
contains many exchanges.

**A transaction** is one SIP request plus all responses to it, from the first `1xx` through the
final `2xx`–`6xx`.
- Over UDP, the transaction layer handles retransmissions. It starts at **T1 = 500 ms** and doubles
  each time (`INVITE` doubles without a cap; other requests cap at **T2 = 4 s**). It times out at
  Timer B or Timer F = 64 × T1 = **32 s**.
- Two fields uniquely identify a transaction: the top `Via` header's **`branch` parameter**—which
  in RFC 3261 MUST start with the 7-character magic cookie **`z9hG4bK`**—and the method in
  **`CSeq`**.

**A dialog** is the longer-lived peer-to-peer call relationship between two user agents. A `2xx`
response to an `INVITE` confirms the dialog (a `1xx` with a `To` tag creates an *early dialog*).
- Three values uniquely identify a dialog: **`Call-ID`**, the **`From` tag** (chosen by the
  caller), and the **`To` tag** (added by the callee).
- Inside a dialog, `CSeq` increments by 1 for each new request (`1 INVITE`, `2 BYE`). Every new
  request also gets a **brand-new `Via` `branch`** because it starts a new transaction.

Watch one famous RFC 3261 twist. An `ACK` to a **non-2xx** error response (like `486 Busy Here`)
stays inside the **same `INVITE` transaction** (same `Via` `branch`). An `ACK` to a **`200 OK`** is
a **separate transaction** with a **new `Via` `branch`**, because `200 OK` is retransmitted end to
end by the UAS rather than hop by hop by proxies.

```show
title: "One dialog, three transactions: watching Call-ID, tags and Via branch"
text: Trace how Call-ID and From/To tags stay fixed across a call while each new transaction gets a fresh Via branch and CSeq.
simplifies: Direct UA-to-UA call (no proxy); SDP bodies and RTP media are omitted.
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    bob: {at: [460, 120], kind: phone, label: "bob"}
  links: [alice-bob]
tables:
  "Transaction vs Dialog state":
    columns: [txn, Via branch, CSeq, Dialog ID (Call-ID / tags)]
    rows: []
simulate:
  - caption: "Transaction 1 begins: Alice sends INVITE with Call-ID c84, From tag a1, no To tag yet, CSeq 1 INVITE, and branch z9hG4bK-111."
    send:
      - path: [alice, bob]
        label: "INVITE (CSeq 1)"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Via branch: z9hG4bK-111, Call-ID: c84, From tag: a1, To tag: "(none)", CSeq: "1 INVITE"}
        tag: [Via branch, CSeq, Call-ID]
    tables: {"Transaction vs Dialog state": {set: [["Txn 1 (INVITE)", z9hG4bK-111, "1 INVITE", "c84 / a1 / —"]]}}
  - caption: "Bob answers 200 OK echoing the same branch (z9hG4bK-111) and adding To tag b9. The dialog (c84 + a1 + b9) is now confirmed."
    send:
      - path: [bob, alice]
        label: "200 OK"
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Via branch: z9hG4bK-111, Call-ID: c84, From tag: a1, To tag: b9, CSeq: "1 INVITE"}
        new: [To tag]
        tag: [Via branch, To tag]
    ports: {alice:bob: {text: "dialog up", tone: ok}, bob:alice: {text: "dialog up", tone: ok}}
    tables: {"Transaction vs Dialog state": {set: [["Txn 1 (INVITE)", z9hG4bK-111, "1 INVITE", "c84 / a1 / b9 (confirmed)"]]}}
  - caption: "Alice sends ACK for 200 OK. Because it acknowledges a 2xx, RFC 3261 gives it a NEW Via branch (z9hG4bK-222) while keeping CSeq number 1 (1 ACK) and the same dialog ID."
    send:
      - path: [alice, bob]
        label: "ACK (new branch)"
        color: "#2b8a3e"
        pdu: {proto: SIP ACK, Via branch: z9hG4bK-222, Call-ID: c84, From tag: a1, To tag: b9, CSeq: "1 ACK"}
        new: [Via branch, CSeq]
        tag: [Via branch, CSeq]
    tables: {"Transaction vs Dialog state": {set: [["Txn 2 (2xx ACK)", z9hG4bK-222, "1 ACK", "c84 / a1 / b9"]]}}
  - caption: "Later, Alice hangs up with BYE: new transaction (branch z9hG4bK-333), CSeq increments to 2 BYE, same dialog ID. Bob replies 200 OK on branch z9hG4bK-333 and tears down the dialog. In all: three transactions, each with its own branch, inside one dialog whose Call-ID and tags never changed."
    send:
      - path: [alice, bob]
        label: "BYE (CSeq 2)"
        color: "#c92a2a"
        pdu: {proto: SIP BYE, Via branch: z9hG4bK-333, Call-ID: c84, From tag: a1, To tag: b9, CSeq: "2 BYE"}
        new: [Via branch, CSeq]
      - path: [bob, alice]
        label: "200 OK (BYE)"
        color: "#c92a2a"
        at: 0.7
        pdu: {proto: SIP 200 OK, Via branch: z9hG4bK-333, Call-ID: c84, CSeq: "2 BYE"}
    ports: {alice:bob: {text: "closed", tone: muted}, bob:alice: {text: "closed", tone: muted}}
    tables: {"Transaction vs Dialog state": {set: [["Txn 3 (BYE)", z9hG4bK-333, "2 BYE", "c84 / a1 / b9 (terminated)"]]}}
```

```show
title: "UDP transaction timeout: Timer A retransmissions and Timer B (32 s)"
text: "When a SIP server is unreachable over UDP, the transaction layer retransmits INVITE on an exponential backoff until Timer B (64 × T1 = 32 s) fires."
simplifies: "RFC 3261 §17.1.1.2 INVITE client transaction over UDP with default T1 = 500 ms; the six retransmissions are summarised in one step."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice (UAC)"}
    proxy: {at: [460, 120], kind: server, label: "proxy (down)"}
  links: [alice-proxy]
tables:
  "INVITE client transaction":
    columns: [time, state, timer]
    rows: []
simulate:
  - caption: "At t = 0 s, Alice sends INVITE over UDP (branch z9hG4bK-99). Because UDP is unreliable, she starts Timer A (500 ms) and Timer B (32 s)."
    links: {alice:proxy: down}
    send:
      - path: [alice, proxy]
        label: "INVITE #1 (t=0)"
        color: "#1c7ed6"
        drop: "unreachable"
        pdu: {proto: SIP INVITE, Branch: z9hG4bK-99, Timer A: 500 ms, Timer B: 32 s}
    tables: {"INVITE client transaction": {set: [["0.0 s", Calling, "A=0.5 s, B=32 s"]]}}
  - caption: "No 100 Trying arrives. Timer A fires at 0.5 s and doubles (1 s, 2 s, 4 s, 8 s, 16 s), retransmitting at 0.5, 1.5, 3.5, 7.5, 15.5 and 31.5 s, the exact same INVITE and branch each time."
    send:
      - path: [alice, proxy]
        label: "INVITE resend (same branch)"
        color: "#e8590c"
        drop: "still unreachable"
        pdu: {proto: SIP INVITE, Branch: z9hG4bK-99, Retransmit: "0.5, 1.5, 3.5, 7.5, 15.5, 31.5 s"}
        new: [Retransmit]
    tables: {"INVITE client transaction": {set: [["0.5–31.5 s", Calling, "Timer A doubling"]]}}
  - caption: "At t = 32 s (64 × T1), Timer B fires. The transaction layer gives up and reports 408 Request Timeout locally to Alice's phone. Seven copies sent, none answered: an unreachable server over UDP leaves the caller waiting about half a minute before the call fails."
    ports: {alice:proxy: {text: "408 timeout", tone: bad}}
    tables: {"INVITE client transaction": {set: [["32.0 s", Terminated, "Timer B → 408"]]}}
```

```quiz
question: "A call between Alice and Bob is active. Alice presses Hold, sending a re-INVITE inside the existing call. Which headers change compared to the original INVITE?"
choices:
  - text: "Call-ID and From tag stay the same (with Bob's To tag now included); Via branch is new and CSeq increments by 1"
    correct: true
    why: "The re-INVITE is a new transaction inside the same dialog, so the dialog tuple (Call-ID, From tag, To tag) is preserved while Via branch and CSeq advance."
  - text: "A brand-new Call-ID is generated so the two INVITEs don't collide"
    why: "A new Call-ID would start a completely separate dialog instead of modifying the active call."
  - text: "Via branch stays the same because it is the same call"
    why: "Via branch identifies a single transaction, not the whole call; reusing it would cause the receiver to treat the re-INVITE as a duplicate retransmission."
```

## `REGISTER` and digest authentication

**The problem.** Before anyone can call `sip:alice@atlanta.example.com`, the domain's registrar
needs Alice's current IP address and port. At the same time, the registrar must stop an attacker
from registering their own IP under Alice's name and stealing her calls.

**The fix.** Alice's phone sends a **`REGISTER`** request (RFC 3261 §10) with her public AoR in
`To:` and her device's IP and port in `Contact:`. The registrar never trusts the first request and
never asks for a cleartext password. Instead, it uses **HTTP Digest authentication** (RFC 3261
§22.4, RFC 2617, updated by RFC 7616):

1. Alice sends `REGISTER` with no credentials (`CSeq: 1 REGISTER`).
2. The registrar replies **`401 Unauthorized`** with a `WWW-Authenticate: Digest` header carrying a
   `realm` and a fresh random **`nonce`**. (When a *proxy* challenges an `INVITE`, it sends
   **`407 Proxy Authentication Required`** with `Proxy-Authenticate`, and the phone answers with
   `Proxy-Authorization`.)
3. Alice hashes her username, realm, password, SIP method, Request-URI, and the server's `nonce`.
   Classic RFC 3261 uses Message Digest 5 (MD5); RFC 8760 adds Secure Hash Algorithm 256 (SHA-256).
   She then sends a new `REGISTER` (`CSeq: 2 REGISTER`, new `Via` `branch`) carrying that `response`
   hash in an `Authorization:` header.
4. The registrar runs the same hash using its stored secret. If the hashes match, it saves the
   binding (`AoR → Contact`) with an `Expires` timer—often 3600 s, or shorter behind Network
   Address Translation (NAT)—and replies **`200 OK`**.

Here is an example `REGISTER` and `401` challenge adapted from RFC 3261 §24.1:

```text
Example — Step 1: initial REGISTER (unauthenticated)
REGISTER sip:registrar.atlanta.example.com SIP/2.0
Via: SIP/2.0/UDP 192.0.2.10:5060;branch=z9hG4bKnashds7
Max-Forwards: 70
From: Alice <sip:alice@atlanta.example.com>;tag=456248
To: Alice <sip:alice@atlanta.example.com>
Call-ID: 843817637684230@998sdasdh09
CSeq: 1826 REGISTER
Contact: <sip:alice@192.0.2.10:5060>
Expires: 3600
Content-Length: 0

Example — Step 2: registrar challenge
SIP/2.0 401 Unauthorized
Via: SIP/2.0/UDP 192.0.2.10:5060;branch=z9hG4bKnashds7
From: Alice <sip:alice@atlanta.example.com>;tag=456248
To: Alice <sip:alice@atlanta.example.com>;tag=1410948204
Call-ID: 843817637684230@998sdasdh09
CSeq: 1826 REGISTER
WWW-Authenticate: Digest realm="atlanta.example.com",
  nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093", qop="auth", algorithm=MD5
Content-Length: 0
```

```show
title: REGISTER with 401 Digest challenge and registrar binding table
text: Step through Alice's desk phone registering with atlanta's registrar and watch the location table update.
simplifies: Single UDP hop with no NAT; MD5 digest response is abbreviated.
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice · 192.0.2.10"}
    reg: {at: [460, 120], kind: server, label: "registrar · atlanta"}
  links: [alice-reg]
tables:
  "Registrar bindings (location table)":
    columns: [AoR, Contact, Expires]
    rows: []
simulate:
  - caption: "Alice's phone boots and sends REGISTER with her AoR in To: and her IP in Contact:. No Authorization header is included yet."
    send:
      - path: [alice, reg]
        label: "REGISTER (CSeq 1)"
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, To: "alice@atlanta", Contact: "192.0.2.10:5060", CSeq: "1 REGISTER", Expires: 3600}
        tag: [To, Contact, Expires]
  - caption: "The registrar rejects the unauthenticated request with 401 Unauthorized and sends a fresh nonce in WWW-Authenticate. Nothing is written to the binding table."
    send:
      - path: [reg, alice]
        label: "401 Unauthorized"
        color: "#e8590c"
        pdu: {proto: SIP 401, CSeq: "1 REGISTER", Realm: atlanta.example.com, Nonce: "dcd98b71..."}
        new: [Realm, Nonce]
        tag: [Realm, Nonce]
  - caption: "Alice computes the digest hash using her secret and the nonce, then sends a new REGISTER transaction (CSeq 2, new branch) carrying Authorization."
    send:
      - path: [alice, reg]
        label: "REGISTER + Auth"
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, CSeq: "2 REGISTER", Auth: "Digest resp=6629fae4...", Contact: "192.0.2.10:5060", Expires: 3600}
        new: [CSeq, Auth]
        tag: [CSeq, Auth]
  - caption: "The registrar verifies the digest, writes Alice's AoR → Contact binding for 3600 s (the Expires value), and replies 200 OK. From now on, a call to sip:alice@atlanta is sent to 192.0.2.10:5060, until the binding expires or the phone registers again."
    send:
      - path: [reg, alice]
        label: "200 OK"
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, CSeq: "2 REGISTER", Contact: "192.0.2.10:5060", Expires: 3600}
    ports: {alice:reg: {text: "registered", tone: ok}}
    tables: {"Registrar bindings (location table)": {set: [["sip:alice@atlanta", "sip:alice@192.0.2.10:5060", "3600 s"]]}}
```

What happens when registration goes wrong, or when Alice logs out?

```show
title: Registration failure (bad password) and clean deregistration
text: See how a registrar handles wrong credentials (403 Forbidden) and how a phone cleanly removes its binding on shutdown (Expires 0).
simplifies: Continues from Alice's binding a minute after she registered (60 of its 3600 s used, so 3540 s left); a second device (eve) tries to register as Alice with a wrong password.
stage:
  nodes:
    alice: {at: [40, 50], kind: phone, label: "alice · 192.0.2.10"}
    eve: {at: [40, 190], kind: host, label: "eve · 198.51.100.99"}
    reg: {at: [460, 120], kind: server, label: "registrar"}
  links: [alice-reg, eve-reg]
tables:
  "Registrar bindings":
    columns: [AoR, Contact, Expires]
    rows: [["sip:alice@atlanta", "192.0.2.10:5060", "3540 s"]]
simulate:
  - caption: "eve tries to hijack Alice's AoR by sending REGISTER with a wrong digest response. The registrar's hash check fails and it replies 403 Forbidden (or re-challenges 401); Alice's binding is untouched."
    send:
      - path: [eve, reg]
        label: "REGISTER (bad auth)"
        color: "#c92a2a"
        pdu: {proto: SIP REGISTER, To: "alice@atlanta", Contact: "198.51.100.99", Auth: "bad digest"}
      - path: [reg, eve]
        label: "403 Forbidden"
        color: "#c92a2a"
        at: 0.7
        pdu: {proto: SIP 403, Reason: "Authentication failed"}
    ports: {eve:reg: {text: "rejected", tone: bad}}
  - caption: "When Alice shuts down her phone cleanly, it sends REGISTER with Expires: 0 (authenticated). The registrar removes her binding immediately and replies 200 OK. The location table is empty: a call to her AoR finds no Contact to ring until a phone registers again. Eve, without the password, could neither take the binding nor remove it."
    send:
      - path: [alice, reg]
        label: "REGISTER (Expires 0)"
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, To: "alice@atlanta", Contact: "192.0.2.10:5060", Expires: 0}
        new: [Expires]
      - path: [reg, alice]
        label: "200 OK"
        color: "#2b8a3e"
        at: 0.7
        pdu: {proto: SIP 200 OK, Expires: 0}
    ports: {alice:reg: {text: "unregistered", tone: muted}}
    tables: {"Registrar bindings": {del: ["sip:alice@atlanta"]}}
```

Multiple devices can register to the same AoR at the same time (for instance, Alice's desk phone
and mobile softphone), each with its own `Contact` URI and optional `q` priority value (`0.0` to
`1.0`). When someone calls `sip:alice@atlanta.example.com`, the proxy can ring both contacts in
parallel — a mechanism called **forking**, covered in the next lesson.

```quiz
question: "Why does a SIP registrar reply 401 Unauthorized to the very first REGISTER from a valid phone?"
choices:
  - text: "Because the phone's password expired"
    why: "The phone has not sent any credentials yet on the first REGISTER."
  - text: "To hand the phone a fresh random nonce so the phone can prove it knows the password via a Digest hash without sending the password in cleartext"
    correct: true
    why: "HTTP Digest authentication is challenge-response: the server must issue a nonce in 401 WWW-Authenticate before the client can compute and send Authorization."
  - text: "Because REGISTER is only allowed over TLS"
    why: "Digest authentication works over UDP, TCP and TLS alike (though TLS is strongly recommended to protect the exchange from eavesdropping and offline cracking)."
```

```quiz
question: "What is the key difference between a SIP Proxy and a Back-to-Back User Agent (B2BUA)?"
choices:
  - text: "A proxy forwards the same call dialog between endpoints, while a B2BUA terminates the incoming dialog as a UAS and originates a brand-new dialog as a UAC"
    correct: true
    why: "Because a B2BUA creates two independent dialogs (with separate Call-IDs), it can hide topology, rewrite SDP codecs, anchor media and enforce call timers — things a pure RFC 3261 proxy cannot do."
  - text: "A proxy always carries RTP media, while a B2BUA only touches signalling"
    why: "It is the opposite: pure SIP proxies never touch RTP media, whereas B2BUAs (PBXs and SBCs) frequently anchor and process media."
  - text: "A proxy can only handle REGISTER, while a B2BUA handles INVITE"
    why: "Proxies route INVITE and all other SIP requests; registrars handle REGISTER."
```

*In the labs:* `voip-sip-registration-and-first-call` registers two `pjsua` phones with an Asterisk
PBX and reads its `401` digest challenge in a capture; `voip-sip-proxy-kamailio` registers them with a
Kamailio proxy instead and inspects its location table with `kamcmd ul.dump` (`kamcmd` is Kamailio's
command-line control tool, and `ul.dump` prints every active Address of Record to Contact binding in
its user-location table); `voip-sip-trunk-between-pbxs` makes a trunk between two PBXs ask for a
password.

## Check your understanding

1. Which three SIP header values uniquely identify a dialog, and which two identify a transaction?

   <details class="deeper"><summary>Answer</summary>

   A **dialog** is identified by `Call-ID`, `From` tag and `To` tag. A **transaction** is identified
   by the top `Via` header's `branch` parameter (starting with `z9hG4bK`) and the method in `CSeq`.

   </details>

2. What is the difference between a `401 Unauthorized` and a `407 Proxy Authentication Required` response?

   <details class="deeper"><summary>Answer</summary>

   `401 Unauthorized` (with `WWW-Authenticate` / `Authorization`) is issued by a UAS or registrar
   authenticating a request destined for itself. `407 Proxy Authentication Required` (with
   `Proxy-Authenticate` / `Proxy-Authorization`) is issued by a proxy before forwarding a request
   onward.

   </details>

3. How does a phone cleanly unregister when shutting down instead of waiting an hour for its
   binding to expire?

   <details class="deeper"><summary>Answer</summary>

   It sends an authenticated `REGISTER` for its `Contact` URI with `Expires: 0` (or `Contact: *`
   with `Expires: 0` to remove all bindings for that AoR).

   </details>

4. Why does RFC 3263 check DNS NAPTR and SRV records before A/AAAA?

   <details class="deeper"><summary>Answer</summary>

   NAPTR lets the destination domain advertise which transports (TLS, TCP, UDP) it prefers, and SRV
   supplies non-default ports, priority and load-balancing weights across multiple SIP servers.

   </details>

## Where you'll see this

- `voip-reading-sip-call-flow`: uses these roles, transactions and dialogs to walk a full `INVITE`
  call ladder, `Via`/`Record-Route` routing, `CANCEL`, re-`INVITE` hold and forking.
- `voip-reading-sip-security`: examines Digest authentication weaknesses (offline cracking of MD5),
  SIP over TLS (`sips:`), and registration hijacking.
- `voip-reading-troubleshooting-voip`: diagnosing failed registrations (`401`/`403`/`408`) and
  reading `Call-ID` and `CSeq` in `sngrep` and Wireshark.

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261): SIP: Session Initiation Protocol (§7 messages and response classes, §10 registrations, §12 dialogs, §16 proxies, §17 transactions and timers, §19.1 SIP/SIPS URIs, §22.4 Digest authentication, §24.1 REGISTER example)
- [RFC 3263](https://www.rfc-editor.org/rfc/rfc3263): Session Initiation Protocol (SIP): Locating SIP Servers (NAPTR, SRV, A/AAAA resolution)
- [RFC 7616](https://www.rfc-editor.org/rfc/rfc7616) and [RFC 8760](https://www.rfc-editor.org/rfc/rfc8760): HTTP Digest Access Authentication and SHA-256 / SHA-512/256 for SIP
- [Kamailio documentation](https://www.kamailio.org/w/documentation/): SIP proxy and registrar architecture (`registrar` / `usrloc` modules)
