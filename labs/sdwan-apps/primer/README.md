# Which application is this? How an edge tells flows apart

## Introduction

**The problem.** `wan-sd-wan-by-hand` steered voice by its port: User Datagram Protocol (UDP) port 5004 went into the voice
table, everything else took the default path. That works in a lab where you chose the port. In a real branch,
a video call, a file sync, a software update and a web page can all be encrypted connections to port 443. The
Software-Defined Wide Area Network (SD-WAN) edge still has to put each one on the right path. The
`sdwan-paths` module chose paths for classes; this module is about where the classes come from.

**What classification is.** This lesson is about the step before the path choice: **classification**, deciding which application a flow
belongs to. There are several ways, and they differ in one thing above all: how much of the flow the edge has
to read. The lesson takes them in that order, says what each one gets wrong, and ends with what
classification reads and what it never needs to.

**Where it came from.** The first answer was the port number, and it stopped being enough. By 2012, when
Cisco engineers wrote Request for Comments (RFC) 6759 so that flow records could carry application names,
port matching was known to mislead; the section on ports quotes why. The other methods in this lesson are the
ways an edge can tell applications apart when the port doesn't.

**Where it's used today.** Microsoft's network guidance for Microsoft 365 calls identifying that traffic the
first step in treating it apart from other Internet traffic. It recommends resolving names and leaving for
the Internet locally at each office, and lists moving from a traditional Wide Area Network (WAN) to SD-WAN among its
optimizations ([Microsoft 365 network connectivity principles](https://learn.microsoft.com/en-us/microsoft-365/enterprise/microsoft-365-network-connectivity-principles)).
The reading itself is done by engines such as Suricata, which the labs run, and ntop's nDPI, an open source
deep-packet-inspection library; both come up below.

**Where this lesson fits.** This is the first lesson of `sdwan-apps`, the third module of the SD-WAN and
Secure Access Service Edge (SASE) area, after `sdwan-paths`. `apps-reading-breakout` follows it with where
the classified traffic leaves the branch. The `apps-steer` series then builds the methods one lab at a time,
from `apps-steer-dscp` to `apps-steer-flows`, and `apps-troubleshooting` ends the module.

## Before you start

- `firewall-reading-next-generation`, from the `cyber-firewalls` module: Suricata's application-layer
  detection, the Transport Layer Security (TLS) ClientHello (the first message of a TLS handshake), and JA4, a
  fingerprint of that message. This lesson doesn't teach those again. There, a
  firewall classifies to allow or drop. Here, an edge classifies to choose a path, and a mistake costs quality
  instead of security.
- Policy routing on Linux, from the lab that built an SD-WAN by hand: a rule that sends marked packets to a routing
  table of their own.
- The Domain Name System (DNS): what a resolver does, and what A and AAAA records hold.
- The Transmission Control Protocol (TCP) handshake: the synchronize (SYN) packet, the SYN-ACK and the acknowledgment
  (ACK).

## Six ways to tell, from least read to most

A flow is one conversation: the packets between two addresses and two ports with one protocol, which Linux
connection tracking (conntrack) keeps as one entry. An edge can classify it from:

| Method | What the edge reads | Known from | Example rule |
|---|---|---|---|
| Ports and protocol | the transport header | the first packet | UDP 5004 is voice |
| Differentiated Services Code Point (DSCP) | one field in the Internet Protocol (IP) header | the first packet | marked Expedited Forwarding (EF) is voice |
| Destination address lists | the destination address | the first packet | the provider's published ranges are the video app |
| Addresses learned from Domain Name System (DNS) answers | the answers the branch's resolver gives | the first packet, if the lookup went through the edge | whatever `video.example` resolves to |
| TLS server name, also inside QUIC | the client's first handshake message | the first data packet, after the TCP handshake; QUIC's first packet | Server Name Indication (SNI) `video.example` |
| Flow behavior (the flow's shape) | sizes and timing of many packets | seconds into the flow | small packets every 20 ms look like voice |

```mermaid
flowchart TD
  F["new flow at the edge"] --> M{"trusted DSCP mark?"}
  M -- "yes" --> C["class from the mark"]
  M -- "no" --> A{"destination in an<br/>address list or DNS set?"}
  A -- "yes" --> C2["class from the set"]
  A -- "no" --> T{"TLS or QUIC?<br/>read the server name"}
  T -- "name matches a rule" --> C3["class from the name"]
  T -- "no name, or ECH" --> D["default class"]
  C --> K["store the class on the flow:<br/>connection mark"]
  C2 --> K
  C3 --> K
  D --> K
```

Two names in the table and diagram have sections of their own below. QUIC is an encrypted transport over UDP, and
Encrypted Client Hello (ECH) hides the server name. The table leaves out one method, the signature engine, which reads what the packets carry; it comes just before flow behavior.

The order in the diagram is one sensible choice, not a standard: cheap, early answers first, the name only
when nothing earlier decided. The last box matters most and has its own section below.

The card follows one real connection from the `apps-steer` labs: the laptop `pc1` opening the documents app,
`docs.example` at `192.0.2.26`, whose name the branch's resolver never sees. Watch which method has an answer
at which moment.

```show
title: When each method can decide, in one connection
text: Step through pc1 opening docs.example and see at which moment each method has its answer.
simplifies: "One TCP connection, slowed down to four moments. The DNS lookup and the verdict time are from the apps-steer labs; flow shape has no lab, and its column is the lesson's."
scene:
  type: lanes
  from: "apps-steer-dns-sets and apps-steer-sni, lab runs and trial T6, Dec 24"
  lanes: [{ports: ports}, {dscp: DSCP mark}, {list: address list}, {dns: DNS set}, {sni: TLS name}, {shape: flow shape}]
  slots: [{lookup: DNS lookup}, {syn: first packet}, {hello: ClientHello}, {later: seconds in}]
simulate:
  - caption: "pc1's browser looks docs.example up with its own DNS over HTTPS resolver, so br1's resolver never sees the question. The DNS set learns nothing."
    pins: {now: lookup}
    mark: {dns.lookup: {text: lookup not seen, tone: warn}}
  - caption: "The first packet, a TCP SYN to 192.0.2.26 port 443, carries no DSCP mark. Four methods could decide now, and none can name this app: 443 names nothing, 0 claims nothing, no list or set holds the address."
    pins: {now: syn}
    mark: {ports.syn: {text: "443: any web app", tone: muted}, dscp.syn: {text: "0: no claim", tone: muted}, list.syn: {text: not listed, tone: muted}, dns.syn: {text: not in saas_v4, tone: bad}}
  - caption: "After the TCP handshake, the ClientHello names docs.example. In the apps-steer-sni trial, Suricata's verdict came 6 to 84 ms after the flow's first packet."
    pins: {now: hello}
    mark: {sni.hello: {text: "docs.example, +6 ms", tone: ok}}
  - caption: "A classifier that watches packet sizes and timing would need seconds of traffic, and would say only real-time or bulk, never docs.example."
    pins: {now: later}
    mark: {shape.later: {text: "a guess, no name", tone: info}}
  - caption: "In the end only the TLS name identified this app, and only after its first packets had already left on the default path. That is why apps-steer-sni remembers the server's address in a set, sni_v4, for the next connection."
    pins: {now: null}
    mark: {sni.later: {text: address kept for next, tone: ok}}
```

```quiz
question: "A branch's laptops all ask br1's resolver for names. The video provider publishes only names, no addresses. Which method can put the first packet of a video connection in the right class?"
choices:
  - text: "A set filled from br1's DNS answers"
    correct: true
    why: "The resolver saw the lookup a moment before the connection, so the set already holds the address when the SYN arrives."
  - text: "The TLS server name"
    why: "It names the app exactly, but arrives in the ClientHello, after the TCP handshake: the first packets have already been routed."
  - text: "A static address list"
    why: "There is nothing to put in it: the provider publishes no addresses."
  - text: "The flow's shape"
    why: "Shape needs seconds of traffic, and it gives real-time or bulk, not the app's name."
```

## Ports and protocol

The idea behind a port rule is a registry. The Internet Assigned Numbers Authority (IANA) keeps a list that
pairs well-known port numbers with the services meant to use them, so a router that sees a destination port
can look up what the sender probably meant. The weakness is the word "probably".

RFC 6759, which defines how flow records carry application names, lists why port matching
misleads. Applications
use "port obfuscation", running on a port other than the one IANA assigned, and the registries "do not
accurately reflect how certain ports are 'commonly' used today" (RFC 6759 §1).

A port rule reads the transport header of the first packet and decides at once. It costs nothing and is
perfectly accurate when you control both ends, as with the lab's phones on UDP 5004. Its failure is the one
`firewall-reading-next-generation` describes: most applications now use TCP or UDP port 443, so "443" names
nothing. Ports remain useful for what isn't web traffic: the phones' signaling, a backup tool with its own
port, the routing protocols and probes of the overlay itself, such as the Border Gateway Protocol (BGP).

```show
title: A port names what you chose, and nothing on 443
text: Step through three flows at br1 and a rule that knows one port.
simplifies: "A port rule like wan-sd-wan-by-hand's, with the apps-steer labs' addresses; the two exits are drawn as one node each."
stage:
  nodes:
    ph1: {at: [80, 60], kind: phone, label: ph1 (phone)}
    pc1: {at: [80, 330], kind: host, label: pc1 (laptop)}
    br1: {at: [430, 200], label: br1 (edge)}
    voice: {at: [820, 60], label: voice path}
    dflt: {at: [820, 330], label: default path}
  links:
    - {ph1-br1: phones}
    - {pc1-br1: staff LAN}
    - {br1-voice: voice}
    - {br1-dflt: default}
simulate:
  - caption: "ph1 sends its call's audio to 10.0.0.10, UDP port 5004. The rule 'UDP 5004 is voice' matches on the first packet, and the call takes the voice path."
    ports: {br1:ph1: {text: "5004: voice", tone: ok}}
    send:
      - path: [ph1, br1, voice]
        label: "UDP 5004"
        color: "#2b8a3e"
        pdu: {proto: "IPv4 + UDP", source address: 10.1.1.20, destination port: 5004}
  - caption: "pc1 opens the video app, video.example at 192.0.2.10, over TCP port 443. No rule knows 443, so it takes the default path."
    send:
      - path: [pc1, br1, dflt]
        label: "TCP 443 · video"
        color: "#868e96"
        pdu: {proto: "IPv4 + TCP", destination: "192.0.2.10:443"}
  - caption: "pc1 opens news.example at 192.0.2.53, also TCP port 443. To a port rule the two flows are the same."
    ports: {br1:pc1: {text: "443: which app?", tone: warn}}
    send:
      - path: [pc1, br1, dflt]
        label: "TCP 443 · news"
        color: "#868e96"
        pdu: {proto: "IPv4 + TCP", destination: "192.0.2.53:443"}
  - caption: "In the end the port separated voice because someone chose its port, and could not tell the video app from a news site: both were 443, and both took the default path."
```

```quiz
question: "Which of these flows can a branch edge still classify well by port alone?"
choices:
  - text: "The overlay's own BGP sessions to the hub"
    correct: true
    why: "BGP uses TCP port 179, and the edge knows both ends: a port names it exactly."
  - text: "A video call app that runs over QUIC"
    why: "QUIC runs over UDP 443, the same port as every other HTTP/3 service."
  - text: "A SaaS file sync tool"
    why: "It is HTTPS to port 443, like the browser's traffic; the port doesn't tell them apart."
```

## DSCP: trusting a mark

The DSCP is a six-bit field in the IP header, "used as a codepoint (DSCP) to select the" per-hop behavior a
packet gets (RFC 2474 §3), that is, how each router on the way treats it. Six bits give 64 codepoints
([RFC 2474 §3, §6](https://www.rfc-editor.org/rfc/rfc2474.html#section-3)). `qos-diffserv` set and read it.

RFC 4594, the guideline for Differentiated Services (DiffServ) classes, recommends EF for telephony: its table names
the Telephony class's DSCP as EF, binary 101110, for "IP Telephony bearer".

Why put a mark in the packet at all? The other model has every router on the path keep state for each reservation, and
that state grows with the number of reservations (see the fold below).

DiffServ does the hard work once, at the edge. The architecture "achieves scalability by
implementing complex classification and conditioning functions only at network boundary nodes", and inside the
network packets are treated by the mark they carry, so "per-application flow or per-customer forwarding state
need not be maintained within the core of the network" ([RFC 2475 §1.1](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.1)).
The price is that the core believes the mark. That trade-off is the whole story of this section.

<details class="deeper"><summary>Going deeper: the model before DiffServ, and the DS field's name</summary>

**DiffServ and the model before it.** RFC 2475, published by the Internet Engineering Task Force (IETF) in December
1998, compares DiffServ with Integrated Services and the Resource Reservation Protocol (RSVP), where senders and
receivers signal
along the path and every router keeps state for each reservation. Picture a building where every elevator stops on
every floor and asks each rider where they are going. The RFC
names the cost of that model plainly: without aggregation, "the amount of state on each node scales in
proportion to the number of concurrent reservations, which can be potentially large on high-speed links", and
the model "requires application support for the RSVP signaling protocol"
([RFC 2475 §1.4](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.4)).

**The DS field.** Kathleen Nichols, Steven Blake, Fred
Baker and David L. Black wrote RFC 2474. The new field was meant "to supersede the existing definitions of the IPv4 TOS
octet", the older Type of Service (TOS) byte
([RFC 2474 §3](https://www.rfc-editor.org/rfc/rfc2474.html#section-3)).

</details>

What does EF promise? The aim is that "suitably marked packets usually encounter short or empty queues", and
the only way to get there is for the EF service rate on an interface to exceed the EF arrival rate "over long
and short time intervals" ([RFC 3246 §1](https://www.rfc-editor.org/rfc/rfc3246.html#section-1)). EF works only
while there is less EF traffic than the rate set aside for it.

A mark is cheap to read and decided by whoever sends the packet, which is both its strength and its problem.
An IP phone that marks its voice EF tells the edge exactly what it needs. A laptop can mark its file upload EF
just as easily, and if the edge trusts the mark, the upload rides the voice path and voice's queue: the arrival
rate EF depends on is no longer under anyone's control.

RFC 2474 §7.1 calls this theft of service, and it is
clear about the defense: "DS domain boundary nodes MUST ensure that all traffic entering the domain is marked
with codepoint values appropriate to the traffic and the domain, remarking the traffic with new codepoint
values if necessary." RFC 4594 says the same for user devices: their marking "SHOULD be verified at ingress"
with a multi-field classifier, and their traffic "SHOULD be policed".

<details class="deeper"><summary>Going deeper: why EF was redefined, and the limit on the priority queue</summary>

The first EF definition, RFC 2598 in 1999, said in words that EF should be served at least at a configured
rate. Its replacement, RFC 3246 by Bruce Davie and others in March 2002, explains the two difficulties with
that intuition: "it is difficult to define the appropriate timescale at which to measure" the rate, since short
timescales "may introduce sampling errors" and long ones "may allow excessive jitter"; and from outside
a router it "may be impossible to determine externally" whether EF packets are actually waiting ([RFC 3246 §2.1](https://www.rfc-editor.org/rfc/rfc3246.html#section-2.1)).
So RFC 3246 adds "mathematical formalism", bounding how far each packet's real departure may deviate from an ideal one
(§2.2).

The companion RFC 3247 shows cases where the old wording could not be met
([RFC 3247 Appendix A](https://www.rfc-editor.org/rfc/rfc3247.html#appendix-A)).

The redefinition also protects everyone else. If EF is built on a priority queue that can preempt other
traffic without limit, "the implementation MUST include some means to limit the damage EF traffic could
inflict on other traffic (e.g., a token bucket rate limiter)", and traffic over the limit "MUST be discarded"
([RFC 3246 §2.10](https://www.rfc-editor.org/rfc/rfc3246.html#section-2.10)). Its security section adds that a domain's
edge "SHOULD strictly police all EF marked packets", and use a rate of 0 where no EF rate was agreed (§3). A
false EF mark that the edge lets through is therefore either dropped by that limiter or eats the budget real
calls needed.

</details>

So an edge trusts marks only from devices it knows, such as the phones' own LAN segment or the phones'
addresses, and re-marks the rest, usually to the default (DSCP 0). The rule reads like a firewall rule: on the
user LAN, if the DSCP is EF and the source isn't a phone, set it to 0. `apps-steer-dscp` builds exactly that,
and the card replays its run.

```show
title: A laptop marks itself EF, and the edge stops trusting it
text: Step through apps-steer-dscp's run, the phone and a laptop's sync tool both marking EF.
simplifies: "The rules and marks are apps-steer-dscp's, from its Dec 24 run; the default route's two tunnels are drawn as one path."
stage:
  nodes:
    ph1: {at: [80, 60], kind: phone, label: ph1 (phone)}
    pc1: {at: [80, 330], kind: host, label: pc1 (laptop)}
    br1: {at: [430, 200], label: br1 (edge)}
    wgm: {at: [820, 60], label: "table 100: wgm"}
    dflt: {at: [820, 330], label: default route}
  links:
    - {ph1-br1: eth5}
    - {pc1-br1: eth1}
    - {br1-wgm: voice}
    - {br1-dflt: default}
simulate:
  - caption: "ph1's call arrives on eth5 marked EF. The classify rule, ip dscp ef ct mark set 0x10, writes 0x10 into the flow's conntrack entry, and fwmark 0x10 sends it to table 100: out of wgm, the private line."
    ports: {br1:ph1: {text: "EF · mark 16", tone: ok}}
    send:
      - path: [ph1, br1, wgm]
        label: "voice, EF"
        color: "#2b8a3e"
        pdu: {proto: "IPv4 + UDP", source address: 10.1.1.20, DSCP: "EF (46)", destination port: 5004}
  - caption: "pc1's sync tool marks its own UDP flow to port 6000 EF. The same rule matches, because it trusts both LAN ports: conntrack shows mark=16, and the sync rides the voice path."
    ports: {br1:pc1: {text: "EF · mark 16", tone: bad}}
    send:
      - path: [pc1, br1, wgm]
        label: "sync, EF"
        color: "#c92a2a"
        pdu: {proto: "IPv4 + UDP", source address: 10.1.0.10, DSCP: "EF (46)", destination port: 6000}
  - caption: "A trust chain runs first (priority mangle - 10): iifname eth1 ip dscp ef ip dscp set cs0. The staff LAN's EF becomes 0 before the classifier sees it."
    ports: {br1:pc1: {text: "EF → CS0", tone: warn}}
    send:
      - path: [pc1, br1, dflt]
        label: "sync, CS0"
        color: "#868e96"
        pdu: {proto: "IPv4 + UDP", source address: 10.1.0.10, DSCP: "CS0 (0)", destination port: 6000}
        new: [DSCP]
  - caption: "In the end the phone's call kept mark=16 on wgm, and the laptop's re-created entry shows mark=0 on the default route. A mark is trusted only on the port where the phones are."
    ports: {br1:pc1: {text: "mark 0", tone: ok}}
```

There is a second limit. A mark is set for one network's policy. RFC 2474 notes that "re-marking of DS fields
may be necessary at administrative boundaries", so a mark that leaves the company over the Internet may arrive
changed or be ignored. That is why an SD-WAN edge reads the mark on the LAN side, before the packet enters a
tunnel, and doesn't expect it to mean anything on a broadband provider's network.

```quiz
question: "Why does an SD-WAN edge re-mark DSCP EF from a laptop on the user LAN?"
choices:
  - text: "Anyone can set the mark, and a trusted false mark puts bulk traffic in the voice class and its queue"
    correct: true
    why: "RFC 2474 §7.1 calls it theft of service; boundary nodes must re-mark inappropriate codepoints."
  - text: "Broadband providers drop packets marked EF"
    why: "Providers may re-mark or ignore a mark at their boundary, but that is a separate limit; the edge re-marks for its own classes."
  - text: "EF is reserved for routing protocols"
    why: "RFC 4594 puts network control in CS6; EF is the telephony class."
```

## Destination address lists

If the edge knows which addresses an application's servers use, the first packet's destination names the
application. Large Software as a Service (SaaS) providers publish such lists for exactly this purpose, and
`apps-reading-breakout` looks at two of them: how they are published and how often they change.

Address lists fail in two ways:

- **Addresses are shared.** A content delivery network (CDN) or a cloud provider serves many customers from the
  same addresses. RFC 9849 (Encrypted Client Hello) puts it plainly: "many TLS servers host multiple domains on
  the same IP address." Amazon's documentation of its published ranges warns that some of its services are built
  on its compute service and use that service's address space: a range that carries one service also carries
  others. A list entry may therefore catch other people's applications too.
- **Addresses aren't always published.** Microsoft's connectivity guide for its office suite says "many cloud
  service endpoints are dynamic in nature", and for those "only domain-based endpoint data is published", with
  no address. A name is all you get.

```show
title: One list entry, three connections
text: Step through a list entry for the video app catching what it should, what it shouldn't, and missing a name-only app.
simplifies: "One list entry. The second site on the video app's address is an example of a shared CDN address, not a host of the labs."
stage:
  nodes:
    pc1: {at: [80, 200], kind: host, label: pc1 (laptop)}
    br1: {at: [420, 200], label: br1 (edge)}
    cdn: {at: [820, 60], kind: server, label: "192.0.2.10: CDN"}
    docs: {at: [820, 340], kind: server, label: "docs.example"}
  links:
    - {pc1-br1: LAN}
    - {br1-cdn: SaaS class}
    - {br1-docs: default}
start:
  ports: {br1:pc1: {text: "list: 192.0.2.10", tone: info}}
simulate:
  - caption: "pc1 connects to video.example at 192.0.2.10. The destination is in the list, so the first packet already puts the flow in the SaaS class."
    send:
      - {path: [pc1, br1, cdn], label: "SYN · video.example", color: "#2b8a3e"}
  - caption: "pc1 opens another site that the CDN serves from the same address. The list can't tell the two apart: this site rides the video class too."
    ports: {br1:cdn: {text: same address, tone: warn}}
    send:
      - {path: [pc1, br1, cdn], label: "SYN · another site", color: "#e8590c"}
  - caption: "pc1 opens docs.example, whose provider publishes only names. No list entry exists, so it gets the default class."
    send:
      - {path: [pc1, br1, docs], label: "SYN · docs.example", color: "#868e96"}
  - caption: "In the end the list was exact for one connection, too broad for the second, and silent for the third. Shared addresses and name-only endpoints are why edges learn addresses from DNS instead."
```

```quiz
question: "A list entry for the video app also catches a news site on the same CDN address. What does that cost?"
choices:
  - text: "The news site takes the video class's path, and shares its capacity"
    correct: true
    why: "Classification only chooses a path: the cost of a wrong class is quality, here the video path's bandwidth, not access."
  - text: "The news site is blocked"
    why: "Steering doesn't allow or deny. The firewall's policy does that, separately."
  - text: "The video app's flows go to the news site"
    why: "The destination doesn't change; only the path the edge picks for that destination does."
```

## Addresses learned from DNS

When only names are published, the edge can learn the addresses itself, at the moment a user looks one up.
Before a laptop connects to `video.example`, it asks a resolver for the address. If the branch's resolver runs
on the edge, the edge sees the answer and can remember: "this address, for the next while, is the video app".

`dnsmasq`, "a lightweight DHCP and caching DNS server" in its manual's words, does this with one option. Its
manual describes `--nftset=/<domain>/[4|6]#<family>#<table>#<set>` as placing the resolved addresses of queries
for those domains into the named nftables sets, which "must already exist".

The same domain matching as its
other options applies, so `/video.example/` also catches `eu.video.example`. A prefix `4#` or `6#` adds only A
records (IPv4 addresses) or only AAAA records (IPv6 addresses), because one set holds only one family.

The
`apps-steer` labs write the same kind of line, `nftset=/video.example/payroll.example/4#inet#steer#saas_v4`;
the dnsmasq in their router image is built without the option, so a small helper reads that line and does the
adding (`apps-steer-dns-sets` shows how).

The nftables side is a named set of addresses with the `timeout` flag: each element is removed when its time is
up. The `nft(8)` manual defines `timeout` as the "time an element stays in the set". dnsmasq doesn't tie a set
element's life to the answer's time to live (TTL), the seconds the provider allows anyone to keep the answer:
an element stays for the set's timeout, a number you choose. A rule then marks every new flow whose
destination is in the set.

```show
title: A DNS answer becomes a steering rule
text: Step through how a lookup at the branch puts an address into a set, and how the next connection is classified by it.
simplifies: "One lookup and one connection, with the apps-steer labs' names, set and addresses; the upstream resolver's address is left out."
stage:
  nodes:
    pc1: {at: [100, 220], label: pc1 (laptop), kind: host}
    br1: {at: [420, 220], label: "br1 (dnsmasq)"}
    dns: {at: [420, 60], label: upstream DNS, kind: server}
    video: {at: [850, 120], label: "video.example", kind: server}
    hq: {at: [850, 360], label: head office}
  links:
    - {pc1-br1: LAN}
    - {br1-dns: inet}
    - {br1-video: SaaS class}
    - {br1-hq: default}
simulate:
  - caption: "pc1 asks the branch's resolver, dnsmasq on br1, for video.example. dnsmasq has no cached answer and asks upstream."
    send:
      - {path: [pc1, br1, dns], label: "A? video.example", color: "#1971c2"}
  - caption: "The answer comes back. dnsmasq passes it to pc1 and, because video.example matches the nftset= line, 192.0.2.10 goes into saas_v4 with the set's 10-minute timeout. The lab's log line: nftset add 4 inet steer saas_v4 192.0.2.10 video.example."
    ports: {br1:pc1: {text: "saas_v4 += .10", tone: ok}}
    send:
      - {path: [dns, br1, pc1], label: "192.0.2.10", color: "#1971c2"}
  - caption: "pc1 connects. The first packet's destination is in saas_v4, so the rule sets ct mark 0x20, the SaaS class, and the flow takes the SaaS path."
    send:
      - {path: [pc1, br1, video], label: "SYN to 192.0.2.10", color: "#2b8a3e"}
  - caption: "In the end the set followed the provider's own DNS. A connection to an address nobody looked up through br1 matches no set: it gets the default class and goes to head office."
    send:
      - {path: [pc1, br1, hq], label: "other flow", color: "#868e96"}
```

This is better than a static list, because the provider's own DNS decides the addresses and the set follows.
It misses in four ways, and the next subsections take the less obvious ones in turn:

- **The address is shared.** The set catches every flow to that address, whatever name the user wanted. The
  shared-address problem of static lists comes back.
- **Timing.** The answer outlives the set's element, or the set's element was never added.
- **IPv6.** A set filled with `4#` never holds the address a dual-stack laptop prefers.
- **The lookup didn't go through the edge.** DNS over HTTPS (DoH) carries it past the branch's resolver.

### Two clocks: the answer's TTL and the set's timeout

Why does an answer come with an expiry date at all? The DNS relies on caches, and its design gives the provider the
say over them: "the source of the data should control the tradeoff" between fresh answers and cheap ones
([RFC 1034 §2.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.2)).

The TTL is that control. For a resource record (RR), one entry of an answer, it is "a time limit on how long an RR can be kept in a cache", assigned by the
administrator of the zone the data comes from; a short TTL minimizes caching, and a zero TTL prohibits it
([RFC 1034 §3.6](https://www.rfc-editor.org/rfc/rfc1034.html#section-3.6)). RFC 1035 carries it as a 32-bit field
in every resource record (§3.2.1).

RFC 1034 even describes the provider's move: "if a change can be
anticipated, the TTL can be reduced prior to the change", then raised again afterward. The price of a short TTL
is that every cache, the branch's included, has to ask again more often.

<details class="deeper"><summary>Going deeper: who sets the TTL, in the DNS's own design</summary>

**Who sets the TTL.** When Paul Mockapetris laid out the DNS design goals in
November 1987, he argued that the database's size and rate of change meant it "must be maintained in a
distributed manner, with local caching to improve performance". He then gave the rule that still decides who
sets the clock: "where there [are] tradeoffs between the cost of acquiring data, the speed of updates, and the
accuracy of caches, the source of the data should control the tradeoff"
([RFC 1034 §2.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.2)).

</details>

The TTL belongs to the provider. dnsmasq caches the answer for that long, and its manual has options to bend
both ends: `--max-cache-ttl` sets "a maximum TTL value for entries in the cache", and `--max-ttl` caps the TTL
"handed out to clients", which is how long the laptop itself may keep the answer.

The set's timeout belongs to
you, and nothing links the two. When the element goes while dnsmasq still answers from its cache, the laptop
gets the right address, the set doesn't have it, and no new element comes until the next answer from
upstream. The flow is classified as default, and nothing in the logs says why: you see it only by comparing
the set with the address the laptop used.

```show
title: The cache answers, the set stays empty
text: Step through apps-steer-dns-sets' Part 3 run, read field by field.
simplifies: "Two commands from the lab's run, tabs shown as spaces. Here the element is removed by hand, to see at once what a timeout does later."
scene:
  type: terminal
  host: "root@br1"
  prompt: "#"
  from: "apps-steer-dns-sets Part 3, lab run Dec 24"
simulate:
  - caption: "The element for 192.0.2.10 is gone; only payroll's 192.0.2.18 is left, with its own countdown."
    run:
      cmd: "nft delete element inet steer saas_v4 { 192.0.2.10 }; sleep 12; nft list set inet steer saas_v4"
      out: |
        table inet steer {
            set saas_v4 {
                type ipv4_addr
                timeout 10m
                elements = { 192.0.2.18 expires 9m31s566ms }
            }
        }
      hl: {"192.0.2.18 expires 9m31s566ms": warn}
  - caption: "pc1 asked again. dnsmasq answered from its cache ('cached'), not from upstream, so nothing added the address back."
    run:
      cmd: "grep video.example /var/log/dnsmasq.log | tail -2"
      out: |
        Dec 24 07:12:18 dnsmasq[192]: query[A] video.example from 10.1.0.10
        Dec 24 07:12:18 dnsmasq[192]: cached video.example is 192.0.2.10
      hl: {"cached video.example is 192.0.2.10": bad}
  - caption: "In the end pc1 had the right address and the set didn't, for up to the answer's TTL. The lab's fix keeps the set's timeout longer than dnsmasq may answer from its cache."
    run:
      hl: {"cached": bad}
```

<details class="deeper"><summary>Going deeper: the rule for the two clocks, and the laptop's own cache</summary>

The set learns only when dnsmasq asks upstream; an answer from its cache adds nothing (the `apps-steer-dns-sets`
trial recorded both). So an element must not expire while an answer can still be served from a cache without
going upstream. Two caches matter. dnsmasq's own: cap it with `--max-cache-ttl` and keep the set's timeout
longer than that cap.

The laptop's: it keeps the answer for the TTL it was handed, which `--max-ttl` caps
(dnsmasq keeps the true TTL in its own cache, its manual says). A laptop that keeps an answer longer than the
set keeps the element connects to an address the set has dropped, without asking anyone.

The lab adds one more measured fact: adding an address that is already in the set doesn't restart its timer.
An element expires its timeout after it was first added, however often it is seen in between, which opens a
short gap at every timeout. `apps-steer-dns-sets` shows it and how to close it.

</details>

### IPv6: the answer a v4-only set never holds

Every set in the `apps-steer` labs is `4#`, because the labs' branch has only IPv4. A real branch often has
both. A **dual-stack** laptop has both address families and must choose one for each connection. The method it uses, **Happy
Eyeballs**, tries IPv6 first and falls back to IPv4 quickly, because an IPv6 path that looks fine on
paper can be broken (see the fold below).

A dual-stack laptop asks for both records: Happy Eyeballs version 2 (RFC 8305 §3) has the client send "the
AAAA query made first and immediately followed by the A query". If the A answer comes back first, the client
waits a short Resolution Delay for the AAAA answer, "recommended" at 50 milliseconds, so IPv6 still gets its
chance ([RFC 8305 §3](https://www.rfc-editor.org/rfc/rfc8305.html#section-3)).

RFC 8305 assumes, in its own words, that the host's "preference policy for the host destination address favors IPv6 over IPv4", which RFC 6724's
default policy table does (precedence 40 for `::/0`, 35 for IPv4-mapped addresses).

The laptop tries the IPv6
address first and starts IPv4 only if IPv6 hasn't connected after the Connection Attempt Delay, 250 ms by RFC
8305 §5's recommendation. The RFC gives the idea behind a smarter value: the delay should match the moment the
first attempt "is sending its second TCP SYN" (§5).

<details class="deeper"><summary>Going deeper: why Happy Eyeballs exists</summary>

**Happy Eyeballs.** RFC 6555, by Dan Wing and Andrew Yourtchenko in April 2012, describes what users saw:
when IPv6 connectivity was impaired, browsers and mail clients would "incur many seconds of delay before
falling back to IPv4", and the result was that "IPv6 is frequently disabled in its entirety on the end systems
to improve the user experience" ([RFC 6555 §3.2](https://www.rfc-editor.org/rfc/rfc6555.html#section-3.2)). Happy
Eyeballs keeps IPv6 switched on by making the fallback fast, at a cost the RFC admits: extra connection
attempts, "to the slight detriment of the network, DNS server, and server" (§1.1). RFC 8305, version 2,
replaced it in 2017.

</details>

So with a working IPv6 path, the video app connects over IPv6, to an address the `4#` line threw away. The set
is right and the app still takes the default path. The fix is the same option twice: a second line with `6#`
into a set of type `ipv6_addr`, and a rule that matches `ip6 daddr` against it.

```show
title: A dual-stack laptop, a v4-only set
text: Step through a lookup that returns both families and a set that keeps only one.
simplifies: "The labs have no IPv6: the IPv6 address is from the documentation prefix 2001:db8::/32, and the lookup is shown as one exchange per record type."
stage:
  nodes:
    pc1: {at: [100, 220], label: pc1 (dual-stack), kind: host}
    br1: {at: [420, 220], label: "br1 (dnsmasq)"}
    dns: {at: [420, 60], label: upstream DNS, kind: server}
    video: {at: [850, 120], label: "video.example", kind: server}
    hq: {at: [850, 360], label: head office}
  links:
    - {pc1-br1: LAN}
    - {br1-dns: inet}
    - {br1-video: SaaS class}
    - {br1-hq: default}
simulate:
  - caption: "pc1 asks for the AAAA record first and the A record right after it, as RFC 8305 §3 describes."
    send:
      - {path: [pc1, br1, dns], label: "AAAA? video.example", color: "#1971c2"}
      - {path: [pc1, br1, dns], label: "A? video.example", color: "#1971c2", at: 0.4}
  - caption: "Both answers come back. The nftset line says 4#, so only 192.0.2.10 goes into saas_v4; 2001:db8::10 is passed to pc1 and nowhere else."
    ports: {br1:pc1: {text: "saas_v4 += .10", tone: info}}
    send:
      - {path: [dns, br1, pc1], label: "2001:db8::10, 192.0.2.10", color: "#1971c2"}
  - caption: "pc1 prefers IPv6 and connects to 2001:db8::10. No IPv6 set exists, so the flow gets the default class."
    ports: {br1:pc1: {text: "v6: no set", tone: bad}}
    send:
      - {path: [pc1, br1, hq], label: "SYN to 2001:db8::10", color: "#c92a2a"}
  - caption: "In the end the set was correct and useless for this laptop. A second nftset line with 6#, a set of type ipv6_addr and an ip6 daddr rule put the IPv6 connection in the SaaS class too."
    ports: {br1:pc1: {text: "saas_v6 += ::10", tone: ok}}
    send:
      - {path: [pc1, br1, video], label: "SYN to 2001:db8::10", color: "#2b8a3e"}
```

### DNS over HTTPS: the lookup that goes around the edge

Classic DNS questions and answers cross the network in the clear, so anything on the path can read them, and
an attacker on the path can try to answer first ("spoofed responses that beat the real response back to the
resolver", [RFC 3833 §2.1](https://www.rfc-editor.org/rfc/rfc3833.html#section-2.1)).

DoH (RFC 8484, written by Paul Hoffman and Patrick McManus in October 2018) sends DNS questions inside Hypertext Transfer Protocol Secure (HTTPS) to a resolver the browser chooses.
The RFC names two use cases:
"preventing on-path devices from interfering with DNS operations", and letting web applications reach DNS
through browser interfaces ([RFC 8484 §1](https://www.rfc-editor.org/rfc/rfc8484.html#section-1)).

The choice of
port 443 is deliberate: using "the HTTPS default port 443" and mixing DoH with other HTTPS traffic "can deter
unprivileged on-path devices from interfering with DNS operations and make DNS traffic analysis more
difficult" ([RFC 8484 §8.1](https://www.rfc-editor.org/rfc/rfc8484.html#section-8.1)).

The branch edge is exactly such an on-path device. To it, DoH is one more TLS connection to port 443: no
question, no answer, nothing for the set. The trade-off moves rather than vanishes: RFC 8484 §8.2 discusses
what the DoH server itself can correlate, including HTTP cookies.
`apps-steer-sni` starts from exactly that: the documents app is looked up by the browser's own resolver, and
`saas_v4` never holds its address.

There are three answers, from weakest to strongest:

- **The canary domain.** Mozilla's support page for `use-application-dns.net` invites network administrators
  to change the answer for this name to signal that their network is unsuitable for DoH. Firefox looks it up
  through the system's resolver; an answer other than a success with addresses (NXDOMAIN, "no such domain"; SERVFAIL, a server failure; or a success
  with no A or AAAA record) tells Firefox to stay off DoH. On `br1` that would be one dnsmasq line,
  `address=/use-application-dns.net/`, which its manual says "returns NXDOMAIN" for that name.

  The check
  applies only where DoH is on by default, not where the user chose it.
- **Browser policy, on laptops the company manages.** Microsoft Edge's `DnsOverHttpsMode` policy is `off`,
  `automatic` or `secure`, and `off` "disables DNS-over-HTTPS". Firefox's enterprise `DNSOverHTTPS` policy has
  `Enabled`, and `Locked` "prevents the user from changing DNS over HTTPS preferences".
- **Refusing known DoH servers** at the firewall is the weakest: any HTTPS server can answer DoH, so a list of
  them is never complete.

None of the three reaches a guest's phone or an app with its own resolver built in. For those, the edge is
back to the TLS server name.

```show
title: The canary answers, and a policy decides the rest
text: Step through Firefox checking the canary at br1, then a browser that uses DoH anyway.
simplifies: "br1 doesn't answer the canary in the apps-steer labs; the dnsmasq line is the manual's. One browser of each kind."
stage:
  nodes:
    pc1: {at: [100, 220], label: pc1 (browser), kind: host}
    br1: {at: [430, 220], label: "br1 (dnsmasq)"}
    dns: {at: [430, 50], label: upstream DNS, kind: server}
    doh: {at: [850, 220], label: public DoH resolver, kind: server}
  links:
    - {pc1-br1: LAN}
    - {br1-dns: DNS}
    - {br1-doh: HTTPS}
simulate:
  - caption: "Firefox, with DoH on by default, first asks the system resolver, dnsmasq on br1, for use-application-dns.net."
    send:
      - path: [pc1, br1]
        label: "A? use-application-dns.net"
        color: "#1971c2"
  - caption: "br1 has address=/use-application-dns.net/ and answers NXDOMAIN. For Firefox that means: don't use DoH on this network."
    ports: {br1:pc1: {text: canary · NXDOMAIN, tone: ok}}
    send:
      - path: [br1, pc1]
        label: "NXDOMAIN"
        color: "#1971c2"
        pdu: {proto: DNS response, name: use-application-dns.net, rcode: NXDOMAIN}
  - caption: "So Firefox asks br1 for video.example too, and saas_v4 learns its address as usual."
    send:
      - {path: [pc1, br1, dns], label: "A? video.example", color: "#1971c2"}
  - caption: "A browser whose user turned DoH on ignores the canary. Its lookup is an HTTPS connection to the DoH resolver: br1 forwards TLS to port 443 and sees no DNS question at all."
    ports: {br1:pc1: {text: no lookup seen, tone: warn}}
    send:
      - {path: [pc1, br1, doh], label: "HTTPS: DNS query", color: "#e8590c"}
  - caption: "In the end the canary covered the default case. On managed laptops a locked browser policy covers the rest; a guest's device is covered by neither."
    ports: {pc1:br1: {text: "policy: DoH off", tone: ok}}
```

```quiz
question: "br1 answers NXDOMAIN for use-application-dns.net. Which laptop's lookups still go around br1's resolver?"
choices:
  - text: "A laptop whose user turned on DoH in the browser's settings"
    correct: true
    why: "Mozilla applies the canary only where DoH is on by default; a user's own choice wins. On managed laptops a locked policy closes this."
  - text: "A laptop with Firefox's default settings"
    why: "That is the case the canary is for: Firefox checks it and stays on the system resolver, br1."
  - text: "A laptop with Edge's DnsOverHttpsMode policy set to off"
    why: "The policy disables DoH in that browser, so its lookups go to the system resolver."
```

<details class="deeper"><summary>Going deeper: filtering names at the branch resolver</summary>

The resolver that fills the sets can also refuse names. The same dnsmasq option that answers the canary,
`address=/<domain>/` with no address, returns NXDOMAIN for a domain "and all its subdomains"; with `#` as the
address it returns the null addresses 0.0.0.0 and `::` instead. That is filtering, not classification: the
laptop gets no address, so nothing reaches a path. It works only for lookups that reach the resolver, for the
same DoH reason as the sets. The `sase-sse` module's `sse-pop-protective-dns` lab builds DNS filtering as a
security service, where a provider keeps the list of names.

</details>

## The TLS server name

Start with the problem SNI was built for. A web server that hosts many sites on one address learns which
site you want from the HTTP Host header, but over HTTPS the TLS handshake, and with it the server's choice of
certificate, comes before any HTTP is sent.

The specification of TLS extensions puts it flatly: TLS "does not provide a
mechanism for a client to tell a server the name of the server it is contacting", and a name would help
"servers that host multiple 'virtual' servers at a single underlying network address"
([RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3)). The RFC doesn't spell out the failure, but the gap it names is that
the server learns the name only after the handshake has begun.

Almost every encrypted connection now says, in its first message, which server it wants. RFC 6066 §3 defines
the Server Name Indication: the client may include an extension of type `server_name` in its ClientHello,
holding "the fully qualified DNS hostname of the server, as understood by the client". It exists so one
address can host many sites, each with its own certificate, and it is "RECOMMENDED" whenever a client
found the server by a name.

<details class="deeper"><summary>Going deeper: where the server name extension came from</summary>

**The server name extension.** It first appeared in RFC 3546, "Transport Layer Security (TLS) Extensions", in June 2003, by Simon
Blake-Wilson, Magnus Nystrom, David Hopwood, Jan Mikkelsen and Tim Wright. Its extension format was "based on"
an ietf-tls mailing list posting of August 14, 2000, by J. Mikkelsen, R. Eberhard and J. Kistler, titled
"General ClientHello extension mechanism and virtual hosting"
([RFC 3546 §2](https://www.rfc-editor.org/rfc/rfc3546.html#section-2)). RFC 6066, in January 2011, is the current
text.

</details>

TLS 1.3 encrypts every handshake message after the ServerHello (RFC 8446 §1.2), so
the ClientHello, with its name, is what an edge can read without decrypting anything.

The name is more precise than an address: `video.example` and `files.example` on the same CDN address are
different names. Two limits remain, and `firewall-reading-next-generation` covers both: the client writes the
ClientHello, so the name is whatever the client says, and a connection to a bare address carries no name at all
("literal IPv4 and IPv6 addresses are not permitted" in it).

For steering, a third limit matters most: **the name comes late**. Over TCP, the ClientHello comes only after
the three-packet handshake: it is the client's third packet at the earliest, unless TCP Fast Open (RFC 7413)
carries data in the SYN.

By the time the edge reads
`docs.example`, the connection's first packets have already left on some path. The edge must either let the
flow start on a default path and move it, or hold to one decision for the flow's life.

Suricata can name the
server as the flow passes (its `tls.sni` keyword, and the `sni` field of its JSON event log with extended
logging on), but turning that verdict into a path is a separate step, which the `apps-steer-sni` lab builds.

```show
title: The name arrives after the handshake
text: Step through apps-steer-sni's run, from pc1's SYN to the address in sni_v4.
simplifies: "The verdict and set lines are from apps-steer-sni's Dec 24 run; br1's copy of each packet to ids is drawn as one message."
scene:
  type: ladder
  from: "apps-steer-sni Parts 1 and 2, lab run Dec 24"
  parties: [{pc1: pc1 (laptop)}, {br1: br1 (edge)}, {ids: ids (Suricata)}, {docs: docs.example}]
simulate:
  - caption: "pc1 opens a TCP connection to 192.0.2.26 port 443. The SYN carries no name, so br1 sends it the default way."
    send:
      - {from: pc1, to: docs, label: "SYN to 192.0.2.26:443"}
  - caption: "The handshake completes. Only now does pc1 send its ClientHello, with server_name docs.example in the clear."
    send:
      - {from: docs, to: pc1, label: "SYN-ACK"}
      - {from: pc1, to: docs, label: "ACK"}
      - {from: pc1, to: docs, label: "ClientHello", pdu: {proto: TLS ClientHello, server_name: docs.example, version: TLS 1.3}, new: [server_name]}
  - caption: "br1 copies the LAN's packets to ids. Suricata's rule tls.sni; content:docs.example matches, and its alert names the set: metadata steer sni_v4."
    send:
      - {from: br1, to: ids, label: "copy of the flow"}
    mark: {ids: {text: sid 1000101 matched, tone: ok}}
  - caption: "ids's helper sni-learn logged: docs.example 192.0.2.26 -> sni_v4, verdict 6 ms after the flow's first packet. It tells br1's sni-sets to add the address."
    send:
      - {from: ids, to: br1, label: "add sni_v4 192.0.2.26"}
    mark: {br1: {text: "sni_v4 += 192.0.2.26", tone: ok}}
  - caption: "In the end this connection stayed on the default path it started on; the next connection to 192.0.2.26 is in the SaaS class from its first packet."
    mark: {pc1: {text: "next flow: SaaS class", tone: ok}}
```

### QUIC

QUIC is the encrypted transport under version 3 of the Hypertext Transfer Protocol (HTTP/3), carried over UDP. RFC 9000
says "QUIC is a name, not an acronym." QUIC's name began as Quick UDP Internet Connections.

Unlike TCP, QUIC encrypts most of its transport signaling. RFC 9312, the guide of the Internet Engineering Task Force (IETF) to managing QUIC networks, states the design intent:
"no information in the protocol header is intended to be mutable by the network", a property "enforced
through integrity protection of the wire image", and the encryption of most control signaling means "less
information is visible to the network in comparison to TCP"
([RFC 9312 §1](https://www.rfc-editor.org/rfc/rfc9312.html#section-1)). The cost falls on boxes like the branch
edge: less is visible than in a TCP header.

It still starts with a TLS ClientHello, sent in Initial packets. Those are encrypted, but with keys "derived
from the Destination Connection ID field from the client's first Initial packet" (RFC 9001 §5.2): anyone who
sees the packet can compute them. RFC 9001 §7 says it outright: "Initial packets are not protected with a
secret key."

So why encrypt them at all? RFC 9000 gives the reason: Initial keys exist "to prevent tampering by
version-unaware middleboxes", and the protection "does not provide confidentiality or integrity against
attackers that can observe packets" ([RFC 9000 §17.2.2](https://www.rfc-editor.org/rfc/rfc9000.html#section-17.2.2)).

Each QUIC version is meant to bring a new salt (a fixed value mixed into the key derivation), so that "a middlebox that recognizes only one version of QUIC"
can neither see nor modify packets of the next one (RFC 9001 §5.2). RFC 9312 describes how an on-path observer
derives the SNI by computing the Initial secret and parsing the ClientHello (§3.4.1).

So the name is readable in QUIC too, from the first packet, but only by a classifier that does that
derivation and parses the result. What a given classifier does with QUIC is a fact to look up for its version,
or to measure.

Suricata 8.0.8, the labs' version, parses QUIC: its rule documentation lists three QUIC keywords
(`quic.version`, and `quic.cyu.hash` and `quic.cyu.string` for a fingerprint of Google's older QUIC
versions), none of them for a server name. The QUIC fields its event-log documentation lists are the version,
that fingerprint, and JA3 and JA4 fingerprints of the handshake; its output reference for the `quic` event also
has an `sni` field, the Server Name Indication.

Measured in a run on Dec 25, on the labs' earlier Suricata 7.0.7, whose event-log documentation listed no
such field: fed the sample client Initial of RFC 9001 Appendix A.2, its `quic` event did carry
the name (`"sni":"example.com"`), so that version did decrypt the Initial.

A rule couldn't steer on it the TLS way, though: in the same run,
a `tls.sni` rule on QUIC traffic was refused ("can't set rule app proto to tls: already set to quic"), while an
`alert quic` rule fired. `apps-steer-sni`'s rule uses `tls.sni`, so that lab steers by name for TLS over TCP;
its Further consideration shows the QUIC run.

```show
title: A QUIC Initial, readable to those who compute its keys
text: Step through pc1's first QUIC packet and two classifiers reading it.
simplifies: "One Initial packet; the key derivation of RFC 9001 §5.2 is one step here. docs.example over QUIC is an example: the labs' servers don't run HTTP/3."
stage:
  nodes:
    pc1: {at: [100, 200], label: pc1 (laptop), kind: host}
    br1: {at: [450, 200], label: br1 (classifier)}
    docs: {at: [850, 200], label: "docs.example", kind: server}
  links:
    - {pc1-br1: LAN}
    - {br1-docs: inet}
simulate:
  - caption: "pc1 sends a QUIC Initial to UDP port 443. Inside is a ClientHello, protected with keys derived from the Destination Connection ID that the same packet carries in its header."
    send:
      - path: [pc1, br1]
        label: "QUIC Initial"
        color: "#1971c2"
        pdu: {proto: QUIC Initial, destination port: 443, Dest. Conn. ID: in the header, ClientHello: protected}
  - caption: "A classifier that implements RFC 9001's derivation, as RFC 9312 §3.4.1 describes, computes the Initial keys, removes the protection and reads server_name: docs.example, from the first packet."
    ports: {br1:pc1: {text: SNI docs.example, tone: ok}}
  - caption: "A classifier without it sees UDP to port 443 and a QUIC version. In a Dec 25 run, the labs' earlier Suricata 7.0.7 derived the keys and logged the name, but refused a name rule written for TLS (tls.sni) on QUIC."
    ports: {br1:pc1: {text: "QUIC, no name", tone: warn}}
  - caption: "In the end the name was there for anyone to read; whether the edge reads it depends on its classifier. The other answer is to make the browser use TCP."
    send:
      - {path: [pc1, br1, docs], label: "QUIC flow", color: "#868e96"}
```

### Refusing QUIC, so the browser uses TCP

One answer is to refuse QUIC at the edge, so that the browser opens TCP instead, where the name is easy to read.
RFC 9312 §4.6 says that "when the handshake is blocked, QUIC-capable applications may fall back to TCP". On
`br1` that is one nftables rule on the staff LAN port, `iifname "eth1" udp dport 443 drop`, placed before any
rule that accepts the traffic.

RFC 9312 also warns against two half-way versions. Dropping a random share of QUIC packets "will allow many
QUIC handshakes to complete, preventing TCP fallback", and those connections suffer heavy loss: block whole
QUIC flows, or none (§4.6).

And a filter that "admits a handful of UDP packets" before deciding causes "slow and
costly timeouts" in the connections it then cuts (§4.5): refuse from the first packet. On managed laptops the
browser can be told not to try: Microsoft Edge's `QuicAllowed` policy, disabled, means "the QUIC protocol is
blocked".

```show
title: QUIC refused, TCP readable
text: Step through br1 dropping pc1's QUIC Initial and the browser falling back to TCP.
simplifies: "One browser that falls back, as RFC 9312 §4.6 says it may; how long it waits before TCP depends on the browser and is not shown."
stage:
  nodes:
    pc1: {at: [100, 200], label: pc1 (browser), kind: host}
    br1: {at: [450, 200], label: br1 (edge)}
    docs: {at: [850, 200], label: "docs.example", kind: server}
  links:
    - {pc1-br1: eth1}
    - {br1-docs: inet}
simulate:
  - caption: "br1 has iifname eth1 udp dport 443 drop. pc1's QUIC Initial is dropped at the first packet, so no QUIC handshake completes."
    ports: {br1:pc1: {text: udp 443 drop, tone: warn}}
    send:
      - {path: [pc1, br1, docs], label: "QUIC Initial", color: "#c92a2a", drop: "udp 443 refused"}
  - caption: "The browser opens TCP to port 443 instead. The handshake completes as usual."
    send:
      - {path: [pc1, br1, docs], label: "SYN", color: "#868e96"}
      - {path: [docs, br1, pc1], label: "SYN-ACK", color: "#868e96", at: 0.8}
  - caption: "The ClientHello now goes over TCP, and a tls.sni rule reads docs.example."
    ports: {br1:pc1: {text: SNI docs.example, tone: ok}}
    send:
      - {path: [pc1, br1, docs], label: "ClientHello", color: "#1971c2", pdu: {proto: TLS ClientHello, server_name: docs.example}}
  - caption: "In the end refusing whole QUIC flows bought a readable name at the cost of QUIC's features. Dropping only some QUIC packets would have bought neither: handshakes complete, no fallback, heavy loss."
```

```quiz
question: "To make name rules work, an admin drops 30% of the branch's UDP 443 packets instead of all of them. What happens to browsers?"
choices:
  - text: "Many QUIC handshakes still complete, the browsers stay on QUIC, and those connections suffer heavy loss"
    correct: true
    why: "RFC 9312 §4.6: a random share of drops lets handshakes through and so prevents the TCP fallback; block whole flows or none."
  - text: "The browsers fall back to TCP, a little more slowly"
    why: "Fallback needs the handshake to fail. With 70% of packets passing, many handshakes succeed."
  - text: "Nothing changes: QUIC resends what was lost"
    why: "QUIC does retransmit, but losing nearly a third of the packets of every connection is severe loss, not something it hides."
```

### Encrypted Client Hello

Why would anyone hide the one name the edge relies on? The specification of Encrypted Client Hello starts from the privacy problem: TLS 1.3 encrypts most of the handshake, yet
the plaintext SNI, which "leaks the target domain for a given connection, is perhaps the most sensitive
information left unencrypted in TLS 1.3". The design hides the server inside an "anonymity set": the
connection still reveals the service provider, "but does not reveal which server from the anonymity set
terminates the connection" ([RFC 9849 §1](https://www.rfc-editor.org/rfc/rfc9849.html#section-1)). What protects a
user on a café network is exactly what blinds a branch classifier.

ECH (RFC 9849, by Eric Rescorla, Kazuho Oku, Nick Sullivan and Christopher A. Wood, Standards Track, March 2026) encrypts the real ClientHello inside an
outer one. The outer ClientHello names the `public_name` of the "client-facing server", which is usually a
provider's shared front name. A classifier reading the name sees the provider, not the site, and RFC 9312
already noted that this "would make SNI-based application identification impossible by on-path observation".

RFC 9849 is frank about who loses: "use cases which depend on plaintext TLS information may require
fundamentally different approaches" (§8.2). For managed enterprise networks it names one: "disable ECH
entirely via group policy". A company can do that on laptops it manages; it can't on guests' phones. For
those, the edge is back to addresses and DNS sets.

The client learns the ECH configuration from DNS: HTTPS
records are defined in RFC 9460, and RFC 9848 says how ECH configurations are carried in them (its `ech`
parameter). RFC 9849 notes that SNI encryption "is less useful without encryption of DNS queries in transit".
Where a client encrypts both, the DNS set learns nothing either, and only the address is left.

```show
title: The outer name is the provider's
text: Step through a browser using ECH to docs.example behind a shared front.
simplifies: "cdn.example is an example public_name; the labs' servers don't offer ECH. The DNS lookup is one exchange."
stage:
  nodes:
    pc1: {at: [100, 220], label: pc1 (browser), kind: host}
    br1: {at: [450, 220], label: br1 (classifier)}
    dns: {at: [450, 50], label: resolver, kind: server}
    front: {at: [850, 220], label: "front: cdn.example", kind: server}
  links:
    - {pc1-br1: LAN}
    - {br1-dns: DNS}
    - {br1-front: inet}
simulate:
  - caption: "pc1 asks for docs.example's HTTPS record (RFC 9460). The answer carries an ech parameter (RFC 9848): the front's public key and its public_name, cdn.example."
    send:
      - {path: [pc1, br1, dns], label: "HTTPS? docs.example", color: "#1971c2"}
      - {path: [dns, br1, pc1], label: "ech=… cdn.example", color: "#1971c2", at: 0.9}
  - caption: "pc1 sends an outer ClientHello naming cdn.example; the inner one, naming docs.example, is encrypted with the front's key."
    send:
      - path: [pc1, br1, front]
        label: "ClientHello (ECH)"
        color: "#1971c2"
        pdu: {proto: TLS ClientHello, outer SNI: cdn.example, inner hello: encrypted}
  - caption: "A name rule at br1 sees cdn.example, the provider, and can't tell docs.example from any other site behind the same front."
    ports: {br1:pc1: {text: "SNI: cdn.example", tone: warn}}
  - caption: "In the end the name rule learned only the provider. On managed laptops ECH can be turned off by policy; for other devices the edge is back to addresses, and to DNS sets if the lookup reached br1."
```

## Reading many packets: signature engines and flow shape

The methods so far read one field or one message. Two more read a whole stretch of the flow: a signature
engine matches what the packets carry, and a behavior classifier matches how they come.

### Signature engines

Deep packet inspection (DPI) is the general name for reading past the headers into what the packets carry,
and matching it against what known applications send. Suricata's application-layer detection, from
`firewall-reading-next-generation`, is one such engine. nDPI is another, built for classifying: "an open
source library for deep-packet inspection", its README says, from ntop, with its core under the GNU Lesser
General Public License version 3 (LGPLv3). Its documentation's configuration table shows the limits every
such engine has, as settings:

- **It needs packets, and it stops.** `packets_limit_per_flow` is "the upper limit on the number of packets per
  flow that will be subject to DPI, after which classification will be considered complete", 32 by default in
  nDPI 6.0.
- **When it fails, it guesses.** `dpi.guess_on_giveup` makes it "guess flow classification if DPI fails", by
  port and by IP address by default: the two methods this lesson started with.
- **Encryption leaves it the handshake.** On a TLS or QUIC flow, what an engine can read is the ClientHello and
  the packets' shape; nDPI's sub-classification of TLS and QUIC flows works from that.

A verdict "guessed" from a port is the port rule again, with a confident name on it. nDPI's own README says
the authors "cannot guarantee" that it is "100% accurate in protocol detection". Signatures also age: an
application that changes its protocol stops matching until the engine is updated.

```show
title: An engine reads, names, or gives up and guesses
text: Step through two flows through an edge with a DPI engine, using nDPI 6.0's default limits.
simplifies: "Two flows, a few packets each drawn as one; the 32-packet limit and the guess by port and address are nDPI 6.0's defaults from its configuration table."
stage:
  nodes:
    pc1: {at: [100, 200], label: pc1 (laptop), kind: host}
    br1: {at: [450, 200], label: br1 (DPI engine)}
    srv: {at: [850, 200], label: servers, kind: server}
  links:
    - {pc1-br1: LAN}
    - {br1-srv: inet}
tables:
  "br1: what the engine says":
    columns: [flow, packets read, verdict]
    rows: []
simulate:
  - caption: "A TLS flow to docs.example: the TCP handshake carries nothing to match, so the engine has no verdict yet."
    send:
      - {path: [pc1, br1, srv], label: "SYN · ACK", color: "#868e96"}
    tables: {"br1: what the engine says": {set: [[docs.example, "2", unknown so far]]}}
  - caption: "The ClientHello arrives. The engine recognizes TLS and, from the server name, the application."
    send:
      - {path: [pc1, br1, srv], label: "ClientHello", color: "#1971c2"}
    tables: {"br1: what the engine says": {set: [[docs.example, "3", "TLS, docs.example"]]}}
  - caption: "A second flow to UDP port 443 carries packets that match no signature. After 32 packets the engine stops reading: classification is considered complete."
    send:
      - {path: [pc1, br1, srv], label: "32 packets", color: "#868e96"}
    tables: {"br1: what the engine says": {set: [[UDP 443 flow, "32", no match]]}}
  - caption: "In the end the engine named the first flow from its handshake and guessed the second from its port and address, which is what a port rule would have said."
    ports: {br1:pc1: {text: guessed, tone: warn}}
    tables: {"br1: what the engine says": {set: [[UDP 443 flow, "32", guessed by port]]}}
```

### Flow behavior

The last method reads no names at all, only the shape of the traffic. A voice call sends small packets at a
steady rate: RFC 3551 §4.2 sets the default packetization interval for audio at 20 ms, so a call sends about
50 packets a second each way, all much the same size. A backup sends large packets as fast as the path allows.
A classifier that watches sizes and timing can guess "real-time" or "bulk" without knowing the application.

The steady rhythm of a call is itself a design trade-off, which is why it is such a reliable tell. The audio
and video profile for the Real-time Transport Protocol (RTP), RFC 3551, written by Henning Schulzrinne and Stephen L. Casner in July 2003, explains the 20 ms default: "the packetization interval determines the minimum end-to-end delay; longer
packets introduce less header overhead but higher delay and make packet loss more noticeable"
([RFC 3551 §4.2](https://www.rfc-editor.org/rfc/rfc3551.html#section-4.2)).

Interactive speech can't wait, so it
pays the header overhead of many small packets, and that pattern is what a shape classifier learns to spot.

It is a guess, and it needs seconds of traffic before it can say anything. The labs don't build it, and this
course doesn't describe how any product's version decides; it is enough to know that "recognized as real-time"
can come from shape alone, with no name behind it.

```show
title: Same port, two shapes
text: Step through what a behavior classifier sees in one second of a call and a backup.
simplifies: "The call is G.711 audio in 20 ms packets: 160 bytes of audio plus 40 bytes of RTP, UDP and IPv4 headers. The backup's rate depends on the path, so it has none here."
stage:
  nodes:
    ph1: {at: [100, 60], label: ph1 (phone), kind: phone}
    nas: {at: [100, 340], label: backup client, kind: server}
    br1: {at: [450, 200], label: br1 (classifier)}
    out: {at: [850, 200], label: the WAN}
  links:
    - {ph1-br1: phones}
    - {nas-br1: LAN}
    - {br1-out: WAN}
tables:
  "br1: one second of each flow":
    columns: [flow, packets, size, spacing]
    rows: []
simulate:
  - caption: "The call sends one packet every 20 ms: 50 a second, each 200 bytes."
    send:
      - {path: [ph1, br1, out], label: "200 B", color: "#2b8a3e"}
      - {path: [ph1, br1, out], label: "200 B", color: "#2b8a3e", at: 0.4}
      - {path: [ph1, br1, out], label: "200 B", color: "#2b8a3e", at: 0.8}
    tables: {"br1: one second of each flow": {set: [[call, "50", "200 B", every 20 ms]]}}
  - caption: "The backup sends full-size packets back to back, as many as the path takes."
    send:
      - {path: [nas, br1, out], label: "1500 B", color: "#e8590c"}
      - {path: [nas, br1, out], label: "1500 B", color: "#e8590c", at: 0.15}
      - {path: [nas, br1, out], label: "1500 B", color: "#e8590c", at: 0.3}
    tables: {"br1: one second of each flow": {set: [[backup, as many as fit, up to 1500 B, back to back]]}}
  - caption: "In the end the classifier calls the first real-time and the second bulk, after watching both for a while, and still doesn't know which applications they are."
    ports: {br1:ph1: {text: "real-time?", tone: info}, br1:nas: {text: "bulk?", tone: info}}
```

```quiz
question: "An edge's DPI engine reports a flow as 'guessed by port: TLS'. How much should steering trust that?"
choices:
  - text: "As much as a port rule: the engine read the packets, matched nothing, and fell back to the port"
    correct: true
    why: "A guess on giving up is the port method again; on port 443 it says only that the flow is probably TLS, not which application."
  - text: "Fully: the engine inspected the payload"
    why: "It inspected up to its packet limit and found no match. The verdict came from the port, not the payload."
  - text: "Not at all: the flow should be blocked"
    why: "An unknown flow takes the default class. Steering chooses paths; blocking is the firewall's decision."
```

## One decision per flow: the connection mark

Every method above decides about a flow, but a router routes packets. The packets of one flow must all take
the path the decision chose, and a reply must be recognized as part of the same flow. Deciding again on every
packet would not only repeat work; the answer could change halfway through a connection.

A DNS set's element
can time out while a download is still running, and a TLS name is known only from the ClientHello onward, so
per-packet answers would scatter one connection over two exits. This module's reading on local breakout shows
why that breaks the connection once NAT is involved.

Linux keeps the link in conntrack. The nft manual describes two kinds of metadata the rules can read and
write: a meta expression "refers to meta data associated with a packet", and conntrack expressions "refer to
meta data of the connection tracking entry associated with a packet" ([nft(8)](https://www.netfilter.org/projects/nftables/manpage.html),
"Meta expressions" and "Conntrack expressions").

The packet mark is the first kind and lasts for one packet;
the connection mark is the second and lasts as long as the flow's entry. Neither is a header field, so neither
leaves the box.

An nftables rule writes the class into the flow's entry with `ct mark set`, and later packets
copy it back to the packet with `meta mark set ct mark`. Policy routing then reads the packet mark: `ip rule
add fwmark 0x20 table 200` sends every packet with mark 0x20 to the routing table whose default route is the
broadband tunnel. `ip-rule(8)` lists `fwmark` among a rule's selectors.

<details class="deeper"><summary>Going deeper: one rule against a set, and how the kernel stores it</summary>

The classifier rules in the labs match a destination against a named set in one rule, instead of one rule per
address. The nft manual says what the kernel does with a set: users "can specify the properties/features that
the set/map must support", which "allows the kernel to pick an optimal internal representation".

A set's
policy is "performance" by default or "memory" for "a more memory-conserving set implementation", and "it is
not possible for a set to support intervals and insertion from the packet path", so a set that rules add to
as traffic passes holds single addresses, not ranges ([nft(8)](https://www.netfilter.org/projects/nftables/manpage.html),
"Sets"). The manual doesn't name the data structures behind each choice, and this lesson doesn't either.

The timeout flag has a cost the manual spells out too: a timed-out element "stays around until it is removed
by the garbage collector", so a set with a very long garbage-collection interval can refuse new elements even
when all its elements have timed out.

</details>

```show
title: Classify once, then follow the mark
text: Step through one TLS connection from a laptop, classified by its server name and steered by its mark.
simplifies: Mark 0x20 is the SaaS class and table 200 points at broadband, as in the apps-steer labs. One edge, two paths.
stage:
  nodes:
    pc: {at: [100, 220], label: laptop, kind: host}
    br1: {at: [430, 220], label: "br1 (classifier)"}
    inet: {at: [820, 90], label: broadband exit}
    hq: {at: [820, 360], label: head office tunnel}
  links:
    - {pc-br1: LAN}
    - {br1-inet: table 200}
    - {br1-hq: default}
simulate:
  - caption: The TCP handshake starts. No rule has matched yet, so the flow has no mark and its first packets take the default path.
    send:
      - {path: [pc, br1, hq], label: "SYN", color: "#868e96"}
  - caption: The ClientHello names video.example. The classifier's rule matches and writes the class into the flow's conntrack entry with ct mark set 0x20.
    ports: {br1:pc: {text: "ct mark 0x20", tone: ok}}
    send:
      - {from: pc, to: br1, label: "ClientHello SNI video.example", color: "#1971c2"}
  - caption: From now on every packet of the flow gets meta mark 0x20 from the entry, the ip rule sends mark 0x20 to table 200, and the flow leaves on broadband.
    send:
      - {path: [pc, br1, inet], label: "data, mark 0x20", color: "#2b8a3e"}
  - caption: "In the end the connection was split: its handshake left through head office and its data through broadband, two exits with two different public source addresses. The server never saw a handshake from the second one, so the data is refused. Name-based steering has to decide before the handshake, or leave started flows where they are."
    send:
      - {path: [pc, br1, inet], label: "data, new source", color: "#c92a2a", drop: "no such connection"}
```

The last step is the real design problem of late classification. There are two ways out:

- **Remember the server.** Classify by
  name on the first connection to a server and remember the server's address for the next ones, so later flows
  are known from their first packet. That is a set like the DNS set, filled from SNI instead of from DNS.
- **Leave started flows alone.** Start every unknown flow on a path that works for everything, and apply a changed
  decision only to new flows.

`paths-reading-policy` in the `sdwan-paths` module covers the second as flow stickiness: once a flow has a
path, it keeps it. The `apps-steer` labs' set rules match `ct state new`, so a flow is judged once, when it
starts.

```quiz
question: "An SNI rule matches the client's third packet of a TCP flow, the ClientHello. The rule sets the mark on every packet it matches, with no ct mark and no ct state new. What happens to the connection?"
choices:
  - text: "Its later packets leave by another exit, from another source address, and the server refuses them"
    correct: true
    why: "The handshake went out the default way; moving the rest of the flow mid-connection changes its public source address, so the server sees packets of a connection it never opened."
  - text: "Nothing: the server follows the flow to the new path"
    why: "TCP identifies a connection by its addresses and ports; after the exit's address translation changes, it is a different, unknown connection."
  - text: "Only the reply packets are affected"
    why: "The problem starts with the laptop's own packets: they leave by a different exit than the handshake did."
```

## What classification reads, and what it never needs

Each method reads something about the people behind the traffic, so it is worth being exact.

| Classification reads | It never needs |
|---|---|
| addresses and ports of each flow | the content of any packet after the handshake |
| the DSCP mark | Uniform Resource Locator (URL) paths, queries, cookies, form data |
| the names users look up, if the resolver is on the edge | passwords, tokens or any credential |
| the server name in a ClientHello | the server's certificate chain or the user's identity |
| packet sizes and timing | decryption of the conversation |

None of the methods in this lesson decrypts a conversation. The one decryption, of QUIC's first packet, uses keys that anyone who sees the packet can compute. Steering needs to know which class a flow is in; it
doesn't need what the flow says. That is a useful line to hold in a design review, because "we need to see
inside for steering" is never true for these methods. Decryption, where a company decides it wants it, is for
inspection, which is the `sase-sse` module's subject.

The names are the sensitive part. A log of every SNI and DNS name per laptop is a record of what each person
visited. RFC 6973, on privacy in Internet protocols, defines data minimization as "collecting, using,
disclosing, and storing the minimal data necessary to perform a task", and steering's task needs little: count
flows and bytes per class, keep the per-name detail only as long as troubleshooting needs, and tell users what
the edge logs.

When the per-class picture has to leave the edge, flow export carries it: IP Flow Information Export (IPFIX,
RFC 7011) sends records of flows, with their addresses, ports, and packet and byte counts, to a collector. A
record still holds the laptop's and the server's addresses, which point to a person and a site, so the same
rule applies at the collector: report by class, keep raw records briefly. `flow-reading-ipfix` teaches the
records, and `apps-steer-flows` exports them from `br1`.

```show
title: Two logs on the same edge
text: Step through two outputs from the apps-steer labs, and what each one says about people.
simplifies: "Two outputs from Dec 24 runs, trimmed, tabs shown as spaces; the counter is apps-steer-dscp's, the log line apps-steer-dns-sets'."
scene:
  type: terminal
  host: "root@br1"
  prompt: "#"
  from: "apps-steer-dns-sets and apps-steer-dscp, lab runs Dec 24"
simulate:
  - caption: "dnsmasq's query log: one line per lookup, with the name and the laptop's address. This is a record of who visited what."
    run:
      cmd: "grep video.example /var/log/dnsmasq.log | tail -2"
      out: |
        Dec 24 07:12:18 dnsmasq[192]: query[A] video.example from 10.1.0.10
        Dec 24 07:12:18 dnsmasq[192]: cached video.example is 192.0.2.10
      hl: {"video.example from 10.1.0.10": warn}
      from: "apps-steer-dns-sets Part 3, lab run Dec 24"
  - caption: "The classifier's own counter: packets and bytes for the class, with no name and no person in it."
    run:
      cmd: "nft list chain inet steer classify"
      out: |
        table inet steer {
            chain classify {
                type filter hook prerouting priority mangle; policy accept;
                iifname { "eth1", "eth5" } ip dscp ef ct mark set 0x00000010 counter packets 122 bytes 41416
            }
        }
      hl: {"counter packets 122 bytes 41416": ok}
      from: "apps-steer-dscp Part 1, lab run Dec 24"
  - caption: "In the end steering needs the second kind. The first is needed only while you troubleshoot, and is the one to keep short and restricted."
    run:
      hl: {"packets 122 bytes 41416": ok}
```

```quiz
question: "A manager asks for a weekly report showing that the voice class gets its share of the WAN. What should the edge keep for it?"
choices:
  - text: "Packet and byte counts per class, from the classifier's counters or flow records summed by class"
    correct: true
    why: "That answers the question with the minimal data necessary (RFC 6973): no names, no per-person record."
  - text: "Every DNS query and server name, per laptop, for the week"
    why: "That is a record of what each person visited; the report needs none of it."
  - text: "Decrypted copies of the voice traffic"
    why: "Steering and its reports never need content: the class and the counts are enough."
```

## What goes wrong and how you'd see it

| Symptom | Likely cause | Where it shows |
|---|---|---|
| Voice quality drops when someone starts a large upload | a device marks its traffic EF and the edge trusts it | per-class counters at the edge rise in the voice class; the source isn't a phone |
| The video app takes the slow path for some users only | their laptops use their own DoH resolver, so the DNS set never learns the address | the set has no entry for the address the laptop connected to; the resolver's log has no query from that laptop |
| The video app is slow on dual-stack laptops only | they connect over IPv6, and the set was filled with `4#` | the flow's destination is an IPv6 address; no `6#` set exists |
| The video app is fine in the morning and slow later | set entries expire before a cached answer does | the set's element timed out while the flow's address is unchanged; the resolver's log says `cached` |
| An unrelated website rides the video class | it shares a CDN address with the video app | the flow's destination is in the set; its SNI is another name |
| Name rules stopped matching for one browser | the browser uses QUIC or ECH | QUIC flows to UDP 443 where TCP was expected, or a TLS name that is a provider's front name |
| New connections break when the policy changes | the policy moved flows that had already started | conntrack shows established flows with a changed mark |

```show
title: "The video app is slow for pc1: three checks"
text: Step through the checks that tell the DNS-set causes apart, with apps-steer-dns-sets' names.
simplifies: "The set and log values are from apps-steer-dns-sets' Part 3 run; the IPv6 and DoH outcomes are what the same checks would show, not a lab run."
stage:
  nodes:
    pc1: {at: [100, 220], label: pc1 (laptop), kind: host}
    br1: {at: [450, 220], label: br1 (edge)}
    video: {at: [850, 80], label: "video.example", kind: server}
    hq: {at: [850, 360], label: head office}
  links:
    - {pc1-br1: LAN}
    - {br1-video: SaaS class}
    - {br1-hq: default}
simulate:
  - caption: "pc1's video connections take the default path through head office: conntrack shows them with mark=0."
    send:
      - {path: [pc1, br1, hq], label: "video · mark 0", color: "#c92a2a"}
  - caption: "Check 1, the flow's destination. 192.0.2.10 is IPv4; an IPv6 address there would mean a v4-only set (4#)."
    ports: {br1:hq: {text: "dst 192.0.2.10", tone: info}}
  - caption: "Check 2, the set. nft list set inet steer saas_v4 shows only 192.0.2.18: the video app's address isn't there."
    ports: {br1:video: {text: "saas_v4: no .10", tone: warn}}
  - caption: "Check 3, the resolver's log. pc1's query is there, answered 'cached': the element ran out while dnsmasq still answered from its cache. No query at all would have meant DoH."
    ports: {br1:pc1: {text: "log: cached", tone: bad}}
  - caption: "In the end three reads named the cause: a timing gap between the two clocks. The fix is the set's timeout against the cache, not the laptop."
    ports: {br1:pc1: {text: "cause: two clocks", tone: ok}}
```

```quiz
question: "A dual-stack laptop's video flows get mark 0. saas_v4 holds the app's IPv4 address, and dnsmasq's log shows the laptop's lookups answered from upstream. What do you check next?"
choices:
  - text: "The flows' destination: if it is the app's IPv6 address, the 4# set can never match it"
    correct: true
    why: "The laptop asked through br1 and the IPv4 address is in the set, so the lookup and the timing are fine; Happy Eyeballs prefers IPv6, and only a 6# set with an ip6 daddr rule catches that."
  - text: "Whether the laptop uses DNS over HTTPS"
    why: "Its lookups are in br1's log, answered from upstream: they went through br1's resolver."
  - text: "The set's timeout against dnsmasq's cache"
    why: "The address is in the set right now, so it hasn't timed out."
```

## Security lens

- **A mark from a user's device is a request, not a fact.** Re-mark at the LAN edge what doesn't come from a
  known device, as RFC 2474 §7.1 requires of boundary nodes; otherwise anyone can buy themselves the voice path.
- **Classification is not authorization.** A name or address that puts a flow on the fast path proves nothing
  about it: the client wrote the name. Allow or deny on the firewall's policy; steer on the classifier's guess.
- **Keep the names short-lived.** Per-user DNS and SNI logs are personal data. Log per class, keep detail
  briefly, and restrict who can read it.
- **Turning off DoH, ECH or QUIC has a cost.** DoH and ECH keep users' lookups and server names from on-path
  observers; QUIC "can improve performance of web applications", in Microsoft's policy documentation's words.
  Turn one off on managed laptops only where steering or inspection needs it, and say so in the policy users
  can read.

## Summary

- Classification decides which application a flow belongs to. The methods differ mainly in how much of the flow the edge must read, and the ones that read more answer later.
- A port names an application only where you chose the port. Most applications now share port 443.
- A DSCP mark is set by whoever sends the packet, so an edge trusts it only from devices it knows and re-marks the rest.
- An address list, or a set filled from DNS answers, can classify a flow's first packet, but it catches every site on a shared address.
- A DNS-learned set misses when the element expires before a cached answer does, when the laptop connects over IPv6 to an IPv4-only set, and when the lookup goes around the edge.
- The TLS server name is precise and readable without decryption, but it comes after the TCP handshake. QUIC hides it from a classifier that can't derive the packet's keys, and ECH leaves only the provider's front name.
- A signature engine stops reading after a limit and may then guess from the port and address. Flow behavior gives real-time or bulk, never a name.
- The decision is made once and kept in the flow's connection mark, so one connection isn't split over two exits. None of these methods decrypts a conversation.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Classification | Deciding which application, and so which class, a flow belongs to | Which application is this? How an edge tells flows apart |
| Flow | The packets between two addresses and two ports with one protocol | Six ways to tell, from least read to most |
| DSCP | A six-bit mark in the IP header that selects how routers treat the packet | DSCP: trusting a mark |
| DNS-learned set | A set of addresses filled from the answers the edge's resolver gives | Addresses learned from DNS |
| TTL and set timeout | How long a DNS answer may be kept (the provider's choice), and how long an element stays in the set (yours) | Two clocks: the answer's TTL and the set's timeout |
| Happy Eyeballs | How a dual-stack client tries IPv6 first and falls back to IPv4 quickly | IPv6: the answer a v4-only set never holds |
| DNS over HTTPS (DoH) | DNS questions sent inside HTTPS to a resolver the browser chooses | DNS over HTTPS: the lookup that goes around the edge |
| SNI (Server Name Indication) | The server's name that a client puts in its ClientHello | The TLS server name |
| QUIC | The encrypted transport under HTTP/3, carried over UDP | QUIC |
| ECH (Encrypted Client Hello) | Encryption of the real ClientHello inside an outer one that names only the provider's front | Encrypted Client Hello |
| DPI (deep packet inspection) | Reading past the headers into what the packets carry, and matching it against known applications | Signature engines |
| Connection mark | A number kept in the flow's conntrack entry that holds its class for the flow's life | One decision per flow: the connection mark |

## Check your understanding

1. A branch's laptops connect to a video service whose provider publishes only names, no addresses. Which
   method can classify the first packet of a connection, and what does it depend on?

   <details class="deeper"><summary>Answer</summary>

   A DNS-learned set: the edge's resolver adds the addresses it gives out for the video names to an nftables
   set, and the first packet's destination matches. It depends on the laptop asking the edge's resolver, not a
   DoH resolver of its own; on the set's timeout outlasting the caches that can answer without going
   upstream; and, on a dual-stack laptop, on a `6#` set beside the `4#` one.

   </details>

2. Why can't an edge choose the path of a TCP connection from its SNI before the connection starts?

   <details class="deeper"><summary>Answer</summary>

   The ClientHello that carries the SNI is sent after the TCP handshake, so the first packets have already left
   by the time the name is known. The edge either remembers the server's address from an earlier connection or
   keeps the connection on the path it started on.

   </details>

3. A user's laptop marks its traffic EF. What should the edge do, and what standard says so?

   <details class="deeper"><summary>Answer</summary>

   Re-mark it, usually to the default, unless it comes from a known device such as a phone. RFC 2474 §7.1 says
   boundary nodes must make sure entering traffic carries codepoints appropriate to it, and RFC 4594 says marks
   from user devices should be verified and policed at ingress.

   </details>

4. Which of these does steering by SNI need: the URL path, the server's certificate, the server name, the
   user's password?

   <details class="deeper"><summary>Answer</summary>

   Only the server name, read from the ClientHello. Nothing in the flow is decrypted, and nothing after the
   handshake is read.

   </details>

5. Guests' phones at the branch use ECH and their own encrypted DNS. What can the edge still classify them by?

   <details class="deeper"><summary>Answer</summary>

   Only the destination address (a published list), and the shape of the traffic. The outer ClientHello names
   the provider's front, and no lookup reaches the branch's resolver; a group policy that turns ECH off works
   only on devices the company manages.

   </details>

## Where you'll see this

- `apps-steer-dscp`: steer by the mark the LAN edge sets, and re-mark what a laptop marks itself.
- `apps-steer-dns-sets`: the branch's resolver fills an nftables set for the SaaS names; watch an entry time out.
- `apps-steer-sni`: Suricata reads the server name without decrypting, and the edge steers by it.
- `apps-steer-breakout` and `apps-steer-saas-paths`: the classes this lesson builds, sent out locally.
- `apps-steer-flows`: flow records from `br1`, read by class.
- `apps-troubleshooting`: "the video app goes the slow way", among others.
- `apps-reading-breakout`: where the classified traffic goes once it leaves the branch.
- `sse-pop-protective-dns`: filtering names at the resolver, as a security service.
- `flow-reading-ipfix`: what an IPFIX record carries.
- `qos-diffserv`: setting and reading the DSCP; `firewall-reading-next-generation` and `firewall-inspection-ips`:
  Suricata, SNI and JA4.

## Reference

- [RFC 2474](https://www.rfc-editor.org/rfc/rfc2474.html): the DS field (Nichols, Blake, Baker and Black, December 1998), §3 (six bits as the DSCP, superseding the IPv4 TOS octet), §6 (64 codepoints), §7.1 (theft of service, boundary nodes must re-mark), re-marking at administrative boundaries (§3)
- [RFC 2475](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.1): the DiffServ architecture (December 1998), §1.1 (classification and conditioning only at boundary nodes, no per-flow state in the core), §1.4 (the per-reservation state of Integrated Services/RSVP, application support for RSVP)
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246.html): the EF per-hop behavior (Davie et al., March 2002), §1 (short or empty queues, service rate above arrival rate), §1.1 (replaces RFC 2598, adds mathematical formalism), §2.1 (the timescale and waiting-packet difficulties), §2.2 (the formal definition, deviation from the ideal departure time), §2.10 (limit the damage EF can inflict), §3 (police EF at the domain edge)
- [RFC 3247 Appendix A](https://www.rfc-editor.org/rfc/rfc3247.html#appendix-A): difficulties with the RFC 2598 EF definition
- [RFC 6759 §1](https://www.rfc-editor.org/rfc/rfc6759.html#section-1): Cisco Systems Export of Application Information in IPFIX (Claise, Aitken and Ben-Dvora, November 2012), port obfuscation and inaccurate port registries
- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034.html): Domain Concepts and Facilities (Mockapetris, November 1987), §2.2 (design goals: local caching, the source controls the trade-off), §3.6 (the TTL as a cache time limit set by the zone's administrator, lowering it before a change)
- [RFC 1035 §3.2.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-3.2.1): the TTL as a 32-bit field of a resource record
- [RFC 6555](https://www.rfc-editor.org/rfc/rfc6555.html): Happy Eyeballs (Wing and Yourtchenko, April 2012), §1.1 (the extra traffic it costs), §3.2 (many seconds of delay before IPv4 fallback, IPv6 disabled to compensate); obsoleted by RFC 8305 (Schinazi and Pauly, December 2017), whose §3 gives the 50 ms Resolution Delay and §5 the second-SYN timing for the Connection Attempt Delay
- [RFC 8484](https://www.rfc-editor.org/rfc/rfc8484.html): DNS Queries over HTTPS, DoH (Hoffman and McManus, October 2018), §1 (the two use cases), §8.1 (port 443 and mixing with HTTPS deter on-path interference), §8.2 (what the server can correlate)
- [RFC 3546 §2](https://www.rfc-editor.org/rfc/rfc3546.html#section-2): TLS Extensions (Blake-Wilson, Nystrom, Hopwood, Mikkelsen and Wright, June 2003), the first SNI, extension format based on a 2000 ietf-tls mailing list posting
- [RFC 9312 §1](https://www.rfc-editor.org/rfc/rfc9312.html#section-1): no header field meant to be mutable by the network, less visible than TCP
- [RFC 9000 §17.2.2](https://www.rfc-editor.org/rfc/rfc9000.html#section-17.2.2): Initial keys prevent tampering by version-unaware middleboxes, no confidentiality against observers
- [RFC 4594](https://www.rfc-editor.org/rfc/rfc4594.html): DiffServ service classes, Telephony as EF (101110), verifying and policing marks from untrusted end-user devices at ingress
- [RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3): Server Name Indication, the `server_name` extension, host names only, no literal addresses
- [RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2): TLS 1.3 encrypts all handshake messages after the ServerHello
- [RFC 9000](https://www.rfc-editor.org/rfc/rfc9000.html): QUIC, "a name, not an acronym" (§1.2); [Roskind, *QUIC: Quick UDP Internet Connections*](https://docs.google.com/document/d/1RNHkx_VvKWyWg6Lr8SZ-saqsQx7rFV-ev2jRFUoVD34/mobilebasic), the original name
- [RFC 9001](https://www.rfc-editor.org/rfc/rfc9001.html): §5.2 Initial secrets derived from the Destination Connection ID, a new salt per version against single-version middleboxes, §7 Initial packets not protected with a secret key
- [RFC 9312](https://www.rfc-editor.org/rfc/rfc9312.html): Manageability of QUIC, §3.4 and §3.4.1 (SNI in Initial packets, how an observer extracts it), §4.5 (admitting a few packets, then dropping: slow timeouts), §4.6 (blocking QUIC handshakes, TCP fallback, per-flow not per-packet)
- [RFC 9849](https://www.rfc-editor.org/rfc/rfc9849.html): TLS Encrypted Client Hello (Rescorla, Oku, Sullivan and Wood, March 2026), §1 (plaintext SNI as the most sensitive leak, the anonymity set, many domains on one address), §3.1 (client-facing server), §4 (`public_name`), §3.2 (DNS publication delegated to RFC 9460 and RFC 9848), §8.2 (deployment impact, disabling ECH by group policy), §10.2 (encrypted DNS)
- [RFC 9460](https://www.rfc-editor.org/rfc/rfc9460.html): SVCB and HTTPS DNS records
- [RFC 9848](https://www.rfc-editor.org/rfc/rfc9848.html): ECH configurations in SVCB and HTTPS records, the `ech` parameter

- [RFC 3833](https://www.rfc-editor.org/rfc/rfc3833.html): Threat Analysis of the Domain Name System (Atkins and Austein, August 2004), §2.1 (packet interception, spoofed responses)
- [RFC 7413](https://www.rfc-editor.org/rfc/rfc7413.html): TCP Fast Open, data in the SYN
- [RFC 8305](https://www.rfc-editor.org/rfc/rfc8305.html): Happy Eyeballs version 2, §2 (IPv6 preferred), §3 (AAAA query first), §5 (Connection Attempt Delay, 250 ms recommended)
- [RFC 6724 §2.1](https://www.rfc-editor.org/rfc/rfc6724.html#section-2.1): the default policy table (IPv6 precedence 40, IPv4-mapped 35)
- [RFC 3551 §4.2](https://www.rfc-editor.org/rfc/rfc3551.html#section-4.2): default audio packetization interval 20 ms; the delay and overhead trade-off of the interval (Schulzrinne and Casner, July 2003); §4.5.14 PCMU (G.711), 8 bits a sample at 8000 Hz
- [RFC 3550 §5.1](https://www.rfc-editor.org/rfc/rfc3550.html#section-5.1): the 12-byte RTP header
- [RFC 6973 §6.1](https://www.rfc-editor.org/rfc/rfc6973.html#section-6.1): data minimization
- [RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html): IP Flow Information Export (IPFIX)
- [dnsmasq(8)](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): `--nftset` (sets must exist, `4#`/`6#` for A or AAAA records, domain matching as `--address`), `--max-cache-ttl`, `--max-ttl`, `--address` with no address (NXDOMAIN) or `#` (null addresses)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): named sets, the `timeout` flag and per-element timeout, `ct mark set`, `meta mark`; Meta and Conntrack expressions (packet and connection metadata), set flags and policy (kernel picks the representation, no intervals with packet-path insertion), garbage collection of timed-out elements
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): the `fwmark` selector
- [Suricata 8.0.8: TLS keywords](https://docs.suricata.io/en/suricata-8.0.8/rules/tls-keywords.html) (`tls.sni`); [QUIC keywords](https://docs.suricata.io/en/suricata-8.0.8/rules/quic-keywords.html) (`quic.version`, `quic.cyu.hash`, `quic.cyu.string`); [event log (EVE JSON) format](https://docs.suricata.io/en/suricata-8.0.8/output/eve/eve-json-format.html) (TLS `sni` field; the QUIC fields `version`, `cyu`, `ja3`, `ja3s`, `ja4`, and `sni` in the QUIC output reference)
- ntop, [nDPI](https://github.com/ntop/nDPI): README (an open source DPI library; accuracy disclaimer); [README.license.md](https://github.com/ntop/nDPI/blob/6.0/README.license.md) (core under LGPLv3); [configuration parameters, nDPI 6.0](https://github.com/ntop/nDPI/blob/6.0/doc/configuration_parameters.rst) (`packets_limit_per_flow` 32, `dpi.guess_on_giveup` by port and IP, TLS and QUIC sub-classification)
- Mozilla, [Canary domain: use-application-dns.net](https://support.mozilla.org/kb/canary-domain-use-application-dnsnet): what answers turn Firefox's default DoH off, and that a user's own choice is not overridden
- Mozilla, [Firefox enterprise policy templates](https://mozilla.github.io/policy-templates/): `DNSOverHTTPS` (`Enabled`, `Locked`)
- Microsoft, [Edge policy DnsOverHttpsMode](https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies/dnsoverhttpsmode) (`off`, `automatic`, `secure`) and [QuicAllowed](https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies/quicallowed)
- AWS, [AWS IP address ranges](https://docs.aws.amazon.com/vpc/latest/userguide/aws-ip-ranges.html): services built on EC2 share EC2 address space (example of a shared range)
- Microsoft, [Microsoft 365 network connectivity principles](https://learn.microsoft.com/en-us/microsoft-365/enterprise/microsoft-365-network-connectivity-principles) (page updated 15 December 2026): identifying Microsoft 365 traffic as the first step, local DNS and Internet egress, migrating from a traditional WAN to SD-WAN (Introduction); dynamic endpoints published only by name (example of a provider's guidance)
- Lab runs, Dec 24: `apps-steer-dscp`, `apps-steer-dns-sets` and `apps-steer-sni` outputs in the cards; trial T6 for the verdict times
- Lab run, Dec 25 (`apps-steer-sni` Further consideration): Suricata 7.0.7 on the RFC 9001 Appendix A.2 Initial, its `quic` event with the server name and the refused `tls.sni` rule (QUIC)
