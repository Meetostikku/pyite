# Series brief: the telephone network (PSTN), reading lessons

For the agent writing this series with [docs/prompts/READING_AGENT.md](prompts/READING_AGENT.md).
User, 2026-12-10: a series that primes learners on the public switched telephone network before the IP
telephony series ([VOIP_SERIES.md](VOIP_SERIES.md)): POTS, digital voice, T1/E1 and ISDN, told as a history that leads into IP telephony and then SIP. "Those
fundamentals are important." Read-only lessons with simulation cards, like the networking readings.

- **Worktree and branch:** `~/Workspace/wt-voip`, branch `voip-workbooks`. Never touch `~/Workspace/pyite`.
- **Report:** `~/Workspace/pyite-agents/vo-pstn.report.md`.
- **Don't edit** `labs/areas.yaml` or `labs/24-ip-telephony/` (the SIP series; the area `voip` is already
  there). Claude renumbers the SIP module after this one when reviewing.

## Module

- `labs/22-pstn/` would clash with `22-security`: use **`labs/23-pstn/`**. `module.yaml`:
  `title: "The telephone network (PSTN)"`, `track: voip`, `area: voip`, `after: 04-ip-services`.
- Lesson folders `NN-reading-<slug>`, lab ids `pstn-reading-<slug>`.
- Each lesson ends with one line on where the idea lives on in VoIP (for example, a DS0 is why G.711 is
  64 kbit/s; Q.931 call states map onto SIP's), pointing to the SIP series.

## Lessons, in order

The series tells one story (user, 2026-12-10): a history of telephony, then how the telephone network works,
then the move to IP telephony, which leads straight into the SIP series. Adjust titles if the research says
so; keep the scope and the order.

1. **`a-history-of-telephony`**: the story from Bell's 1876 patent and the first exchanges to today, told
   through the problems each step solved: manual switchboards and operators, Strowger's automatic switch
   (why it was invented), rotary dialling, crossbar, long distance and loading coils, the Bell System and
   its break-up, electronic and stored-program switching, digital transmission (T1 in the 1960s), touch-tone,
   out-of-band signalling, ISDN, cellular in outline, and the first voice over IP. A timeline figure or card,
   and a simulation of a call through a manual switchboard versus a Strowger switch. Dates and claims only
   from cited histories (for example AT&T and IEEE histories, the Smithsonian, ITU's history pages).
2. **`how-the-phone-network-works`**: circuit switching versus packet switching, the local loop, central
   offices and the switching hierarchy, tandem and toll switches, the numbering plan (E.164, the North
   American Numbering Plan and an international example), why a call reserves a path for its whole length.
3. **`pots-the-analog-line`**: plain old telephone service on a copper pair: talk battery (−48 V), loop
   current and off-hook detection, dial tone, rotary pulses and DTMF (the 4×4 tone grid), ringing voltage
   and cadence, the two-wire to four-wire hybrid and where echo comes from, loading coils and loop length.
4. **`digital-voice-and-tdm`**: why digitise, Nyquist and the 8 kHz sampling rate for a 300–3400 Hz
   channel, 8-bit companding (μ-law and A-law, G.711), the 64 kbit/s DS0, time-division multiplexing and
   frame timing (125 µs), clocking and slips.
5. **`t1-and-e1`**: the T1 (DS1) frame (24 channels plus a framing bit, 193 bits, 1.544 Mbit/s), D4 and ESF
   superframes, AMI and B8ZS line coding, robbed-bit signalling; the E1 frame (32 timeslots, 2.048 Mbit/s,
   timeslot 0 framing, timeslot 16 signalling, HDB3); channel banks; the DS3 and SONET in outline.
6. **`isdn-bri-and-pri`**: why ISDN (end-to-end digital, out-of-band signalling on a D channel), BRI 2B+D
   and PRI 23B+D / 30B+D, the reference points (S/T, U), Q.921 (LAPD) and Q.931 messages (SETUP, CALL
   PROCEEDING, ALERTING, CONNECT, DISCONNECT, RELEASE, RELEASE COMPLETE) with a full call ladder, cause
   codes, PRI as the classic PBX trunk.
7. **`ss7-signalling-between-switches`**: in-band signalling and its problems (tones, fraud), common
   channel signalling, SS7's parts (SSP, STP, SCP; MTP, ISUP, SCCP, TCAP), an ISUP call (IAM, ACM, ANM, REL,
   RLC), database lookups (toll-free, number portability) in outline.
8. **`the-road-to-ip-telephony`**: why voice moved to IP (one network, cost, features), the first internet
   phones, H.323 (ITU-T, a whole suite: H.225, H.245, gatekeepers) and why it felt heavy, MGCP and
   H.248/Megaco (a call agent controlling dumb gateways), media and signalling gateways joining the PSTN
   (mapping Q.931 and ISUP to the new protocols in outline), SIP's arrival from the IETF (RFC 2543 in 1999,
   RFC 3261 in 2002) and why it won, T.38 fax in outline, and how the old network is being retired. Ends by
   handing over to the SIP series' first lesson.

## Simulation ideas (a start, not a limit)

Everything here is a simulation, so use imagery freely (user, Dec 10): icon nodes for phones, operators,
switchboards, exchanges, channel banks and PBXs, your own SVG icons for things with no built-in one, and
animations on every flow, just like the networking readings.


Off-hook, dial tone, DTMF digits and the switch's digit collection; ringing and answer on the line with
loop current in a table; sampling and quantising a waveform into DS0 bytes; a T1 frame filling 24
timeslots every 125 µs with the framing bit; robbed-bit signalling stealing the 8th bit in frames 6 and
12; a Q.931 call ladder between a PBX and the CO over a PRI's D channel, with call states in a table; an
ISUP IAM/ACM/ANM/REL/RLC call across two switches and an STP; a gateway turning a Q.931 SETUP into a SIP
INVITE.

## Sources to start from

ITU-T H.323, H.225.0 and H.245; RFC 3435 (MGCP); ITU-T H.248.1 (Megaco); RFC 2543 and 3261 (SIP's history); ITU-T E.164 (numbering), G.711 (PCM, μ-law and A-law), Q.23/Q.24 (DTMF), G.704 (frame structures for
1544 and 2048 kbit/s), G.703 (interfaces and line codes), I.430 and I.431 (BRI and PRI layer 1), Q.921
(LAPD), Q.931 (ISDN call control), Q.850 (cause values), Q.700–Q.764 (SS7 and ISUP), T.38 (fax over IP);
ANSI T1.403 (ESF) and T1.107; RFC 3398 (ISUP and SIP mapping), RFC 4497 (QSIG and SIP), RFC 3372
(SIP-T); the NANPA documentation for the North American Numbering Plan; Telcordia GR-57 / GR-506 for
loop and ringing values where open sources cite them. Prefer free, citable sources; where only a
paywalled standard has a value, say so in the report rather than guessing.
