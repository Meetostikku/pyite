# WANs and VPNs: joining sites together

## Introduction

**What a WAN is.** A Local Area Network (LAN) is the network inside one building: you own the cables, the switches
and the routers, and you can run a cable wherever you like. The moment a company has a second
building, a shop in another town or people working from home, that stops being true. Nobody lets
you dig a trench across the city. The network that joins sites over distances you cannot cable
yourself is a **Wide Area Network (WAN)**, and almost every WAN is rented from somebody who
already owns the long cables: a telephone company, a cable company or an Internet Service Provider
(ISP), all called **carriers** in this module.

**What this module is about.** The two ways to rent that reach, and the tools that make the cheaper way
safe: **Virtual Private Networks (VPNs)**.

**Where it came from.** Before the Internet was an option, companies joined their sites with leased lines, or
with dedicated circuits across a carrier's Frame Relay or Asynchronous Transfer Mode (ATM) network. A
framework for VPNs from 2000, Request for Comments (RFC) 2764, describes those networks
([RFC 2764 §2.1](https://www.rfc-editor.org/rfc/rfc2764.html#section-2.1)); "Answer 1" below tells what they cost.
Sending private traffic across the Internet instead meant protecting it from anyone on the path, and in 1994
that danger was real. The section "Answer 2: a VPN over the Internet" tells that story, with a card to step
through, and how Internet Protocol security (IPsec) answered it in 1995.

The other pieces of this module were designed by different people over more than twenty years:

- **The MPLS VPN.** The Multiprotocol Label Switching (MPLS) VPN, the carrier service of "Answer 1", was published in March 1999 by E. Rosen and
  Y. Rekhter of Cisco Systems ([RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html)).
- **GRE.** Generic Routing Encapsulation (GRE), a plain wrapper with no encryption: S. Hanks of NetSmiths, with T. Li, D. Farinacci and P. Traina of Cisco Systems, published GRE in
  October 1994 ([RFC 1701](https://www.rfc-editor.org/rfc/rfc1701.html)).
- **NHRP and DMVPN.** The Next Hop Resolution Protocol (NHRP), which finds the other end of a tunnel, was published in April 1998
  ([RFC 2332](https://www.rfc-editor.org/rfc/rfc2332.html)), so it is older than the use it is put to here.
  Cisco's documentation lists the first phase of Dynamic Multipoint VPN (DMVPN), GRE with IPsec and NHRP, in release 12.2(13)T of its
  router software, IOS. A second phase, in later releases, made tunnels between spokes "more production ready"
  ([Cisco, DMVPN feature information](https://www.cisco.com/en/US/docs/ios-xml/ios/sec_conn_dmvpn/configuration/15-2mt/sec-conn-dmvpn-dmvpn.html)).
  Cisco engineers described the design in an Internet-Draft in December 2013, but it expired and never became a
  standard. The Internet Engineering Task Force (IETF) problem statement on stars and meshes dates from September of the same year
  ([RFC 7018](https://www.rfc-editor.org/rfc/rfc7018.html)).
- **WireGuard.** A small tunnel with fixed algorithms: Jason A. Donenfeld presented it at the Network and Distributed System Security Symposium in
  2017 ([Donenfeld](https://www.wireguard.com/papers/wireguard.pdf)).

**Where it's used today.** Most private WANs today are a carrier's MPLS VPN service ("Answer 1"). Over the
Internet, the large cloud providers offer IPsec for joining a company's network to their own: Amazon Web
Services (AWS) Site-to-Site VPN supports IPsec connections with the Internet Key Exchange version 2 (IKEv2)
([AWS](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPC_VPN.html)), a Microsoft Azure site-to-site connection is
an IPsec/IKE tunnel ([Azure](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-about-vpngateways)),
and Google Cloud VPN connects through IPsec
([Google Cloud](https://cloud.google.com/network-connectivity/docs/vpn/concepts/overview)). WireGuard has been built
into Linux since kernel 5.6 in March 2020
([release announcement](https://lists.zx2c4.com/pipermail/wireguard/2020-March/005206.html)), and its project
lists versions for Windows, macOS, Berkeley Software Distribution (BSD), iOS and Android ([WireGuard](https://www.wireguard.com/)).

**Where this lesson fits.** This is the first lesson of the WAN and VPNs module, and the one to read first; the labs then build each idea on real Linux and FRRouting (FRR) routers.
`wan-reading-ipsec-ike` explains IPsec's cryptography next. Then come three lab series, `wan-ipsec-*`,
`wan-wireguard-*` and `wan-dmvpn-*`, and the module ends with `wan-troubleshooting`.

## Before you start

- IPv4 addressing: how to read a prefix such as 10.1.0.0/24, and the difference between a public and a
  private address.
- Routing: a router looks up the destination address in its table and forwards the packet to the next
  router.
- Headers: a packet is data with a header in front, and one protocol is carried inside another, such as
  the Transmission Control Protocol (TCP) inside the Internet Protocol (IP).

## What a WAN has to do

Think of a company with a head office, its headquarters (HQ), and one branch. Staff at the
branch use a file server, a phone system and a stock database, and all three live at HQ.
Whatever joins the two sites has to:

- **Carry the company's own addresses.** The branch uses 10.2.0.0/24 and HQ uses 10.1.0.0/24.
  These are private addresses, set aside in Request for Comments (RFC) 1918. (RFCs are the
  Internet's standards documents.) The public Internet will not route them. The WAN must deliver
  a packet whose destination address is 10.1.0.10, even though no Internet router knows that
  address.
- **Keep the traffic private.** Payroll files must not be readable by whoever runs the cables in
  between.
- **Be there.** If the WAN is down, the branch cannot sell anything. Most businesses buy two WAN
  links per site for this reason.
- **Be fast enough for each kind of traffic.** A phone call needs low delay and almost no loss,
  but little bandwidth. A nightly backup needs bandwidth, but does not care about a 200 ms delay.

There are two families of answer.

## Answer 1: a private WAN from a carrier

The carrier builds the privacy in. The simplest form is a **leased line**: a fixed circuit between
two of your buildings that nobody else's traffic shares. Leased lines are simple and predictable.
But they are priced by distance and capacity, and you need one per pair of sites.

That price shaped the networks people built. In February 2000 a framework document for VPNs described
how companies of the time joined their sites: with leased lines, or with dedicated circuits across a
carrier's Frame Relay or Asynchronous Transfer Mode (ATM) network. Because the circuits were costly
and complex, and the routers at each site complex to configure, these networks were generally not
fully meshed. A small office connected to the nearest regional office, and the regional offices
connected to each other ([RFC 2764 §2.1](https://www.rfc-editor.org/rfc/rfc2764.html#section-2.1)).

Most private WANs today are a **Multiprotocol Label Switching (MPLS) VPN** service, often just
called "an MPLS". You give the carrier one link per site. The carrier's network keeps your
traffic separate from every other customer's; module 12's MPLS labs show how, with labels and
per-customer routing tables. To you it looks like one big router joining all your sites. The
carrier sells it with a **Service Level Agreement (SLA)**: a written promise such as "99.99%
available, under 30 ms between any two sites, under 0.1% loss", with money back if they miss it.

What this design takes off the customer's hands is routing between sites. Your router exchanges
routes only with the carrier's router next to it, not with your routers at other sites. So you have no
backbone of your own to manage
([RFC 4364 §1.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.2)). One way to see the cost: every site
now depends on that carrier, or on a group of carriers that cooperate, being able to reach it.

What you pay for is the promise. As a rule of thumb (the lesson's own summary, not a figure from a source), a
private WAN link costs more than broadband of the same speed and takes longer to install.

It still gives no encryption: "private" means separated from other customers inside the carrier, not encrypted. The MPLS VPN standard says so itself.
Its methods don't encrypt the data, and they give you no way to tell whether it was changed on the way
([RFC 4364 §1.6](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.6)). Some companies add encryption on top
for that reason.

## Answer 2: a VPN over the Internet

The Internet already reaches every building, and broadband is cheap and quick to install. What it
lacks is everything in the list above: it will not carry private addresses, anyone on the path
can read your packets, and nobody promises delay or loss.

Reading other people's packets is not a theoretical risk. On 3 February 1994 the security coordination center at Carnegie Mellon University's Software
Engineering Institute published an advisory, "Ongoing Network Monitoring Attacks". In the week
before, its staff had seen a sharp rise in reports of intruders watching
network traffic. Intruders broke into machines, some of them at service providers, and ran a
program that recorded the first 128 keystrokes of every new remote login and file transfer it could
see: telnet, rlogin and FTP sessions. Those keystrokes usually held a host name, an account and a
password. The advisory reported access information for tens of thousands of systems already captured.

Its long-term advice was to stop sending reusable passwords across the network in clear text.

The Internet's standards answer for the packets themselves came in August 1995: RFC 1825, the
first IPsec architecture, whose Encapsulating Security Payload (ESP) can wrap a whole IP packet,
encrypted, between two security gateways. Its §5.1 already pictures an encrypting firewall that
gives "an encrypted IP tunnel among all the company's sites". That is the site-to-site VPN this
module builds.

That first version was replaced in November 1998 by a reworked architecture, RFC 2401, which obsoletes it ([RFC 2401](https://www.rfc-editor.org/rfc/rfc2401.html)). The next lesson, on IPsec and its key exchange, tells that story.

```show
title: A password in clear text, and the same packet in a tunnel
text: A branch user logs in to a head-office server across a provider's network.
simplifies: One provider network and one compromised host stand for the many in the 1994 advisory; the tunnel is shown in its later, standard form between two gateways.
stage:
  nodes:
    user: {at: [60, 330], kind: host, label: branch user}
    branch: {at: [230, 200]}
    isp: {at: [500, 200], label: provider network}
    sniffer: {at: [500, 370], kind: host, label: compromised host}
    hq: {at: [770, 200]}
    server: {at: [940, 330], kind: host, label: HQ server}
  links: [user-branch, branch-isp, isp-sniffer, isp-hq, hq-server]
simulate:
  - caption: The user opens a telnet session to the server. The account and password cross the provider's network in clear text.
    send:
      - {path: [user, branch, isp, hq, server], label: "telnet: account + password", color: "#e8590c"}
  - caption: An intruder who broke into a host on that network runs a monitoring program. It records the first 128 keystrokes of every new session it can see.
    send:
      - {path: [isp, sniffer], label: copy of keystrokes, color: "#c92a2a"}
    ports: {sniffer:isp: {text: recording, tone: bad}}
  - caption: By February 1994, the advisory reported access information for tens of thousands of systems captured this way.
    ports: {sniffer:isp: {text: "10,000s captured", tone: bad}}
  - caption: "In the end, IPsec (RFC 1825, 1995): the branch gateway encrypts the whole packet inside ESP. The compromised host sees two gateway addresses and ciphertext."
    ports: {sniffer:isp: {text: ciphertext only, tone: ok}, branch:isp: {text: ESP tunnel, tone: ok}, hq:isp: {text: ESP tunnel, tone: ok}}
    send:
      - {path: [branch, isp, hq], label: ESP · encrypted, color: "#2b8a3e"}
      - {path: [isp, sniffer], label: unreadable copy, color: "#868e96", at: 0.4}
```

Price is what drew companies to it anyway. The same framework from 2000 gives two reasons for the
interest: the Internet was everywhere, and its price didn't depend on distance. Together they could make
it much cheaper than leased lines. Using the Internet for private traffic wasn't a new idea, the
authors add. What had been missing was the set of mechanisms to do it properly
([RFC 2764 §2.1](https://www.rfc-editor.org/rfc/rfc2764.html#section-2.1)).

A **VPN** fixes the first two. Each site's router takes a packet from the LAN and encrypts it.
Then it puts it inside a new packet, sent from its own public address to the other site's public
address. The Internet sees only two public addresses talking. The private addresses and the data
travel inside, unreadable. At the far end the router checks the packet has not been changed,
decrypts it and forwards the original packet onto its LAN.

The third gap stays open. A leased line came with guaranteed bandwidth and delay, and a VPN can only be
as good as the network underneath it
([RFC 2764 §2.1.3](https://www.rfc-editor.org/rfc/rfc2764.html#section-2.1.3)). The work moves too: encryption keys,
packet sizes and fault-finding are now yours, not the carrier's.

Which answer is right depends partly on whom you trust. If you don't rely on the provider for security,
you run the tunnels on your own routers, and the provider only moves packets. If you do trust it, you can
buy the VPN as a managed service
([RFC 2764 §2.1.2](https://www.rfc-editor.org/rfc/rfc2764.html#section-2.1.2)). This module teaches the first.

That "packet inside a packet" is a **tunnel**, and it is the most important idea in this module.

## Underlay, overlay and tunnels

Two networks are stacked when you run a tunnel:

- The **underlay** is the network that really moves the bytes: the Internet, or the carrier's
  network. It knows only the outer addresses, the sites' public addresses.
- The **overlay** is the network you build on top: the tunnels and the private addresses inside
  them. Your routing protocols, such as the Border Gateway Protocol (BGP) or Open Shortest Path
  First (OSPF), run here and see the tunnel as if it were a cable.

Why wrap packets at all, instead of teaching the Internet about your addresses? Two of the needs from the
start of this lesson force it. The inside addresses mean nothing to the Internet, and the content must be
protected. So the packet inside has to be independent of the header used to move it, and that is
what a tunnel does ([RFC 2764 §2.1.4](https://www.rfc-editor.org/rfc/rfc2764.html#section-2.1.4)).

The separation has a price that you'll meet when something breaks. Each layer hides the other. From the
overlay, the whole Internet looks like one hop, so a loss halfway across shows up only as "the tunnel is
bad". In practice this means you troubleshoot in order: first check that the two public addresses can reach
each other, then the tunnel, then the routing inside it.

One mistake is worth knowing in advance. The outer packet needs a route to the far gateway's public
address, and that route must *not* point into the tunnel. If it does, each wrapped packet is sent back to be
wrapped again, and the tunnel stops working.

One way it can happen (the lesson's own reasoning, not the RFC's) is when a routing protocol in the overlay
learns a route to the public addresses. The standard for Generic Routing Encapsulation (GRE), one of the
tunnels described below, names this problem, mutual encapsulation, and leaves it unsolved ([RFC 2784 §1](https://www.rfc-editor.org/rfc/rfc2784.html#section-1)).

```mermaid
flowchart LR
  pc1["pc1 · 10.1.0.10"] --> hq["hq · public 198.51.100.2"]
  hq -- "underlay: outer header<br/>198.51.100.2 → 203.0.113.2" --> isp(("Internet"))
  isp --> branch["branch · public 203.0.113.2"]
  branch --> pc2["pc2 · 10.2.0.10"]
  hq == "overlay: tunnel carries<br/>10.1.0.10 → 10.2.0.10" ==> branch
```

Every tunnel adds bytes to every packet. A ping that was 84 bytes on the LAN leaves `hq` with
extra headers:

- a new outer IP header (20 bytes);
- maybe a User Datagram Protocol (UDP) header (8 bytes);
- the tunnel's own header;
- when encrypted, an integrity tag.

Those extra bytes are why a 1500-byte packet from a PC sometimes cannot fit through a tunnel. So
VPN routers lower the Maximum Transmission Unit (MTU), the largest packet, of what goes through them, or
the TCP Maximum Segment Size (MSS), the largest piece of data that TCP puts in one packet. The labs count those bytes on
real captures.

<details class="deeper"><summary>Going deeper: how many bytes each tunnel costs</summary>

Each tunnel type adds its own headers to every packet. For an IPv4 underlay, roughly:

| Tunnel | Added headers | Overhead |
|---|---|---|
| Generic Routing Encapsulation (GRE) | outer IPv4 (20) + GRE (4) | 24 bytes |
| IPsec Encapsulating Security Payload (ESP), tunnel mode (the whole packet is wrapped), with the cipher Advanced Encryption Standard in Galois/Counter Mode (AES-GCM) | outer IPv4 (20) + ESP header (8) + initialization vector (8) + padding (0–3) + trailer (2) + integrity tag (16) | about 54–57 bytes |
| the same behind Network Address Translation (NAT traversal) | + UDP (8) | about 62–65 bytes |
| GRE inside IPsec (transport mode: no second IP header) | GRE (4) + ESP fields as above, one outer IPv4 | about 58–61 bytes |
| WireGuard | outer IPv4 (20) + UDP (8) + WireGuard header (16) + tag (16) | 60 bytes |

So a 1500-byte LAN packet becomes about 1560 bytes, too big for a 1500-byte Internet link. One of three things happens:

- the router fragments it, if the packet allows it;
- the packet is dropped with an Internet Control Message Protocol (ICMP) "too big" message;
- or the tunnel's MTU was set lower in advance.

The Linux WireGuard driver sets its default interface MTU of 1420 from this sum. It uses the larger IPv6 underlay header: 40 + 8 + 32 = 80 bytes, and 1500 − 80 = 1420.

For TCP, routers also **clamp the MSS**. They rewrite the maximum segment size option in each connection's opening packets, so that hosts never send segments that won't fit. On Linux this is the iptables `TCPMSS` target.

</details>

```show
title: One packet, two networks
text: Step through pc1's packet riding the Internet inside another packet.
simplifies: One ping, no key exchange shown; the tunnel is already up and the ISP is one router.
stage:
  nodes:
    pc1: {at: [40, 120], kind: host, label: 10.1.0.10}
    hq: {at: [270, 120], label: 198.51.100.2}
    isp: {at: [500, 120], label: the Internet}
    branch: {at: [730, 120], label: 203.0.113.2}
    pc2: {at: [960, 120], kind: host, label: 10.2.0.10}
  links:
    - pc1-hq
    - {hq-isp: underlay}
    - {isp-branch: underlay}
    - branch-pc2
simulate:
  - caption: pc1 sends to pc2. Source address 10.1.0.10, destination address 10.2.0.10, private addresses that no Internet router will route.
    send:
      - {from: pc1, to: hq, label: "10.1.0.10 → 10.2.0.10", color: "#e8590c"}
  - caption: hq encrypts the whole packet and puts it inside a new one, source address 198.51.100.2, destination address 203.0.113.2.
    send:
      - {path: [hq, isp, branch], label: "outer: hq → branch", color: "#2b8a3e", pdu: {proto: "ESP (tunnel mode)", Src address: "198.51.100.2", Dst address: "203.0.113.2", Payload: "encrypted inner packet"}}
  - caption: Anyone watching at isp sees only the two public addresses, the size and the time. The inside is unreadable.
    ports: {isp:hq: {text: "sees outer only", tone: warn}}
  - caption: branch checks the packet was not changed, decrypts it and forwards the original packet to pc2.
    send:
      - {from: branch, to: pc2, label: "10.1.0.10 → 10.2.0.10", color: "#e8590c"}
    ports: {isp:hq: null}
```

## The tunnels in this module

| Family | What it is | Where it fits | Lab series |
|---|---|---|---|
| **IPsec** (IP security) with IKEv2 | The standard: the Internet Key Exchange version 2 (IKEv2) proves who each side is and agrees keys; Encapsulating Security Payload (ESP) encrypts each packet | Site-to-site, also between different vendors; many firewalls and cloud providers speak it | `wan-ipsec-*` |
| **WireGuard** | A small, modern tunnel in the Linux kernel: one fixed set of algorithms, keys configured like Secure Shell (SSH) keys | Remote workers, Linux-to-Linux links, simple site-to-site | `wan-wireguard-*` |
| **GRE + Next Hop Resolution Protocol (NHRP) + IPsec** ("Dynamic Multipoint VPN (DMVPN)-style") | Generic Routing Encapsulation (GRE) tunnels from every branch to a hub, NHRP to find other branches, IPsec to encrypt it | Many branches that also need to talk to each other directly | `wan-dmvpn-*` |
| **Software-Defined Wide Area Network (SD-WAN)** | Several WAN links per site, tunnels over each, and software that picks a link per application | Branches with two or more links of different quality | in the SD-WAN and Secure Access Service Edge (SASE) area: `wan-reading-sd-wan`, `wan-sd-wan-by-hand` |

### Three ways to wrap a packet

The families differ in what the wrapper does, and the difference decides where each one fits.

**GRE: a wrapper, nothing more.** GRE (RFC 2784) puts a 4-byte header between the outer IP
header and the original packet. Its only real job is the *Protocol Type* field, which says what
is inside (0x0800 for IPv4). So GRE can carry IPv4, IPv6, or routing-protocol hellos sent to
multicast addresses. It also gives the router an interface to run a routing protocol over.

That one field is the reason GRE exists. By 1994 there were already several ways to put one particular
protocol inside another, each with its own specification. With *n* protocols, that approach heads
toward *n* × *n* specifications. GRE is a single general wrapper that makes the problem manageable
([RFC 1701](https://www.rfc-editor.org/rfc/rfc1701.html)). Its authors were open about the trade: a general format can suit
a specific pair of protocols less well than one designed for it.

A later extension lets GRE carry an optional Key that marks which flow a packet belongs to. Don't be misled
by the name: the Key has nothing to do with security (see the fold below).

<details class="deeper"><summary>Going deeper: how the GRE header shrank, and where the Key came from</summary>

GRE's header has since become smaller. The 1994 version had several optional fields. The standard of March
2000 describes what different vendors had actually deployed, and dropped most of them
([RFC 2784 §5](https://www.rfc-editor.org/rfc/rfc2784.html#section-5)). Two came back in September 2000 as optional
extensions: a Sequence Number, and the Key
([RFC 2890 §3](https://www.rfc-editor.org/rfc/rfc2890.html#section-3)).

</details>

GRE encrypts nothing: a GRE packet on the Internet is as readable as the original. That is why
DMVPN-style designs run GRE *inside* IPsec. GRE gives an interface that carries routing
protocols; IPsec gives the privacy.

```figure
type: header
title: The GRE header, carrying an IPv4 packet
note: "Layout from RFC 2784 §2.1."
fields:
  - {name: Checksum present, short: C, bits: 1, value: 0, about: "1 adds the optional Checksum and Reserved1 fields (4 more bytes)"}
  - {name: Reserved0, bits: 12, value: 0, about: "Must be zero; RFC 2890 later uses two of these bits for Key and Sequence Number"}
  - {name: Version, short: Ver, bits: 3, value: 0, about: "Always 0"}
  - {name: Protocol Type, bits: 16, value: "0x0800", highlight: true, about: "The EtherType of the packet inside: 0x0800 is IPv4"}
```

**IPsec: encryption with a negotiation.** IPsec adds the ESP header and an integrity tag. Before
any packet flows, the two routers run the Internet Key Exchange (IKE) to prove who they are and
agree keys. It is heavyweight. But it is a standard that very many vendors implement, which is why it is
the usual choice between two companies, or between a company and a cloud.

The negotiation is what you pay for that reach. Two products from different vendors can find a set of
algorithms they both support, and old algorithms can be retired without replacing the protocol. In
return, there are many settings that must match on both sides, and a mismatch is a common reason why a
tunnel won't come up.

**WireGuard: encryption with fixed choices.** WireGuard has one set of algorithms and no
negotiation. Each peer is a public key plus a list of *AllowedIPs*. That list does two jobs, which
the WireGuard paper calls **cryptokey routing**:

- On the way out, the destination address picks which peer's key encrypts the packet.
- On the way in, a packet that decrypts with a peer's key is accepted only if its inner source
  address is in that peer's list.

A peer's address on the Internet is simply where its last authenticated packet came from. So a
laptop can change networks without the tunnel noticing.

WireGuard is an answer to IPsec's complexity. The paper by its author, Jason A. Donenfeld, is generous to
IPsec's design. It calls the layering "correct and sound", with key exchange, encryption and interfaces each
in their own place. The trouble, it argues, is that this makes IPsec very hard to implement safely and to use. WireGuard
deliberately merges those layers into one interface
([Donenfeld, §1](https://www.wireguard.com/papers/wireguard.pdf)).

<details class="deeper"><summary>Going deeper: what WireGuard's fixed choices buy, and what they cost</summary>

The reasons below are the ones the WireGuard paper gives.

- **No choice of algorithms.** The paper blames negotiable ciphers for much of the complexity behind years of
  flaws in web encryption. The cost is stated just as plainly: if a hole is found in one of the
  algorithms, every endpoint must be updated (§1).

- **Little code.** The Linux implementation was written to be short, under 4,000 lines without the
  cryptographic primitives, so that people can review it (§7).

- **No key distribution.** How two peers learn each other's public keys is left to you, as it is with
  Secure Shell (SSH). The author considers a tunnel the wrong layer to solve that (§1). In practice this
  means that a large deployment needs some other tool to hand out keys.

- **One list, two jobs.** AllowedIPs could have been two lists, one for sending and one for receiving. With a
  single list, a reply to an accepted packet always goes back to the peer that sent it (§3).

- **Silence.** WireGuard doesn't answer packets it can't authenticate, so a scanner can't see it (§5.1).
  The other side of that: when a key is wrong, no error message comes back to tell you.

</details>

### Policy-based or route-based?

You will meet two ways to decide which packets enter a tunnel. In a **policy-based** VPN the
tunnel carries a list ("10.1.0.0/24 to 10.2.0.0/24"). Any packet that matches is encrypted,
whatever the routing table says. In a **route-based** VPN the tunnel is an interface, and a route
pointing into that interface sends packets through it. Route-based is what you want whenever a
routing protocol runs over the tunnel, because routing protocols need an interface to talk out
of. Lab `wan-ipsec-site-to-site` builds the first kind and `wan-ipsec-route-based-bgp` the second.

The policy list isn't an accident of old products. It is how the IPsec architecture defines the job. An
ordered policy database, much like a firewall's rule list, says for every packet whether to protect it, let
it pass or discard it ([RFC 4301 §4.4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.4.1)). So a
policy-based tunnel is also an access control: traffic that isn't on the list never enters.

A route-based tunnel gives that up. Its policy usually matches everything, and whatever routing sends into the
interface is encrypted. That is why growth is easy, since a new subnet needs only a route, and why
filtering becomes a separate task for the firewall on each end.

### Hub and spoke, or full mesh?

With three sites you can afford a tunnel between every pair. A full mesh of *n* sites needs
*n* × (*n* − 1) ÷ 2 tunnels: 3 for three sites and 45 for ten. With 300 sites you cannot
configure 44,850 tunnels by hand. The usual design is **hub and spoke**: every branch (spoke) has
one tunnel to HQ (the hub), and branch-to-branch traffic goes through the hub.

That can greatly lengthen the path of a phone call between two branches. So DMVPN-style designs let two spokes build a
direct tunnel on demand, and remove it when the call ends. The `wan-dmvpn-*` labs build exactly that.

An Internet Engineering Task Force (IETF) problem statement sets out what is wrong with both extremes. A star puts all the load on the hub, in processing and in bandwidth, and one packet
may be decrypted and encrypted again several times on its way
([RFC 7018 §3.2](https://www.rfc-editor.org/rfc/rfc7018.html#section-3.2)). A full mesh uses the network best, but every
gateway must be configured with every other. Tunnels between spokes that are created and removed as needed
are the way out of that choice
([RFC 7018 §2.2](https://www.rfc-editor.org/rfc/rfc7018.html#section-2.2)).

Building a tunnel on demand needs a way to find the other branch, and that is NHRP's part. On an Ethernet, a
router that needs a neighbor's address broadcasts a question and the neighbor answers. Some carrier networks,
such as X.25, had no broadcast. NHRP was designed for those *non-broadcast, multi-access* networks. Instead of asking everyone,
a station asks a server, which finds the right exit for a destination
([RFC 2332 §1](https://www.rfc-editor.org/rfc/rfc2332.html#section-1)). The Internet, seen from a tunnel, has the same
shape: every site can reach every other, but nobody can broadcast to them all.

Cisco Systems combined the three pieces, GRE, NHRP and IPsec, into DMVPN. NHRP itself is a standard, while the
shortcut messages come from a draft that never became one. In practice this means you should test before
mixing vendors in one DMVPN network.

Each spoke registers its public address with the hub, so the hub knows them all, and it can help one spoke
find another. Step through the `wan-dmvpn-spoke-shortcuts` version:

```show
title: From hub and spoke to a direct shortcut
text: Step through pc2's traffic to pc3 moving off the hub once the spokes learn about each other.
simplifies: The Internet is one router and IPsec is shown as one step; the reply is drawn through the hub, as in the run recorded in the lab.
stage:
  nodes:
    hub: {at: [500, 40], label: "HQ · 198.51.100.2"}
    isp: {at: [500, 170], label: the Internet}
    spoke1: {at: [120, 280], label: "203.0.113.2"}
    spoke2: {at: [880, 280], label: "192.0.2.2"}
  links:
    - hub-isp
    - spoke1-isp
    - spoke2-isp
start:
  ports: {spoke1:isp: {text: tunnel to hub, tone: info}, spoke2:isp: {text: tunnel to hub, tone: info}}
simulate:
  - caption: pc2 behind spoke1 sends to pc3 (10.3.0.10) behind spoke2. spoke1 only has a tunnel to the hub, so the packet goes up to HQ and back down, crossing the Internet twice.
    send:
      - {path: [spoke1, isp, hub, isp, spoke2], label: "10.2.0.10 → 10.3.0.10", color: "#e8590c"}
  - caption: The hub sees the packet come in from one spoke and go straight back out to another, and tells spoke1 there is a better way (an NHRP Traffic Indication).
    send:
      - {path: [hub, isp, spoke1], label: Traffic Indication, color: "#1c7ed6"}
  - caption: spoke1 asks the hub where 10.3.0.10 lives. The hub forwards the question to spoke2, which owns it.
    send:
      - {path: [spoke1, isp, hub], label: Resolution Request, color: "#1c7ed6"}
      - {path: [hub, isp, spoke2], label: Resolution Request, color: "#1c7ed6", at: 1.4}
  - caption: spoke2 answers, "10.3.0.0/24 is at 192.0.2.2", and the hub passes the reply on to spoke1.
    send:
      - {path: [spoke2, isp, hub], label: Resolution Reply, color: "#2b8a3e"}
      - {path: [hub, isp, spoke1], label: Resolution Reply, color: "#2b8a3e", at: 1.4}
  - caption: Now that spoke1 knows the address, the two spokes build an IPsec tunnel of their own. Until it is up, pc2's packets keep going through the hub.
    send:
      - {path: [spoke1, isp, spoke2], label: IKEv2, color: "#1c7ed6"}
    ports: {spoke1:isp: {text: + direct to spoke2, tone: ok}, spoke2:isp: {text: + direct to spoke1, tone: ok}}
  - caption: From now on pc2's packets cross the Internet once, spoke to spoke. The hub is out of the path.
    send:
      - {path: [spoke1, isp, spoke2], label: "10.2.0.10 → 10.3.0.10", color: "#e8590c"}
```

Notice that the first packets still go through the hub. NHRP recommends exactly that: while the answer is on its
way, forward the data along the path you already have, so nothing has to wait
([RFC 2332 §2.2](https://www.rfc-editor.org/rfc/rfc2332.html#section-2.2)).

One way to see the price of the design: the hub remains essential. Existing shortcuts can carry traffic for a while without it, but a spoke that can't reach any hub
can't register or find anyone new.

## Many links per site: where SD-WAN comes in

Once a site has a VPN, it often gets a second WAN link of another kind, say a private line plus cheap
broadband, and leaving the broadband idle until the private line fails wastes it. SD-WAN uses every link at once and picks one per application; it has an area of its own, SD-WAN
and SASE, which starts with `wan-reading-sd-wan` and `wan-sd-wan-by-hand`.

## Security lens

A VPN protects packets *between* the sites, not the sites themselves. Three things matter more in
practice than which cipher is used:

- **Who can connect.** A tunnel is only as strong as its authentication. A short shared password,
  a Pre-Shared Key (PSK), copied to fifty routers is a weak point; certificates or per-peer keys are
  better. The labs use short PSKs and fixed keys because they are lab-only test values.
- **What the far side can reach.** A tunnel joins two networks. If a branch is compromised, the
  tunnel carries the attacker to HQ unless firewall rules limit what branch addresses may reach.
- **What it hides.** The outer header still shows who talks to whom, when and how much. A VPN hides
  content, not the fact of communication.

## Seen in a running lab

In `wan-ipsec-site-to-site`, `pc1` at HQ (`10.1.0.0/24`) pings `pc2` at the branch (`10.2.0.10`).
`isp`, playing the Internet, routes only public addresses. A capture on its link to `hq`:

```text
$ labctl capture -c 4 wan-ipsec-site-to-site isp eth1
...
23:01:58.628940 aa:c1:ab:53:70:0e > aa:c1:ab:ac:a1:74, ethertype IPv4 (0x0800), length 154: (tos 0x0, ttl 64, id 0, offset 0, flags [DF], proto ESP (50), length 140)
    198.51.100.2 > 203.0.113.2: ESP(spi=0xcd27290c,seq=0x4), length 120
23:01:58.629024 aa:c1:ab:ac:a1:74 > aa:c1:ab:53:70:0e, ethertype IPv4 (0x0800), length 154: (tos 0x0, ttl 63, id 3917, offset 0, flags [none], proto ESP (50), length 140)
    203.0.113.2 > 198.51.100.2: ESP(spi=0xcc191acb,seq=0x4), length 120
...
```

This is the underlay's view of the overlay. The only addresses on the wire are the two gateways'
public ones, `198.51.100.2` (`hq`) and `203.0.113.2` (`branch`). The private `10.x` addresses
and the ping itself are inside the encrypted ESP payload. The 84-byte ping became 140 bytes: that
is the price of the tunnel on every packet. The reply comes back the same way, with its own
Security Parameter Index (SPI), the number that names the key on the receiving side.

## Summary

- A WAN joins sites over distances you can't cable yourself. It has to carry the company's private addresses, keep the traffic private, stay up, and be fast enough for each kind of traffic.
- A private WAN from a carrier comes with a Service Level Agreement for delay, loss and availability. It separates you from other customers, but it doesn't encrypt.
- A VPN over the Internet encrypts each packet and carries it inside a new one between the sites' public addresses. It can only be as fast and reliable as the network underneath.
- The underlay moves the bytes and sees only the outer addresses. The overlay is the network of tunnels and private addresses on top. Troubleshoot the underlay first, then the tunnel, then the routing inside it.
- Every tunnel adds headers to every packet, so a full-size packet may no longer fit. VPN routers lower the MTU or the TCP segment size to make room.
- GRE wraps without encrypting. IPsec encrypts after a negotiation that many vendors implement. WireGuard encrypts with one fixed set of algorithms.
- A policy-based VPN encrypts whatever matches a list. A route-based VPN is an interface, which is what a routing protocol needs.
- Hub and spoke saves tunnels but sends branch-to-branch traffic through the hub. DMVPN-style designs build a direct tunnel between two spokes when they need one.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Wide Area Network (WAN) | A network that joins sites over distances you can't cable yourself, usually rented from a carrier | What a WAN has to do |
| Leased line | A fixed circuit between two of your buildings that nobody else's traffic shares | Answer 1: a private WAN from a carrier |
| Service Level Agreement (SLA) | The carrier's written promise about availability, delay and loss, with money back if it is missed | Answer 1: a private WAN from a carrier |
| Virtual Private Network (VPN) | Encrypted packets carried inside new packets between the sites' public addresses | Answer 2: a VPN over the Internet |
| Tunnel | A packet carried inside another packet | Answer 2: a VPN over the Internet |
| Underlay | The network that really moves the bytes and knows only the outer addresses | Underlay, overlay and tunnels |
| Overlay | The network of tunnels and private addresses built on top | Underlay, overlay and tunnels |
| Generic Routing Encapsulation (GRE) | A general wrapper with a 4-byte header and no encryption | Three ways to wrap a packet |
| Cryptokey routing | WireGuard's use of one address list per peer, to pick the key when sending and to check the source when receiving | Three ways to wrap a packet |
| Policy-based VPN | A list of source and destination prefixes decides what is encrypted | Policy-based or route-based? |
| Route-based VPN | The tunnel is an interface, and routes decide what goes in | Policy-based or route-based? |
| Hub and spoke | Every branch has one tunnel, to a central site that relays between branches | Hub and spoke, or full mesh? |

## Check your understanding

1. A branch router sends a packet whose source address is 10.2.0.10 and destination address is
   10.1.0.10 straight onto the Internet, without a tunnel. What happens?

   <details class="deeper"><summary>Answer</summary>

   The ISP drops it, or it never gets far. 10.0.0.0/8 is private (RFC 1918) address space, which
   Internet routers do not route. A tunnel is what lets private addresses cross the Internet, inside
   packets addressed with public ones.

   </details>

2. A carrier's MPLS VPN is called "private". Does that mean the traffic is encrypted?

   <details class="deeper"><summary>Answer</summary>

   No. It is kept apart from other customers' traffic inside the carrier's network, but it travels
   in clear text. Anyone with access to the carrier's equipment could read it, which is why some
   companies run IPsec over their private WAN as well.

   </details>

3. Your company has two sites and wants BGP to choose between two tunnels. Policy-based or
   route-based VPN?

   <details class="deeper"><summary>Answer</summary>

   Route-based. BGP needs an interface to form a neighbor over and to point its routes at; a
   policy-based tunnel has no interface, only a list of matching traffic.

   </details>

```quiz
question: "What does the underlay network see when a VPN packet crosses it?"
choices:
  - text: "The outer header: the two sites' public addresses, and an encrypted payload"
    correct: true
    why: "Underlay routers forward on the outer header only. The inner private addresses and the data are inside the encrypted payload."
  - text: "The inner private addresses, because routers need them to forward the packet"
    why: "Internet routers do not know the private addresses at all; that is exactly why the outer header exists."
  - text: "Nothing: a VPN makes the packets invisible to the Internet"
    why: "The packets are visible, and so are their sizes, times and outer addresses. Only the content is hidden."
```

```quiz
question: "Why do companies still pay for a private WAN when broadband with a VPN is cheaper?"
choices:
  - text: "The private WAN comes with a Service Level Agreement for delay, loss and availability"
    correct: true
    why: "The Internet promises nothing about delay or loss. The carrier's SLA is what the extra money buys."
  - text: "A private WAN is encrypted and a VPN is not"
    why: "It is the other way round: the VPN encrypts, while the private WAN only separates customers."
  - text: "VPNs cannot carry private addresses"
    why: "Carrying private addresses across the Internet inside a tunnel is exactly what a VPN does."
```

## Where you'll see this

- `wan-reading-ipsec-ike`: the cryptography of IKE and ESP in plain words, before the IPsec labs.
- `wan-ipsec-site-to-site`: a policy-based IPsec tunnel between two sites with strongSwan.
- `wan-ipsec-route-based-bgp`: the same sites with a tunnel interface and BGP over it.
- `wan-ipsec-nat-traversal` and `wan-ipsec-rekey-dpd`: a home office behind Network Address Translation (NAT), and what keeps a tunnel healthy.
- `wan-wireguard-point-to-point`, `wan-wireguard-hub-allowed-ips`, `wan-wireguard-roaming`: WireGuard from one tunnel to a hub with a traveling laptop.
- `wan-dmvpn-mgre-nhrp`, `wan-dmvpn-ipsec-protection`, `wan-dmvpn-spoke-shortcuts`: hub and spoke with direct spoke-to-spoke tunnels.
- `wan-reading-sd-wan` and `wan-sd-wan-by-hand`, in the SD-WAN and SASE area: two WAN links per site and per-application steering.
- `wan-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- CERT Coordination Center, ["CA-1994-01: Ongoing Network Monitoring Attacks"](https://www.sei.cmu.edu/documents/517/1994_019_001_496252.pdf), 3 February 1994, in the 1994 CERT advisories collection (Carnegie Mellon University SEI): the rise in reports the week before, compromised service-provider systems, the first 128 keystrokes of FTP, telnet and rlogin sessions, tens of thousands of systems, the long-term advice against clear-text reusable passwords (Answer 2: a VPN over the Internet)
- B. Gleeson and others, [RFC 2764](https://www.rfc-editor.org/rfc/rfc2764.html), "A Framework for IP Based Virtual Private Networks", February 2000: leased lines, Frame Relay and ATM, partial meshes, and why companies turned to the Internet (§2.1); whom you trust for security (§2.1.2); bandwidth and delay guarantees (§2.1.3); why a VPN needs a tunnel (§2.1.4)
- E. Rosen and Y. Rekhter, [RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html), "BGP/MPLS VPNs", March 1999, and its successor [RFC 4364 §1.2 and §1.6](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.2), February 2006: the customer's router peers only with the provider's, and the service doesn't encrypt
- R. Atkinson, ["Security Architecture for the Internet Protocol"](https://www.rfc-editor.org/rfc/rfc1825.html), RFC 1825, August 1995: AH and ESP (§1.3), ESP tunnel mode between security gateways (§3.2.1, §3.2.2), "an encrypted IP tunnel among all the company's sites" (§5.1) (Answer 2: a VPN over the Internet)
- S. Kent and R. Atkinson, [RFC 2401](https://www.rfc-editor.org/rfc/rfc2401.html), "Security Architecture for the Internet Protocol", November 1998: obsoletes RFC 1825
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html): the private address ranges, including 10.0.0.0/8
- [RFC 2784 §2](https://www.rfc-editor.org/rfc/rfc2784.html#section-2): the 4-byte base GRE header, Checksum Present bit, Protocol Type
- S. Hanks, T. Li, D. Farinacci and P. Traina, [RFC 1701](https://www.rfc-editor.org/rfc/rfc1701.html), "Generic Routing Encapsulation (GRE)", October 1994: one general wrapper instead of one format per pair of protocols
- D. Farinacci and others, [RFC 2784 §1 and §5](https://www.rfc-editor.org/rfc/rfc2784.html#section-1), March 2000: GRE as deployed by multiple vendors, mutual encapsulation left open, and the fields of RFC 1701 that it dropped
- G. Dommety, [RFC 2890 §1 and §3](https://www.rfc-editor.org/rfc/rfc2890.html#section-3), "Key and Sequence Number Extensions to GRE", September 2000: the two optional fields, and the Key's lack of any security role
- S. Kent and K. Seo, [RFC 4301 §4.4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.4.1), December 2005: the ordered Security Policy Database that decides what happens to each packet
- V. Manral and S. Hanna, [RFC 7018 §2.2 and §3.2](https://www.rfc-editor.org/rfc/rfc7018.html#section-3.2), "Auto-Discovery VPN Problem Statement and Requirements", September 2013: the limits of a star and of a full mesh
- [RFC 2332](https://www.rfc-editor.org/rfc/rfc2332.html): NHRP; the Traffic Indication is described in the lab `wan-dmvpn-spoke-shortcuts` (draft-detienne-dmvpn)
- J. Luciani and others, [RFC 2332 §1 and §2.2](https://www.rfc-editor.org/rfc/rfc2332.html#section-1), "NBMA Next Hop Resolution Protocol (NHRP)", April 1998: networks without broadcast, and forwarding along the routed path while a resolution is pending
- Cisco Systems, [Dynamic Multipoint VPN](https://www.cisco.com/en/US/docs/ios-xml/ios/sec_conn_dmvpn/configuration/15-2mt/sec-conn-dmvpn-dmvpn.html), IOS 15.2M&T configuration guide, "Feature Information": the releases of DMVPN's phases 1 and 2
- F. Detienne, M. Kumar and M. Sullenberger, [Flexible Dynamic Mesh VPN](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn-01), Internet-Draft, December 2013 (expired): GRE, NHRP and IPsec combined, and the indication that starts a shortcut
- Jason A. Donenfeld, [WireGuard: Next Generation Kernel Network Tunnel](https://www.wireguard.com/papers/wireguard.pdf), Network and Distributed System Security Symposium (NDSS) 2017, revision of June 2020: the critique of IPsec, fixed algorithms and key distribution (§1), one AllowedIPs list (§3), silence (§5.1), code size (§7)
- [WireGuard whitepaper §2](https://www.wireguard.com/papers/wireguard.pdf): cryptokey routing on send and receive, endpoint updates (as cited in `wan-wireguard-hub-allowed-ips` and `wan-wireguard-roaming`)
- [RFC 4303 §2](https://www.rfc-editor.org/rfc/rfc4303.html#section-2): ESP header, padding to a 4-byte boundary, pad length and next header
- [RFC 4106 §3.1, §6](https://www.rfc-editor.org/rfc/rfc4106.html#section-3.1): 8-byte IV and 16-byte ICV for AES-GCM
- [RFC 3948 §2.1](https://www.rfc-editor.org/rfc/rfc3948.html#section-2.1): the 8-byte UDP header of NAT traversal
- [WireGuard protocol](https://www.wireguard.com/protocol/): the 16-byte data header and 16-byte tag
- [Linux drivers/net/wireguard/device.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/wireguard/device.c): default MTU = 1500 − (32 + UDP + IPv6 header)
- [iptables-extensions(8), TCPMSS](https://man7.org/linux/man-pages/man8/iptables-extensions.8.html): MSS clamping on SYN packets
- Amazon Web Services, [What is AWS Site-to-Site VPN?](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPC_VPN.html): IPsec VPN connections, with IKEv2 and NAT traversal among the features (Introduction)
- Microsoft, [What is Azure VPN Gateway?](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-about-vpngateways): a site-to-site connection is an IPsec/IKE VPN tunnel (Introduction)
- Google Cloud, [Cloud VPN overview](https://cloud.google.com/network-connectivity/docs/vpn/concepts/overview): Cloud VPN connects a peer network through an IPsec VPN connection (Introduction)
- Jason A. Donenfeld, ["WireGuard 1.0.0 for Linux 5.6 Released"](https://lists.zx2c4.com/pipermail/wireguard/2020-March/005206.html), WireGuard mailing list, March 2020, and the [WireGuard home page](https://www.wireguard.com/): built into the kernel since 5.6, and versions for Windows, macOS, BSD, iOS and Android (Introduction)
