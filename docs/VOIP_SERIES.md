# Series brief: IP telephony (SIP), reading lessons

For the agent writing this series with [docs/prompts/READING_AGENT.md](prompts/READING_AGENT.md).
User, 2026-12-10: draft the read-only workbooks first, with simulation cards like the networking
readings; hands-on labs follow in a later step, with Claude. Scope from [ROADMAP.md](ROADMAP.md)
(the VoIP bullet).

- **Worktree and branch:** `~/Workspace/wt-voip`, branch `voip-workbooks`. Never touch `~/Workspace/pyite`.
- **Report:** `~/Workspace/pyite-agents/vo-voip.report.md`.

## Module

- `labs/24-ip-telephony/module.yaml`: `title: "IP telephony (SIP)"`, `track: voip`, `area: voip`,
  `after: 23-pstn`.
- `labs/areas.yaml`: a new area `id: voip`, `title: Telephony`, after `automation`.
- Lesson folders `NN-reading-<slug>`, lab ids `voip-reading-<slug>`.
- Where a later hands-on lab will use open-source pieces (Kamailio or OpenSIPS as the proxy, Asterisk or
  FreeSWITCH as the PBX, `sipp` or `pjsua` (pjproject) as phones), one "Coming in the labs" line is enough.

## Lessons, in order

Adjust titles if the research says so; keep the scope.

1. **`voice-over-ip-basics`**: sampling and codecs (G.711, G.729, Opus), packetisation, bandwidth per call
   with every header counted, latency, jitter, loss, jitter buffers, MOS and the E-model in outline.
2. **`sip-fundamentals`**: user agents, proxies, registrars, redirect servers, B2BUAs; SIP URIs; requests
   and response classes; transactions versus dialogs; REGISTER with digest authentication.
3. **`sip-call-flow`**: a whole call ladder (INVITE, 100, 180, 200, ACK, RTP, BYE, 200), Via, Route and
   Record-Route, CANCEL, re-INVITE (hold), forking.
4. **`sdp-and-rtp`**: SDP offer/answer, codec negotiation, RTP and RTCP headers field by field, payload
   types, DTMF (RFC 4733 events versus SIP INFO versus in-band).
5. **`nat-traversal`**: why one-way audio happens, `rport` and `received`, symmetric RTP, STUN, TURN, ICE,
   SBCs and media anchoring.
6. **`voice-quality-and-qos`**: DSCP EF for media and CS5 (RFC 4594) or CS3 (common vendor practice) for signalling, queuing for voice (link to
   the QoS module, `labs/11-qos`), measuring jitter and loss with RTCP, what each impairment sounds like.
7. **`pbx-trunks-and-numbering`**: what a PBX does (Asterisk, FreeSWITCH), dial plans, SIP trunks to a
   provider, E.164, ENUM, caller ID and P-Asserted-Identity, emergency calling in outline.
8. **`sip-security`**: SIP over TLS, SRTP (SDES and DTLS-SRTP), digest weaknesses, toll fraud, SIP
   scanning, registration hijack, STIR/SHAKEN in outline.
9. **`troubleshooting-voip`**: a method from symptom to cause (no registration, no ring, one-way audio,
   choppy audio, calls dropping at 30 s or after 15 minutes), the tools (sngrep, tcpdump and Wireshark's
   VoIP analysis, sipp), reading a ladder diagram.

## Simulation ideas per lesson (a start, not a limit)

Registration with a 401 challenge and the registrar's binding table; a call through a proxy with
Record-Route, dialog state on both phones; a CANCEL racing a 200; offer/answer picking a codec; RTP
sequence and timestamp with a jitter buffer filling and draining; a NAT mapping table and one-way audio,
then the same call fixed by rport and symmetric RTP; ICE candidate pairs being checked; a trunk call with
P-Asserted-Identity; a SIP scanner's REGISTER sweep and the fail2ban-style block; a call dropping at 32 s
because the ACK never arrives.

## Sources to start from

RFC 3261 (SIP), 3263 (locating SIP servers), 3264 (offer/answer), 8866 (SDP), 3550 and 3551 (RTP, RTCP,
profiles), 4733 (DTMF events), 3581 (rport), 8489 (STUN), 8656 (TURN), 8445 (ICE), 3711 (SRTP), 4568
(SDES), 5763 and 5764 (DTLS-SRTP), 8446 (TLS 1.3), 3325 (P-Asserted-Identity), 6116 (ENUM), 8224/8225/8588
(STIR/SHAKEN), 6716 (Opus); ITU-T G.711, G.729, G.114, G.107 (E-model), P.800 (MOS); RFC 4594 (DSCP for
telephony); the Asterisk, FreeSWITCH, Kamailio, OpenSIPS, pjproject (pjsua) and SIPp documentation.

## Later (user, 2026-12-10): an end-to-end lab

Some day, a lab that joins the networking labs and telephony end to end: phones on access LANs (VLANs,
DHCP options for the phones, QoS marking at the edge), across a routed or MPLS core, to a PBX and a SIP
trunk at the internet edge, with NAT, firewalls and voice QoS all in play, so a call touches every layer the
course teaches. Not part of this drafting step; the readings may point forward to it in one line at most.

## Hands-on labs (Claude, from 2026-12-11)

One lab image, `pyite/voip` (`images/voip`): the host node plus Asterisk, Kamailio, SIPp, sngrep and
`pjsua` (built from pjproject's source: Alpine packages only its libraries). The `phone` command on a
phone node drives pjsua. Planned order, one at a time, each measured before its workbook is written:

1. `voip-sip-registration-and-first-call` (done): REGISTER and digest auth, a call through Asterisk,
   SDP offer/answer, RTP sizes, direct media on and off.
2. `voip-rtp-quality-jitter-and-loss` (done), RTP and codecs under impairment: netem jitter and loss on the path, RTCP reports, what the
   jitter buffer hides.
3. `voip-sip-proxy-kamailio` (done), a SIP proxy in front of the PBX: Kamailio as registrar and proxy, record-route on and off.
4. `voip-sip-trunk-between-pbxs` (done), a SIP trunk between two PBXs, with dial plans and numbering.
5. A troubleshooting lab after these.
