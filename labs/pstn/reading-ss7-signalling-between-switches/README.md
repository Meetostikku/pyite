# SS7: common-channel signaling between telephone switches

## Introduction

**What it is.** In the previous lesson, **Integrated Services Digital Network (ISDN) Q.931** connected a
customer's Private Branch Exchange (PBX) to its local Central Office (CO), the carrier's local
switch. Once a call enters the carrier's core network, though, it may cross several tandem switches,
toll offices and competing carriers before it reaches the far phone.

The protocol that connects those switches is **Signaling System No. 7 (SS7)**. It also powers
toll-free `800` numbers, Caller ID, and keeping your phone number when you change carriers. The
International Telecommunication Union Telecommunication Standardization Sector (ITU-T) defines it
in the **Q.700–Q.764** series.

**Where it came from.** The first lesson, `pstn-reading-a-history-of-telephony`, told how in-band
tones tied up trunks and could be forged with a blue box, and how the Bell System moved call setup
onto a separate network. SS7 is the international standard that came out of that move. Part 1 of
this lesson shows why in-band signaling had to go, then tells the story of the first link of the Bell
System's common-channel signaling, between Madison and Chicago in May 1976.

**Where this lesson fits.** This is the seventh lesson of the telephone network (PSTN) module. ISDN
in `pstn-reading-isdn-bri-and-pri` signals between a customer and the carrier; SS7 signals between
the carriers' switches. It also shows the database lookup behind the number
portability that `pstn-reading-how-the-phone-network-works` introduced. The last lesson of the module,
`pstn-reading-the-road-to-ip-telephony`, shows how gateways carry SS7 calls into IP telephony.

## Before you start

This lesson assumes the earlier ones in this series: the switching hierarchy and number portability,
the 64 kbit/s timeslots of a T1 or E1, and ISDN's call messages and cause codes. You should also know in
outline how a router forwards packets by destination address, because SS7 does something similar.

## Concepts for this lesson

These are the terms the lesson uses. Each section below explains them in more depth.

- **In-band signaling:** trunk control tones, such as 2600 Hz, sent down the same audio path that
  carries speech.
- **Common Channel Signaling (CCS):** call-control messages moved onto a separate packet network
  that subscribers cannot reach.
- **Service Switching Point (SSP):** a voice switch that speaks SS7, such as a Class 5 end office
  or a tandem. It starts, ends or passes on calls over voice trunks.
- **Signal Transfer Point (STP):** a highly reliable packet router in the SS7 network. STPs come in
  redundant mated pairs. They forward SS7 messages between switches and databases.
- **Service Control Point (SCP):** a central SS7 database. Switches query it for toll-free number
  translation, Local Number Portability (LNP) and other "intelligent network" services.
- **Message Transfer Part (MTP):** SS7's lower transport layers. MTP1 is the physical link, MTP2 the
  data link, and MTP3 routes by **Point Code**, the SS7 address of a node.
- **ISDN User Part (ISUP):** the SS7 call-control protocol. It reserves and releases voice circuits
  between switches. Its main messages are the Initial Address Message (`IAM`), Address Complete
  Message (`ACM`), Answer Message (`ANM`), Release (`REL`) and Release Complete (`RLC`).
- **SCCP and TCAP:** the Signaling Connection Control Part (SCCP) and the Transaction Capabilities
  Application Part (TCAP). SCCP routes a query to the right database by its dialed digits
  (global-title routing). TCAP carries the request and its reply.

## Why in-band signaling had to go

Before CCS, long-distance trunks signaled call state by playing audible tones straight down the
voice channel. In North America, an idle trunk carried a steady **2600 Hz** tone. Seizing the trunk
turned the tone off, and multi-frequency (MF) tones then sent the digits.

That caused three serious problems:

1. **Slow setup and wasted trunks.** A call had to seize a whole voice circuit across the country
   just to send its digits. If the far phone was busy, that path had been tied up for seconds for
   nothing.
2. **No signaling during a call.** There was no easy way to pass extra data, such as Caller ID,
   redirect reasons or database lookups, while people were talking.
3. **Toll fraud ("phone phreaking").** The 2600 Hz control tone lived in the same audio band as the
   caller's microphone. So anyone with a tone generator (a "blue box") could cheat:
   - dial a free number;
   - blow 2600 Hz into the handset, so the distant toll switch dropped the far leg but kept the
     trunk open;
   - play MF tones to dial anywhere in the world, for free.

```show
title: "The in-band signaling flaw: 2600 Hz tone fraud"
text: See why carrying trunk control inside the voice path allowed a caller to hijack a long-distance trunk.
simplifies: Classic Bell System single-frequency 2600 Hz trunk supervision; MF key-pulse and start tones are condensed.
stage:
  nodes:
    caller: {at: [40, 120], kind: phone, label: "Caller (blue box)"}
    eo: {at: [200, 120], kind: exchange, label: "Local CO"}
    toll: {at: [370, 120], kind: exchange, label: "Toll switch"}
    far: {at: [530, 120], kind: phone, label: "International"}
  links:
    - caller-eo
    - {eo-toll: "in-band"}
    - toll-far
tables:
  "toll switch view":
    columns: [event, "trunk state", billing]
    rows:
      - ["dial toll-free", connected, "$0.00"]
simulate:
  - caption: "Caller dials a toll-free number. Local CO opens an in-band trunk to the Toll switch and starts $0 billing."
    send:
      - {path: [caller, eo, toll], label: "free call", color: "#1c7ed6"}
  - caption: "Caller plays a 2600 Hz tone into the mouthpiece. Because control shares the voice band, the Toll switch mistakes it for an on-hook disconnect and resets its outgoing trunk — while Local CO still sees a free call."
    send:
      - {path: [caller, eo, toll], label: "2600 Hz spoof", color: "#c92a2a", pdu: {proto: In-band SF, Tone: "2600 Hz", Source: "Caller audio!"}}
    tables: {"toll switch view": {set: [["2600 Hz heard", "seized · ready", "still $0 at CO"]]}}
    ports: {toll:eo: {text: "hijacked", tone: bad}}
  - caption: "Caller plays MF trunk digits to route an international call directly through the Toll switch without Local CO billing it."
    send:
      - {path: [caller, eo, toll, far], label: "MF digits -> free call", color: "#c92a2a"}
```

SS7 moved signaling onto a **separate packet-switched network**. Subscriber lines can never inject
audio into it. That ended in-band tone fraud on every trunk SS7 reached. It also made setup faster:
the whole number crosses in one message, instead of tones played out on each trunk in turn.

The change had to wait for electronic, stored-program switches, whose processors could talk to each
other directly. The Bell System's first version, Common Channel Interoffice Signaling (CCIS), went into
service in 1976, and Bell Labs expected a typical three-trunk toll call to set up in 1 to 2 seconds
instead of about 10.

### Madison to Chicago, May 1976

Bell Labs engineers knew these flaws for years. Writing in 1978, A. E. Ritchie and J. Z. Menard
listed them: in-band tones carried few signals, were open to interference and fraud, and needed
costly equipment at both ends of every voice channel.

But tone signaling suited the electromechanical switches it served, and a vast investment sat in that plant. The chance to
change came with electronic, stored-program switches, under development from the early 1960s,
whose processors could talk to each other directly.

**The decision: take signaling off the voice trunks entirely and let switch processors exchange
data messages over their own links.** In May 1976, Common Channel Interoffice Signaling (CCIS)
first linked the No. 4A toll crossbar office in Madison, Wisconsin, to the first No. 4 Electronic
Switching System toll office in Chicago. Its signaling links ran at 2,400 bit/s through pairs of Signal
Transfer Points. The International Telegraph and Telephone Consultative Committee (CCITT) specified an
almost identical international system, Signaling System No. 6; SS7 followed.

The CCITT (today's ITU-T) specified Signaling System No. 6 before SS7, and then defined SS7 in its
Q.700-series recommendations. The ITU archive lists the 1988 edition of Q.700 as "Introduction to CCITT
Signalling System No. 7" ([ITU-T Q.700](https://www.itu.int/rec/T-REC-Q.700)). Sources disagree on
the exact year of the first SS7 text, so this lab does not give one.

C. A. Dahlbom and J. S. Ryan put numbers on the gain. A typical toll call across three trunks took
about 10 seconds to set up with tones; with CCIS and electronic switches, about 1 to 2 seconds.
And with trunk control separated from the voice path, they wrote, fraudulent manipulation is
eliminated wherever CCIS runs.

```show
title: "May 1976: call setup moves off the voice trunk"
text: Step through a toll call set up with in-band tones, then with CCIS messages through a Signal Transfer Point.
simplifies: One toll trunk and one STP stand for the toll network and its mated STP pairs; the 10 s and 1–2 s figures are Bell Labs' 1978 estimates for a typical call across three trunks.
stage:
  nodes:
    mad: {at: [40, 200], kind: exchange, label: "Madison (crossbar)"}
    chi: {at: [600, 200], kind: exchange, label: "Chicago (electronic)"}
    stp: {at: [320, 40], kind: server, label: Signal Transfer Point}
  links: [{mad-chi: voice trunk}, {mad-stp: "2,400 bit/s"}, stp-chi]
simulate:
  - caption: "With in-band signaling, Madison seizes the voice trunk and plays tones down it to send each digit. The trunk is tied up before anyone talks."
    send:
      - {from: mad, to: chi, label: "MF digit tones", color: "#e8590c"}
    ports: {mad:chi: {text: trunk seized, tone: warn}}
  - caption: "Across a typical three-trunk toll call this took about 10 seconds. The tones share the band with the caller's voice, so anyone who could play them could tamper."
    ports: {chi:mad: {text: "≈ 10 s setup", tone: bad}}
  - caption: "May 1976: Madison's processor sends the whole call setup as one data message over a 2,400 bit/s link, through an STP, to Chicago's processor. The voice trunk stays idle."
    ports: {mad:chi: {text: idle, tone: muted}, chi:mad: null}
    send:
      - {path: [mad, stp, chi], label: setup message, color: "#1c7ed6"}
  - caption: "Only after the message is accepted is the trunk used, for voice alone. Bell Labs expected setup in 1 to 2 seconds, with tone fraud gone wherever CCIS ran. SS7 kept this design."
    send:
      - {from: mad, to: chi, label: voice only, color: "#2b8a3e"}
    ports: {mad:chi: {text: voice only, tone: ok}, chi:mad: {text: "≈ 1–2 s setup", tone: ok}}
```

## SS7 architecture: SSP, STP, SCP and the protocol stack

An SS7 network is a dedicated, highly reliable packet network built from three kinds of node:

- **SSP:** every voice switch, Class 5 or tandem. On one side it switches 64 kbit/s
  Time-Division Multiplexing (TDM) voice trunks. On the other it sends and receives SS7 signaling
  packets.
- **STP:** a packet switch that routes SS7 messages by Point Code, much like an Internet Protocol
  (IP) router. Point Codes are 14 bits in ITU international networks and 24 bits in North American
  networks, which follow the American National Standards Institute (ANSI). STPs are always deployed
  in **mated pairs**, linked in a quad mesh. So no single link or STP failure can cut a switch off.
- **SCP:** a central database queried over SS7 for toll-free (`800`) routing, LNP and mobile
  roaming.

```figure
type: stack
title: The SS7 protocol stack (call setup vs database queries)
note: "Based on ITU-T Q.700. MTP1–3 provide reliable packet transport; ISUP handles voice trunks, SCCP/TCAP handle SCP databases."
layers:
  - {name: "ISUP (call control)  |  TCAP (database transactions)", note: "User & Application Parts"}
  - {name: "— (direct on MTP3)  |  SCCP (Global Title routing)", note: "Network-service extension for SCPs"}
  - {name: "MTP3 (Point Code routing & link failover)", note: "ITU-T Q.704"}
  - {name: "MTP2 (Framing, sequencing & error correction)", note: "ITU-T Q.703"}
  - {name: "MTP1 (Physical 56/64 kbit/s DS0 signaling link)", note: "ITU-T Q.702"}
```

STPs come in mated pairs, and every switch has a link to both. Losing one link, or one STP, must
not stop calls. The card shows MTP3 moving traffic to the other link with a **changeover**, which a later Part explains
step by step.

```show
title: "Mated STPs: MTP3 moves signaling off a failed link"
text: Follow an ISUP message around a broken signaling link, using the changeover procedure of ITU-T Q.704.
simplifies: One switch, two STPs and one far switch; link sets and the retrieval of unacknowledged messages are left out.
stage:
  nodes:
    ssp1: {at: [40, 120], kind: exchange, label: "SSP A"}
    stp1: {at: [260, 40], kind: router, label: "STP 1"}
    stp2: {at: [260, 200], kind: router, label: "STP 2"}
    ssp2: {at: [480, 120], kind: exchange, label: "SSP B"}
  links:
    - {ssp1-stp1: "A-link 1"}
    - {ssp1-stp2: "A-link 2"}
    - {stp1-stp2: "C-link"}
    - stp1-ssp2
    - stp2-ssp2
simulate:
  - caption: "SSP A shares its signaling across both A-links. This IAM happens to go through STP 1."
    send:
      - {path: [ssp1, stp1, ssp2], label: "IAM", color: "#1c7ed6", pdu: {proto: ISUP, Message: IAM, CIC: "12"}}
  - caption: "A-link 1 fails. MTP2 on both ends notices the lost link, and MTP3 starts a changeover. Its Changeover Order (COO) goes to STP 1, the far end of the failed link, by another route: through STP 2 and the C-link."
    ports: {ssp1:stp1: {text: "link down", tone: bad}}
    send:
      - {path: [ssp1, stp2, stp1], label: "COO", color: "#e67700", pdu: {proto: MTP3, Message: "Changeover Order"}}
  - caption: "STP 1 answers with a Changeover Acknowledgment (COA) the same way. With the changeover done, the next message for SSP B, an IAM for CIC 13, takes A-link 2 through STP 2. The voice call on CIC 12 never noticed."
    send:
      - {path: [ssp1, stp2, ssp2], label: "IAM", color: "#2f9e44", pdu: {proto: ISUP, Message: IAM, CIC: "13"}}
```

## MTP2: three kinds of signal unit on every link

**The problem.** A signaling link carries short, bursty messages for thousands of calls. No message
may be lost, duplicated or delivered out of order, and when a link goes bad the switches must notice
within a fraction of a second, long before a person would.

**The fix: the link never falls silent.** **ITU-T Q.703**, the MTP level 2 Recommendation, frames
everything in **signal units** that start and end with the flag `01111110` and end with 16 check
bits, a cyclic redundancy check using x¹⁶ + x¹² + x⁵ + 1 (§2.2, §2.3, §4). A 6-bit **length
indicator (LI)** tells the three kinds apart (§2.3.3):

- **LI = 0: Fill-In Signal Unit (FISU).** No payload. Sent when there is nothing else to send
  (§11.2), so the receiver checks a stream of units even on a quiet link.
- **LI = 1 or 2: Link Status Signal Unit (LSSU).** One or two status octets about the link itself,
  coded as a status indication (§11.1): `O` out of alignment, `N` or `E` normal or emergency
  alignment, `OS` out of service, `PO` processor outage, `B` busy.
- **LI above 2: Message Signal Unit (MSU).** Carries the Service Information Octet (SIO) and the
  Signaling Information Field (SIF), 2 to 272 octets, with the routing label and the ISUP or SCCP
  message (§2.3.8). The next Part takes these fields apart. LI is capped at 63.

Every unit also carries a 7-bit **forward sequence number (FSN)**, a 7-bit **backward sequence
number (BSN)** and an indicator bit for each: the Forward Indicator Bit (FIB) and the Backward Indicator
Bit (BIB) (§2.3.5, §2.3.6). Only MSUs are retransmitted (§2.2).

**Acknowledging.** The receiver acknowledges an MSU by copying its FSN into the BSN of the next unit
it sends back; that also acknowledges every earlier MSU (§5.2.3). To ask for a resend, it **inverts
its BIB**. The sender then resends every unacknowledged MSU, starting from the one after the BSN,
and inverts its own FIB to match (§5.2.4, §5.3.2).

**Bringing a link up and watching it.** A new link aligns by exchanging LSSUs, then *proves* itself
for a period before carrying traffic: 2¹⁶ octet times normally, which at 64 kbit/s is the nominal
8.2 seconds of timer `T4`, or 2¹² octets, about 0.5 seconds, in an emergency (§7.4, §12.3).

In service, the **signal unit error rate monitor** adds one for each bad signal unit and subtracts one
every 256 units; at a count of 64 it declares the link failed. If alignment is lost completely, that
takes about 128 ms at 64 kbit/s (§10.2).

```show
title: "MTP2 on one link: FISUs, an MSU, and a resend asked for with one bit"
text: "An SSP and its STP run a 64 kbit/s signaling link. Step through alignment, idle fill-in, and the recovery of one damaged MSU."
simplifies: "One direction of traffic; the far side's own MSUs and the flags between units are left out. Sequence numbers start at 5 for the example. Values are Q.703's (§2.3, §5, §7.4, §10.2)."
stage:
  nodes:
    ssp: {at: [40, 130], kind: exchange, label: "SSP A"}
    stp: {at: [460, 130], kind: router, label: "STP 1"}
  links:
    - {ssp-stp: "64 kbit/s"}
tables:
  "signal units":
    columns: [type, LI, carries]
    rows:
      - [LSSU, "1 or 2", "link status: O, N, E, OS…"]
simulate:
  - caption: "The link comes up. Both ends exchange LSSUs: status O (out of alignment), then status N (normal alignment). Then the link proves itself for 2¹⁶ octet times, about 8.2 seconds at 64 kbit/s."
    send:
      - {from: ssp, to: stp, label: "LSSU: status N", color: "#1971c2"}
      - {from: stp, to: ssp, label: "LSSU: status N", color: "#1971c2", at: 0.3}
  - caption: "In service with nothing to send, each end sends FISUs: length indicator 0, no payload, but sequence numbers and check bits the receiver can test."
    send:
      - {from: ssp, to: stp, label: "FISU (LI 0)", color: "#868e96"}
    tables: {"signal units": {set: [[FISU, "0", "nothing: keeps the link checked"]]}}
  - caption: "SSP A sends an MSU with FSN 5 carrying an IAM. STP 1 accepts it and acknowledges by sending back units with BSN 5."
    send:
      - {from: ssp, to: stp, label: "MSU FSN 5: IAM", color: "#2b8a3e", pdu: {proto: MTP2 MSU, FSN: "5", LI: "> 2", SIF: "routing label + IAM"}}
      - {from: stp, to: ssp, label: "FISU BSN 5", color: "#868e96", at: 0.4}
    tables: {"signal units": {set: [[MSU, "3 to 63", "SIO + SIF: user message"]]}}
  - caption: "The next MSU, FSN 6, is hit by noise; its check bits fail and STP 1 discards it. When FSN 7 arrives out of turn, STP 1 inverts its BIB, still sending BSN 5: resend from 6."
    send:
      - {from: ssp, to: stp, label: "MSU FSN 6", color: "#c92a2a", drop: "check bits fail"}
      - {from: stp, to: ssp, label: "BSN 5, BIB inverted", color: "#e8590c", at: 0.4, pdu: {proto: MTP2, BSN: "5", BIB: "0 (inverted)", means: "resend from FSN 6"}}
  - caption: "What you end with: SSP A inverts its FIB to match and resends FSN 6 and 7 in order. Nothing was lost or reordered. Had errors kept coming, the error rate monitor would have reached 64 and taken the link out of service."
    send:
      - {from: ssp, to: stp, label: "MSU FSN 6, 7 (resent)", color: "#2b8a3e"}
    ports: {stp:ssp: {text: "in sequence", tone: ok}}
```

## How a message finds its way: the routing label and the SIO

**The problem.** An STP passes on messages for hundreds of switches. Each message must say where it
is going and which part of the far switch should read it, without the STP understanding ISUP.

**The fix.** Every **Message Signal Unit (MSU)**, the level 2 frame that carries user messages, has
a **Service Information Octet (SIO)** and a **Signaling Information Field (SIF)** that begins with
a **routing label** (Q.700 §5, Figures 7 and 8). Addressing has two parts (§5.2):

- **The routing label.** The **Destination Point Code (DPC)** names the signaling point the message
  is for; the **Originating Point Code (OPC)** names the sender; together they name the signaling
  relation. ISUP's label (type C) adds a **Signaling Link Selection (SLS)** field, used to share
  the load across links, and the circuit identification code (CIC) follows (§5.1).
- **The SIO.** A 4-bit **Service Indicator (SI)** says which user gets the message (ISUP, SCCP, or the
  older Telephone User Part, TUP), and a 2-bit **network indicator** says which network (international or national).

Every signaling point has its own point code. With the standard 14-bit point code, the network indicator
allows "four signalling networks each with up to 16 384 point codes" (§5.2.2). At each node, a
**discrimination** function reads the DPC: if the message is for this node, the SI picks the user;
if not, the STP routes it onward (§5.2.1).

```show
title: "An IAM through an STP: route by DPC, deliver by SI"
text: "SSP A sends an ISUP IAM to SSP B through an STP. Step through what each node reads in the MSU."
simplifies: "One STP instead of a mated pair, and the point codes are fictional. The level 2 fields (sequence numbers, length, check bits) are left out."
stage:
  nodes:
    sspA: {at: [40, 130], kind: exchange, label: "SSP A (PC 2-001-1)"}
    stp: {at: [280, 130], kind: server, label: "STP (PC 2-010-1)"}
    sspB: {at: [520, 130], kind: exchange, label: "SSP B (PC 2-002-1)"}
  links: [sspA-stp, stp-sspB]
simulate:
  - caption: "SSP A's ISUP builds an IAM for circuit 12 to SSP B. MTP3 puts SSP B's point code in the DPC, its own in the OPC, picks an SLS, and sets SI to ISUP."
    send:
      - from: sspA
        to: stp
        label: "MSU: IAM, DPC 2-002-1"
        pdu: {proto: SS7 MSU, SI: ISUP, NI: international, DPC: "2-002-1", OPC: "2-001-1", SLS: "5", CIC: "12", message: "IAM"}
  - caption: "The STP's discrimination reads the DPC. It isn't the STP's own point code, so the message is routed onward, toward SSP B. The STP never reads the IAM inside."
    ports: {stp:sspA: {text: "DPC not mine: route on", tone: info}}
    send:
      - {from: stp, to: sspB, label: "MSU: IAM, DPC 2-002-1", at: 0.4}
  - caption: "At SSP B the DPC is its own point code, so the message is for this node. The SI says ISUP, so MTP3 hands the SIF to the ISUP, which reads circuit 12 and the called number."
    ports: {sspB:stp: {text: "DPC mine, SI = ISUP", tone: ok}}
  - caption: "What you end with: the STP routed on a point code and the switch delivered on a 4-bit indicator. Nothing between the two switches needed to understand the call itself."
```

## Link sets, load sharing and changeover

**The problem.** A switch has several links toward the network. It should spread its traffic over
all of them, yet the messages of one call must arrive in order. And when one link fails, the
messages still sitting in its buffers must not vanish.

**Link sets and routes.** In Q.700's words, the signaling links that directly join two signaling
points and are used as a module form a **link set** (§2.2.2). A message can travel in **associated**
mode, over a link set joining the two switches directly, or in **quasi-associated** mode, through
one or more STPs along a path that is fixed at any moment (§2.2.3). SS7 is specified for those two
modes only, because MTP has no defense against messages overtaking each other on freely changing
paths.

Q.700 also explains why big networks lean on STPs. When signaling is planned call relation by call
relation, the result is mostly associated signaling. When the signaling network is planned as one
shared resource, the high capacity of digital links and the need for redundancy lead to a network
built mostly on quasi-associated signaling, with direct link sets kept for the busiest relations
(§2.5).

Above all of this, the worldwide network has two functionally independent levels,
international and national. Each level numbers its own signaling points and manages its own
network (§2.5), and the network indicator in the SIO says which level a message belongs to.

**Load sharing.** Q.704 routes each message by its DPC and its **SLS** field (§2.3). Traffic shares
links within one link set, or across several link sets toward the same destination, a **combined
link set**; every signaling point in the international network must support both (§2.3.2). Messages
with the same routing label take the same links in normal conditions, so a call's messages stay in
order, and a user part that needs order keeps the same SLS for a whole transaction (§2.2.5, §2.3.2).

**Changeover.** When MTP2 reports a link failed, MTP3 moves its traffic to the alternative links
without loss, duplication or missequencing (§5.1). The two ends of the failed link exchange a
**changeover order** and a **changeover acknowledgment** over another route. Each carries the FSN
of the last MSU accepted from the failed link (§5.4.2). Each end then retransmits, on the new link,
exactly the messages after that number, in their original order (§5.4.3, §5.5).

Timer **`T2`**, 700 to
2,000 ms, limits the wait for the acknowledgment (§16.8). If the traffic now goes through a
different STP, a **transfer-prohibited** procedure keeps other nodes from routing into the gap
(§5.3.1).

```show
title: "Changeover: a failed link hands its unacknowledged MSUs to another link"
text: "SSP A shares traffic between STP 1 and STP 2 by SLS. One link fails with messages still in flight. Follow Q.704's changeover order and acknowledgment."
simplifies: "One link to each STP and three MSUs stand for real link sets; the far switch behind the STPs is left out. Sequence numbers are an example; values are Q.703 and Q.704's (§10.2; §2.3, §5, §16.8)."
stage:
  nodes:
    ssp: {at: [60, 150], kind: exchange, label: "SSP A"}
    stp1: {at: [420, 50], kind: router, label: "STP 1"}
    stp2: {at: [420, 250], kind: router, label: "STP 2"}
  links:
    - {ssp-stp1: "link a"}
    - {ssp-stp2: "link b"}
    - {stp1-stp2: "mated"}
tables:
  "SSP A routing":
    columns: [SLS, link, state]
    rows:
      - ["even", "a (STP 1)", in service]
      - ["odd", "b (STP 2)", in service]
simulate:
  - caption: "Normal load sharing: messages with an even SLS go on link a to STP 1, odd ones on link b to STP 2. Each call keeps one SLS, so its messages stay in order."
    send:
      - {from: ssp, to: stp1, label: "SLS even", color: "#2b8a3e"}
      - {from: ssp, to: stp2, label: "SLS odd", color: "#2b8a3e", at: 0.3}
  - caption: "Link a degrades. STP 1 has accepted MSUs up to FSN 41; FSN 42 and 43 are lost or still unacknowledged. The error rate monitor reaches its threshold and MTP2 reports the link failed."
    send:
      - {from: ssp, to: stp1, label: "MSU 42, 43", color: "#c92a2a", drop: "link failed"}
    tables: {"SSP A routing": {set: [["even", "a (STP 1)", "failed"]]}}
  - caption: "SSP A stops using link a and sends a changeover order to STP 1 over the other route, via STP 2. It names the failed link and the last FSN SSP A accepted from it. T2 starts."
    send:
      - {path: [ssp, stp2, stp1], label: "changeover order", color: "#e8590c", pdu: {proto: MTP3 COO, link: "a (by SLC)", last FSN: "accepted from STP 1"}}
  - caption: "STP 1 answers with a changeover acknowledgment carrying FSN 41: the last MSU it accepted from link a. So SSP A knows 42 and 43 never made it."
    send:
      - {path: [stp1, stp2, ssp], label: "changeover ack: 41", color: "#e8590c", pdu: {proto: MTP3 COA, link: "a", last FSN: "41"}}
  - caption: "What you end with: SSP A sends 42 and 43 first on link b, then the new even-SLS traffic. No message lost, none twice, none out of order."
    send:
      - {from: ssp, to: stp2, label: "42, 43, then new", color: "#2b8a3e"}
    tables: {"SSP A routing": {set: [["even", "b (STP 2)", "changed over"]]}}
    ports: {stp2:ssp: {text: "all traffic", tone: ok}}
```

## Inside an ISUP message and a full call ladder

When SSP A wants to set up a voice call to SSP B, it uses **ISUP (ITU-T Q.763)**. Every ISUP
message carries three things up front:

- an MTP3 **Routing Label**: the Destination Point Code, the Originating Point Code and the
  Signaling Link Selection;
- a **12-bit Circuit Identification Code (CIC)**, naming the exact 64 kbit/s voice timeslot between
  SSP A and SSP B;
- an 8-bit **Message Type**.

```figure
type: header
title: ITU-T Q.704 / Q.763 ISUP message (International 14-bit Point Codes)
note: "Layout from ITU-T Q.704 and Q.763. ANSI North America uses 24-bit Point Codes."
width: 32
fields:
  - {name: Destination Point Code, short: DPC, bits: 14, value: "2-104-1", about: "SS7 address of the destination switch"}
  - {name: Originating Point Code, short: OPC, bits: 14, value: "2-101-3", about: "SS7 address of the sending switch"}
  - {name: SLS, bits: 4, value: 12, about: "Signaling Link Selection (matches 4 LSBs of CIC to keep call messages in order)"}
  - {name: Circuit ID Code, short: CIC, bits: 12, value: 12, highlight: true, about: "Identifies the exact 64 kbit/s voice trunk timeslot between the two SSPs"}
  - {name: Spare, bits: 4, value: 0, about: "Reserved bits (set to 0)"}
  - {name: Message Type, short: MsgType, bits: 8, value: "0x01", highlight: true, about: "0x01 IAM, 0x06 ACM, 0x09 ANM, 0x0C REL, 0x10 RLC"}
  - {name: "Parameters (Fixed, Variable, Optional)", short: Parameters, bytes: var, about: "Called/Calling Party Number, Nature of Connection, Q.850 Cause Indicators"}
```

Here is the five-message ISUP call ladder across two SSPs and an STP:

```mermaid
sequenceDiagram
  participant A as SSP A (Origin)
  participant STP as STP (SS7 Router)
  participant B as SSP B (Destination)
  A->>STP: 1. IAM (CIC 12, Called +1-212-555-0199)
  STP->>B: 1. IAM (CIC 12)
  B->>STP: 2. ACM (CIC 12, ringing)
  STP->>A: 2. ACM (CIC 12)
  B->>STP: 3. ANM (CIC 12, answered — start billing)
  STP->>A: 3. ANM (CIC 12)
  Note over A,B: Two-way 64 kbit/s PCM voice on trunk CIC 12 (does NOT cross STP)
  A->>STP: 4. REL (CIC 12, Q.850 Cause 16)
  STP->>B: 4. REL (CIC 12)
  B->>STP: 5. RLC (CIC 12, circuit idle)
  STP->>A: 5. RLC (CIC 12)
```

Notice that **voice never touches the STP**. The STP routes small signaling packets
between SSP A and SSP B. The 64 kbit/s voice flows directly across the TDM trunk (`CIC 12`) that
connects the two switches.

```show
title: "ISUP call setup and teardown across two SSPs and an STP"
text: Step through IAM, ACM, ANM, REL and RLC over SS7 while voice uses the direct trunk CIC 12.
simplifies: One STP shown instead of a mated pair; downstream subscriber local loops are omitted.
stage:
  nodes:
    sspA: {at: [60, 160], kind: exchange, label: "SSP A (OPC 101)"}
    stp: {at: [290, 30], kind: router, label: "STP (SS7 router)"}
    sspB: {at: [520, 160], kind: exchange, label: "SSP B (DPC 104)"}
  links:
    - {sspA-stp: "SS7 link"}
    - {stp-sspB: "SS7 link"}
    - {sspA-sspB: "TDM CIC 12"}
tables:
  "trunk CIC 12 state":
    columns: [message, "CIC 12", "call state"]
    rows:
      - [(idle), free, Idle]
simulate:
  - caption: "SSP A selects idle voice timeslot CIC 12 and sends an ISUP IAM (Initial Address Message) via the STP with the Called and Calling numbers."
    send:
      - {path: [sspA, stp, sspB], label: "ISUP IAM (CIC 12)", color: "#1c7ed6", pdu: {proto: SS7 ISUP, Message: "IAM (0x01)", CIC: "12", Called: "2125550199"}}
    tables: {"trunk CIC 12 state": {set: [[IAM, seized, "Routing / alerting"]]}}
  - caption: "SSP B checks that Bob's line is idle, starts ringing Bob's phone, and returns ACM (Address Complete Message) via the STP."
    send:
      - {path: [sspB, stp, sspA], label: "ISUP ACM (CIC 12)", color: "#1c7ed6", pdu: {proto: SS7 ISUP, Message: "ACM (0x06)", CIC: "12", Status: "Subscriber free"}}
    tables: {"trunk CIC 12 state": {set: [[ACM, "ringback", Ringing]]}}
    ports: {sspA:sspB: {text: "ringing", tone: warn}}
  - caption: "Bob answers! SSP B sends ANM (Answer Message). Billing starts and two-way 64 kbit/s voice flows directly over TDM trunk CIC 12 (bypassing the STP)."
    send:
      - {path: [sspB, stp, sspA], label: "ISUP ANM (CIC 12)", color: "#2b8a3e", pdu: {proto: SS7 ISUP, Message: "ANM (0x09)", CIC: "12", Event: "Answered"}}
      - {from: sspA, to: sspB, label: "64k voice (CIC 12)", color: "#e8590c", at: 0.5}
    tables: {"trunk CIC 12 state": {set: [[ANM, "active voice", Talking]]}}
    ports: {sspA:sspB: {text: "CIC 12 active", tone: ok}}
  - caption: "Alice hangs up. SSP A sends REL (Release) with Q.850 Cause 16; SSP B frees the timeslot and replies RLC (Release Complete) so CIC 12 can be reused."
    send:
      - {path: [sspA, stp, sspB], label: "ISUP REL (c16)", color: "#c92a2a", pdu: {proto: SS7 ISUP, Message: "REL (0x0C)", CIC: "12", Cause: "16 Normal clearing"}}
      - {path: [sspB, stp, sspA], label: "ISUP RLC (CIC 12)", color: "#c92a2a", at: 0.5}
    tables: {"trunk CIC 12 state": {set: [[RLC, free, Idle]]}}
    ports: {sspA:sspB: null}
```

What if Bob's line is already busy? SSP B sends no `ACM` or `ANM`. It returns `REL` at once, with
**Q.850 Cause 17 (User busy)**, and SSP A confirms with `RLC`. `CIC 12` is free
again as soon as SSP A confirms, where an in-band call would have tied up the whole path to find out the
far phone was busy.

```show
title: "STP failover: mated pairs keep SS7 alive when an STP fails"
text: See how MTP3 reroutes an ISUP IAM through the mated backup STP when the primary STP goes down.
simplifies: Cross-links (C-links) between the mated STP pair are omitted for clarity.
stage:
  nodes:
    sspA: {at: [40, 130], kind: exchange, label: "SSP A"}
    stp1: {at: [270, 30], kind: router, label: "STP-1 (primary)"}
    stp2: {at: [270, 230], kind: router, label: "STP-2 (mate)"}
    sspB: {at: [500, 130], kind: exchange, label: "SSP B"}
  links:
    - sspA-stp1
    - stp1-sspB
    - sspA-stp2
    - stp2-sspB
tables:
  "SSP A MTP3 linkset":
    columns: [via, state, traffic]
    rows:
      - [STP-1, active, "load-shared"]
      - [STP-2, active, "load-shared"]
simulate:
  - caption: "STP-1 suffers a hardware failure. MTP2 detects the failed link and alerts MTP3 on SSP A."
    links: {sspA:stp1: down, stp1:sspB: down}
    tables: {"SSP A MTP3 linkset": {set: [[STP-1, failed, "none"]]}}
    ports: {sspA:stp1: {text: "link down", tone: bad}}
  - caption: "MTP3 shifts all ISUP signaling to the mated STP-2. New calls continue setting up normally."
    send:
      - {path: [sspA, stp2, sspB], label: "ISUP IAM (via STP-2)", color: "#2b8a3e", pdu: {proto: MTP3 Changeover, Route: "STP-2 (mate)", Message: "ISUP IAM"}}
    tables: {"SSP A MTP3 linkset": {set: [[STP-2, active, "100% traffic"]]}}
    ports: {sspA:stp2: {text: "failover OK", tone: ok}}
```

## ISUP timers: when a switch stops waiting

**The problem.** Every ISUP message in the ladder answers an earlier one. If an answer never comes,
because a message was lost, a switch failed, or nobody picked up, the circuit named by the CIC would
stay reserved forever.

**The fix: a timer behind every wait.** **ITU-T Q.764**, the ISUP procedures, lists them in Table
A.1. Four matter for every call:

- **`T7`, 20 to 30 seconds**, starts when the last address message is sent and stops when an `ACM` (or
  a connect message) arrives. If it expires, the switch releases all equipment and the connection,
  sending `REL` (§2.9.8.3).
- **`T9`** starts when the controlling exchange receives the `ACM` and stops at the answer. Its length
  comes from ITU-T Q.118. If the far phone rings and nobody answers in time, the call is released
  backward with **cause 19, "no answer from user (user alerted)"** (§2.1.4, §2.9.8.3).
- **`T1`, 15 to 60 seconds**, starts when `REL` is sent. If no `RLC` arrives, the switch sends `REL`
  again and restarts `T1` (§2.9.6).
- **`T5`, 5 to 15 minutes**, starts with the first `REL`. If there is still no `RLC` when it expires,
  the switch sends a **reset circuit** message, alerts the maintenance system, takes the circuit out
  of service, and keeps sending reset circuit every 5 to 15 minutes until someone acts (§2.9.6).

Not every failure is a timeout. If, at any point in call setup, the connection cannot be completed,
the exchange may return an indication (a tone, an announcement or a message) to the caller, try to
reroute the call, or start the release procedure toward the other exchanges (§2.2). Release always
runs hop by hop: an intermediate exchange that receives `REL` starts freeing its switched path and,
at the same time, sends `REL` onward, with its own `T1` and `T5` running (§2.2.2).

When a call fails and no more specific cause fits, the `REL` carries **cause 31, call failure**
(§2.9.8.2). The design choice is plain: a circuit whose state is in doubt is taken out of service,
never handed to the next caller.

```show
title: "Nobody answers, then the RLC goes missing: T9, T1 and T5"
text: "Alice's call rings at Bob's switch but nobody picks up. Follow Q.764's timers as the call is released and one RLC is lost."
simplifies: "One STP and two SSPs; the STP only relays. T9's length is set in ITU-T Q.118 and not shown. T1 and T5 ranges are Q.764 Table A.1's."
stage:
  nodes:
    a: {at: [40, 130], kind: exchange, label: "SSP A (Alice)"}
    stp: {at: [280, 130], kind: router, label: "STP"}
    b: {at: [520, 130], kind: exchange, label: "SSP B (Bob)"}
  links: [a-stp, stp-b]
tables:
  "SSP A timers (CIC 12)":
    columns: [timer, started by, "on expiry"]
    rows:
      - [T7, "IAM sent (20–30 s)", "release, send REL"]
simulate:
  - caption: "SSP A sends the IAM for CIC 12 and starts T7, 20 to 30 seconds, to wait for the ACM."
    send:
      - {path: [a, stp, b], label: "IAM CIC 12", color: "#1971c2"}
  - caption: "Bob's phone rings and SSP B returns ACM. SSP A stops T7 and starts T9, the wait for an answer."
    send:
      - {path: [b, stp, a], label: "ACM", color: "#1971c2"}
    tables: {"SSP A timers (CIC 12)": {set: [[T7, "IAM sent (20–30 s)", "stopped by ACM"], [T9, "ACM received (Q.118)", "REL, cause 19"]]}}
  - caption: "Nobody answers. T9 expires, and SSP A releases backward toward Alice with cause 19, no answer from user (user alerted), and sends REL forward to SSP B. T1 and T5 start."
    send:
      - {path: [a, stp, b], label: "REL cause 19", color: "#e8590c", pdu: {proto: ISUP REL, CIC: "12", cause: "19 no answer (alerted)"}}
    tables: {"SSP A timers (CIC 12)": {set: [[T1, "REL sent (15–60 s)", "resend REL"], [T5, "first REL (5–15 min)", "reset circuit, out of service"]]}}
  - caption: "SSP B frees CIC 12 and sends RLC, but it is lost. T1 expires, so SSP A sends REL again and restarts T1."
    send:
      - {path: [b, stp], label: "RLC", color: "#c92a2a", drop: "lost"}
      - {path: [a, stp, b], label: "REL (again)", color: "#e8590c", at: 0.4}
  - caption: "What you end with: SSP B answers the repeated REL with RLC, and CIC 12 is idle at both ends. Had no RLC come back before T5, SSP A would have reset the circuit and taken it out of service."
    send:
      - {path: [b, stp, a], label: "RLC", color: "#2b8a3e"}
    ports: {a:stp: {text: "CIC 12 idle", tone: ok}}
```

## Database lookups: toll-free numbers and number portability

SS7 is a general-purpose packet network. So switches do more than exchange ISUP trunk messages.
They also query central **SCPs**. Two protocols do this:

- **SCCP** routes the query by its dialed digits. This is called **Global Title Translation**.
- **TCAP** runs a quick query-and-response transaction.

**SCCP in more detail (ITU-T Q.711).** MTP3 can only deliver to a point code. SCCP adds two kinds
of address on top (§6.2.2.2.1):

- a **global title**, "an address such as dialled digits" that does not by itself say where to route, so
  a translation function must turn it into one that does;
- a **subsystem number**, which names the application inside a signaling point.

SCCP offers four classes of service (§6.2.1):

- **0**, basic connectionless, which may spread messages over any links;
- **1**, connectionless with in-sequence delivery, which keeps order simply by giving every message of a
  sequence the same SLS;
- **2**, basic connection-oriented;
- **3**, connection-oriented with flow control.

**TCAP in more detail (ITU-T Q.771).** TCAP has two layers:

- The **component** sublayer carries operations. Each is a request to do something, identified by an
  **Invoke ID** so several can be in progress at once. It gets exactly one reply: a return result
  (success), a return error, or a reject (§2.3.1).
- The **transaction** sublayer wraps them in a dialogue. **Begin** allocates a transaction ID,
  **continue** carries messages both ways, and **end** or **abort** closes it. If no response of any
  kind comes, TCAP eventually aborts the transaction itself (§2.3.2.2).

A toll-free
query is the simplest case: one begin with one operation, and one end with its result.

Two everyday services depend on it:

- **Toll-free (`1-800`) translation.** `1-800-555-0100` is not a real place. The originating SSP
  pauses call setup and sends a TCAP query to an SCP. It gets back the real routing number, for
  example a call center in Dallas during business hours or in Dublin at night. Only then does it
  send the ISUP `IAM`.
- **LNP.** Historically, the first six digits (`NPA-NXX`) named the owning carrier's Class 5 switch.
  Then regulators let customers keep their numbers when they switched carriers. `NPA-NXX` alone
  could no longer be trusted. So before routing, the SSP queries an LNP database on an SCP. It
  returns a 10-digit **Location Routing Number (LRN)**: the switch that *currently* serves that
  ported subscriber.

```show
title: "SCP database lookup: toll-free and Local Number Portability (LNP)"
text: Watch SSP A pause call setup to query an SCP over SCCP/TCAP, get the real routing number, then send ISUP IAM.
simplifies: Single STP and SCP shown; real networks use regional mated SCP databases.
stage:
  nodes:
    sspA: {at: [40, 160], kind: exchange, label: "SSP A"}
    stp: {at: [260, 160], kind: router, label: "STP"}
    scp: {at: [260, 20], kind: server, label: "SCP (LNP/800 DB)"}
    sspB: {at: [500, 160], kind: exchange, label: "Ported SSP B"}
  links:
    - sspA-stp
    - stp-scp
    - stp-sspB
tables:
  "routing lookup":
    columns: [step, protocol, result]
    rows:
      - ["1. Dialed", "local", "+1-212-555-0199"]
simulate:
  - caption: "SSP A sees that the NPA-NXX 212-555 is open to porting. Before seizing any trunk, it sends an SCCP/TCAP query via the STP to the LNP SCP."
    send:
      - {path: [sspA, stp, scp], label: "TCAP: LNP query", color: "#1c7ed6", pdu: {proto: SCCP / TCAP, Query: "LNP lookup", Dialed: "2125550199"}}
    tables: {"routing lookup": {set: [["2. Query", "SCCP/TCAP", "asking SCP for LRN"]]}}
  - caption: "The SCP replies with the Location Routing Number (LRN) pointing to Ported SSP B (the customer's new carrier)."
    send:
      - {path: [scp, stp, sspA], label: "TCAP: LRN -> SSP B", color: "#2b8a3e", pdu: {proto: SCCP / TCAP, LRN: "212-555-9000", Target: "SSP B"}}
    tables: {"routing lookup": {set: [["3. Reply", "SCCP/TCAP", "LRN -> Ported SSP B"]]}}
  - caption: "Now SSP A routes the ISUP IAM directly toward Ported SSP B carrying the LRN as the routing address and the original number in the Generic Address Parameter."
    send:
      - {path: [sspA, stp, sspB], label: "ISUP IAM (to SSP B)", color: "#2b8a3e"}
    ports: {stp:sspB: {text: "routed by LRN", tone: ok}}
```

### The other side of a shared signaling network

Taking signaling off the voice path closed the door the blue box used: a subscriber's tones can no
longer reach the trunk's control. The trade-off is that every switch now acts on whatever messages
arrive over the signaling network, and the same messages that make the network useful make it
worth attacking. The mobile era made that public. In December 2008, Tobias Engel gave a talk at
the 25th Chaos Communication Congress (25C3), "Locating Mobile Phones using SS7". Its abstract
makes the point: the functionality that makes you reachable worldwide can also be used to track
your whereabouts, down to city level ([Engel,
25C3, 2008](https://media.ccc.de/v/25c3-2997-en-locating_mobile_phones_using_ss7)).

A later report shows the risk is not only tracking. In 2017 O2 Telefónica, a German mobile
provider, confirmed that criminals used SS7 weaknesses to redirect incoming text messages for
selected customers, then used the intercepted one-time codes to log into bank accounts
([The Hacker News, 2017](https://thehackernews.com/2017/05/ss7-vulnerability-bank-hacking.html)).
The defensive lesson is
general: a switch that acts on the messages it receives is only as safe as the set of parties
allowed to send them.

```quiz
question: "In an SS7 ISUP call between SSP A and SSP B routed through an STP, which path does the actual 64 kbit/s voice audio take?"
choices:
  - text: "Directly over the TDM voice trunk (identified by the CIC) between SSP A and SSP B — voice never passes through the STP"
    correct: true
    why: "The STP only routes SS7 signaling packets (IAM, ACM, ANM, REL, RLC); voice travels directly on the TDM circuit named by the CIC."
  - text: "Encapsulated inside MTP3 packets through the STP"
    why: "SS7 signaling links are narrow 56/64 kbit/s control links and never carry customer voice media."
  - text: "Through the SCP database server so billing can monitor the audio"
    why: "The SCP only answers quick TCAP database queries before or during setup; it never carries voice media."
```

```quiz
question: "Why did moving from in-band 2600 Hz trunk signaling to SS7 stop classic 'blue box' toll fraud?"
choices:
  - text: "SS7 moves trunk control messages onto a separate packet network that subscriber audio paths cannot inject signals into"
    correct: true
    why: "A caller can still blow a 2600 Hz whistle into their handset, but it is just harmless audio inside the voice channel — switches only obey out-of-band SS7 ISUP messages."
  - text: "SS7 filters out all frequencies above 2000 Hz on voice calls"
    why: "PSTN voice channels still pass 300–3400 Hz; 2600 Hz simply no longer has any signaling meaning."
  - text: "SS7 encrypts analog copper local loops"
    why: "SS7 operates between carrier switches, not on analog local loops."
```

```quiz
question: "Which SS7 protocol pair is used when a switch queries a central SCP database for a toll-free 800 number or Local Number Portability (LNP) lookup?"
choices:
  - text: "SCCP and TCAP (riding over MTP1–3)"
    correct: true
    why: "SCCP provides Global Title Translation to route to the right database, and TCAP carries the request/response transaction; ISUP is for voice trunk setup."
  - text: "ISUP and Q.921"
    why: "ISUP sets up voice circuits between switches, and Q.921 is the ISDN Layer 2 protocol on a subscriber D channel."
  - text: "MTP1 and B8ZS"
    why: "MTP1 and B8ZS are physical/line-coding layers, not database transaction protocols."
```

```quiz
question: "An STP receives an MTP2 signal unit whose length indicator is 0. What is it?"
choices:
  - text: "A fill-in signal unit: no payload, sent when there is nothing else to send, so the link is always being checked"
    correct: true
    why: "Q.703 §2.3.3: LI = 0 is a fill-in signal unit, 1 or 2 a link status signal unit, more than 2 a message signal unit; §11.2 puts fill-in units below MSUs and LSSUs in priority."
  - text: "A link status signal unit announcing processor outage"
    why: "Link status signal units have LI = 1 or 2 (Q.703 §2.3.3, §11.1)."
  - text: "A message signal unit carrying an empty ISUP message"
    why: "An MSU has LI greater than 2, and its signaling information field is at least 2 octets (Q.703 §2.3.3, §2.3.8)."
```

```quiz
question: "SSP A received ACM for a call, the far phone is ringing, and nobody answers. Which timer ends the attempt, and what cause goes in the REL?"
choices:
  - text: "T9, the awaiting-answer timer; the call is released with cause 19, no answer from user (user alerted)"
    correct: true
    why: "Q.764 Table A.1 starts T9 when the controlling exchange receives ACM; §2.9.8.3 releases on failure to receive an answer within T9 with cause value #19."
  - text: "T7, with cause 16, normal call clearing"
    why: "T7 (20–30 s) waits for the ACM itself and stops when it arrives (Q.764 Table A.1); cause 16 is for normal clearing by a party."
  - text: "T5, with cause 31"
    why: "T5 (5–15 min) waits for an RLC after REL and leads to a circuit reset (Q.764 §2.9.6)."
```

## Summary

- In-band tones tied up trunks during setup, carried little information and could be forged by callers.
- SS7 puts signaling on its own packet network: SSPs switch the calls, STPs route the messages and SCPs answer database queries.
- MTP2 keeps every link busy with signal units, so errors are noticed quickly and lost messages are resent in order.
- MTP3 routes by point code and hands the message to the right user; an STP never needs to understand the call.
- Links share the load by SLS so a call's messages stay in order, and a changeover moves unacknowledged messages to another link without loss or duplication.
- ISUP sets up a call with initial address, address complete and answer messages, and clears it with release and release complete, each naming the voice circuit by its CIC; the voice itself never crosses the STP.
- ISUP timers end every wait, and a circuit in an uncertain state is taken out of service, not reused.
- SCCP and TCAP carry the lookups behind toll-free and ported numbers; a switch that acts on received messages is only as safe as the parties allowed to send them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Common Channel Signaling (CCS) | call-control messages on a separate network that subscribers cannot reach | Concepts for this lesson |
| SSP, STP and SCP | the voice switch, the message router and the database of an SS7 network | SS7 architecture: SSP, STP, SCP and the protocol stack |
| Signal unit | the frame MTP2 sends: fill-in (FISU), link status (LSSU) or message (MSU) | MTP2: three kinds of signal unit on every link |
| Point code | the SS7 address of a node; the label names the destination (DPC) and the sender (OPC) | How a message finds its way: the routing label and the SIO |
| Service Indicator (SI) | the 4 bits that say which user, such as ISUP, gets the message | How a message finds its way: the routing label and the SIO |
| Signaling Link Selection (SLS) | the label field that shares load over links and keeps one call's messages on one path | Link sets, load sharing and changeover |
| Link set | the links that directly join two signaling points and are used as one module | Link sets, load sharing and changeover |
| Changeover | moving a failed link's traffic, and its unacknowledged messages, to another link | Link sets, load sharing and changeover |
| ISUP | the protocol that reserves and releases voice circuits between switches | Inside an ISUP message and a full call ladder |
| Circuit Identification Code (CIC) | the 12-bit number of the voice timeslot between two switches | Inside an ISUP message and a full call ladder |
| Global title | an address such as dialed digits that must be translated before routing | Database lookups: toll-free numbers and number portability |
| TCAP | the protocol that carries a database request and its reply | Database lookups: toll-free numbers and number portability |

## Check your understanding

1. What does the 12-bit Circuit Identification Code (CIC) inside an ISUP message identify?

   <details class="deeper"><summary>Answer</summary>

   It identifies the exact 64 kbit/s voice timeslot on the TDM trunk between the two adjacent SSPs
   that this call's `IAM`, `ACM`, `ANM`, `REL` and `RLC` messages control.

   </details>

2. Why are Signal Transfer Points (STPs) always deployed in mated pairs?

   <details class="deeper"><summary>Answer</summary>

   Because a single STP handles signaling for hundreds of switches; losing an unmated STP would
   prevent any new calls from being set up across an entire region. With mated pairs, MTP3 moves the
   signaling to the other STP and calls keep being set up.

   </details>

3. What is the difference between ISUP `ACM` and ISUP `ANM`?

   <details class="deeper"><summary>Answer</summary>

   `ACM` (Address Complete Message) means the destination switch has received all digits and the
   called phone is ringing. `ANM` (Answer Message) means the called party actually picked up,
   connecting two-way audio and starting call billing.

   </details>

## Where you'll see this

- `pstn-reading-the-road-to-ip-telephony`: how Voice over IP (VoIP) media and signaling gateways
  bridge SS7 ISUP into the Session Initiation Protocol (SIP). It also shows how Signaling Transport
  (SIGTRAN) carries SS7 over IP, using the Stream Control Transmission Protocol (SCTP).
- **In VoIP:** **Request for Comments (RFC) 3398** maps ISUP messages onto SIP: `IAM` ↔ `INVITE`,
  `ACM` ↔ `180 Ringing` / `183 Session Progress`, `ANM` ↔ `200 OK`, and `REL` ↔ `BYE` / `CANCEL` /
  `4xx–6xx`. Carrier interconnections still tunnel raw ISUP inside SIP bodies, using **SIP for
  Telephones (SIP-T)**, RFC 3372. This is covered starting in `voip-reading-sip-fundamentals` and
  `voip-reading-sip-call-flow`.

## Reference

- [ITU-T Recommendation Q.700](https://www.itu.int/rec/T-REC-Q.700): Introduction to CCITT Signalling System No. 7 (architecture, SSP/STP/SCP, protocol stack; §2.2.2 link sets; §2.2.3 associated and quasi-associated modes; §5 label types, MSU, point codes, SI and NI, 03/93 edition)
- [ITU-T Recommendation Q.704 (07/96)](https://www.itu.int/rec/T-REC-Q.704): Signalling network functions and messages (MTP3 routing label: DPC, OPC, SLS; §2.3 load sharing and combined link sets; §5 changeover with changeover order and acknowledgment; §16.8 timers T1 and T2)
- [ITU-T Recommendation Q.763](https://www.itu.int/rec/T-REC-Q.763): Signalling System No. 7 — ISDN User Part formats and codes (CIC, IAM, ACM, ANM, REL, RLC)
- [ITU-T Recommendation Q.764 (12/99)](https://www.itu.int/rec/T-REC-Q.764): Signalling System No. 7 — ISDN User Part signaling procedures (Table A.1 timers T1, T5, T7, T9; §2.1.4 T9 on ACM; §2.9.6 failure to receive RLC; §2.9.8.2 cause 31; §2.9.8.3 abnormal release, cause 19 on T9 expiry)
- [ITU-T Recommendation Q.703 (07/96)](https://www.itu.int/rec/T-REC-Q.703): Signalling link (MTP level 2: §2.2 and §2.3 signal unit format, LI values, FSN/BSN/FIB/BIB, SIF 2–272 octets; §4 16 check bits; §5 basic error correction; §7 alignment and proving periods; §10.2 error rate monitor T = 64, D = 256; §11 LSSU status indications and transmission priorities; §12.3 timers)
- [ITU-T Recommendation Q.711 (03/2001)](https://www.itu.int/rec/T-REC-Q.711): Functional description of the signalling connection control part (global title and subsystem number; four protocol classes; §6.2.1 class 0 and class 1 and their use of the SLS)
- [ITU-T Recommendation Q.771 (06/97)](https://www.itu.int/rec/T-REC-Q.771): Functional description of transaction capabilities (§2.3.1 components, Invoke ID, return result, return error, reject; §2.3.2.2 transaction begin, continue, end, abort)
- [RFC 3398](https://www.rfc-editor.org/rfc/rfc3398.html): Integrated Services Digital Network (ISDN) User Part (ISUP) to Session Initiation Protocol (SIP) Mapping
- [RFC 3372](https://www.rfc-editor.org/rfc/rfc3372.html): Session Initiation Protocol for Telephones (SIP-T)
- [Local number portability: the LRN method](https://en.wikipedia.org/wiki/Local_number_portability)
- [Blue box: 2600 Hz and MF tone fraud](https://en.wikipedia.org/wiki/Blue_box)
- [ITU-T Q.700](https://www.itu.int/rec/T-REC-Q.700): Introduction to CCITT Signalling System No. 7 (the Q.700 series; 1988 edition listed in the ITU archive) (Madison to Chicago, May 1976)
- [Real-World SS7 Attack: Hackers Are Stealing Money From Bank Accounts](https://thehackernews.com/2017/05/ss7-vulnerability-bank-hacking.html), Khandelwal, The Hacker News, May 2017: O2 Telefónica confirmed SS7 weaknesses were used to redirect SMS messages and steal one-time bank codes (The other side of a shared signaling network)
- T. Engel, ["Locating Mobile Phones using SS7"](https://media.ccc.de/v/25c3-2997-en-locating_mobile_phones_using_ss7), 25th Chaos Communication Congress (25C3), Chaos Computer Club, December 2008: the abstract's point that worldwide reachability also allows city-level tracking (The other side of a shared signaling network)
- A. E. Ritchie and J. Z. Menard, ["Common Channel Interoffice Signaling: An Overview"](https://www.worldradiohistory.com/Archive-Bell-System-Technical-Journal/70s/Bell-System-Technical-Journal-1978-2.pdf), Bell System Technical Journal 57(2), February 1978: May 1976 Madison–Chicago link, limits of in-band signaling (few signals, interference and fraud, cost), why the change waited for electronic switches, CCITT No. 6 (Madison to Chicago, May 1976)
- C. A. Dahlbom and J. S. Ryan, ["Common Channel Interoffice Signaling: History and Description of a New Signaling System"](https://www.worldradiohistory.com/Archive-Bell-System-Technical-Journal/70s/Bell-System-Technical-Journal-1978-2.pdf), same issue: 2,400 bit/s links, about 10 s versus 1–2 s setup, fraudulent manipulation eliminated, first STP pairs in 1976 (Madison to Chicago, May 1976)
