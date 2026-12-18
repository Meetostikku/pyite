# Troubleshooting VoIP: from symptom to packet capture and ladder diagram

Every Internet Protocol (IP) telephony problem sounds dramatic to the caller: "phones won't
register", "I can't hear them", or "every call hangs up after half a minute". Yet almost every
Voice over IP (VoIP) fault leaves a clear fingerprint in a packet capture.

Because **Session Initiation Protocol (SIP)** messages are plain text and **Real-time Transport
Protocol (RTP)** packets carry sequence numbers and timestamps, you never have to guess. You can
work bottom-up from network reachability to audio quality—or jump straight from the caller's
symptom to the exact check that isolates it. This lesson walks through:

- a five-layer method and symptom flowchart from complaint to root cause;
- the classic failure signatures: no registration, no ring, one-way audio, the 32-second drop, and
  the 15-minute drop;
- how to read **ladder diagrams** (time-ordered SIP call flows grouped by `Call-ID`) with `sngrep`,
  Wireshark, and `sipp`.

## A method: from symptom to root cause

**The problem.** Opening a 50,000-packet capture without a plan makes it easy to blame Quality of
Service (QoS) for a Network Address Translation (NAT) bug, or blame the carrier for a local Private
Branch Exchange (PBX) dial-plan error.

**The fix.** Check the five layers from the ground up—or follow the symptom straight to the layer
that owns it:

```figure
type: stack
title: "The five-layer VoIP troubleshooting stack"
note: "Always confirm lower layers before debugging higher ones; separate signalling faults from media faults."
layers:
  - {name: "5. RTP Media & QoS", note: "Both directions flowing? Jitter, loss, DSCP EF, codec playback"}
  - {name: "4. SDP Negotiation", note: "c= public/routable? m=audio port open? Common codec & DTMF?"}
  - {name: "3. SIP Signalling", note: "Response codes (401/403/404/488/503), Contact, Record-Route, ACK"}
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
title: "No ring: reading 404 Not Found vs 488 Not Acceptable Here"
text: "Two failed calls look identical to the user ('it didn't ring'), yet the SIP response code immediately separates a routing fault from a codec/SRTP mismatch."
simplifies: "One PBX/proxy in front of Bob's phone."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    pbx: {at: [260, 120], kind: pbx, label: "PBX / proxy"}
    bob: {at: [480, 120], kind: phone, label: "bob"}
  links: [alice-pbx, pbx-bob]
tables:
  "Failed call triage":
    columns: [status code, meaning, where to fix]
    rows: []
simulate:
  - caption: "404 Not Found: the PBX never even sends INVITE to Bob because Bob's registration expired or the dialled number matched no dial-plan pattern."
    send:
      - path: [alice, pbx]
        label: "INVITE 1009"
        color: "#1c7ed6"
      - path: [pbx, alice]
        label: "404 Not Found"
        color: "#c92a2a"
        at: 0.6
        pdu: {proto: SIP 404, Cause: "No binding or dialplan match"}
    tables: {"Failed call triage": {set: [["404 Not Found", "user/route unknown", "check registration & dialplan"]]}}
  - caption: "488 Not Acceptable Here: Bob's phone received the INVITE, parsed Alice's SDP, and rejected it — either no common codec (e.g. G.729 vs G.711) or SRTP required (RTP/SAVP vs RTP/AVP)."
    send:
      - path: [alice, pbx, bob]
        label: "INVITE (SDP: RTP/SAVP)"
        color: "#1c7ed6"
      - path: [bob, pbx, alice]
        label: "488 Not Acceptable"
        color: "#e8590c"
        at: 0.7
        pdu: {proto: SIP 488, Cause: "Codec or SRTP profile mismatch"}
    tables: {"Failed call triage": {set: [["488 Not Acceptable", "SDP rejected", "align codecs or SRTP/AVP"]]}}
  - caption: "What you end with: the user saw the same thing twice, but 404 sends you to the registration and dial plan, and 488 to the SDP. The status code names the layer before you open a single packet."
```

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

## Symptom 4: Calls dropping at 32 seconds (missing `ACK`)

The caller's Acknowledgement (`ACK`) confirms the callee's `200 OK`. Without it, the callee cannot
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
text: "Bob answers 200 OK with a private Contact IP (10.0.0.50). Audio works for 32 seconds while Bob retransmits 200 OK, until Bob gives up waiting for ACK and sends BYE."
simplifies: "Proxy did not insert Record-Route and did not fix Bob's private Contact URI; the 200 OK retransmits and the RTP audio are not drawn. Bob's NAT is left out: the direct alice–bob line is the path in-dialog requests take without Record-Route."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    proxy: {at: [260, 40], kind: server, label: "proxy (no RR)"}
    bob: {at: [480, 120], kind: phone, label: "bob (NAT 10.0.0.50)"}
  links: [alice-proxy, proxy-bob, alice-bob]
tables:
  "Bob's 200 OK and the wait for ACK":
    columns: [time, event, state]
    rows: []
simulate:
  - caption: "At t = 0 s, Bob answers 200 OK with Contact: sip:bob@10.0.0.50 (his private LAN IP). The response returns via the proxy's Via header, and RTP audio starts flowing!"
    send:
      - path: [bob, proxy, alice]
        label: "200 OK (Contact: 10.0.0.50)"
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Contact: "sip:bob@10.0.0.50", ACK wait: "up to 32 s"}
        tag: [Contact, ACK wait]
    tables: {"Bob's 200 OK and the wait for ACK": {set: [["0.0 s", "sent 200 OK", "awaiting ACK"]]}}
  - caption: "With no Record-Route, Alice sends ACK straight to Bob's Contact (10.0.0.50). That private IP is unroutable, so the ACK is lost. Meanwhile both callers talk normally over RTP, and Bob keeps resending 200 OK (0.5 s, 1 s, 2 s, then every 4 s)."
    send:
      - path: [alice, bob]
        label: "ACK → 10.0.0.50"
        color: "#c92a2a"
        drop: "private Contact IP"
        pdu: {proto: SIP ACK, Req-URI: "sip:bob@10.0.0.50", Result: "dropped!"}
    tables: {"Bob's 200 OK and the wait for ACK": {set: [["0.5–31.5 s", "200 OK resent 10 times", "still no ACK"]]}}
  - caption: "At t = 32 s, the 64 × T1 (64 × 500 ms) limit expires on Bob's phone. Bob concludes the handshake failed and sends BYE, straight to Alice's Contact, hanging up an active conversation at 32 seconds. What you end with: the cause is the unreachable Contact, not the audio; Record-Route on the proxy or NAT handling of Contact fixes it."
    send:
      - path: [bob, alice]
        label: "BYE (no ACK in 32 s)"
        color: "#c92a2a"
        pdu: {proto: SIP BYE, Reason: "no ACK in 64 × T1"}
    ports: {bob:proxy: {text: "dropped @ 32 s", tone: bad}}
    tables: {"Bob's 200 OK and the wait for ACK": {set: [["32.0 s", "gave up → BYE", "call dropped!"]]}}
```

## Symptom 5: Calls dropping at 15 or 30 minutes (Session Timers)

**The problem.** What if calls pass the 32-second mark, sound clear, and then drop like clockwork
at **15 minutes (900 s)** or **30 minutes (1,800 s)**?

**The mechanism.** **RFC 4028 (Session Timers in SIP)** stops zombie calls from billing forever if
a phone loses power without sending `BYE`. During `INVITE` and `200 OK`, the two sides agree on a
`Session-Expires: 1800;refresher=uac` header (default 30 minutes).

At **half that interval (900 s = 15 minutes)**, the designated refresher sends an in-dialog
**re-`INVITE`** or **`UPDATE`** to prove the call is still alive. If that refresh fails—because a
firewall closed an idle Transmission Control Protocol (TCP) or UDP signalling pinhole after
10 minutes, or a proxy dropped out of the Route Set—the refresher sends `BYE` and ends the call.

```show
title: "The 15-minute drop: RFC 4028 Session Timer refresh fails at 900 s"
text: "A call negotiates Session-Expires: 1800. At 15 minutes (halfway), the PBX sends a refresh re-INVITE, hits a timed-out NAT pinhole, and tears down the call."
simplifies: "The first 15 minutes of normal conversation are not drawn; the 32 s between the lost refresh and the BYE are one step."
stage:
  nodes:
    pbx: {at: [40, 120], kind: pbx, label: "PBX (refresher)"}
    nat: {at: [420, 120], label: "NAT (pinhole idle)"}
    phone: {at: [740, 120], kind: phone, label: "remote phone"}
  links: [pbx-nat, nat-phone]
tables:
  "RFC 4028 Session Timer (1800 s)":
    columns: [time, event, outcome]
    rows: [["0:00", "200 OK (SE: 1800)", "call up, refresh at 15:00"]]
simulate:
  - caption: "At 15:00 (900 s, half of 1800 s), the PBX sends a session-refresh re-INVITE. Because no SIP keepalives ran during the call, the NAT router expired its UDP 5060 pinhole!"
    send:
      - path: [pbx, nat]
        label: "re-INVITE (refresh)"
        color: "#e8590c"
        drop: "NAT SIP pinhole expired"
        pdu: {proto: SIP re-INVITE, Session-Expires: 1800, Time: "15:00 (900 s)"}
    ports: {nat:pbx: {text: "SIP pinhole dead", tone: bad}}
    tables: {"RFC 4028 Session Timer (1800 s)": {set: [["15:00", "re-INVITE dropped", "no answer (Timer B runs)"]]}}
  - caption: "After 32 s with no answer to the refresh (Timer B), the PBX decides the phone is gone and sends BYE, which the dead pinhole also swallows. The PBX ends its side; the user hears the call drop at about 15 minutes. Fix: SIP keepalives through the NAT (OPTIONS or CRLF), or make the phone behind the NAT the refresher, so its own refresh reopens the pinhole."
    send:
      - path: [pbx, nat]
        label: "BYE"
        color: "#c92a2a"
        drop: "pinhole expired"
    ports: {pbx:nat: {text: "dropped @ 15 m", tone: bad}}
    tables: {"RFC 4028 Session Timer (1800 s)": {set: [["15:32", "refresh failed → BYE", "call dropped!"]]}}
```

## The VoIP troubleshooting toolkit

Three open-source tools cover most real-world VoIP debugging:

1. **`sngrep` (live SIP ladder in the terminal):** captures SIP traffic on a Kamailio, Asterisk, or
   FreeSWITCH host and groups every live call by `Call-ID`. Press Enter on a call to open its ladder
   diagram, and press `F2` to save that call to a `.pcap` capture file.
2. **`tcpdump` + Wireshark:** to inspect both signalling and audio together, record full packets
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
   | `'port 5060 or port 5061 or udp portrange 10000-20000'` | Capture filter keeping only SIP signalling (5060/5061) and RTP media UDP ports (10000–20000) |

   Open `voip-call.pcap` in Wireshark to inspect both signalling and audio:
   - **Telephony → VoIP Calls → Flow Sequence:** draws the complete SIP and RTP ladder diagram.
   - **Telephony → RTP → RTP Streams → Analyze:** reports **Max Delta** (gap between packets,
     normally ~20 ms), **Max Jitter** (ms), **Lost Packets (%)**, and **Sequence Errors**. On
     unencrypted RTP, **Play Streams** lets you listen to what the user heard.
3. **`sipp` (repeatable SIP test generator):** instead of asking a user to "call again and tell me
   if it drops", `sipp` plays scripted User Agent Client (UAC) or UAS scenarios against your proxy
   or PBX so you can reproduce exact status codes and timer behaviour on demand. Its `-sn` option
   (scenario name) picks one of the built-in scenarios: `-sn uac` makes `sipp` place calls, and
   `-sn uas` makes it answer them, so two copies of `sipp` can stand in for the two phones.

```show
title: "Reproducing and verifying a fix with sipp and sngrep"
text: "Use sipp as a scripted UAC and UAS across a proxy while sngrep captures the ladder, confirming 200 OK + ACK succeeds cleanly."
simplifies: "A test run in a lab, not production traffic; the 100 Trying, 180 Ringing and the 200 OK to BYE are not drawn, and the call length is whatever the test sets, as long as it passes 32 s."
stage:
  nodes:
    uac: {at: [40, 120], kind: host, label: "sipp (UAC)"}
    proxy: {at: [260, 120], kind: server, label: "Kamailio + sngrep"}
    uas: {at: [480, 120], kind: host, label: "sipp (UAS)"}
  links: [uac-proxy, proxy-uas]
tables:
  "sipp test run":
    columns: [step, sipp counter, sngrep check]
    rows: []
simulate:
  - caption: "sipp UAC sends an INVITE through Kamailio (now configured with record_route() and fixed NAT Contact) to sipp UAS, which replies 200 OK."
    send:
      - path: [uac, proxy, uas]
        label: "INVITE (sipp)"
        color: "#1c7ed6"
      - path: [uas, proxy, uac]
        label: "200 OK (+RR)"
        color: "#2b8a3e"
        at: 0.7
    tables: {"sipp test run": {set: [["Setup", "1 call active", "Record-Route present"]]}}
  - caption: "sipp UAC sends ACK through the proxy (its Route header now names it), keeps the call up longer than 32 seconds, and sends BYE. sipp counts 0 failed calls, and sngrep shows ACK right after 200 OK with no repeated 200 OKs. What you end with: proof the fix works, without asking a user to call again."
    send:
      - path: [uac, proxy, uas]
        label: "ACK (via Route)"
        color: "#2b8a3e"
        pdu: {proto: sipp Verify, ACK: "arrived via Route", Duration: "> 32 s", Failed: 0}
      - path: [uac, proxy, uas]
        label: "BYE (after > 32 s)"
        color: "#c92a2a"
        at: 0.8
    ports: {proxy:uas: {text: "verified OK", tone: ok}}
    tables: {"sipp test run": {set: [["Verify", "1 passed, 0 failed", "ACK & BYE clean"]]}}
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
the SIP signalling is clean — move immediately to Wireshark's RTP Stream Analysis to inspect media.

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
    why: "The default RFC 4028 session interval is 1,800 s, refreshed at half the interval (900 s = 15 minutes). If a NAT pinhole expired or routing broke, the refresh fails and tears down the call."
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
    why: "Both G.711 and G.729 use 20 ms packetisation by default; delta and jitter measure arrival timing, not codec type."
```

*In the labs:* `voip-troubleshooting` works three tickets on a two-office phone system (a phone that
won't register, calls between the offices that fail, calls where one side hears nothing), and
`voip-troubleshooting-2` three from a branch behind NAT (sound in one direction only, calls that cut off
after half a minute, a menu that never hears the digits), from the symptom to the cause with captures and
the PBX's own log.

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

- Every previous lesson in `24-ip-telephony` feeds directly into this diagnostic checklist:
  - `voip-reading-voice-over-ip-basics` & `voip-reading-voice-quality-and-qos` (jitter, loss, DSCP EF)
  - `voip-reading-sip-fundamentals` & `voip-reading-sip-call-flow` (status codes, timers, `Record-Route`, `ACK`)
  - `voip-reading-sdp-and-rtp` & `voip-reading-nat-traversal` (SDP `c=`/`m=`, `rport`, symmetric RTP)
  - `voip-reading-pbx-trunks-and-numbering` & `voip-reading-sip-security` (dial-plan contexts, Transport Layer Security (TLS)/SRTP, fail2ban)

## Reference

- [RFC 3261 §13.3.1.4](https://www.rfc-editor.org/rfc/rfc3261#section-13.3.1.4): the UAS retransmits 2xx until ACK, up to 64 × T1 (`64 × T1 = 32 s` waiting for `ACK`)
- [RFC 4028](https://www.rfc-editor.org/rfc/rfc4028): Session Timers in the Session Initiation Protocol (SIP) (`Session-Expires`, default 1,800 s, refresh at half-interval)
- [sngrep documentation](https://github.com/irontec/sngrep): Ncurses SIP Messages flow viewer
- [Wireshark User's Guide — Telephony](https://www.wireshark.org/docs/wsug_html_chunked/ChTelVoipCalls.html): VoIP Calls Flow Sequence and RTP Stream Analysis
- [SIPp documentation](https://sipp.sourceforge.net/doc/reference.html): SIP traffic generator and test tool (`-sn uac`, `-sn uas`)
