# Mobile voice: from circuit-switched calls to IMS, VoLTE, VoWiFi and VoNR

## Introduction

**The problem.** The Session Initiation Protocol (SIP) readings followed calls between desk phones, a proxy and a
Private Branch Exchange (PBX). A call from a mobile phone on
a Long Term Evolution (LTE) network is a SIP call too. The phone registers, sends an `INVITE`,
negotiates codecs with the Session Description Protocol (SDP) and sends voice in the Real-time
Transport Protocol (RTP).

What changes is the network around it: the phone's identity lives on its Subscriber Identity Module
(SIM) card, the radio network has to give the voice packets a lane of their own, and the call must
survive the phone driving out of LTE coverage.

The 3rd Generation Partnership Project (3GPP) writes the mobile standards as Technical
Specifications (TS), cited here by number and clause. The GSM Association (GSMA) profiles them for
operators in its Official Documents: IR.92 for voice over LTE (VoLTE), IR.51 for voice over Wi-Fi
(VoWiFi).

**Where it came from.** The module's first reading, `voip-reading-voice-over-ip-basics`, tells how
voice came to ride in packets on fixed networks. Mobile networks came to it later, from a design in
which every call held a circuit through a switch. The first section, *Circuit voice and the MSC, and
why it had to change*, tells that story with a card, because the rest of the lesson builds on the
parts it names.

**Where this lesson fits.** It is the twelfth and last reading of the IP telephony module, after
`voip-reading-troubleshooting-voip`. It has no hands-on lab: the labs that follow,
from `voip-sip-registration-and-first-call` on, use fixed SIP phones and PBXs.

## Before you start

- `voip-reading-sip-fundamentals`: registrars, proxies, INVITE and the digest challenge.
- `voip-reading-sdp-and-rtp`: the offer and answer, codecs and RTP.
- The voice quality reading: priority for voice packets, delay and loss.
- The SIP security and NAT traversal readings help with the parts on IPsec and Wi-Fi calling.

## Circuit voice and the MSC, and why it had to change

**The old design.** A 2G (GSM, the Global System for Mobile Communications) or 3G (UMTS, the
Universal Mobile Telecommunications System) core network has two halves: a **Circuit Switched (CS)
domain** and a **Packet Switched (PS) domain** (TS 23.002 §3.3). A CS connection is one "for which
dedicated network resources are allocated at the connection establishment and released at the
connection release" (§3.3.1): a phone call in the style of the old telephone network. The switch in
the middle is the **Mobile-services Switching Centre (MSC)**, which "performs all necessary
functions in order to handle the circuit switched services to and from the mobile stations"
(§4.1.2.1).

Data, meanwhile, went through the PS domain.

**Who knows where the phone is.** A mobile network must find a phone before it can ring it. That job
belongs to location registers (TS 23.002 §3.4). The **Home Location Register (HLR)** holds each
subscriber's record. The **Visitor Location Register (VLR)** is the one "used by an MSC to retrieve
information for, e.g. handling of calls to or from a roaming mobile station currently located in its
area".

Keep the HLR in mind: in the Evolved Packet System (EPS), the system built around LTE, "the HLR
functionality is provided via HSS" (§3.4), the Home Subscriber Server that the IP Multimedia
Subsystem (IMS) uses too.

**The break.** LTE's radio network, the Evolved UMTS Terrestrial Radio Access Network (E-UTRAN),
has no circuit side at all. TS 23.002 says it plainly: "In case of E-UTRAN access, there is no
support for CS Domain" (§3.3.1). An LTE phone has no circuit to ask for. Its voice has to be a
packet service.

**The fix.** The **IP Multimedia Subsystem (IMS)** is the set of core network elements for Internet Protocol (IP)
multimedia services "delivered over the PS domain" (TS 23.002 §3.3a). It "attempts to be
conformant to IETF 'Internet standards'", such as SIP and RTP (TS 23.228 §4.0). It is independent of
the CS domain: "it is not necessary to deploy a CS domain in order to support an IP multimedia
subsystem based network" (§4.1).

And the IMS is not tied to LTE: TS 23.228 §4.0 lists the General Packet Radio Service (GPRS) core
with 2G and 3G radio, the Evolved Packet Core (EPC) with LTE, and the 5G System (5GS) as access networks it runs
over. GSMA IR.92's main profile is IMS telephony over LTE "in a standalone fashion without relying on
any legacy infrastructure, packet or circuit switched" (§1.1). Its Annex A covers the in-between
years, when operators still lean on the CS network (see the fallback section below).

```show
title: "A circuit call through the MSC, and an LTE phone that has no circuit to ask for"
text: "Step through a 3G call that reserves a circuit, then the same call from an LTE phone, which must go to the IMS as SIP."
simplifies: "The 3G radio network and the MSC's media gateway are one box each; the LTE packet core is one box. The phones and names are fictional."
stage:
  nodes:
    ph3g: {at: [40, 60], kind: phone, label: "3G phone"}
    rnc: {at: [200, 60], kind: router, label: "3G radio network"}
    msc: {at: [380, 60], kind: exchange, label: "MSC (CS domain)"}
    pstn: {at: [560, 140], kind: cloud, label: "other networks"}
    phlte: {at: [40, 220], kind: phone, label: "LTE phone"}
    enb: {at: [200, 220], kind: router, label: "LTE radio (E-UTRAN)"}
    epc: {at: [380, 220], kind: server, label: "packet core (EPC)"}
    ims: {at: [560, 260], kind: server, label: "IMS"}
  links: [ph3g-rnc, rnc-msc, msc-pstn, phlte-enb, enb-epc, epc-ims, ims-pstn]
simulate:
  - caption: "The 3G phone dials. The MSC sets up a CS connection: resources are reserved for this call when it starts and released when it ends (TS 23.002 §3.3.1)."
    send:
      - path: [ph3g, rnc, msc, pstn]
        label: "call setup (CS)"
    ports: {msc:rnc: {text: "circuit reserved", tone: info}}
  - caption: "The LTE phone dials the same number. Its radio network has no CS domain at all (TS 23.002 §3.3.1), so there is no MSC to ask for a circuit."
    ports: {enb:phlte: {text: "no CS domain", tone: bad}}
  - caption: "So the call becomes SIP over IP: an INVITE through the packet core to the IMS, which runs on the PS domain and needs no CS domain (TS 23.228 §4.1)."
    send:
      - path: [phlte, enb, epc, ims]
        label: "INVITE (SIP over IP)"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, transport: "IP over the LTE packet core", domain: "IMS (PS domain)"}
    ports: {ims:epc: {text: "SIP, RTP", tone: ok}}
  - caption: "What you end with: the same phone call, two designs. A circuit through a switch in 2G and 3G; SIP and RTP over packets on LTE, with the IMS in the switch's place."
```

## The IMS core: three CSCFs and the HSS

**The problem.** A SIP phone on a desk talks to one PBX. A mobile phone may be roaming abroad, and
its operator needs a server near the phone, a server that holds its services, and a database that
knows who it is.

**The fix.** The IMS splits the work between roles of a **Call Session Control Function (CSCF)**
(TS 23.228 §4.6) and a subscriber database. 3GPP calls the user's device the **User Equipment (UE)**:

| Role | What it does (TS 23.228) | In SIP-reading terms |
|---|---|---|
| **Proxy-CSCF (P-CSCF)** | "the first contact point" in the IMS; keeps a security association with each phone, detects emergency calls, authorizes bearer resources and quality of service (QoS) (§4.6.1) | the phone's outbound proxy |
| **Interrogating-CSCF (I-CSCF)** | "the contact point within an operator's network for all connections destined to a user of that network"; assigns an S-CSCF at registration and asks the HSS where a user's S-CSCF is (§4.6.2) | the domain's front-door proxy |
| **Serving-CSCF (S-CSCF)** | "performs the session control services for the UE"; may act as the registrar; runs the user's services through application servers (§4.6.3) | registrar plus the user's home proxy |
| **Home Subscriber Server (HSS)** | "the master database for a given user" (TS 23.002 §4.1.1.1); the CSCFs reach it over the **Cx** reference point (TS 23.228 §3.2) | the registrar's user database |

A call for the public telephone network leaves through the **Breakout Gateway Control Function
(BGCF)**, which picks the Media Gateway Control Function (MGCF) that interworks with the Public
Switched Telephone Network (PSTN) (§4.6.4).

**What registration leaves behind.** Each role keeps different state (TS 23.228 §5.2.2.3). The P-CSCF
forwards the first `REGISTER` to the home network's entry point, found from the home domain name the
phone gave. The HSS checks whether the user may register through that P-CSCF's network at all.

The S-CSCF stores the P-CSCF's address, because that is where it will send the user's incoming
calls, and the HSS stores the S-CSCF's name. The I-CSCF, by contrast, "shall release all
registration information after sending information flow 200 OK" (step 10): it is a lookup point, not
a place where users live.

After registering, the S-CSCF tells the user's application servers, as the user's filter
criteria say (step 8). When the HSS names several application servers, the S-CSCF contacts them "in
the order supplied by the HSS" (§4.2.4). The P-CSCF "shall not modify the Request URI" of an INVITE
(§4.6.1), the Uniform Resource Identifier (URI) it is sent to, which keeps it an ordinary proxy.

**Identities.** A user has an **IM Private Identity (IMPI)**, used to register and authenticate but "not
used for routing of SIP messages" (§4.3.3.1), and one or more **IM Public Identities (IMPU)**, at
least one of them a SIP URI, which others use to call them (§4.3.3.2). Both sit in the **IM Services
Identity Module (ISIM)**, which may be its own application on the SIM card, the Universal Integrated
Circuit Card (UICC) (TS 33.203 §3.1; IR.92 §1.4).

```mermaid
flowchart LR
  UE["UE (phone)"] --> P["P-CSCF"]
  P --> I["I-CSCF"]
  I -. Cx .-> H[("HSS")]
  I --> S["S-CSCF"]
  S -. Cx .-> H
  S --> AS["application servers"]
  S --> B["BGCF → MGCF → PSTN"]
```

```show
title: "Finding the callee's S-CSCF: the I-CSCF asks the HSS"
text: "Alice calls Bob, who is on another operator. Step through how Bob's operator finds the S-CSCF that serves him, then the P-CSCF in front of his phone."
simplifies: "Alice's side is drawn as one box. Border gateways between operators, application servers and the HSS lookup's Diameter messages are left out. Names are fictional."
stage:
  nodes:
    a: {at: [40, 140], kind: cloud, label: "alice's operator"}
    icscf: {at: [220, 140], kind: server, label: "I-CSCF"}
    hss: {at: [220, 20], kind: server, label: "HSS"}
    scscf: {at: [400, 140], kind: server, label: "S-CSCF (bob's)"}
    pcscf: {at: [400, 260], kind: server, label: "P-CSCF"}
    bob: {at: [580, 260], kind: phone, label: "bob's phone"}
  links: [a-icscf, icscf-hss, icscf-scscf, scscf-pcscf, pcscf-bob]
simulate:
  - caption: "Alice's S-CSCF sends the INVITE to the entry point of Bob's operator: an I-CSCF, the contact point for all connections to that operator's users (TS 23.228 §4.6.2)."
    send:
      - path: [a, icscf]
        label: "INVITE sip:bob@ims.example.net"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:bob@ims.example.net"}
  - caption: "The I-CSCF doesn't know where Bob is. It asks the HSS over Cx for the address of Bob's S-CSCF (§4.6.2), stored there when Bob registered (§5.2.2.3 step 7)."
    send:
      - {from: icscf, to: hss, label: "Cx: who serves bob?"}
      - {from: hss, to: icscf, label: "scscf1.ims.example.net", color: "#2b8a3e", at: 0.5}
    ports: {icscf:hss: {text: "S-CSCF found", tone: ok}}
  - caption: "The I-CSCF forwards the INVITE to that S-CSCF. The S-CSCF runs Bob's services, then forwards the request to the P-CSCF it stored at registration (§4.6.3, §5.2.2.3 step 5)."
    send:
      - path: [icscf, scscf, pcscf]
        label: "INVITE"
        color: "#1c7ed6"
    ports: {scscf:icscf: {text: "bob's services", tone: info}}
  - caption: "The P-CSCF sends it to Bob's phone over the protected connection it keeps with him (§4.6.1)."
    send:
      - path: [pcscf, bob]
        label: "INVITE (protected)"
        color: "#1c7ed6"
    ports: {bob:pcscf: {text: "rings", tone: ok}}
  - caption: "What you end with: three CSCFs and a database. The I-CSCF finds, the S-CSCF serves, the P-CSCF sits next to the phone, and only the HSS knows which S-CSCF a user has."
```

## Registering: IMS AKA instead of a password

**The problem.** A desk phone answers a SIP Digest challenge with a password someone typed in. A
mobile operator has something better already in the user's pocket: a SIM card holding a secret key.

**The fix: IMS AKA.** IMS Authentication and Key Agreement (AKA) "achieves mutual authentication
between the ISIM and the HN", the home network, and "the HSS and the ISIM share a long-term key"
(TS 33.203 §6.1.0). The flow (§6.1.1, with TS 23.228 §5.2.2.3) goes like this:

1. The phone sends `REGISTER` with its IMPI and IMPU to the P-CSCF. The P-CSCF finds the home
   network's I-CSCF from the home domain name; the I-CSCF asks the HSS and picks an S-CSCF.
2. The S-CSCF asks the HSS for **authentication vectors (AVs)**. Each holds "a random number RAND, an
   expected response XRES, a cipher key CK, an integrity key IK and an authentication token AUTN",
   and each "is good for one authentication" (§6.1.1).
3. The S-CSCF answers with a challenge (a `401 Unauthorized`, as TS 33.203 Annex M names it;
   §6.1.1 calls it a "4xx Auth_Challenge") carrying RAND and AUTN, plus IK and CK for the P-CSCF. The P-CSCF keeps the keys
   and removes them before forwarding the challenge to the phone.
4. The phone checks AUTN: its message authentication code proves the challenge came from the home network, and its sequence
   number must be in range, so an old challenge can't be replayed. Only then does it compute its
   response, RES, and the same CK and IK.
5. The phone sends a second `REGISTER` with the response. The S-CSCF compares it with XRES and, on a
   match, registers the IMPU and answers `200 OK`.

**How it fits in SIP Digest.** Request for Comments (RFC) 3310 (September 2002, by Aki Niemi of
Nokia and Jari Arkko and Vesa Torvinen of Ericsson) reuses the Digest headers from the SIP readings. The challenge
sets `algorithm=AKAv1-MD5` (§3.1) and its `nonce` is "the Base64 encoding of the concatenation of
the AKA authentication challenge RAND, the AKA AUTN token" (§3.2). The phone's RES "is treated as a
'password'" when computing the Digest `response` (§3.3). Today TS 33.203 has the S-CSCF offer
"AKAv2-SHA-256" first; AKAv1-MD5 stays only "to maintain backwards compatibility" (§6.1.1).

**Why bolt AKA onto Digest.** The motivation section of RFC 3310 sets out the two pieces. HTTP
Digest already hides the user's secret behind a hash, and SIP's authentication follows HTTP's
closely. AKA, meanwhile, is the challenge-response method UMTS networks already ran, usually inside
a smart card that also stores the shared secret tamper-resistantly.

Mapping one onto the other "enables the usage of AKA as a one-time password generation mechanism for
Digest authentication", and the RFC notes that Digest AKA is "directly applicable to SIP" as a
result ([RFC 3310 §1](https://www.rfc-editor.org/rfc/rfc3310.html#section-1)).

**Built-in protections.** Vectors are used "on a first-in / first-out basis", and "no AV shall be sent
more than once": the sequence-number check in the SIM would reject a reused one anyway (TS 33.203
§6.1.1). While the first registration is under way, the S-CSCF marks the user in the HSS as
"initial registration pending", so a call arriving in the meantime is handled correctly.

And a wrong answer never logs a registered user out. Otherwise an attacker could send a bad response
for Alice's identity and knock her off the network. So "a subscriber, when registered, shall not be
de-registered if it fails an authentication" (§6.1.1).

The registration lasts a set time. The phone keeps a shorter timer than the network so that it
re-registers before it expires (TS 23.228 §5.2.2.4).

```show
title: "IMS registration with AKA: challenged by the SIM's key"
text: "Alice's phone registers. Step through the challenge built from the HSS's vector, the check the phone makes on the network, and the second REGISTER."
simplifies: "The I-CSCF's HSS query and the S-CSCF selection are folded into one step; the Diameter (Cx) messages are drawn as one request and one answer. Values are shortened and fictional. The challenge shows RFC 3310's AKAv1-MD5; TS 33.203 now offers AKAv2-SHA-256 first (§6.1.1)."
stage:
  nodes:
    ue: {at: [40, 140], kind: phone, label: "alice's phone (ISIM)"}
    pcscf: {at: [200, 140], kind: server, label: "P-CSCF"}
    icscf: {at: [360, 140], kind: server, label: "I-CSCF"}
    scscf: {at: [520, 140], kind: server, label: "S-CSCF"}
    hss: {at: [520, 20], kind: server, label: "HSS"}
  links: [ue-pcscf, pcscf-icscf, icscf-scscf, scscf-hss, icscf-hss]
simulate:
  - caption: "The phone sends REGISTER with its private and public identities. P-CSCF, I-CSCF (after asking the HSS) and S-CSCF pass it along (TS 33.203 §6.1.1 SM1 to SM3)."
    send:
      - path: [ue, pcscf, icscf, scscf]
        label: "REGISTER (IMPI, IMPU)"
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, To: "sip:alice@ims.example.net", username: "alice@ims.example.net (IMPI)"}
  - caption: "The S-CSCF has no vector for Alice, so it asks the HSS. Each vector is RAND, XRES, CK, IK and AUTN, good for one authentication (CM1, CM2)."
    send:
      - {from: scscf, to: hss, label: "Cx-AV-Req (IMPI)"}
      - {from: hss, to: scscf, label: "RAND, AUTN, XRES, CK, IK", color: "#2b8a3e", at: 0.5}
    ports: {scscf:hss: {text: "keeps XRES", tone: info}}
  - caption: "The S-CSCF challenges with RAND and AUTN in the nonce (RFC 3310 §3.2), and gives CK and IK to the P-CSCF, which keeps them and forwards the rest (SM4 to SM6)."
    send:
      - path: [scscf, icscf, pcscf, ue]
        label: "401 nonce=RAND+AUTN"
        color: "#e67700"
        pdu: {proto: SIP 401 Unauthorized, algorithm: "AKAv1-MD5", nonce: "base64(RAND ‖ AUTN)"}
    ports: {pcscf:icscf: {text: "keeps CK, IK", tone: info}}
  - caption: "The phone's ISIM checks AUTN (MAC and sequence number): the network has proved it holds the key. It computes RES and the same CK and IK (§6.1.1)."
    ports: {ue:pcscf: {text: "network verified", tone: ok}}
  - caption: "The phone sends REGISTER again, its Digest response computed with RES as the password (RFC 3310 §3.3). The S-CSCF compares with XRES and answers 200 OK (SM7 to SM12)."
    send:
      - path: [ue, pcscf, icscf, scscf]
        label: "REGISTER (response from RES)"
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, response: "Digest with RES as password"}
        new: [response]
      - {path: [scscf, icscf, pcscf, ue], label: "200 OK", color: "#2b8a3e", at: 0.7}
    ports: {scscf:icscf: {text: "RES = XRES", tone: ok}}
  - caption: "What you end with: each side proved it holds the shared key, no password crossed the network, and the phone and P-CSCF now share CK and IK for the next step."
```

## Protecting the first hop: IPsec between the phone and the P-CSCF

**The problem.** After registration, every later SIP message from the phone must be provably from
the phone that registered. Otherwise anyone on the path could send an `INVITE` billed to Alice.

**The fix.** The keys from IMS AKA protect the hop between the phone and the P-CSCF with IPsec. For
each registered contact, "two pairs of (unilateral) security associations (SAs)" are set up between
the UE and the P-CSCF (TS 33.203 §6.1.0). They use IPsec ESP (Encapsulating Security Payload) in
transport mode (§7.1). GSMA IR.92 makes integrity protection mandatory for phone and network.
Confidentiality is optional in the network, "considering that lower layer security is available"
(§2.2.2).

**How the two sides agree.** The negotiation is based on RFC 3329, *Security Mechanism Agreement for
SIP* (TS 33.203 §7.2, Annex H), and rides on the two REGISTERs of IMS AKA:

| Message | Header | Carries |
|---|---|---|
| first `REGISTER` | `Security-Client` | the phone's two Security Parameter Indexes (SPIs), its protected client and server ports (`port_uc`, `port_us`), and the algorithms it supports |
| `401` challenge | `Security-Server` | the P-CSCF's SPIs, its ports (`port_pc`, `port_ps`), and its algorithm list |
| second `REGISTER`, now protected | `Security-Verify` and `Security-Client` | the server's list echoed back, and the phone's own list again |

The P-CSCF picks "the first algorithm combination on its own list which is also supported by the
UE" (§7.2). The echoes let each side detect a man in the middle who tried to strip strong
algorithms from the lists, which §7.2 calls a bidding-down attack.

**Ports, not just keys.** The protected ports "are different from the standard SIP ports 5060 and
5061", and "no unprotected messages shall be sent from or received on" them (§7.1). On its
unprotected ports, the P-CSCF accepts only `REGISTER`, emergency messages and some error messages
(§7.1). Once the protected `REGISTER` passes its check, the P-CSCF tells the S-CSCF it arrived
integrity protected (§7.2, message 8).

**What the P-CSCF checks on every message.** It keeps an "SA_table" of each SA's phone address,
ports, SPI, identities and lifetime (§7.1). A protected `REGISTER` must come from the IP address in its
own `Via` header. No more than six SAs per direction may exist for one private identity.

Each incoming message must arrive on the right SA, and the user tied to that SA must be the user the
message claims to be. The SPIs differ in each direction, so a protected message can't be bounced
back to its sender as if it were new, which thwarts reflection attacks (§7.1, Note 3).

```show
title: "Agreeing on IPsec with the P-CSCF during registration"
text: "The same two REGISTERs as before, now with their security headers. Step through the offer, the answer, and the switch to protected ports."
simplifies: "Only the phone and P-CSCF are drawn; the I-CSCF and S-CSCF are one box. Port numbers and SPIs are fictional; real ones are chosen per registration (TS 33.203 §7.1)."
stage:
  nodes:
    ue: {at: [40, 140], kind: phone, label: "alice's phone"}
    pcscf: {at: [300, 140], kind: server, label: "P-CSCF"}
    core: {at: [560, 140], kind: server, label: "I-CSCF, S-CSCF"}
  links: [ue-pcscf, pcscf-core]
simulate:
  - caption: "The first REGISTER goes to the P-CSCF's ordinary SIP port, unprotected (allowed for REGISTER, §7.1). Its Security-Client header offers the phone's SPIs, ports and algorithms (§7.2 SM1)."
    send:
      - path: [ue, pcscf, core]
        label: "REGISTER + Security-Client"
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, Security-Client: "ipsec-3gpp; spi-c, spi-s, port-c, port-s", to port: "5060 (unprotected)"}
    ports: {ue:pcscf: {text: "unprotected", tone: warn}}
  - caption: "The challenge comes back. The P-CSCF has kept CK and IK, picked the first algorithm on its own list that the phone supports, and adds Security-Server with its own SPIs and ports (§7.2 SM6)."
    send:
      - path: [core, pcscf, ue]
        label: "401 + Security-Server"
        color: "#e67700"
        pdu: {proto: SIP 401 Unauthorized, Security-Server: "ipsec-3gpp; P-CSCF spi-c, spi-s, ports"}
    ports: {pcscf:ue: {text: "two SA pairs ready", tone: info}}
  - caption: "The phone builds the same SAs from CK and IK, and sends the second REGISTER inside them, to the P-CSCF's protected port, echoing both lists (Security-Verify and Security-Client) (§7.2 SM7)."
    send:
      - path: [ue, pcscf]
        label: "REGISTER (IPsec ESP)"
        color: "#2b8a3e"
        pdu: {proto: SIP REGISTER in ESP, Security-Verify: "the P-CSCF's list, echoed", to port: "port_ps (protected)"}
        new: [Security-Verify, to port]
    ports: {ue:pcscf: {text: "IPsec ESP", tone: ok}}
  - caption: "The P-CSCF checks the echoes match what it sent and received, then tells the S-CSCF this REGISTER was integrity protected (§7.2 SM8). Every later message uses the protected ports."
    send:
      - path: [pcscf, core]
        label: "REGISTER, integrity protected"
        color: "#2b8a3e"
    ports: {pcscf:core: {text: "integrity-protected", tone: ok}}
  - caption: "What you end with: SIP between the phone and the P-CSCF travels in IPsec, keyed by the SIM, on ports that never take unprotected traffic."
```

## A VoLTE call: one bearer for SIP, one for the voice

**The problem.** The voice-quality reading marked voice packets with the Differentiated Services Code Point (DSCP) Expedited
Forwarding (EF) so routers would queue
them first. A radio cell shared by many phones needs more: a promise, made before the call
starts, that this phone's voice will get through.

**The fix: bearers with a class.** The LTE packet core carries traffic in **EPS bearers**. Each bearer
has a **QoS Class Identifier (QCI)**: "a
scalar that is used as a reference to a specific packet forwarding behaviour (e.g. packet loss rate,
packet delay budget)" (TS 23.203 §3.1). A bearer's resource type is either **Guaranteed Bit Rate
(GBR)** or non-GBR. The table that defines the classes is TS 23.203 Table 6.1.7-A:

| QCI | Resource type | Priority | Packet delay budget | Packet error loss rate | Example service |
|---|---|---|---|---|---|
| 1 | GBR | 2 | 100 ms | 10⁻² | Conversational Voice |
| 5 | Non-GBR | 1 | 100 ms | 10⁻⁶ | IMS Signalling |

A GBR type means resources are "permanently allocated (e.g. by an admission
control function in a radio base station)" (§6.1.7.2). The 100 ms budget includes about 20 ms
between the core and the radio base station (Note 1).

**What the priority column does.** Scheduling between flows "shall primarily be based on the PDB",
the packet delay budget (§6.1.7.2). The priority level matters when the cell can't meet every budget. Then
the scheduler meets the budget of priority N "in preference to" the next level, until a GBR flow at
priority N has its guaranteed rate. "The lowest Priority level value corresponds to the highest
Priority", so IMS signaling, at 1, ranks just above conversational voice, at 2.

**How a VoLTE phone uses them** (GSMA IR.92). For SIP, the phone connects to the IMS well-known
Access Point Name (APN), and the network creates a default bearer with QCI 5 (§4.4.1). For a voice
call, "a dedicated bearer for IMS-based voice must be created by the network", with QCI 1 (§4.4.2).

The P-CSCF triggers it: it authorizes bearer resources over the Rx interface with the policy
architecture of TS 23.203 (TS 23.228 §4.6.1), whose Policy and Charging Rules Function (PCRF) sets
the rules. The network then creates the bearer "utilising interaction with dynamic PCC", Policy and
Charging Control (IR.92 §4.4.2).

**Waiting for the lane.** IR.92 §2.4.1 requires the phone to support SIP preconditions (the
`UPDATE` request reports when resources are ready). Without a dedicated bearer the phone "must
consider itself not having local resources" and "must not send media" (§2.4.3.1). For a roaming phone
that rule is absolute: it "is disallowed from sending media over the default bearer" (§2.4.3.1).

**Why preconditions exist.** RFC 3312 (October 2002, edited by Gonzalo Camarillo of Ericsson and
Bill Marshall of AT&T, with Jonathan Rosenberg) names the problem: "ghost rings". One way a call fails is that
the network can't reserve room for it, and if that is found out only after the callee's phone has
rung, the ring was for nothing. But reserving resources needs the addresses and ports from the offer
and answer, and that exchange normally makes the phone ring: a chicken-and-egg problem.

The fix is a precondition in the offer. The callee answers, but doesn't alert the user until the
constraints are met. The RFC puts the preconditions in SDP rather than in a SIP header because they
apply to each stream separately ([RFC 3312
§1](https://www.rfc-editor.org/rfc/rfc3312.html#section-1)).

```show
title: "A VoLTE call gets its voice bearer"
text: "Alice's phone, already registered on its QCI 5 bearer, calls Bob. Step through how the P-CSCF gets a QCI 1 bearer made for the voice."
simplifies: "The packet gateway stands for the whole EPC path (serving and PDN gateways); the MME, Bob's side and the preconditions UPDATE are left out. Names are fictional."
stage:
  nodes:
    ue: {at: [40, 160], kind: phone, label: "alice's phone"}
    enb: {at: [180, 160], kind: router, label: "eNodeB (LTE cell)"}
    pgw: {at: [340, 160], kind: gateway, label: "packet gateway"}
    pcrf: {at: [340, 30], kind: server, label: "PCRF"}
    pcscf: {at: [520, 160], kind: server, label: "P-CSCF"}
    far: {at: [520, 270], kind: cloud, label: "IMS core, to bob"}
  links: [ue-enb, enb-pgw, pgw-pcscf, pgw-pcrf, pcrf-pcscf, pcscf-far]
simulate:
  - caption: "The INVITE with its SDP offer travels on the default bearer: QCI 5, non-GBR, the IMS signaling class (TS 23.203 Table 6.1.7-A; IR.92 §4.4.1)."
    send:
      - path: [ue, enb, pgw, pcscf, far]
        label: "INVITE + SDP (QCI 5)"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, bearer: "default, QCI 5", SDP: "m=audio, AMR-WB / EVS"}
    ports: {enb:ue: {text: "QCI 5 bearer", tone: info}}
  - caption: "From the SDP the P-CSCF knows a voice stream is coming. It authorizes the resources by telling the PCRF over Rx (TS 23.228 §4.6.1)."
    send:
      - {from: pcscf, to: pcrf, label: "Rx: voice flow, alice's IP and ports"}
    ports: {pcscf:pcrf: {text: "authorize voice", tone: info}}
  - caption: "The PCRF has the gateway create a dedicated bearer with QCI 1: GBR, 100 ms delay budget, 10^-2 loss (IR.92 §4.4.2). The cell reserves room for it."
    send:
      - {from: pcrf, to: pgw, label: "rule: QCI 1, GBR"}
      - {path: [pgw, enb, ue], label: "create dedicated bearer (QCI 1)", color: "#2b8a3e", at: 0.5}
    ports: {enb:ue: {text: "QCI 5 + QCI 1", tone: ok}}
  - caption: "Bob answers. Voice in RTP flows on the QCI 1 bearer; SIP keeps using QCI 5. Before the bearer existed, the phone counted itself without resources and sent no media (§2.4.3.1)."
    send:
      - path: [ue, enb, pgw, pcscf, far]
        label: "RTP voice (QCI 1)"
        color: "#2b8a3e"
    ports: {pcscf:far: {text: "call up", tone: ok}}
  - caption: "What you end with: two bearers. SIP rides the one that almost never loses packets; voice rides the one with guaranteed bit rate and a 100 ms budget."
```

## The voice codecs: AMR-WB and EVS

**The problem.** The old network's G.711 samples speech 8,000 times a second, enough for
narrowband speech. A mobile codec must sound better, use less of the radio, and cope with lost
packets.

**AMR-WB.** The Adaptive Multi-Rate Wideband codec samples at 16,000 samples a second (TS 26.171
§4). It is "a single integrated speech codec with nine source rates from 6.60 kbit/s to 23.85 kbit/s",
and it can switch rate "every 20 ms speech frame upon command". It also has voice activity
detection, comfort noise and error concealment "to combat the effects of transmission errors and lost
packets" (§4, Table 1). The coding scheme is "Multi-Rate Algebraic Code Excited Linear Prediction",
and each 20 ms frame turns 320 speech samples into a block whose size depends on the mode in use (§5).

**EVS.** The Enhanced Voice Services codec takes audio sampled at 8, 16, 32 or 48 kHz (TS 26.441
§5). Its rates run from 5.9 kbit/s up to 128 kbit/s, and its audio bandwidths range from narrowband
(NB) through wideband (WB) and super-wideband (SWB) to fullband (FB) (Table 1). It is optimized "for
operation with voice and music/mixed content signals", includes jitter buffer management, and
interoperates with AMR-WB "over all nine source bit rates" (§4).

Its lowest rate, 5.9 kbit/s, is a Source-Controlled Variable Bit Rate (SC-VBR) mode that lowers the
rate still further for narrowband and wideband speech (§5).

**What a VoLTE phone must do** (IR.92 §3.2.1). Support AMR, all eight modes, and AMR-WB, all nine.
If it offers super-wideband or fullband speech, it "must support and offer the EVS codec". The
phone must also handle the Codec Mode Request (CMR) in the RTP payload. With CMR, a receiver asks the
sender to change rate.

**Calls to the PSTN.** TS 26.171
§5 describes the path from PSTN A-law or µ-law samples to wideband: "an upsampling by factor of 2".

```show
title: "Choosing a codec, and leaving the mobile network"
text: "Alice's phone offers EVS, AMR-WB and AMR. Step through a call to another VoLTE phone, then a call to a landline."
simplifies: "The IMS core is one box and SDP is reduced to codec names; payload types, mode sets and EVS bandwidth parameters are left out. The gateway stands for the MGCF and its media gateway."
stage:
  nodes:
    alice: {at: [40, 140], kind: phone, label: "alice (VoLTE)"}
    ims: {at: [240, 140], kind: server, label: "IMS core"}
    bob: {at: [460, 50], kind: phone, label: "bob (VoLTE)"}
    mgw: {at: [460, 230], kind: gateway, label: "PSTN gateway"}
    land: {at: [620, 230], kind: rotary, label: "landline"}
  links: [alice-ims, ims-bob, ims-mgw, mgw-land]
simulate:
  - caption: "Alice's phone offers super-wideband speech, so it must offer EVS (IR.92 §3.2.1). It lists AMR-WB and AMR too, which every VoLTE phone supports."
    send:
      - path: [alice, ims, bob]
        label: "INVITE, offer: EVS, AMR-WB, AMR"
        color: "#1c7ed6"
        pdu: {proto: SDP offer, codecs: "EVS, AMR-WB, AMR", EVS rates: "5.9 to 128 kbit/s (TS 26.441)"}
  - caption: "Bob's phone also has EVS and answers with it. Each 20 ms frame can change rate on request, using CMR in the RTP payload (IR.92 §3.2.1)."
    send:
      - path: [bob, ims, alice]
        label: "200 OK, answer: EVS"
        color: "#2b8a3e"
    ports: {bob:ims: {text: "EVS", tone: ok}}
  - caption: "Next, Alice calls a landline. The far side only knows G.711 at 8,000 samples a second, so the answer settles on AMR-WB, 16,000 samples a second (TS 26.171 §4)."
    send:
      - path: [alice, ims, mgw]
        label: "INVITE to the PSTN"
        color: "#1c7ed6"
    ports: {mgw:ims: {text: "AMR-WB", tone: info}}
  - caption: "The gateway converts between AMR-WB and G.711, upsampling by a factor of 2 on the way in (TS 26.171 §5). The landline hears narrowband speech."
    send:
      - path: [mgw, land]
        label: "G.711 (narrowband)"
        color: "#e67700"
    ports: {mgw:land: {text: "G.711", tone: warn}}
  - caption: "What you end with: wideband or better between mobile phones that share a codec, and a conversion to narrowband G.711 wherever the call leaves for the PSTN."
```

## When LTE can't carry the voice: CS fallback and SRVCC

**The problem.** A network might have LTE coverage but no IMS voice. Or
it might have IMS voice, but only where LTE reaches. Two mechanisms bridge the gap, and they solve
different problems.

**CS fallback (CSFB): no IMS voice at all.** CS fallback "enables the provisioning of voice and
other CS-domain services ... by reuse of CS infrastructure when the UE is served by E-UTRAN" (TS 23.272
§4.1). The phone sits on LTE for data; for a call, it moves to the 2G or 3G radio network and makes
or takes a circuit call through the MSC. That works only where LTE coverage overlaps 2G or 3G coverage (TS 23.272 §4.1).

The MSC server and the Mobility Management Entity
(MME), one of the EPC's entities (TS 23.002 §3.3.2), are linked by the **SGs** interface, used "for the mobility
management and paging procedures between EPS and CS domain" (TS 23.272 §4.2.1). An incoming call pages the
phone through LTE, and the phone falls back to take it. Text messages need no fallback: Short Message Service (SMS) over SGs
"do not cause any CS Fallback" (TS 23.272 §4.1).

**Choosing the domain.** A phone in such a network has to decide, call by call, where to place a call.
IR.92 Annex A.2 gives it the setting "IMS PS Voice preferred, CS Voice as secondary". The phone tries
IMS first, must "be able to retry in the CS domain (CSFB procedures)", and the network can support
rejecting the `INVITE` (Annex A.2).

**An IMS call that leaves LTE.** Single Radio Voice Call Continuity (SRVCC) moves a VoLTE call
that is already running onto a circuit when the phone leaves LTE coverage (TS 23.216). "Single
radio" means a phone never signals on two Radio Access Technologies (RATs) at once: SRVCC "shall not
require UE with multiple RATs capability to simultaneously signal on two different RATs" (§4.1.2).

The procedure (§4.2.2): the LTE cell sends the MME a handover request marked for SRVCC. The MME
splits the voice bearer off and asks an "MSC Server enhanced for SRVCC" over the **Sv** interface to
take it. The MSC server prepares a circuit in the target cell and tells the IMS to transfer the
session. Then it answers with the handover command the phone needs.

Two rules make it possible. The call must be "anchored in the IMS", at its application server for
Service Centralization and Continuity (TS 23.228 §4.20), so the far end's side stays the same. And when SRVCC is deployed, QCI 1
"shall only be used for the voice bearer" (§4.1.2), which is how the MME knows which bearer is voice.
IR.92 Annex A.3 requires SRVCC from LTE in networks that keep CS coverage.

```show
title: "SRVCC: a VoLTE call drives out of LTE coverage"
text: "Alice is on a VoLTE call with Bob and leaves the last LTE cell. Step through how the call moves to a 3G circuit without hanging up."
simplifies: "The 3G radio network, the media gateway and the IMS transfer signaling are one box each; non-voice bearers and the timing of the radio handover are left out. Names are fictional."
stage:
  nodes:
    ue: {at: [40, 150], kind: phone, label: "alice's phone"}
    enb: {at: [180, 60], kind: router, label: "LTE cell"}
    mme: {at: [340, 60], kind: server, label: "MME"}
    nb: {at: [180, 250], kind: router, label: "3G cell"}
    msc: {at: [340, 250], kind: exchange, label: "MSC server (SRVCC)"}
    ims: {at: [520, 150], kind: server, label: "IMS (SCC AS anchor)"}
    bob: {at: [640, 150], kind: phone, label: "bob"}
  links: [ue-enb, enb-mme, ue-nb, nb-msc, mme-msc, mme-ims, msc-ims, ims-bob]
simulate:
  - caption: "The call is VoLTE: voice on QCI 1 through the LTE cell, anchored in the IMS's SCC AS, so Bob's side of the call never changes (TS 23.216 §4.1.2)."
    send:
      - path: [ue, enb, mme, ims, bob]
        label: "RTP (QCI 1)"
        color: "#2b8a3e"
    ports: {ims:bob: {text: "anchored", tone: info}}
  - caption: "LTE is fading and only 3G is ahead. The LTE cell sends the MME a handover request marked for SRVCC (§4.2.2)."
    send:
      - {from: enb, to: mme, label: "handover required (SRVCC)", color: "#e67700"}
    ports: {enb:ue: {text: "signal fading", tone: warn}}
  - caption: "The MME picks out the QCI 1 bearer as the voice and asks the MSC server over Sv to take it (§4.1.2 item 8, §4.2.2)."
    send:
      - {from: mme, to: msc, label: "Sv: PS to CS request", color: "#e67700"}
  - caption: "The MSC server prepares a circuit in the 3G cell and starts the session transfer in the IMS, which swaps the call's media to the circuit side (§4.2.2)."
    send:
      - {from: msc, to: nb, label: "prepare circuit", at: 0.2}
      - {from: msc, to: ims, label: "session transfer", color: "#1c7ed6", at: 0.5}
    ports: {msc:ims: {text: "transfer", tone: info}}
  - caption: "The MSC answers the MME, the MME sends the handover command through the LTE cell, and the phone moves to the 3G circuit. Bob hears a short gap, not a hang-up."
    send:
      - {from: msc, to: mme, label: "PS to CS response"}
      - {path: [mme, enb, ue], label: "handover command", at: 0.4}
      - {path: [ue, nb, msc, ims, bob], label: "voice (circuit)", color: "#2b8a3e", at: 0.8}
    ports: {nb:ue: {text: "on 3G circuit", tone: ok}}
  - caption: "What you end with: CSFB sends the call to the circuit network before it starts; SRVCC moves a running IMS call there when LTE runs out."
```

## Voice over Wi-Fi: the ePDG and an IPsec tunnel

**The problem.** A phone at home with weak cellular coverage has good Wi-Fi. But a home Wi-Fi network
is not the operator's, so the operator can't trust it.

**The fix.** GSMA IR.51 defines Wi-Fi calling as "a WLAN [wireless local area network] access to EPC, via untrusted access
interface (S2b interface), as defined in 3GPP TS 23.402" (§1.1). The phone builds an encrypted tunnel
across the untrusted network to an **Evolved Packet Data Gateway (ePDG)**, the operator's gateway
for it (TS 23.402 §3.2, §4.3.4). The ePDG checks the subscriber with the operator's Authentication, Authorization and Accounting (AAA)
server. Its jobs include "tunnel authentication and authorization (termination of IKEv2 signalling
and relay via AAA messages)", IPsec encapsulation, routing to and from the packet gateway, and
Differentiated Services Code Point (DSCP) marking "based on QCI" (§4.3.4).

The phone-to-ePDG reference point, **SWu**, "supports handling of IPSec tunnels" (§4.4.1).

**Setting up the tunnel** (TS 24.302). The tunnel "is an IPsec tunnel ... established via an IKEv2
protocol exchange" (Internet Key Exchange version 2, RFC 7296), and only the phone starts it (§7.1).
The phone picks the ePDG from settings its home operator gave it, for example on the SIM (§7.2.1.1).

It sends `IKE_SA_INIT`, then `IKE_AUTH` (§7.2.2.1). That message carries its Network Access
Identifier (NAI) in `IDi` and the APN in `IDr`, and asks for an inner IP address. It can also ask
for P-CSCF addresses in the configuration payload.

The ePDG answers with an AKA challenge carried in the Extensible Authentication Protocol
(EAP-AKA, RFC 4187): the same AKA idea as IMS registration. IR.51 §4.4 makes full EAP-AKA inside
IKEv2 mandatory, plus Network Address Translation (NAT) traversal of IKEv2 and IPsec over IPv4. The phone rekeys the
tunnel on a timer drawn at random between 75% and 125% of a configured mean, 18 hours by default
(§4.4).

**Trusted or untrusted.** How does a phone know which kind of Wi-Fi it is on? Either it learns during
3GPP-based access authentication, or it follows policy configured in it (TS 23.402 §4.1.4). IR.51's
Wi-Fi calling is the untrusted case, through the ePDG over S2b (IR.51 §1.1).

**Then, ordinary IMS.** Inside the tunnel, the phone registers with the IMS just as on LTE (IR.51
§2.2 points to IR.92 §2.2). So Wi-Fi calling has two layers of IPsec: the SWu tunnel to the ePDG,
and the SAs to the P-CSCF. IR.51 §4.8 requires seamless handover from LTE to Wi-Fi and back. The phone
"should perform IMS re-registration" when it moves between them (TS 23.228 §5.2.2.4).

```show
title: "Wi-Fi calling: a tunnel to the ePDG, then IMS as usual"
text: "Alice's phone is on her home Wi-Fi. Step through the IKEv2 tunnel to the operator's ePDG, the EAP-AKA check, and the IMS registration inside it."
simplifies: "The home router and the internet are one box; the AAA server and HSS are one box behind the ePDG. IKEv2 is shown as its two exchanges, without rekeying or NAT keepalives. Names are fictional."
stage:
  nodes:
    ue: {at: [40, 140], kind: phone, label: "alice's phone"}
    wifi: {at: [200, 140], kind: cloud, label: "home Wi-Fi, internet"}
    epdg: {at: [360, 140], kind: gateway, label: "ePDG"}
    aaa: {at: [360, 20], kind: server, label: "AAA, HSS"}
    pgw: {at: [500, 140], kind: gateway, label: "packet gateway"}
    pcscf: {at: [620, 140], kind: server, label: "P-CSCF"}
  links: [ue-wifi, wifi-epdg, epdg-aaa, epdg-pgw, pgw-pcscf]
simulate:
  - caption: "The phone finds its ePDG from home-operator settings (TS 24.302 §7.2.1.1) and starts IKEv2 with IKE_SA_INIT across the untrusted Wi-Fi (§7.2.2.1)."
    send:
      - path: [ue, wifi, epdg]
        label: "IKE_SA_INIT"
        color: "#1c7ed6"
    ports: {wifi:ue: {text: "untrusted", tone: warn}}
  - caption: "IKE_AUTH carries the phone's NAI in IDi and the IMS APN in IDr, and asks for an IP address and P-CSCF addresses (§7.2.2.1)."
    send:
      - path: [ue, wifi, epdg]
        label: "IKE_AUTH (IDi=NAI, IDr=ims APN)"
        color: "#1c7ed6"
        pdu: {proto: IKEv2 IKE_AUTH, IDi: "NAI from the SIM", IDr: "ims (the APN)", CFG_REQUEST: "IP address, P_CSCF_IP6_ADDRESS"}
  - caption: "The ePDG relays to the AAA server, which challenges with EAP-AKA; the phone's SIM answers, the same mutual check as IMS AKA (IR.51 §4.4)."
    send:
      - {from: epdg, to: aaa, label: "EAP-AKA via AAA"}
      - {path: [epdg, wifi, ue], label: "EAP-Request/AKA-Challenge", color: "#e67700", at: 0.4}
      - {path: [ue, wifi, epdg], label: "EAP-Response/AKA-Challenge", color: "#1c7ed6", at: 0.7}
    ports: {epdg:aaa: {text: "SIM verified", tone: ok}}
  - caption: "The SWu tunnel is up. The phone has an IP address from the packet core and the P-CSCF's address (§7.2.2.1)."
    ports: {epdg:wifi: {text: "SWu IPsec tunnel", tone: ok}}
  - caption: "Inside the tunnel, the phone registers with IMS AKA and sets up its own IPsec SAs with the P-CSCF, as on LTE (IR.51 §2.2)."
    send:
      - path: [ue, wifi, epdg, pgw, pcscf]
        label: "REGISTER (inside the tunnel)"
        color: "#2b8a3e"
    ports: {pcscf:pgw: {text: "IMS registered", tone: ok}}
  - caption: "What you end with: two layers of protection. The tunnel makes the Wi-Fi part of the operator's network; the SAs protect SIP to the P-CSCF, the same on Wi-Fi as on LTE."
```

## Voice over 5G (VoNR), in outline

**The idea.** The IMS doesn't change for 5G. TS 23.228 §4.0 lists the 5GS as one more access network,
and TS 23.501 §5.16.3.1 lists what the 5GS does for the IMS. The 5GS tells the phone whether IMS voice
is supported, carries P-CSCF addresses to it, and supports IMS emergency service. Voice over New
Radio (NR), the 5G radio, is VoLTE's SIP over a different bearer system.

**QoS flows and 5QI.** In the 5GS, "the QoS Flow is the finest granularity of QoS differentiation"
(TS 23.501 §5.7.1.1), and each flow's forwarding treatment is named by a **5G QoS Identifier (5QI)**. TS 23.501 Table 5.7.4-1 keeps the familiar numbers:

| 5QI | Resource type | Default priority | Packet delay budget | Packet error rate | Averaging window | Example service |
|---|---|---|---|---|---|---|
| 1 | GBR | 20 | 100 ms | 10⁻² | 2000 ms | Conversational Voice |
| 5 | Non-GBR | 10 | 100 ms | 10⁻⁶ | N/A | IMS Signalling |

The P-CSCF can ask for the voice flow over Rx, or over N5 to the Policy Control Function (PCF) (TS
23.228 §4.6.1).

**EPS fallback.** A 5G network may tell the phone that IMS voice is supported yet not carry voice on
NR itself. Then, when the request to set up the voice QoS flow reaches the 5G radio network, the
radio network rejects it and moves the phone to LTE. It does so by handover or by redirection (TS
23.501 §5.16.3.10). The voice bearer is then set up there (TS 23.502 §4.13.6.1 step 7). The call
being set up continues, now as VoLTE.

```show
title: "A 5G voice call: on NR, or by EPS fallback"
text: "Two calls from 5G phones. In one, the 5G radio carries the 5QI 1 flow; in the other, it hands the phone to LTE for the voice."
simplifies: "The 5G core's functions are one box, and so is the LTE core; the N26 interface and the measurement reports are left out."
stage:
  nodes:
    ue: {at: [40, 140], kind: phone, label: "5G phone"}
    gnb: {at: [200, 60], kind: router, label: "NR cell"}
    core5: {at: [380, 60], kind: server, label: "5G core"}
    enb: {at: [200, 240], kind: router, label: "LTE cell"}
    epc: {at: [380, 240], kind: server, label: "LTE core (EPC)"}
    ims: {at: [560, 150], kind: server, label: "IMS"}
  links: [ue-gnb, gnb-core5, core5-ims, ue-enb, enb-epc, epc-ims]
simulate:
  - caption: "The phone registered with the IMS over 5G, on a 5QI 5 flow; the 5G core told it IMS voice is supported (TS 23.501 §5.16.3.1)."
    send:
      - path: [ue, gnb, core5, ims]
        label: "INVITE (5QI 5)"
        color: "#1c7ed6"
    ports: {gnb:ue: {text: "5QI 5", tone: info}}
  - caption: "VoNR: the core asks the NR cell for a 5QI 1 flow (GBR, 100 ms, 10^-2), the cell accepts, and voice flows on NR (Table 5.7.4-1)."
    send:
      - {from: core5, to: gnb, label: "add QoS flow, 5QI 1"}
      - {path: [ue, gnb, core5, ims], label: "RTP voice (5QI 1)", color: "#2b8a3e", at: 0.5}
    ports: {gnb:ue: {text: "5QI 5 + 5QI 1", tone: ok}}
  - caption: "EPS fallback: in another network, the NR cell rejects the 5QI 1 request and moves the phone to LTE (TS 23.502 §4.13.6.1 steps 3 to 5)."
    send:
      - {from: core5, to: gnb, label: "add QoS flow, 5QI 1"}
      - {from: gnb, to: core5, label: "rejected: fallback to EPS", color: "#e67700", at: 0.4}
    ports: {gnb:ue: {text: "voice not on NR", tone: warn}}
  - caption: "On LTE, the dedicated voice bearer is set up and the call completes as VoLTE (step 7). The ongoing IMS session is not affected (TS 23.501 §5.16.3.10)."
    send:
      - path: [ue, enb, epc, ims]
        label: "RTP voice (QCI 1)"
        color: "#2b8a3e"
    ports: {enb:ue: {text: "VoLTE", tone: ok}}
  - caption: "What you end with: the same IMS and the same SIP. 5G either carries the voice on 5QI 1 or hands the phone to LTE for it."
```

## Emergency calls over IMS, in outline

`voip-reading-emergency-calling` covered how a SIP network recognizes, locates and routes an
emergency call. TS 23.167 does the same jobs inside the IMS, with a few mobile twists.

**Recognize and register.** A phone that detects an emergency call first makes a separate
**emergency registration** with an emergency indication (TS 23.167 §7.1.1, §7.2). It does so when it
isn't IMS-registered, or when it is roaming. For it, "barring and roaming restrictions are ignored"
(§4.2).

A phone without credentials to authenticate sends the call without registering, marked "anonymous
user" and "emergency service" (§7.4). IMS security bends for it too: on unprotected ports, the
P-CSCF accepts messages "relating to emergency services" (TS 33.203 §7.1).

**Route by location.** The P-CSCF detects emergency requests, prioritizes them, and selects an
**Emergency CSCF (E-CSCF)** "in the same network" (§6.2.1). For a roaming caller that is the visited network: emergency access
exists "to ensure that the session attempt is handled in the VPLMN", the Visited Public Land Mobile
Network (§7.2). The
E-CSCF asks the **Location Retrieval Function (LRF)** for the location and the routing information
and routes the call to the Public Safety Answering Point (PSAP) (§6.2.2, §6.2.3).

The LRF may hand back regional details, such as a PSAP SIP URI or, in North
America, an Emergency Service Query Key (ESQK) the PSAP can use to ask for the location later
(§6.2.3). For a caller without credentials, the E-CSCF derives "a non-dialable callback number"
where local regulation requires one (§4.2).

Location serves two needs: picking the PSAP that serves the area, and giving the PSAP a more
accurate position during or after the call (§4.3).

**The bearers.** For emergency calls the network creates a default bearer with QCI 5 and an
Allocation and Retention Priority value "that is reserved for emergency services" (IR.92 §4.4.1).
Over Wi-Fi, the phone opens a separate SWu tunnel for emergency calls (IR.51 §4.7.3).

```show
title: "An emergency call in the IMS goes to the visited network's E-CSCF"
text: "Alice is roaming abroad and dials the emergency number. Step through the emergency registration, the E-CSCF, and the location lookup that picks the PSAP."
simplifies: "The home network is one box; the LRF's routing and location server parts are one box. Names and the PSAP are fictional."
stage:
  nodes:
    ue: {at: [40, 140], kind: phone, label: "alice (roaming)"}
    pcscf: {at: [200, 140], kind: server, label: "P-CSCF (visited)"}
    home: {at: [200, 20], kind: cloud, label: "home IMS"}
    ecscf: {at: [380, 140], kind: server, label: "E-CSCF (visited)"}
    lrf: {at: [380, 260], kind: server, label: "LRF"}
    psap: {at: [580, 140], kind: operator, label: "local PSAP"}
  links: [ue-pcscf, pcscf-home, pcscf-ecscf, ecscf-lrf, ecscf-psap]
simulate:
  - caption: "Alice is roaming, so her phone first makes an emergency registration with an emergency indication. Roaming restrictions are ignored for it (TS 23.167 §7.2, §4.2)."
    send:
      - path: [ue, pcscf, home]
        label: "REGISTER (emergency)"
        color: "#c92a2a"
      - {path: [home, pcscf, ue], label: "200 OK", color: "#2b8a3e", at: 0.6}
  - caption: "The emergency INVITE arrives. The P-CSCF detects it, prioritizes it, and selects an E-CSCF in its own network, not the home one (§6.2.1)."
    send:
      - path: [ue, pcscf, ecscf]
        label: "INVITE (emergency)"
        color: "#c92a2a"
        pdu: {proto: SIP INVITE, indication: "emergency service", location: "location identifier, if the UE has it"}
    ports: {pcscf:ecscf: {text: "prioritized", tone: warn}}
  - caption: "The E-CSCF asks the LRF for the location and the routing information for the PSAP that serves the area (§6.2.2, §6.2.3)."
    send:
      - {from: ecscf, to: lrf, label: "where is she? which PSAP?"}
      - {from: lrf, to: ecscf, label: "PSAP for this area", color: "#2b8a3e", at: 0.5}
    ports: {ecscf:lrf: {text: "PSAP chosen", tone: ok}}
  - caption: "The E-CSCF routes the call to the local PSAP. The call never went home: the visited network, near Alice, handled it."
    send:
      - path: [ecscf, psap]
        label: "INVITE to the PSAP"
        color: "#c92a2a"
    ports: {psap:ecscf: {text: "answered locally", tone: ok}}
  - caption: "What you end with: the same three jobs as any emergency call (recognize, locate, route) done in the network the caller is in, with security and roaming rules relaxed for it."
```

```quiz
question: "During IMS registration, how does the phone know the challenge really came from its home network?"
choices:
  - text: "It checks the AUTN token: its MAC must match one computed from the key shared with the HSS, and its sequence number must be in range"
    correct: true
    why: "TS 33.203 §6.1.1: the UE calculates XMAC, checks that XMAC = MAC and that the SQN is in the correct range, and only then computes RES. That is the network half of IMS AKA's mutual authentication (§6.1.0)."
  - text: "The P-CSCF signs the 401 response with its TLS certificate"
    why: "IMS AKA uses no certificates on this hop; the proof is AUTN, built from the long-term key that only the ISIM and the HSS share (TS 33.203 §6.1.0)."
  - text: "It doesn't: IMS AKA authenticates only the phone, like a SIP password"
    why: "IMS AKA 'achieves mutual authentication between the ISIM and the HN' (TS 33.203 §6.1.0)."
```

```quiz
question: "A VoLTE call is up. Which bearers carry its SIP and its voice?"
choices:
  - text: "SIP on the default bearer with QCI 5 (non-GBR, 10^-6 loss); voice on a dedicated bearer with QCI 1 (GBR, 100 ms)"
    correct: true
    why: "GSMA IR.92 §4.4.1 puts IMS SIP on a QCI 5 default bearer and §4.4.2 has the network create a QCI 1 dedicated bearer for voice; TS 23.203 Table 6.1.7-A gives their characteristics."
  - text: "Both on QCI 1, so SIP gets the same low delay as the voice"
    why: "QCI 1 is the voice bearer; when SRVCC is deployed it 'shall only be used for the voice bearer' (TS 23.216 §4.1.2)."
  - text: "Both on the phone's internet bearer, with DSCP EF on the voice"
    why: "IR.92 §4.4.1 requires the IMS well-known APN for SIP, and §2.4.3.1 says that without a dedicated bearer the phone must not send media."
```

```quiz
question: "Alice is on a VoLTE call and drives out of LTE coverage into an area with only 3G. What keeps the call going?"
choices:
  - text: "SRVCC: the MME asks an MSC server enhanced for SRVCC to take the voice bearer, and the IMS transfers the session to the circuit"
    correct: true
    why: "TS 23.216 §4.2.2: the MME triggers SRVCC with the MSC server over Sv; the MSC server starts the IMS session transfer and coordinates the CS handover. The call is anchored in the IMS (§4.1.2)."
  - text: "CS fallback: the phone hangs up and redials on 3G"
    why: "CS fallback sends a call to the CS domain when it starts, reusing CS infrastructure where LTE has no voice (TS 23.272 §4.1). It doesn't move a running IMS call."
  - text: "The phone keeps the call on LTE and 3G at the same time until the LTE signal is gone"
    why: "SRVCC 'shall not require UE with multiple RATs capability to simultaneously signal on two different RATs' (TS 23.216 §4.1.2)."
```

```quiz
question: "On Wi-Fi calling, what does the ePDG do that the P-CSCF doesn't?"
choices:
  - text: "It ends the phone's IKEv2 IPsec tunnel across the untrusted Wi-Fi and connects it to the packet core; the P-CSCF is still the SIP proxy inside"
    correct: true
    why: "TS 23.402 §4.3.4 lists termination of IKEv2 signaling, IPsec encapsulation and routing to the PDN gateway among the ePDG's functions; TS 24.302 §7.1 defines the tunnel. IR.51 §2.2 keeps the IMS registration the same as on LTE."
  - text: "It replaces the P-CSCF, so Wi-Fi calls skip IMS registration"
    why: "IR.51 §2.2 requires the same IMS registration and authentication as IR.92 §2.2; the ePDG is a packet gateway, not a CSCF."
  - text: "It converts VoWiFi calls to circuit calls through the MSC"
    why: "The ePDG connects untrusted WLAN access to the EPC over S2b (IR.51 §1.1, TS 23.402); the call stays IMS voice."
```

## Summary

- LTE has no circuit side, so a phone call on LTE is a packet service: SIP and RTP through the IMS.
- The IMS splits the SIP server's work. The P-CSCF sits next to the phone, the I-CSCF finds the
  user's server, the S-CSCF serves the user, and the HSS holds the records.
- IMS AKA registers the phone with the key in its SIM. The phone checks the network before it
  answers, so each side proves itself.
- The keys from registration protect SIP between the phone and the P-CSCF with IPsec, on ports of
  their own.
- SIP uses a bearer with QCI 5, and the voice gets a dedicated bearer with QCI 1 and a guaranteed
  bit rate. The phone waits for that bearer before it sends voice.
- CS fallback moves a call to the circuit network before it starts. SRVCC moves a running IMS call
  there.
- Wi-Fi calling adds an IPsec tunnel to the ePDG. The IMS registration inside it is the same as on
  LTE.
- In 5G the IMS stays. The voice uses a 5QI 1 flow, or the phone falls back to LTE for the call.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| MSC | the switch that handles circuit calls in 2G and 3G networks | Circuit voice and the MSC |
| IMS | IP Multimedia Subsystem, the operator's SIP core | Circuit voice and the MSC |
| P-CSCF, I-CSCF, S-CSCF | the IMS's SIP servers: next to the phone, at the operator's front door, and serving the user | The IMS core |
| HSS | the operator's master database of users | The IMS core |
| IMPI, IMPU | the identity a phone registers with, and the identities others call | The IMS core |
| IMS AKA | registration in which the SIM and the home network each prove they hold the same key | Registering: IMS AKA instead of a password |
| Bearer | a path through the LTE network with one quality class | A VoLTE call |
| QCI | the number that names a bearer's quality class | A VoLTE call |
| Precondition | a rule in the offer that resources must be ready before the callee's phone rings | A VoLTE call |
| CSFB, SRVCC | moving a new call, or a running one, to a circuit | When LTE can't carry the voice |
| ePDG | the operator's gateway that ends the phone's tunnel across Wi-Fi | Voice over Wi-Fi |
| 5QI | the 5G counterpart of the QCI | Voice over 5G (VoNR) |

## Check your understanding

1. Why can't an LTE phone make a circuit-switched call the way a 3G phone can?

   <details class="deeper"><summary>Answer</summary>

   Because "In case of E-UTRAN access, there is no support for CS Domain" (TS 23.002 §3.3.1). Voice
   on LTE has to be a packet service: SIP and RTP through the IMS, or CS fallback to a 2G or 3G
   network.

   </details>

2. The I-CSCF receives an INVITE for one of its operator's users. Where does it learn which S-CSCF to
   send it to?

   <details class="deeper"><summary>Answer</summary>

   From the HSS, over Cx (TS 23.228 §4.6.2). The S-CSCF stored its name in the HSS when the user
   registered (§5.2.2.3 step 7).

   </details>

3. In an IMS AKA challenge, what is in the Digest `nonce`, and what does the phone use as the
   "password"?

   <details class="deeper"><summary>Answer</summary>

   The nonce is the Base64 encoding of RAND and AUTN (RFC 3310 §3.2), and the phone uses the AKA
   result RES as the password for the Digest response (§3.3).

   </details>

4. Why does the P-CSCF still accept some messages on its unprotected port after a phone has
   registered?

   <details class="deeper"><summary>Answer</summary>

   A new REGISTER has to arrive before any SAs exist, and an emergency call must get through even
   without them. TS 33.203 §7.1 allows REGISTER, messages relating to emergency services, and some
   error messages there.

   </details>

5. A 5G network says IMS voice is supported, but your call ends up on LTE. What happened?

   <details class="deeper"><summary>Answer</summary>

   EPS fallback: the 5G radio network rejected the voice QoS flow request and moved the phone to EPS by handover
   or redirection, where the voice bearer was set up (TS 23.501 §5.16.3.10, TS 23.502 §4.13.6.1).

   </details>

## Where you'll see this

- `voip-reading-sip-fundamentals`: registrars, proxies and Digest, the SIP pieces the CSCFs are
  built from.
- `voip-reading-voice-quality-and-qos`: DSCP marking and priority queues, the wired cousin of QCI 1.
- `voip-reading-sip-security`: encrypting SIP signaling and media, the other ways to protect a call.
- `voip-reading-emergency-calling`: `urn:service:sos`, location and PSAP routing, which TS 23.167
  carries into the IMS.

## Reference

- [3GPP TS 23.002](https://www.3gpp.org/ftp/Specs/archive/23_series/23.002/) V19.0.0: Network architecture (CS and PS domains, no CS domain on E-UTRAN §3.3; IMS §3.3a; HLR and HSS §3.4; HSS §4.1.1.1; MSC §4.1.2.1)
- [3GPP TS 23.228](https://www.3gpp.org/ftp/Specs/archive/23_series/23.228/) V20.2.0: IP Multimedia Subsystem (IMS); Stage 2 (architecture §4.0; independence from CS §4.1; private and public identities §4.3.3; CSCF roles §4.6; BGCF §4.6.4; registration flows §5.2.2.3, §5.2.2.4)
- [3GPP TS 33.203](https://www.3gpp.org/ftp/Specs/archive/33_series/33.203/) V20.0.0: 3G security; Access security for IP-based services (IMS AKA §6.1; SA parameters and ports §7.1; SA set-up §7.2; RFC 3329 use, Annex H)
- G. Camarillo, W. Marshall (eds.) and J. Rosenberg, ["Integration of Resource Management and Session Initiation Protocol (SIP)", RFC 3312](https://www.rfc-editor.org/rfc/rfc3312.html), October 2002: §1 ghost rings, the chicken-and-egg problem, preconditions in SDP because they are per stream (A VoLTE call)
- [RFC 3310](https://www.rfc-editor.org/rfc/rfc3310.html): HTTP Digest Authentication Using AKA, A. Niemi, J. Arkko and V. Torvinen, September 2002 (§1 motivation: Digest and AKA, AKA as a one-time password generator, applicable to SIP; algorithm §3.1; nonce §3.2; RES as password §3.3)
- [RFC 3329](https://www.rfc-editor.org/rfc/rfc3329.html): Security Mechanism Agreement for SIP (`Security-Client`, `Security-Server`, `Security-Verify`)
- [3GPP TS 23.203](https://www.3gpp.org/ftp/Specs/archive/23_series/23.203/) V20.2.0: Policy and charging control architecture (QCI definition §3.1; GBR §6.1.7.2; Table 6.1.7-A)
- [3GPP TS 26.171](https://www.3gpp.org/ftp/Specs/archive/26_series/26.171/) V19.0.0: AMR-WB speech codec; General description (§4, §5, Table 1)
- [3GPP TS 26.441](https://www.3gpp.org/ftp/Specs/archive/26_series/26.441/) V19.0.0: Codec for Enhanced Voice Services (EVS); General overview (§4, §5, Tables 1 and 2)
- [3GPP TS 23.272](https://www.3gpp.org/ftp/Specs/archive/23_series/23.272/) V20.1.0: Circuit Switched (CS) fallback in EPS (§4.1; SGs §4.2.1)
- [3GPP TS 23.216](https://www.3gpp.org/ftp/Specs/archive/23_series/23.216/) V19.0.0: Single Radio Voice Call Continuity (SRVCC) (principles §4.1.2; E-UTRAN to UTRAN/GERAN §4.2.2)
- [3GPP TS 23.402](https://www.3gpp.org/ftp/Specs/archive/23_series/23.402/) V19.0.0: Architecture enhancements for non-3GPP accesses (ePDG §3.2; SWu §4.4.1; ePDG functions §4.3.4)
- [3GPP TS 24.302](https://www.3gpp.org/ftp/Specs/archive/24_series/24.302/) V19.0.0: Access to the 3GPP EPC via non-3GPP access networks (tunnel §7.1; ePDG selection §7.2.1.1; IKEv2 tunnel establishment §7.2.2.1)
- [3GPP TS 23.501](https://www.3gpp.org/ftp/Specs/archive/23_series/23.501/) V20.4.0: System architecture for the 5G System (Table 5.7.4-1; IMS support §5.16.3.1; EPS fallback §5.16.3.10)
- [3GPP TS 23.502](https://www.3gpp.org/ftp/Specs/archive/23_series/23.502/) V20.4.0: Procedures for the 5G System (EPS fallback for IMS voice §4.13.6.1)
- [3GPP TS 23.167](https://www.3gpp.org/ftp/Specs/archive/23_series/23.167/) V20.1.0: IMS emergency sessions (§4.2, §4.3; P-CSCF §6.2.1; E-CSCF §6.2.2; LRF §6.2.3; §7.1.1, §7.2, §7.4)
- [GSMA IR.92 v24.0](https://www.gsma.com/newsroom/wp-content/uploads//IR.92-v24.0-2.pdf): IMS Profile for Voice and SMS (§1.1; authentication §2.2.2; preconditions §2.4.1; media §2.4.3.1; codecs §3.2.1; bearers §4.4.1, §4.4.2; Annex A.2, A.3)
- [GSMA IR.51 v10.0](https://www.gsma.com/newsroom/wp-content/uploads//IR.51-v10.0.pdf): IMS Profile for Voice, Video and SMS over untrusted Wi-Fi access (§1.1; §2.2; security §4.4; emergency ePDG §4.7.3; mobility §4.8)
- [RFC 7296](https://www.rfc-editor.org/rfc/rfc7296.html): Internet Key Exchange Protocol Version 2 (IKEv2)
- [RFC 4187](https://www.rfc-editor.org/rfc/rfc4187.html): EAP Method for 3rd Generation Authentication and Key Agreement (EAP-AKA)
