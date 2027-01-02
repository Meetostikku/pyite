# Emergency calling: recognizing, locating and routing a 911 or 112 call

## Introduction

**The problem.** Most calls can fail and be tried again. An emergency call can't. When someone dials `911` in North
America or `112` in Europe, the phone system has to do three jobs that ordinary calls never need:

- **recognize** the call as an emergency, whatever the caller dialed;
- **find out where the caller is**, in words a dispatcher can drive to (street, building, floor);
- **route** the call by that location to the right **Public Safety Answering Point (PSAP)**, which Request for Comments (RFC) 6443 §2
  defines as "a call center that answers emergency calls".

And after the call it must keep a fourth promise: the PSAP must be able to **call back**.

On the old telephone network, the copper pair gave the answer to "where" for free. In Voice over IP
(VoIP), a phone can register from anywhere, so every one of these jobs has to be done on purpose.
This lesson follows an emergency call from the dial pad to the PSAP. It uses the Internet standards
for emergency calls (the Internet Engineering Task Force's framework, RFC 6443, and its best current
practice, RFC 6881, BCP 181) and the U.S. rules an office phone system must follow: sections 9.16
and 9.11 of Title 47 of the Code of Federal Regulations (CFR), written 47 CFR 9.16 and 9.11. Rules in other countries differ; check your own regulator's.

**Where it came from.** The module's first reading, `voip-reading-voice-over-ip-basics`, tells how
voice came to ride in packets; `voip-reading-pbx-trunks-and-numbering` told how VoIP was made to answer
for 911 in 2005. The emergency number itself is older than any of it.

**How 911 came to be, 1967 and 1968.** In 1967 the President's Commission on Law Enforcement and
Administration of Justice recommended that a single police telephone number be established, and in
October 1967 the President's Commission on Civil Disorders contacted the chairman of the Federal
Communications Commission (FCC), who involved American Telephone and Telegraph Company (AT&T). AT&T
announced 911 as the universal emergency number on 12 January 1968. A county history that reviewed
AT&T's own account says it does not explain how 911 was chosen ([Mercer County, Pennsylvania, "911
-- A Different View"](https://www.mercercountypa.gov/DPS/history.htm)).

On 16 February 1968 Rankin Fite, Speaker of the Alabama House according to the Congressional Record,
dialed 911 in the Haleyville, Alabama, mayor's office, and Congressman Tom Bevill answered at the
police station ([Congressional Record, 27 May
1999](https://www.govinfo.gov/content/pkg/CREC-1999-05-27/html/CREC-1999-05-27-pt1-PgE1131.htm)).

**Why the Internet needed its own design.** RFC 6443 describes how the old design has to change.
Calling over the Internet mixes many services on one infrastructure, separates the access provider
from the application provider, carries video and text as well as voice, and lets even "fixed" phones
move.

The RFC says many of the technical advantages of Internet multimedia "require re-thinking the
traditional emergency calling architecture". The authors also see an opportunity: to improve
emergency calling while possibly lowering its cost and complexity. The RFC also expects a long
overlap, since many legacy networks that route by telephone number "will persist long after most
systems have been upgraded", so gateways will be needed ([RFC 6443
§1](https://www.rfc-editor.org/rfc/rfc6443.html#section-1)).

**The Internet framework, 2011.** RFC 6443 (December 2011) is by Brian Rosen (NeuStar), Henning
Schulzrinne (Columbia University), James Polk (Cisco Systems) and Andrew Newton (TranTech/MediaSolv)
([RFC 6443](https://www.rfc-editor.org/rfc/rfc6443.html)).

**Where this lesson fits.** It is the eighth reading of the IP telephony module. It fills in the
emergency outline of `voip-reading-pbx-trunks-and-numbering` and comes before
`voip-reading-sip-security`.

## Before you start

- `pbx-trunks-and-numbering` (`voip-reading-pbx-trunks-and-numbering`): what a PBX and a trunk do, and the outline
  of emergency calling, which this reading fills in.
- The SIP fundamentals and SIP call flow readings: INVITE, the Request-URI, Contact, and how a Route header steers
  a request.
- The SDP and RTP reading: a SIP message can carry a body, such as an SDP offer.

## How the old network did it: ANI, the selective router and ALI

**The problem.** A dispatcher needs an address, but a telephone switch only knows numbers and wires.

**The fix (Enhanced 911, E911).** In the U.S., emergency calls travel on a **Wireline E911
Network**: a dedicated network, "largely separate from the public switched telephone network", that
includes a **selective router** (47 CFR 9.3). Two lookups use the caller's number:

1. **Routing by number.** The call carries the caller's **Automatic Number Identification (ANI)**,
   which "identifies the calling party and may be used as the callback number" (47 CFR 9.3). The
   selective router picks the PSAP that serves that number.
2. **Location by number.** The PSAP gets the address from the **Automatic Location Information
   (ALI)** database: the information "that permits emergency service providers to identify the
   geographic location of the calling party" (47 CFR 9.3).

Both lookups assume a number lives at one address. For a copper line that is true: the carrier
wired it there. For a VoIP phone it is only true until the phone moves. Interconnected VoIP
providers in the U.S. still hand 911 calls to this network: calls "must be routed through the use
of ANI and, if necessary, pseudo-ANI, via the dedicated Wireline E911 Network", and the location
must be available "from or through the appropriate automatic location information (ALI) database"
(47 CFR 9.11(b)(2)(iii) and (iv)). What changes with VoIP is who keeps the address behind the
number current.

```mermaid
flowchart LR
  T["Telephone<br/>(ANI 2065550100)"] --> E["End office"]
  E --> S["Selective router<br/>(PSAP by ANI)"]
  S --> P["PSAP"]
  P -. "ANI lookup" .-> A[("ALI database<br/>number → address")]
```

```show
title: "E911 on the old network: two lookups by the caller's number"
text: "A wired telephone dials 911. Step through how its number picks the PSAP and then the address, and see what happens when the same number moves."
simplifies: "The selective router and the ALI database are drawn as one box each; the carrier's trunks between them and the way the PSAP's equipment queries ALI are left out. The numbers are fictional."
stage:
  nodes:
    tel: {at: [40, 130], kind: phone, label: "telephone"}
    eo: {at: [200, 130], kind: exchange, label: "end office"}
    sr: {at: [360, 130], kind: server, label: "selective router"}
    psap: {at: [540, 60], kind: operator, label: "PSAP"}
    ali: {at: [540, 210], kind: server, label: "ALI database"}
  links: [tel-eo, eo-sr, sr-psap, psap-ali]
tables:
  "ALI database":
    columns: [number, address]
    rows: [["206 555 0100", "100 Example St, floor 4"]]
simulate:
  - caption: "The caller dials 911. The end office sends the call into the Wireline E911 Network with the caller's number, the ANI 206 555 0100."
    send:
      - path: [tel, eo, sr]
        label: "911, ANI 206 555 0100"
        pdu: {proto: E911 call, ANI: "206 555 0100", dialed: "911"}
  - caption: "The selective router picks the PSAP that serves this number and sends the call there. No address has been looked at yet: routing is by number."
    send:
      - path: [sr, psap]
        label: "911, ANI 206 555 0100"
    ports: {psap:sr: {text: "PSAP by ANI", tone: ok}}
  - caption: "The PSAP looks the ANI up in the ALI database and gets the address the carrier stored for that line. The dispatcher sees 100 Example St, floor 4."
    send:
      - {from: psap, to: ali, label: "ALI query: 206 555 0100"}
      - {from: ali, to: psap, label: "100 Example St, floor 4", color: "#2b8a3e", at: 0.5}
    ports: {psap:ali: {text: "address found", tone: ok}}
  - caption: "What you end with: both lookups use the number. That works while a number stays on one wire. A VoIP phone that keeps its number in a new building sends the same ANI, and gets the old address unless someone updates the ALI record."
    tables: {"ALI database": {set: [["206 555 0100", "100 Example St, floor 4 (still, even if the phone moved)"]]}}
```

## Recognizing the call: dial strings and `urn:service:sos`

**The problem.** People dial what they know: `911`, `112`, `999`, or a local number. A Private Branch Exchange (PBX) that
needs `9` for an outside line, or a phone that doesn't know the local number, can delay the call.

**The fix, in the Session Initiation Protocol (SIP).** RFC 6881 asks both ends to watch for emergency **dial strings**. "Endpoints
SHOULD recognize dial strings of emergency calls" (ED-3), and proxies should catch what the phone
missed (SP-2). Once recognized, the call is marked with a service Uniform Resource Name (URN):
"Emergency calls MUST be marked with a service URN in the Request-URI of the INVITE" (ED-4/SP-3).

The service URN comes from RFC 5031: `urn:service:sos` for any emergency, and nine sub-services,
such as `urn:service:sos.police`, `.fire`, `.ambulance`, `.marine`, `.mountain`, `.poison`, `.gas`,
`.physician` and `.animal-control` (RFC 5031 §4.2). A URN names the service, not a number, so the
same call works in any country.

Which digits count as an emergency depends on where the caller is, so "Emergency dial strings SHOULD
be determined from LoST" (ED-7/SP-6), the location-to-service mapping protocol that "Routing by
location" explains.

**The fix, in U.S. law.** An office phone system is a **multi-line telephone system (MLTS)**: PBX,
key systems, Centrex and VoIP systems alike (47 CFR 9.3). The Kari's Law Act of 2017 (Pub. L.
115-127) put rules for them into law, and the Federal Communications Commission (FCC) rule 47 CFR 9.16 says two things about one:

- **Direct dialing.** A user must be able to call 911 "without dialing any additional digit, code,
  prefix, or post-fix, including any trunk-access code such as the digit 9" (§9.16(b)(1)).
- **Notification.** Where the system can do it without new hardware or software, it must tell
  someone on site, a front desk or security office, that 911 was called (§9.16(b)(2)). The
  notice must start with the call, "must not delay the call to 911", and go where someone will
  see or hear it. It carries the fact that 911 was called, a callback number, and the location the
  system sent (§9.3, "MLTS notification").

```show
title: "An office phone dials 911: recognized, marked and announced"
text: "Alice's desk phone normally needs 9 for an outside line. Step through how the PBX treats 911."
simplifies: "The carrier side is one box; how the PBX reaches the carrier (a SIP trunk or a gateway) is left out. The notification is drawn as one message to the security desk; real systems use on-screen alerts, text messages or email (47 CFR 9.3)."
stage:
  nodes:
    alice: {at: [40, 130], kind: phone, label: "alice (desk phone)"}
    pbx: {at: [220, 130], kind: pbx, label: "office PBX"}
    carrier: {at: [420, 130], kind: cloud, label: "carrier, to the PSAP"}
    desk: {at: [220, 250], kind: operator, label: "security desk"}
  links: [alice-pbx, pbx-carrier, pbx-desk]
simulate:
  - caption: "Alice dials 911, with no 9 in front. 47 CFR 9.16(b)(1) says that must work, whatever prefix other outside calls need."
    send:
      - {from: alice, to: pbx, label: "dials 911"}
    ports: {alice:pbx: {text: "911, no prefix", tone: info}}
  - caption: "The PBX matches 911 as an emergency dial string (RFC 6881 ED-3/SP-2) and sends the call out marked with the service URN (ED-4/SP-3), not as an ordinary outside call."
    send:
      - path: [pbx, carrier]
        label: "INVITE urn:service:sos"
        color: "#c92a2a"
        pdu: {proto: SIP, Request-URI: "urn:service:sos", To: "urn:service:sos", dialed: "911"}
  - caption: "At the same moment, and without holding the call back, the PBX tells the security desk: a 911 call, alice's callback number and the location it sent (47 CFR 9.16(b)(2), 9.3)."
    send:
      - {from: pbx, to: desk, label: "notice: 911 from alice, floor 4", color: "#e8590c"}
    ports: {desk:pbx: {text: "911 alert", tone: warn}}
  - caption: "What you end with: the call left at once, marked as an emergency, and someone in the building knows to meet the responders. Neither job waited for the other."
```

## Where is the caller? Location by value or by reference

**The problem.** A VoIP call reaches the network as packets from an Internet Protocol (IP) address. An IP address is
not an address you can drive to.

**Where the location comes from.** RFC 6443 §6.2 names four sources: the user types it in, a
**wire database** maps a switch port or cable to a room, the device measures it (with the Global Positioning System, GPS), or the
network measures it.

A phone learns its location by asking for it with a **location configuration protocol**: Dynamic
Host Configuration Protocol (DHCP) location options, or **HTTP-Enabled Location Delivery (HELD)**
from a **Location Information Server (LIS)** (RFC 5985 §3, §4). RFC 6881 ED-21 asks devices to
support both, plus LLDP-MED (Link Layer Discovery Protocol, Media Endpoint Discovery) on wired
Ethernet, the same protocol `voip-voice-vlan` uses to hand a phone its voice virtual LAN (VLAN).

**What a location looks like.** The standard container is the **Presence Information Data Format
Location Object (PIDF-LO)**, an Extensible Markup Language (XML) document (RFC 4119). Its `geopriv` element holds exactly one
`location-info`, the place itself, and one `usage-rules`, what the receiver may do with it, such as
`retransmission-allowed` (RFC 4119 §2.2.1, §2.2.2). A place is either a point in coordinates or a
**civic address** with RFC 5139's labels: `country`, `A1` (state), `A3` (city), `RD` (road), `HNO`
(house number), `FLR` (floor), `ROOM` and more.

**How it rides on the call.** RFC 6442 adds a SIP header, `Geolocation`, with two forms (§3.1, §3.2,
§4.1). Each holds a Uniform Resource Identifier (URI); the by-value form uses a `cid:` Uniform
Resource Locator (URL), which points at a part of the message itself (RFC 2392):

| Form | `Geolocation:` holds | Where the location is |
|---|---|---|
| **By value** | a `cid:` URL | in the INVITE itself, as an `application/pidf+xml` body part |
| **By reference** | an `http:`, `https:`, `sip:` or `sips:` URI | on a server: the receiver fetches (dereferences) it |

A second header, `Geolocation-Routing`, says whether proxies may route on the location: only `yes`
or `no` are defined, and a missing header means `no` (RFC 6442 §4.2). For emergency calls, the
location is not optional: "Location sent between SIP entities MUST be conveyed using the extension
described in [RFC6442]" (RFC 6881 ED-33/SP-15), and Transport Layer Security (TLS) "MUST be used to protect location"
(ED-47/SP-24). A server that can't use the location it got answers **`424 Bad Location
Information`** (RFC 6442 §4.3), though not on an emergency call ("Routing by location" says why).

This INVITE is RFC 6442's own example (§5.1), trimmed; the `cid:` value matches the body part's
`Content-ID`:

```text
INVITE sips:bob@biloxi.example.com SIP/2.0
Via: SIPS/2.0/TLS pc33.atlanta.example.com;branch=z9hG4bK74bf9
From: Alice <sips:alice@atlanta.example.com>;tag=9fxced76sl
Geolocation: <cid:target123@atlanta.example.com>      <-- location by value, in this message
Geolocation-Routing: no                               <-- proxies may not route on it
Content-Type: multipart/mixed; boundary=boundary1

--boundary1
Content-Type: application/sdp                         <-- the usual media offer
...
--boundary1
Content-Type: application/pidf+xml
Content-ID: <target123@atlanta.example.com>           <-- the part the cid: names
  <gp:geopriv>
    <gp:location-info> ... <gml:pos>32.86726 -97.16054</gml:pos> ... </gp:location-info>
    <gp:usage-rules> <gbp:retransmission-allowed>false</gbp:retransmission-allowed> ... </gp:usage-rules>
    <gp:method>802.11</gp:method>
  </gp:geopriv>
--boundary1--
```

RFC 6442's example routes an ordinary call, so it says `Geolocation-Routing: no` and is addressed to
bob. An emergency INVITE carries the same two headers but is addressed to `urn:service:sos`.

```show
title: "Getting a location and putting it on the call"
text: "Alice's phone asks the building's location server where it is, then carries the answer in its emergency INVITE. Compare by value with by reference."
simplifies: "HELD is drawn as one request and one answer; the HTTP exchange, the LIS's own lookup (switch port, wireless access point) and the TLS sessions are left out. The address is fictional."
stage:
  nodes:
    phone: {at: [40, 140], kind: phone, label: "alice's phone"}
    lis: {at: [40, 20], kind: server, label: "LIS (location server)"}
    proxy: {at: [260, 140], kind: pbx, label: "PBX / proxy"}
    psap: {at: [500, 140], kind: operator, label: "PSAP"}
  links: [phone-lis, phone-proxy, proxy-psap, lis-psap]
simulate:
  - caption: "Alice's phone asks the location server where it is, with HELD (RFC 5985). The server knows which switch port the phone is on and answers with a PIDF-LO."
    send:
      - {from: phone, to: lis, label: "HELD: where am I?"}
      - {from: lis, to: phone, label: "PIDF-LO: US, WA, Example St 100, FLR 4", color: "#2b8a3e", at: 0.5}
    ports: {phone:lis: {text: "knows FLR 4", tone: ok}}
  - caption: "By value: the phone puts the PIDF-LO in the INVITE as a second body part, and points at it with Geolocation: <cid:...> (RFC 6442 §3.1)."
    send:
      - path: [phone, proxy, psap]
        label: "INVITE urn:service:sos + PIDF-LO"
        color: "#c92a2a"
        pdu: {proto: SIP, Request-URI: "urn:service:sos", Geolocation: "<cid:loc1@phone.example.com>", body: "SDP + application/pidf+xml"}
  - caption: "By reference: instead, the server hands the phone a location URI. The INVITE carries only that URI (Geolocation: <https://lis.example.com/...>), and the PSAP fetches the location from the server (RFC 6442 §3.2)."
    send:
      - path: [phone, proxy, psap]
        label: "INVITE + Geolocation: <https://lis...>"
        color: "#c92a2a"
        pdu: {proto: SIP, Request-URI: "urn:service:sos", Geolocation: "<https://lis.example.com/loc/7f3a>", body: "SDP only"}
        new: [Geolocation, body]
      - {from: psap, to: lis, label: "dereference the URI", at: 0.6}
      - {from: lis, to: psap, label: "PIDF-LO: FLR 4", color: "#2b8a3e", at: 0.8}
  - caption: "What you end with: either way the PSAP gets the same PIDF-LO. By value travels with the call; by reference lets the server update the location while the call lasts, but needs the PSAP to reach the server."
```

## Routing by location: LoST and the ESRP

**The problem.** The location is on the call. Now which of thousands of PSAPs should take it? A
phone in a hotel near a county line must reach the PSAP for that side of the line.

**The fix.** The **Location-to-Service Translation (LoST)** protocol is "an XML-based protocol for
mapping service identifiers and geodetic or civic location information to service contact URIs"
(RFC 5222, Abstract). A client sends a `findService` request with the location and a service URN,
such as `urn:service:sos.police`. The answer returns "the service URLs in one or more <uri>
elements" (RFC 5222 §5.8), and can also give the `<serviceNumber>`, the digits that reach the service
there, such as `911` (RFC 5222 §5.7). That is how a phone learns the local dial strings.

The URI that comes back may lead to a PSAP, or to an **Emergency Services Routing Proxy (ESRP)**:
"a SIP proxy server that is the incoming call proxy in the emergency services domain", serving a
group of PSAPs (RFC 6443 §3). The phone or its proxy puts the URI in a `Route` header (RFC 6881
§9.2, ED-62 item 4) and sends the INVITE with ordinary SIP routing (ED-56/SP-29).

**When the phone can't.** A phone may have no LoST answer. Then it doesn't guess: it "MUST signal
an emergency call without a Route header containing a PSAP URI" (ED-55), and the proxy MUST do the
LoST mapping itself (SP-25). A proxy that recognizes the dial string for the phone does the rest of
the phone's job too: it adds a `Geolocation` header by reference, because "proxies are not allowed to
insert bodies", maps the location with LoST, adds the `Route` and replaces the dialed digits in the
Request-URI with the service URN (RFC 6881 §9.3, SP-33 item 1).

RFC 6881 §9.3 sums it up: "Emergency calls are always routed by location." So a proxy SHOULD NOT
reject an emergency call with `424`, and SHOULD NOT obey `Geolocation-Routing: no` (or a missing
header) when it must query LoST (SP-33 items 5 and 6).

```show
title: "LoST picks the answering point from the location"
text: "Two phones dial 911 through the same proxy, one on each side of a county line. Step through how the location decides where each call goes."
simplifies: "One LoST server answers directly; real LoST servers can forward or redirect a query to other servers. The ESRP is drawn in front of both PSAPs, and the county names and URIs are fictional."
stage:
  nodes:
    a: {at: [40, 60], kind: phone, label: "phone A (Kent County)"}
    b: {at: [40, 220], kind: phone, label: "phone B (Pine County)"}
    proxy: {at: [220, 140], kind: pbx, label: "proxy"}
    lost: {at: [220, 20], kind: server, label: "LoST server"}
    esrp: {at: [420, 140], kind: server, label: "ESRP"}
    p1: {at: [600, 60], kind: operator, label: "Kent PSAP"}
    p2: {at: [600, 220], kind: operator, label: "Pine PSAP"}
  links: [a-proxy, b-proxy, proxy-lost, proxy-esrp, esrp-p1, esrp-p2]
tables:
  "LoST answers":
    columns: [location, service, uri, serviceNumber]
    rows: []
simulate:
  - caption: "Phone A's INVITE arrives with no Route header: the phone had no LoST answer of its own (RFC 6881 ED-55). The proxy must do the mapping (SP-25)."
    send:
      - path: [a, proxy]
        label: "INVITE urn:service:sos (no Route)"
        color: "#c92a2a"
        pdu: {proto: SIP, Request-URI: "urn:service:sos", Geolocation: "Kent County address", Route: "(none)"}
  - caption: "The proxy sends LoST a findService request: this location, this service URN. The answer is a URI and the local digits (RFC 5222 §5.7, §5.8)."
    send:
      - {from: proxy, to: lost, label: "findService: Kent address, urn:service:sos"}
      - {from: lost, to: proxy, label: "<uri> sip:kent@esrp.example.net", color: "#2b8a3e", at: 0.5}
    tables: {"LoST answers": {set: [["Kent County address", "urn:service:sos", "sip:kent@esrp.example.net", "911"]]}}
  - caption: "The proxy adds a Route header with that URI and forwards the call. The ESRP, the front door of the emergency network, hands it to the Kent PSAP."
    send:
      - path: [proxy, esrp, p1]
        label: "INVITE, Route: sip:kent@esrp..."
        color: "#c92a2a"
    ports: {p1:esrp: {text: "right PSAP", tone: ok}}
  - caption: "Phone B dials the same 911 through the same proxy. Its location is in Pine County, so LoST returns a different URI and the ESRP sends it to the Pine PSAP."
    send:
      - path: [b, proxy]
        label: "INVITE urn:service:sos"
        color: "#c92a2a"
      - {from: proxy, to: lost, label: "findService: Pine address", at: 0.4}
      - {from: lost, to: proxy, label: "<uri> sip:pine@esrp.example.net", color: "#2b8a3e", at: 0.6}
      - {path: [proxy, esrp, p2], label: "INVITE, Route: sip:pine@esrp...", color: "#c92a2a", at: 0.8}
    tables: {"LoST answers": {set: [["Pine County address", "urn:service:sos", "sip:pine@esrp.example.net", "911"]]}}
    ports: {p2:esrp: {text: "right PSAP", tone: ok}}
  - caption: "What you end with: the same digits, the same proxy, two answering points. The location on the call, not the phone's number or its PBX, decided where each call went."
```

## After the call connects: callback, features off, plain media

**The problem.** The caller hangs up, or the call drops, and the dispatcher needs them back. Or a
feature that helps ordinary calls gets in the way: call waiting, a transfer, do-not-disturb.

**The fix.** RFC 6881 has a list. The main items:

| Rule (RFC 6881) | What it means |
|---|---|
| ED-62 item 5, ED-63/SP-34 | The INVITE's `Contact` must be globally routable and stay valid for several minutes after the call, so the PSAP can call this exact device back. A Back-to-Back User Agent (B2BUA) may map a local URI to a routable one. |
| SP-36 | A persistent address of record, in `P-Asserted-Identity` or in a `From` protected by an `Identity` header, for a later callback. |
| SP-35 | Callbacks within 30 minutes "must reach the device regardless of" do-not-disturb or call forwarding. |
| ED-66/SP-38 | During the call, turn off features that would interrupt it: call waiting, call transfer, three-way calling, hold, outbound call blocking. |
| ED-68/SP-40 | Turn off do-not-disturb and every kind of call forward, for "approximately 30 minutes" after the call. |
| ED-64/SP-37 | If the PSAP transfers the call (a `REFER`), the phone must follow it. |
| ED-72/SP-41 | G.711 must be supported, A-law, and µ-law where it is used in North America; otherwise a transcoder must make sure the PSAP gets a G.711 offer. |
| ED-57/SP-30, ED-58/SP-31 | Use TLS (or IPsec) for the signaling, and if TLS fails, retry without it. A call that can't be encrypted still goes through. |

The last rule is worth a second look. Everywhere else in this module, security comes first: a call
that fails its TLS handshake fails. For an emergency call, the call wins.

```show
title: "The PSAP calls back while do-not-disturb is on"
text: "Alice's call dropped. Step through the callback, first on an ordinary PBX, then on one that follows RFC 6881."
simplifies: "The callback is drawn as one INVITE through the PBX; the carrier and the PSAP's equipment are left out. The 30-minute window is from RFC 6881 SP-35 and ED-68."
stage:
  nodes:
    alice: {at: [40, 130], kind: phone, label: "alice (DND on)"}
    pbx: {at: [240, 130], kind: pbx, label: "office PBX"}
    vm: {at: [240, 250], kind: server, label: "voicemail"}
    psap: {at: [460, 130], kind: operator, label: "PSAP"}
  links: [alice-pbx, pbx-psap, pbx-vm]
simulate:
  - caption: "Alice's 911 call dropped after a few seconds. Her phone has do-not-disturb on, which sends every incoming call to voicemail."
    ports: {alice:pbx: {text: "DND on", tone: warn}}
  - caption: "The PSAP calls back the Contact from her INVITE. An ordinary PBX applies DND as usual and sends the call to voicemail. The dispatcher hears a greeting."
    send:
      - path: [psap, pbx, vm]
        label: "callback INVITE → voicemail"
        color: "#c92a2a"
    ports: {vm:pbx: {text: "DND applied", tone: bad}}
  - caption: "On a PBX that follows RFC 6881, the 911 call turned DND and call forwarding off for about 30 minutes (ED-68/SP-40). The same callback rings alice's phone (SP-35)."
    send:
      - path: [psap, pbx, alice]
        label: "callback INVITE → alice rings"
        color: "#2b8a3e"
    ports: {alice:pbx: {text: "DND suspended, rings", tone: ok}}
  - caption: "What you end with: the callback reached the phone that made the call, past a feature that would have hidden it. After the window, DND works again."
```

## What each kind of phone must send: the U.S. rules

**The problem.** "Send the location" means different things for a desk phone that never moves, a
softphone that roams around a campus, and a laptop at home.

**The U.S. answer.** The FCC calls the location it wants a **dispatchable location**: "the validated
street address of the calling party, plus additional information such as suite, apartment or
similar information necessary to adequately identify the location" (47 CFR 9.3). Section 506 of
the Ray Baum's Act of 2018 (Pub. L. 115-141) told the FCC to make sure it is sent "regardless of the
technological platform used"; 47 CFR 9.16 and 9.11 are the result. An office system's devices fall
in three classes. **On-premises** means inside the property "under the operational control of a
single administrative authority" (§9.3).

| Device (MLTS, 47 CFR 9.16(b)(3)) | Since | Must send |
|---|---|---|
| On-premises **fixed** telephone | 6 January 2021 | automated dispatchable location |
| On-premises **non-fixed** device | 6 January 2022 | automated dispatchable location when technically feasible; otherwise one the user updates by hand, or **alternative location information** |
| **Off-premises** device | 6 January 2022 | automatic dispatchable location if technically feasible; otherwise a user-updated one, or the best available location, which may be coordinates |

Alternative location information is enough to find "the caller's civic address and approximate
in-building location, including floor level, in large buildings" (47 CFR 9.3).

A VoIP *service* provider has its own rule, 47 CFR 9.11(b)(4): **fixed** service, automated
dispatchable location with each 911 call. **Non-fixed** service ("capable of being used from more
than one location") sends automated dispatchable location if technically feasible. Otherwise it
uses one of three fallbacks. It can keep a **Registered Location** that the user can update at
will, and notice when 911 is called from somewhere else, then prompt or update it. It can send
alternative location information. Or it can route the call to a national emergency call center.

**Elsewhere.** In the European Union, `112` "is the European emergency phone number, available
everywhere in the EU, free of charge", the single European emergency number since 1991, and the
European Electronic Communications Code makes sure people can call it wherever they are in Europe
(European Commission, *112*). National rules on PBXs and VoIP differ.

```show
title: "One company, three phones, three location answers"
text: "Three of the company's devices dial 911. Step through what 47 CFR 9.16 asks each one to send."
simplifies: "One PBX serves all three devices, and its carrier side is one box. How the PBX learns each location (a wire map, Wi-Fi, the user) is drawn as a chip; the addresses are fictional."
stage:
  nodes:
    desk: {at: [40, 40], kind: phone, label: "desk phone (fixed)"}
    soft: {at: [40, 140], kind: phone, label: "campus softphone"}
    home: {at: [40, 240], kind: phone, label: "laptop at home"}
    pbx: {at: [260, 140], kind: pbx, label: "company PBX"}
    psap: {at: [480, 140], kind: operator, label: "PSAP"}
  links: [desk-pbx, soft-pbx, home-pbx, pbx-psap]
tables:
  "Location sent":
    columns: [device, class (47 CFR 9.16), location sent]
    rows: []
simulate:
  - caption: "The desk phone never moves. The PBX's wire map ties its switch port to building 1, floor 4, room 412, so it sends that automatically (§9.16(b)(3)(i))."
    send:
      - path: [desk, pbx, psap]
        label: "911 + Bldg 1, FLR 4, ROOM 412"
        color: "#c92a2a"
    tables: {"Location sent": {set: [["desk phone", "on-premises fixed", "automated dispatchable location"]]}}
  - caption: "The softphone roams the campus. The PBX can place it automatically by the Wi-Fi access point it uses, so it must (§9.16(b)(3)(ii)); without that, the user's own update or alternative location information, with the floor, would do."
    send:
      - path: [soft, pbx, psap]
        label: "911 + Bldg 2, FLR 1 (by access point)"
        color: "#c92a2a"
    ports: {soft:pbx: {text: "placed by Wi-Fi", tone: info}}
    tables: {"Location sent": {set: [["campus softphone", "on-premises non-fixed", "automated if technically feasible"]]}}
  - caption: "The laptop is at an employee's home, off the premises. The PBX can't see that network, so it sends the address the user entered when they started working from home (§9.16(b)(3)(iii))."
    send:
      - path: [home, pbx, psap]
        label: "911 + user-entered home address"
        color: "#c92a2a"
    ports: {home:pbx: {text: "user updated", tone: info}}
    tables: {"Location sent": {set: [["laptop at home", "off-premises", "automatic if feasible, else user-updated or best available"]]}}
  - caption: "What you end with: one PBX, three answers. The rules follow what the system can know about each device, and fall back to the user, or to coordinates, only when it can't know more."
```

```quiz
question: "A SIP phone with no LoST answer of its own recognizes 911. What should its INVITE look like, per RFC 6881?"
choices:
  - text: "Request-URI urn:service:sos, its location in a Geolocation header, and no Route header with a PSAP URI, so the proxy does the mapping"
    correct: true
    why: "ED-55 says a device without a LoST mapping signals the emergency call without a PSAP Route header; SP-25 makes the proxy do the LoST lookup. The service URN (ED-4) and the location (ED-33) are still required."
  - text: "Request-URI sip:911@the-pbx, the same as any other outside call, so nothing special is needed"
    why: "RFC 6881 ED-4/SP-3 requires a service URN in the Request-URI. A phone that can't interpret dial strings sends a dial string URI and the proxy must recognize it (SP-2)."
  - text: "It should wait until it gets a LoST answer, because routing without a PSAP URI could reach the wrong PSAP"
    why: "The call must not wait. The proxy performs the mapping (SP-25), using the location the call carries."
```

```quiz
question: "A PSAP's dereference of a location URI fails because the location server is down. Which form of location conveyance would have avoided that?"
choices:
  - text: "Location by value: the PIDF-LO travels in the INVITE as a body part named by a cid: URL"
    correct: true
    why: "By value (RFC 6442 §3.1) puts the location in the message itself, so the PSAP needs nothing else to read it."
  - text: "Geolocation-Routing: yes"
    why: "That header only says whether proxies may route on the location (RFC 6442 §4.2). It doesn't change where the location is kept."
  - text: "A 424 Bad Location Information response"
    why: "424 is how a server rejects a request because of its location contents (RFC 6442 §4.3). It reports the problem; it doesn't deliver the location."
```

```quiz
question: "An office PBX requires 9 for outside calls. A user dials 911. Under 47 CFR 9.16, what must happen?"
choices:
  - text: "The call goes to 911 without the 9, and, if the system can do it without new hardware or software, a notice goes to someone on site at the same time"
    correct: true
    why: "§9.16(b)(1) bans any prefix for 911, and §9.16(b)(2) requires MLTS notification that starts with the call and never delays it."
  - text: "The PBX plays a prompt asking the user to dial 9 911"
    why: "Asking for a trunk-access code is exactly what §9.16(b)(1) forbids."
  - text: "The PBX holds the call until the security desk confirms the notice"
    why: "The notification must not delay the call to 911 (§9.16(b)(2)(ii))."
```

## Summary

- An emergency call has three jobs that ordinary calls don't: recognize it, find the caller, and
  route it by that location. The answering point must also be able to call back.
- The old network uses the caller's number twice: to pick the answering point and to look up the
  address. That fails when a number moves with its phone.
- A recognized emergency call is marked with a service URN in the Request-URI, so it means the same
  in any country.
- U.S. rules for office phone systems require dialing 911 with no prefix, and a notice to someone on
  site that never delays the call.
- Location travels in a PIDF-LO document, either inside the INVITE (by value) or as a URI that the
  receiver fetches (by reference).
- LoST turns a location and a service URN into the address of the right answering point. If the
  phone has no answer, the proxy must ask.
- After the call, do-not-disturb and call forwarding stay off for about 30 minutes, so that a
  callback reaches the phone.
- An emergency call goes ahead even when TLS fails.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| PSAP | Public Safety Answering Point, the call center that answers emergency calls | How the old network did it |
| ANI | Automatic Number Identification, the caller's number as it travels with the call | How the old network did it |
| ALI | Automatic Location Information, the address stored for a number | How the old network did it |
| Selective router | the switch that picks the PSAP by the caller's number | How the old network did it |
| Service URN | a name for a service, such as emergency help, instead of a number | Recognizing the call |
| MLTS | multi-line telephone system, the U.S. rules' name for an office phone system | Recognizing the call |
| PIDF-LO | the XML document that carries a location | Where is the caller? |
| Location by value, by reference | the location in the message itself, or a URI to fetch it from | Where is the caller? |
| LoST | the protocol that maps a location and a service to an address to call | Routing by location: LoST and the ESRP |
| ESRP | Emergency Services Routing Proxy, the emergency network's incoming SIP proxy | Routing by location: LoST and the ESRP |
| Dispatchable location | a validated street address plus details such as the floor or apartment | What each kind of phone must send |
| Registered Location | the address a VoIP customer gives and can update | What each kind of phone must send |

## Check your understanding

1. Why does Enhanced 911 on the old network break for a VoIP phone that moves, even though the
   call reaches the PSAP?

   <details class="deeper"><summary>Answer</summary>

   Both lookups use the caller's number: the selective router picks the PSAP by ANI, and the PSAP
   gets the address from the ALI record for that number. A moved VoIP phone keeps its number, so
   it reaches the PSAP and shows the address for the old location until someone updates the
   record.

   </details>

2. What does `Geolocation: <cid:loc1@phone.example.com>` tell a proxy, and what would a `https:`
   URI there tell it instead?

   <details class="deeper"><summary>Answer</summary>

   A `cid:` URL means location by value: the PIDF-LO is a body part of this same message, the one
   whose `Content-ID` matches. Any other scheme is a location URI: location by reference, which the
   receiver must fetch from the server (RFC 6442 §3, §4.1).

   </details>

3. Two phones on the same PBX dial `911` from opposite sides of a county line. What makes their
   calls reach different PSAPs?

   <details class="deeper"><summary>Answer</summary>

   Their locations. A LoST `findService` request with each location and `urn:service:sos` returns a
   different URI (a PSAP or an ESRP serving it), which goes in the INVITE's `Route` header.

   </details>

4. Why does RFC 6881 tell a phone to retry an emergency call without TLS when TLS fails, when
   everywhere else a failed handshake should stop the call?

   <details class="deeper"><summary>Answer</summary>

   Because reaching the PSAP matters more than protecting the signaling: ED-58/SP-31 says the call
   MUST be retried without TLS. An unencrypted emergency call is better than none.

   </details>

5. A softphone on a campus can be placed by the Wi-Fi access point it uses. Under 47 CFR 9.16, may
   the PBX send only the address the user typed in last month?

   <details class="deeper"><summary>Answer</summary>

   No. For an on-premises non-fixed device, automated dispatchable location is required when it is
   technically feasible (§9.16(b)(3)(ii)). A user-updated location is the fallback when it isn't.

   </details>

## Where you'll see this

- `voip-reading-pbx-trunks-and-numbering`: the outline of emergency calling next to dial plans, trunks
  and `P-Asserted-Identity`.
- `voip-voice-vlan`: LLDP-MED, one of the protocols a wired phone can learn its location from.
- `voip-dial-plans-e164`: a dial plan that matches what people dial; an emergency dial string is one
  more pattern, and the one that must never need a prefix.
- `voip-reading-sip-security`: TLS and `Identity` headers, which RFC 6881 uses to protect location
  and the callback identity.

## Reference

- [RFC 6443](https://www.rfc-editor.org/rfc/rfc6443.html): Framework for Emergency Calling Using Internet Multimedia, B. Rosen, H. Schulzrinne, J. Polk and A. Newton, December 2011 (§1 why Internet calling needs a new architecture, legacy number-routed networks and gateways; PSAP §2; the call steps, LoST and the ESRP §3; location sources §6.2)
- [RFC 6881 (BCP 181)](https://www.rfc-editor.org/rfc/rfc6881.html): Best Current Practice for Communications Services in Support of Emergency Calling (ED-3, SP-2, ED-4/SP-3, ED-7/SP-6 §5; ED-21 §6; ED-33/SP-15, ED-47/SP-24 §6.7, §6.12; ED-55, SP-25 §8; ED-56 to ED-58, ED-62, SP-33 §8, §9; callbacks §10; ED-64 §11; ED-66, ED-68 §13; ED-72 §14)
- [RFC 5031](https://www.rfc-editor.org/rfc/rfc5031.html): A Uniform Resource Name (URN) for Emergency and Other Well-Known Services (`urn:service:sos` and its sub-services, §4.2)
- [RFC 6442](https://www.rfc-editor.org/rfc/rfc6442.html): Location Conveyance for the Session Initiation Protocol (`Geolocation`, `Geolocation-Routing`, 424; by value and by reference §3; example §5.1)
- [RFC 2392](https://www.rfc-editor.org/rfc/rfc2392.html): Content-ID and Message-ID Uniform Resource Locators (the `cid:` URL that points at a body part)
- [RFC 4119](https://www.rfc-editor.org/rfc/rfc4119.html): A Presence-based GEOPRIV Location Object Format (PIDF-LO; `geopriv`, `location-info`, `usage-rules` §2.2)
- [RFC 5139](https://www.rfc-editor.org/rfc/rfc5139.html): Revised Civic Location Format for PIDF-LO (civic address elements)
- [RFC 5222](https://www.rfc-editor.org/rfc/rfc5222.html): LoST: A Location-to-Service Translation Protocol (`findService`, `<uri>` §5.8, `<serviceNumber>` §5.7)
- [RFC 5985](https://www.rfc-editor.org/rfc/rfc5985.html): HTTP-Enabled Location Delivery (HELD) (§3, §4)
- [47 CFR 9.3](https://www.law.cornell.edu/cfr/text/47/9.3): definitions (ALI, ANI, dispatchable location, MLTS, MLTS notification, on-premises, PSAP, Registered Location, Wireline E911 Network, alternative location information)
- [47 CFR 9.11](https://www.law.cornell.edu/cfr/text/47/9.11): E911 for interconnected VoIP ((b)(2) routing and ALI, (b)(4) fixed and non-fixed location)
- [47 CFR 9.16](https://www.law.cornell.edu/cfr/text/47/9.16): MLTS 911 requirements ((b)(1) direct dialing, (b)(2) notification, (b)(3) dispatchable location and dates)
- [Kari's Law Act of 2017, Pub. L. 115-127](https://www.govinfo.gov/content/pkg/PLAW-115publ127/html/PLAW-115publ127.htm)
- [Consolidated Appropriations Act, 2018, Pub. L. 115-141](https://www.govinfo.gov/content/pkg/PLAW-115publ141/html/PLAW-115publ141.htm): RAY BAUM'S Act of 2018, Sec. 506, accuracy of dispatchable location for 9-1-1 calls
- [Mercer County, Pennsylvania, "911 -- A Different View"](https://www.mercercountypa.gov/DPS/history.htm): the 1967 President's Commission recommendation of a single police number, the October 1967 contact with the FCC chairman, AT&T's 12 January 1968 announcement, and that the AT&T history reviewed does not explain the choice of 911 (Introduction)
- [Congressional Record, Volume 145, Number 78 (27 May 1999)](https://www.govinfo.gov/content/pkg/CREC-1999-05-27/html/CREC-1999-05-27-pt1-PgE1131.htm): Rankin Fite as Speaker of the Alabama House placing the first 9-1-1 call on 16 February 1968 in Haleyville (Introduction)
- [European Commission: 112, the EU's emergency phone number](https://digital-strategy.ec.europa.eu/en/policies/112)
