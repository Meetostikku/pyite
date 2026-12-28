# WebRTC: voice and video in the browser, and how a browser call reaches a PBX

A web page can make a phone call. Open a page, allow the microphone, and you are talking to someone
in another browser, or to a desk phone on an office Private Branch Exchange (PBX). Nothing was
installed. This is **Web Real-Time Communication (WebRTC)**: a set of Internet Engineering Task
Force (IETF) protocols plus a JavaScript application programming interface (API) from the World Wide
Web Consortium (W3C), built into the browser.

This lesson follows a call from the microphone prompt to a PBX.

## Before you start

WebRTC reuses parts from earlier readings. The Session Description Protocol (SDP) offer and answer and
the Real-time Transport Protocol (RTP) with its RTP Control Protocol (RTCP) came in
`voip-reading-sdp-and-rtp`.

The Network Address Translation (NAT) tools came in `voip-reading-nat-traversal`: Interactive
Connectivity Establishment (ICE), Session Traversal Utilities for NAT (STUN) and Traversal Using
Relays around NAT (TURN).

Secure RTP (SRTP) came in `voip-reading-sip-security`, and the Session Initiation Protocol (SIP) in
`voip-reading-sip-fundamentals`.

WebRTC takes those parts, makes the secure choices mandatory and leaves one job to the web page:
getting the offer and answer to the other side.

## A media engine with no signaling protocol

**What WebRTC is.** RFC 8825, an IETF Request for Comments (RFC), is the overview. It "does not
itself specify any protocol". It is an applicability statement: a list of the other specifications a
WebRTC endpoint must follow. The browser side is the W3C's **WebRTC** specification, a W3C
Recommendation since 2021 (the current edition is dated 13 March 2025).

**The picture.** RFC 8825 draws a trapezoid (§3, Figure 2). Two browsers sit at the bottom, each
with a page loaded from its own web server. The **media path** runs straight between the browsers,
so it must follow the WebRTC protocols exactly. The **signaling path** goes up through the servers,
"that can modify, translate, or manipulate the signals as needed".

Between a browser and its server, the page and server agree on any protocol they like, over HTTP
Secure (HTTPS) or WebSockets. Between two servers, SIP or the Extensible Messaging and Presence
Protocol (XMPP) could be used. The choice is "outside the scope of the WebRTC protocol suite".

**Why no signaling protocol?** The JavaScript Session Establishment Protocol (JSEP) explains it. It
is RFC 9429, which replaced RFC 8829. WebRTC call setup is "designed to focus on controlling the
media plane, leaving signaling-plane behavior up to the application as much as possible", because
"different applications may prefer to use different protocols" (RFC 9429 §1.1).

The one thing both sides must exchange is the session description: the SDP. A page may carry it in
its own JavaScript Object Notation (JSON) messages, or in real SIP: RFC 8825 names "SIP over
WebSockets" as a standardized choice, and RFC 7118 defines it ("From a browser to a PBX").

```show
title: "The WebRTC trapezoid: signaling goes up, media goes across"
text: "Alice and Bob each load a calling page from their own provider. Step through how the offer travels and where the audio goes."
simplifies: "Each provider is one web server; the page download, logins and the servers' own protocol are left out. The drawing is RFC 8825's Figure 2."
stage:
  nodes:
    srvA: {at: [60, 40], kind: server, label: "web server A"}
    srvB: {at: [420, 40], kind: server, label: "web server B"}
    alice: {at: [60, 220], kind: host, label: "alice's browser"}
    bob: {at: [420, 220], kind: host, label: "bob's browser"}
  links: [alice-srvA, srvA-srvB, srvB-bob, alice-bob]
simulate:
  - caption: "Alice's page has an offer from her browser. The browser does not send it anywhere: the page's own JavaScript sends it to server A, in whatever format the page and server agreed (RFC 8825 §3)."
    send:
      - path: [alice, srvA]
        label: "offer (app's own format)"
        color: "#1c7ed6"
    ports: {alice:srvA: {text: "HTTPS or WebSocket", tone: info}}
  - caption: "Server A passes it to server B. The two providers must agree on a protocol between them, such as SIP or XMPP; WebRTC doesn't pick one."
    send:
      - path: [srvA, srvB, bob]
        label: "offer"
        color: "#1c7ed6"
    ports: {srvA:srvB: {text: "SIP or XMPP", tone: info}}
  - caption: "Bob's page hands the offer to his browser, which makes an answer. The answer goes back up the same high path."
    send:
      - path: [bob, srvB, srvA, alice]
        label: "answer"
        color: "#2b8a3e"
  - caption: "What you end with: the audio takes the low path, browser to browser, on the WebRTC protocols. The servers saw the offer and answer but carry none of the media."
    send:
      - {from: alice, to: bob, label: "SRTP audio", color: "#e8590c"}
      - {from: bob, to: alice, label: "SRTP audio", color: "#e8590c", at: 0.5}
    ports: {alice:bob: {text: "media path", tone: ok}, bob:alice: {text: "media path", tone: ok}}
```

## Asking for the microphone: `getUserMedia`

**The problem.** A page you opened from a link should not be able to listen to your room.

**The fix.** The W3C's Media Capture and Streams specification defines
`navigator.mediaDevices.getUserMedia()`. It "prompts the user for permission to use their Web cam or
other video or audio input". It is marked `[SecureContext]`, so it is there only on pages loaded
securely, such as over HTTPS.

RFC 8827 §6.2 states the same rule from the security side: implementations "MUST obtain explicit
user consent" before giving a page the camera or microphone, must support one-time and permanent
grants, and "MUST refuse all permissions grants for HTTP origins": pages loaded over plain Hypertext
Transfer Protocol (HTTP).

Once the concept is clear, the call itself is one line:

```text
const stream = await navigator.mediaDevices.getUserMedia({audio: true, video: false});
```

- `{audio: true, video: false}` is a `MediaStreamConstraints` dictionary: which kinds of media to ask
  for. `true` means any device of that kind; a dictionary instead of `true` asks for particular
  settings. If neither kind is asked for, the call fails with a `TypeError`.
- `await` waits for the answer. The call returns a promise, which resolves to a `MediaStream` with one
  audio track, or rejects with an error.

**The errors tell the page what happened** (§10.1). `NotAllowedError` means the user, or a policy,
said no. `NotFoundError` means there is no such device. `NotReadableError` means the device is
there but locked, for example by another program.

**Two more rules.** The permissions are named `"camera"` and `"microphone"`, and the Permissions
Policy default for both is `"self"`: a frame embedded from another site can't ask unless the page
allows it (§14). And the browser must show the user when a page gains access and when a device goes
live, keeping each new indication visible long enough to be noticed, at least 3 seconds (§15).

```show
title: "A calling page asks for the microphone"
text: "Alice clicks Call. Step through what the browser checks and asks before the page gets an audio track, and what the page sees if she says no."
simplifies: "The prompt is drawn as one question and one answer; device selection, remembered grants and the camera are left out."
stage:
  nodes:
    page: {at: [60, 130], kind: host, label: "calling page (JS)"}
    browser: {at: [280, 130], kind: server, label: "browser"}
    alice: {at: [500, 130], kind: operator, label: "alice"}
  links: [page-browser, browser-alice]
simulate:
  - caption: "The page calls getUserMedia({audio: true}). The browser first checks that the page is a secure context and that its permissions policy allows the microphone."
    send:
      - {from: page, to: browser, label: "getUserMedia({audio: true})", color: "#1c7ed6"}
    ports: {browser:page: {text: "HTTPS: secure context", tone: ok}}
  - caption: "The browser, not the page, asks Alice: implementations must obtain explicit user consent (RFC 8827 §6.2)."
    send:
      - {from: browser, to: alice, label: "allow microphone?", color: "#e8590c"}
  - caption: "Alice allows it. The promise resolves to a MediaStream with one live audio track, and the browser shows that the microphone is in use (Media Capture §15)."
    send:
      - {from: alice, to: browser, label: "allow", color: "#2b8a3e"}
      - {from: browser, to: page, label: "MediaStream (1 audio track)", color: "#2b8a3e", at: 0.5}
    ports: {browser:alice: {text: "mic in use", tone: warn}}
  - caption: "If she had blocked it, the promise would reject with NotAllowedError, and the page would get no audio at all."
    send:
      - {from: browser, to: page, label: "NotAllowedError", color: "#c92a2a"}
    ports: {page:browser: {text: "no track", tone: bad}}
  - caption: "What you end with: a page never touches a device without the user's yes, given to the browser. The track is what the next Part attaches to a call."
```

## `RTCPeerConnection`: the offer and the answer

**The object.** A page makes a call with an `RTCPeerConnection`. Its `RTCConfiguration` holds the
`iceServers` (the STUN and TURN servers to use), an `iceTransportPolicy` (`"all"`, or `"relay"` for
TURN only), a `bundlePolicy` (default `"balanced"`) and an `rtcpMuxPolicy`, whose only value is
`"require"` (W3C WebRTC §4.2).

The W3C's own example builds one like this:

```text
const pc = new RTCPeerConnection({
  iceServers: [
    {urls: 'stun:stun1.example.net'},
    {urls: ['turns:turn.example.org', 'turn:turn.example.net'], username: 'user', credential: 'myPassword'}
  ]
});
```

- `iceServers` is a list of `RTCIceServer` entries. Each has `urls`, one Uniform Resource Locator
  (URL) or a list of them: `stun:` for a STUN server, `turn:` for TURN, and `turns:` for TURN over
  Transport Layer Security (TLS).
- `username` and `credential` are the TURN login. STUN needs none, so its entry has only `urls`.
- Everything not given keeps its default: all candidate types, `"balanced"` bundling, rtcp-mux
  required.

The page then attaches the microphone track from the previous Part with `pc.addTrack(track, stream)`, so
the offer it creates next includes audio.

**The exchange.** JSEP's simple example (RFC 9429 §7.1) runs like this:

1. Alice's page adds her tracks (`addTrack`), calls `createOffer`, and applies the result with
   `setLocalDescription`.
2. It sends the offer "over its preferred signaling mechanism" to Bob's page.
3. Bob's page applies it with `setRemoteDescription`, adds his tracks, calls `createAnswer` and
   `setLocalDescription`, and sends the answer back.
4. Alice's page applies the answer with `setRemoteDescription`. Media flows.

The page never has to read the SDP; it only carries it. The browser keeps a signaling state:
`stable`, then `have-local-offer` after Alice sets her offer, and `stable` again when the answer is
applied (RFC 9429 §3.2).

**What the SDP looks like.** This is the audio part of the offer in RFC 9429 §7.1, trimmed:

```text
a=group:BUNDLE a1 v1                              <-- audio and video will share one transport
m=audio 10100 UDP/TLS/RTP/SAVPF 96 0 8 97 98      <-- secure RTP with feedback, keyed by DTLS
a=mid:a1                                          <-- this media section's name in the BUNDLE group
a=rtpmap:96 opus/48000/2                          <-- Opus first, then G.711 µ-law (0) and A-law (8)
a=rtpmap:0 PCMU/8000
a=rtpmap:8 PCMA/8000
a=rtpmap:97 telephone-event/8000                  <-- keypad digits as RTP events
a=ice-ufrag:ETEn                                  <-- ICE username fragment and password
a=ice-pwd:OtSK0WpNtpUjkY4+86js7ZQl
a=fingerprint:sha-256 19:E2:1C:3B:...:88:A2       <-- hash of the DTLS certificate (shortened)
a=setup:actpass                                   <-- either DTLS role; the answer picks
a=rtcp-mux                                        <-- RTCP on the RTP port
a=candidate:1 1 udp 2113929471 203.0.113.100 10100 typ host
a=end-of-candidates
```

Compared with a desk phone's `RTP/AVP` offer from `voip-reading-sdp-and-rtp`, almost every line is
new: the profile, ICE, the fingerprint, `BUNDLE` and rtcp-mux. Bob's answer says `a=setup:active`,
so Bob's browser starts the Datagram Transport Layer Security (DTLS) handshake: TLS adapted to
datagrams.

```show
title: "JSEP's simple example: offer and answer through the pages"
text: "Each browser is split into its page (JS) and its media engine (UA), as RFC 9429 draws it. Step through who calls what."
simplifies: "The web server is one party; the onicecandidate events and the ontrack events are folded into the steps. Trickle ICE is not used here: each side waits for all its candidates."
scene:
  type: ladder
  parties: [{aua: "alice's browser"}, {ajs: "alice's page"}, {web: "web server"}, {bjs: "bob's page"}, {bua: "bob's browser"}]
  from: "RFC 9429 §7.1, the simple example (call flow and offer-A1/answer-A1), trimmed"
simulate:
  - caption: "Alice's page adds her audio and video tracks, calls createOffer and applies the offer with setLocalDescription. Her browser gathers candidates; its state is now have-local-offer."
    send:
      - {from: ajs, to: aua, label: "createOffer, setLocal", color: "#1c7ed6"}
      - {from: aua, to: ajs, label: "offer-A1 + candidates", color: "#1c7ed6", at: 0.6}
    mark: {aua: "have-local-offer"}
  - caption: "The page sends offer-A1 over its signaling channel, through the web server, to Bob's page."
    send:
      - {from: ajs, to: web, label: "offer-A1", color: "#1c7ed6", pdu: {proto: SDP offer, m=audio: "10100 UDP/TLS/RTP/SAVPF 96 0 8 97 98", a=setup: actpass, a=group: "BUNDLE a1 v1"}}
      - {from: web, to: bjs, label: "offer-A1", color: "#1c7ed6", at: 0.6}
  - caption: "Bob's page applies it with setRemoteDescription. His browser reports Alice's two incoming tracks with ontrack events."
    send:
      - {from: bjs, to: bua, label: "setRemoteDescription", color: "#1c7ed6"}
    mark: {bua: "have-remote-offer"}
  - caption: "Bob accepts: his page adds his tracks, calls createAnswer and setLocalDescription. The answer chooses the active DTLS role."
    send:
      - {from: bjs, to: bua, label: "createAnswer, setLocal", color: "#2b8a3e"}
      - {from: bua, to: bjs, label: "answer-A1", color: "#2b8a3e", at: 0.6}
    mark: {bua: "stable"}
  - caption: "The answer goes back through the server, and Alice's page applies it with setRemoteDescription. Both browsers are stable."
    send:
      - {from: bjs, to: web, label: "answer-A1", color: "#2b8a3e", pdu: {proto: SDP answer, m=audio: "10200 UDP/TLS/RTP/SAVPF 96 0 8 97 98", a=setup: active}}
      - {from: web, to: ajs, label: "answer-A1", color: "#2b8a3e", at: 0.4}
      - {from: ajs, to: aua, label: "setRemoteDescription", color: "#2b8a3e", at: 0.8}
    mark: {aua: "stable"}
  - caption: "What you end with: the media flows browser to browser, never through the pages or the server. The pages only carried two blobs of SDP."
    send:
      - {from: bua, to: aua, label: "media, Bob to Alice", color: "#e8590c"}
      - {from: aua, to: bua, label: "media, Alice to Bob", color: "#e8590c", at: 0.5}
```

## Trickle ICE: candidates as they are found

**The problem.** In plain ICE, an offer lists every candidate: host addresses, the server-reflexive
address learned from STUN, the relay address from TURN. Gathering them takes time, the STUN and TURN
answers most of all, and the call waits for the slowest.

**The fix.** **Trickle ICE** (RFC 8838) lets ICE agents "begin connectivity checks while they are
still gathering candidates, by incrementally exchanging candidates over time instead of all at
once". Two modes:

- **Full trickle**, "the typical mode": the first offer may carry any number of candidates, "even
  zero".
- **Half trickle**: the caller gathers a full set before sending its offer, so an answerer that
  doesn't support trickle can still use it. It is mostly for when the other side's support can't
  be confirmed first (RFC 8838 §2).

**In JSEP.** The offer says `a=ice-options:trickle`. With no candidates yet, its media line carries
port `9` and `c=IN IP4 0.0.0.0`, placeholder values (RFC 9429 §5.2.1). Each new candidate reaches the
page as an `onicecandidate` event; the page sends it on, and the other page passes it to
`addIceCandidate`. A `null` candidate means gathering is finished, and the end can be signaled as
`a=end-of-candidates` (RFC 8838 §13, RFC 9429 §5.2.2).

The detailed example in RFC 9429 §7.2 trickles three candidates for Alice, one of each type:

| Candidate | Type | Address and port | Learned from |
|---|---|---|---|
| 1 | `host` | `203.0.113.100 10100` | her own interface |
| 2 | `srflx` | `198.51.100.100 11100` | a STUN answer (`raddr 203.0.113.100`) |
| 3 | `relay` | `192.0.2.100 12100` | a TURN allocation (`raddr 198.51.100.100`) |

Connectivity checks can start on the host pair before the relay candidate even exists.

**Reading the priorities.** The long number after `udp` is the candidate's priority. ICE builds it
as (2^24) × type preference + (2^8) × local preference + (256 − component), so the candidate's type
counts most (RFC 8445 §5.1.2.1). Here the host candidate scores 2113929471 and the relay only 255:
a type preference of 0 means "only be used as a last resort". When checks run, the agent picks the
highest-priority pair waiting (§6.1.4.2), so the direct path gets tried first and the relay waits.

```show
title: "Full trickle: the offer goes first, the candidates follow"
text: "Alice's offer leaves with no candidates at all. Step through the three candidates that follow it, as in RFC 9429's detailed example."
simplifies: "The web server relays every message and is drawn as one party; Bob's own three candidates, which trickle back the same way after his answer, are summed up in the last step."
scene:
  type: ladder
  parties: [{alice: "alice's browser"}, {web: "web server"}, {bob: "bob's browser"}]
  from: "RFC 9429 §7.2, the detailed example (offer-B1 and its three candidates), trimmed"
simulate:
  - caption: "Alice's offer leaves at once. It promises trickle and has no candidates: port 9 and 0.0.0.0 are placeholders (RFC 9429 §5.2.1)."
    send:
      - {from: alice, to: web, label: "offer-B1 (no candidates)", color: "#1c7ed6", pdu: {proto: SDP offer, a=ice-options: "trickle ice2", m=audio: "9 UDP/TLS/RTP/SAVPF 96 0 8 97 98", c=: "IN IP4 0.0.0.0"}}
      - {from: web, to: bob, label: "offer-B1", color: "#1c7ed6", at: 0.6}
  - caption: "Alice's browser finds its own interface address first: a host candidate. Her page sends it on as soon as onicecandidate fires."
    send:
      - {from: alice, to: web, label: "candidate 1: host", color: "#868e96", pdu: {proto: ICE candidate, mid: a1, priority: "2113929471", address: "udp 203.0.113.100 10100", type: host}}
      - {from: web, to: bob, label: "addIceCandidate", color: "#868e96", at: 0.6}
    mark: {bob: "checks can start"}
  - caption: "The STUN server answers: the NAT maps her to 198.51.100.100:11100. That server-reflexive candidate follows."
    send:
      - {from: alice, to: web, label: "candidate 2: srflx", color: "#868e96", pdu: {proto: ICE candidate, priority: "1845494015", address: "udp 198.51.100.100 11100", type: srflx, raddr: "203.0.113.100 rport 10100"}}
      - {from: web, to: bob, label: "addIceCandidate", color: "#868e96", at: 0.6}
  - caption: "Last, the TURN allocation: a relay address on the TURN server, with the lowest priority of the three."
    send:
      - {from: alice, to: web, label: "candidate 3: relay", color: "#868e96", pdu: {proto: ICE candidate, priority: "255", address: "udp 192.0.2.100 12100", type: relay, raddr: "198.51.100.100 rport 11100"}}
      - {from: web, to: bob, label: "addIceCandidate", color: "#868e96", at: 0.6}
  - caption: "What you end with: Bob had the offer before Alice had a single address, and could start checks on each pair as it arrived. His answer and his three candidates trickle back the same way."
    send:
      - {from: bob, to: web, label: "answer-B1, then 3 candidates", color: "#2b8a3e"}
      - {from: web, to: alice, label: "answer-B1, candidates", color: "#2b8a3e", at: 0.6}
```

## Security built in: consent, DTLS-SRTP and fingerprints

**Who is trusted.** RFC 8826 treats the browser as the trusted computing base. The page's scripts
run in a sandbox, and the site "is presumed malicious" when it starts ICE (§4.2.1). That changes what
must be protected.

**Consent to receive.** A page that could send packets anywhere could use your browser to attack
machines behind your firewall. So "traffic other than the consent handshake MUST NOT be sent" to an
address until it has agreed (RFC 8826 §4.2). The handshake is ICE: the STUN transaction IDs come from
the browser and are never shown to the script, and the ICE password is a per-session shared secret.
During the call the browser keeps asking, with the consent freshness checks of RFC 7675. If they fail
and no new path can be found, the session ends (RFC 8827 §4.4).

**Encryption is not optional.** RFC 8827 §6.5: "All media channels MUST be secured via SRTP" and
Secure RTCP, and media "MUST NOT be sent over plain (unencrypted) RTP or RTCP". The keys come from
Datagram TLS for SRTP (DTLS-SRTP): "DTLS-SRTP MUST be offered for every media channel", and
implementations "MUST NOT offer SDP security descriptions [RFC4568] or select it if offered". The
Security Descriptions (SDES) keying from `voip-reading-sip-security`, with the key in the SDP, is
ruled out.

Every implementation must support DTLS 1.2 with `TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256` and the
SRTP profile `SRTP_AES128_CM_HMAC_SHA1_80`. The page can never read the media keys.

**Why SDES was ruled out.** RFC 8826 gives the reason. It separates a calling service that is
attacked during a call from one that is honest during the call but compromised later and turned on
old recordings. Against the second it can protect, but only if the service never held the keys.

With SDES the calling service has the key. The RFC notes that web services routinely run extensive
logging and monitoring, so a traffic key that is part of any HTTP request "will be logged
somewhere", and a recorded call can be decrypted later. That is what makes "an automatic, public
key-based key exchange mechanism imperative for WebRTC", one that SHOULD give forward secrecy ([RFC
8826 §4.3.1](https://www.rfc-editor.org/rfc/rfc8826.html#section-4.3.1)).

The trade-off it admits: stopping a service that turns malicious during the call, by sitting in the
middle, is "extremely difficult" (§4.3).

**Fingerprints.** The offer carries `a=fingerprint`, a hash of the browser's certificate. By default
the browser makes a new key pair for every call (RFC 8827 §6.5). After ICE, the two browsers run a
DTLS handshake on the media path and export SRTP keys from it (RFC 8827 §4.3). The certificate shown
in the handshake "MUST match the fingerprint exchanged via the signaling path"; if it doesn't, the
endpoint "MUST tear down the media session immediately" (RFC 5763 §5).

**Identity.** The fingerprint is only as good as the signaling that carried it. RFC 8827 adds an
optional identity provider (IdP) that signs an assertion binding the caller's identity to the
fingerprints, so Bob's browser can check that the call is from Alice without trusting her calling
site.

**What the page may not do.** RFC 8827 §6.5 lists API rules that keep a hostile page in its sandbox.
The page must not get the negotiated keys. Unless the user sets up an external key pair, each origin
gets different key pairs, which "avoids creating a super-cookie" that could track a user across sites.

And the browser must offer an "inspector" that lets the user see the media's security. A page that
wants to hide the user's address from an unknown caller can also set `iceTransportPolicy: "relay"`:
then only TURN candidates are used, and the other side learns only the relay's address (W3C WebRTC
§4.2.3).

```show
title: "The fingerprint in the answer decides whose DTLS handshake is accepted"
text: "Alice and Bob exchanged fingerprints in their offer and answer. Step through the handshake, then what happens if a box on the media path answers in Bob's place."
simplifies: "The DTLS handshake is drawn as one message each way; its records, the ICE checks before it and the SRTP key export after it are left out. Mallory is an attacker on the media path who did not change the signaling; fingerprints are shortened."
stage:
  nodes:
    alice: {at: [40, 200], kind: host, label: "alice's browser"}
    web: {at: [260, 40], kind: server, label: "signaling server"}
    mallory: {at: [260, 200], kind: router, label: "mallory (on path)"}
    bob: {at: [480, 200], kind: host, label: "bob's browser"}
  links: [alice-web, web-bob, alice-mallory, mallory-bob]
simulate:
  - caption: "Over the signaling path, Alice's offer carries her fingerprint 19:E2:1C:… and Bob's answer carries his, 6B:8B:F0:… (RFC 9429 §7.1)."
    send:
      - path: [alice, web, bob]
        label: "offer, a=fingerprint 19:E2:1C…"
        color: "#1c7ed6"
      - path: [bob, web, alice]
        label: "answer, a=fingerprint 6B:8B:F0…"
        color: "#2b8a3e"
        at: 0.5
    ports: {alice:web: {text: "expects 6B:8B:F0…", tone: info}}
  - caption: "Bob answered a=setup:active, so his browser starts the DTLS handshake. The certificate it presents hashes to 6B:8B:F0…, the value in the answer."
    send:
      - path: [bob, mallory, alice]
        label: "DTLS: Bob's certificate"
        color: "#2b8a3e"
    ports: {alice:mallory: {text: "fingerprint matches", tone: ok}}
  - caption: "The handshake completes, and both sides export SRTP keys from it. Mallory forwards packets she can't read: the keys never crossed the signaling path."
    send:
      - path: [alice, mallory, bob]
        label: "SRTP audio"
        color: "#e8590c"
    ports: {mallory:alice: {text: "can't decrypt", tone: muted}}
  - caption: "Now suppose Mallory answers the handshake herself, with her own certificate. Its hash is not 6B:8B:F0…, so Alice's browser tears down the media session at once (RFC 5763 §5)."
    send:
      - {from: mallory, to: alice, label: "DTLS: Mallory's certificate", color: "#c92a2a"}
    ports: {alice:mallory: {text: "mismatch: torn down", tone: bad}}
  - caption: "What you end with: the signaling says which certificate to expect; the media path must prove it. To pretend to be Bob, Mallory would also have to change the answer on the signaling path, which an identity assertion would expose."
```

## One port for everything: ICE, TURN, `BUNDLE` and rtcp-mux

**The problem.** Historically, RTP and RTCP used two User Datagram Protocol (UDP) ports for each
session, one each (RFC 8834 §4.5). Audio plus video makes four NAT bindings to keep open and four
firewall holes, and a data channel makes more.

**The transports.** RFC 8835 §3.4 makes ICE mandatory, and "a full ICE implementation, not ICE-Lite".
TURN must be supported for NATs with endpoint-dependent mapping. So must TURN over the Transmission
Control Protocol (TCP) and over TLS, for firewalls that block all UDP, and ICE-TCP candidates. STUN
and TURN servers must be configurable by the browser and by the page.

**rtcp-mux** (RFC 5761) puts RTCP on the RTP port. The two can be told apart because an RTCP packet
type sits where RTP has its marker bit and payload type, so RTP payload types 64 to 95 "MUST NOT be
used" (§4). RFC 8834 §4.5 requires support. In the browser API, `rtcpMuxPolicy` has only `"require"`:
"If the remote endpoint is not capable of rtcp-mux, session negotiation will fail."

**`BUNDLE`** (RFC 9143, which obsoletes RFC 8843) is a word, not an acronym: an SDP grouping that
negotiates "a single transport (5-tuple)" for several media sections. `a=group:BUNDLE a1 v1` names
them by `a=mid`. In the §7.1 answer, audio and video both use port 10200. RTP packets carry the
section's name, the MID (media stream identification, RFC 5888), in a header extension (RFC 9143 §9.2, §15), so the
receiver knows which section each stream belongs to.

**Sorting one port.** STUN checks, the DTLS handshake and SRTP now all arrive on that one port. RFC
7983 sorts them by the packet's first byte: 0 to 3 STUN, 20 to 63 DTLS, 64 to 79 a TURN channel, 128
to 191 RTP or RTCP. With full muxing a call needs one ICE pair and "only one DTLS handshake" (RFC
8827 §4.3).

**One port, several priorities.** Muxing everything onto one 5-tuple would hide the media types from
a router's Quality of Service (QoS) rules, so RFC 8835 §3.1 assumes the browser can set the
Differentiated Services Code Point (DSCP) on each packet of the shared socket. It also assumes the
marks may be "zeroed or changed" on the way, since that is local network policy; see
`voip-reading-voice-quality-and-qos`.

```show
title: "One UDP port, four protocols, two media sections"
text: "Bob's answer put audio and video on port 10200. Step through the packets that arrive there and how each one is sorted."
simplifies: "First-byte ranges are RFC 7983's; each step names a range, not one exact byte value. The MID names come from the RFC 9429 §7.1 SDP; SSRCs and the RTCP details are left out."
scene:
  type: table
  refs: {"SRTP on port 10200": {section: "BUNDLE group"}}
  from: "RFC 7983 §7, Figure 3 (first-byte demultiplexing); RFC 9429 §7.1 SDP (a=mid a1, v1)"
tables:
  "port 10200: first byte":
    columns: [first byte, goes to]
    rows: [["0 to 3", STUN], ["20 to 63", DTLS], ["64 to 79", TURN channel], ["128 to 191", RTP or RTCP]]
  "BUNDLE group":
    columns: [mid, media]
    rows: [[a1, "audio (Opus)"], [v1, "video (VP8 or H.264)"]]
  "SRTP on port 10200":
    columns: [packet, section]
    rows: []
simulate:
  - caption: "First come ICE connectivity checks: STUN Binding requests. Their first byte is in 0 to 3, so they go to the ICE agent."
    mark: {"port 10200: first byte": {"0 to 3": ok}}
  - caption: "Next, Bob's browser sends a DTLS ClientHello on the same port. A DTLS record starts with a byte in 20 to 63: it goes to DTLS."
    mark: {"port 10200: first byte": {"0 to 3": null, "20 to 63": ok}}
  - caption: "After the handshake, SRTP audio arrives. RTP starts with version 2, a first byte in 128 to 191. Its header extension says MID a1: audio."
    mark: {"port 10200: first byte": {"20 to 63": null, "128 to 191": ok}, "BUNDLE group": {a1: ok}}
    tables: {"SRTP on port 10200": {set: [["audio packet, MID a1", a1]]}}
  - caption: "Video arrives on the same 5-tuple. Only its MID differs, v1, so it goes to the video section."
    mark: {"BUNDLE group": {a1: null, v1: ok}}
    tables: {"SRTP on port 10200": {set: [["video packet, MID v1", v1]]}}
  - caption: "What you end with: one ICE pair, one DTLS handshake, one port for audio, video and their RTCP. RTCP lands in 128 to 191 too, and its packet type tells it apart from RTP (RFC 5761 §4)."
    mark: {"BUNDLE group": {v1: null}}
```

## The codecs every browser has

**The problem.** Two browsers, or a browser and a PBX, must share at least one codec, or someone has
to transcode.

**Audio** (RFC 7874 §3). WebRTC endpoints "are REQUIRED to implement" **Opus** and G.711 in both its
pulse code modulation (PCM) forms: PCMA (PCM A-law) and PCMU (PCM mu-law, written µ-law). They must
also support:

- **comfort noise** (RFC 3389) for G.711 and any codec without its own. Opus has its own, so RFC 3389
  comfort noise with Opus is "NOT RECOMMENDED";
- **`telephone-event`** (RFC 4733) for keypad digits 0 to 9, `*`, `#` and A to D. Each event lasts 40
  to 8000 ms, 100 ms by default, with a gap of at least 30 ms, 70 ms by default. Endpoints "SHOULD
  suppress in-band" tones.

When an endpoint can handle audio sampled above 8 kHz, it is "RECOMMENDED that Opus be offered before
PCMA/PCMU", which is why the §7.1 offer lists `96 0 8`.

**Opus** (RFC 6716) "scales from low bitrate narrowband speech at 6 kbit/s to very high quality
stereo music at 510 kbit/s", and can change mode in mid-call without renegotiation. Its RTP
timestamp always counts at 48000 Hz, whatever the audio bandwidth (RFC 7587 §4.1), so its `rtpmap`
always says `opus/48000/2`.

**Why Opus has two engines inside.** RFC 6716 explains the design in its introduction. Opus has a
layer based on linear prediction and a layer based on a transform (the modified discrete cosine
transform). Linear prediction codes the low frequencies of speech more efficiently, while the
transform does better on music and on the higher frequencies of speech. With both available, the
codec covers a wider range than either alone, and can combine them for better quality.

One odd choice is also explained there: the normative definition of the codec is its C reference
decoder, not prose, because the decoder's integer arithmetic must be reproduced exactly, rounding
included ([RFC 6716 §1](https://www.rfc-editor.org/rfc/rfc6716.html#section-1)).

**Video** (RFC 7742 §5). Browsers "MUST implement the VP8 video codec" and "H.264 Constrained
Baseline". Both are in the §7.1 offer, as payload types 100 and 101.

**Why G.711 matters here.** A desk phone or a carrier trunk may have only G.711, and every browser
has it. RFC 7874 recommends offering other codecs too, "to maximize the possibility of establishing
the session without the need for audio transcoding". The answer then picks from what was offered,
as in `voip-reading-sdp-and-rtp`.

```show
title: "The same offer, answered by a browser and by a G.711-only PBX"
text: "Alice's browser sends JSEP's audio offer. Compare what another browser answers with what a PBX that allows only µ-law answers."
simplifies: "Only the audio lines are drawn. The PBX is assumed to accept the browser's security and transport (the last Part shows how); its single codec is a configuration choice, like Asterisk's allow= line."
stage:
  nodes:
    alice: {at: [60, 130], kind: host, label: "alice's browser"}
    bob: {at: [400, 40], kind: host, label: "bob's browser"}
    pbx: {at: [400, 220], kind: pbx, label: "PBX: µ-law only"}
  links: [alice-bob, alice-pbx]
simulate:
  - caption: "The offer lists Opus first, then µ-law and A-law, then telephone-event: every audio format RFC 7874 requires."
    send:
      - {from: alice, to: bob, label: "offer 96 0 8 97", color: "#1c7ed6", pdu: {proto: SDP offer, m=audio: "UDP/TLS/RTP/SAVPF 96 0 8 97 98", a=rtpmap 96: opus/48000/2, a=rtpmap 0: PCMU/8000, a=rtpmap 97: telephone-event/8000}}
  - caption: "Bob's browser has Opus too and keeps it first in its answer (RFC 9429 §7.1). The call uses Opus with a 48000 Hz RTP clock."
    send:
      - {from: bob, to: alice, label: "answer 96 0 8 97", color: "#2b8a3e"}
    ports: {alice:bob: {text: "Opus", tone: ok}}
  - caption: "The same offer reaches a PBX that allows only µ-law. Its answer keeps payload type 0 and the digits, and nothing else."
    send:
      - {from: alice, to: pbx, label: "offer 96 0 8 97", color: "#1c7ed6"}
      - {from: pbx, to: alice, label: "answer 0 97", color: "#2b8a3e", at: 0.5, pdu: {proto: SDP answer, m=audio: "0 97", a=rtpmap 0: PCMU/8000}}
    ports: {alice:pbx: {text: "G.711 µ-law", tone: ok}}
  - caption: "What you end with: no transcoding in either call, because the browser offered G.711 as well as Opus. Keypad digits travel as telephone-event in both."
```

## Data channels: SCTP inside DTLS

**What they are.** Besides audio and video, an `RTCPeerConnection` can carry data. RFC 8831 lists
uses such as text chat during a call, file transfer and game state. Data channels use the Stream
Control Transmission Protocol (SCTP), over DTLS, over ICE and UDP. They run "in parallel to the SRTP
media transports", and "all of them can eventually share a single UDP port number". In the SDP,
they are one media section: `m=application ... UDP/DTLS/SCTP webrtc-datachannel` with
`a=sctp-port:5000` (RFC 9429 §7.2).

**Why SCTP.** One SCTP association carries many streams, each a channel, and keeps message
boundaries. With the partial reliability extension (RFC 3758), each channel picks its delivery. It
can be reliable, or limited to a lifetime in milliseconds, or to a number of retransmissions. Zero
retransmissions with unordered delivery "provides a UDP-like service" (RFC 8831 §6.1). In the API you
set `maxRetransmits` or `maxPacketLifeTime`, never both; neither means a reliable channel (W3C WebRTC
§6.2).

**Opening a channel** (RFC 8832, the Data Channel Establishment Protocol). The opener picks a free
stream number and sends `DATA_CHANNEL_OPEN` (message type `0x03`), with the channel type, a
priority, the reliability parameter, a label and a protocol name. The other side answers
`DATA_CHANNEL_ACK` (`0x02`). The opener "MAY send user messages before the DATA_CHANNEL_ACK is
received". So that both sides never pick the same number, the DTLS client uses even stream
identifiers and the DTLS server odd ones (RFC 8832 §4).

```figure
type: header
title: "DATA_CHANNEL_OPEN (RFC 8832 §5.1)"
fields:
  - {name: Message Type, short: "Type", bits: 8, value: "0x03", about: "DATA_CHANNEL_OPEN; the reply, DATA_CHANNEL_ACK, is one byte, 0x02 (§5.2)"}
  - {name: Channel Type, short: "Chan", bits: 8, highlight: true, about: "0x00 reliable, 0x80 reliable unordered, 0x01/0x81 limited retransmissions, 0x02/0x82 limited lifetime; the unordered types have the 0x80 bit set"}
  - {name: Priority, bits: 16, about: "The channel's priority (RFC 8831)"}
  - {name: Reliability Parameter, short: "Reliability", bits: 32, about: "Number of retransmissions, or the lifetime in ms; 0 and ignored for a reliable channel"}
  - {name: Label Length, bits: 16, about: "Length of the label in bytes"}
  - {name: Protocol Length, bits: 16, about: "Length of the protocol name in bytes"}
  - {name: Label, bytes: var, about: "The channel's name, UTF-8; may be empty"}
  - {name: Protocol, bytes: var, about: "The subprotocol carried on the channel, UTF-8; may be empty"}
```

Each message's payload protocol identifier says what it holds: 50 for the establishment protocol
itself (RFC 8832 §8.1), 51 for a text string, 53 for binary data (RFC 8831 §6.6, §8).

**Closing and sharing.** A channel is closed by resetting its SCTP stream, with the stream
reconfiguration extension of RFC 6525, which "MUST be supported" (RFC 8831 §6.1). Message
interleaving (RFC 8260) "SHOULD be used", so that one large message, such as a file, does not hold up
the small ones on other channels behind it.

```show
title: "Alice opens an unordered, no-retransmit channel"
text: "Bob's answer said a=setup:active, so Bob's browser is the DTLS client and Alice's is the DTLS server. Step through Alice opening a channel for game positions."
simplifies: "The SCTP association is already up inside the DTLS connection; SCTP's own chunks and acknowledgments are left out. The label game and the message text are examples."
scene:
  type: ladder
  parties: [{alice: "alice (DTLS server)"}, {bob: "bob (DTLS client)"}]
  from: "RFC 8832 §4, §5.1, §5.2 (message formats and stream rule); RFC 8831 §8 (payload identifiers)"
simulate:
  - caption: "Alice's page calls createDataChannel('game', {ordered: false, maxRetransmits: 0}). As DTLS server she must use an odd stream, so her browser picks stream 1."
    mark: {alice: "odd streams: picks 1"}
  - caption: "Her browser sends DATA_CHANNEL_OPEN on stream 1, marked with payload identifier 50. Channel type 0x81 is partially reliable by retransmissions, unordered; the parameter 0 means no retransmissions."
    send:
      - {from: alice, to: bob, label: "DATA_CHANNEL_OPEN", color: "#1c7ed6", pdu: {proto: DCEP (RFC 8832), stream: "1", payload id: "50", Message Type: "0x03", Channel Type: "0x81 (rexmit, unordered)", Reliability: "0 retransmissions", Label: game}}
  - caption: "She doesn't wait for the ACK: RFC 8832 allows user messages right away. A text message goes out with payload identifier 51."
    send:
      - {from: alice, to: bob, label: "user message (text)", color: "#868e96", pdu: {proto: SCTP user message, stream: "1", payload id: "51 (WebRTC String)"}}
  - caption: "Bob's browser answers DATA_CHANNEL_ACK on its stream 1. The channel is open both ways, and Bob's page gets an ondatachannel event."
    send:
      - {from: bob, to: alice, label: "DATA_CHANNEL_ACK", color: "#2b8a3e", pdu: {proto: DCEP (RFC 8832), stream: "1", payload id: "50", Message Type: "0x02"}}
    mark: {bob: "channel 'game' open"}
  - caption: "What you end with: a UDP-like channel inside the call's encrypted DTLS connection, on the same port as the audio. A lost position update is simply never resent."
```

## Congestion control, in outline

**The problem.** An endpoint that sends more than the path can carry causes "high levels of network
packet loss or delay spikes", and the call's quality suffers (RFC 8834 §7). The capacity may be
shared with other traffic, even other flows of the same call.

**What the standards require.** RFC 8834 §7 calls congestion control "an essential part of the
WebRTC framework", and then admits there is "no standard congestion control algorithm" for
interactive media yet. So two rules apply:

- Endpoints "MUST implement the RTP circuit breaker" of RFC 8083. It stops a flow when congestion is
  extreme, which is why it "cannot be considered a substitute for congestion control".
- They must also run a congestion control algorithm, which "will have to be proprietary" until one
  is standardized. Bandwidth limits signaled in SDP, such as `b=AS:`, "MUST be followed".

**The feedback it runs on.** A sender can only adapt to what the receiver tells it. RFC 8888 defines
an RTCP feedback message (packet type 205, format 11) that reports, per RTP packet, whether it
arrived, its arrival time, and its Explicit Congestion Notification (ECN) mark. It is negotiated with
`a=rtcp-fb:* ack ccfb`. Once per video frame is usually the upper bound before the overhead is too
much; some algorithms work with feedback every 50 to 200 ms (§4).

Each signal means something different. A missing sequence number is a loss, which "many congestion
control algorithms" treat as congestion. Arrival times that drift later show a queue building, a
signal "some" algorithms use. An ECN mark of Congestion Experienced means a router on an ECN-capable
path marked the packet instead of dropping it (RFC 8888 §3). Timing is delicate: the sender
records each send time "at the last opportunity" before the packet leaves, and the receiver each
arrival time "at the earliest available opportunity".

**transport-cc is a draft.** An older design you will see in SDP is
`draft-holmer-rmcat-transport-wide-cc-extensions`, an individual Internet-Draft from October 2015.
It expired in April 2016 and is not an RFC. It numbers every packet on the transport in an RTP
header extension, and the receiver just reports arrival times, "keeping the receiver dumb".

The §7.1 video offer also asks for older RTCP feedback: `nack` to request a lost packet again (RFC
4585), `nack pli` to report a lost picture (RFC 4585) and `ccm fir` to ask for a full new frame (RFC
5104).

```show
title: "Feedback tells the sender to slow down before packets drop"
text: "Alice sends video to Bob through a router whose queue starts to fill. Step through what the feedback carries and what the sender does with it."
simplifies: "The router is one bottleneck queue. The sender's algorithm is not standardized (RFC 8834 §7), so the reaction is drawn only as 'lower the rate'; no rates or times are shown."
stage:
  nodes:
    alice: {at: [40, 130], kind: host, label: "alice (sender)"}
    r1: {at: [260, 130], kind: router, label: "bottleneck router"}
    bob: {at: [480, 130], kind: host, label: "bob (receiver)"}
  links: [alice-r1, r1-bob]
simulate:
  - caption: "Alice's video flows through r1, and its queue begins to fill. Packets still arrive, but each one a little later than the last."
    send:
      - path: [alice, r1, bob]
        label: "SRTP video"
        color: "#e8590c"
    ports: {r1:alice: {text: "queue growing", tone: warn}}
  - caption: "Bob's browser sends RTCP congestion feedback: for each packet, received or not, its arrival time and its ECN mark (RFC 8888)."
    send:
      - path: [bob, r1, alice]
        label: "RTCP ccfb"
        color: "#1c7ed6"
        pdu: {proto: RTCP (RFC 8888), PT: "205", FMT: "11", per packet: "received, arrival time, ECN"}
  - caption: "From the growing gap between send and arrival times, Alice's algorithm sees the queue before any packet is lost, and lowers her video rate."
    ports: {alice:r1: {text: "lower the rate", tone: info}}
  - caption: "The queue drains. Had the sender ignored the feedback until congestion was extreme, the RTP circuit breaker would have stopped the flow instead (RFC 8083)."
    send:
      - path: [alice, r1, bob]
        label: "SRTP video, lower rate"
        color: "#e8590c"
    ports: {r1:alice: {text: "queue drains", tone: ok}}
  - caption: "What you end with: the receiver measures, the sender decides. That split is why one feedback format can serve different, unstandardized algorithms."
```

## From a browser to a PBX: SIP over WebSocket and media gateways

**The problem.** A SIP PBX speaks SIP over UDP, TCP or TLS. A page can't open a raw socket; it can
open a WebSocket. And the PBX's desk phones may send plain RTP, which a browser will never accept.

**Signaling: RFC 7118.** It defines a WebSocket subprotocol, `sip`, as "a reliable transport" for
SIP. The page opens a WebSocket over TLS, asking `Sec-WebSocket-Protocol: sip`. The server answers
`101 Switching Protocols`, and the page sends SIP messages on it with `Via: SIP/2.0/WSS`. A SIP
Uniform Resource Identifier (URI) for it uses `;transport=ws`, on port 80 for `sip:` and 443 for
`sips:` by default. A browser can't learn its own address, so RFC 7118's example writes a random
`.invalid` host in `Via` and `Contact` (§8.1). Its guidelines use SIP Outbound (RFC 5626) and Path
to route requests back down the same connection (Appendix B).

**Media.** RFC 8825 §7 promises that a SIP device with ICE and "appropriate RTP/SDP mechanisms,
codecs, and security mechanisms" can be reached "without using a media gateway". A device without
them needs one.

**Asterisk** does both jobs itself. Its tutorial (Asterisk 15.5 or newer) loads `res_http_websocket`
and `res_pjsip_transport_websocket`, turns on the TLS server in `http.conf`, and adds a WebSocket
transport and an endpoint to `pjsip.conf`:

```text
; http.conf
[general]
enabled=yes
tlsenable=yes                 ; browsers in practice want a TLS WebSocket
tlsbindaddr=0.0.0.0:8089      ; the page connects to wss://pbx:8089/ws

; pjsip.conf
[transport-wss]
type=transport
protocol=wss                  ; SIP over secure WebSocket (RFC 7118)

[webrtc_client]
type=endpoint
webrtc=yes                    ; = use_avpf, media_encryption=dtls, dtls_verify=fingerprint,
                              ;   dtls_setup=actpass, ice_support, rtcp_mux, and more
dtls_auto_generate_cert=yes   ; make the certificate whose hash goes in a=fingerprint
allow=opus,ulaw               ; Opus, then G.711 µ-law
```

**Kamailio** is a SIP proxy. Its `websocket` module serves SIP over `ws` and `wss`: an `xhttp` route
checks the HTTP `GET` (host, and the `Origin` header for the page's site) and calls
`ws_handle_handshake()`. Because of the `.invalid` addresses, its documentation routes with Outbound
and Path, or with `nathelper`'s `add_contact_alias()`.

For media, the `rtpengine` module "enables media streams to be proxied" through the Sipwise
rtpengine relay. Its flags choose what each side is offered: `RTP/AVP` or `UDP/TLS/RTP/SAVPF` for
the profile, `ICE=remove` or `ICE=force`, `DTLS=off`, and `rtcp-mux-demux` to accept rtcp-mux from
one side without offering it to the other.

**Putting it together.** A browser call to an office PBX then takes these steps:

1. The user opens the calling page over HTTPS, and the page asks for the microphone.
2. The page opens `wss://` to the PBX or proxy, with `Sec-WebSocket-Protocol: sip`, and sends a SIP
   `REGISTER` over it, so the PBX can reach the browser on that connection.
3. The page creates an `RTCPeerConnection` and puts its offer, with ICE, a fingerprint, `BUNDLE` and
   rtcp-mux, into the body of a SIP `INVITE`.
4. Asterisk, or rtpengine for Kamailio, answers with its own fingerprint and candidates. ICE checks,
   one DTLS handshake and SRTP follow on one port.
5. Toward a desk phone or trunk that can't do WebRTC, the PBX or relay sends plain RTP, with G.711
   if that is all the far end has.

The only new protocol is the WebSocket hop. Everything else is SIP, SDP and RTP, with the secure
options made mandatory.

```show
title: "A browser calls a desk phone through Kamailio and rtpengine"
text: "Alice's browser registered over a secure WebSocket. Her call goes to a desk phone that speaks plain SIP and RTP. Step through what each box translates."
simplifies: "Authentication, provisional responses and the ACK are left out; the rtpengine control protocol is drawn as one message each way. The .invalid name is RFC 7118's example."
stage:
  nodes:
    alice: {at: [40, 60], kind: host, label: "alice's browser"}
    kam: {at: [280, 60], kind: server, label: "Kamailio (WSS, UDP)"}
    rtpe: {at: [280, 220], kind: gateway, label: "rtpengine"}
    phone: {at: [520, 60], kind: phone, label: "desk phone"}
  links: [alice-kam, kam-phone, kam-rtpe, alice-rtpe, rtpe-phone]
simulate:
  - caption: "The page opened wss:// to Kamailio: an HTTP GET with Upgrade: websocket and Sec-WebSocket-Protocol: sip, answered 101. Its INVITE comes down that connection."
    send:
      - path: [alice, kam]
        label: "INVITE over WSS"
        color: "#1c7ed6"
        pdu: {proto: SIP over WebSocket, Via: "SIP/2.0/WSS df7jal23ls0d.invalid", m=audio: UDP/TLS/RTP/SAVPF, a=: "ice, fingerprint, rtcp-mux"}
    ports: {kam:alice: {text: "ws_handle_handshake", tone: ok}}
  - caption: "Kamailio hands the SDP to rtpengine with flags for the phone's side: plain RTP/AVP, ICE=remove, DTLS=off, rtcp-mux-demux."
    send:
      - {from: kam, to: rtpe, label: "offer: RTP/AVP ICE=remove", color: "#868e96"}
      - {from: rtpe, to: kam, label: "rewritten SDP", color: "#868e96", at: 0.5}
  - caption: "The phone gets an ordinary SIP-over-UDP INVITE whose SDP offers RTP/AVP at rtpengine's address: no ICE, no fingerprint, separate RTCP."
    send:
      - path: [kam, phone]
        label: "INVITE over UDP, RTP/AVP"
        color: "#1c7ed6"
        pdu: {proto: SIP over UDP, m=audio: "RTP/AVP", c=: "rtpengine's address"}
    ports: {phone:kam: {text: "plain SIP and RTP", tone: info}}
  - caption: "The phone answers. Kamailio asks rtpengine to rewrite the answer the other way (flags such as UDP/TLS/RTP/SAVPF and ICE=force), so the browser sees a WebRTC answer with ICE and a fingerprint."
    send:
      - path: [phone, kam]
        label: "200 OK, RTP/AVP"
        color: "#2b8a3e"
      - path: [kam, alice]
        label: "200 OK, UDP/TLS/RTP/SAVPF"
        color: "#2b8a3e"
        at: 0.5
  - caption: "What you end with: two media legs. Browser to rtpengine is ICE, DTLS-SRTP and rtcp-mux; rtpengine to phone is plain RTP. Kamailio only rewrote signaling."
    send:
      - {from: alice, to: rtpe, label: "DTLS-SRTP", color: "#e8590c"}
      - {from: rtpe, to: phone, label: "RTP", color: "#e8590c", at: 0.5}
    ports: {rtpe:alice: {text: "encrypted leg", tone: ok}, rtpe:phone: {text: "plain leg", tone: warn}}
```

```quiz
question: "Why does WebRTC not define how the offer gets from one browser to the other?"
choices:
  - text: "JSEP deliberately leaves the signaling plane to the application, so each application can use SIP, XMPP or its own protocol; only the session description must be exchanged"
    correct: true
    why: "RFC 9429 §1.1: call setup focuses on the media plane, 'leaving signaling-plane behavior up to the application', because different applications prefer different protocols. RFC 8825 §3 puts the choice outside the suite."
  - text: "Because browsers send the offer directly to each other over the media path"
    why: "The media path carries media. The offer goes over the signaling path through the servers (RFC 8825 §3, Figure 2); the page sends it with its own chosen mechanism."
  - text: "Because WebRTC always uses SIP, which already has offer/answer"
    why: "SIP over WebSocket (RFC 7118) is one option among several. RFC 8825 says either a standards-based or a proprietary protocol can be used between browser and server."
```

```quiz
question: "A PBX answers a browser's offer with an SDP that keys SRTP with an a=crypto line (SDES) and has no fingerprint. What happens?"
choices:
  - text: "The browser can't use it: WebRTC implementations must not select SDP security descriptions, and every media channel must use DTLS-SRTP"
    correct: true
    why: "RFC 8827 §6.5: implementations 'MUST NOT offer SDP security descriptions [RFC4568] or select it if offered', and 'DTLS-SRTP MUST be offered for every media channel'. JSEP also says a missing a=fingerprint 'will lead to negotiation failure' (RFC 9429 §5.1.2)."
  - text: "The browser accepts SDES because the key is protected by the TLS WebSocket"
    why: "No transport protection makes SDES acceptable in WebRTC: RFC 8827 §6.5 forbids selecting it."
  - text: "The call falls back to plain RTP"
    why: "Media 'MUST NOT be sent over plain (unencrypted) RTP or RTCP' (RFC 8827 §6.5)."
```

```quiz
question: "Alice's browser sees a DTLS certificate whose hash differs from the a=fingerprint in Bob's answer. What must it do?"
choices:
  - text: "Tear down the media session at once"
    correct: true
    why: "RFC 5763 §5: the certificate in the DTLS handshake 'MUST match the fingerprint exchanged via the signaling path', and if it doesn't, the endpoint 'MUST tear down the media session immediately'."
  - text: "Ask the page's JavaScript whether to continue"
    why: "The fingerprint check is the browser's; the page can't even read the keying material (RFC 8827 §6.5)."
  - text: "Continue, since ICE has already confirmed consent"
    why: "ICE consent proves the address wants the traffic (RFC 8826 §4.2). It doesn't prove who holds the DTLS key; the fingerprint does."
```

```quiz
question: "A desk phone supports only plain RTP/AVP with separate RTCP and no ICE. Which pieces let a browser call it?"
choices:
  - text: "A SIP-over-WebSocket server for the signaling and a media gateway, such as rtpengine driven by Kamailio or Asterisk itself, that speaks ICE and DTLS-SRTP to the browser and plain RTP to the phone"
    correct: true
    why: "RFC 8825 §7 avoids a media gateway only when the SIP device supports ICE and the WebRTC RTP and security mechanisms. Kamailio's rtpengine flags (RTP/AVP, ICE=remove, DTLS=off, rtcp-mux-demux) and Asterisk's webrtc=yes endpoint do the translation."
  - text: "Only a SIP-over-WebSocket server; the browser can then send plain RTP to the phone"
    why: "A browser never sends plain RTP (RFC 8827 §6.5), and it requires rtcp-mux (W3C rtcpMuxPolicy 'require')."
  - text: "A TURN server, which converts SRTP into RTP"
    why: "TURN relays packets as they are (RFC 8656); it doesn't decrypt or change the RTP profile."
```

## Background

**WebRTC, 2011 to 2021.** On 31 May 2011 Harald Alvestrand, speaking for Google, told the W3C's
WebRTC mailing list that Google had released WebRTC as an open source package for real-time voice
and video on the web, to be built into Chrome, as a first step toward "making audio and video
available in all browsers, through a uniform standard set of APIs" ([Alvestrand,
2011](https://lists.w3.org/Archives/Public/public-webrtc/2011May/0022.html)). The W3C's first
Working Draft followed on 27 October 2011, edited by Adam Bergkvist (Ericsson), Daniel C. Burnett
(Voxeo), Cullen Jennings (Cisco) and Anant Narayanan (Mozilla) ([W3C,
2011](https://www.w3.org/TR/2011/WD-webrtc-20111027/)).

On 26 January 2021 the W3C and the IETF announced WebRTC as a W3C Recommendation and a set of IETF
standards. Their stated gain: a call became a built-in capability of the browser, "eliminating the
need to install plugins or download separate applications" ([W3C press release,
2021](https://www.w3.org/press-releases/2021/webrtc-rec/)).

**JSEP, 2024.** RFC 9429 (April 2024) obsoletes the first JSEP specification, RFC 8829 ([RFC
9429](https://www.rfc-editor.org/rfc/rfc9429.html)).

**Authors.** Eric Rescorla wrote RFC 8826, published in January 2021 ([RFC
8826](https://www.rfc-editor.org/rfc/rfc8826.html)). Jean-Marc Valin and Timothy B. Terriberry of
Mozilla and Koen Vos of Skype wrote the Opus specification, RFC 6716, published in September 2012
([RFC 6716](https://www.rfc-editor.org/rfc/rfc6716.html)).

## Summary

- WebRTC gives a web page a media engine but no signaling protocol. The page itself carries the
  offer and answer to the other side.
- The browser, not the page, asks for the microphone, and only a page loaded securely may ask.
- With trickle ICE the offer leaves at once and candidates follow as they are found, so the call
  does not wait for the slowest one.
- All media must use SRTP with keys from a DTLS handshake. Plain RTP and keys in the SDP are both
  forbidden.
- The fingerprint in the SDP says which certificate to expect. A certificate that does not match
  ends the media session.
- Bundling and rtcp-mux put audio, video and their reports on one port. The first byte of each
  packet tells the protocols apart.
- Every browser has Opus and G.711, so a call to a G.711-only phone needs no transcoding.
- To reach a PBX, the page sends SIP over a WebSocket. If the far phone cannot do ICE and DTLS-SRTP,
  a media gateway translates.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| WebRTC | the protocols and browser API for voice, video and data between browsers | A media engine with no signaling protocol |
| JSEP | the rules for how a page uses the offer and answer | A media engine with no signaling protocol |
| Peer connection | the browser object that holds one call: tracks, candidates and state | RTCPeerConnection: the offer and the answer |
| Trickle ICE | sending candidates one by one while others are still being found | Trickle ICE |
| Consent | the address's agreement to receive traffic, proved by ICE checks | Security built in |
| Fingerprint | the hash of a browser's certificate, carried in the SDP | Security built in |
| Bundling | an SDP group whose media sections share one transport | One port for everything |
| MID | the name that ties a packet to its media section | One port for everything |
| rtcp-mux | RTP and RTCP on the same port | One port for everything |
| Data channel | an SCTP stream inside the call's DTLS connection, for data | Data channels |
| SIP over WebSocket | SIP messages carried on a WebSocket opened by the page | From a browser to a PBX |
| Media gateway | a box that translates between WebRTC media and plain RTP | From a browser to a PBX |

## Check your understanding

1. In RFC 8825's trapezoid, which path must follow the WebRTC protocols exactly, and which may the
   servers change?
   <details class="deeper"><summary>Answer</summary>
   The media path, browser to browser, must follow the WebRTC protocols. The signaling path goes
   through the servers, which "can modify, translate, or manipulate the signals as needed".
   </details>
2. A page calls `getUserMedia({audio: true})` from a plain `http://` page. Why does it fail?
   <details class="deeper"><summary>Answer</summary>
   `mediaDevices` is exposed only in a secure context, and RFC 8827 §6.2 says implementations "MUST
   refuse all permissions grants for HTTP origins".
   </details>
3. Alice's trickle ICE offer says port `9` and `c=IN IP4 0.0.0.0`. Is her browser broken?
   <details class="deeper"><summary>Answer</summary>
   No. With no candidates gathered yet, JSEP puts those placeholder values in the offer (RFC 9429
   §5.2.1). Her real candidates follow as separate messages, and Bob passes each to
   `addIceCandidate`.
   </details>
4. Why can RTP and RTCP share one port, and what does that forbid?
   <details class="deeper"><summary>Answer</summary>
   The RTCP packet type sits where RTP has its marker bit and payload type, so the two can be told
   apart if no RTP payload type collides with an RTCP type. RTP payload types 64 to 95 must not be
   used (RFC 5761 §4).
   </details>
5. In a `BUNDLE` group, audio and video arrive on the same 5-tuple. How does the receiver tell them
   apart?
   <details class="deeper"><summary>Answer</summary>
   By the MID, the section name from `a=mid`, carried in an RTP header extension or an RTCP SDES item
   and mapped to the stream's synchronization source (SSRC) (RFC 9143 §9.2, §15).
   </details>

## Where you'll see this

- `voip-reading-sdp-and-rtp`: the offer/answer model and the RTP and RTCP headers that WebRTC reuses
  inside SRTP.
- `voip-reading-nat-traversal`: host, server-reflexive and relay candidates, STUN, TURN and ICE, which
  WebRTC makes mandatory and trickles.
- `voip-reading-sip-security`: SRTP, SDES and DTLS-SRTP; WebRTC allows only DTLS-SRTP.
- `voip-reading-sip-fundamentals`: SIP transports and `Via`, which RFC 7118 extends with `WS` and
  `WSS`.
- `voip-sip-proxy-kamailio`: the proxy whose `websocket` and `rtpengine` modules connect browsers to
  SIP phones.

## Reference

- [RFC 8825](https://www.rfc-editor.org/rfc/rfc8825.html): Overview: Real-Time Protocols for Browser-Based Applications (the trapezoid §3; connection management and gateways §7)
- [RFC 9429](https://www.rfc-editor.org/rfc/rfc9429.html): JavaScript Session Establishment Protocol (JSEP), obsoletes [RFC 8829](https://www.rfc-editor.org/rfc/rfc8829.html) (design §1.1; state machine §3.2; profiles §5.1.2; offers §5.2.1, §5.2.2; examples §7.1, §7.2)
- [RFC 8838](https://www.rfc-editor.org/rfc/rfc8838.html): Trickle ICE (full and half trickle §2; end-of-candidates §13)
- [RFC 8826](https://www.rfc-editor.org/rfc/rfc8826.html): Security Considerations for WebRTC, E. Rescorla, January 2021 (browser as trusted base; consent §4.2; retrospective versus during-call attack §4.3; why SDES keys get logged and a public-key exchange is imperative §4.3.1)
- [RFC 8827](https://www.rfc-editor.org/rfc/rfc8827.html): WebRTC Security Architecture (call walkthrough §4; identity §5; device permissions §6.2; communications security §6.5)
- [RFC 5763](https://www.rfc-editor.org/rfc/rfc5763.html): Framework for Establishing an SRTP Security Context Using DTLS (fingerprint match §5)
- [RFC 7675](https://www.rfc-editor.org/rfc/rfc7675.html): STUN Usage for Consent Freshness
- [RFC 8835](https://www.rfc-editor.org/rfc/rfc8835.html): Transports for WebRTC (ICE, TURN, ICE-TCP §3.4; DTLS-SRTP and SCTP §3.5)
- [RFC 8834](https://www.rfc-editor.org/rfc/rfc8834.html): Media Transport and Use of RTP in WebRTC (rtcp-mux §4.5; congestion control and circuit breaker §7)
- [RFC 9143](https://www.rfc-editor.org/rfc/rfc9143.html): Negotiating Media Multiplexing Using SDP (BUNDLE), obsoletes RFC 8843 (§9.2, §15)
- [RFC 5888](https://www.rfc-editor.org/rfc/rfc5888.html): The SDP Grouping Framework (the `mid` attribute, media stream identification §4)
- [RFC 8445](https://www.rfc-editor.org/rfc/rfc8445.html): Interactive Connectivity Establishment (ICE) (priority formula §5.1.2.1; type preferences §5.1.2.2; check order §6.1.4.2)
- [RFC 5761](https://www.rfc-editor.org/rfc/rfc5761.html): Multiplexing RTP Data and Control Packets on a Single Port (§4)
- [RFC 7983](https://www.rfc-editor.org/rfc/rfc7983.html): Multiplexing Scheme Updates for DTLS-SRTP (first-byte demultiplexing §7)
- [RFC 7874](https://www.rfc-editor.org/rfc/rfc7874.html): WebRTC Audio Codec and Processing Requirements (§3)
- [RFC 6716](https://www.rfc-editor.org/rfc/rfc6716.html): Definition of the Opus Audio Codec, J.-M. Valin, K. Vos and T. Terriberry, September 2012 (Abstract, §2; §1 why two layers and why the reference code is normative)
- [RFC 7587](https://www.rfc-editor.org/rfc/rfc7587.html): RTP Payload Format for the Opus Speech and Audio Codec (§4.1)
- [RFC 7742](https://www.rfc-editor.org/rfc/rfc7742.html): WebRTC Video Processing and Codec Requirements (§5)
- [RFC 8831](https://www.rfc-editor.org/rfc/rfc8831.html): WebRTC Data Channels (use cases §3; SCTP §6.1; payload identifiers §6.6, §8)
- [RFC 8832](https://www.rfc-editor.org/rfc/rfc8832.html): WebRTC Data Channel Establishment Protocol (§4, §5, §8.1)
- [RFC 8888](https://www.rfc-editor.org/rfc/rfc8888.html): RTP Control Protocol (RTCP) Feedback for Congestion Control (§3, §4)
- [draft-holmer-rmcat-transport-wide-cc-extensions-01](https://datatracker.ietf.org/doc/html/draft-holmer-rmcat-transport-wide-cc-extensions-01): RTP Extensions for Transport-wide Congestion Control (expired Internet-Draft, October 2015)
- [RFC 4585](https://www.rfc-editor.org/rfc/rfc4585.html): Extended RTP Profile for RTCP-Based Feedback (Generic NACK §6.2.1, PLI §6.3.1)
- [RFC 5104](https://www.rfc-editor.org/rfc/rfc5104.html): Codec Control Messages in the RTP Audio-Visual Profile with Feedback (Full Intra Request §3.5.1)
- [RFC 7118](https://www.rfc-editor.org/rfc/rfc7118.html): The WebSocket Protocol as a Transport for SIP (§5; example §8.1; Outbound and Path, Appendix B)
- H. Alvestrand, ["Google release of WebRTC source code"](https://lists.w3.org/Archives/Public/public-webrtc/2011May/0022.html), public-webrtc@w3.org, 31 May 2011: the open source release, to be integrated in Chrome, toward a uniform standard set of APIs (Background)
- [WebRTC 1.0: Real-time Communication Between Browsers, W3C Working Draft 27 October 2011](https://www.w3.org/TR/2011/WD-webrtc-20111027/): the first draft and its editors (Background)
- W3C and IETF, ["Web Real-Time Communications (WebRTC) transforms the communications landscape"](https://www.w3.org/press-releases/2021/webrtc-rec/), press release, 26 January 2021: W3C Recommendation and IETF standards, no plugins or separate applications (Background)
- [W3C WebRTC: Real-Time Communication in Browsers](https://www.w3.org/TR/webrtc/) (Recommendation, 13 March 2025: RTCConfiguration §4.2, data channels §6)
- [W3C Media Capture and Streams](https://www.w3.org/TR/mediacapture-streams/) (getUserMedia §10.1, permissions §13, permissions policy §14, privacy indicators §15)
- [Asterisk: Configuring Asterisk for WebRTC Clients](https://docs.asterisk.org/Configuration/WebRTC/Configuring-Asterisk-for-WebRTC-Clients/)
- [Kamailio websocket module](https://www.kamailio.org/docs/modules/stable/modules/websocket.html)
- [Kamailio rtpengine module](https://www.kamailio.org/docs/modules/stable/modules/rtpengine.html)
