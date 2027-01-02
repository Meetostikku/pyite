# SIP call flow: `INVITE`, routing headers, `CANCEL`, hold and forking

## Introduction

**The problem.** Once phones are registered, placing a call takes a choreography of **Session Initiation Protocol
(SIP)** messages. Those messages find the callee, agree on the **Real-time Transport Protocol
(RTP)** audio path, keep proxies in or out of the loop, and hang up cleanly when either person is
done.

**The shape of a call.** In the classic SIP **trapezoid model**, signaling travels up from Alice's phone through the
proxies and down to Bob's phone, while RTP audio flows straight between the two phones at the base
of the trapezoid. Real calls also hit everyday edge cases: the caller hangs up while the phone is
ringing, someone presses Hold, or two devices ring at once. This lesson walks through the full call
ladder and each of those cases from Request for Comments (RFC) 3261:

- the full `INVITE` → `200 OK` → `ACK` → `BYE` call ladder;
- how `Via` routes responses while `Record-Route` and `Route` steer future requests;
- how `CANCEL` aborts a ringing call—and what happens when `CANCEL` crosses `200 OK` on the wire;
- how re-`INVITE` puts a call on hold and how a stateful proxy forks one call to multiple devices.

**Where it came from.** The `voip-reading-sip-fundamentals` lesson told SIP's own story: invitations to conferences in 1996,
RFC 2543 in 1999 and RFC 3261 in 2002. Two rules from that first standard, **strict routing** and
the old branch rules, still matter here. RFC 3261 replaced them in 2002 but still works with proxies
and phones built to the older text, which is why this lesson describes both.

**Where this lesson fits.** This is the third reading of the IP telephony module, after
`voip-reading-voice-over-ip-basics` and `voip-reading-sip-fundamentals`. It follows a whole call,
message by message. The next reading, `voip-reading-sdp-and-rtp`, opens the offer and answer that
this one only names. The `voip-call-flow-ringing-and-cancel`, `voip-call-flow-hold` and
`voip-call-flow-transfer` labs capture these same flows for real.

## Before you start

- The SIP fundamentals reading: user agents, proxies and registrars, the anatomy of a SIP message, a
  transaction and its Via branch, a dialog and its tags, and the timers T1 and B.
- The Voice over IP basics reading: RTP carries the audio in small packets.
- SDP, the text in which two phones agree on addresses and codecs, appears here only as "the offer"
  and "the answer". The next reading, SDP and RTP, opens it up.

## The complete SIP call ladder

**The problem.** Starting a phone call is slower than loading a web page. Bob's phone might ring
for twenty seconds before he picks up. If Alice's phone treated that wait as packet loss and
retransmitted `INVITE` forever—or if Bob sent audio before Alice knew he answered—calls would fail.

**The fix.** RFC 3261 uses a **three-way handshake** (`INVITE` → `200 OK` → `ACK`) between the
caller's **User Agent Client (UAC)** and the callee's **User Agent Server (UAS)**, with progress
updates (`100 Trying`, `180 Ringing`) along the way:

```mermaid
sequenceDiagram
  participant A as Alice (UAC)
  participant P as Proxy
  participant B as Bob (UAS)
  A->>P: INVITE (SDP offer)
  P->>A: 100 Trying (stops UDP retransmits)
  P->>B: INVITE (SDP offer)
  B->>P: 180 Ringing
  P->>A: 180 Ringing
  B->>P: 200 OK (SDP answer, To tag)
  P->>A: 200 OK (SDP answer, To tag)
  A->>B: ACK (dialog confirmed)
  Note over A,B: Bidirectional RTP audio (UDP)
  B->>A: BYE
  A->>B: 200 OK
```

Each message has one clear job:

1. **`INVITE`** carries Alice's **Session Description Protocol (SDP)** offer: her Internet Protocol
   (IP) address, RTP port, and supported codecs.
2. **`100 Trying`** is sent **hop by hop** by the proxy (never forwarded). Its only job is to stop
   Alice's User Datagram Protocol (UDP) retransmission timer (Timer A).
3. **`180 Ringing`** tells Alice's phone to play a local ringback tone. If the far end plays custom
   audio before answer—such as a carrier announcement—it sends **`183 Session Progress`** with an
   SDP answer instead. That is called *early media*.
4. **`200 OK`** carries Bob's SDP answer and his `To` tag, confirming the dialog.
5. **`ACK`** confirms Alice received `200 OK`. Without `ACK`, Bob keeps retransmitting `200 OK` for
   64 × T1 = 32 s (RFC 3261 §13.3.1.4), then gives up and ends the call with `BYE`.
6. **RTP media** flows straight between the IP addresses and ports negotiated in SDP, separate from
   the SIP proxy.
7. **`BYE`** and its **`200 OK`** end the dialog and stop RTP.

Here is an example `INVITE` adapted from RFC 3261 §24.2:

```text
Example — Initial INVITE from Alice through atlanta's proxy
INVITE sip:bob@biloxi.example.com SIP/2.0
Via: SIP/2.0/UDP 192.0.2.10:5060;branch=z9hG4bK776asdhds
Max-Forwards: 70
To: Bob <sip:bob@biloxi.example.com>
From: Alice <sip:alice@atlanta.example.com>;tag=1928301774
Call-ID: a84b4c76e66710@192.0.2.10
CSeq: 314159 INVITE
Contact: <sip:alice@192.0.2.10:5060>
Content-Type: application/sdp
Content-Length: 142
```

Notice what happens when the proxy does **not** add `Record-Route`. Once `200 OK` hands Alice Bob's
`Contact` Uniform Resource Identifier (URI), Alice sends `ACK` and `BYE` **directly to Bob**. The
proxy steps out and never sees the rest of the call.

```show
title: "Call through a proxy without Record-Route: proxy steps out"
text: "Watch how a proxy routes INVITE and responses via its location lookup, then drops out of the path once both phones learn each other's Contact URI."
simplifies: "One proxy between Alice and Bob; 100 Trying and SDP details are abbreviated."
stage:
  nodes:
    alice: {at: [40, 140], kind: phone, label: "alice .10"}
    proxy: {at: [260, 40], kind: server, label: "proxy (no RR)"}
    bob: {at: [480, 140], kind: phone, label: "bob .50"}
  links: [alice-proxy, proxy-bob, alice-bob]
tables:
  "Dialog state":
    columns: [node, state, remote target, route set]
    rows: []
simulate:
  - caption: "Alice sends INVITE to the proxy. The proxy adds its Via and forwards INVITE to Bob's registered Contact (.50)."
    send:
      - path: [alice, proxy]
        label: "INVITE"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Contact: "alice@.10", Call-ID: call-1}
      - path: [proxy, bob]
        label: "INVITE"
        color: "#1c7ed6"
        at: 0.6
        pdu: {proto: SIP INVITE, Via: "proxy, alice", Contact: "alice@.10"}
    tables: {"Dialog state": {set: [[alice, calling, "—", empty], [bob, ringing, "alice@.10", empty]]}}
  - caption: "Bob answers 200 OK with Contact: bob@.50 and To tag b9. The response follows the Via headers back through the proxy to Alice. Each phone now keeps the other's Contact as its remote target: the address later requests in this call are sent to."
    send:
      - path: [bob, proxy, alice]
        label: "200 OK"
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Contact: "bob@.50", To tag: b9}
        new: [Contact, To tag]
    tables: {"Dialog state": {set: [[alice, confirmed, "bob@.50", empty], [bob, confirmed, "alice@.10", empty]]}}
  - caption: "Because the proxy added no Record-Route, Alice's Route Set is empty. She sends ACK directly to Bob (.50), and RTP audio flows directly too."
    send:
      - path: [alice, bob]
        label: "ACK (direct)"
        color: "#2b8a3e"
        pdu: {proto: SIP ACK, Req-URI: "sip:bob@.50", Route: "(none)"}
      - path: [alice, bob]
        label: "RTP audio"
        color: "#e8590c"
        at: 0.7
      - path: [bob, alice]
        label: "RTP audio"
        color: "#c2255c"
        at: 0.7
    ports: {proxy:alice: {text: "out of path", tone: muted}}
  - caption: "When Bob hangs up, he sends BYE directly to Alice (.10). The proxy never even learns the call ended!"
    send:
      - path: [bob, alice]
        label: "BYE (direct)"
        color: "#c92a2a"
        pdu: {proto: SIP BYE, Req-URI: "sip:alice@.10", Route: "(none)"}
      - path: [alice, bob]
        label: "200 OK"
        color: "#c92a2a"
        at: 0.6
    tables: {"Dialog state": {set: [[alice, terminated, "—", empty], [bob, terminated, "—", empty]]}}
```

## Via, Record-Route and Route: two different routing jobs

**The problem.** Newcomers often mix up `Via` and `Record-Route`. Why does SIP need both?

**The fix.** They solve two separate routing problems (RFC 3261 §16.6–16.7):

- **`Via` routes responses for the *current* transaction.** Think of `Via` as breadcrumbs dropped
  on the way out. The UAC and every proxy push their own `Via` header onto the
  **top** of the request as it travels forward. When a response returns, each proxy pops its own
  top `Via` and forwards the response to the next `Via` down. Every request carries `Via`, and the
  stack disappears when the transaction ends.
- **`Record-Route` and `Route` steer *future* in-dialog requests.** A proxy may want to stay in the
  path for `ACK`, re-`INVITE`, and `BYE`, for billing, firewall traversal, or keeping Network Address
  Translation (NAT) pinholes open.
  - The proxy inserts **`Record-Route: <sip:proxy.example.com;lr>`** into the `INVITE`, and Bob copies
    every `Record-Route` header into `200 OK`.
  - Both User Agents (UAs) save that list as their **Route Set** (Bob in forward order, Alice in
    reverse order) and attach it as **`Route:`** headers on every future request in the dialog.
  - The `;lr` parameter enables **loose routing**: the Request-URI keeps the remote phone's `Contact`
    URI while the `Route` header names the next proxy hop.

```figure
type: stack
title: "How Via headers push on requests and pop on responses"
note: "RFC 3261 §8.1.1.7 and §16.6–16.7: each proxy prepends its own Via on the request and strips it on the response."
layers:
  - {name: Top Via, bytes: var, note: "Most recent hop (inspected first on response)", highlight: true}
  - {name: Middle Via, bytes: var, note: "First proxy hop"}
  - {name: Bottom Via, bytes: var, note: "Originating User Agent Client (Alice)"}
hops:
  - {at: "Alice → Proxy1 (INVITE)", values: {Bottom Via: "alice .10 (b=z9hG4bK-1)"}, drop: [Top Via, Middle Via]}
  - {at: "Proxy1 → Proxy2 (INVITE)", values: {Middle Via: "proxy1 (b=z9hG4bK-2)", Bottom Via: "alice .10"}, drop: [Top Via]}
  - {at: "Proxy2 → Bob (INVITE)", values: {Top Via: "proxy2 (b=z9hG4bK-3)", Middle Via: "proxy1", Bottom Via: "alice .10"}}
  - {at: "Bob → Proxy2 (200 OK)", values: {Top Via: "proxy2 (pops self)", Middle Via: "proxy1", Bottom Via: "alice .10"}}
  - {at: "Proxy2 → Proxy1 (200 OK)", values: {Middle Via: "proxy1 (pops self)", Bottom Via: "alice .10"}, drop: [Top Via]}
  - {at: "Proxy1 → Alice (200 OK)", values: {Bottom Via: "alice .10 (match!)"}, drop: [Top Via, Middle Via]}
```

**Why every branch starts with `z9hG4bK`.** Look at any SIP trace and every `Via` branch begins
with the same seven characters. They are a fix from the protocol's first rewrite. Under the first
SIP standard, RFC 2543 (1999), a server deciding whether an incoming `INVITE` was a retransmission
of one it already had had to compare six things: the Request-URI, the `To` tag, the `From` tag,
the `Call-ID`, the `CSeq` and the top `Via`.

RFC 3261 (2002) chose a simpler rule: **give each transaction one identifier that is unique
across space and time, and mark it so servers can trust it**. Every RFC 3261 element must start
its branch with the magic cookie `z9hG4bK`. A server that sees the cookie knows the branch was
built to the new rules, so it can match a request to its transaction by the branch alone (with
the sent-by address and the method). A branch without the cookie still gets the old six-field
check, so RFC 2543 phones keep working.

```show
title: "Matching a retransmitted INVITE: RFC 2543 versus RFC 3261"
text: Step through a proxy recognizing a retransmitted INVITE, first by six fields, then by the branch.
simplifies: One proxy and one retransmission; the sent-by and method checks that go with the branch are folded into one step.
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: alice}
    proxy: {at: [330, 120], kind: server, label: proxy}
    bob: {at: [620, 120], kind: phone, label: bob}
  links: [alice-proxy, proxy-bob]
tables:
  "proxy: is this INVITE new?":
    columns: [rule, compares, result]
    rows: []
simulate:
  - caption: "alice sends an INVITE and the proxy forwards it. alice's timer fires before an answer comes back, so she sends the same INVITE again."
    send:
      - {path: [alice, proxy, bob], label: INVITE, color: "#1c7ed6"}
      - {from: alice, to: proxy, label: INVITE (again), color: "#e8590c", at: 0.8}
  - caption: "An RFC 2543 proxy compares six fields with the INVITE it already has. All six match, so it is a retransmission, not a new call."
    tables: {"proxy: is this INVITE new?": {set: [[RFC 2543, "Request-URI, To tag, From tag, Call-ID, CSeq, top Via", retransmission]]}}
  - caption: "An RFC 3261 phone's top Via carries branch=z9hG4bK followed by a value unique to this transaction. The proxy sees the magic cookie."
    send:
      - {from: alice, to: proxy, label: "branch=z9hG4bK…", color: "#e8590c", pdu: {proto: SIP INVITE, Via branch: "z9hG4bK776asdhds"}}
  - caption: "So it matches on the branch alone and knows at once this is the same transaction. Requests without the cookie still get the six-field check, so old and new phones work side by side."
    tables: {"proxy: is this INVITE new?": {set: [[RFC 3261, "branch (with sent-by, method)", retransmission]]}}
    ports: {proxy:alice: {text: same transaction, tone: ok}}
```

Now watch the exact same call as before, this time with the proxy adding `Record-Route: <sip:proxy;lr>`:

```show
title: "Call through a proxy with Record-Route (;lr): proxy stays in path"
text: "Step through the proxy inserting Record-Route, both phones building a Route Set, and ACK and BYE traveling via Route headers."
simplifies: "One loose-routing proxy; RTP still flows directly between Alice and Bob unless a media relay is added."
stage:
  nodes:
    alice: {at: [40, 140], kind: phone, label: "alice .10"}
    proxy: {at: [260, 40], kind: server, label: "proxy (+RR ;lr)"}
    bob: {at: [480, 140], kind: phone, label: "bob .50"}
  links: [alice-proxy, proxy-bob, alice-bob]
tables:
  "Dialog state & Route Set":
    columns: [node, state, remote target, route set]
    rows: []
simulate:
  - caption: "Alice sends INVITE. The proxy adds Record-Route: <sip:proxy;lr> and forwards it to Bob."
    send:
      - path: [alice, proxy]
        label: "INVITE"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Contact: "alice@.10"}
      - path: [proxy, bob]
        label: "INVITE (+RR)"
        color: "#1c7ed6"
        at: 0.6
        pdu: {proto: SIP INVITE, Record-Route: "<sip:proxy;lr>", Contact: "alice@.10"}
        new: [Record-Route]
    tables: {"Dialog state & Route Set": {set: [[bob, early, "alice@.10", "<sip:proxy;lr>"]]}}
  - caption: "Bob answers 200 OK and echoes Record-Route: <sip:proxy;lr> back to Alice. Both phones now store <sip:proxy;lr> in their Route Set."
    send:
      - path: [bob, proxy, alice]
        label: "200 OK (+RR)"
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Record-Route: "<sip:proxy;lr>", Contact: "bob@.50"}
        new: [Contact]
    tables: {"Dialog state & Route Set": {set: [[alice, confirmed, "bob@.50", "<sip:proxy;lr>"], [bob, confirmed, "alice@.10", "<sip:proxy;lr>"]]}}
  - caption: "Alice sends ACK with Req-URI = sip:bob@.50 and Route: <sip:proxy;lr>. Because of loose routing (;lr), ACK goes to the proxy first, which strips its Route header and forwards ACK to Bob."
    send:
      - path: [alice, proxy]
        label: "ACK (Route: proxy)"
        color: "#2b8a3e"
        pdu: {proto: SIP ACK, Req-URI: "sip:bob@.50", Route: "<sip:proxy;lr>"}
      - path: [proxy, bob]
        label: "ACK"
        color: "#2b8a3e"
        at: 0.6
        pdu: {proto: SIP ACK, Req-URI: "sip:bob@.50", Route: "(stripped)"}
        new: [Route]
    ports: {proxy:alice: {text: "in dialog path", tone: ok}}
  - caption: "RTP flows directly between Alice and Bob: Record-Route steers SIP only. When Bob later sends BYE, he attaches Route: <sip:proxy;lr>, so the proxy sees the teardown and can stop billing. Compare the card above: this time the proxy saw every message of the call, from INVITE to BYE."
    send:
      - path: [alice, bob]
        label: "RTP audio"
        color: "#e8590c"
      - path: [bob, proxy, alice]
        at: 0.8
        label: "BYE (via proxy)"
        color: "#c92a2a"
        pdu: {proto: SIP BYE, Req-URI: "sip:alice@.10", Route: "<sip:proxy;lr>"}
      - path: [alice, proxy, bob]
        label: "200 OK"
        color: "#c92a2a"
        at: 1.7
    tables: {"Dialog state & Route Set": {set: [[alice, terminated, "—", cleared], [bob, terminated, "—", cleared]]}}
```

```quiz
question: "A Kamailio proxy forwards an INVITE to Bob without inserting a Record-Route header. Which messages of the call will still pass through the proxy?"
choices:
  - text: "All messages, because the proxy's Via header keeps it in the dialog"
    why: "Via only routes responses to the current transaction (INVITE); it does not create a Route Set for future requests."
  - text: "Only the responses to the INVITE (180 Ringing, 200 OK); ACK and BYE will go directly between Alice and Bob"
    correct: true
    why: "Via brings 180 and 200 OK back through the proxy, but without Record-Route both endpoints have an empty Route Set and send ACK and BYE straight to each other's Contact URI."
  - text: "None of the responses — 200 OK will go straight from Bob to Alice"
    why: "Every proxy adds its own Via header on INVITE, so responses to INVITE always return through the proxy."
```

## Loose routing through two proxies

**The problem.** The card above had one proxy. A real call between two companies crosses at least
two: Alice's outbound proxy and Bob's domain proxy, the classic trapezoid. If both want to stay in
the call, each phone must remember both proxies, in the right order, and every in-dialog request
must visit them one after the other while still saying who it is finally for.

**The fix: the route set.** Each proxy that wants to stay adds its own `Record-Route` value on top of
the `INVITE`, so the list builds up hop by hop. Bob's phone copies the whole list into its `200 OK`.
RFC 3261 §12.1.1 tells the callee to store the list **in the order it arrived** as its route set; the
caller, §12.1.2, stores the same list **in reverse order**. Both then read the route set from the
top, so each phone's first entry is the proxy nearest to itself.

When a phone sends an in-dialog request such as `BYE`, the Request-URI is the other phone's
`Contact` (the remote target), and the route set becomes `Route` headers. The phone sends the
request to the URI in the **topmost** `Route`, not to the Request-URI. RFC 3261 §16.12 sums up what
each proxy then does, in three steps:

1. Look at the Request-URI. Only if it names a resource the proxy owns does it run a location
   lookup and rewrite it; otherwise it leaves it alone.
2. Look at the topmost `Route`. If it names this proxy, remove it: this stop has been reached.
3. Forward to the next topmost `Route`, or, when none are left, to the Request-URI.

That is **loose routing**, flagged by the `;lr` parameter on each proxy's URI. The Request-URI
always names the real destination, and the `Route` headers are the list of stops on the way, like
a parcel addressed to Bob that carries a separate list of sorting depots.

```show
title: "Two record-routing proxies: building the route set and using it for BYE"
text: "RFC 3261's own trapezoid example: U1 calls through outbound proxy P1 and domain proxy P2 to U2. Watch the Record-Route list grow, each phone store it, and a BYE visit both proxies."
simplifies: "Only the Request-URI, Contact, Record-Route and Route lines of each message are shown; 100 Trying, 180 Ringing and the ACK are left out, and 200 OK is drawn as one message along the path."
scene:
  type: ladder
  from: "RFC 3261 §16.12.1.1, the Basic SIP Trapezoid example (trimmed)"
  parties: [{u1: "U1 · caller"}, {p1: "P1 · p1.example.com"}, {p2: "P2 · p2.domain.com"}, {u2: "U2 · callee"}]
tables:
  "route sets":
    columns: [phone, remote target, route set (top first)]
    rows: []
simulate:
  - caption: "U1 sends INVITE sip:callee@domain.com to its outbound proxy P1. P1 is not responsible for domain.com, so it looks it up in DNS, and it adds Record-Route: <sip:p1.example.com;lr> because it wants to stay."
    send:
      - {from: u1, to: p1, label: "INVITE sip:callee@domain.com", pdu: {proto: SIP INVITE, Request-URI: "sip:callee@domain.com", Contact: "sip:caller@u1.example.com"}}
      - {from: p1, to: p2, label: "INVITE (+ Record-Route p1)", at: 0.5, color: "#1c7ed6", pdu: {proto: SIP INVITE, Record-Route: "<sip:p1.example.com;lr>"}, new: [Record-Route]}
  - caption: "P2 is responsible for domain.com, so it runs its location service and rewrites the Request-URI to the callee's device, sip:callee@u2.domain.com. It adds its own Record-Route on top of P1's."
    send:
      - {from: p2, to: u2, label: "INVITE sip:callee@u2.domain.com", color: "#1c7ed6", pdu: {proto: SIP INVITE, Request-URI: "sip:callee@u2.domain.com", Record-Route 1: "<sip:p2.domain.com;lr>", Record-Route 2: "<sip:p1.example.com;lr>"}, new: [Request-URI, Record-Route 1]}
  - caption: "U2 answers 200 OK and copies both Record-Route values into it. It stores the route set in the order received, p2 then p1, and U1's Contact as its remote target."
    send:
      - {from: u2, to: p2, label: "200 OK (+ both Record-Routes)", color: "#2b8a3e", pdu: {proto: SIP 200 OK, Contact: "sip:callee@u2.domain.com", Record-Route 1: "<sip:p2.domain.com;lr>", Record-Route 2: "<sip:p1.example.com;lr>"}}
    tables: {"route sets": {set: [[U2, "sip:caller@u1.example.com", "p2.domain.com, p1.example.com"]]}}
  - caption: "The 200 OK travels back through P2 and P1 to U1, which stores the same list reversed, p1 then p2. Each phone's first stop is the proxy nearest to itself."
    send:
      - {from: p2, to: p1, label: 200 OK, color: "#2b8a3e"}
      - {from: p1, to: u1, label: 200 OK, color: "#2b8a3e", at: 0.5}
    tables: {"route sets": {set: [[U1, "sip:callee@u2.domain.com", "p1.example.com, p2.domain.com"]]}}
  - caption: "U1 hangs up. Its BYE is addressed to the callee's device in the Request-URI, and carries the route set as Route headers. U1 sends it to the topmost Route, P1."
    send:
      - {from: u1, to: p1, label: "BYE sip:callee@u2.domain.com", color: "#c92a2a", pdu: {proto: SIP BYE, Request-URI: "sip:callee@u2.domain.com", Route: "<sip:p1.example.com;lr>,<sip:p2…;lr>"}, tag: [Route]}
  - caption: "P1 does not own u2.domain.com, so it leaves the Request-URI alone. It sees itself in the first Route, removes it, and forwards to the next Route, P2."
    send:
      - {from: p1, to: p2, label: "BYE (Route: p2 only)", color: "#c92a2a", pdu: {proto: SIP BYE, Request-URI: "sip:callee@u2.domain.com", Route: "<sip:p2.domain.com;lr>"}, new: [Route]}
  - caption: "P2 removes its own Route too. None is left, so it forwards on the Request-URI to u2.domain.com. What you end with: the Request-URI never changed on the way, and each proxy took exactly its own name off the list."
    send:
      - {from: p2, to: u2, label: "BYE (no Route left)", color: "#c92a2a", pdu: {proto: SIP BYE, Request-URI: "sip:callee@u2.domain.com", Route: "(none)"}, new: [Route]}
```

**Where strict routing still shows up.** The first SIP standard, RFC 2543, used **strict routing**:
each hop put the next proxy's address into the Request-URI itself, and the real destination rode at
the bottom of the `Route` list. RFC 3261 keeps working with such old proxies, and §16.12.1.2 walks
through a call across four proxies where the third is a strict router. Its `Record-Route` value has
no `;lr`.

When the proxy before it sees a next hop without `;lr`, it rewrites the request into the old shape
before sending: the strict router's URI goes into the Request-URI, and the real destination is
pushed to the bottom of the `Route` list. After the strict router, the next loose-routing proxy
notices that the Request-URI is a value it once put into a `Record-Route` itself, and restores the
real destination from the bottom of the list. The rules exist so that one old box in the path does
not break every in-dialog request.

**A proxy may say different things to each side.** §16.12.1.3 shows a proxy that joins two private
networks, each with its own names. Toward Bob it puts `Record-Route: <sip:gateway.rightprivatespace.com;lr>`
into the `INVITE`, a name only Bob's side can reach. When the `200 OK` comes back, the proxy
rewrites its own `Record-Route` value to a name in Alice's network before passing the response on.
Each phone ends up with a route set that it can actually resolve, and both still reach the same
proxy.

```quiz
question: "Bob's phone has the route set (<sip:p2.domain.com;lr>, <sip:p1.example.com;lr>) and Alice's Contact sip:alice@192.0.2.10. Where does Bob send his BYE, and what is in its Request-URI?"
choices:
  - text: "To p2.domain.com, the topmost Route; the Request-URI is sip:alice@192.0.2.10"
    correct: true
    why: "With loose routing (RFC 3261 §12.2.1.1, §16.12) the Request-URI is the remote target and the request goes to the URI in the topmost Route header; each proxy removes its own entry."
  - text: "To p2.domain.com, with sip:p2.domain.com in the Request-URI"
    why: "That is RFC 2543 strict routing, used only when the next hop's URI has no ;lr parameter."
  - text: "Straight to 192.0.2.10, because the Request-URI names Alice"
    why: "A non-empty route set means the request goes to the first Route entry, not to the Request-URI."
```

## `CANCEL` — and what happens when `CANCEL` races 200 OK

A phone that is still ringing is stopped with `CANCEL`. The hard case is a `CANCEL` that passes the answer
on the way.

**The problem.** Alice dials Bob, hears three rings (`180 Ringing`), and hangs up before he answers.
Nothing is answered yet (Bob has not sent `200 OK`), so there is no call for `BYE` to end. A caller
may send a BYE in an early dialog, but it ends only that one dialog, not the whole attempt ([RFC
3261 §15](https://www.rfc-editor.org/rfc/rfc3261.html#section-15)). Worse still: what if Alice hits
Hang Up at the exact millisecond Bob lifts the handset?

**The fix.** To abort a pending `INVITE`, Alice sends **`CANCEL`** (RFC 3261 §9). It must carry the
**exact same `Via` `branch`, `Call-ID`, `From`, `To`, Request-URI, and `CSeq` number**, with the
method changed to `CANCEL`. Two responses follow:

1. Bob replies **`200 OK`** to the `CANCEL` itself ("I received your cancel request").
2. Bob then replies **`487 Request Terminated`** to the original `INVITE`, and Alice sends `ACK`
   for the `487`.

**Why CANCEL is only for INVITE, and why each proxy answers it.** A cancel can only stop a request
that hasn't had its final answer yet, so it's useful only where answers take a long time: an INVITE
that is ringing. RFC 3261 tells phones not to cancel any other method, because those are answered at
once and a CANCEL for them would always be a race.

When the call crosses proxies, each stateful proxy answers the CANCEL itself, with its own 200 OK,
and passes a new CANCEL on to its own branches. That is why the RFC calls CANCEL a hop-by-hop
request, and why the 200 OK for a CANCEL in a trace may come from the proxy, not from the far phone
([RFC 3261 §9](https://www.rfc-editor.org/rfc/rfc3261.html#section-9), §9.1, §16.10).

```show
title: "Normal CANCEL while Bob's phone is ringing"
text: "Alice hangs up while Bob's phone rings. Watch CANCEL get its own 200 OK, and the INVITE end with 487 Request Terminated."
simplifies: "Two pjsua phones call each other directly, with no proxy. Bob's 100 Trying is left out, and the long IDs are cut short. Times are seconds from the INVITE in the capture."
scene:
  type: ladder
  parties: [alice, bob]
  from: "throwaway run: two pjsua 2.14.1 phones on pyite/voip, capture on alice"
tables:
  "alice's requests":
    columns: [request, Via branch, final answer]
    rows: []
simulate:
  - caption: "Alice calls Bob. Her INVITE carries CSeq 10465 and a Via branch that names this one request and its answers (one transaction). Bob's phone rings and says so with 180 Ringing."
    send:
      - {from: alice, to: bob, label: "call bob (INVITE)", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, Via branch: "z9hG4bKPjba8e6ac1…", Call-ID: "cf391b18-b747…", CSeq: 10465 INVITE}}
      - {from: bob, to: alice, label: "it rings (180 Ringing)", time: "0.0024 s", color: "#e67700", at: 0.8, pdu: {proto: SIP 180 Ringing, Via branch: "z9hG4bKPjba8e6ac1…", CSeq: 10465 INVITE, To tag: "4d0b1a75…"}, new: [To tag]}
    tables: {"alice's requests": {set: [["10465 INVITE", "z9hG4bKPjba8e6ac1…", "none yet"]]}}
  - caption: "Five seconds later Alice hangs up. Nothing was answered, so there is no call to end with BYE. She withdraws the request with CANCEL: the same branch and the same CSeq number as the INVITE, only the method changes. Bob confirms the CANCEL itself with 200 OK."
    send:
      - {from: alice, to: bob, label: "stop ringing (CANCEL)", time: "4.9993 s", color: "#c92a2a", pdu: {proto: SIP CANCEL, Via branch: "z9hG4bKPjba8e6ac1…", CSeq: 10465 CANCEL}, new: [CSeq]}
      - {from: bob, to: alice, label: "cancel noted (200 OK)", time: "5.0009 s", color: "#2b8a3e", at: 0.8, pdu: {proto: SIP 200 OK, CSeq: 10465 CANCEL}}
    tables: {"alice's requests": {set: [["10465 CANCEL", "z9hG4bKPjba8e6ac1…", "200 OK"]]}}
  - caption: "The INVITE still gets its one final answer: 487 Request Terminated. Alice acknowledges it with ACK on the same branch again, because the ACK for an error answer belongs to the INVITE's own transaction."
    send:
      - {from: bob, to: alice, label: "canceled (487 Request Terminated)", time: "5.0010 s", color: "#c92a2a", pdu: {proto: SIP 487 Request Terminated, CSeq: 10465 INVITE}}
      - {from: alice, to: bob, label: "got it (ACK)", time: "5.0012 s", color: "#1c7ed6", at: 0.8, pdu: {proto: SIP ACK, Via branch: "z9hG4bKPjba8e6ac1…", CSeq: 10465 ACK}}
    tables: {"alice's requests": {set: [["10465 INVITE", "z9hG4bKPjba8e6ac1…", "487"]]}}
  - caption: "What you end with: Bob never answered, so no dialog was confirmed and no BYE was needed. CANCEL, its 200 OK, the 487 and the ACK closed the unanswered INVITE in 2 ms. In a capture, 487 is the sign of a caller who gave up."
```

Now look at the **race condition** (RFC 3261 §15). Alice sends `CANCEL` at the exact moment Bob
sends `200 OK`, so the two packets cross in flight. `CANCEL` has **no effect** on a `200 OK` that
was already sent. When Alice's phone receives `200 OK` instead of `487`, RFC 3261 requires her to
**finish the handshake with `ACK` and immediately send `BYE`** to hang up the call.

```show
title: "Race condition: CANCEL crosses 200 OK in flight"
text: "Alice hangs up at the moment Bob answers. The CANCEL and the 200 OK pass each other. See why Alice still sends ACK, and then BYE."
simplifies: "Each phone held its packets 300 ms before sending (a netem delay, so the two messages can cross). Times are from a capture on the link, 300 ms after each phone sent. Both phones also resent once (CANCEL, 200 OK, ACK and BYE); the repeats are left out."
scene:
  type: ladder
  parties: [alice, bob]
  from: "throwaway run: two pjsua 2.14.1 phones on pyite/voip, netem 300 ms, capture on the link"
tables:
  "Call state":
    columns: [phone, state]
    rows: []
simulate:
  - caption: "Alice calls Bob (CSeq 9164) and his phone rings."
    send:
      - {from: alice, to: bob, label: "call bob (INVITE)", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, CSeq: 9164 INVITE, Call-ID: "cb41e33c-247b…"}}
      - {from: bob, to: alice, label: "it rings (180 Ringing)", time: "0.3023 s", color: "#e67700", at: 0.8}
    tables: {"Call state": {set: [[alice, hears ringback], [bob, ringing]]}}
  - caption: "Six seconds in, Alice hangs up and her phone sends CANCEL. At almost the same moment Bob picks up and his phone sends 200 OK. Each phone sent its message before the other one's arrived, so they pass each other on the way."
    send:
      - {from: alice, to: bob, label: "stop ringing (CANCEL)", time: "6.0051 s", late: 2, color: "#c92a2a", pdu: {proto: SIP CANCEL, CSeq: 9164 CANCEL}}
      - {from: bob, to: alice, label: "answered (200 OK)", time: "6.0615 s", late: 1, color: "#2b8a3e", pdu: {proto: SIP 200 OK, CSeq: 9164 INVITE, To tag: "76f5e230…"}}
    tables: {"Call state": {set: [[alice, "got 200 OK after CANCEL"], [bob, answered]]}}
  - caption: "The CANCEL came too late to stop anything: Bob had already answered. He still confirms the CANCEL with its own 200 OK, but the call is up."
    send:
      - {from: bob, to: alice, label: "cancel noted (200 OK)", time: "6.3057 s", color: "#2b8a3e", pdu: {proto: SIP 200 OK, CSeq: 9164 CANCEL}}
  - caption: "A 200 OK can't be canceled, only ended. So Alice's phone does what RFC 3261 asks: ACK to confirm the call, then BYE (CSeq 9165) straight away. Bob answers the BYE with 200 OK. Without that ACK, Bob's phone would keep resending its 200 OK for 32 s."
    send:
      - {from: alice, to: bob, label: "got it (ACK)", time: "6.3621 s", color: "#2b8a3e", pdu: {proto: SIP ACK, CSeq: 9164 ACK}}
      - {from: alice, to: bob, label: "hang up (BYE)", time: "6.3621 s", color: "#c92a2a", at: 0.6, pdu: {proto: SIP BYE, CSeq: 9165 BYE}}
      - {from: bob, to: alice, label: "call ended (200 OK)", time: "6.6629 s", color: "#2b8a3e", at: 1.2, pdu: {proto: SIP 200 OK, CSeq: 9165 BYE}}
    tables: {"Call state": {set: [[alice, "hung up (BYE sent)"], [bob, "hung up (BYE received)"]]}}
```

## Mid-call changes: re-INVITE and call hold

**The problem.** During an active call, Alice wants to put Bob on hold, switch codecs, or add
video. How do two phones change a media session that is already running?

**The fix.** Either phone sends an in-dialog **`INVITE`**, called a **re-INVITE** (RFC 3261 §14).
It keeps the same `Call-ID`, `From` tag, and `To` tag, increments `CSeq`, and carries a new SDP
offer.

To put Bob on hold (RFC 3264 §8.4), Alice changes the SDP direction line from `a=sendrecv` to
**`a=sendonly`** (if she will play Music on Hold) or **`a=inactive`** (complete silence). Bob
answers `200 OK` with **`a=recvonly`** (or `a=inactive`) and stops sending microphone audio. To
resume, Alice sends another re-INVITE with `a=sendrecv`.

If both phones send a re-INVITE at the exact same moment, the receiver rejects the overlapping
request with **`491 Request Pending`** (glare). Each side then waits a random backoff timer before
trying again (RFC 3261 §14.1).

The two waits are not the same. The phone that created the call's Call-ID waits a
random 2.1 to 4 seconds; the other phone waits a random 0 to 2 seconds, both in steps of 10 ms. The
ranges don't overlap, so the phone that didn't create the Call-ID always retries first. RFC 3261
gives the numbers but doesn't explain them. It also adds a sensible check: when the timer fires, the phone
tries again only if it still wants the change, so a re-INVITE is dropped if the call has meanwhile
ended with a BYE ([RFC 3261 §14.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-14.1)).

```show
title: "Call hold and resume with re-INVITE"
text: "Alice puts an active call on hold with a re-INVITE whose SDP says a=sendonly, then resumes two-way audio with a=sendrecv."
simplifies: "Two pjsua phones call each other directly. The first INVITE's 100 Trying and 180 Ringing are left out, and the long IDs are cut short. Times are seconds from the first INVITE in the capture."
scene:
  type: ladder
  parties: [alice, bob]
  from: "throwaway run: two pjsua 2.14.1 phones on pyite/voip, capture on alice"
tables:
  "Media direction":
    columns: [phase, alice's SDP, bob's SDP]
    rows: []
simulate:
  - caption: "The call is set up: INVITE (CSeq 6360), Bob answers 200 OK, Alice sends ACK. Both SDPs say a=sendrecv, so audio flows both ways. Call-ID 11d99f1f… and the two tags now name this dialog."
    send:
      - {from: alice, to: bob, label: "call bob (INVITE)", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, Call-ID: "11d99f1f-878f…", CSeq: 6360 INVITE, SDP: a=sendrecv}}
      - {from: bob, to: alice, label: "answered (200 OK)", time: "4.0531 s", color: "#2b8a3e", at: 0.6, pdu: {proto: SIP 200 OK, CSeq: 6360 INVITE, SDP: a=sendrecv}}
      - {from: alice, to: bob, label: "got it (ACK)", time: "4.0542 s", color: "#1c7ed6", at: 1.2}
    tables: {"Media direction": {set: [[talking, a=sendrecv, a=sendrecv]]}}
  - caption: "Alice presses Hold. Her phone sends a new INVITE inside the same call (a re-INVITE): same Call-ID and tags, CSeq up by one to 6361, and an SDP offer that says a=sendonly, \"I will only send\"."
    send:
      - {from: alice, to: bob, label: "hold, please (re-INVITE)", time: "8.0010 s", color: "#1c7ed6", pdu: {proto: SIP re-INVITE, Call-ID: "11d99f1f-878f…", CSeq: 6361 INVITE, SDP: a=sendonly}, new: [CSeq, SDP]}
  - caption: "Bob's phone accepts with 200 OK and a=recvonly, \"I will only receive\", and stops sending audio. Alice sends ACK. The call is on hold, and still the same call."
    send:
      - {from: bob, to: alice, label: "on hold (200 OK)", time: "8.0016 s", color: "#2b8a3e", pdu: {proto: SIP 200 OK, CSeq: 6361 INVITE, SDP: a=recvonly}, new: [SDP]}
      - {from: alice, to: bob, label: "got it (ACK)", time: "8.0020 s", color: "#1c7ed6", at: 0.6}
    tables: {"Media direction": {set: [[on hold, a=sendonly, a=recvonly]]}}
  - caption: "Alice presses Resume: another re-INVITE (CSeq 6362) with a=sendrecv, answered 200 OK with a=sendrecv and ACKed. Hold and resume never ended the call: one Call-ID throughout, only the SDP direction changed."
    send:
      - {from: alice, to: bob, label: "resume (re-INVITE)", time: "12.0051 s", color: "#1c7ed6", pdu: {proto: SIP re-INVITE, Call-ID: "11d99f1f-878f…", CSeq: 6362 INVITE, SDP: a=sendrecv}, new: [CSeq, SDP]}
      - {from: bob, to: alice, label: "talking again (200 OK)", time: "12.0055 s", color: "#2b8a3e", at: 0.6, pdu: {proto: SIP 200 OK, CSeq: 6362 INVITE, SDP: a=sendrecv}}
      - {from: alice, to: bob, label: "got it (ACK)", time: "12.0058 s", color: "#1c7ed6", at: 1.2}
    tables: {"Media direction": {set: [[resumed, a=sendrecv, a=sendrecv]]}}
```

## Early media done reliably: PRACK and UPDATE

**The problem.** RFC 3261 sends final responses reliably but provisional ones only once: if a
`180 Ringing` is lost, the caller simply hears nothing until the answer. That is fine for ringing,
but not when the `1xx` carries something that matters. A `183 Session Progress` with an SDP answer
sets up **early media**, such as a carrier announcement or a ringback tone played by the far end. If
that `183` is lost, the caller's phone has no idea where to send or expect audio.

RFC 3262 (2002) notes that reliability turned out to matter in several cases, interworking with the
Public Switched Telephone Network (PSTN) among them.

**The fix: reliable provisional responses.** RFC 3262 copies the trick SIP already uses for `200 OK`
and `ACK`. The caller announces it can take part with `Supported: 100rel` in the `INVITE` (or insists
on it with `Require: 100rel`). The callee then sends its `183` with `Require: 100rel` and a sequence
number in a new **`RSeq`** header, and keeps resending it, starting at T1 and doubling.

The caller answers each reliable provisional response with a **`PRACK`** whose **`RAck`** header
names exactly what it acknowledges: the `RSeq` value, then the number and method from the response's
`CSeq`, as in `RAck: 776656 1 INVITE`.

A few rules from RFC 3262 are worth knowing when you read a trace:

- `100 Trying` is never sent reliably, because it is hop by hop. Only `101`–`199` can be.
- Unlike `ACK`, a `PRACK` is an ordinary request with its own `200 OK`, so proxies treat it like a
  `BYE`. That is what let it pass through proxies built to RFC 2543.
- The first `RSeq` is a random number between 1 and 2³¹ − 1, and each later reliable provisional
  response for the same request is exactly one higher. The callee must not send a second one until
  the first is acknowledged.
- If the callee resends for 64 × T1 without a `PRACK`, it SHOULD reject the `INVITE` with a `5xx`.
- If a reliable `1xx` carried SDP, the callee MUST NOT send the `200 OK` to the `INVITE` until that
  `1xx` has been `PRACK`ed. Otherwise the offer/answer exchange would rest on a message that might
  never have arrived.
- A reliable provisional response always creates an **early dialog**: Call-ID, From tag and the
  `To` tag it carries.

**Changing the session before answer: `UPDATE`.** Once early media is flowing, either side may want
to change it, for example to put the announcement on hold. A re-`INVITE` cannot do that before the
first `INVITE` is answered, because an `INVITE` changes the dialog as well as the media. RFC 3311
defines **`UPDATE`**, which changes only the session: it carries an SDP offer, and its `200 OK`
carries the answer. Support is shown with `Allow: UPDATE`.

RFC 3311 recommends a re-`INVITE`, not `UPDATE`, for changes to a confirmed call, because an
`UPDATE` must be answered at once and leaves no time to ask the user. It also keeps the offer/answer
order strict. A phone that receives an `UPDATE` with an offer while its own offer is still
unanswered rejects it with `491 Request Pending`. A second `UPDATE` arriving before the first got a
final response is refused with `500` and a `Retry-After` of 0 to 10 seconds.

```show
title: "Reliable early media: 183 with RSeq, PRACK, then UPDATE"
text: "Alice's phone supports 100rel. Bob's side plays an announcement as early media, so its 183 must arrive. Watch it resent until PRACK, then an UPDATE change the early media before anyone answers."
simplifies: "One hop, no proxy, and no SDP bodies drawn. RSeq and RAck values are the examples from RFC 3262 §7.2; CSeq numbers are short labels. Times are the rule's values (T1 = 500 ms), not a capture."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice (caller)"}
    bob: {at: [520, 120], kind: phone, label: "bob's side (callee)"}
  links: [alice-bob]
tables:
  "early dialog":
    columns: [step, message, what it settles]
    rows: []
simulate:
  - caption: "Alice's INVITE carries an SDP offer and Supported: 100rel, \"I can acknowledge provisional responses\", plus Allow: UPDATE."
    send:
      - {path: [alice, bob], label: "INVITE (Supported: 100rel)", color: "#1c7ed6", pdu: {proto: SIP INVITE, Supported: 100rel, Allow: "…, PRACK, UPDATE", CSeq: 1 INVITE, body: SDP offer}}
    tables: {"early dialog": {set: [["1", INVITE + offer, offer made]]}}
  - caption: "Bob's side answers 183 Session Progress with the SDP answer, Require: 100rel and RSeq: 776656. This 183 is lost. Bob's side resends it after T1, 500 ms, and will keep doubling the gap."
    send:
      - {path: [bob, alice], label: "183 (RSeq 776656)", color: "#c92a2a", drop: lost}
      - {path: [bob, alice], label: "183 again (RSeq 776656)", color: "#e67700", at: 0.6, pdu: {proto: SIP 183 Session Progress, Require: 100rel, RSeq: "776656", CSeq: 1 INVITE, body: SDP answer}, new: [RSeq]}
    tables: {"early dialog": {set: [["2", 183 + answer, "early dialog, early media"]]}}
  - caption: "Alice's phone answers with PRACK. RAck: 776656 1 INVITE names the RSeq and the CSeq of the 183 it acknowledges. PRACK is a normal request, so it gets its own 200 OK, and Bob's side stops resending."
    send:
      - {path: [alice, bob], label: "PRACK (RAck 776656 1 INVITE)", color: "#1c7ed6", pdu: {proto: SIP PRACK, RAck: "776656 1 INVITE", CSeq: 2 PRACK}, new: [RAck]}
      - {path: [bob, alice], label: 200 OK (PRACK), color: "#2b8a3e", at: 0.6}
    tables: {"early dialog": {set: [["3", PRACK / 200, 183 known received]]}}
    ports: {bob:alice: {text: resending stops, tone: ok}}
  - caption: "Alice puts the announcement on hold before anyone has answered. A re-INVITE can't be used yet, so she sends UPDATE with a new offer in the early dialog; the 200 OK to the UPDATE carries the answer."
    send:
      - {path: [alice, bob], label: "UPDATE (new offer)", color: "#1c7ed6", pdu: {proto: SIP UPDATE, CSeq: 3 UPDATE, body: SDP offer (sendonly)}, new: [body]}
      - {path: [bob, alice], label: "200 OK (UPDATE, answer)", color: "#2b8a3e", at: 0.6}
    tables: {"early dialog": {set: [["4", UPDATE / 200, media changed]]}}
  - caption: "Bob answers. Because the 183 with SDP was PRACKed, his side may now send 200 OK to the INVITE, and Alice ACKs. What you end with: PRACK made the 183 reliable, UPDATE changed media before answer, and the dialog itself was untouched by both."
    send:
      - {path: [bob, alice], label: 200 OK (INVITE), color: "#2b8a3e"}
      - {path: [alice, bob], label: ACK, color: "#1c7ed6", at: 0.6}
    tables: {"early dialog": {set: [["5", 200 / ACK, call confirmed]]}}
```

```quiz
question: "Bob's side sent a 183 Session Progress with an SDP answer, Require: 100rel and RSeq: 4001. Bob now picks up. When may his phone send the 200 OK to the INVITE?"
choices:
  - text: "Only after Alice's PRACK for that 183 has arrived"
    correct: true
    why: "RFC 3262 §3 and §5: if a reliable provisional response carried a session description and is still unacknowledged, the UAS MUST NOT send a 2xx until it has been acknowledged."
  - text: "At once; a final response always overrides provisional ones"
    why: "That is true for a reliable 1xx without SDP, but RFC 3262 forbids a 2xx while a reliable 1xx with SDP is unacknowledged."
  - text: "Only after Alice sends ACK for the 183"
    why: "ACK only acknowledges final responses to INVITE. Reliable provisional responses are acknowledged with PRACK."
```

<details class="deeper"><summary>Going deeper: who wrote PRACK and UPDATE</summary>

RFC 3262 was written by Jonathan Rosenberg of dynamicsoft and Henning
Schulzrinne of Columbia University and published in June 2002, the same month as RFC 3261. UPDATE
followed in September 2002 as RFC 3311, written by Rosenberg alone ([RFC
3262](https://www.rfc-editor.org/rfc/rfc3262.html) and RFC 3311, front pages).

</details>

## Forking: ringing multiple devices at once

**The problem.** Bob has registered both his desk phone and his mobile softphone under one Address
of Record, `sip:bob@biloxi.example.com`. When Alice calls Bob, how does the network ring both
devices—and stop the other one ringing the instant Bob picks up?

**The fix.** A **stateful proxy** uses **parallel forking** (RFC 3261 §16.6–16.7). It copies the
`INVITE`, gives each outgoing leg a **distinct `Via` `branch` ID**, and sends both at once.

Both phones reply `180 Ringing` with **different `To` tags**, creating two early dialogs on Alice's
phone. The instant Bob answers on his mobile (`200 OK`), the proxy forwards that `200 OK` to Alice
and immediately sends **`CANCEL`** to the desk phone so it stops ringing.

In **sequential forking**, the proxy tries the highest-priority `q`-value contact first—such as the
desk phone—and only tries the mobile or voicemail if the first branch fails or times out.

```show
title: "Parallel forking: two phones ring, one answers, proxy cancels the other"
text: "Alice calls bob. Kamailio, a stateful proxy, has two phones registered for bob and rings both. The mobile answers first."
simplifies: "Bob's desk phone and mobile are two pjsua phones registered as bob with one Kamailio. 100 Trying, the SDP and the BYE are left out, and the long branch IDs are cut short. Times are seconds from alice's INVITE in a capture on the proxy."
scene:
  type: ladder
  parties: [alice, {proxy: Kamailio proxy}, {desk: bob's desk phone}, {mobile: bob's mobile}]
  from: "throwaway run: Kamailio 5.8.8 and three pjsua 2.14.1 phones on pyite/voip, capture on the proxy"
tables:
  "proxy: branches":
    columns: [branch, phone, state]
    rows: []
simulate:
  - caption: "Alice sends INVITE for sip:bob@192.0.2.5. The proxy finds two contacts registered for bob and sends a copy to each, at the same time. Each copy gets its own Via branch, ending .0 and .1."
    send:
      - {from: alice, to: proxy, label: "call bob (INVITE)", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, Request-URI: "sip:bob@192.0.2.5", CSeq: 31468 INVITE}}
      - {from: proxy, to: desk, label: "copy 1 (INVITE)", time: "0.0040 s", color: "#1c7ed6", at: 0.6, pdu: {proto: SIP INVITE, Request-URI: "sip:bob@192.0.2.21:5060;ob", Via branch: "z9hG4bK2829.28ec68f5….0"}}
      - {from: proxy, to: mobile, label: "copy 2 (INVITE)", time: "0.0043 s", color: "#1c7ed6", at: 0.9, pdu: {proto: SIP INVITE, Request-URI: "sip:bob@192.0.2.22:5060;ob", Via branch: "z9hG4bK2829.28ec68f5….1"}}
    tables: {"proxy: branches": {set: [[".0", desk phone, ringing], [".1", mobile, ringing]]}}
  - caption: "Both phones ring and send 180 Ringing, each with its own To tag. The proxy passes both on, so Alice's phone now holds two early dialogs with one Call-ID: one per To tag."
    send:
      - {from: mobile, to: proxy, label: "it rings (180)", time: "0.0056 s", color: "#e67700", pdu: {proto: SIP 180 Ringing, Via branch: "z9hG4bK2829.28ec68f5….1", To tag: "2303edd8…"}}
      - {from: proxy, to: alice, label: "mobile rings (180)", time: "0.0062 s", color: "#e67700", at: 0.5}
      - {from: desk, to: proxy, label: "it rings (180)", time: "0.0062 s", color: "#e67700", at: 0.8, pdu: {proto: SIP 180 Ringing, Via branch: "z9hG4bK2829.28ec68f5….0", To tag: "b815df2a…"}}
      - {from: proxy, to: alice, label: "desk rings (180)", time: "0.0063 s", color: "#e67700", at: 1.3}
  - caption: "Bob picks up on his mobile, which answers 200 OK with its To tag 2303edd8…. The proxy forwards that first 200 OK to Alice."
    send:
      - {from: mobile, to: proxy, label: "answered (200 OK)", time: "5.2938 s", color: "#2b8a3e", pdu: {proto: SIP 200 OK, Via branch: "z9hG4bK2829.28ec68f5….1", To tag: "2303edd8…"}}
      - {from: proxy, to: alice, label: "answered (200 OK)", time: "5.2949 s", color: "#2b8a3e", at: 0.6}
    tables: {"proxy: branches": {set: [[".1", mobile, "answered (200 OK)"]]}}
  - caption: "The moment one branch is answered, the proxy cancels the other: CANCEL on branch .0 to the desk phone. The desk phone stops ringing, confirms with 200 OK and ends that INVITE with 487; the proxy ACKs the 487."
    send:
      - {from: proxy, to: desk, label: "stop ringing (CANCEL)", time: "5.2950 s", color: "#c92a2a", pdu: {proto: SIP CANCEL, Via branch: "z9hG4bK2829.28ec68f5….0"}}
      - {from: desk, to: proxy, label: "cancel noted (200 OK)", time: "5.2955 s", color: "#2b8a3e", at: 0.5}
      - {from: desk, to: proxy, label: "canceled (487)", time: "5.2956 s", color: "#c92a2a", at: 1.0}
      - {from: proxy, to: desk, label: "got it (ACK)", time: "5.2957 s", color: "#1c7ed6", at: 1.5}
    tables: {"proxy: branches": {set: [[".0", desk phone, "canceled (487)"]]}}
  - caption: "Alice ACKs the 200 OK, and the proxy passes it to the mobile. Alice has one confirmed dialog, the one with the mobile's To tag; the desk phone's early dialog just ends. One call rang two phones, and the proxy's branch state is what let it cancel the one that lost."
    send:
      - {from: alice, to: proxy, label: "got it (ACK)", time: "5.2956 s", color: "#1c7ed6"}
      - {from: proxy, to: mobile, label: "got it (ACK)", time: "5.2967 s", color: "#1c7ed6", at: 0.6}
```

**Early dialogs, one per branch.** Each `1xx` with a new `To` tag creates its own **early dialog**
at the caller, so the two `180 Ringing` messages above left Alice's phone holding two at once. That
matters as soon as early media or `PRACK` is involved: Alice may have to acknowledge, or exchange SDP
with, each ringing phone separately, because each one is a different peer. RFC 3261 §13.2.2.4 says
that 64 × T1 after the first `2xx` arrives, every early dialog that never became a confirmed one is
ended.

**When two phones answer at once.** The proxy's `CANCEL` cannot always win the race. RFC 3261 §16.7
says a stateful proxy MUST forward every `2xx` to an `INVITE` immediately, even after it has already
forwarded one, and it notes that `200 OK` responses on more than one branch may be generated before
the `CANCEL` requests can be sent and processed. So the caller can receive **two `200 OK`
responses**, each with its own `To` tag and therefore its own confirmed dialog.

§13.2.2.4 tells the caller what to do: it MUST send an `ACK` for each `2xx`, and if it does not want
a dialog, it MUST end that one with `BYE`. The person who picked up second hears the call connect and
immediately drop.

**How a proxy chooses what the caller hears.** When every branch fails, the proxy must forward one
final answer (§16.7). It MUST pick a `6xx` if one arrived: a `6xx` such as `603 Decline` means the server
has definitive information about the user, not just about one device (§21.6). Otherwise it SHOULD pick from the lowest class it holds, so a `486 Busy
Here` beats a `503`. If no branch answered at all, it sends `408 Request Timeout`. A `6xx` also stops
the forking: the proxy SHOULD `CANCEL` every pending branch and MUST NOT start new ones.

RFC 2543 forwarded a `6xx` at once, but then a `200 OK` from another branch could follow it, which
RFC 3261 says should never be allowed to happen.

Finally, a proxy has to give up on a phone that rings forever. **Timer C** (§16.6, at more than three
minutes) runs on each forwarded `INVITE`. When it fires on a branch that has rung, the proxy cancels
it; on a branch that never answered at all, it acts as if a `408` came back (§16.8).

```show
title: "Two phones answer at once: two 200 OKs, two ACKs, one BYE"
text: "Bob's desk phone and mobile both pick up before the proxy's CANCEL can reach either. Watch both 200 OKs reach Alice and what her phone must do with the second."
simplifies: "The same forked call as above, but drawn from RFC 3261's rules rather than a capture: To tags are short labels, and 180 Ringing, the CANCEL that arrives too late and the media are left out."
stage:
  nodes:
    alice: {at: [40, 140], kind: phone, label: alice}
    proxy: {at: [300, 140], kind: server, label: forking proxy}
    desk: {at: [560, 40], kind: phone, label: bob's desk phone}
    mobile: {at: [560, 240], kind: phone, label: bob's mobile}
  links: [alice-proxy, proxy-desk, proxy-mobile]
tables:
  "alice's dialogs":
    columns: [To tag, peer, state]
    rows: []
simulate:
  - caption: "The proxy has forked Alice's INVITE to both phones, which are ringing. Bob grabs the desk phone at the same moment someone answers the mobile."
    send:
      - {path: [alice, proxy, desk], label: INVITE, color: "#1c7ed6"}
      - {path: [proxy, mobile], label: INVITE, color: "#1c7ed6", at: 0.5}
  - caption: "The mobile's 200 OK reaches the proxy first, and the proxy forwards it at once. Alice has a confirmed dialog with the mobile, To tag m1."
    send:
      - {path: [mobile, proxy, alice], label: "200 OK (tag m1)", color: "#2b8a3e", pdu: {proto: SIP 200 OK, To tag: m1}}
    tables: {"alice's dialogs": {set: [[m1, mobile, confirmed]]}}
  - caption: "The desk phone's 200 OK was already on its way. A proxy MUST forward every 2xx to an INVITE, even a second one, so Alice gets it too: a second confirmed dialog, To tag d1."
    send:
      - {path: [desk, proxy, alice], label: "200 OK (tag d1)", color: "#2b8a3e", pdu: {proto: SIP 200 OK, To tag: d1}, new: [To tag]}
    tables: {"alice's dialogs": {set: [[d1, desk phone, confirmed]]}}
  - caption: "Alice's phone MUST acknowledge each 2xx, so it sends two ACKs, one in each dialog."
    send:
      - {path: [alice, proxy, mobile], label: ACK (m1), color: "#1c7ed6"}
      - {path: [alice, proxy, desk], label: ACK (d1), color: "#1c7ed6", at: 0.5}
  - caption: "It keeps one call and ends the other with BYE. What you end with: forking can briefly produce two answered calls, and the caller, not the proxy, settles it."
    send:
      - {path: [alice, proxy, desk], label: BYE (d1), color: "#c92a2a"}
      - {path: [desk, proxy, alice], label: 200 OK (BYE), color: "#c92a2a", at: 0.6}
    tables: {"alice's dialogs": {set: [[d1, desk phone, ended (BYE)]]}}
```

```quiz
question: "Alice hangs up while Bob's phone is ringing, sending CANCEL. At the exact same instant, Bob picks up and sends 200 OK. What must Alice's phone do when Bob's 200 OK arrives?"
choices:
  - text: "Ignore the 200 OK because CANCEL was already sent"
    why: "Ignoring 200 OK leaves Bob's phone retransmitting 200 OK for 32 seconds thinking the call is live."
  - text: "Send ACK to confirm the 200 OK, then immediately send BYE to hang up"
    correct: true
    why: "RFC 3261 §15 specifies that CANCEL cannot cancel an already-sent 200 OK; the caller must ACK the 200 OK and tear down the resulting dialog with BYE."
  - text: "Resend CANCEL with a higher CSeq"
    why: "CANCEL only matches an active INVITE with the same CSeq number and cannot terminate an already-answered call."
```

```quiz
question: "During parallel forking, both Bob's desk phone and mobile reply 180 Ringing. How does Alice's phone tell those two early dialogs apart when they share the exact same Call-ID and From tag?"
choices:
  - text: "By the different To tags generated by each ringing phone"
    correct: true
    why: "A dialog is identified by (Call-ID, From tag, To tag). Each forked UAS generates its own unique To tag in its 180/200 response."
  - text: "By the different Call-IDs created by the proxy"
    why: "A proxy does not change Call-ID; only a B2BUA creates new Call-IDs."
  - text: "By the CSeq number, which is incremented per branch"
    why: "Both forked INVITEs carry Alice's original CSeq number; only the proxy's top Via branch differs."
```

```quiz
question: "Why does a proxy send 100 Trying back to the caller immediately upon receiving an INVITE over UDP?"
choices:
  - text: "To confirm that Bob's phone is online and ringing"
    why: "100 Trying is generated locally by the proxy before Bob has even been contacted; 180 Ringing means Bob's phone is ringing."
  - text: "To stop the caller's UDP INVITE retransmission timer (Timer A) while the proxy routes the call"
    correct: true
    why: "Without a 1xx provisional response, the UAC retransmits INVITE at 0.5 s, 1.5 s, 3.5 s... until Timer B expires. 100 Trying quenches those retransmissions hop by hop."
  - text: "To establish the Route Set for the dialog"
    why: "100 Trying does not establish a dialog or Route Set; Record-Route headers in 18x/200 OK do."
```

*In the labs:* `voip-sip-registration-and-first-call` captures the INVITE dialog through an Asterisk
Private Branch Exchange (PBX); `voip-sip-proxy-kamailio` sends calls phone to phone through a
Kamailio proxy, with a switch that decides whether the proxy stays in the path (`Record-Route`)
after the call is answered; the `voip-call-flow` series reads CANCEL and 487, 486 Busy Here, a hold
re-`INVITE`, and a blind transfer with REFER. A PBX ringing two phones at once, and canceling the
one that lost, is in `voip-pbx-features-ring-groups`.

## Summary

- A call is set up with a three-way handshake: INVITE, 200 OK, ACK. The 100 and 180 responses on the
  way report progress, and BYE ends the call.
- Via brings responses back along the path of one request. Record-Route and Route decide which
  proxies see the later requests of the call.
- Without Record-Route, a proxy drops out after the answer, and the ACK and BYE go straight between
  the phones.
- With loose routing, the Request-URI names the far phone and the Route headers list the stops. Each
  proxy removes its own entry.
- A caller who gives up while the phone rings sends CANCEL. It gets its own 200 OK, and the INVITE
  ends with 487.
- If the CANCEL crosses the 200 OK, the call is up, so the caller sends ACK and then BYE.
- A re-INVITE changes the media of a running call. Hold is a change of SDP direction inside the same
  dialog.
- PRACK makes a provisional response reliable, and UPDATE changes the media before the call is
  answered.
- A forking proxy rings several phones and cancels the losers. If two phones answer, the caller must
  ACK both and end one with BYE.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Early media | audio sent before the call is answered, such as an announcement | The complete SIP call ladder |
| Remote target | the other phone's Contact, where later requests in the call are addressed | Loose routing through two proxies |
| Route set | the list of proxies, built from Record-Route, that later requests must visit | Via, Record-Route and Route |
| Loose routing | the Request-URI keeps the final destination while Route headers name the stops | Loose routing through two proxies |
| Strict routing | the older way, with the next proxy's address in the Request-URI | Loose routing through two proxies |
| CANCEL | the request that withdraws an INVITE not yet answered | CANCEL and what happens when it races 200 OK |
| Re-INVITE | an INVITE inside a running call that offers new media | Mid-call changes: re-INVITE and call hold |
| Early dialog | a dialog created by a provisional response with a To tag, before any answer | Early media done reliably; Forking |
| Reliable provisional response | a 1xx that is resent until a PRACK acknowledges it | Early media done reliably: PRACK and UPDATE |
| Forking | sending copies of one INVITE to several devices | Forking: ringing multiple devices at once |
| Branch | the Via label of one copy of a request, unique to its transaction | Via, Record-Route and Route; Forking |
| Timer C | the proxy's limit, over three minutes, on an INVITE that never finishes | Forking: ringing multiple devices at once |

## Check your understanding

1. What is the difference between what `Via` does and what `Record-Route`/`Route` does?

   <details class="deeper"><summary>Answer</summary>

   `Via` records the hop-by-hop path of a single request so **responses** to that transaction return
   along the exact same path. `Record-Route` (saved as a Route Set and echoed in `Route`) keeps a
   proxy in the path of **future in-dialog requests** such as `ACK`, re-`INVITE` and `BYE`.

   </details>

2. Why must `CANCEL` carry the exact same `Via` `branch` and `CSeq` number as the `INVITE` it
   aborts?

   <details class="deeper"><summary>Answer</summary>

   Because a proxy or UAS matches `CANCEL` to the pending `INVITE` transaction using the `Via`
   `branch` and `CSeq` number (with method `CANCEL` instead of `INVITE`).

   </details>

3. What SDP attribute change puts a call on hold during a re-`INVITE`?

   <details class="deeper"><summary>Answer</summary>

   The holding phone sends a re-`INVITE` with `a=sendonly` (if playing hold music) or `a=inactive`
   instead of `a=sendrecv`, and the far end answers `200 OK` with `a=recvonly` or `a=inactive`.

   </details>

4. Why must a forking proxy be stateful rather than stateless?

   <details class="deeper"><summary>Answer</summary>

   A forking proxy must track multiple outgoing branches at once, forward the first `200 OK`
   upstream, and generate `CANCEL` requests to every other still-ringing branch — all of which
   require transaction state.

   </details>

5. Bob's phone sends `183 Session Progress` with `Require: 100rel` and `RSeq: 52`. Which header in
   Alice's `PRACK` acknowledges it, and what does it contain?

   <details class="deeper"><summary>Answer</summary>

   `RAck`, with three parts: the `RSeq` value (`52`), then the sequence number and method copied
   from the `183`'s `CSeq`, for example `RAck: 52 1 INVITE` (RFC 3262 §7.2). Bob's phone stops
   resending the `183` when a matching `PRACK` arrives and answers the `PRACK` itself with `200 OK`.

   </details>

6. Two proxies record-routed a call. When Alice sends `BYE`, what does each proxy do with the
   `Route` headers and the Request-URI?

   <details class="deeper"><summary>Answer</summary>

   Each proxy leaves the Request-URI alone, because it does not own the callee's device address,
   removes the topmost `Route` because it names itself, and forwards the request to the next `Route`,
   or to the Request-URI once no `Route` is left (RFC 3261 §16.12).

   </details>

7. Why can a caller receive two `200 OK` responses to one `INVITE`, and what must it do?

   <details class="deeper"><summary>Answer</summary>

   A forking proxy MUST forward every `2xx` at once, and two phones may answer before its `CANCEL`
   reaches them (RFC 3261 §16.7). The caller MUST `ACK` each `2xx` and end any dialog it does not
   want with `BYE` (§13.2.2.4).

   </details>

## Where you'll see this

- `voip-reading-sdp-and-rtp`: opens up the SDP offer/answer carried inside `INVITE` and `200 OK` and
  the RTP media stream that starts after `ACK`.
- `voip-reading-nat-traversal`: explains why missing `Record-Route` or broken `Contact` headers
  behind NAT cause `ACK` or `BYE` to vanish.
- `voip-reading-troubleshooting-voip`: diagnoses calls that drop at 32 seconds because `ACK` never
  reached the UAS.

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html): SIP: Session Initiation Protocol (§9 CANCEL, §12 dialogs and Route Sets, §14 modifying an existing session / re-INVITE, §15 terminating a session and CANCEL/200 race, §16.6–16.7 proxy forwarding, Record-Route, Via and forking, §24.2 INVITE example)
- [RFC 3261 §9, §9.1, §16.10 and §14.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-9): CANCEL most useful for INVITE, not sent for other methods because it would always race, answered by each stateful proxy (hop by hop) which cancels its own pending branches; after a 491 the Call-ID owner waits 2.1 to 4 s and the other side 0 to 2 s, retrying only if still wanted (CANCEL; Mid-call changes)
- [RFC 3264 §8.4](https://www.rfc-editor.org/rfc/rfc3264.html#section-8.4): Putting a Unicast Media Stream on Hold (`a=sendonly`, `a=recvonly`, `a=inactive`)
- [RFC 3665](https://www.rfc-editor.org/rfc/rfc3665.html): Session Initiation Protocol (SIP) Basic Call Flow Examples (successful session, CANCEL, proxy routing)
- J. Rosenberg et al., ["SIP: Session Initiation Protocol", RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html), June 2002: §8.1.1.7 branch unique across space and time and starting with the magic cookie z9hG4bK; §17.2.3 matching by branch, and the RFC 2543 fallback on Request-URI, To tag, From tag, Call-ID, CSeq and top Via (Via, Record-Route and Route)
- J. Rosenberg et al., [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html), June 2002: §12.1.1 and §12.1.2 route set taken in order by the callee and in reverse by the caller; §12.2.1.1 Request-URI and Route for loose and strict next hops; §16.4 and §16.12 proxy route processing; §16.12.1.1 the Basic SIP Trapezoid example and §16.12.1.2 traversing a strict-routing proxy (Loose routing through two proxies)
- J. Rosenberg et al., [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html), June 2002: §13.2.2.4 multiple 2xx responses, an ACK for each and BYE for unwanted dialogs, early dialogs ended 64 × T1 after the first 2xx; §16.6 and §16.8 Timer C; §16.7 forwarding every 2xx, choosing the best final response, 6xx handling, CANCEL of pending branches; §21.6 6xx meaning (Forking)
- J. Rosenberg and H. Schulzrinne, ["Reliability of Provisional Responses in the Session Initiation Protocol (SIP)", RFC 3262](https://www.rfc-editor.org/rfc/rfc3262.html), June 2002: 100rel, RSeq, RAck, PRACK, retransmission from T1, 64 × T1 then 5xx, no 2xx before an SDP-carrying 1xx is acknowledged (Early media done reliably)
- J. Rosenberg, ["The Session Initiation Protocol (SIP) UPDATE Method", RFC 3311](https://www.rfc-editor.org/rfc/rfc3311.html), September 2002: updating the session without changing the dialog, Allow: UPDATE, re-INVITE recommended for confirmed dialogs, 491 and 500 with Retry-After 0 to 10 s (Early media done reliably)
- G. Camarillo and H. Schulzrinne, ["Early Media and Ringing Tone Generation in the Session Initiation Protocol (SIP)", RFC 3960](https://www.rfc-editor.org/rfc/rfc3960.html), December 2004: early media such as ringing tone and announcements generated by the callee (Early media done reliably)
