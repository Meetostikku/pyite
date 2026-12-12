# SIP call flow: `INVITE`, routing headers, `CANCEL`, hold and forking

Once phones are registered, making a call is a choreography of **Session Initiation Protocol
(SIP)** messages that set up the **Real-time Transport Protocol (RTP)** audio path, keep proxies in
or out of the loop, and tear everything down cleanly when either side hangs up. Real calls also
have edge cases: the caller hangs up while the phone is still ringing, someone presses Hold, or
two devices ring at once. This lesson walks through the full call ladder and each of those
mechanisms, straight from Request for Comments (RFC) 3261.

## Concepts for this lesson

- **Trapezoid model:** the classic SIP layout where signalling flows from Alice's phone through her
  proxy and Bob's proxy to Bob's phone, while RTP audio flows directly between the two phones.
- **`Via` header:** a stack of hops recording where a request came from, used to route **responses**
  back along the exact reverse path.
- **`Record-Route` and `Route` headers:** headers a proxy inserts if it wants to stay in the path
  of **future in-dialog requests** (`ACK`, re-`INVITE`, `BYE`) instead of stepping out after setup.
- **Route Set:** the ordered list of proxies a User Agent (UA) saves from `Record-Route` headers
  when a dialog is established, and replays in `Route` headers on every subsequent request.
- **Loose routing (`;lr`):** the RFC 3261 rule that puts the next proxy in a `Route` header while
  keeping the remote endpoint's `Contact` Uniform Resource Identifier (URI) in the Request-URI.
- **`CANCEL`:** a request that aborts a pending `INVITE` before a final response is sent.
- **Forking:** a stateful proxy sending copies of one `INVITE` to multiple registered contacts in
  parallel or in sequence.

## The complete SIP call ladder

**The problem.** Starting a phone call is slower than fetching a web page: Bob's phone might ring
for twenty seconds before he picks up. If Alice's phone treated silence as packet loss and
retransmitted `INVITE` forever, or if Bob started sending audio before Alice knew he answered,
calls would break.

**The fix.** RFC 3261 uses a **three-way handshake** (`INVITE` → `200 OK` → `ACK`) plus provisional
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

Each message has a specific job:

1. **`INVITE`** carries Alice's **Session Description Protocol (SDP)** offer (her Internet Protocol (IP), RTP port and
   supported codecs).
2. **`100 Trying`** is sent **hop by hop** by the proxy (not forwarded) purely to stop Alice's
   User Datagram Protocol (UDP) retransmission timer (Timer A).
3. **`180 Ringing`** tells Alice's phone to play a local ringback tone. (If the far end plays
   custom audio such as a carrier announcement before answer, it sends **`183 Session Progress`**
   with an SDP answer instead — called *early media*.)
4. **`200 OK`** carries Bob's SDP answer and his `To` tag, confirming the dialog.
5. **`ACK`** confirms Alice received the `200 OK`. Without `ACK`, Bob keeps retransmitting `200 OK`
   for 64 × T1 = 32 s (RFC 3261 §13.3.1.4), then gives up and ends the call with `BYE`!
6. **RTP media** flows directly between the IP/ports negotiated in SDP — completely separate from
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

Notice what happens in the ladder above when the proxy does **not** insert `Record-Route`: once
`200 OK` gives Alice Bob's `Contact` URI, Alice sends `ACK` and `BYE` **directly to Bob**, and the
proxy never sees the rest of the call.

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
  - caption: "Bob answers 200 OK with Contact: bob@.50 and To tag b9. The response follows the Via headers back through the proxy to Alice."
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

**The problem.** Beginners constantly mix up `Via` and `Record-Route`. Why does SIP need both?

**The fix.** They solve two completely separate routing problems (RFC 3261 §16.6–16.7):

- **`Via` routes responses for the *current* transaction.** Every hop (the User Agent Client (UAC) and every proxy)
  pushes its own `Via` header onto the **top** of the request as it goes forward. When a response
  returns, each proxy pops its own top `Via` and forwards the response to the address in the *next*
  `Via` down. `Via` is mandatory on every request and disappears once the transaction ends.
- **`Record-Route` and `Route` steer *future* in-dialog requests.** If a proxy needs to see `ACK`,
  re-`INVITE` and `BYE` (for billing, firewall traversal, or keeping Network Address Translation,
  NAT, pinholes alive), it inserts a **`Record-Route: <sip:proxy.example.com;lr>`** header into
  the `INVITE`. Bob copies all `Record-Route` headers into `200 OK`. Both phones save that ordered
  list as their **Route Set** (Bob in forward order; Alice in reverse order) and attach it as
  **`Route:`** headers on every future in-dialog request.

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

Now watch the exact same call as before, this time with the proxy adding `Record-Route: <sip:proxy;lr>`:

```show
title: "Call through a proxy with Record-Route (;lr): proxy stays in path"
text: "Step through the proxy inserting Record-Route, both phones building a Route Set, and ACK and BYE travelling via Route headers."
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
  - caption: "RTP flows directly between Alice and Bob. When Bob later sends BYE, he attaches Route: <sip:proxy;lr> so the proxy sees the teardown and stops billing."
    send:
      - path: [bob, proxy, alice]
        label: "BYE (via proxy)"
        color: "#c92a2a"
        pdu: {proto: SIP BYE, Req-URI: "sip:alice@.10", Route: "<sip:proxy;lr>"}
      - path: [alice, proxy, bob]
        label: "200 OK"
        color: "#c92a2a"
        at: 0.9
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

## `CANCEL` — and what happens when `CANCEL` races 200 OK

**The problem.** Alice dials Bob, hears three rings (`180 Ringing`), and decides to hang up before
Bob answers. Why can't she just send `BYE`? Because no confirmed dialog exists yet (Bob has not
sent `200 OK`). Even trickier: what if Alice hits Hang Up at the exact millisecond Bob lifts the
handset?

**The fix.** To abort a pending `INVITE`, Alice sends **`CANCEL`** (RFC 3261 §9) using the **exact
same `Via` `branch`, `Call-ID`, `From`, `To`, Request-URI and `CSeq` number** (with method
`CANCEL`). Note two responses happen:

1. Bob replies **`200 OK`** to the `CANCEL` itself ("I received your cancel request").
2. Bob then replies **`487 Request Terminated`** to the original `INVITE`, and Alice sends `ACK`
   for the `487`.

```show
title: "Normal CANCEL while Bob's phone is ringing"
text: "Alice hangs up during 180 Ringing. Watch CANCEL trigger both 200 OK (to CANCEL) and 487 Request Terminated (to INVITE)."
simplifies: "Direct UA-to-UA call; proxy hop-by-hop CANCEL handling is shown in the forking card below."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    bob: {at: [460, 120], kind: phone, label: "bob"}
  links: [alice-bob]
tables:
  "INVITE state":
    columns: [node, INVITE status, action]
    rows: []
simulate:
  - caption: "Alice sends INVITE (CSeq 1 INVITE, branch z9hG4bK-77) and Bob's phone replies 180 Ringing."
    send:
      - path: [alice, bob]
        label: "INVITE (b=-77)"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Branch: z9hG4bK-77, CSeq: "1 INVITE"}
      - path: [bob, alice]
        label: "180 Ringing"
        color: "#1c7ed6"
        at: 0.6
        pdu: {proto: SIP 180, Branch: z9hG4bK-77, CSeq: "1 INVITE"}
    tables: {"INVITE state": {set: [[bob, ringing, "waiting for answer"]]}}
  - caption: "Alice hangs up and sends CANCEL with the SAME branch (z9hG4bK-77) and CSeq number (1 CANCEL). Bob stops ringing and replies 200 OK to CANCEL."
    send:
      - path: [alice, bob]
        label: "CANCEL (b=-77)"
        color: "#e8590c"
        pdu: {proto: SIP CANCEL, Branch: z9hG4bK-77, CSeq: "1 CANCEL"}
        new: [CSeq]
      - path: [bob, alice]
        label: "200 OK (CANCEL)"
        color: "#2b8a3e"
        at: 0.6
        pdu: {proto: SIP 200 OK, Branch: z9hG4bK-77, CSeq: "1 CANCEL"}
    tables: {"INVITE state": {set: [[bob, cancelled, "sending 487"]]}}
  - caption: "Bob finishes the original INVITE transaction with 487 Request Terminated, and Alice confirms it with ACK (same branch z9hG4bK-77)."
    send:
      - path: [bob, alice]
        label: "487 Terminated"
        color: "#c92a2a"
        pdu: {proto: SIP 487, Branch: z9hG4bK-77, CSeq: "1 INVITE"}
      - path: [alice, bob]
        label: "ACK (487)"
        color: "#c92a2a"
        at: 0.6
        pdu: {proto: SIP ACK, Branch: z9hG4bK-77, CSeq: "1 ACK"}
    tables: {"INVITE state": {set: [[alice, terminated, "call cancelled"], [bob, terminated, "ringing stopped"]]}}
```

Now look at the **glare / race condition** (RFC 3261 §15): Alice sends `CANCEL` at the exact moment
Bob sends `200 OK`. The packets cross in flight! `CANCEL` has **no effect** on a `200 OK` that was
already sent. Alice's phone receives `200 OK` instead of `487`, so RFC 3261 requires Alice to
**complete the handshake with `ACK` and immediately send `BYE`** to hang up the call.

```show
title: "Race condition: CANCEL crosses 200 OK in flight"
text: "Alice hits Hang Up at the exact moment Bob answers. See why Alice must still send ACK followed immediately by BYE."
simplifies: "Direct link; Bob's 200 OK to CANCEL is omitted in step 2 to keep the race clear."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    bob: {at: [460, 120], kind: phone, label: "bob"}
  links: [alice-bob]
tables:
  "Call state":
    columns: [node, state, why]
    rows: [[alice, "ringing", "received 180"], [bob, "ringing", "sent 180"]]
simulate:
  - caption: "Race! Alice sends CANCEL while Bob picks up and sends 200 OK at the exact same instant. Both packets cross on the wire."
    send:
      - path: [alice, bob]
        label: "CANCEL"
        color: "#e8590c"
        pdu: {proto: SIP CANCEL, CSeq: "1 CANCEL"}
      - path: [bob, alice]
        label: "200 OK (INVITE)"
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, CSeq: "1 INVITE", To tag: b9}
    tables: {"Call state": {set: [[alice, "got 200 OK!", "CANCEL arrived too late"], [bob, "answered", "already sent 200 OK"]]}}
  - caption: "CANCEL cannot undo a 200 OK that was already sent. Alice's phone MUST send ACK (confirming the dialog) and immediately follow with BYE to tear it down."
    send:
      - path: [alice, bob]
        label: "ACK"
        color: "#2b8a3e"
        pdu: {proto: SIP ACK, CSeq: "1 ACK", To tag: b9}
      - path: [alice, bob]
        label: "BYE"
        color: "#c92a2a"
        at: 0.6
        pdu: {proto: SIP BYE, CSeq: "2 BYE", To tag: b9}
      - path: [bob, alice]
        label: "200 OK (BYE)"
        color: "#c92a2a"
        at: 1.2
    ports: {alice:bob: {text: "clean teardown", tone: ok}}
    tables: {"Call state": {set: [[alice, "terminated", "ACK + BYE sent"], [bob, "terminated", "BYE received"]]}}
```

## Mid-call changes: re-INVITE and call hold

**The problem.** During an active call, Alice wants to put Bob on hold (stop receiving his voice or
play hold music), change codecs, or add video. How do two phones modify an already-established
media session?

**The fix.** Either phone sends an in-dialog **`INVITE`** (called a **re-INVITE**, RFC 3261 §14)
with the same `Call-ID`, `From` tag and `To` tag, an incremented `CSeq`, and a new SDP offer. To
put Bob on hold (RFC 3264 §8.4), Alice changes the SDP direction attribute from `a=sendrecv` to
**`a=sendonly`** (if she will send Music on Hold) or **`a=inactive`** (complete silence). Bob
answers `200 OK` with **`a=recvonly`** (or `a=inactive`) and stops sending his microphone audio. To
resume, Alice sends another re-INVITE with `a=sendrecv`.

If both phones send a re-INVITE at the exact same moment, the receiver rejects the overlapping one
with **`491 Request Pending`** (glare), and each side backs off for a random timer before retrying
(RFC 3261 §14.1).

```show
title: "Call hold and resume with re-INVITE"
text: "Alice puts an active call on hold using a re-INVITE with SDP a=sendonly, then resumes bidirectional audio with a=sendrecv."
simplifies: "Active dialog (Call-ID c84) already exists; proxy hops are omitted."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    bob: {at: [460, 120], kind: phone, label: "bob"}
  links: [alice-bob]
tables:
  "Media direction":
    columns: [phase, Alice SDP, Bob SDP, RTP flow]
    rows: [["Active", "a=sendrecv", "a=sendrecv", "both ways"]]
simulate:
  - caption: "Alice presses Hold. Her phone sends a re-INVITE (CSeq 2 INVITE, same Call-ID) offering a=sendonly."
    send:
      - path: [alice, bob]
        label: "re-INVITE (sendonly)"
        color: "#1c7ed6"
        pdu: {proto: SIP re-INVITE, Call-ID: c84, CSeq: "2 INVITE", SDP dir: "a=sendonly"}
        new: [CSeq, SDP dir]
  - caption: "Bob accepts with 200 OK carrying a=recvonly, and Alice sends ACK. Bob mutes his outbound RTP; Alice may send Music on Hold (or nothing if inactive)."
    send:
      - path: [bob, alice]
        label: "200 OK (recvonly)"
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, CSeq: "2 INVITE", SDP dir: "a=recvonly"}
      - path: [alice, bob]
        label: "ACK"
        color: "#2b8a3e"
        at: 0.6
    ports: {bob:alice: {text: "on hold", tone: warn}}
    tables: {"Media direction": {set: [["On hold", "a=sendonly", "a=recvonly", "Alice → Bob only"]]}}
  - caption: "Alice presses Resume. Another re-INVITE (CSeq 3 INVITE) with a=sendrecv restores two-way RTP audio."
    send:
      - path: [alice, bob]
        label: "re-INVITE (sendrecv)"
        color: "#1c7ed6"
        pdu: {proto: SIP re-INVITE, CSeq: "3 INVITE", SDP dir: "a=sendrecv"}
        new: [CSeq, SDP dir]
      - path: [bob, alice]
        label: "200 OK (sendrecv)"
        color: "#2b8a3e"
        at: 0.6
    ports: {bob:alice: {text: "active", tone: ok}}
    tables: {"Media direction": {set: [["Resumed", "a=sendrecv", "a=sendrecv", "both ways"]]}}
```

## Forking: ringing multiple devices at once

**The problem.** Bob has registered both his desk phone and his mobile softphone under the single
Address of Record `sip:bob@biloxi.example.com`. When Alice calls Bob, how does the network ring
both devices and stop the other one ringing the instant Bob picks up?

**The fix.** A **stateful proxy** performs **parallel forking** (RFC 3261 §16.6–16.7): it clones
the `INVITE`, gives each outgoing branch a **distinct `Via` `branch` ID**, and sends them to both
contacts at once. Both phones reply `180 Ringing` with **different `To` tags** (creating two early
dialogs on Alice's phone). The moment Bob answers on his mobile (`200 OK`), the proxy forwards that
`200 OK` to Alice and immediately generates a **`CANCEL`** to the desk phone so it stops ringing.

(In **sequential forking**, the proxy tries the highest-priority `q`-value contact first — say the
desk phone — and only tries the mobile or voicemail if the first branch fails or times out.)

```show
title: "Parallel forking: two phones ring, one answers, proxy cancels the other"
text: "Alice calls bob@biloxi. The stateful proxy forks the INVITE to Bob's desk phone and mobile; mobile answers first."
simplifies: "One proxy; 100 Trying and SDP bodies are omitted."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    proxy: {at: [240, 120], kind: server, label: "stateful proxy"}
    desk: {at: [460, 40], kind: phone, label: "bob desk"}
    mob: {at: [460, 200], kind: phone, label: "bob mobile"}
  links: [alice-proxy, proxy-desk, proxy-mob]
tables:
  "Proxy branches":
    columns: [branch, target, status]
    rows: []
simulate:
  - caption: "Alice sends INVITE for sip:bob@biloxi. The proxy finds two registered contacts and forks the INVITE with two distinct Via branches (b1 and b2)."
    send:
      - path: [alice, proxy]
        label: "INVITE"
        color: "#1c7ed6"
      - path: [proxy, desk]
        label: "INVITE (b1)"
        color: "#1c7ed6"
        at: 0.6
        pdu: {proto: SIP INVITE, Branch: z9hG4bK-b1, Target: desk}
      - path: [proxy, mob]
        label: "INVITE (b2)"
        color: "#1c7ed6"
        at: 0.6
        pdu: {proto: SIP INVITE, Branch: z9hG4bK-b2, Target: mobile}
    tables: {"Proxy branches": {set: [[b1, "bob desk", ringing], [b2, "bob mobile", ringing]]}}
  - caption: "Both phones send 180 Ringing with different To tags (tag=d1 and tag=m2). Bob picks up on his mobile, which sends 200 OK (tag=m2)."
    send:
      - path: [mob, proxy, alice]
        label: "200 OK (tag=m2)"
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Branch: z9hG4bK-b2, To tag: m2}
    ports: {mob:proxy: {text: "answered", tone: ok}}
    tables: {"Proxy branches": {set: [[b2, "bob mobile", "200 OK (winner)"]]}}
  - caption: "As soon as the proxy receives 200 OK on branch b2, it sends CANCEL on branch b1 to Bob's desk phone. The desk phone stops ringing and replies 487."
    send:
      - path: [proxy, desk]
        label: "CANCEL (b1)"
        color: "#e8590c"
        pdu: {proto: SIP CANCEL, Branch: z9hG4bK-b1}
      - path: [desk, proxy]
        label: "487 Terminated"
        color: "#c92a2a"
        at: 0.7
        pdu: {proto: SIP 487, Branch: z9hG4bK-b1}
    ports: {desk:proxy: {text: "cancelled", tone: muted}}
    tables: {"Proxy branches": {set: [[b1, "bob desk", "cancelled (487)"]]}}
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

*Coming in the labs:* you will trace live Kamailio call ladders in `sngrep`, toggle `record_route()`
on and off to watch `ACK` and `BYE` switch paths, trigger parallel forking across two `pjsua`
clients, and capture a mid-call hold re-`INVITE`.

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

   Because a proxy or User Agent Server (UAS) matches `CANCEL` to the pending `INVITE` transaction using the `Via`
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

## Where you'll see this

- `voip-reading-sdp-and-rtp`: opens up the SDP offer/answer carried inside `INVITE` and `200 OK` and
  the RTP media stream that starts after `ACK`.
- `voip-reading-nat-traversal`: explains why missing `Record-Route` or broken `Contact` headers
  behind NAT cause `ACK` or `BYE` to vanish.
- `voip-reading-troubleshooting-voip`: diagnoses calls that drop at 32 seconds because `ACK` never
  reached the UAS.

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261): SIP: Session Initiation Protocol (§9 CANCEL, §12 dialogs and Route Sets, §14 modifying an existing session / re-INVITE, §15 terminating a session and CANCEL/200 race, §16.6–16.7 proxy forwarding, Record-Route, Via and forking, §24.2 INVITE example)
- [RFC 3264 §8.4](https://www.rfc-editor.org/rfc/rfc3264#section-8.4): Putting a Unicast Media Stream on Hold (`a=sendonly`, `a=recvonly`, `a=inactive`)
- [RFC 3665](https://www.rfc-editor.org/rfc/rfc3665): Session Initiation Protocol (SIP) Basic Call Flow Examples (successful session, CANCEL, proxy routing)
