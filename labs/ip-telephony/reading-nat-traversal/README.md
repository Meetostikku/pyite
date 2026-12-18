# NAT traversal: one-way audio, rport, symmetric RTP, STUN, TURN, ICE and SBCs

Web browsing barely notices **Network Address Translation (NAT)**. Your browser opens an outbound
Transmission Control Protocol (TCP) connection, the NAT router rewrites the outer Internet Protocol
(IP) source address and port, and the reply comes straight back through that same mapping.

Voice over IP (VoIP) breaks that assumption. **Session Initiation Protocol (SIP)** and **Session
Description Protocol (SDP)** write IP addresses and User Datagram Protocol (UDP) ports *inside* the
message text, and **Real-time Transport Protocol (RTP)** audio travels on separate ports from SIP
signalling. It is like mailing a letter with "Apt 4B" written inside instead of your street
address: the recipient cannot mail a reply back. That mismatch is the number-one cause of
**one-way audio**—calls that connect normally, yet leave one side hearing dead silence.

This lesson walks through the four ways VoIP crosses NAT:

- **`received` and `rport`** to get SIP responses back through the NAT pinhole;
- **symmetric RTP** to fix one-way audio when at least one side has a public IP;
- **Session Traversal Utilities for NAT (STUN), Traversal Using Relays around NAT (TURN), and
  Interactive Connectivity Establishment (ICE)** for client-driven NAT traversal when both sides sit
  behind NAT;
- **Session Border Controllers (SBCs)** for enterprise and carrier networks.

## Why NAT causes one-way audio

**The problem.** Alice's desk phone sits on a home Local Area Network (LAN) with private address
`192.168.1.10`. Her home router NATs outbound traffic to public IP `203.0.113.5`. When Alice calls
Bob on a public IP (`198.51.100.50`), Alice's phone only knows its own LAN address. So it writes
`c=IN IP4 192.168.1.10` and `m=audio 16384` inside its SDP offer.

The NAT router translates the outer IP header of Alice's `INVITE` (`192.168.1.10` → `203.0.113.5`),
but it leaves the SDP text untouched. Bob's phone reads `c=IN IP4 192.168.1.10` and sends his RTP
audio to `192.168.1.10:16384`—a private Request for Comments (RFC) 1918 address that Internet
routers drop immediately. Meanwhile, Alice's RTP to Bob (`198.51.100.50:20000`) arrives cleanly.
Result: **Bob hears Alice, but Alice hears dead silence.**

```show
title: "NAT mapping table and one-way audio"
text: "Alice sits behind a NAT router (.1.10 → 203.0.113.5). Watch her RTP reach Bob while Bob's RTP to her private SDP address drops on the Internet."
simplifies: "SIP signalling already succeeded; the card focuses on the SDP c= line and the resulting RTP streams."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice 192.168.1.10"}
    nat: {at: [240, 120], label: "NAT 203.0.113.5"}
    bob: {at: [480, 120], kind: phone, label: "bob 198.51.100.50"}
  links: [alice-nat, nat-bob]
tables:
  "NAT translation table":
    columns: [traffic, Alice's private side, public side seen on the Internet]
    rows: [[SIP, "192.168.1.10:5060", "203.0.113.5:49152"]]
simulate:
  - caption: "Alice's INVITE carries her private LAN address in SDP (c=192.168.1.10, port 16384). NAT rewrites the outer IP header to 203.0.113.5, NOT the SDP body."
    send:
      - path: [alice, nat, bob]
        label: "INVITE (c=192.168.1.10)"
        color: "#1c7ed6"
        pdu: {proto: SDP Offer, Outer src: 203.0.113.5, SDP c=: 192.168.1.10, SDP port: 16384}
        tag: [Outer src, SDP c=]
  - caption: "Alice sends RTP from 192.168.1.10:16384 to Bob's public IP 198.51.100.50:20000. NAT creates a pinhole (203.0.113.5:51004) and Bob hears Alice clearly."
    send:
      - path: [alice, nat, bob]
        label: "RTP Alice → Bob"
        color: "#2b8a3e"
        pdu: {proto: RTP, Src: "203.0.113.5:51004", Dst: "198.51.100.50:20000"}
    tables: {"NAT translation table": {set: [[RTP, "192.168.1.10:16384", "203.0.113.5:51004"]]}}
    ports: {bob:nat: {text: "hears Alice", tone: ok}}
  - caption: "Bob obeys Alice's SDP and sends RTP to 192.168.1.10:16384. That private IP is unroutable on the Internet, so the packet never reaches the NAT's pinhole at 203.0.113.5:51004. Alice hears dead silence: one-way audio. The call itself works; only the address written inside the SDP is wrong, which is what the fixes below deal with."
    send:
      - path: [bob, nat]
        label: "RTP → 192.168.1.10"
        color: "#c92a2a"
        drop: "private IP unroutable"
        pdu: {proto: RTP, Src: "198.51.100.50:20000", Dst: "192.168.1.10:16384"}
    ports: {alice:nat: {text: "silence!", tone: bad}}
```

<details class="deeper"><summary>Going deeper: why SIP ALGs in home routers often make things worse</summary>

Many consumer routers ship with a **SIP Application Layer Gateway (ALG)** that inspects UDP port
5060 and tries to rewrite private IPs inside `Via`, `Contact`, and SDP on the fly. In practice,
buggy ALGs often corrupt `Content-Length`, break `Via` branches, or fail completely over Transport
Layer Security (TLS) on port 5061. They also clash with a provider's SBC that already handles NAT
properly. For these reasons, VoIP engineers almost always disable SIP ALG and rely on explicit
standards (`rport`, symmetric RTP, ICE, or an SBC).

</details>

## Fixing SIP signalling: `received` and `rport`

**The problem.** Even before RTP starts, Alice's `REGISTER` or `INVITE` has `Via: SIP/2.0/UDP
192.168.1.10:5060`. If the SIP server replies to `192.168.1.10:5060`, the response is dropped. Even
if the server replies to the public IP `203.0.113.5` on port `5060`, the NAT router mapped Alice's
outbound port to `49152`, so a packet aimed at port `5060` misses the pinhole!

**The fix.** Two RFC parameters work together on the `Via` header:

1. **`received=` (RFC 3261 §18.2.1):** the server compares the IP in `Via` (`192.168.1.10`) with
   the actual packet source IP (`203.0.113.5`) and appends `;received=203.0.113.5`.
2. **`rport` (RFC 3581):** Alice puts an empty `;rport` parameter in her `Via`. When the server
   sees `;rport`, it fills in the actual UDP source port (`;rport=49152`) and sends the response
   back to **`203.0.113.5:49152`** — right through the open NAT pinhole.

```text
Example — RFC 3581 Via header before and after the server stamps it
Sent by Alice:
  Via: SIP/2.0/UDP 192.168.1.10:5060;branch=z9hG4bK91a2;rport

Returned by Server in 200 OK:
  Via: SIP/2.0/UDP 192.168.1.10:5060;branch=z9hG4bK91a2;received=203.0.113.5;rport=49152
```

To keep that UDP NAT pinhole from timing out, the phone or server sends periodic keepalives.
RFC 4787 asks NATs to keep an idle UDP mapping for at least 2 minutes, but many expire it sooner.
Common keepalives are short `REGISTER` intervals, SIP `OPTIONS` pings, or Carriage Return Line
Feed (CRLF) keepalives (RFC 5626).

```show
title: "Fixing SIP responses with Via received and rport (RFC 3581)"
text: "Alice adds ;rport to her Via header. Watch the server stamp both the real public IP and NAT port so 200 OK returns through the pinhole."
simplifies: "Single REGISTER transaction over UDP through one NAT router."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice .1.10:5060"}
    nat: {at: [240, 120], label: "NAT 203.0.113.5"}
    srv: {at: [480, 120], kind: server, label: "SIP server"}
  links: [alice-nat, nat-srv]
tables:
  "NAT UDP pinhole":
    columns: [inside, outside, status]
    rows: []
simulate:
  - caption: "Alice sends REGISTER with ;rport in Via. The NAT router rewrites the outer source to 203.0.113.5:49152 and opens a pinhole."
    send:
      - path: [alice, nat, srv]
        label: "REGISTER (;rport)"
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, Outer src: "203.0.113.5:49152", Via: "192.168.1.10:5060;rport"}
        tag: [Outer src, Via]
    tables: {"NAT UDP pinhole": {set: [["192.168.1.10:5060", "203.0.113.5:49152", open]]}}
  - caption: "The server sees the mismatch, appends ;received=203.0.113.5;rport=49152, and sends 200 OK straight back to 203.0.113.5:49152. The NAT matches that to its pinhole and delivers it to 192.168.1.10:5060. SIP replies now reach Alice; her audio is a separate stream on other ports, fixed next."
    send:
      - path: [srv, nat, alice]
        label: "200 OK → :49152"
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Outer dst: "203.0.113.5:49152", received: 203.0.113.5, rport: 49152}
        new: [received, rport]
        tag: [received, rport]
    ports: {alice:nat: {text: "200 OK arrived", tone: ok}}
```

## Fixing one-way audio: symmetric RTP

**The problem.** `rport` fixes SIP signalling, but RTP media uses different UDP ports negotiated in
SDP. How can Bob—or a Private Branch Exchange (PBX) or SBC—reach Alice's phone if Alice's SDP still
lists `192.168.1.10`?

**The fix.** **Symmetric RTP** (RFC 4961) works like replying to the return address stamped on an
envelope instead of the address written inside the letter. Alice's phone sends and receives RTP on
the **same local UDP port** (`16384`).

The moment Alice sends her first RTP packet to Bob's public IP (`198.51.100.50:20000`), her NAT
router opens a pinhole (`203.0.113.5:51004` ↔ `192.168.1.10:16384`). Bob's server ignores the
private IP in Alice's SDP. Instead, it **learns `203.0.113.5:51004` from the source header of
Alice's first arriving RTP packet**—a technique called *latching* (RFC 7362)—and sends its own RTP
straight back to `203.0.113.5:51004`.

```show
title: "The same call fixed by symmetric RTP (RFC 4961)"
text: "Bob's server learns Alice's real public RTP address (203.0.113.5:51004) from her first incoming voice packet and replies right back through the NAT pinhole."
simplifies: "Bob is on a public IP (such as a PBX or SBC) with symmetric RTP (comedia / latch) enabled."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice .1.10:16384"}
    nat: {at: [240, 120], label: "NAT 203.0.113.5"}
    bob: {at: [480, 120], kind: pbx, label: "PBX/Bob .50:20000"}
  links: [alice-nat, nat-bob]
tables:
  "Bob's learned RTP target":
    columns: [source, target IP:port, audio]
    rows: [["SDP c=/m=", "192.168.1.10:16384", "unusable"]]
simulate:
  - caption: "Alice sends her first RTP packet from 192.168.1.10:16384 to Bob (.50:20000). NAT opens pinhole 203.0.113.5:51004."
    send:
      - path: [alice, nat, bob]
        label: "RTP (opens pinhole)"
        color: "#e8590c"
        pdu: {proto: RTP, Outer src: "203.0.113.5:51004", Outer dst: "198.51.100.50:20000"}
    tables: {"Bob's learned RTP target": {set: [["Symmetric latch", "203.0.113.5:51004", "learned!"]]}}
  - caption: "Bob latches onto 203.0.113.5:51004 instead of 192.168.1.10 and sends his RTP straight back through the open NAT pinhole. Two-way audio works!"
    send:
      - path: [bob, nat, alice]
        label: "RTP → 203.0.113.5:51004"
        color: "#2b8a3e"
        pdu: {proto: RTP, Outer dst: "203.0.113.5:51004", Translated: "192.168.1.10:16384"}
    ports: {alice:nat: {text: "2-way audio!", tone: ok}, bob:nat: {text: "2-way audio!", tone: ok}}
    tables: {"Bob's learned RTP target": {set: [["Symmetric latch", "203.0.113.5:51004", "2-way OK"]]}}
```

Notice the one limit of symmetric RTP: **at least one side must have a reachable public IP**. If
*both* Alice and Bob sit behind NATs and try to send direct peer-to-peer RTP, neither knows the
other's public IP/port first. That is where STUN, TURN, ICE or an SBC come in.

## STUN, TURN and ICE: client-driven NAT traversal

**The problem.** When two endpoints—such as two WebRTC browsers or remote softphones—both sit
behind NATs and firewalls, how can they find a working media path between them?

**The fix.** Three standards build on each other:

1. **Session Traversal Utilities for NAT (STUN, RFC 8489):** think of asking a friend outside your
   building what return address your letter arrived with. Alice sends a 20-byte UDP **Binding
   Request** to a public STUN server (default port **3478**). The server replies with a **Binding
   Success Response** carrying an **`XOR-MAPPED-ADDRESS`** attribute—Alice's public IP and port as
   seen from the Internet (XORed with the magic cookie `0x2112A442` so naive NAT ALGs do not
   corrupt it).
   - **When STUN works:** behind an **endpoint-independent mapping** ("cone") NAT, Alice's local
     port `16384` gets the *same* public port `51004` whether she talks to the STUN server or to
     Bob.
   - **When STUN fails:** behind an **endpoint-dependent mapping** (**symmetric NAT**, common on
     corporate firewalls and mobile carrier NATs), talking to STUN maps to port `51004`, while
     talking to Bob maps to a *different* port `51099`. The STUN answer is useless to Bob.

```figure
type: header
title: "The 20-byte STUN message header (Binding Request)"
note: "Layout from RFC 8489 §5. STUN attributes (such as XOR-MAPPED-ADDRESS) follow the 20-byte header."
fields:
  - {name: Zero, short: "00", bits: 2, value: 0, about: "Most significant 2 bits are always 00 (distinguishes STUN from RTP/DTLS when muxed)"}
  - {name: STUN Message Type, short: Type, bits: 14, value: "0x0001", highlight: true, about: "0x0001 = Binding Request, 0x0101 = Binding Success Response"}
  - {name: Message Length, short: Length, bits: 16, value: 0, about: "Byte length of STUN attributes following the 20-byte header"}
  - {name: Magic Cookie, bits: 32, value: "0x2112A442", highlight: true, about: "Fixed value 0x2112A442 identifying RFC 5389 / RFC 8489 STUN"}
  - {name: Transaction ID, bits: 96, value: "96-bit random", about: "Cryptographically random 96-bit ID matching responses to requests"}
```

```show
title: "STUN works on cone NAT, but fails on symmetric NAT"
text: "The same question to the STUN server, asked behind two kinds of NAT. Watch whether the public port STUN reports is the port Bob can actually reach Alice on."
simplifies: "One STUN server on UDP 3478; Bob is drawn on a public address so only Alice's NAT matters. The two NAT types are shown one after the other on the same drawing; port numbers are the lesson's examples."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice :16384"}
    nat: {at: [220, 120], label: "NAT 203.0.113.5"}
    stun: {at: [460, 40], kind: server, label: "STUN :3478"}
    bob: {at: [460, 200], kind: phone, label: "bob :20000"}
  links: [alice-nat, nat-stun, nat-bob]
tables:
  "NAT ports for alice:16384":
    columns: [NAT type, port STUN reports, port used toward Bob, "Bob reaches Alice?"]
    rows: []
simulate:
  - caption: "Cone NAT (endpoint-independent mapping): Alice asks the STUN server what her address looks like from outside. The answer, in XOR-MAPPED-ADDRESS, is 203.0.113.5:51004. She puts that in her SDP."
    send:
      - path: [alice, nat, stun]
        label: "Binding Request"
        color: "#1c7ed6"
        pdu: {proto: STUN, Type: "Binding Request", Cookie: "0x2112A442"}
      - path: [stun, nat, alice]
        label: "XOR-MAPPED :51004"
        color: "#2b8a3e"
        at: 0.7
        pdu: {proto: STUN, XOR-MAPPED: "203.0.113.5:51004"}
    tables: {"NAT ports for alice:16384": {set: [["Cone", ":51004", "?", "?"]]}}
  - caption: "Alice sends RTP to Bob. A cone NAT reuses the SAME public port (51004) for every destination, so Bob's audio, sent to the :51004 from Alice's SDP, comes straight back in. STUN's answer was right."
    send:
      - path: [alice, nat, bob]
        label: "RTP from :51004"
        color: "#e8590c"
      - path: [bob, nat, alice]
        label: "RTP → :51004"
        color: "#c2255c"
        at: 0.7
    ports: {nat:bob: {text: "2-way audio", tone: ok}}
    tables: {"NAT ports for alice:16384": {set: [["Cone", ":51004", ":51004 (same)", "yes"]]}}
  - caption: "Now a symmetric NAT (endpoint-dependent mapping). STUN again reports :51004, and Alice advertises it. But when she sends to Bob, a different destination, the NAT gives her a NEW public port, :51099."
    send:
      - path: [alice, nat, stun]
        label: "Binding Request"
        color: "#1c7ed6"
      - path: [stun, nat, alice]
        label: "XOR-MAPPED :51004"
        color: "#2b8a3e"
        at: 0.5
      - path: [alice, nat, bob]
        label: "RTP from :51099"
        color: "#e8590c"
        at: 1.0
    ports: {nat:bob: {text: "maps to :51099", tone: warn}}
    tables: {"NAT ports for alice:16384": {set: [["Symmetric", ":51004", ":51099 (different)", "?"]]}}
  - caption: "Bob sends his audio to :51004, the port in Alice's SDP. On a symmetric NAT that mapping belongs to the STUN server only, so the NAT drops Bob's packets."
    send:
      - path: [bob, nat]
        label: "RTP → :51004"
        color: "#c92a2a"
        drop: "not Bob's mapping"
        pdu: {proto: RTP, Dst: "203.0.113.5:51004", Bob's mapping: ":51099"}
    ports: {nat:bob: {text: "needs TURN", tone: bad}}
    tables: {"NAT ports for alice:16384": {set: [["Symmetric", ":51004", ":51099 (different)", "no"]]}}
  - caption: "What you end with: STUN tells you your public address as one server sees it. Behind a cone NAT that is the address everyone sees; behind a symmetric NAT it isn't, and the call needs a relay (TURN, next) or an SBC."
```

2. **Traversal Using Relays around NAT (TURN, RFC 8656):** when direct peer-to-peer fails—for
   example behind symmetric NAT or a firewall that only allows port 443—Alice authenticates to a
   **TURN server** and sends an `Allocate` request. The TURN server reserves a public **relayed
   transport address** (say `198.51.100.80:60010`) and forwards media packets between Alice and
   Bob. TURN works across almost any NAT, at the cost of relay bandwidth and extra hops.

3. **Interactive Connectivity Establishment (ICE, RFC 8445):** instead of guessing whether STUN or
   TURN is needed, **ICE** automates both:
   - Each endpoint gathers three kinds of **candidates**: **host** (local LAN IP), **srflx**
     (server-reflexive public IP from STUN), and **relay** (relayed IP from TURN). It lists them in
     SDP as `a=candidate:` lines:
     ```text
     Example — ICE candidates in SDP (RFC 8445)
     a=candidate:1 1 UDP 2122252543 192.168.1.10 16384 typ host
     a=candidate:2 1 UDP 1686052607 203.0.113.5 51004 typ srflx raddr 192.168.1.10 rport 16384
     a=candidate:3 1 UDP 41885439 198.51.100.80 60010 typ relay raddr 203.0.113.5 rport 51004
     ```
   - Both sides pair their candidates and sort them by priority (host first, then srflx, then
     relay). They then fire STUN **connectivity checks** from both sides at once, punching both NAT
     pinholes simultaneously.
   - The controlling agent **nominates** the highest-priority pair that succeeds, and RTP flows
     over it.

```mermaid
flowchart TD
  G["1. Gather candidates<br/>(host, STUN srflx, TURN relay)"] --> E["2. Exchange candidates<br/>in SDP offer/answer"]
  E --> C["3. Run STUN connectivity checks<br/>on candidate pairs (highest priority first)"]
  C --> D{"Direct pair<br/>(host or srflx) works?"}
  D -- "Yes" --> P["4. Nominate direct pair<br/>(lowest latency, no relay cost)"]
  D -- "No (symmetric NAT / firewall)" --> T["4. Nominate TURN relay pair<br/>(guaranteed delivery)"]
```

```show
title: "ICE connectivity checks: trying host, srflx and TURN relay"
text: "Alice and Bob are both behind NATs. Watch ICE test candidate pairs in priority order and nominate the best working path."
simplifies: "Alice is the controlling agent, and the NAT routers are not drawn: the alice–bob line is the direct path ICE tries. Real ICE pairs every candidate on both sides and learns extra candidates from the checks; three pairs stand for them here."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice (NAT A)"}
    turn: {at: [260, 40], kind: server, label: "TURN relay"}
    bob: {at: [480, 120], kind: phone, label: "bob (sym NAT B)"}
  links: [alice-bob, alice-turn, turn-bob]
tables:
  "ICE candidate pairs":
    columns: [pair, priority, check result]
    rows:
      - ["host ↔ host", high, waiting]
      - ["srflx ↔ srflx", medium, waiting]
      - ["relay ↔ srflx", low, waiting]
simulate:
  - caption: "Pair 1 (host ↔ host), the highest priority: Alice sends a STUN connectivity check to Bob's private LAN address. They are on different networks, so no answer ever comes back and the pair fails."
    send:
      - path: [alice, bob]
        label: "STUN check (host)"
        color: "#c92a2a"
        drop: "private IP"
        pdu: {proto: ICE Check, Pair: "host ↔ host", Result: Failed}
    tables: {"ICE candidate pairs": {set: [["host ↔ host", high, failed]]}}
  - caption: "Pair 2 (srflx ↔ srflx): STUN check to Bob's STUN-mapped port also fails because Bob sits behind a symmetric NAT."
    send:
      - path: [alice, bob]
        label: "STUN check (srflx)"
        color: "#c92a2a"
        drop: "symmetric NAT"
        pdu: {proto: ICE Check, Pair: "srflx ↔ srflx", Result: Failed}
    tables: {"ICE candidate pairs": {set: [["srflx ↔ srflx", medium, failed]]}}
  - caption: "Pair 3, through the TURN relay: the check succeeds in both directions. Alice nominates it (USE-CANDIDATE) and RTP flows over the relay. Two-way audio works at the cost of an extra hop, and ICE used the relay only because both direct pairs failed."
    send:
      - path: [alice, turn, bob]
        label: "STUN check (TURN)"
        color: "#2b8a3e"
        pdu: {proto: ICE Check, Pair: "relay ↔ srflx", Nominated: "USE-CANDIDATE"}
      - path: [bob, turn, alice]
        label: "STUN OK → RTP"
        color: "#2b8a3e"
        at: 0.7
    ports: {turn:alice: {text: "nominated", tone: ok}}
    tables: {"ICE candidate pairs": {set: [["relay ↔ srflx", low, "succeeded · nominated"]]}}
```

## SBCs and media anchoring: the carrier & enterprise approach

**The problem.** Many enterprise desk phones do not support ICE or TURN, and enterprises do not
want their internal IP addresses exposed to carriers or remote workers.

**The fix.** Place a **Session Border Controller (SBC)**—a Back-to-Back User Agent (B2BUA) at the
network border—on a public IP. A SIP proxy paired with a media relay such as Kamailio + `rtpengine`
plays the same role. The SBC does three things:

1. It rewrites SIP `Contact` and `Record-Route` so all signalling stays anchored through it, using
   `rport` toward NATted phones.
2. It rewrites SDP `c=` and `m=audio` on **both** legs to point to its own public RTP ports.
3. It uses **symmetric RTP** on both legs, latching onto each phone's NAT pinhole as soon as audio
   starts. Because both Alice and Bob send RTP to the SBC's public IP, even two phones behind
   double symmetric NATs get two-way audio with zero client-side STUN or ICE setup.

```show
title: "SBC / media anchoring: traversing double symmetric NAT"
text: "Both Alice and Bob sit behind strict symmetric NATs. The SBC on a public IP rewrites both SDPs to itself and anchors RTP with symmetric latching."
simplifies: "One SBC stands for an enterprise SBC or Kamailio + rtpengine; SIP and RTP share the drawn links."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice (sym NAT)"}
    sbc: {at: [260, 120], kind: server, label: "SBC (public IP)"}
    bob: {at: [480, 120], kind: phone, label: "bob (sym NAT)"}
  links: [alice-sbc, sbc-bob]
tables:
  "SBC media anchor":
    columns: [leg, phone told to send to, SBC sends back to (latched)]
    rows: []
simulate:
  - caption: "The SBC rewrites Alice's SDP c= to its own public IP (198.51.100.1:30000) before forwarding INVITE to Bob, and rewrites Bob's 200 OK SDP to 198.51.100.1:30002 for Alice. Each phone now believes the SBC is the other end of the audio."
    send:
      - path: [alice, sbc]
        label: "INVITE (c=.1.10)"
        color: "#1c7ed6"
      - path: [sbc, bob]
        label: "INVITE (c=SBC:30000)"
        color: "#1c7ed6"
        at: 0.6
        pdu: {proto: SBC Rewrite, Old c=: 192.168.1.10, New c=: "198.51.100.1:30000"}
        new: [New c=]
      - path: [bob, sbc, alice]
        label: "200 OK (c=SBC:30002)"
        color: "#2b8a3e"
        at: 1.2
    tables: {"SBC media anchor": {set: [["Leg A (Alice)", "SBC:30002", waiting], ["Leg B (Bob)", "SBC:30000", waiting]]}}
  - caption: "Both phones send outbound RTP to the SBC's public IP, opening their own NAT pinholes. The SBC latches onto both pinholes (the source address of each phone's first packet) and bridges audio in both directions. Neither phone needed STUN or ICE: the one public box in the middle is what made it work."
    send:
      - path: [alice, sbc, bob]
        label: "RTP A → SBC → B"
        color: "#2b8a3e"
      - path: [bob, sbc, alice]
        label: "RTP B → SBC → A"
        color: "#c2255c"
        at: 0.4
    ports: {sbc:alice: {text: "latched", tone: ok}, sbc:bob: {text: "latched", tone: ok}}
    tables: {"SBC media anchor": {set: [["Leg A (Alice)", "SBC:30002", "203.0.113.5:51004"], ["Leg B (Bob)", "SBC:30000", "203.0.113.9:62010"]]}}
```

```quiz
question: "Alice (behind a home NAT) calls Bob (on a public IP). The call rings and connects, Bob hears Alice clearly, but Alice hears total silence. What is the single most likely cause?"
choices:
  - text: "Alice's phone advertised its private RFC 1918 IP in SDP c=, and Bob is sending RTP to that unroutable address instead of latching onto Alice's NAT pinhole"
    correct: true
    why: "Alice's outbound RTP reaches Bob's public IP cleanly, while Bob's RTP aimed at Alice's private LAN IP is dropped on the Internet — the textbook cause of one-way audio."
  - text: "Alice forgot to include ;rport in her Via header"
    why: "Missing rport breaks SIP signalling responses (like 200 OK), so the call would not even connect cleanly."
  - text: "Alice and Bob have no audio codec in common"
    why: "A codec mismatch causes 488 Not Acceptable Here during setup, not a connected call with one-way audio."
```

```quiz
question: "Why does STUN alone fail when a phone sits behind a symmetric (endpoint-dependent) NAT?"
choices:
  - text: "Symmetric NAT blocks UDP port 3478 completely"
    why: "Symmetric NAT allows outbound STUN requests; the problem is how it assigns public source ports per destination."
  - text: "The public port NAT assigns when talking to the STUN server is different from the public port NAT assigns when talking to the remote peer"
    correct: true
    why: "An endpoint-dependent mapping NAT allocates a fresh external port for each distinct destination IP:port, so the port STUN reports does not match the pinhole opened toward the peer."
  - text: "STUN only works over IPv6"
    why: "STUN was specifically created for IPv4 NAT traversal (though it supports IPv6 as well)."
```

```quiz
question: "In ICE (RFC 8445), why are host and srflx candidates tried before relay (TURN) candidates?"
choices:
  - text: "Because TURN does not support RTP audio"
    why: "TURN relays any UDP or TCP media stream, including RTP and SRTP."
  - text: "Because direct paths avoid relay server bandwidth costs and extra latency, so TURN is reserved as a fallback when direct connectivity checks fail"
    correct: true
    why: "ICE prioritises host (same LAN), then srflx (direct across NAT), and nominates TURN only when neither direct path succeeds."
  - text: "Because TURN requires SIP ALG to be turned on"
    why: "TURN is an explicit client-server relay protocol and never relies on a router's SIP ALG."
```

*In the labs:* the `voip-nat` series puts alice behind a masquerading home router. Read the private
addresses in her REGISTER and the address the router really gave her (`voip-nat-signalling`), find the
private address in her SDP behind one-way audio (`voip-nat-one-way-audio`), and keep a pinhole open that
the router forgets between registrations (`voip-nat-keepalive`). Each one is fixed at the Asterisk PBX,
which stays in the media path.

## Check your understanding

1. Why does a NAT router that works fine for HTTP Secure (HTTPS) break SIP/SDP calls?

   <details class="deeper"><summary>Answer</summary>

   HTTPS never embeds the client's local IP and port inside the application payload, and replies
   return over the same TCP connection. SIP/SDP embeds private IP addresses and UDP media ports
   inside text headers and SDP bodies, and RTP travels on separate UDP ports that the NAT router
   does not know about.

   </details>

2. What is the difference between `received=` and `rport=` on a `Via` header?

   <details class="deeper"><summary>Answer</summary>

   `received=` records the real public **IP address** the SIP request arrived from (RFC 3261), while
   `rport=` records the real public **UDP source port** (RFC 3581). Both are needed so the response
   hits the exact NAT pinhole.

   </details>

3. When does symmetric RTP fail to solve NAT traversal on its own?

   <details class="deeper"><summary>Answer</summary>

   When *both* endpoints sit behind NATs and attempt direct peer-to-peer RTP: neither side has a
   public IP for the other to send its first packet to, so neither pinhole can be opened without
   ICE/STUN, TURN or a public media-anchoring SBC.

   </details>

4. What are the three candidate types gathered by ICE, in order of preference?

   <details class="deeper"><summary>Answer</summary>

   1. **Host** (local interface IP/port), 2. **Server-reflexive (`srflx`)** (public IP/port learned
   via STUN), and 3. **Relayed (`relay`)** (public relay IP/port allocated on a TURN server).

   </details>

## Where you'll see this

- `voip-reading-sip-security`: how SBCs also enforce TLS, Secure Real-time Transport Protocol
  (SRTP), and rate limits at the network perimeter.
- `voip-reading-troubleshooting-voip`: diagnosing one-way audio and calls that drop at 32 seconds
  due to NATted `Contact` headers or missing `rport`.

## Reference

- [RFC 3581](https://www.rfc-editor.org/rfc/rfc3581): An Extension to the Session Initiation Protocol (SIP) for Symmetric Response Routing (`rport`)
- [RFC 3261 §18.2.1](https://www.rfc-editor.org/rfc/rfc3261#section-18.2.1): Receiving Requests (`received` parameter)
- [RFC 4961](https://www.rfc-editor.org/rfc/rfc4961): Symmetric RTP / RTP Control Protocol (RTCP)
- [RFC 7362](https://www.rfc-editor.org/rfc/rfc7362): Latching: Hosted NAT Traversal (HNT) for Media in Real-Time Communication
- [RFC 5626](https://www.rfc-editor.org/rfc/rfc5626): Managing Client-Initiated Connections in SIP (Outbound / NAT keepalives)
- [RFC 8489](https://www.rfc-editor.org/rfc/rfc8489): Session Traversal Utilities for NAT (STUN) (§5 header format, `XOR-MAPPED-ADDRESS`)
- [RFC 8656](https://www.rfc-editor.org/rfc/rfc8656): Traversal Using Relays around NAT (TURN)
- [RFC 8445](https://www.rfc-editor.org/rfc/rfc8445): Interactive Connectivity Establishment (ICE)
- [RFC 4787](https://www.rfc-editor.org/rfc/rfc4787): Network Address Translation (NAT) Behavioral Requirements for Unicast UDP (endpoint-independent vs endpoint-dependent mapping)
