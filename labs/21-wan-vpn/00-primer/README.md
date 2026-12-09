# WANs and VPNs: joining sites together

A Local Area Network (LAN) is the network inside one building: you own the cables, the switches
and the routers, and you can run a cable wherever you like. The moment a company has a second
building, a shop in another town or people working from home, that stops being true. Nobody lets
you dig a trench across the city. The network that joins sites over distances you cannot cable
yourself is a **Wide Area Network (WAN)**, and almost every WAN is rented from somebody who
already owns the long cables: a telephone company, a cable company or an Internet Service Provider
(ISP), all called **carriers** in this module.

This module is about the two ways to rent that reach and about the tools that make the cheaper way
safe: **Virtual Private Networks (VPNs)**. It is the lesson to read first; the labs then build each
idea on real Linux and FRRouting (FRR) routers.

## What a WAN has to do

Think of a company with a head office, its headquarters (HQ), and one branch. Staff at the branch use a file server,
a phone system and a stock database that all live at HQ. Whatever joins the two sites has to:

- **Carry the company's own addresses.** The branch uses 10.2.0.0/24 and HQ uses 10.1.0.0/24.
  These are private addresses (RFC 1918, a Request for Comments, the Internet's standards
  documents): the public Internet will not route them. The WAN must deliver a packet whose
  destination address is 10.1.0.10 even though no Internet router knows that address.
- **Keep the traffic private.** Payroll files must not be readable by whoever runs the cables in
  between.
- **Be there.** If the WAN is down, the branch cannot sell anything. Most businesses buy two WAN
  links per site for this reason.
- **Be fast enough for each kind of traffic.** A phone call needs low delay and almost no loss but
  little bandwidth; a nightly backup needs bandwidth but does not care about a 200 ms delay.

There are two families of answer.

## Answer 1: a private WAN from a carrier

The carrier builds the privacy in. The oldest form is a **leased line**: a fixed circuit between
two of your buildings that nobody else's traffic shares. Leased lines are simple and predictable
but priced by distance and capacity, and you need one per pair of sites.

Most private WANs today are a **Multiprotocol Label Switching (MPLS) VPN** service, often just
called "an MPLS". You give the carrier one link per site, and the carrier's network keeps your
traffic separate from every other customer's (module 12's MPLS labs show how, with labels and
per-customer routing tables). To you it looks like one big router joining all your sites. The
carrier sells it with a **Service Level Agreement (SLA)**: a written promise such as "99.99%
available, under 30 ms between any two sites, under 0.1% loss", with money back if they miss it.

What you pay for is the promise. A private WAN link usually costs several times what broadband of
the same speed costs, takes weeks to install, and still gives no encryption: "private" means
separated from other customers inside the carrier, not encrypted. Many companies add encryption
on top for that reason.

## Answer 2: a VPN over the Internet

The Internet already reaches every building, and broadband is cheap and quick to install. What it
lacks is everything in the list above: it will not carry private addresses, anyone on the path
can read your packets, and nobody promises delay or loss.

A **VPN** fixes the first two. Each site's router takes a packet from the LAN, encrypts it, and
puts it inside a new packet addressed from its own public address to the other site's public
address. The Internet sees only two public addresses talking; the private addresses and the data
travel inside, unreadable. At the far end the router checks the packet has not been changed,
decrypts it and forwards the original packet onto its LAN.

That "packet inside a packet" is a **tunnel**, and it is the most important idea in this module.

## Underlay, overlay and tunnels

Two networks are stacked when you run a tunnel:

- The **underlay** is the network that really moves the bytes: the Internet, or the carrier's
  network. It knows only the outer addresses, the sites' public addresses.
- The **overlay** is the network you build on top: the tunnels and the private addresses inside
  them. Your routing protocols, the Border Gateway Protocol (BGP) or Open Shortest Path First (OSPF), run here and see the tunnel as if it were a cable.

```mermaid
flowchart LR
  pc1["pc1 · 10.1.0.10"] --> hq["hq · public 198.51.100.2"]
  hq -- "underlay: outer header<br/>198.51.100.2 → 203.0.113.2" --> isp(("Internet"))
  isp --> branch["branch · public 203.0.113.2"]
  branch --> pc2["pc2 · 10.2.0.10"]
  hq == "overlay: tunnel carries<br/>10.1.0.10 → 10.2.0.10" ==> branch
```

Every tunnel adds bytes to every packet. A ping that was 84 bytes on the LAN leaves `hq` with a
new outer Internet Protocol (IP) header (20 bytes), maybe a User Datagram Protocol (UDP) header (8 bytes), the tunnel's own header and, when
encrypted, an integrity tag. Those extra bytes are why a 1500-byte packet from a PC sometimes
cannot fit through a tunnel, and why VPN routers lower the Maximum Transmission Unit (MTU) or
the Transmission Control Protocol (TCP) Maximum Segment Size (MSS) of what goes through them. The labs count those bytes on real
captures.

<details class="deeper"><summary>Going deeper: how many bytes each tunnel costs</summary>

Each tunnel type adds its own headers to every packet. For an IPv4 underlay, roughly:

| Tunnel | Added headers | Overhead |
|---|---|---|
| Generic Routing Encapsulation (GRE) | outer IPv4 (20) + GRE (4) | 24 bytes |
| IPsec Encapsulating Security Payload (ESP), tunnel mode, AES-GCM | outer IPv4 (20) + ESP header (8) + initialisation vector (8) + padding (0–3) + trailer (2) + integrity tag (16) | about 54–57 bytes |
| the same behind Network Address Translation (NAT traversal) | + UDP (8) | about 62–65 bytes |
| GRE inside IPsec (transport mode) | GRE (4) + ESP fields as above, one outer IPv4 | about 58–61 bytes |
| WireGuard | outer IPv4 (20) + UDP (8) + WireGuard header (16) + tag (16) | 60 bytes |

So a 1500-byte LAN packet becomes about 1560 bytes, too big for a 1500-byte Internet link. Either the router fragments it, if the packet allows it, or the packet is dropped with an Internet Control Message Protocol (ICMP) "too big" message, or the tunnel's MTU is set lower in advance. The Linux WireGuard driver sets its default interface MTU of 1420 from this sum for the larger, IPv6, underlay header (40 + 8 + 32 = 80 bytes, 1500 − 80 = 1420). For TCP, routers also **clamp the MSS**: they rewrite the maximum segment size option in each connection's opening packets so that hosts never send segments that won't fit (on Linux, the iptables `TCPMSS` target).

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
| **IPsec** (IP security) with IKEv2 | The standard: the Internet Key Exchange version 2 (IKEv2) proves who each side is and agrees keys; Encapsulating Security Payload (ESP) encrypts each packet | Site-to-site between any two vendors; what every firewall and cloud provider speaks | `wan-ipsec-*` |
| **WireGuard** | A small, modern tunnel in the Linux kernel: one fixed set of algorithms, keys configured like Secure Shell (SSH) keys | Remote workers, Linux-to-Linux links, simple site-to-site | `wan-wireguard-*` |
| **GRE + NHRP + IPsec** ("DMVPN-style") | Generic Routing Encapsulation (GRE) tunnels from every branch to a hub, the Next Hop Resolution Protocol (NHRP) to find other branches, IPsec to encrypt it | Many branches that also need to talk to each other directly | `wan-dmvpn-*` |
| **SD-WAN** | Software-Defined Wide Area Network: several WAN links per site, tunnels over each, and software that picks a link per application | Branches with two or more links of different quality | `wan-reading-sd-wan`, `wan-sd-wan-by-hand` |

### Three ways to wrap a packet

The families differ in what the wrapper does, and the difference decides where each one fits.

**GRE: a wrapper, nothing more.** Generic Routing Encapsulation (GRE, RFC 2784) puts a 4-byte
header between the outer IP header and the original packet. Its only real job is the *Protocol
Type* field, which says what is inside (0x0800 for IPv4), so GRE can carry IPv4, IPv6 or routing-protocol
hellos sent to multicast addresses, and it gives the router an interface to run a routing protocol over. It encrypts
nothing: a GRE packet on the Internet is as readable as the original. That is why DMVPN-style
designs run GRE *inside* IPsec: GRE gives an interface that carries routing protocols, IPsec
gives the privacy.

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

**IPsec: encryption with a negotiation.** IPsec adds the Encapsulating Security Payload (ESP)
header and an integrity tag, and before any packet flows the two routers run the Internet Key
Exchange (IKE) to prove who they are and agree keys. It is heavyweight, but it is a standard every
vendor implements, which is why it is the default between two companies or a company and a cloud.

**WireGuard: encryption with fixed choices.** WireGuard has one set of algorithms and no
negotiation. Each peer is a public key plus a list of *AllowedIPs*, and that list does two jobs
(the WireGuard paper calls it **cryptokey routing**): on the way out, the destination address picks
which peer's key encrypts the packet; on the way in, a packet that decrypts with a peer's key is
accepted only if its inner source address is in that peer's list. Its peer's address on the
Internet is simply where the last authenticated packet came from, so a laptop can change networks
without the tunnel noticing.

### Policy-based or route-based?

You will meet two ways to decide which packets enter a tunnel. In a **policy-based** VPN the
tunnel carries a list ("10.1.0.0/24 to 10.2.0.0/24") and any packet that matches is encrypted,
whatever the routing table says. In a **route-based** VPN the tunnel is an interface, and a route
pointing into that interface sends packets through it. Route-based is what you want whenever a
routing protocol runs over the tunnel, because routing protocols need an interface to talk out
of. Lab `wan-ipsec-site-to-site` builds the first kind and `wan-ipsec-route-based-bgp` the second.

### Hub and spoke, or full mesh?

With three sites you can afford a tunnel between every pair. A full mesh of *n* sites needs
*n* × (*n* − 1) ÷ 2 tunnels: 3 for three sites, 45 for ten, and with 300 you cannot configure
44,850 tunnels by hand. The usual design is **hub and spoke**: every branch (spoke) has one tunnel to HQ
(the hub), and branch-to-branch traffic goes through the hub. That doubles the distance for a
phone call between two branches, so DMVPN-style designs let two spokes build a direct tunnel on
demand and remove it when the call ends. The `wan-dmvpn-*` labs build exactly that.

The trick that makes on-demand tunnels work is the Next Hop Resolution Protocol (NHRP, RFC 2332):
the hub knows every spoke's public address, because each spoke registers it, and it can tell one
spoke where another is. Step through the `wan-dmvpn-spoke-shortcuts` version:

```show
title: From hub and spoke to a direct shortcut
text: Step through pc2's traffic to pc3 moving off the hub once the spokes learn about each other.
simplifies: The Internet is one router and IPsec is shown as one step; in the lab the spoke-to-spoke IKE exchange runs before the Resolution Reply can be sent.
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
  - caption: spoke2 answers spoke1 directly, "10.3.0.0/24 is at 192.0.2.2", over a new IPsec tunnel between the two spokes.
    send:
      - {path: [spoke2, isp, spoke1], label: Resolution Reply, color: "#2b8a3e"}
    ports: {spoke1:isp: {text: + direct to spoke2, tone: ok}, spoke2:isp: {text: + direct to spoke1, tone: ok}}
  - caption: From now on pc2's packets cross the Internet once, spoke to spoke. The hub is out of the path.
    send:
      - {path: [spoke1, isp, spoke2], label: "10.2.0.10 → 10.3.0.10", color: "#e8590c"}
```

## Many links per site: where SD-WAN comes in

Once a site has a VPN, it can have more than one WAN link of different kinds: an expensive private
WAN with an SLA, plus cheap broadband, plus a 4G or 5G router for emergencies. The obvious waste is
to leave the broadband idle until the private WAN fails. SD-WAN products use every link at once and
choose per application: voice on whichever link has the lowest delay right now, backups on the
cheap one. They measure every link continuously and move traffic when a link gets worse, not just
when it goes down. The reading `wan-reading-sd-wan` explains how products do that, and lab
`wan-sd-wan-by-hand` builds the same idea from parts you already know.

## Security lens

A VPN protects packets *between* the sites, not the sites themselves. Three things matter more in
practice than which cipher is used:

- **Who can connect.** A tunnel is only as strong as its authentication. A short shared password
  (a Pre-Shared Key, PSK) copied to fifty routers is a weak point; certificates or per-peer keys are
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
public ones, `198.51.100.2` (`hq`) and `203.0.113.2` (`branch`); the private `10.x` addresses
and the ping itself are inside the encrypted ESP payload. The 84-byte ping became 140 bytes, the
price of the tunnel on every packet. The reply comes back the same way with the branch's own Security Parameter Index (SPI).

## Check your understanding

1. A branch router sends a packet whose source address is 10.2.0.10 and destination address is
   10.1.0.10 straight onto the Internet, without a tunnel. What happens?

   <details class="deeper"><summary>Answer</summary>

   The ISP drops it, or it never gets far: 10.0.0.0/8 is private (RFC 1918) address space, which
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
- `wan-wireguard-point-to-point`, `wan-wireguard-hub-allowed-ips`, `wan-wireguard-roaming`: WireGuard from one tunnel to a hub with a travelling laptop.
- `wan-dmvpn-mgre-nhrp`, `wan-dmvpn-ipsec-protection`, `wan-dmvpn-spoke-shortcuts`: hub and spoke with direct spoke-to-spoke tunnels.
- `wan-reading-sd-wan` and `wan-sd-wan-by-hand`: two WAN links per site and per-application steering.
- `wan-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 2784 §2](https://www.rfc-editor.org/rfc/rfc2784#section-2): the 4-byte base GRE header, Checksum Present bit, Protocol Type
- [RFC 2332](https://www.rfc-editor.org/rfc/rfc2332): NHRP; the Traffic Indication is described in the lab `wan-dmvpn-spoke-shortcuts` (draft-detienne-dmvpn)
- [WireGuard whitepaper §2](https://www.wireguard.com/papers/wireguard.pdf): cryptokey routing on send and receive, endpoint updates (as cited in `wan-wireguard-hub-allowed-ips` and `wan-wireguard-roaming`)
- [RFC 4303 §2](https://www.rfc-editor.org/rfc/rfc4303#section-2): ESP header, padding to a 4-byte boundary, pad length and next header
- [RFC 4106 §3.1, §6](https://www.rfc-editor.org/rfc/rfc4106#section-3.1): 8-byte IV and 16-byte ICV for AES-GCM
- [RFC 3948 §2.1](https://www.rfc-editor.org/rfc/rfc3948#section-2.1): the 8-byte UDP header of NAT traversal
- [WireGuard protocol](https://www.wireguard.com/protocol/): the 16-byte data header and 16-byte tag
- [Linux drivers/net/wireguard/device.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/wireguard/device.c): default MTU = 1500 − (32 + UDP + IPv6 header)
- [iptables-extensions(8), TCPMSS](https://man7.org/linux/man-pages/man8/iptables-extensions.8.html): MSS clamping on SYN packets
