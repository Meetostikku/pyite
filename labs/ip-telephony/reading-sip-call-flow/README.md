# SIP call flow: `INVITE`, routing headers, `CANCEL`, hold and forking

Once phones are registered, placing a call takes a choreography of **Session Initiation Protocol
(SIP)** messages. Those messages find the callee, agree on the **Real-time Transport Protocol
(RTP)** audio path, keep proxies in or out of the loop, and hang up cleanly when either person is
done.

In the classic SIP **trapezoid model**, signalling travels up from Alice's phone through the
proxies and down to Bob's phone, while RTP audio flows straight between the two phones at the base
of the trapezoid. Real calls also hit everyday edge cases: the caller hangs up while the phone is
ringing, someone presses Hold, or two devices ring at once. This lesson walks through the full call
ladder and each of those cases from Request for Comments (RFC) 3261:

- the full `INVITE` → `200 OK` → `ACK` → `BYE` call ladder;
- how `Via` routes responses while `Record-Route` and `Route` steer future requests;
- how `CANCEL` aborts a ringing call—and what happens when `CANCEL` crosses `200 OK` on the wire;
- how re-`INVITE` puts a call on hold and how a stateful proxy forks one call to multiple devices.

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
- **`Record-Route` and `Route` steer *future* in-dialog requests.** If a proxy wants to stay in the
  path for `ACK`, re-`INVITE`, and `BYE`—for billing, firewall traversal, or keeping Network
  Address Translation (NAT) pinholes open—it inserts **`Record-Route: <sip:proxy.example.com;lr>`**
  into the `INVITE`. Bob copies every `Record-Route` header into `200 OK`. Both User Agents (UAs)
  save that list as their **Route Set** (Bob in forward order, Alice in reverse order) and attach
  it as **`Route:`** headers on every future request in the dialog. The `;lr` parameter enables
  **loose routing**: the Request-URI keeps the remote phone's `Contact` URI while the `Route`
  header names the next proxy hop.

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

## `CANCEL` — and what happens when `CANCEL` races 200 OK

**The problem.** Alice dials Bob, hears three rings (`180 Ringing`), and hangs up before he
answers. She cannot send `BYE` because no confirmed dialog exists yet (Bob has not sent `200 OK`).
Worse still: what if Alice hits Hang Up at the exact millisecond Bob lifts the handset?

**The fix.** To abort a pending `INVITE`, Alice sends **`CANCEL`** (RFC 3261 §9). It must carry the
**exact same `Via` `branch`, `Call-ID`, `From`, `To`, Request-URI, and `CSeq` number**, with the
method changed to `CANCEL`. Two responses follow:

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
  - caption: "What you end with: Bob never answered, so no dialog was ever confirmed and no BYE is needed. CANCEL, its 200 OK, the 487 and the ACK closed the unanswered INVITE cleanly; in a capture, 487 is the sign of a call the caller gave up on."
```

Now look at the **glare / race condition** (RFC 3261 §15). Alice sends `CANCEL` at the exact moment
Bob sends `200 OK`, so the two packets cross in flight. `CANCEL` has **no effect** on a `200 OK`
that was already sent. When Alice's phone receives `200 OK` instead of `487`, RFC 3261 requires her
to **finish the handshake with `ACK` and immediately send `BYE`** to hang up the call.

```show
title: "Race condition: CANCEL crosses 200 OK in flight"
text: "Alice hits Hang Up at the exact moment Bob answers. See why Alice must still send ACK followed immediately by BYE."
simplifies: "Direct link; whatever Bob's phone answers to the late CANCEL is left out to keep the race clear."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    bob: {at: [460, 120], kind: phone, label: "bob"}
  links: [alice-bob]
tables:
  "Call state":
    columns: [node, state, why]
    rows: [[alice, "hearing ringback", "received 180"], [bob, "ringing", "sent 180"]]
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
  - caption: "CANCEL cannot undo a 200 OK that was already sent. Alice's phone MUST send ACK (confirming the dialog) and immediately follow with BYE to tear it down. The call existed for a moment and was closed properly; without the ACK, Bob's phone would keep resending 200 OK for 32 s."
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
  - caption: "Alice presses Resume. Another re-INVITE (CSeq 3 INVITE) with a=sendrecv, answered 200 OK and ACKed, restores two-way RTP audio. Hold and resume never ended the call: same dialog and Call-ID throughout, only the SDP direction changed."
    send:
      - path: [alice, bob]
        label: "re-INVITE (sendrecv)"
        color: "#1c7ed6"
        pdu: {proto: SIP re-INVITE, Call-ID: c84, CSeq: "3 INVITE", SDP dir: "a=sendrecv"}
        new: [CSeq, SDP dir]
      - path: [bob, alice]
        label: "200 OK (sendrecv)"
        color: "#2b8a3e"
        at: 0.6
      - path: [alice, bob]
        label: "ACK"
        color: "#2b8a3e"
        at: 1.2
    ports: {bob:alice: {text: "active", tone: ok}}
    tables: {"Media direction": {set: [["Resumed", "a=sendrecv", "a=sendrecv", "both ways"]]}}
```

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
text: "Alice calls bob@biloxi. The stateful proxy forks the INVITE to Bob's desk phone and mobile; mobile answers first."
simplifies: "One proxy; 100 Trying, SDP bodies, the desk phone's 200 OK to the CANCEL and the proxy's ACK of the 487 are left out."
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
  - caption: "Both phones ring and send 180 Ringing, each with its own To tag (d1 and m2). The proxy passes both to Alice, whose phone now holds two early dialogs for the same Call-ID."
    send:
      - path: [desk, proxy, alice]
        label: "180 (tag=d1)"
        color: "#1c7ed6"
        pdu: {proto: SIP 180, Branch: z9hG4bK-b1, To tag: d1}
      - path: [mob, proxy, alice]
        label: "180 (tag=m2)"
        color: "#1c7ed6"
        at: 0.3
        pdu: {proto: SIP 180, Branch: z9hG4bK-b2, To tag: m2}
  - caption: "Bob picks up on his mobile, which sends 200 OK with its To tag m2. The proxy forwards this first 200 OK to Alice."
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
  - caption: "What you end with: Alice ACKs the 200 OK and has one confirmed dialog, the one with To tag m2 (Bob's mobile); the desk phone's early dialog simply ends. One call rang two phones, and the proxy's branch state is what let it cancel the loser."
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
re-`INVITE`, and a blind transfer with REFER. A PBX ringing two phones at once, and cancelling the
one that lost, is in `voip-pbx-features-ring-groups`.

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
