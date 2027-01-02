# SIP fundamentals: roles, URIs, transactions, dialogs and registration

## Introduction

**What it is and the problem it solves.** Real-time Transport Protocol (RTP) carries the audio of a phone call, but it has no way to find
the person you want to call, ring their phone, agree on a codec, or hang up. That is the job of
**signaling**.

In modern Internet Protocol (IP) telephony, signaling uses the **Session Initiation Protocol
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

**Where it came from.** By the mid-1990s many styles of multimedia conferencing were appearing on the
Internet, and, as one early draft put it, many of them shared the need to invite users to take part.
On 22 February 1996 two Internet-Drafts proposed answers: the Session Invitation Protocol, and
Henning Schulzrinne's Simple Conference Invitation Protocol, which named people by their email
address and was based on HTTP, re-using many of its concepts and data types.

In December 1996 Mark Handley, Henning Schulzrinne and Eve Schooler merged the two drafts into one,
now called the **Session Initiation Protocol**. It was not tied to any one kind of conference, and
it aimed to **support user mobility by relaying and redirecting invitations to a user's current
location**. The IETF published it as RFC 2543 in 1999, whose abstract adds that users can register
their current location, and revised it as RFC 3261 in 2002.

RFC 3261, dated June 2002, lists eight authors: Jonathan Rosenberg and Robert Sparks of dynamicsoft,
Henning Schulzrinne of Columbia University, Gonzalo Camarillo of Ericsson, Alan Johnston of
WorldCom, Jon Peterson of NeuStar, Mark Handley of the International Computer Science Institute and
Eve Schooler of AT&T Labs-Research.

Its own account of the revision is modest: it is "mostly backwards compatible" with RFC 2543, and
its changes fix many errors found in the older text and cover scenarios it left out ([RFC 3261
§28](https://www.rfc-editor.org/rfc/rfc3261.html#section-28)). Several of those fixes shape what you
see in every trace today, and the fold in "Transactions versus dialogs" lists them.

**Where this lesson fits.** This is the second reading of the IP telephony module. The first,
`voip-reading-voice-over-ip-basics`, told how speech becomes packets and why a lost voice packet
stays lost; this one adds the signaling that sets a call up. The next readings build on it:
`voip-reading-sip-call-flow` follows a whole call message by message, and `voip-reading-sdp-and-rtp`
shows how the two phones agree on a codec.

## Before you start

This reading assumes you know what an IP address, a port, UDP, TCP and a DNS lookup are, and that a
phone call's audio travels in RTP packets. The Voice over IP basics reading covers the audio side.

The first two Parts name a few things that later Parts explain in full. This is enough to follow
them:

| Word | For now, read it as | Explained in |
|---|---|---|
| Request and response | one side asks (INVITE means "start a call", REGISTER means "here is where I am"), the other answers with a three-digit code (302 means "try over there") | Requests, responses and message anatomy |
| Header | a line of the form "Name: value" inside a SIP message | Requests, responses and message anatomy |
| Call-ID | the header that holds a label for one call | Transactions versus dialogs |
| Via | the header in which each hop writes its own address, so answers can find the way back | Requests, responses and message anatomy |
| Record-Route | the header a proxy adds when it wants to stay on the path for the rest of the call | the SIP call flow reading |
| Contact | the header that gives the address where a device can be reached right now | REGISTER and digest authentication |
| Dialog | the lasting relationship between two phones during a call | Transactions versus dialogs |

## SIP roles: who does what

SIP began in 1996 as a way to invite people to a conference wherever they happened to be, and that
goal still shapes its server roles: a server can relay an invitation to the person's current
location, or tell the caller where to send it. Relaying is a proxy's job, and redirecting is a
redirect server's. Both look up where a user is now in the location a registrar keeps. (The history
is in the Introduction.)

```show
title: "1996: inviting a user who has moved"
text: Step through an invitation sent to a person's name, then relayed or redirected to wherever they are.
simplifies: One server plays both roles in turn and the user's two machines stand for any devices; SIP's real message names and headers come later in this lesson.
stage:
  nodes:
    caller: {at: [40, 120], kind: host, label: caller}
    srv: {at: [330, 120], kind: server, label: SIP server}
    desk: {at: [620, 40], kind: host, label: "user at the office"}
    home: {at: [620, 220], kind: host, label: "user at home"}
  links: [caller-srv, srv-desk, srv-home, caller-home]
start:
  ports: {srv:home: {text: user is here now, tone: info}}
simulate:
  - caption: "The caller invites the user by name, like an email address, not by the address of a machine. The invitation goes to the server for the user's domain."
    send:
      - {from: caller, to: srv, label: "invite: user@domain", color: "#1c7ed6"}
  - caption: "The user has left the office machine. Sending the invitation there would reach nobody."
    send:
      - {from: srv, to: desk, label: invite, color: "#c92a2a", drop: nobody here}
  - caption: "Relaying: the server knows the user's current location and forwards the invitation there. This is today's proxy."
    send:
      - {from: srv, to: home, label: invite (relayed), color: "#2b8a3e"}
  - caption: "Redirecting: instead, the server can tell the caller where to try, and the caller invites the user directly. This is today's redirect server. Both ideas came from the 1996 drafts and run through RFC 3261."
    send:
      - {from: srv, to: caller, label: "try: home address", color: "#e67700"}
      - {from: caller, to: home, label: invite, color: "#2b8a3e", at: 0.6}
```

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

```quiz
question: "What is the key difference between a SIP Proxy and a Back-to-Back User Agent (B2BUA)?"
choices:
  - text: "A proxy forwards the same call dialog between endpoints, while a B2BUA terminates the incoming dialog as a UAS and originates a brand-new dialog as a UAC"
    correct: true
    why: "Because a B2BUA creates two independent dialogs (with separate Call-IDs), it can hide topology, rewrite SDP codecs, anchor media and enforce call timers — things a pure RFC 3261 proxy cannot do."
  - text: "A proxy always carries RTP media, while a B2BUA only touches signaling"
    why: "It is the opposite: pure SIP proxies never touch RTP media, whereas B2BUAs (PBXs and SBCs) frequently anchor and process media."
  - text: "A proxy can only handle REGISTER, while a B2BUA handles INVITE"
    why: "Proxies route INVITE and all other SIP requests; registrars handle REGISTER."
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
text: "Alice calls sip:bob@biloxi.example.com through her proxy. Watch the proxy ask DNS which transport, then which server and port, before it forwards the INVITE."
simplifies: "One dnsmasq server holds biloxi.example.com's records; there is no delegation chain or DNSSEC. Kamailio in this image has no TLS module, so the records offer UDP and TCP only. 100 Trying and the ACK are left out. Times are seconds from the INVITE in a capture on the proxy."
scene:
  type: ladder
  parties: [{alice: "alice · 192.0.2.11"}, {proxy: "proxy · Kamailio"}, {dns: "DNS · dnsmasq"}, {sip1: "sip1 · 192.0.2.30"}]
  from: "throwaway run: Kamailio 5.8.8 (dns_try_naptr), dnsmasq, pjsua 2.14.1 on pyite/voip"
tables:
  "resolving biloxi.example.com":
    columns: [step, query, answer]
    rows: []
simulate:
  - caption: "Alice's phone sends INVITE sip:bob@biloxi.example.com to her proxy. The proxy has to find out where biloxi.example.com takes SIP."
    send:
      - {from: alice, to: proxy, label: "call bob@biloxi.example.com", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, Request-URI: "sip:bob@biloxi.example.com"}}
  - caption: "Step 1, NAPTR: which transports does the domain offer, and in what order? Two answers: order 10 is SIP+D2U (SIP over UDP) at _sip._udp.biloxi.example.com, order 20 is SIP+D2T (TCP). Lower order wins, so UDP."
    send:
      - {from: proxy, to: dns, label: "NAPTR biloxi.example.com?", time: "0.0039 s", color: "#1c7ed6"}
      - {from: dns, to: proxy, label: "UDP first, then TCP", time: "0.0044 s", color: "#2b8a3e", at: 0.6, pdu: {proto: DNS NAPTR answer, order 10: "SIP+D2U → _sip._udp.biloxi…", order 20: "SIP+D2T → _sip._tcp.biloxi…", TTL: 60 s}}
    tables: {"resolving biloxi.example.com": {set: [["1", NAPTR, "SIP+D2U, _sip._udp (order 10)"]]}}
  - caption: "Step 2, SRV for _sip._udp.biloxi.example.com: priority 10, weight 10, port 5060, target sip1.biloxi.example.com. The server put the target's address in the same answer (an additional record, 192.0.2.30), so no separate A query is needed."
    send:
      - {from: proxy, to: dns, label: "SRV _sip._udp.biloxi…?", time: "0.0047 s", color: "#1c7ed6"}
      - {from: dns, to: proxy, label: "sip1, port 5060 (+ its A)", time: "0.0048 s", color: "#2b8a3e", at: 0.6, pdu: {proto: DNS SRV answer, priority: 10, weight: 10, port: 5060, target: sip1.biloxi.example.com, additional A: 192.0.2.30}, new: [port, target, additional A]}
    tables: {"resolving biloxi.example.com": {set: [["2", SRV + A, "sip1.biloxi.example.com, 192.0.2.30:5060"]]}}
  - caption: "The proxy forwards the INVITE over UDP to 192.0.2.30:5060, and sip1 answers. Under 1 ms of DNS, three records, and one name became a transport, an address and a port."
    send:
      - {from: proxy, to: sip1, label: "call bob (INVITE, UDP)", time: "0.0060 s", color: "#1c7ed6"}
      - {from: sip1, to: proxy, label: "answered (200 OK)", time: "0.0093 s", color: "#2b8a3e", at: 0.5}
      - {from: proxy, to: alice, label: "answered (200 OK)", time: "0.0095 s", color: "#2b8a3e", at: 0.8}
  - caption: "What you end with: NAPTR picks the transport, SRV picks the server and port, and A gives the address. With no NAPTR or SRV records at all, the proxy would fall back to an A lookup and UDP 5060."
```

```quiz
question: "A phone looks up biloxi.example.com and DNS has no NAPTR and no SRV record for it, only an A record. Where does the phone send a call to sip:bob@biloxi.example.com?"
choices:
  - text: "To the A record's address, over UDP, port 5060"
    correct: true
    why: "With no NAPTR or SRV records, the client falls back to A/AAAA and to the defaults for a sip: URI: UDP and port 5060."
  - text: "Nowhere: without an SRV record a SIP domain can't be reached"
    why: "NAPTR and SRV let a domain choose its transport, server and port. Without them the lookup falls back to the address record and the default port."
  - text: "To the A record's address, over TLS, port 5061"
    why: "TLS over TCP on port 5061 is the default for a sips: URI. This one starts with sip:."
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

**Six headers every request must carry.** RFC 3261 §8.1.1 names six header fields that every SIP
request MUST contain, whatever its method: `To`, `From`, `CSeq`, `Call-ID`, `Max-Forwards` and `Via`.
The RFC calls them the fundamental building blocks of a SIP message. Between them they say who the
request is for and who sent it (`To`, `From`), which call it belongs to (`Call-ID`), where it sits in
the order of requests (`CSeq`), how many more hops it may take (`Max-Forwards`), and the path its
answers must follow back (`Via`).

`Max-Forwards` is a hop counter, like the Time to Live field in an IP header. A phone starts it at a
value that SHOULD be 70 (§8.1.1.6), and every proxy lowers it by one. A proxy that receives a request
whose counter has reached zero refuses it with `483 Too Many Hops`, so a routing loop between two
badly configured proxies dies out instead of circling forever.

**Short names for a crowded packet.** Because SIP is text, a long message can outgrow one UDP
packet. RFC 3261 §7.3.3 gives the most common headers one-letter **compact forms** that mean exactly
the same thing: `v` for `Via`, `f` for `From`, `t` for `To`, `i` for `Call-ID`, `m` for `Contact`
(think "moved"), `l` for `Content-Length`, `c` for `Content-Type`, `k` for `Supported`. Every
implementation MUST accept both forms, so you may meet `i:` in one trace and `Call-ID:` in the next.

Compact forms only help so much. RFC 3261 §18.1.1 says that a request within 200 bytes of the path's
Maximum Transmission Unit (MTU), or larger than 1,300 bytes when the MTU is unknown, MUST go over a
congestion-controlled transport such as TCP. The 200-byte margin is there because the answer can be
larger than the question: proxies add `Record-Route` lines to responses. That rule is why a call with
a large SDP body can switch from UDP to TCP partway along its path, and why the top `Via` then says
`SIP/2.0/TCP`.

The RFC gives the rule two jobs: it keeps a SIP message from being fragmented over UDP, and it gives
large messages congestion control. The 1,300 figure assumes the common 1,500-byte Ethernet MTU. The
cost is that every phone must also speak TCP, which RFC 2543 never required: under it a user agent
needed only UDP ([RFC 3261 §18.1.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-18.1.1), §28.1).

```show
title: "One call in RFC 3261's own messages: requests, responses and their start-lines"
text: "RFC 3261's example call (§24.2), trimmed to the lines that show a message's anatomy. Watch the start-line change between requests and responses, and which responses end a transaction."
simplifies: "Only the start-line and a few headers of each message are shown; Alice's SDP, Content-Length and the other headers are left out. Both proxies' copies of each message are drawn as one hop each."
scene:
  type: ladder
  from: "RFC 3261 §24.2, the example messages F1 to F14 (trimmed)"
  parties: [{alice: "Alice (pc33)"}, {atl: "atlanta.com proxy"}, {bix: "biloxi.com proxy"}, {bob: "Bob (192.0.2.4)"}]
simulate:
  - caption: "F1, a request. Its start-line is a method, the Request-URI it is for, and the version: INVITE sip:bob@biloxi.com SIP/2.0. Headers follow, then a blank line and the SDP body."
    send:
      - from: alice
        to: atl
        label: "INVITE sip:bob@biloxi.com SIP/2.0"
        pdu: {proto: SIP request, start-line: "INVITE sip:bob@biloxi.com SIP/2.0", Via: "UDP pc33.atlanta.com;branch=…nashds8", Max-Forwards: "70", CSeq: "314159 INVITE", Content-Type: application/sdp}
  - caption: "F2, a response. Its start-line is the version, a three-digit code and a reason phrase: SIP/2.0 100 Trying. A 1xx is provisional: it says the proxy is working on it, and the INVITE transaction stays open."
    send:
      - from: atl
        to: alice
        label: "SIP/2.0 100 Trying"
        pdu: {proto: SIP response, status-line: "SIP/2.0 100 Trying", Via: "...;received=192.0.2.1", CSeq: "314159 INVITE"}
        new: [status-line]
  - caption: "F3 and F5: each proxy forwards the INVITE, adds its own Via on top and lowers Max-Forwards by one, 70 to 69 to 68. The biloxi proxy also rewrites the Request-URI to Bob's registered address, sip:bob@192.0.2.4."
    send:
      - {from: atl, to: bix, label: "INVITE (Max-Forwards 69)"}
      - from: bix
        to: bob
        label: "INVITE sip:bob@192.0.2.4"
        at: 0.5
        pdu: {proto: SIP request, start-line: "INVITE sip:bob@192.0.2.4 SIP/2.0", Via: "3 lines, newest first", Max-Forwards: "68"}
        new: [start-line, Max-Forwards]
  - caption: "F6 to F8: Bob's phone rings and answers 180 Ringing, another provisional response. Bob adds a tag to the To header; with From's tag and the Call-ID it now names the dialog."
    send:
      - {from: bob, to: bix, label: "180 Ringing"}
      - {from: bix, to: atl, label: "180 Ringing", at: 0.35}
      - from: atl
        to: alice
        label: "180 Ringing"
        at: 0.7
        pdu: {proto: SIP response, status-line: "SIP/2.0 180 Ringing", To: "Bob <sip:bob@biloxi.com>;tag=a6c85cf", Contact: "<sip:bob@192.0.2.4>"}
        new: [To]
  - caption: "F9 to F11: Bob picks up. 200 OK is a 2xx, a final response: it ends the INVITE transaction. Same CSeq, 314159 INVITE, so Alice knows which request it answers."
    send:
      - {from: bob, to: bix, label: "200 OK", color: "#2b8a3e"}
      - {from: bix, to: atl, label: "200 OK", color: "#2b8a3e", at: 0.35}
      - {from: atl, to: alice, label: "SIP/2.0 200 OK", color: "#2b8a3e", at: 0.7, pdu: {proto: SIP response, status-line: "SIP/2.0 200 OK", CSeq: "314159 INVITE"}}
  - caption: "F12: ACK is a request, not a response, with a start-line like any request. It goes straight to Bob's Contact, sip:bob@192.0.2.4, because neither proxy asked to stay in the path. Its CSeq number is the INVITE's: 314159 ACK."
    send:
      - from: alice
        to: bob
        label: "ACK sip:bob@192.0.2.4 SIP/2.0"
        pdu: {proto: SIP request, start-line: "ACK sip:bob@192.0.2.4 SIP/2.0", CSeq: "314159 ACK"}
        new: [CSeq]
  - caption: "F13 and F14: Bob hangs up. BYE is a new request in the same dialog with Bob's own CSeq, 231 BYE, and Alice's 200 OK ends it. What you end with: requests start with a method, responses with SIP/2.0 and a code; 1xx keeps a transaction open, 2xx to 6xx end it."
    send:
      - {from: bob, to: alice, label: "BYE sip:alice@pc33.atlanta.com", pdu: {proto: SIP request, start-line: "BYE sip:alice@pc33.atlanta.com SIP/2.0", CSeq: "231 BYE"}}
      - {from: alice, to: bob, label: "SIP/2.0 200 OK", color: "#2b8a3e", at: 0.5}
```

```quiz
question: "Two misconfigured proxies keep forwarding the same INVITE to each other. What ends the loop?"
choices:
  - text: "Max-Forwards: each proxy lowers it by one, and the proxy that receives it at zero answers 483 Too Many Hops"
    correct: true
    why: "Max-Forwards works like the Time to Live field in an IP header. A phone normally starts it at 70, so the request makes a limited number of trips."
  - text: "CSeq: it goes up at every hop until it runs out"
    why: "CSeq numbers the requests inside a dialog. A proxy that forwards a request doesn't change it."
  - text: "Via: the list of addresses grows until the packet is too large to send"
    why: "Via does grow by one line per proxy, but its job is to bring the answers back. The hop limit is a separate header, Max-Forwards."
```

```quiz
question: "A phone doesn't know the path's MTU, and adding a long SDP body makes its INVITE 1,450 bytes. How must it send the INVITE?"
choices:
  - text: "Over a congestion-controlled transport such as TCP"
    correct: true
    why: "RFC 3261 §18.1.1: a request larger than 1,300 bytes, when the MTU is unknown, must not go over UDP. This avoids fragments and gives large messages congestion control."
  - text: "Over UDP, because 1,450 bytes still fits a 1,500-byte Ethernet frame"
    why: "It might fit, but the rule leaves a 200-byte margin: responses can be larger than the request, because proxies add Record-Route lines to them."
  - text: "Over UDP, split into two SIP messages"
    why: "SIP has no way to split one message in two. The rule changes the transport, not the message."
```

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

RFC 3261 gives the reason for that split. Every 200 OK to an INVITE must reach the caller, and a
forked call can produce more than one. So the answering phone alone retransmits its 200 OK, the
caller alone acknowledges it, and because only the caller resends that ACK, it counts as its own
transaction ([RFC 3261 §17](https://www.rfc-editor.org/rfc/rfc3261.html#section-17)).

**Why INVITE gets three messages and everything else two.** A REGISTER or a BYE can be answered at
once, so a request and a final response are enough. An INVITE usually waits for a person to pick up,
which can take many seconds. RFC 3261 says those long delays argue for a three-way handshake, with
the ACK telling the answering side to stop resending its final response. The same section asks
servers to answer non-INVITE requests immediately, because those rely on the two-way exchange
([RFC 3261 §17.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-17.1), §17.1.1.1).

**Why the branch starts with a magic cookie.** In RFC 2543 the branch parameter was not required to
be unique, so a server had to compare six fields to tell a retransmission from a new request. RFC
3261 made the branch a unique transaction identifier and marked such branches with the 7 characters
z9hG4bK, which the RFC judged enough that an older phone would never pick them by chance. A server
that sees the cookie matches by branch. One that doesn't falls back to the old six-field rules, which
is how RFC 2543 phones kept working
([RFC 3261 §8.1.1.7](https://www.rfc-editor.org/rfc/rfc3261.html#section-8.1.1.7), §17.2.3).

<details class="deeper"><summary>Going deeper: what RFC 3261 changed from RFC 2543</summary>

RFC 3261 §28.1 lists the "major functional changes" from the 1999 text. A few explain details you
meet in every trace:

- **Tags became mandatory.** They were optional in RFC 2543. Now they are the building blocks that
  identify a dialog.
- **The branch became mandatory** for every element, as the unique transaction ID. The RFC says this
  avoids RFC 2543's "complex and bug-laden" transaction matching rules.
- **Max-Forwards replaced loop detection** as the required defense against loops. RFC 2543's loop
  detection had a bug that reported a spiral as an error. A spiral, in §6's definition, is a request
  that comes back to the same proxy but differs, typically in its Request-URI, so it is handled
  differently; call forwarding is the usual cause, and it is not an error.
- **Expires lost its absolute-time form.** Absolute dates caused trouble between elements whose
  clocks weren't synchronized, which the RFC calls a common occurrence. Only relative seconds remain.
- **BYE needs a dialog.** RFC 2543 allowed it at any time. To stop an unanswered call, a phone now
  sends CANCEL, then BYE if a 2xx still arrives.
- **Smaller cleanups:** lines must end in a carriage return followed by a line feed, not in just one of the two; one UDP packet carries one
  message; SDP handling moved to the separate offer/answer specification, RFC 3264.

The RFC calls the reworking of Route and Record-Route "arguably the largest change"; the SIP call
flow reading covers it ([RFC 3261 §28.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-28.1)).

</details>

```show
title: "One dialog, three transactions: watching Call-ID, tags and Via branch"
text: "Trace a real call: the Call-ID and the From and To tags stay fixed for the whole call, while each new transaction gets a fresh Via branch."
simplifies: "Two pjsua phones call each other directly, with no proxy. The 100 Trying, the SDP bodies and the RTP are left out, and the long IDs are cut short. Times are seconds from the INVITE in the capture."
scene:
  type: ladder
  parties: [alice, bob]
  from: "throwaway run: two pjsua 2.14.1 phones on pyite/voip, capture on alice"
tables:
  "transactions, one dialog":
    columns: [transaction, Via branch, CSeq, To tag]
    rows: []
simulate:
  - caption: "Transaction 1 starts. Alice's INVITE carries Call-ID 775d9649… and her From tag 4ccce964…, which stay the same for the whole call. It has no To tag yet, and its Via branch z9hG4bKPj1618d113… names this one request."
    send:
      - {from: alice, to: bob, label: "call bob (INVITE)", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, Via branch: "z9hG4bKPj1618d113…", Call-ID: "775d9649-60cc…", From tag: "4ccce964…", To tag: "(none yet)", CSeq: 17650 INVITE}, tag: [Via branch, CSeq]}
    tables: {"transactions, one dialog": {set: [["1: INVITE", "z9hG4bKPj1618d113…", "17650 INVITE", "(none yet)"]]}}
  - caption: "Bob answers 200 OK on the same branch, so it belongs to transaction 1, and adds his own To tag, 5b26972a…. Call-ID plus the two tags now name a confirmed dialog."
    send:
      - {from: bob, to: alice, label: "answered (200 OK)", time: "0.0023 s", color: "#2b8a3e", pdu: {proto: SIP 200 OK, Via branch: "z9hG4bKPj1618d113…", Call-ID: "775d9649-60cc…", From tag: "4ccce964…", To tag: "5b26972a…", CSeq: 17650 INVITE}, new: [To tag], tag: [Via branch, To tag]}
    tables: {"transactions, one dialog": {set: [["1: INVITE", "z9hG4bKPj1618d113…", "17650 INVITE", "5b26972a…"]]}}
  - caption: "Alice acknowledges the 200 OK. An ACK for a 2xx is its own transaction, so it gets a new branch, z9hG4bKPj761a276f…, while it keeps the CSeq number (17650 ACK) and the whole dialog ID."
    send:
      - {from: alice, to: bob, label: "got it (ACK)", time: "0.0026 s", color: "#1c7ed6", pdu: {proto: SIP ACK, Via branch: "z9hG4bKPj761a276f…", Call-ID: "775d9649-60cc…", To tag: "5b26972a…", CSeq: 17650 ACK}, new: [Via branch, CSeq], tag: [Via branch, CSeq]}
    tables: {"transactions, one dialog": {set: [["2: ACK", "z9hG4bKPj761a276f…", "17650 ACK", "5b26972a…"]]}}
  - caption: "Five seconds later Alice hangs up: BYE is transaction 3, with another new branch and CSeq up by one (17651 BYE). Bob's 200 OK uses that branch. Three transactions, three branches, and one Call-ID and pair of tags that never changed."
    send:
      - {from: alice, to: bob, label: "hang up (BYE)", time: "4.9986 s", color: "#c92a2a", pdu: {proto: SIP BYE, Via branch: "z9hG4bKPjd41063c0…", Call-ID: "775d9649-60cc…", To tag: "5b26972a…", CSeq: 17651 BYE}, new: [Via branch, CSeq]}
      - {from: bob, to: alice, label: "call ended (200 OK)", time: "4.9989 s", color: "#2b8a3e", at: 0.7, pdu: {proto: SIP 200 OK, Via branch: "z9hG4bKPjd41063c0…", CSeq: 17651 BYE}}
    tables: {"transactions, one dialog": {set: [["3: BYE", "z9hG4bKPjd41063c0…", "17651 BYE", "5b26972a…"]]}}
```

```show
title: "UDP transaction timeout: Timer A retransmissions and Timer B (32 s)"
text: "Alice calls over UDP, and nothing ever answers. Watch her phone resend the INVITE with doubling gaps (Timer A) until it gives up at 32 s (Timer B)."
simplifies: "Bob's phone drops every SIP packet (an nftables rule), so no answer, not even 100 Trying, comes back. Times are seconds from the first INVITE in a capture on alice; the 408 is from her phone's log."
scene:
  type: lanes
  lanes: [{wire: on the wire}, {phone: alice's phone}]
  slots: [{t0: 0 s}, {t05: 0.5 s}, {t15: 1.5 s}, {t35: 3.5 s}, {t75: 7.5 s}, {t155: 15.5 s}, {t315: 31.5 s}, {t32: 32.0 s}]
  from: "throwaway run: pjsua 2.14.1 on pyite/voip, INVITE into an nftables drop, capture on alice"
simulate:
  - caption: "At 0 s alice's phone sends the INVITE over UDP. UDP doesn't resend anything, so the phone's transaction layer starts two timers: Timer A (resend after T1, 500 ms) and Timer B (give up after 64 × T1, 32 s)."
    pins: {now: t0}
    mark: {wire.t0: {text: INVITE 1, tone: info}, phone.t0: {text: calling, tone: muted}}
  - caption: "No answer, so the same INVITE goes again after 0.5 s, then 1 s later, then 2 s later. Each gap is twice the one before. Every copy is identical, same branch and all: these are retransmissions, not new requests."
    pins: {now: t35}
    mark: {wire.t05: {text: INVITE 2, tone: warn}, wire.t15: {text: INVITE 3, tone: warn}, wire.t35: {text: INVITE 4, tone: warn}}
  - caption: "The gaps go on doubling: 4 s, then 8 s. INVITE has no cap on the gap; other requests stop doubling at T2, 4 s."
    pins: {now: t155}
    mark: {wire.t75: {text: INVITE 5, tone: warn}, wire.t155: {text: INVITE 6, tone: warn}}
  - caption: "After a 16 s gap the seventh and last copy goes out at 31.5 s."
    pins: {now: t315}
    mark: {wire.t315: {text: INVITE 7, tone: warn}}
  - caption: "At 32.0 s Timer B fires. The phone gives up and ends the call itself with 408 Request Timeout: nobody sent that 408, it is the phone's own verdict. Seven copies, no answer, and half a minute before the caller knows."
    pins: {now: t32}
    mark: {phone.t32: {text: 408 Request Timeout, tone: bad}}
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

## Inside the transaction layer: four state machines

**The problem.** The timer card above shows what a phone does when nobody answers. But a real
transaction can go many ways: a `100 Trying` arrives, then a `486 Busy Here`; the `486` is lost and
comes again; the phone's `ACK` is lost. Each side needs exact rules for when to resend, when to stop,
and when to forget, or the two ends drift out of step.

**The fix.** RFC 3261 §17 gives the transaction layer four small **state machines**: a client and a
server machine for `INVITE`, and a client and a server machine for every other method. Think of each
one as a form with a few boxes. The phone is always in exactly one box, and only a message or a timer
moves it to the next. The layer above, which RFC 3261 calls the Transaction User (TU), is the phone's
call logic: the state machine hands it each new response and hides every repeat.

All the timers grow from three constants in RFC 3261's Table 4. **T1** is an estimate of the round
trip between the two ends, 500 ms by default. **T2**, 4 s, is the longest gap between resends for
non-`INVITE` requests and for responses to `INVITE`. **T4**, 5 s, is the longest a message is
expected to stay in the network. Over TCP or TLS, which resend for themselves, the retransmit timers
are not started and the "wait for stragglers" timers are zero.

T1 is a guess, so the RFC lets you move it, within limits. A larger T1 is recommended when you know
the round trip is longer, as on a high-latency access link; a smaller one is allowed but not
recommended, and only inside closed private networks with no general Internet connection. Whatever
T1 is, the doubling backoff on resends is mandatory ([RFC 3261 §17.1.1.2](https://www.rfc-editor.org/rfc/rfc3261.html#section-17.1.1.2)).

**The `INVITE` client transaction** (§17.1.1.2, Figure 5) has four states:

1. **Calling.** The phone sends the `INVITE` and starts Timer A at T1 (over UDP only) and Timer B at
   64 × T1, 32 s. Each time Timer A fires it resends and doubles A. RFC 3261 notes that 64 × T1 is
   the time it takes to send seven requests. If Timer B fires while the machine is still in this state, the phone tells the call logic the call timed out.
2. **Proceeding.** Any `1xx` moves the machine here and stops the resending: someone downstream has
   the request. More `1xx` responses are passed up as they come.
3. **Completed.** A final `3xx`–`6xx` moves it here. The transaction itself builds and sends the
   `ACK`, to the same address, port and transport as the `INVITE`, and starts Timer D: at least 32 s
   over UDP, zero over TCP. If the same error arrives again, the transaction resends the `ACK` but
   does not bother the call logic with it.
4. **Terminated.** Timer D fires and the transaction is destroyed.

A `2xx` is different. In RFC 3261 it moved the client machine straight to Terminated and left the
`ACK` to the call logic, because that `ACK` starts a new transaction. RFC 6026 (2010) found that this
let a late retransmission of the `INVITE` look like a brand-new request. It added an **Accepted**
state: the client waits there for 64 × T1 (Timer M), the server for 64 × T1 (Timer L), so straggling
copies of the `2xx` or the `INVITE` are still recognized.

```show
title: "INVITE client transaction: Calling, Proceeding, Completed, Terminated"
text: "Alice's phone calls Bob over UDP and Bob is busy. Step through each state of her INVITE client transaction and the timer that moves it on."
simplifies: "Default timers from RFC 3261 Table 4 (T1 = 500 ms). The proxy in the middle is folded into one hop, and times are the rule's values, not a capture."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice (client)"}
    bob: {at: [520, 120], kind: phone, label: "bob (server)"}
  links: [alice-bob]
tables:
  "alice's INVITE client transaction":
    columns: [state, timers running, what it does]
    rows: []
simulate:
  - caption: "Calling. Alice's phone sends the INVITE and starts Timer A (resend after T1, 500 ms) and Timer B (give up after 64 × T1, 32 s)."
    send:
      - {path: [alice, bob], label: INVITE, color: "#1c7ed6", pdu: {proto: SIP INVITE, Via branch: "z9hG4bK…", CSeq: 1 INVITE}}
    tables: {"alice's INVITE client transaction": {set: [[Calling, "A = 0.5 s, B = 32 s", sends INVITE]]}}
  - caption: "The INVITE is lost. Timer A fires at 0.5 s, so the transaction sends the very same INVITE again and resets A to twice its value, 1 s."
    send:
      - {path: [alice, bob], label: INVITE, color: "#c92a2a", drop: lost}
      - {path: [alice, bob], label: INVITE (again), color: "#1c7ed6", at: 0.6}
    tables: {"alice's INVITE client transaction": {set: [[Calling, "A = 1 s, B running", resends INVITE]]}}
  - caption: "Proceeding. 100 Trying arrives: someone has the request. The machine leaves Calling, so no more resends, and Timer B no longer matters: it only ends a transaction that is still in Calling."
    send:
      - {path: [bob, alice], label: 100 Trying, color: "#e67700"}
    tables: {"alice's INVITE client transaction": {set: [[Proceeding, none that count, "waits; passes 1xx up"]]}}
    ports: {alice:bob: {text: no more resends, tone: ok}}
  - caption: "Completed. 486 Busy Here, a final error, arrives. The transaction itself sends the ACK and starts Timer D, at least 32 s over UDP, to soak up any repeats of the 486."
    send:
      - {path: [bob, alice], label: 486 Busy Here, color: "#c92a2a", pdu: {proto: SIP 486 Busy Here, CSeq: 1 INVITE}}
      - {path: [alice, bob], label: ACK, color: "#1c7ed6", at: 0.6, pdu: {proto: SIP ACK, Via branch: "same as the INVITE", CSeq: 1 ACK}, new: [Via branch]}
    tables: {"alice's INVITE client transaction": {set: [[Completed, "D = 32 s", "ACK sent; 486 to call logic"]]}}
  - caption: "Bob's side never saw that ACK, so the 486 comes again. Alice's transaction resends the ACK but does not tell the call logic twice: a repeat is not news."
    send:
      - {path: [bob, alice], label: 486 (repeat), color: "#e8590c"}
      - {path: [alice, bob], label: ACK (again), color: "#1c7ed6", at: 0.6}
    tables: {"alice's INVITE client transaction": {set: [[Completed, "D running", "re-ACKs, hides repeat"]]}}
  - caption: "Terminated. Timer D fires and the transaction is destroyed. Four states, three timers, and the user only ever heard one busy signal."
    tables: {"alice's INVITE client transaction": {set: [[Terminated, none, destroyed]]}}
```

**The `INVITE` server transaction** (§17.2.1, Figure 7) is the mirror. It starts in **Proceeding**
and MUST send `100 Trying` unless it knows its call logic will answer within 200 ms. Provisional
responses are not resent on a timer; they are only repeated if the `INVITE` arrives again. When the
call logic sends a final error (`300`–`699`), the machine enters **Completed**, sets Timer H to
64 × T1 for every transport, and over UDP sets Timer G to T1. Each time G fires it resends the error
and doubles G, up to T2.

An `ACK` moves the machine to **Confirmed**, which stops the resending, and Timer I (T4, 5 s, over
UDP) waits for any copies of that `ACK` still in the network. If Timer H fires first, the `ACK` never
came, and the server tells its call logic that the transaction failed. Timer H equals Timer B on
purpose: the server keeps trying for exactly as long as the client would.

```show
title: "INVITE server transaction: a lost ACK and Timer G"
text: "Bob's phone is busy and answers 486. Alice's ACK is lost. Watch Bob's server transaction resend the 486 until an ACK arrives, then wait out the stragglers."
simplifies: "Default timers from RFC 3261 Table 4 (T1 = 500 ms, T2 = 4 s, T4 = 5 s) over UDP. Times are the rule's values, not a capture."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice (client)"}
    bob: {at: [520, 120], kind: phone, label: "bob (server)"}
  links: [alice-bob]
tables:
  "bob's INVITE server transaction":
    columns: [state, timers running, what it does]
    rows: []
simulate:
  - caption: "Proceeding. The INVITE arrives and the server transaction answers 100 Trying at once, so Alice's phone stops resending."
    send:
      - {path: [alice, bob], label: INVITE, color: "#1c7ed6"}
      - {path: [bob, alice], label: 100 Trying, color: "#e67700", at: 0.6}
    tables: {"bob's INVITE server transaction": {set: [[Proceeding, none, "sent 100 Trying"]]}}
  - caption: "Completed. Bob's phone is busy, so its call logic hands 486 to the transaction. It sends the 486 and starts Timer G (resend after T1, 500 ms) and Timer H (give up after 64 × T1, 32 s). Alice's ACK is lost on the way."
    send:
      - {path: [bob, alice], label: 486 Busy Here, color: "#c92a2a"}
      - {path: [alice, bob], label: ACK, color: "#c92a2a", at: 0.6, drop: lost}
    tables: {"bob's INVITE server transaction": {set: [[Completed, "G = 0.5 s, H = 32 s", sent 486]]}}
  - caption: "Timer G fires at 0.5 s: no ACK, so the 486 goes again and G doubles to 1 s (it never grows past T2, 4 s). Alice's client transaction answers the repeat with a new copy of its ACK."
    send:
      - {path: [bob, alice], label: 486 (resent), color: "#e8590c"}
      - {path: [alice, bob], label: ACK (again), color: "#1c7ed6", at: 0.6}
    tables: {"bob's INVITE server transaction": {set: [[Completed, "G = 1 s, H running", resent 486]]}}
  - caption: "Confirmed. The ACK arrives. Resending stops, and Timer I (T4, 5 s) starts to absorb any other copies of the ACK still in the network."
    tables: {"bob's INVITE server transaction": {set: [[Confirmed, "I = 5 s", absorbs extra ACKs]]}}
    ports: {bob:alice: {text: ACK received, tone: ok}}
  - caption: "Terminated. Timer I fires and the transaction is gone. Had no ACK ever arrived, Timer H would have fired at 32 s instead and told the call logic the transaction failed."
    tables: {"bob's INVITE server transaction": {set: [[Terminated, none, destroyed]]}}
```

**The non-`INVITE` machines** (§17.1.2 and §17.2.2) handle `REGISTER`, `BYE`, `OPTIONS` and the
rest. The client starts in **Trying** with Timer F at 64 × T1 and, over UDP, Timer E at T1. Timer E
doubles but caps at T2, so with the defaults the gaps run 500 ms, 1 s, 2 s, 4 s, 4 s, 4 s. A `1xx`
moves it to Proceeding, where it still resends, every T2. A final response moves it to Completed for
Timer K (T4 over UDP) and then to Terminated. A non-`INVITE` final response is never acknowledged:
only `INVITE` has an `ACK`.

**How a reply finds its transaction.** A phone may have several transactions open at once. RFC 3261
§17.1.3 matches a response to a client transaction by two things: the `branch` in the top `Via`, and
the method in `CSeq`. The method is needed because a `CANCEL` shares its `INVITE`'s branch but is a
different transaction.

On the server side (§17.2.3), a request with the `z9hG4bK` cookie matches by branch, the `sent-by`
address in the top `Via`, and the method, where an `ACK` matches the `INVITE` it acknowledges. The
`sent-by` check is there because two clients could, by accident or malice, pick the same branch.

```quiz
question: "Bob's phone sent 486 Busy Here over UDP, and Alice's ACK never arrives. With default timers, when does Bob's INVITE server transaction give up, and what does it do meanwhile?"
choices:
  - text: "It resends the 486 with gaps of 0.5 s, 1 s, 2 s, then 4 s, and gives up when Timer H fires at 32 s"
    correct: true
    why: "RFC 3261 §17.2.1: in Completed, Timer G starts at T1 and doubles up to T2 (4 s); Timer H is 64 × T1 (32 s) and, if it fires, the transaction fails."
  - text: "It never resends the 486; it waits Timer I (5 s) for the ACK and then gives up"
    why: "Timer I runs in Confirmed, after the ACK has arrived. Before that, Timer G resends the response over UDP."
  - text: "It resends the 486 forever, because a server cannot know whether the client is still there"
    why: "Timer H, set to 64 × T1 when the transaction enters Completed, ends the retransmissions and reports a transaction failure."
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
text: "Step through Alice's phone registering with an Asterisk registrar, and watch the registrar's table of who is where."
simplifies: "One UDP hop with no NAT. The long nonce, Digest response and branches are cut short. Times are seconds from the first REGISTER in a capture on the PBX."
scene:
  type: ladder
  parties: [{alice: "alice · 192.0.2.10"}, {pbx: "registrar (Asterisk)"}]
  from: "throwaway run: pjsua 2.14.1 and Asterisk 20.9.3 on pyite/voip, capture on the PBX"
tables:
  "registrar: who is where":
    columns: [address of record, Contact, expires]
    rows: []
simulate:
  - caption: "Alice's phone sends REGISTER: her public name (address of record) 1001 in To, the address where she can be reached in Contact, and Expires 300 s. No Authorization yet."
    send:
      - {from: alice, to: pbx, label: "I'm here (REGISTER)", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SIP REGISTER, To: "sip:1001@192.0.2.2", Contact: "sip:1001@192.0.2.10:5060;ob", CSeq: 29844 REGISTER, Expires: 300}, tag: [To, Contact]}
  - caption: "The registrar won't trust a REGISTER without proof. It answers 401 Unauthorized with a challenge: realm \"asterisk\" and a fresh random nonce. Nothing is written to its table."
    send:
      - {from: pbx, to: alice, label: "prove it (401 Unauthorized)", time: "0.0041 s", color: "#e8590c", pdu: {proto: SIP 401 Unauthorized, CSeq: 29844 REGISTER, realm: asterisk, nonce: "1797922600/9091…", algorithm: MD5, qop: auth}, new: [realm, nonce], tag: [realm, nonce]}
  - caption: "The phone hashes its username, password, the realm, the nonce, the method and the URI with MD5, and sends a new REGISTER (CSeq 29845, a new branch) with that hash in Authorization. The password itself never crosses the wire."
    send:
      - {from: alice, to: pbx, label: "here is my proof (REGISTER)", time: "0.0087 s", color: "#1c7ed6", pdu: {proto: SIP REGISTER, CSeq: 29845 REGISTER, Authorization: "Digest username=\"1001\" …", response: "fad1371d3f37…", Expires: 300}, new: [CSeq, Authorization, response], tag: [CSeq, response]}
  - caption: "The registrar runs the same hash with its stored password. They match, so it saves the binding and answers 200 OK, giving the Contact back with expires=299. Calls to 1001 now go to 192.0.2.10:5060, until the binding runs out or the phone registers again."
    send:
      - {from: pbx, to: alice, label: "registered (200 OK)", time: "0.0156 s", color: "#2b8a3e", pdu: {proto: SIP 200 OK, CSeq: 29845 REGISTER, Contact: "sip:1001@192.0.2.10:5060;ob", expires: 299}}
    tables: {"registrar: who is where": {set: [["1001", "sip:1001@192.0.2.10:5060;ob", "300 s"]]}}
```

What happens when registration goes wrong, or when Alice logs out?

```show
title: Registration failure (bad password) and clean deregistration
text: "See how a registrar handles a wrong password, and how a phone removes its own binding with Expires 0."
simplifies: "Continues from Alice's binding above. A second phone (eve, 192.0.2.66) tries to register as 1001 with a wrong password. Times are seconds from eve's first REGISTER in a capture on the PBX; branches and nonces are left out."
scene:
  type: ladder
  parties: [{alice: "alice · 192.0.2.10"}, {pbx: "registrar (Asterisk)"}, {eve: "eve · 192.0.2.66"}]
  from: "throwaway run: pjsua 2.14.1 and Asterisk 20.9.3 on pyite/voip, capture and log on the PBX"
tables:
  "registrar: who is where":
    columns: [address of record, Contact, expires]
    rows: [["1001", "sip:1001@192.0.2.10:5060;ob", "300 s"]]
simulate:
  - caption: "eve sends REGISTER for 1001 with her own address in Contact. Like any first REGISTER it gets a 401 challenge with a nonce."
    send:
      - {from: eve, to: pbx, label: "I'm 1001 (REGISTER)", time: "0.0000 s", color: "#c92a2a", pdu: {proto: SIP REGISTER, To: "sip:1001@192.0.2.2", Contact: "sip:1001@192.0.2.66:5060;ob", CSeq: 20380 REGISTER}}
      - {from: pbx, to: eve, label: "prove it (401)", time: "0.0012 s", color: "#e8590c", at: 0.7}
  - caption: "eve answers the challenge with a hash made from the wrong password. The registrar's hash doesn't match, so it answers with another 401, not 200 OK, and logs the failure: \"Request 'REGISTER' … failed for '192.0.2.66:5060' … Failed to authenticate\". eve's phone gives up; Alice's binding is untouched."
    send:
      - {from: eve, to: pbx, label: "here is my proof (REGISTER)", time: "0.0088 s", color: "#c92a2a", pdu: {proto: SIP REGISTER, CSeq: 20381 REGISTER, response: "0aa4370e74d1…"}}
      - {from: pbx, to: eve, label: "wrong (401 Unauthorized)", time: "0.0091 s", color: "#c92a2a", at: 0.7, pdu: {proto: SIP 401 Unauthorized, CSeq: 20381 REGISTER}}
    mark: {eve: {text: "401: not registered", tone: bad}}
    tables: {"registrar: who is where": {set: [["1001", "sip:1001@192.0.2.10:5060;ob", "300 s"]]}}
  - caption: "Alice logs out. Her phone sends REGISTER with Expires: 0, which means \"remove my binding\". Removing needs the same proof as adding, so it is challenged too, and she answers it."
    send:
      - {from: alice, to: pbx, label: "remove me (REGISTER, Expires 0)", time: "7.6625 s", color: "#1c7ed6", pdu: {proto: SIP REGISTER, CSeq: 29846 REGISTER, Contact: "sip:1001@192.0.2.10:5060;ob", Expires: 0}, new: [Expires]}
      - {from: pbx, to: alice, label: "prove it (401)", time: "7.6640 s", color: "#e8590c", at: 0.5}
      - {from: alice, to: pbx, label: "here is my proof (REGISTER)", time: "7.6644 s", color: "#1c7ed6", at: 1.0}
  - caption: "The registrar removes the binding and answers 200 OK with no Contact left. Its table is empty: a call to 1001 now finds no phone to ring until one registers again. eve, without the password, could neither take the binding nor remove it."
    send:
      - {from: pbx, to: alice, label: "removed (200 OK)", time: "7.6656 s", color: "#2b8a3e", pdu: {proto: SIP 200 OK, CSeq: 29847 REGISTER, Expires: 0, Contact: "(none left)"}}
    tables: {"registrar: who is where": {del: ["1001"]}}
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

*In the labs:* `voip-sip-registration-and-first-call` registers two `pjsua` phones with an Asterisk
PBX and reads its `401` digest challenge in a capture; `voip-sip-proxy-kamailio` registers them with a
Kamailio proxy instead and inspects its location table with `kamcmd ul.dump` (`kamcmd` is Kamailio's
command-line control tool, and `ul.dump` prints every active Address of Record to Contact binding in
its user-location table); `voip-sip-trunk-between-pbxs` makes a trunk between two PBXs ask for a
password.

## Summary

- SIP is the signaling of a phone call: it finds the person, rings the phone, agrees on the media
  and ends the call. RTP carries the audio.
- A proxy passes one call along, a redirect server only gives directions, and a B2BUA ends one call
  and starts another, so the call has two Call-IDs.
- A registrar keeps the binding between a user's public name (the Address of Record) and the
  device's current address (the Contact).
- To turn a domain into a server, a phone asks DNS for NAPTR (which transport), SRV (which server
  and port) and A or AAAA (which address).
- A SIP message is plain text: a start-line, headers, a blank line and an optional body. Requests
  start with a method, and responses with a three-digit code; 1xx is provisional and 2xx to 6xx are
  final.
- A transaction is one request and all its responses, identified by the top Via branch and the CSeq
  method. A dialog is the whole call, identified by the Call-ID and the two tags.
- Over UDP the transaction layer resends for itself. An INVITE that nobody answers is given up after
  64 × T1, 32 seconds with the default T1 of 500 ms.
- A registrar challenges the first REGISTER with a fresh nonce. The phone proves it knows the
  password with a hash, so the password never crosses the wire.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| User agent (UAC, UAS) | a SIP endpoint: a client when it sends a request, a server when it answers one | SIP roles: who does what |
| Proxy | a server that forwards requests and responses without ending the call itself | SIP roles: who does what |
| B2BUA | a server that ends the incoming call leg and starts a new outgoing one | SIP roles: who does what |
| Registrar | the server that accepts REGISTER and saves where each user can be reached | SIP roles: who does what |
| Address of Record (AoR) | a user's permanent public name, such as an email-like SIP address | SIP roles: who does what |
| Contact | the address of the device the user is on now | SIP roles: who does what |
| Max-Forwards | the hop counter that stops a request from looping forever | Requests, responses and message anatomy |
| Transaction | one request plus all the responses to it | Transactions versus dialogs |
| Dialog | the lasting relationship between two user agents that a call lives in | Transactions versus dialogs |
| Branch | the Via parameter that names one transaction; it starts with a fixed 7-character cookie | Transactions versus dialogs |
| T1 | the round-trip estimate, 500 ms by default, that the transaction timers grow from | Inside the transaction layer: four state machines |
| Nonce | the fresh random value a registrar sends so that the phone's hash can't be prepared in advance | REGISTER and digest authentication |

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

- J. Rosenberg, H. Schulzrinne, G. Camarillo, A. Johnston, J. Peterson, R. Sparks, M. Handley and E. Schooler, [RFC 3261 front page, Authors' Addresses and §28](https://www.rfc-editor.org/rfc/rfc3261.html#section-28), June 2002: the authors and their organizations; §28 mostly backwards compatible with RFC 2543; §28.1 mandatory tags and branch, Max-Forwards replacing buggy loop detection, relative Expires, BYE only in a dialog, UDP and TCP required, line endings, Route and Record-Route rework (Introduction; Transactions versus dialogs fold; Requests, responses and message anatomy)
- [RFC 3261 §17, §17.1, §17.1.1.1, §8.1.1.7, §17.2.3, §17.1.1.2, §18.1.1, §6](https://www.rfc-editor.org/rfc/rfc3261.html#section-17): T1 larger on high-latency links, smaller only in closed networks, backoff mandatory; why the 2xx ACK is its own transaction; long INVITE delays argue for a three-way handshake, ACK quenches retransmissions, non-INVITE answered at once; the z9hG4bK cookie and the RFC 2543 fallback matching; the 1,300-byte rule prevents fragmentation and gives congestion control, assuming a 1,500-byte Ethernet MTU; the definition of a spiral (Transactions versus dialogs; message anatomy)
- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html): SIP: Session Initiation Protocol (§7 messages and response classes, §10 registrations, §12 dialogs, §16 proxies, §17 transactions and timers, §19.1 SIP/SIPS URIs, §22.4 Digest authentication, §24.1 REGISTER example, §24.2 the session setup messages F1–F14 replayed in the anatomy card)
- R. Sparks and T. Zourzouvillys, ["Correct Transaction Handling for 2xx Responses to Session Initiation Protocol (SIP) INVITE Requests", RFC 6026](https://www.rfc-editor.org/rfc/rfc6026.html), September 2010: the Accepted state and Timers L and M (Inside the transaction layer)
- [RFC 3261 §17 and Table 4](https://www.rfc-editor.org/rfc/rfc3261.html#section-17): the four transaction state machines (Figures 5 to 8), T1 500 ms, T2 4 s, T4 5 s, Timers A to K, 100 Trying within 200 ms, response matching §17.1.3, request matching §17.2.3; §8.1.1 the six mandatory headers; §8.1.1.6 Max-Forwards 70 and 483; §7.3.3 and §20 compact forms; §18.1.1 the 1,300-byte rule (Requests, responses and message anatomy; Inside the transaction layer)
- [RFC 3263](https://www.rfc-editor.org/rfc/rfc3263.html): Session Initiation Protocol (SIP): Locating SIP Servers (NAPTR, SRV, A/AAAA resolution)
- [RFC 7616](https://www.rfc-editor.org/rfc/rfc7616.html) and [RFC 8760](https://www.rfc-editor.org/rfc/rfc8760.html): HTTP Digest Access Authentication and SHA-256 / SHA-512/256 for SIP
- [Kamailio documentation](https://www.kamailio.org/w/documentation/): SIP proxy and registrar architecture (`registrar` / `usrloc` modules)
- H. Schulzrinne, ["Simple Conference Invitation Protocol", draft-ietf-mmusic-scip-00](https://datatracker.ietf.org/doc/html/draft-ietf-mmusic-scip-00), IETF Internet-Draft, 22 February 1996: inviting users to conferences, based on HTTP, users named by email address (Introduction)
- M. Handley, H. Schulzrinne and E. Schooler, ["SIP: Session Initiation Protocol", draft-ietf-mmusic-sip-01](https://datatracker.ietf.org/doc/html/draft-ietf-mmusic-sip-01), IETF Internet-Draft, 2 December 1996: merger of the Session Invitation Protocol and SCIP, invitation to multimedia sessions, user mobility by relaying and redirecting invitations (Introduction)
- Columbia University, ["SIP History"](https://www.cs.columbia.edu/sip/history.html): both drafts dated 22 February 1996, RFC 2543 in March 1999, RFC 3261 in July 2002 (Introduction)
- M. Handley, H. Schulzrinne, E. Schooler and J. Rosenberg, ["SIP: Session Initiation Protocol", RFC 2543](https://datatracker.ietf.org/doc/html/rfc2543), March 1999: abstract, user mobility by proxying and redirecting, users can register their current location (Introduction)
