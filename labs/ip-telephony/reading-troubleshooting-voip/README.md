# Troubleshooting VoIP: from symptom to packet capture and ladder diagram

## Introduction

**The problem.** Every Internet Protocol (IP) telephony problem sounds dramatic to the caller: "phones won't
register", "I can't hear them", or "every call hangs up after half a minute". Yet almost every
Voice over IP (VoIP) fault leaves a clear fingerprint in a packet capture.

Because **Session Initiation Protocol (SIP)** messages are plain text and **Real-time Transport
Protocol (RTP)** packets carry sequence numbers and timestamps, you never have to guess. You can
work bottom-up from network reachability to audio quality—or jump straight from the caller's
symptom to the exact check that isolates it. This lesson walks through:

- a five-layer method and symptom flowchart from complaint to root cause;
- a checklist that works every ticket the same way;
- the classic failure signatures, each with a worked method: no registration, no ring (404 and 488),
  one-way audio, the 32-second drop, and the 15-minute drop;
- how to read SIP in `tcpdump`, `sngrep` and Wireshark, and media quality in RTP Control Protocol (RTCP) reports and RTCP Extended Reports (RTCP-XR);
- how to read **ladder diagrams** (time-ordered SIP call flows grouped by `Call-ID`) with `sngrep`,
  Wireshark, and `sipp`.

**Where it came from.** The module's first reading, `voip-reading-voice-over-ip-basics`, tells how
voice came to ride in packets, and each later reading added one more part of a call: SIP signaling,
the Session Description Protocol (SDP) and RTP media, Network Address Translation (NAT)
traversal, Quality of Service (QoS), trunks and security. Troubleshooting has
no origin story of its own. It is the same parts read backward, from a symptom to the one that broke,
and some fixes carry a history of their own: the session timer behind the 15-minute drop is one,
told in Symptom 5.

**Where this lesson fits.** It is the eleventh reading of the IP telephony module, after
`voip-reading-webrtc` and before `voip-reading-mobile-voice`. The hands-on practice is
`voip-troubleshooting` and `voip-troubleshooting-2`.

## Before you start

This lesson uses everything before it in the module. You will need:

- from the SIP fundamentals and SIP call flow readings: registration, status codes, Contact,
  Record-Route, the ACK and the timers T1 and T2;
- from the SDP and RTP reading: the connection and media lines of an SDP body, and the RTP sequence
  number and timestamp;
- from the NAT traversal reading: mappings, the private address inside the SDP, and symmetric RTP;
- from the voice quality reading: jitter, the jitter buffer, loss and MOS.

## A method: from symptom to root cause

**The problem.** Opening a 50,000-packet capture without a plan makes it easy to blame Quality of
Service (QoS) for a Network Address Translation (NAT) bug, or blame the carrier for a local Private
Branch Exchange (PBX) dial-plan error.

**The fix.** Check the five layers from the ground up—or follow the symptom straight to the layer
that owns it:

```figure
type: stack
title: "The five-layer VoIP troubleshooting stack"
note: "Always confirm lower layers before debugging higher ones; separate signaling faults from media faults."
layers:
  - {name: "5. RTP Media & QoS", note: "Both directions flowing? Jitter, loss, DSCP EF, codec playback"}
  - {name: "4. SDP Negotiation", note: "c= public/routable? m=audio port open? Common codec & DTMF?"}
  - {name: "3. SIP Signaling", note: "Response codes (401/403/404/488/503), Contact, Record-Route, ACK"}
  - {name: "2. Transport & NAT", note: "UDP/TCP/TLS 5060/5061 open? rport/received? SIP ALG disabled?"}
  - {name: "1. IP & DNS", note: "Routing, MTU, RFC 3263 NAPTR/SRV/A resolution"}
```

```mermaid
flowchart TD
  S["Caller symptom"] --> Q1{"Does phone<br/>register?"}
  Q1 -- "No" --> R1["Check DNS/UDP 5060-5061,<br/>401/403 auth, fail2ban"]
  Q1 -- "Yes" --> Q2{"Does remote<br/>phone ring?"}
  Q2 -- "No" --> R2["Check SIP code:<br/>404 dialplan, 488 codec, 503 trunk"]
  Q2 -- "Yes" --> Q3{"Audio both ways<br/>and clear?"}
  Q3 -- "One-way / none" --> R3["Check SDP c=/m=, NAT,<br/>symmetric RTP, firewall UDP"]
  Q3 -- "Choppy / robotic" --> R4["Check RTP jitter/loss,<br/>RTCP RR, DSCP EF / LLQ"]
  Q3 -- "Drops at 32 s / 15 m" --> R5["32 s = missing ACK (64 × T1)<br/>15 m = RFC 4028 refresh failed"]
```

| Symptom | First place to look | Classic root causes |
|---|---|---|
| **No registration** | `REGISTER` exchange in `sngrep` | `408`/no reply (firewall, Domain Name System (DNS), wrong port); `403` (bad password/realm); silent drop (fail2ban ban) |
| **No ring / instant busy** | Final `4xx`/`5xx` to `INVITE` | `404` (callee unregistered or wrong dialplan); `407` (trunk auth); `488` (codec/Secure Real-time Transport Protocol (SRTP) mismatch); `503` (trunk down) |
| **One-way or zero audio** | Session Description Protocol (SDP) `c=`/`m=` vs live RTP packets | Private IP in SDP `c=`, missing symmetric RTP/Session Border Controller (SBC) anchor, blocked User Datagram Protocol (UDP) media ports, buggy SIP Application Layer Gateway (ALG) |
| **Choppy / robotic audio** | Wireshark RTP Stream Analysis & RTP Control Protocol (RTCP) | Congested Wide Area Network (WAN) without Differentiated Services Code Point (DSCP) Expedited Forwarding (EF) / Low-Latency Queuing (LLQ), jitter spikes > jitter buffer, Wi-Fi loss, duplex/link errors |
| **Call drops at ~30–32 s** | `200 OK` retransmissions + missing `ACK` | Broken `Contact` Uniform Resource Identifier (URI) (private IP), missing `Record-Route`, NAT pinhole closed → the User Agent Server (UAS) gives up after **64 × T1 = 32 s** |
| **Call drops at ~15 or 30 min** | Mid-call re-`INVITE` / `UPDATE` | **Request for Comments (RFC) 4028 Session Timers** refresh fails (unreachable `Contact`/NAT timeout), or firewall RTP idle timeout |

### A checklist to work every ticket the same way

The stack tells you where to look; this checklist tells you in what order to work. It is a method,
not a list of answers.

1. **Write the symptom in the caller's words, then in yours.** "Can't hear them" becomes "audio from
   B to A is missing". Note who called whom, when, and whether it happens every time.
2. **Find one call that shows it.** Get the time, the numbers, and if you can the `Call-ID`. A
   symptom you cannot reproduce or find in a log cannot be tested.
3. **Decide which half is broken: signaling or media.** If the call never rang or never connected,
   it is signaling. If it connected and then sounded wrong, start with media. If it connected and
   then hung up, look at what the timing says (32 seconds, or a fixed time like 15 minutes).
4. **Choose your capture points before you capture.** One capture on each side of the device you
   suspect (a NAT router, a firewall, a session border controller) shows what that device changed.
5. **Read the status code or the packet count first, the details second.** A final response such as
   `404` or `488` names the area; a stream that stops at one hop names the place.
6. **Change one thing, then repeat the same test.** If two settings change at once, you will not know
   which one fixed it, or which one broke the next thing.
7. **Prove the fix from the wire, not from the absence of complaints.** The same capture should now
   show the `ACK`, both RTP streams, or the 200 OK that was missing.
8. **Write down cause, evidence and fix.** The next person to see the symptom starts at step 5.

```show
title: "One ticket, five layers: alice hears nothing when bob answers"
text: "Work a one-way audio ticket from the bottom of the stack up. Each layer either passes or points at the fault."
simplifies: "One phone behind a home NAT router and one PBX; DNS, the carrier and bob's side of the PBX are left out, and bob's phone sends its RTP straight to alice (no media anchoring). The addresses are documentation ranges."
stage:
  nodes:
    alice: {at: [40, 130], kind: phone, label: "alice 192.168.1.10"}
    nat: {at: [220, 130], kind: router, label: "home NAT 203.0.113.5"}
    pbx: {at: [400, 130], kind: pbx, label: "PBX 198.51.100.10"}
    bob: {at: [580, 130], kind: phone, label: "bob 198.51.100.50"}
  links: [alice-nat, nat-pbx, pbx-bob]
simulate:
  - caption: "Layer 1, IP and DNS. alice's phone resolves the PBX's name and reaches 198.51.100.10 through the NAT. Pass: this is not a routing fault."
    send:
      - {path: [alice, nat, pbx], label: "IP reachable"}
    ports: {alice:nat: {text: "1 IP ok", tone: ok}}
  - caption: "Layer 2, transport and NAT. alice's REGISTER gets 200 OK, and the PBX's Via shows received=203.0.113.5 and rport: it knows her public address. Pass."
    send:
      - {path: [alice, nat, pbx], label: "REGISTER"}
      - {path: [pbx, nat, alice], label: "200 OK (received, rport)", color: "#2b8a3e", at: 0.5}
    ports: {nat:pbx: {text: "2 transport ok", tone: ok}}
  - caption: "Layer 3, SIP. The call rings, bob answers, 200 OK reaches alice and her ACK reaches the PBX, with no 200 OK retransmitted. Pass: the signaling is clean."
    send:
      - {path: [pbx, nat, alice], label: "200 OK", color: "#2b8a3e"}
      - {path: [alice, nat, pbx], label: "ACK", at: 0.5}
    ports: {pbx:bob: {text: "3 SIP ok", tone: ok}}
  - caption: "Layer 4, SDP. alice's offer says c=IN IP4 192.168.1.10: her private address, which no one outside her home can send to. Fail: this is where the fault is."
    send:
      - path: [alice, nat, pbx, bob]
        label: "SDP c=192.168.1.10"
        color: "#c92a2a"
        pdu: {proto: SDP offer, c: "IN IP4 192.168.1.10", m: "audio 4000 RTP/AVP 0"}
        new: [c]
    ports: {alice:nat: {text: "4 SDP private c=", tone: bad}}
  - caption: "Layer 5, RTP confirms it. alice's RTP reaches bob, so bob hears her. bob's RTP is addressed to 192.168.1.10, which the Internet can't route, so it is lost and alice hears nothing."
    send:
      - {path: [alice, nat, pbx, bob], label: "RTP alice → bob", color: "#2b8a3e"}
      - {path: [bob, pbx, nat], label: "RTP to 192.168.1.10", color: "#c92a2a", drop: true, at: 0.5}
  - caption: "What you end with: four checks passed in a minute each, and the first failure named the layer. The fix belongs at layer 4 or 5: symmetric RTP or a PBX that anchors the media, as in voip-nat-one-way-audio, not QoS and not the carrier."
```

## Symptom 1 & 2: No registration and no ring

Start every investigation with the SIP status code — SIP tells you *why* it refused the request.

```show
title: "No registration: firewall drop (408) vs bad credentials (403)"
text: "Compare a silent network/fail2ban block (retransmits ending in local timeout) against an authentication rejection (401 → 403)."
simplifies: "Single registrar; UDP retransmissions are condensed into one step."
stage:
  nodes:
    phone: {at: [40, 120], kind: phone, label: "desk phone"}
    fw: {at: [250, 120], kind: server, label: "firewall / SBC"}
    reg: {at: [480, 120], kind: server, label: "registrar"}
  links: [phone-fw, fw-reg]
tables:
  "Diagnosis":
    columns: [what capture shows, root cause]
    rows: []
simulate:
  - caption: "Case A: the phone sends REGISTER again and again and never gets a single reply. After 32 s (Timer F) it gives up and reports 408 Request Timeout to itself. Nothing came back at all, so the request never reached a registrar: a firewall blocking UDP 5060, DNS pointing at the wrong address, or a fail2ban ban."
    send:
      - path: [phone, fw]
        label: "REGISTER (resent, no reply)"
        color: "#c92a2a"
        drop: "blocked / banned"
        pdu: {proto: SIP REGISTER, Replies: "none (Timer F = 32 s)"}
    tables: {"Diagnosis": {set: [["Repeated REGISTER, 0 replies", "firewall, DNS, or fail2ban ban"]]}}
  - caption: "Case B: the registrar answers the first REGISTER with 401 Unauthorized, which proves the network path works. The phone sends its Authorization, and the registrar replies 403 Forbidden: the credentials are wrong (password, username or realm)."
    send:
      - path: [phone, fw, reg]
        label: "REGISTER"
        color: "#1c7ed6"
      - path: [reg, fw, phone]
        label: "401 Unauthorized"
        color: "#1c7ed6"
        at: 0.6
      - path: [phone, fw, reg]
        label: "REGISTER + Auth"
        color: "#1c7ed6"
        at: 1.2
      - path: [reg, fw, phone]
        label: "403 Forbidden"
        color: "#e8590c"
        at: 1.8
        pdu: {proto: SIP 403, Cause: "Bad password / realm"}
    ports: {phone:fw: {text: "fix credentials", tone: warn}}
    tables: {"Diagnosis": {set: [["401 → REGISTER → 403", "wrong password, user or realm"]]}}
  - caption: "What you end with: silence points at the network (layers 1 and 2 of the stack), a 401 then 403 points at the account (layer 3). One look at whether anything came back tells you which half to work on."
```

```show
title: "The same two failures in the logs"
text: "Two phones that won't register, and what their logs say. Alice's REGISTER goes into a firewall; carol's phone (192.0.2.12) tries extension 1002 with the wrong password."
simplifies: "Lines trimmed to the ones that matter; the REGISTER text after each TX line and the (tdta…) buffer names are cut, and long lines are wrapped. On this PBX (Asterisk 20) a wrong password gets a second 401, not a 403; the phone takes it as a failure either way."
scene:
  - {type: terminal, id: fw, host: "alice · firewall", prompt: "#", from: "throwaway run: pjsua 2.14.1 on pyite/voip, nftables drop on the PBX"}
  - {type: terminal, id: pw, host: "carol, then the PBX", prompt: "#", from: "throwaway run: pjsua 2.14.1 and Asterisk 20.9.3 on pyite/voip, wrong password"}
simulate:
  - caption: "Alice's phone log, filtered for registration. It sent REGISTER CSeq 163 again and again; the ninth retransmission went at 07:55:02.264. Half a second later its transaction timer ran out: nothing ever came back."
    run:
      fw:
        cmd: "grep -iE \"regist|408|timeout\" /var/log/phone.log | grep -v Module | tail -8"
        out: |
          07:54:58.263  pjsua_core.c  .TX 554 bytes Request msg REGISTER/cseq=163 to UDP 192.0.2.2:5060:
          07:55:02.264  tsx0xfc81ba06f608  .Retransmiting Request msg REGISTER/cseq=163, count=9, restart?=1
          07:55:02.264  pjsua_core.c  .TX 554 bytes Request msg REGISTER/cseq=163 to UDP 192.0.2.2:5060:
          07:55:02.761  tsx0xfc81ba06f608  Timeout timer event
        hl: {"count=9": warn, "Timeout timer event": bad}
  - caption: "Carol's phone log says something else: the registrar answered, and turned the credentials down."
    run:
      pw:
        cmd: "grep -E \"registration|status=\" /var/log/phone.log | tail -6"
        out: |
          07:44:52.368  pjsua_acc.c  ....SIP registration error: Credential failed to authenticate
            (PJSIP_EFAILEDCREDENTIAL) [status=171100]
        hl: {"Credential failed to authenticate": bad}
  - caption: "On the PBX, Asterisk logged the failure with the phone's address and Call-ID. For Alice it logged nothing, because her packets never got to it. What you end with: no reply at all means look at the network; a reply that refuses means look at the account."
    run:
      pw:
        cmd: "grep -iE \"failed|wrong|authenticat\" /var/log/asterisk/messages | tail -5"
        out: |
          [Dec 22 07:44:52] NOTICE[48] res_pjsip/pjsip_distributor.c: Request 'REGISTER' from
            '"Bob" <sip:1002@192.0.2.2>' failed for '192.0.2.12:5060'
            (callid: 88718ffb-da41-4dd3-b4ed-3d12a3130d20) - Failed to authenticate
        hl: {"Failed to authenticate": bad, "192.0.2.12:5060": info}
```

```show
title: "No ring: reading 404 Not Found vs 488 Not Acceptable Here"
text: "Two failed calls look the same to the user: it didn't ring. Watch the PBX answer the first with 404 and the second with 488, and Bob's phone never see either."
simplifies: "Two calls from alice through an Asterisk 20 PBX, from two runs. The PBX's 401 challenge and alice's first INVITE are left out. Times are seconds from alice's first INVITE of each call, in a capture on the PBX."
scene:
  type: ladder
  parties: [{alice: "alice · ext 1001"}, {pbx: "PBX · Asterisk"}, {bob: "bob · ext 1002"}]
  from: "throwaway runs: Asterisk 20.9.3 and pjsua 2.14.1 phones on pyite/voip, captures on the PBX"
tables:
  "failed call triage":
    columns: [status code, what the PBX knew, where to fix]
    rows: []
simulate:
  - caption: "Call 1: alice dials 1009. The PBX accepts her credentials and says 100 Trying."
    send:
      - {from: alice, to: pbx, label: "call 1009 (INVITE)", time: "0.0022 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, Request-URI: "sip:1009@192.0.2.2"}}
      - {from: pbx, to: alice, label: "working on it (100)", time: "0.0056 s", color: "#868e96", at: 0.6}
  - caption: "The dial plan's pattern _100X matches 1009, but no phone 1009 exists. Asterisk logs \"endpoint '1009' was not found\" and answers 404 Not Found, with Reason: Q.850;cause=3, no route to destination. Bob's phone is never asked."
    send:
      - {from: pbx, to: alice, label: "no such number (404)", time: "0.0121 s", color: "#c92a2a", pdu: {proto: SIP 404 Not Found, Reason: "Q.850;cause=3"}}
      - {from: alice, to: pbx, label: "got it (ACK)", time: "0.0123 s", color: "#1c7ed6", at: 0.6}
    tables: {"failed call triage": {set: [["404 Not Found", "no such endpoint", "registration and dial plan"]]}}
  - caption: "Call 2: alice's phone now offers only G.722 (m=audio 4000 RTP/AVP 9 120). The PBX allows only G.711 u-law for her."
    send:
      - {from: alice, to: pbx, label: "call 1002, G.722 only (INVITE)", time: "0.0034 s", color: "#1c7ed6", pdu: {proto: SIP INVITE + SDP, Request-URI: "sip:1002@192.0.2.2", m=: audio 4000 RTP/AVP 9 120}}
      - {from: pbx, to: alice, label: "working on it (100)", time: "0.0055 s", color: "#868e96", at: 0.6}
  - caption: "One millisecond later the PBX answers 488 Not Acceptable Here: it can't take that offer. Again Bob's phone sees nothing. What you end with: the user saw the same thing twice, but 404 sends you to the registration and dial plan, and 488 to the SDP and the codec lists."
    send:
      - {from: pbx, to: alice, label: "can't take that SDP (488)", time: "0.0066 s", color: "#e8590c"}
      - {from: alice, to: pbx, label: "got it (ACK)", time: "0.0067 s", color: "#1c7ed6", at: 0.6}
    tables: {"failed call triage": {set: [["488 Not Acceptable Here", "no codec in common", "SDP: codecs or SRTP profile"]]}}
```

### Working a 488, step by step

A `488 Not Acceptable Here` means the server understood the request but cannot accept the session it
describes (RFC 3261 §21.4.26). The fault is in the SDP, so work through the SDP.

1. **Read the offer's `m=` line.** `m=audio 4000 RTP/AVP 9 120` says: audio, on port 4000, plain RTP
   (the profile `RTP/AVP`), and payload types 9 and 120. The numbers are the codecs offered, in the
   caller's order of preference. Static numbers come from RFC 3551 (0 is G.711 µ-law, 8 is A-law, 9 is
   G.722); numbers from 96 up are dynamic and need an `a=rtpmap` line to say what they are.
2. **Read what the other side allows.** On a PBX that is the codec list of the endpoint or trunk the
   call arrived on, not the list of the phone being called. A Back-to-Back User Agent (B2BUA) answers the offer itself.
3. **Compare the profile as well as the codecs.** `RTP/SAVP` is the Secure RTP profile (RFC 3711).
   An offer of `RTP/SAVP` to a side that only does plain RTP, or the other way round, can be refused
   even when the codecs match.
4. **Look for a `Warning` header in the 488.** RFC 3261 §20.43 defines warning codes for exactly this
   case, such as `304 Media type not available` and `305 Incompatible media format`. Not every server
   sends one, but when it does it names the problem. The 488 may also carry an SDP body listing what
   the server *can* accept.
5. **Decide on the fix.** Add a codec both sides share, or let the PBX transcode between two codecs,
   which costs processor time. Do not remove codecs from both lists until they match by accident.

Two neighbors of 488 are worth telling apart. `606 Not Acceptable` means the same thing but for the
user everywhere, not just at this server, so the call should not be tried elsewhere. And an answer
that rejects one stream does not need a 488 at all: RFC 3264 §6 says an answerer with no format in
common for one offered stream sets that stream's port to zero, and only rejects the whole session
when no stream has a format in common.

## Symptom 3: One-way audio triage

When a call connects and rings normally, yet one side hears silence, **compare the SDP `c=` and
`m=audio` lines against the live RTP packets**:

```show
title: "One-way audio triage: comparing SDP c= against captured RTP"
text: "In a capture on the PBX, RTP arrives from Alice, and the PBX sends RTP to 192.168.1.10 — immediately exposing a NAT/symmetric-RTP fault."
simplifies: "Capture taken on the PBX's public interface."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice (behind NAT)"}
    pbx: {at: [260, 120], kind: pbx, label: "PBX (capture point)"}
    bob: {at: [480, 120], kind: phone, label: "bob"}
  links: [alice-pbx, pbx-bob]
tables:
  "Capture evidence on PBX":
    columns: [direction, packet src → dst, verdict]
    rows: []
simulate:
  - caption: "Inbound RTP from Alice arrives from 203.0.113.5:51004 to PBX:20000 and is bridged cleanly to Bob."
    send:
      - path: [alice, pbx, bob]
        label: "RTP (203.0.113.5 → Bob)"
        color: "#2b8a3e"
        pdu: {proto: RTP Capture, Src: "203.0.113.5:51004", Dst: "PBX:20000"}
    tables: {"Capture evidence on PBX": {set: [["Alice → Bob", "203.0.113.5:51004 → PBX", "OK"]]}}
  - caption: "Return RTP from Bob reaches the PBX, which tries to forward it to 192.168.1.10:16384 (from Alice's unfixed SDP c=). What you end with: the capture shows the cause directly, a private address as a destination. The fix is on the PBX: symmetric RTP (rtp_symmetric in Asterisk) sends Bob's audio back to where Alice's comes from, 203.0.113.5:51004. The lab voip-nat-one-way-audio does exactly this."
    send:
      - path: [bob, pbx]
        label: "RTP (Bob → PBX)"
        color: "#2b8a3e"
      - path: [pbx, alice]
        label: "RTP → 192.168.1.10"
        color: "#c92a2a"
        at: 0.6
        drop: "private IP in SDP!"
        pdu: {proto: RTP Capture, Dst: "192.168.1.10:16384", Fix: "enable symmetric RTP"}
    ports: {pbx:alice: {text: "private SDP c=", tone: bad}}
    tables: {"Capture evidence on PBX": {set: [["Bob → Alice", "PBX → 192.168.1.10:16384", "BROKEN (NAT)"]]}}
```

```show
title: "The same triage on a real call: SDP against the capture"
text: "From the lab voip-nat-one-way-audio: alice behind nat1 calls through the PBX. Compare what her SDP says with what a capture on the PBX shows, before and after the fix."
simplifies: "Two runs of that lab, so the ports differ between them. Only alice's audio and the PBX's audio back to her are shown; her RTCP and bob's leg are left out."
scene:
  type: table
  refs: {"capture on the PBX": {sent to because: "alice's SDP"}}
  from: "voip-nat-one-way-audio runs: tcpdump on the PBX and conntrack -L on nat1, Asterisk 20"
tables:
  "alice's SDP":
    columns: [line, value]
    rows: [["c= (address)", "IN IP4 192.168.1.10"], ["m= (port)", "audio 4002"]]
  "capture on the PBX":
    columns: [packet, from, to, sent to because]
    rows: []
simulate:
  - caption: "alice's SDP gives her private address, 192.168.1.10, and port 4002. nat1 rewrites her packets' headers, but not the SDP inside them."
    mark: {"alice's SDP": {"c= (address)": warn}}
  - caption: "Before the fix: alice's audio does arrive. nat1's table shows it left as 203.0.113.2:49740. The PBX's audio for her goes to 192.168.1.10:4002, the address in her SDP, which can't be reached from the head office. So alice hears nothing."
    tables: {"capture on the PBX": {set: [["alice → PBX", "203.0.113.2:49740", "10.0.10.10:10036", "-"], ["PBX → alice", "10.0.10.10:10036", "192.168.1.10:4002", "c= (address)"]]}}
    mark: {"capture on the PBX": {"PBX → alice": {to: bad}}}
  - caption: "The clue is in one line: a private address as a destination, copied from the SDP. The PBX did what the SDP asked."
    mark: {"capture on the PBX": {"PBX → alice": bad}}
  - caption: "After the fix (rtp_symmetric=yes, another run): alice's audio arrives from 203.0.113.2:5991, and the PBX sends its audio back to exactly that address and port, not to the SDP's. nat1 matches it to its row, and alice hears bob."
    tables: {"capture on the PBX": {del: ["alice → PBX", "PBX → alice"], set: [["alice → PBX (fixed)", "203.0.113.2:5991", "10.0.10.10:10000", "-"], ["PBX → alice (fixed)", "10.0.10.10:10000", "203.0.113.2:5991", "-"]]}}
    mark: {"capture on the PBX": {"PBX → alice (fixed)": {to: ok}}}
```

### Working a one-way audio case

The two cards above show the most common cause. The method below finds it, or finds something else,
without assuming it. Work it on paper first: two phones, A and B, with every box between them drawn.

1. **Name the direction.** "A hears nothing from B" means the stream B → A is missing or unplayable.
   The other direction is evidence too: if A → B works, the network can carry RTP between them, and
   the fault is something one-way, such as an address or a firewall rule.
2. **Check the SDP direction attributes before blaming the network.** RFC 3264 §5.1 lets each side
   mark a stream `sendonly`, `recvonly` or `inactive`. A phone that put the call on hold sends
   `a=sendonly`, and one-way audio is then the correct behavior. If no one pressed hold, a direction
   attribute in the wrong place is a configuration fault, not a network one.
3. **Write down where each side asked to receive.** B must send to the address in A's `c=` line and
   the port in A's `m=` line. If either is a private address (RFC 1918: 10/8, 172.16/12, 192.168/16)
   and A is behind NAT, you already have a strong suspect.
4. **Count packets at each capture point.** Capture on B's side, at the PBX, and as close to A as you
   can. Count the B → A packets at each one. Where the count drops from hundreds to zero is the hop
   that lost them: a NAT that had no mapping for them, or a firewall that never opened the RTP port.
5. **Compare destinations with sources.** In each capture, note where B → A packets are *sent* and
   where A → B packets *come from*. If B sends to a different address or port than A sends from, NAT
   is in the middle and only symmetric RTP or a media relay will bring them together.
6. **Look for helpers that rewrite SIP.** A router with a SIP Application Layer Gateway (ALG) edits
   SDP on the way through. Compare the SDP sent by A with the SDP received by the PBX; if they differ
   and you did not configure that, the router did.

Then change one thing, and prove it with the same capture: B → A packets at every point, and two
RTP streams in Wireshark, one each way, with similar packet counts.

## Symptom 4: Calls dropping at 32 seconds (missing `ACK`)

The caller's Acknowledgment (`ACK`) confirms the callee's `200 OK`. Without it, the callee cannot
be sure the call is up.

**The problem.** This is the most famous VoIP troubleshooting riddle: *"Every call connects, both
people can talk normally, and then the call hangs up at **exactly 32 seconds**."*

**The mechanism.** In RFC 3261 §13.3.1.4, a UAS that sends `200 OK` keeps resending it until an
`ACK` arrives, up to **64 × T1** (with default `T1 = 500 ms`, that is **32 s**):

1. Bob answers `200 OK` and starts sending RTP audio right away, so both callers can talk.
2. Meanwhile, Bob's phone waits for Alice's **`ACK`**, retransmitting `200 OK` over UDP (0.5 s,
   1 s, 2 s, 4 s, 4 s…) until the **32 s** limit expires.
3. Why didn't Alice's `ACK` arrive? Almost always because Bob's `200 OK` carried an unreachable
   private IP in its **`Contact:`** header (with no `Record-Route` keeping the proxy in the path),
   so Alice sent her `ACK` into a black hole.
4. At **t = 32 s**, Bob's phone stops waiting and sends **`BYE`** to tear down the unconfirmed
   call.

```show
title: "The 32-second drop: 200 OK retransmitted for 32 s because ACK never arrives"
text: "Bob's phone answers a call and then never hears the ACK. Watch it resend its 200 OK with growing gaps, then hang up at 32 s."
simplifies: "The caller is SIPp with a scenario that never sends ACK, standing in for an ACK lost on its way to an unreachable Contact. Audio is not drawn. Times are seconds from the INVITE in a capture on bob."
scene:
  type: lanes
  lanes: [{wire: "bob → caller"}, {phone: bob's phone}]
  slots: [{t0: 0.002 s}, {t05: 0.50 s}, {t15: 1.50 s}, {t35: 3.50 s}, {t75: 7.50 s}, {t275: 11.5 to 27.5 s}, {t315: 31.51 s}, {t32: 32.01 s}]
  from: "throwaway run: pjsua 2.14.1 and SIPp 3.7.3 (no-ACK scenario) on pyite/voip, capture on bob"
simulate:
  - caption: "At 0.002 s Bob's phone answers 200 OK. The call is up for Bob, and audio can flow, but his phone is now waiting for the caller's ACK."
    pins: {now: t0}
    mark: {wire.t0: {text: 200 OK 1, tone: ok}, phone.t0: {text: waiting for ACK, tone: muted}}
  - caption: "No ACK, so the same 200 OK goes again at 0.5 s, 1.5 s and 3.5 s: the gap doubles from 0.5 s to 1 s to 2 s."
    pins: {now: t35}
    mark: {wire.t05: {text: 200 OK 2, tone: warn}, wire.t15: {text: 200 OK 3, tone: warn}, wire.t35: {text: 200 OK 4, tone: warn}}
  - caption: "From then on the gap stays at 4 s (T2): 7.5 s, then 11.5, 15.5, 19.5, 23.5 and 27.5 s. The callers are talking all this time, so nobody notices anything."
    pins: {now: t275}
    mark: {wire.t75: {text: 200 OK 5, tone: warn}, wire.t275: {text: 200 OK 6 to 10, tone: warn}}
  - caption: "The eleventh and last copy goes at 31.51 s."
    pins: {now: t315}
    mark: {wire.t315: {text: 200 OK 11, tone: warn}}
  - caption: "At 32.01 s, 64 × T1 after the answer, Bob's phone gives up waiting and sends BYE, and the caller answers 200 OK. What you end with: a call that hangs up at 32 seconds every time is a lost ACK. Look at the Contact in the 200 OK and at Record-Route, not at the audio."
    pins: {now: t32}
    mark: {wire.t32: {text: BYE, tone: bad}, phone.t32: {text: "hung up, no ACK", tone: bad}}
```

### Timer H, Timer L, and which side gives up

The 32 seconds come from the same number, 64 × T1, in three places of the standard, and knowing which
one applies tells you which message went missing.

- **A 2xx that never gets its ACK.** RFC 3261 §13.3.1.4 makes the *core* of the UAS, not its
  transaction, resend the 200 OK: first after T1, then doubling up to T2 (4 s). If 64 × T1 passes with
  no ACK, the dialog is confirmed but the session should be ended, with a `BYE`. That is the case in
  the card above, and the only one where a talking call hangs up. RFC 6026 later corrected the
  server transaction for this case: it now waits in an "Accepted" state for **Timer L**, also 64 × T1,
  so that retransmitted INVITEs are not taken for new calls.
- **A 3xx–6xx that never gets its ACK.** For a failure response, the INVITE server transaction resends
  the response on **Timer G** and gives up when **Timer H**, 64 × T1, fires (RFC 3261 §17.2.1). There is
  no call to drop, because the call was already refused; you see the same `486` or `488` repeated, and
  the caller's phone often still showing "calling".
- **An INVITE that never gets any answer.** On the caller's side, **Timer B**, 64 × T1, ends the
  attempt (RFC 3261 §17.1.1.2). That is a call that never rang, not a call that dropped.

**Worked timeline.** With T1 = 0.5 s and T2 = 4 s, the gaps between copies of the 200 OK are 0.5, 1,
2, then 4, 4, 4 seconds. Counting from the first copy at 0 s, the copies go at 0.5, 1.5, 3.5, 7.5, 11.5,
15.5, 19.5, 23.5, 27.5 and 31.5 s, eleven in all, and 64 × 0.5 = 32 s is when the UAS gives up. That is
exactly what the capture in the card shows.

**Where did the ACK go?** The ACK for a 2xx is sent within the dialog, along its route set (RFC 3261
§13.2.2.4 and §12): it goes to the `Contact` of the 200 OK, through any proxies listed in
`Record-Route`. So compare three
things in one capture: the `Contact` in the 200 OK, the Request-URI of the ACK the caller sent (if it
sent one), and the `Route` headers on that ACK. An ACK sent to a private address, or an ACK that never
passes the proxy that stayed in the path, shows you where it was lost.

## Symptom 5: Calls dropping at 15 or 30 minutes (Session Timers)

**The problem.** What if calls pass the 32-second mark, sound clear, and then drop like clockwork
at **15 minutes (900 s)** or **30 minutes (1,800 s)**?

**The mechanism.** **RFC 4028 (Session Timers in SIP)** stops zombie calls from billing forever if
a phone loses power without sending `BYE`. During `INVITE` and `200 OK`, the two sides agree on a
`Session-Expires: 1800;refresher=uac` header (default 30 minutes).

At **half that interval (900 s = 15 minutes)**, the designated refresher sends an in-dialog
**re-`INVITE`** or **`UPDATE`** to prove the call is still alive. If that refresh fails—because a
firewall closed an idle Transmission Control Protocol (TCP) or UDP signaling pinhole after
10 minutes, or a proxy dropped out of the Route Set—the refresher sends `BYE` and ends the call.

**Why SIP needed a session timer at all.** RFC 4028 fills a gap: SIP itself defines no keepalive for
the sessions it sets up. Phones can tell a dead call from its media, since RTCP reports stop, but a
proxy that keeps per-call state can't. If a phone never sends its BYE, or the BYE is lost, that
proxy holds the call forever.

The RFC also names a NAT's SIP-aware gateway, which must drop its per-call state sometime, and notes
that relying on a BYE for that is unreliable and opens a denial-of-service attack ([RFC 4028
§1](https://www.rfc-editor.org/rfc/rfc4028.html#section-1)).

The numbers have reasons too. The smallest allowed interval, 90 seconds, is a bit more than twice
the longest a SIP transaction can take when it times out. That leaves time to try a refresh at the
halfway point and for that exchange to complete normally before the session expires; 1,800 seconds
is the recommended value. The extension still works as long as either one of the two phones
understands it
([RFC 4028 §4](https://www.rfc-editor.org/rfc/rfc4028.html#section-4), §1).

Steve Donovan and Jonathan Rosenberg of Cisco Systems wrote RFC 4028, published in April 2005 ([RFC
4028](https://www.rfc-editor.org/rfc/rfc4028.html)).

```show
title: "The session-timer drop: a refresh that never arrives (shown with 90 s)"
text: "Bob's phone (the refresher) and Alice's phone agree on Session-Expires: 90. Then a firewall starts dropping SIP to Alice. Watch the refresh go missing and Alice's phone end the call at 60 s."
simplifies: "90 s instead of 1800 s so the run is short; with 1800 s the same rules give a refresh at 900 s and a BYE at 1768 s (RFC 4028 §10). An nftables drop on Alice stands in for a NAT pinhole that timed out. Times are seconds from the INVITE in a capture on bob."
scene:
  type: lanes
  lanes: [{bob: "bob · refresher"}, {wire: on the wire}, {alice: alice's phone}]
  slots: [{t0: 0 s}, {t30: about 30 s}, {t45: 45.0 s}, {t56: 45.5 to 56.5 s}, {t60: 60.0 s}, {t91: 60.5 to 91.5 s}]
  from: "throwaway run: two pjsua 2.14.1 phones on pyite/voip, --timer-se 90, nftables drop on alice"
simulate:
  - caption: "At 0 s the call is set up. Bob's INVITE offers Session-Expires: 90; Alice's 200 OK confirms Session-Expires: 90;refresher=uac, so Bob (the caller) must refresh the session before 90 s are up."
    pins: {now: t0}
    mark: {wire.t0: {text: "SE 90, refresher uac", tone: info}, bob.t0: {text: call up, tone: ok}, alice.t0: {text: call up, tone: ok}}
  - caption: "About 30 s in, a firewall on Alice's side starts dropping every SIP packet coming to her. The call still sounds fine: the audio is not touched."
    pins: {now: t30}
    mark: {alice.t30: {text: SIP in dropped, tone: bad}}
  - caption: "At 45 s, half of 90, Bob sends the refresh, an UPDATE (CSeq 17498). The firewall drops it."
    pins: {now: t45}
    mark: {bob.t45: {text: refresh due, tone: info}, wire.t45: {text: UPDATE, tone: warn}}
  - caption: "Bob's phone resends the UPDATE at 45.5, 46.5, 48.5, 52.5 and 56.5 s. Alice's phone never sees any of them."
    pins: {now: t56}
    mark: {wire.t56: {text: UPDATE resent, tone: warn}}
  - caption: "At 60 s Alice's phone gives up. It is not the refresher, so it waits until a third of the interval (30 s) is left, logs \"No session refresh received after 60s (expiration period=90s), stopping session now!\" and sends BYE with Reason: cause=408. Bob's phone gets the BYE, answers 200 OK and ends the call."
    pins: {now: t60}
    mark: {alice.t60: {text: ends call, tone: bad}, wire.t60: {text: "BYE, Reason 408", tone: bad}, bob.t60: {text: call ended, tone: bad}}
  - caption: "Bob's 200 OK to the BYE is dropped too, so Alice keeps resending BYE until 91.5 s. What you end with: a call that drops at the same time every time, long after it started, is a session refresh that didn't get through. Keep the path open with keepalives, or make the phone behind the NAT the refresher."
    pins: {now: t91}
    mark: {wire.t91: {text: BYE resent, tone: warn}}
```

## The VoIP troubleshooting toolkit

Three open-source tools cover most real-world VoIP debugging:

1. **`sngrep` (live SIP ladder in the terminal):** captures SIP traffic on a Kamailio, Asterisk, or
   FreeSWITCH host and groups every live call by `Call-ID`. Press Enter on a call to open its ladder
   diagram, and press `F2` to save that call to a `.pcap` capture file.
2. **`tcpdump` + Wireshark:** to inspect both signaling and audio together, record full packets
   (without truncating payloads) covering both SIP ports (`5060`/`5061`) and the RTP UDP port range
   (for example `10000–20000`). On a Linux PBX, proxy, or SBC, `tcpdump` captures those packets to a
   file you can open in Wireshark (you use `tcpdump` and packet captures on the lab nodes in
   `voip-troubleshooting` and `voip-troubleshooting-2`):

   ```text
   Example — tcpdump capture filter for SIP + RTP
   tcpdump -i any -s 0 -w voip-call.pcap 'port 5060 or port 5061 or udp portrange 10000-20000'
   ```

   | Part | What it does |
   |---|---|
   | `tcpdump` | Captures packets crossing the server's network interfaces |
   | `-i any` | Listens on every interface (useful when a server has separate Local Area Network (LAN) and WAN links) |
   | `-s 0` | Sets snapshot length (`snaplen`) to unlimited so full SIP headers, SDP bodies, and RTP payloads are saved without truncation |
   | `-w voip-call.pcap` | Writes raw packets to `voip-call.pcap` instead of printing text lines to the terminal |
   | `'port 5060 or port 5061 or udp portrange 10000-20000'` | Capture filter keeping only SIP signaling (5060/5061) and RTP media UDP ports (10000–20000) |

   Open `voip-call.pcap` in Wireshark to inspect both signaling and audio:
   - **Telephony → VoIP Calls → Flow Sequence:** draws the complete SIP and RTP ladder diagram.
   - **Telephony → RTP → RTP Streams → Analyze:** reports **Max Delta** (gap between packets,
     normally ~20 ms), **Max Jitter** (ms), **Lost Packets (%)**, and **Sequence Errors**. On
     unencrypted RTP, **Play Streams** lets you listen to what the user heard.
3. **`sipp` (repeatable SIP test generator):** instead of asking a user to "call again and tell me
   if it drops", `sipp` plays scripted User Agent Client (UAC) or UAS scenarios against your proxy
   or PBX so you can reproduce exact status codes and timer behavior on demand. Its `-sn` option
   (scenario name) picks one of the built-in scenarios: `-sn uac` makes `sipp` place calls, and
   `-sn uas` makes it answer them, so two copies of `sipp` can stand in for the two phones.

### Reading SIP in a capture

A capture file is only useful if you can find the one call in it. Three ways to read the same
`voip-call.pcap`, from the quickest to the most detailed:

```text
Example — print the SIP in a saved capture as text
tcpdump -n -A -r voip-call.pcap 'port 5060'
```

| Part | What it does |
|---|---|
| `-n` | Prints addresses and ports as numbers, without name lookups (a slow DNS server can hide the clock) |
| `-A` | Prints each packet's contents as text, so the SIP start line, headers and SDP are readable |
| `-r voip-call.pcap` | Reads packets from the saved file instead of a live interface |
| `'port 5060'` | A filter: only packets to or from port 5060 |

That shows every message, in order, with its timestamp: enough to see a 200 OK repeated and no ACK.
For one call at a time, `sngrep -I voip-call.pcap` opens the same file as sngrep's call list, grouped
by `Call-ID`; `-c` shows only dialogs that start with an INVITE, which hides the REGISTER and OPTIONS
traffic. Live, `sngrep -d eth0` captures on one interface instead of all of them, and a filter in
`tcpdump` syntax can go at the end, as in the example below.

In Wireshark, display filters pick out the SIP that matters. The SIP fields are documented in its
display filter reference:

| Filter | Shows |
|---|---|
| `sip.Method == "INVITE"` | every INVITE request |
| `sip.Status-Code >= 400` | every failure response, 4xx to 6xx |
| `sip.Call-ID == "…"` | every message of one call |
| `sip.resend == 1` | messages Wireshark believes are retransmissions |

The last one is the quickest test for the 32-second drop: a call whose 200 OK shows up again and
again under `sip.resend == 1`, with no ACK between them.

```show
title: "Reproducing and verifying a fix with sipp and sngrep"
text: "Two copies of SIPp stand in for the two phones, one calling through a Kamailio proxy and one answering, while sngrep records the SIP on the proxy. Watch what each tool prints."
simplifies: "Three lab hosts: uas (192.0.2.31), proxy (192.0.2.5) and uac (192.0.2.30). The SIPp screens are trimmed to the message table; the statistics screen is cut to three lines, and -nostdin -trace_screen (save the screen to a file) are left off the commands. The call is held 33 s, past the 32 s an unACKed 200 OK would last."
scene: {type: terminal, host: "uas, proxy and uac", prompt: "#", from: "throwaway run: SIPp 3.7.3, sngrep 1.8.1, Kamailio 5.8.8 on pyite/voip"}
simulate:
  - caption: "On the proxy, sngrep starts recording SIP on port 5060 to a capture file, with no screen (-N) and quietly (-q). It prints nothing while it runs."
    run:
      cmd: "sngrep -N -q -O /out/sngrep.pcap port 5060 &"
      out: ""
  - caption: "On uas, SIPp starts its built-in answering scenario (-sn uas) for one call (-m 1), and waits."
    run:
      cmd: "sipp -sn uas -i 192.0.2.31 -p 5060 -m 1 &"
      out: ""
  - caption: "On uac, SIPp places one call to bob at the uas, sent through the proxy (-rsa), and holds it 33 s (-d 33000). Its screen counts each message of the scenario: one of each, no retransmissions, no timeouts. The ACK went out, and the BYE came after 33 s."
    run:
      cmd: "sipp -sn uac 192.0.2.31:5060 -rsa 192.0.2.5:5060 -s bob -i 192.0.2.30 -p 5060 -m 1 -d 33000"
      out: |2
                                         Messages  Retrans   Timeout   Unexpected-Msg
        0 :      INVITE ---------->         1         0         0
        1 :         100 <----------         1         0         0         0
        2 :         180 <----------         1         0         0         0
        3 :         183 <----------         0         0         0         0
        4 :         200 <----------  E-RTD1 1         0         0         0
        5 :         ACK ---------->         1         0
        6 :       Pause [    33.0s]         1                             0
        7 :         BYE ---------->         1         0         0
        8 :         200 <----------         1         0         0         0
      hl: {"ACK ---------->         1         0": ok, "Pause [    33.0s]": info}
  - caption: "Its statistics give the verdict in one line each: 1 successful call, 0 failed, and a call length of 33.03 s."
    run:
      cmd: ""
      out: |2
          Successful call        |        0                  |        1
          Failed call            |        0                  |        0
          Call Length            | 00:00:33:030000           | 00:00:33:030000
      hl: {"Failed call            |        0                  |        0": ok}
  - caption: "The answering side agrees: the uas screen shows the ACK arrived (1, no retransmissions of its 200), and so did the BYE."
    run:
      cmd: "cat uas_7_screen.log"
      out: |2
                                         Messages  Retrans   Timeout   Unexpected-Msg
        0 :  ----------> INVITE             1         0         0         0
        1 :  <---------- 180                1         0
        2 :  <---------- 200                1         0         0
        3 :  ----------> ACK         E-RTD1 1         0         0         0
        4 :  ----------> BYE                1         0         0         0
        5 :  <---------- 200                1         0
      hl: {"<---------- 200                1         0         0": ok}
  - caption: "Back on the proxy, sngrep reads its capture file and finds the one call (one dialog). Open it with sngrep -I and no -N to see the ladder. What you end with: a repeatable test that proves the fix, and a capture to keep, without asking a user to call again."
    run:
      cmd: "sngrep -I /out/sngrep.pcap -N"
      out: "Dialog count: 1"
      hl: {"Dialog count: 1": ok}
```

## Measuring media quality: RTCP reports and RTCP-XR

**The problem.** A user says the audio "breaks up", and by the time you capture, the call is over.
Even a capture shows only the network's half: not how the far phone's jitter buffer coped.

**The fix.** Let the phones report for you. Every RTP session has a companion, the RTP Control
Protocol (RTCP), and RFC 3550 §6.4.1 defines what each receiver reports about each stream it gets:

- **fraction lost**: the share of packets lost since the last report, as an 8-bit fraction of 256;
- **cumulative number of packets lost**: the total since the call started;
- **interarrival jitter**: a smoothed estimate, in timestamp units, of how uneven the arrival spacing
  is. For a G.711 stream the clock is 8,000 per second, so a jitter of 80 means 10 ms;
- **last SR** and **delay since last SR**: two timestamps that let the sender work out the round trip.

RFC 3550 §6.2 recommends a minimum interval of 5 seconds between reports. They usually travel on the next port up from the RTP (RFC 3550 §11), and Wireshark decodes them.

One gap matters for troubleshooting. RFC 3550 counts a packet that arrived late as **received**, not
lost. A packet that reached the phone but missed its playout time in the jitter buffer is, for the
listener, gone, yet the receiver report says nothing about it.

**RTCP Extended Reports (RTCP-XR)**, RFC 3611, fill that gap. Its VoIP Metrics report block (§4.7)
reports, among other things, two Mean Opinion Score (MOS) values, MOS Listening Quality (MOS-LQ)
and MOS Conversational Quality (MOS-CQ):

| Field | What it tells you |
|---|---|
| loss rate | packets lost on the network, as a fraction of 256 |
| discard rate | packets that arrived but were thrown away by the jitter buffer (late, early, overflow) |
| burst density, gap density | how much of the loss came in bursts, and how little between them |
| round trip delay | in milliseconds |
| end system delay | the phone's own delay: packetization, encoding, jitter buffer, decoding |
| R factor, MOS-LQ, MOS-CQ | the call's quality estimate; MOS is sent × 10, so 35 means 3.5 |
| JB nominal, JB maximum, JB abs max | the jitter buffer (JB)'s current normal and largest delay, and the most it can grow to |

RFC 3611 §4.7.1 gives the reason for two rates: loss and discard sound the same to the listener, but
they have different causes. A high **loss rate** points at the network (a full queue, a bad link). A
high **discard rate** with low loss points at jitter: the packets came, too unevenly to play. From §4.7.5:
an R factor of 94 corresponds to "toll quality" and 50 or less is
unusable, and the value 127 means "not available", so it is not a quality score.

Phones only send this block if both sides agree to it, with the SDP attribute `a=rtcp-xr`, for
example `a=rtcp-xr:voip-metrics` (RFC 3611 §5.1). Some phones also send a summary to a collector
with SIP `PUBLISH` and the `vq-rtcpxr` event package of RFC 6035, so calls nobody captured still
leave a quality record.

```show
title: "Reading one VoIP Metrics block: loss or jitter?"
text: "Alice says Bob's voice breaks up. Bob's audio reaches her phone, and her phone reports what it measured in RTCP-XR. Decode the block field by field."
simplifies: "The field values are illustrative, chosen to show how each field is decoded by the rules of RFC 3611 §4.7; they are not from a capture. One direction only (Bob to Alice), one report."
stage:
  nodes:
    bob: {at: [40, 130], kind: phone, label: "bob (sends RTP)"}
    net: {at: [260, 130], kind: cloud, label: "WAN"}
    alice: {at: [480, 130], kind: phone, label: "alice (reports)"}
  links: [bob-net, net-alice]
tables:
  "alice's VoIP Metrics block":
    columns: [field, raw, means]
    rows: []
simulate:
  - caption: "Bob's RTP crosses the WAN to Alice. Her phone counts what arrives, what it plays and what it throws away."
    send:
      - {path: [bob, net, alice], label: "RTP, 50 pkt/s", color: "#1c7ed6"}
  - caption: "Loss rate 1: 1/256, under half a percent of packets never arrived. The network itself is losing little."
    tables: {"alice's VoIP Metrics block": {set: [["loss rate", "1", "1/256: about 0.4%"]]}}
  - caption: "Discard rate 13: 13/256, about 5% of packets arrived and were then thrown away by the jitter buffer as too late. This is the audio Alice is missing, and a plain receiver report would have counted those packets as received."
    tables: {"alice's VoIP Metrics block": {set: [["discard rate", "13", "13/256: about 5%"]]}}
    ports: {net:alice: {text: "late, not lost", tone: warn}}
  - caption: "JB nominal 40, JB maximum 60, JB abs max 60: the adaptive buffer normally holds 40 ms, has grown to 60 ms, and 60 ms is as far as it can grow. It still discards packets: the arrival spacing is more uneven than the buffer can absorb."
    tables: {"alice's VoIP Metrics block": {set: [["JB nom / max / abs", "40 / 60 / 60", "ms; at its limit"]]}}
  - caption: "MOS-LQ 34 means 3.4. An R factor of 127 would mean not available, not a score, so read the code before the number."
    tables: {"alice's VoIP Metrics block": {set: [["MOS-LQ", "34", "MOS 3.4"]]}}
  - caption: "What you end with: low loss, high discard and a full jitter buffer point at jitter on the path, not at a lossy link. The next place to look is the queues on the WAN, the subject of voip-reading-voice-quality-and-qos."
    send:
      - {path: [alice, net, bob], label: "RTCP-XR report", color: "#2b8a3e"}
    ports: {bob:net: {text: "look at queues", tone: info}}
```

```quiz
question: "An RTCP-XR VoIP Metrics block from a phone shows loss rate 0 and discard rate 20. What does that tell you?"
choices:
  - text: "The packets reached the phone, but about 8% of them were thrown away by the jitter buffer: look at jitter on the path"
    correct: true
    why: "RFC 3611 §4.7.1: loss rate counts packets lost on the network and discard rate counts packets discarded by the jitter buffer (late or early arrival, overflow), each as a fraction of 256; 20/256 is about 8%."
  - text: "The network lost 20% of the packets"
    why: "That would be the loss rate, and the fields are fractions of 256, not percentages (RFC 3611 §4.7.1)."
  - text: "Nothing: RTCP-XR only reports on video"
    why: "The VoIP Metrics Report Block (RFC 3611 §4.7) exists for voice calls."
```

## Reading a ladder diagram in 10 seconds

When you open a ladder in `sngrep` or Wireshark, check these five lines in order:

```text
Example — Annotated checklist on a captured SIP 200 OK
SIP/2.0 200 OK
Via: SIP/2.0/UDP 192.168.1.10:5060;branch=z9hG4bK77;received=203.0.113.5;rport=49152  <-- (1) NAT return OK?
Record-Route: <sip:198.51.100.1:5060;lr>                                             <-- (2) Proxy stays in path?
Contact: <sip:bob@198.51.100.50:5060>                                                <-- (3) Routable (not RFC 1918)?
Session-Expires: 1800;refresher=uac                                                  <-- (4) Who refreshes at 15 min?
...
c=IN IP4 198.51.100.50                                                               <-- (5) Public/reachable RTP IP?
m=audio 20000 RTP/AVP 0 101                                                          <-- (5) Codec & DTMF match?
```

If all five lines are healthy and `ACK` appears right after `200 OK` (with no repeated `200 OK`s),
the SIP signaling is clean — move immediately to Wireshark's RTP Stream Analysis to inspect media.

```show
title: "The five checks, on the 200 OK as it travels"
text: "bob's 200 OK crosses a proxy and alice's NAT router. Step through the five lines in order, then watch for the ACK."
simplifies: "The proxy and the PBX are one box; the 200 OK's other headers and the NAT's own address rewriting are left out. The values are the annotated example above."
stage:
  nodes:
    bob: {at: [40, 130], kind: phone, label: "bob 198.51.100.50"}
    proxy: {at: [240, 130], kind: server, label: "proxy 198.51.100.1"}
    nat: {at: [440, 130], kind: router, label: "NAT 203.0.113.5"}
    alice: {at: [620, 130], kind: phone, label: "alice 192.168.1.10"}
  links: [bob-proxy, proxy-nat, nat-alice]
simulate:
  - caption: "Check 1, the top Via. It names alice's private 192.168.1.10, but the proxy added received=203.0.113.5 and rport=49152: the response goes back to the NAT's public port. Healthy."
    send:
      - path: [bob, proxy, nat, alice]
        label: "200 OK"
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Via: "192.168.1.10, received=203.0.113.5", rport: "49152", Record-Route: "<sip:198.51.100.1:5060;lr>", Contact: "<sip:bob@198.51.100.50:5060>", Session-Expires: "1800;refresher=uac", c: "IN IP4 198.51.100.50", m: "audio 20000 RTP/AVP 0 101"}
        new: [Via, rport]
    ports: {nat:alice: {text: "1 Via ok", tone: ok}}
  - caption: "Check 2, Record-Route. The proxy asked to stay in the path, so alice's ACK and BYE will go through 198.51.100.1. Check 3, Contact: bob's address is public, not RFC 1918. Both healthy."
    ports: {proxy:nat: {text: "2 RR, 3 Contact ok", tone: ok}}
  - caption: "Check 4, Session-Expires: 1800 with refresher=uac. alice's phone, the caller, must refresh the session; RFC 4028 asks for the refresh at half the interval. If her refresh can't get through, this is the call that drops later."
    ports: {nat:alice: {text: "4 alice refreshes", tone: info}}
  - caption: "Check 5, the SDP. c= is bob's public 198.51.100.50 and m= offers payload 0 (G.711 µ-law, RFC 3551) and 101, the dynamic type this call uses for DTMF events. Media can reach him, and codec and DTMF match the offer. Healthy."
    ports: {bob:proxy: {text: "5 c=/m= ok", tone: ok}}
  - caption: "Then the ACK. alice sends it once, along the Record-Route through the proxy, and no second 200 OK follows. What you end with: signaling is clean, so go straight to the RTP streams."
    send:
      - {path: [alice, nat, proxy, bob], label: "ACK (via Record-Route)"}
```

```quiz
question: "Users report that every inbound call connects, both people hear each other fine, and then the call disconnects at almost exactly 32 seconds. What should you look for first in sngrep?"
choices:
  - text: "Whether the callee's 200 OK is being retransmitted repeatedly with no ACK ever reaching it (RFC 3261 §13.3.1.4: 64 × T1)"
    correct: true
    why: "32 seconds is 64 × T1 (RFC 3261 §13.3.1.4). When ACK is lost (usually due to a private IP in Contact or missing Record-Route), audio plays normally until the 32 s limit expires and the UAS sends BYE."
  - text: "Whether DSCP EF is marked on the RTP packets"
    why: "Missing QoS causes jitter or choppy audio, not a deterministic hangup at 32 seconds."
  - text: "Whether RFC 4733 DTMF payload type 101 is negotiated"
    why: "DTMF negotiation affects keypad tones, not call duration timers."
```

```quiz
question: "Long conference calls consistently drop at 15 minutes (900 seconds). What mechanism is most likely responsible?"
choices:
  - text: "RTP sequence number wraparound (16-bit counter)"
    why: "At 50 packets/s, a 16-bit sequence number (65,536 packets) wraps every ~21.8 minutes — and RTP wraps seamlessly without dropping the call."
  - text: "RFC 4028 SIP Session Timers (Session-Expires: 1800) attempting a mid-call re-INVITE/UPDATE refresh at 900 s that fails to get a 200 OK"
    correct: true
    why: "RFC 4028 §4 recommends a Session-Expires of 1,800 s, refreshed once half the interval has passed (900 s = 15 minutes, §7.2). If a NAT pinhole expired or routing broke, the refresh fails and tears down the call."
  - text: "Timer B expiring on the initial INVITE"
    why: "Timer B is 32 seconds and only applies during initial call setup before a final response arrives."
```

```quiz
question: "In Wireshark's RTP Stream Analysis for a 20 ms G.711 call, you see 0% packet loss, Mean Jitter 4 ms, Max Jitter 68 ms, and Max Delta 112 ms. What do those numbers tell you?"
choices:
  - text: "The network dropped no packets, but a sudden queuing spike delayed packets by ~90 ms — enough to cause a brief jitter-buffer late discard / stutter"
    correct: true
    why: "Normal packet spacing (delta) is 20 ms. A Max Delta of 112 ms and Max Jitter of 68 ms with 0% network loss point straight to transient congestion or a Wi-Fi roam causing late arrivals."
  - text: "The call had one-way audio because of NAT"
    why: "An RTP stream with 0% loss and steady 4 ms mean jitter is arriving cleanly; one-way audio would show zero packets in one direction."
  - text: "The phones negotiated G.729 instead of G.711"
    why: "Both G.711 and G.729 use 20 ms packetization by default; delta and jitter measure arrival timing, not codec type."
```

*In the labs:* `voip-troubleshooting` works three tickets on a two-office phone system (a phone that
won't register, calls between the offices that fail, calls where one side hears nothing), and
`voip-troubleshooting-2` three from a branch behind NAT (sound in one direction only, calls that cut off
after half a minute, a menu that never takes the staff number), from the symptom to the cause with captures and
the PBX's own log.

## Summary

- Work from the bottom layer up, or let the symptom name the layer. Decide first whether the
  signaling or the media is broken.
- No reply at all points at the network. A reply that refuses points at the account, the number or
  the SDP, and its status code says which.
- A 488 is a fault in the SDP: compare the codecs and the RTP profile offered with what the other
  side allows.
- For one-way audio, name the missing direction, then compare where each side asked to receive with
  where the packets really go.
- A call that ends 32 seconds after it is answered never had its ACK. A call that ends at a fixed
  later time points at the session timer.
- RTCP-XR reports loss and discard separately: loss points at a lossy path, discard at jitter.
- Change one thing at a time, repeat the same test, and prove the fix in the capture.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Ladder diagram | a call's messages drawn in time order between the parties | Reading a ladder diagram |
| Final response | the status code that ends a request, and the first thing to read | Symptom 1 & 2 |
| Static payload type | a payload number that RFC 3551 fixes to one codec | Working a 488, step by step |
| Capture point | a place on the path where packets are recorded | A checklist to work every ticket the same way |
| Direction attribute | the SDP line that says whether a side sends, receives, both or neither | Working a one-way audio case |
| 64 × T1 | 32 seconds with the default T1, the limit on waiting for an ACK or an answer | Symptom 4 |
| Session timer | the agreed interval within which a call must be refreshed | Symptom 5 |
| Refresher | the side that sends the refresh | Symptom 5 |
| Display filter | a Wireshark expression that shows only the matching packets | Reading SIP in a capture |
| Loss rate, discard rate | packets the network lost, and packets that arrived but could not be played | Measuring media quality |
| RTCP-XR | extended RTCP reports, with the VoIP Metrics block | Measuring media quality |

## Check your understanding

1. Why can two callers talk normally for 32 seconds even though the SIP `ACK` never arrived?

   <details class="deeper"><summary>Answer</summary>

   Both sides already exchanged SDP offers and answers in `INVITE` and `200 OK`, so RTP audio starts
   flowing immediately. Only when the `64 × T1 = 32 s` limit of RFC 3261 §13.3.1.4 runs out without an `ACK` does
   the UAS tear down the call with `BYE`.

   </details>

2. What is the fastest way to tell the difference between a firewall blocking `REGISTER` and a wrong
   SIP password in `sngrep`?

   <details class="deeper"><summary>Answer</summary>

   A firewall or fail2ban block shows repeated `REGISTER` retransmissions with **zero responses**
   (timing out after 32 s). A wrong password shows a `401 Unauthorized` challenge followed by a
   second `REGISTER` and a `403 Forbidden` (or repeated `401`) from the registrar.

   </details>

3. Why should a packet capture record full packets (without truncating) and include both SIP ports
   (5060/5061) and the RTP UDP port range?

   <details class="deeper"><summary>Answer</summary>

   Recording full packets keeps SIP headers, SDP bodies, and RTP payloads intact. Capturing both
   SIP and RTP together lets Wireshark match the SDP negotiated ports with the actual media
   streams.

   </details>

4. In an RFC 4028 Session Timers call with `Session-Expires: 1800`, why does a broken refresh drop
   the call at 15 minutes instead of 30 minutes?

   <details class="deeper"><summary>Answer</summary>

   RFC 4028 recommends sending the session-refresh re-`INVITE` or `UPDATE` at **half** the
   `Session-Expires` interval (900 s = 15 minutes). If that refresh transaction times out with no
   `200 OK` (or receives `481 Call/Transaction Does Not Exist`), the refresher terminates the call
   immediately rather than waiting until minute 30.

   </details>

## Where you'll see this

- Every previous lesson in `ip-telephony` feeds directly into this diagnostic checklist:
  - `voip-reading-voice-over-ip-basics` & `voip-reading-voice-quality-and-qos` (jitter, loss, DSCP EF)
  - `voip-reading-sip-fundamentals` & `voip-reading-sip-call-flow` (status codes, timers, `Record-Route`, `ACK`)
  - `voip-reading-sdp-and-rtp` & `voip-reading-nat-traversal` (SDP `c=`/`m=`, `rport`, symmetric RTP)
  - `voip-reading-pbx-trunks-and-numbering` & `voip-reading-sip-security` (dial-plan contexts, Transport Layer Security (TLS)/SRTP, fail2ban)

## Reference

- [RFC 3261 §13.3.1.4](https://www.rfc-editor.org/rfc/rfc3261.html#section-13.3.1.4): the UAS retransmits 2xx until ACK, up to 64 × T1 (`64 × T1 = 32 s` waiting for `ACK`)
- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html): SIP (§12 and §13.2.2.4 the ACK follows the dialog's route set; §17.1.1.2 Timer B; §17.2.1 Timers G and H for non-2xx responses; §20.43 Warning codes 304 and 305; §21.4.26 488; §21.6 6xx global failures)
- [RFC 6026](https://www.rfc-editor.org/rfc/rfc6026.html): Correct Transaction Handling for 2xx Responses to SIP INVITE Requests (the "Accepted" state and Timer L = 64 × T1)
- [RFC 3264](https://www.rfc-editor.org/rfc/rfc3264.html): An Offer/Answer Model with SDP (§5.1 sendonly, recvonly, inactive; §6 port zero for a stream with no common format)
- [RFC 3711](https://www.rfc-editor.org/rfc/rfc3711.html): The Secure Real-time Transport Protocol (SRTP) (registers the `RTP/SAVP` profile)
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html): Address Allocation for Private Internets (10/8, 172.16/12, 192.168/16)
- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html): RTP (§6.2 5 s minimum RTCP interval; §6.4.1 receiver report fields, late packets counted as received; §11 RTCP on the next higher port)
- [RFC 3611](https://www.rfc-editor.org/rfc/rfc3611.html): RTP Control Protocol Extended Reports (RTCP XR) (§4.7 VoIP Metrics block; §4.7.1 loss vs discard rate; §4.7.5 R factor 94 toll quality, 50 or less unusable, 127 unavailable, MOS × 10; §4.7.7 jitter buffer fields; §5.1 `a=rtcp-xr`)
- [RFC 6035](https://www.rfc-editor.org/rfc/rfc6035.html): SIP Event Package for Voice Quality Reporting (`vq-rtcpxr`, PUBLISH to a collector)
- [tcpdump(1) manual page](https://www.tcpdump.org/manpages/tcpdump.1.html): `-n`, `-A`, `-r`, `-w`, `-s`, `-i`
- [sngrep(8) manual page](https://github.com/irontec/sngrep/blob/master/doc/sngrep.8): `-I`, `-O`, `-c`, `-d`, `-N`, `-q`, match expression and BPF filter
- [Wireshark display filter reference: SIP](https://www.wireshark.org/docs/dfref/s/sip.html): `sip.Method`, `sip.Status-Code`, `sip.Call-ID`, `sip.resend`
- S. Donovan and J. Rosenberg, ["Session Timers in the Session Initiation Protocol (SIP)", RFC 4028](https://www.rfc-editor.org/rfc/rfc4028.html), April 2005: §1 SIP has no keepalive, call-stateful proxies keep state when a BYE is never sent or is lost, NAT application-level gateway state and the denial-of-service risk of relying on BYE, works if either party supports it; §4 the 90 s minimum (a bit more than twice a timed-out transaction) and 1,800 s recommended; authors from Authors' Addresses (Why SIP needed a session timer at all)
- [RFC 4028](https://www.rfc-editor.org/rfc/rfc4028.html): Session Timers in the Session Initiation Protocol (SIP) (`Session-Expires`, 1,800 s recommended §4; refresh once half the interval has elapsed §7.2, §9)
- [RFC 3551](https://www.rfc-editor.org/rfc/rfc3551.html): RTP Profile for Audio and Video Conferences (static payload type 0 = PCMU, G.711 µ-law)
- [RFC 3581](https://www.rfc-editor.org/rfc/rfc3581.html): An Extension to SIP for Symmetric Response Routing (`rport`, `received`)
- [sngrep documentation](https://github.com/irontec/sngrep): Ncurses SIP Messages flow viewer
- [Wireshark User's Guide — Telephony](https://www.wireshark.org/docs/wsug_html_chunked/ChTelVoipCalls.html): VoIP Calls Flow Sequence and RTP Stream Analysis
- [SIPp documentation](https://sipp.sourceforge.net/doc/reference.html): SIP traffic generator and test tool (`-sn uac`, `-sn uas`)
