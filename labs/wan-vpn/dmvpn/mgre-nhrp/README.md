# Multipoint GRE and NHRP registration

## Introduction

**The design this series builds.** A company with a hundred branches can't configure a tunnel for every pair of sites. Dynamic Multipoint Virtual Private Network (DMVPN), Cisco's name for the design, gives every router one tunnel interface
instead. Three pieces make it work: multipoint Generic Routing Encapsulation (GRE), one interface that reaches
every site; the Next Hop Resolution Protocol (NHRP), which finds where each router lives on the Internet; and
Internet Protocol security (IPsec), which encrypts it all.

**Where it came from.** The module's first lesson, `wan-primer`, tells how Virtual Private Networks (VPNs) came
about and where GRE, NHRP and DMVPN first appeared.

**NHRP.** NHRP is older than its use here. In the 1990s, wide-area networks such as X.25, Switched Multimegabit Data Service (SMDS) and Asynchronous Transfer Mode (ATM) connected many routers but offered no usable broadcast. The Address Resolution Protocol (ARP) can only find neighbors inside one IP subnet, so traffic between two subnets of the same ATM network took extra router hops, although a direct circuit was possible. A first answer was the Non-Broadcast Multi-Access (NBMA) Address Resolution Protocol, by Juha Heinanen and Ramesh Govindan ([Request for Comments (RFC) 1735](https://www.rfc-editor.org/rfc/rfc1735.html), December 1994). NHRP followed as a standard in April 1998, and credits the same two for its original draft. Its stated purpose is to remove those extra hops ([RFC 2332 §1](https://www.rfc-editor.org/rfc/rfc2332.html#section-1)).

Put "the Internet" where "the ATM network" stood, and you have this lab.

**DMVPN and the standards.** In 2013 an Internet Engineering Task Force (IETF) problem statement on large VPNs named the high load on the hub, and on the links to it, as one of the problems ([RFC 7018 §3.2](https://www.rfc-editor.org/rfc/rfc7018.html#section-3.2)). The DMVPN draft was one answer to that document, and compares itself with its requirements one by one ([DMVPN draft §8](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-8)). It expired without becoming a standard, so DMVPN is a vendor design and not an IETF one.

**FRR's daemon.** The NHRP daemon of FRRouting (FRR) carries Timo Teräs's copyright from 2014 and 2015 ([FRR nhrp_main.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_main.c)), and its design notes state the aim: to work with Cisco's DMVPN ([README.nhrpd](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/README.nhrpd)).

**Where this lab fits.** This is the first of three labs in the DMVPN series of the Wide Area Network (WAN) and
VPNs module. Here the spokes register with the hub and the Border Gateway Protocol (BGP) runs over the overlay.
Next, `ipsec-protection` encrypts the overlay, and `spoke-shortcuts` lets two spokes talk directly.

## Before you start

- `routing-tunnels`: Generic Routing Encapsulation (GRE), one packet wrapped inside another. You should know the overlay (the tunnel's own network), the underlay that carries it, the outer and inner headers, and why the extra header shrinks the usable packet size.
- `wan-ipsec-route-based-bgp`: Border Gateway Protocol (BGP) over a tunnel: neighbors, advertised prefixes and next hops inside the tunnel.

## Scenario

A company has a head office, its headquarters (HQ), and two branches today. It plans for two hundred. A separate tunnel interface for every pair of sites would mean almost 20,000 tunnels.

This series builds the design that big enterprise networks use instead. Cisco calls it Dynamic Multipoint Virtual Private Network (DMVPN). Here you build it from open-source parts:

- one multipoint GRE interface on each router;
- the Next Hop Resolution Protocol (NHRP), to find out where each router lives on the Internet.

In this first lab the spokes register with the hub, and BGP runs over the overlay.

| Node | Local Area Network (LAN) | Internet address | Overlay `gre1` |
|---|---|---|---|
| `hub` | `10.1.0.0/24` (`pc1`) | `198.51.100.2` | `10.255.0.1/32` |
| `spoke1` | `10.2.0.0/24` (`pc2`) | `203.0.113.2` | `10.255.0.2/32` |
| `spoke2` | `10.3.0.0/24` (`pc3`) | `192.0.2.2` | `10.255.0.3/32` |

`isp` routes only the public addresses. `gre1` already exists on every router, with GRE key 42. The NHRP daemon of FRRouting (FRR), `nhrpd`, is running.

## Concepts for this lab

### Two address spaces

Every overlay has two kinds of address, and NHRP exists to connect them:

- the **protocol address**: the router's address *inside* the overlay (`10.255.0.2`), the one routing protocols and next hops use;
- the **Non-Broadcast Multi-Access (NBMA) address**: the router's address on the network the overlay runs over, here its public Internet address (`203.0.113.2`).

"Non-broadcast multi-access" means many routers can reach each other, but there's no broadcast. Nobody can ask "who has 10.255.0.3?" the way the Address Resolution Protocol (ARP) does on Ethernet.

On a LAN, ARP maps an Internet Protocol (IP) address to a Media Access Control (MAC) address. NHRP, defined in Request for Comments (RFC) 2332, plays the same role across the Internet. It maps a protocol address to an NBMA address, by asking a server instead of broadcasting.

NHRP was made for wide-area networks that connected many routers but offered no usable broadcast (see the Introduction). The Internet looks the same from here: every router can reach every other, and nobody can broadcast.

The price of a server is that somebody has to run it and trust it. ARP has no single point of failure. An overlay whose directory is down can't learn new addresses.

### Multipoint GRE

A point-to-point GRE tunnel has a fixed remote address, so to reach ten sites you need ten interfaces. A **multipoint GRE (mGRE)** interface has no remote address at all:

```text
ip link add gre1 type gre key 42 ttl 64 dev eth2
```

So each packet sent into `gre1` needs to be told its outer destination. The kernel treats `gre1` like an Ethernet segment with its own "ARP". A neighbor entry maps the overlay next hop (`10.255.0.1`) to an NBMA address (`198.51.100.2`), and `nhrpd` fills in those entries. The GRE key (42) marks packets as belonging to this overlay, so one router could run several overlays.

Why GRE as the wrapper? RFC 1701 introduced it in October 1994 to stop a flood of special cases. Every pair "protocol X carried over protocol Y" had its own specification, so the number of specifications grew with the square of the number of protocols. GRE is one simple header for all of them. The authors admit the trade: a wrapper made for one pair may fit that pair better ([RFC 1701](https://www.rfc-editor.org/rfc/rfc1701.html)).

What one multipoint interface buys is configuration that doesn't grow. The hub has the same few lines for two branches or two hundred, and one interface for the routing protocol.

What it costs is a new dependency. A point-to-point tunnel knows its far end from its own configuration. Here, a missing neighbor entry means that the packet has nowhere to go, even with a perfect routing table. So troubleshooting has one more question: is the route right, and is the mapping for its next hop right?

<details class="deeper"><summary>Going deeper: the GRE header with a key</summary>

GRE (RFC 2784, with the key and sequence extensions of RFC 2890) puts a small header between the outer IP header and the inner packet:

| Field | Size | In this overlay |
|---|---|---|
| Flags: C (checksum present), K (key present), S (sequence present) | 4 bits + reserved | K = 1, C = S = 0 |
| Version | 3 bits | 0 |
| Protocol Type | 16 bits | the payload's EtherType: `0x0800` for IPv4; FRR's `nhrpd` uses `0x2001` for NHRP |
| Key | 32 bits, present when K = 1 | `42` |

So each packet in `gre1` costs 20 bytes of outer IPv4 plus 8 bytes of GRE: 28 bytes. A full 1,500-byte inner packet no longer fits in a 1,500-byte Internet path. That is why DMVPN designs lower the tunnel's Maximum Transmission Unit (MTU) and clamp the Transmission Control Protocol (TCP) maximum segment size (see the overhead fold in `wan-primer`).

RFC 2890 describes the key as identifying "an individual traffic flow within a tunnel"; here it labels every packet as belonging to this overlay.

Don't read the key as protection: it travels in the clear, so anyone who can see one packet knows it.

**The GRE key.** The key has an odd history. RFC 1701 had it in 1994 and even said the receiver could use it to authenticate the source. RFC 2784, which in March 2000 described the parts of GRE that several vendors had in common, dropped both the key and the sequence number ([RFC 2784 §1 and §5](https://www.rfc-editor.org/rfc/rfc2784.html#section-5)). Six months later RFC 2890 brought them back as optional fields, with the bits in the same place. It describes the key as a way to identify an individual traffic flow within a tunnel ([RFC 2890 §1](https://www.rfc-editor.org/rfc/rfc2890.html#section-1)).

</details>

```figure
type: stack
title: pc2's packet to pc1, as it leaves spoke1 on the Internet
layers:
  - {name: Outer IPv4, bytes: 20, note: "203.0.113.2 → 198.51.100.2, protocol 47"}
  - {name: GRE, bytes: 8, note: "key 42, protocol 0x0800", highlight: true}
  - {name: Inner IPv4, bytes: 20, note: "10.2.0.10 → 10.1.0.10"}
  - {name: ICMP echo, bytes: 64}
```

### Registration: the hub as the directory

One router, the **Next Hop Server (NHS)**, is the directory. Every **Next Hop Client (NHC)**, here a spoke, knows the NHS's NBMA address from its configuration. It sends the NHS an NHRP **Registration Request**: "protocol address 10.255.0.2 lives at NBMA 203.0.113.2". The hub stores the mapping in its **NHRP cache** and answers with a Registration Reply.

Registrations have a hold time (the RFC says holding time) and are refreshed. So a spoke that changes its Internet address re-registers, and the hub learns the new one.

Registration solves an awkward fact: branches often have Internet addresses that change, and the hub can't be edited each time. So only one address in the whole design is fixed, the hub's. Everything else is reported by the party that knows it. The draft that describes DMVPN, written by three Cisco engineers, counts this as a requirement met: a new spoke needs no change on the hub or on other spokes ([DMVPN draft §8.1](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-8.1)).

The refresh is a trade between traffic and stale data. RFC 2332 recommends registering again every third of the holding time, so that one or two lost messages do no harm ([RFC 2332 §5.2.3](https://www.rfc-editor.org/rfc/rfc2332.html#section-5.2.3)). A long holding time keeps the hub quiet. A short one makes it forget a dead spoke sooner. Until then, traffic for that spoke is sent to an address where nobody answers ([RFC 2332 §6.2.2](https://www.rfc-editor.org/rfc/rfc2332.html#section-6.2.2)).

```mermaid
sequenceDiagram
  participant spoke1
  participant hub
  spoke1->>hub: Registration Request: 10.255.0.2 is at 203.0.113.2
  Note over hub: NHRP cache: 10.255.0.2 → 203.0.113.2 (dynamic)
  hub->>spoke1: Registration Reply: OK, hold time 7200 s
  Note over spoke1: NHRP cache: 10.255.0.1 → 198.51.100.2 (nhs)
```

Three commands set this up on a spoke:

- `ip nhrp nhs dynamic nbma 198.51.100.2`: "my NHS is at that NBMA address; learn its protocol address from the reply".
- `ip nhrp registration no-unique`: lets a spoke re-register from a new address without the hub refusing it as a conflict.
- `ip nhrp network-id 1`: names the overlay locally.

The network ID never leaves the router, so two routers with different IDs still talk ([FRR NHRP documentation](https://docs.frrouting.org/en/latest/nhrpd.html)). The GRE key, by contrast, is carried in every packet, so the two ends have to agree on it (the lesson's own reasoning).

<details class="deeper"><summary>Going deeper: what an NHRP message carries</summary>

NHRP doesn't run over IP or the User Datagram Protocol (UDP) here. DMVPN carries NHRP **inside GRE** as its own protocol (draft-detienne-dmvpn §3; FRR's `nhrpd` uses GRE Protocol Type `0x2001`). It travels straight between the NBMA addresses, so a registration needs no overlay route to exist yet. Every message has three parts (RFC 2332 §5):

1. **Fixed header** (20 bytes, §5.1): address family of the NBMA network, protocol type of the overlay, hop count (how many NHSs the packet may cross), total size, checksum, offset to extensions, version, packet type, and the type and length of the source NBMA address.
2. **Mandatory part**: source NBMA address, source and destination protocol addresses, a request ID that matches replies to requests, and flags. In a Registration Request the `U` (unique) flag says "refuse anyone else who claims this protocol address later"; `ip nhrp registration no-unique` clears it.
3. **Client Information Entries** (`CIE`s): one per mapping, each with a code (success or an error), prefix length, MTU, holding time and the client's NBMA and protocol addresses.

| Type | Name | Used in this series |
|---|---|---|
| 1 / 2 | Resolution Request / Reply | `wan-dmvpn-spoke-shortcuts` |
| 3 / 4 | Registration Request / Reply | this lab |
| 5 / 6 | Purge Request / Reply | removing a stale mapping |
| 7 | Error Indication | a request that failed |
| 8 | Traffic Indication | not in RFC 2332: defined in draft-detienne-dmvpn §5.1 (experimental) and implemented by FRR's `nhrpd`; the hub uses it to tell a spoke a direct path is possible |

**Hold time and refresh.** Each client information entry carries a holding time, the number of seconds the mapping may be used (§5.2.0.1). FRR's default is 7,200 s (`NHRPD_DEFAULT_HOLDTIME`; set with `ip nhrp holdtime`). FRR sends registrations every third of the holdtime. A spoke that disappears without re-registering stays in the hub's cache until its holding time runs out.

**What happens when registration fails.** FRR's daemon asks again after 2 seconds and doubles the wait each time, up to about a minute. Then it closes the Internet Protocol Security (IPsec) connection, if there is one, and starts over at 2 seconds ([FRR nhrp_nhs.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_nhs.c)). So a spoke comes back by itself after a hub outage, though not always at once.

**A nuance on the unique flag.** RFC 2332 makes the server refuse a second registration for a unique address with an error code ([RFC 2332 §5.2.3](https://www.rfc-editor.org/rfc/rfc2332.html#section-5.2.3)). FRR's current documentation describes the same refusal. The 10.4 source has no such check in the hub's registration code ([FRR nhrp_peer.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_peer.c)). The spoke setting still matters if the hub is another vendor's router.

</details>

### Routing over the overlay

Registration tells routers where peers are. It doesn't tell them which LANs are behind them: that is a routing protocol's job. This lab uses internal BGP (iBGP), all in Autonomous System (AS) 65000:

- the hub accepts sessions from any address in `10.255.0.0/24` (`bgp listen range`, dynamic neighbors), so adding a branch needs no change on the hub;
  - there is a ceiling: FRR accepts 100 dynamic neighbors unless you raise the limit, so a hub for two hundred branches needs that one line once ([FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html));
- each spoke advertises its LAN;
- the hub advertises one **summary**, `10.0.0.0/8`, instead of every branch's prefix (`aggregate-address ... summary-only`).

Spokes don't need to know each branch: everything goes to the hub. The third lab, `wan-dmvpn-spoke-shortcuts`, teaches the hub to send them a shortcut.

Splitting the work this way is a choice, not a necessity. A routing protocol copes with many prefixes per site, and with prefixes that move, without any change to NHRP or IPsec. The DMVPN draft lists that among the advantages of its design ([DMVPN draft §1](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-1)). FRR's documentation is blunt about the division of labor: the NHRP daemon doesn't route prefixes itself, so you have to run a routing protocol ([FRR NHRP documentation](https://docs.frrouting.org/en/latest/nhrpd.html)).

The summary also avoids a trap of iBGP. A router must not pass a route it learned from one internal neighbor on to another ([RFC 4271 §9.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2)). So without a route reflector (a router that is allowed to pass such routes on), the hub couldn't hand branch 2's prefix to branch 1. The summary is different: the hub creates it itself, so it may send it to everyone.

What does the summary hide? If branch 2 goes down, branch 1 still has a route to it, through the hub. The packets travel to headquarters before anybody finds out. You trade precise knowledge at the edge for small, calm routing tables.

## Part 1: register the spokes

In this Part each spoke tells the hub where it is on the Internet. Step through the two registrations that build the hub's directory:

```show
title: Spokes register with the hub
text: Simulated. Each spoke tells the hub its overlay and Internet addresses; the hub builds its directory.
start:
  ports:
    hub:eth2: {text: "NHS · cache empty", tone: muted}
simulate:
  - caption: spoke1 knows only the hub's Internet address. It sends a Registration Request inside GRE to 198.51.100.2.
    send:
      - {path: [spoke1, isp, hub], label: "Reg Req 10.255.0.2", color: "#1c7ed6", pdu: {proto: "NHRP Registration Req", Src protocol: "10.255.0.2", Src NBMA: "203.0.113.2", Dst protocol: "10.255.0.1", GRE key: "42"}}
  - caption: The hub records 10.255.0.2 → 203.0.113.2 and replies.
    send:
      - {path: [hub, isp, spoke1], label: "Reg Reply", color: "#1c7ed6"}
    ports:
      hub:eth2: {text: "NHS · 1 spoke", tone: info}
  - caption: spoke2 does the same from 192.0.2.2.
    send:
      - {path: [spoke2, isp, hub], label: "Reg Req 10.255.0.3", color: "#1c7ed6", pdu: {proto: "NHRP Registration Req", Src protocol: "10.255.0.3", Src NBMA: "192.0.2.2", Dst protocol: "10.255.0.1", GRE key: "42"}}
      - {path: [hub, isp, spoke2], label: "Reg Reply", color: "#1c7ed6", at: 1.6}
    ports:
      hub:eth2: {text: "NHS · 2 spokes", tone: ok}
```

```show
title: The hub's NHRP cache fills
text: hub's show ip nhrp cache, one registration at a time, ending as Task 1 prints it.
simplifies: The Iface column (always gre1) is left out and the columns get plain names (the command prints Protocol, NBMA and Claimed NBMA); the spokes are drawn in the order they appear in Task 1, which typed spoke1 first.
scene:
  type: table
  from: "wan-dmvpn-mgre-nhrp, show ip nhrp cache on hub (Task 1)"
tables:
  "hub: who is where (NHRP cache)":
    columns: [tunnel address, Type, Internet address, claimed address, Flags]
    rows:
      - [10.255.0.1, local, 198.51.100.2, 198.51.100.2, "-"]
simulate:
  - caption: Before any spoke is told about the hub, its cache holds only its own tunnel (overlay) address and its Internet address, which NHRP calls the NBMA address.
    mark: {"hub: who is where (NHRP cache)": {10.255.0.1: info}}
  - caption: spoke1 registers. The hub adds a dynamic entry mapping 10.255.0.2 to the address the request came from.
    tables: {"hub: who is where (NHRP cache)": {set: [[10.255.0.2, dynamic, 203.0.113.2, 203.0.113.2, TA]]}}
    mark: {"hub: who is where (NHRP cache)": {10.255.0.1: null, 10.255.0.2: ok}}
  - caption: spoke2 registers from 192.0.2.2. The Internet address the packet came from (NBMA) and the one the spoke claimed (Claimed NBMA) agree, because neither spoke is behind a NAT.
    tables: {"hub: who is where (NHRP cache)": {set: [[10.255.0.3, dynamic, 192.0.2.2, 192.0.2.2, TA]]}}
    mark: {"hub: who is where (NHRP cache)": {10.255.0.2: null, 10.255.0.3: {Internet address: ok, claimed address: ok}}}
```

**Predict.** After both spokes register, will `spoke1`'s NHRP cache contain an entry for `spoke2`?

**Task 1.** On each spoke, name the hub as its Next Hop Server. On `spoke1`:

```on:spoke1
configure terminal
interface gre1
 ip nhrp nhs dynamic nbma 198.51.100.2
end
```

```vendors
ios-xe:
  cmd: |
    interface Tunnel0
     ip nhrp nhs dynamic nbma 198.51.100.2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipaddr/command/ipaddr-cr-book/ipaddr-i4.html
```

The same on `spoke2`:

```on:spoke2
configure terminal
interface gre1
 ip nhrp nhs dynamic nbma 198.51.100.2
end
```

```on:hub
show ip nhrp cache
```

```vendors
ios-xe:
  cmd: show ip nhrp
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_nhrp-switch-enhancemts-dmvpn-0.html
```

```text
Iface    Type     Protocol                 NBMA                     Claimed NBMA             Flags  Identity
gre1     local    10.255.0.1               198.51.100.2             198.51.100.2                    -
gre1     dynamic  10.255.0.3               192.0.2.2                192.0.2.2                 TA
gre1     dynamic  10.255.0.2               203.0.113.2              203.0.113.2               TA
```

```on:spoke1
show ip nhrp nhs
show ip nhrp cache
```

```text
Iface    FQDN                     NBMA             Protocol
gre1     198.51.100.2             198.51.100.2     10.255.0.1
Iface    Type     Protocol                 NBMA                     Claimed NBMA             Flags  Identity
gre1     nhs      10.255.0.1               198.51.100.2             198.51.100.2              TA
gre1     local    10.255.0.2               203.0.113.2              203.0.113.2                     -
```

### What happened

Each spoke registered its `local` mapping with the hub, so the hub now has a `dynamic` entry per spoke. `Claimed NBMA` is the address the spoke said it had; `NBMA` is the address the packet came from. They differ when a spoke sits behind a Network Address Translation (NAT) router, and the hub then uses the real one.

The spokes learned only the hub (`nhs` entry); `spoke1` knows nothing about `spoke2`. The directory is on the hub, which is why this is hub-and-spoke.

```quiz
question: "What does an entry 10.255.0.2 → 203.0.113.2 in the hub's NHRP cache let the hub do?"
choices:
  - text: "Send a packet whose overlay next hop is 10.255.0.2 inside GRE to the Internet address 203.0.113.2"
    correct: true
    why: "That is NHRP's whole job: the overlay-to-NBMA mapping the multipoint GRE interface needs for each packet."
  - text: "Know which LAN prefixes sit behind spoke1"
    why: "NHRP maps one overlay address to one Internet address; the LANs behind spoke1 come from BGP."
  - text: "Encrypt traffic to spoke1"
    why: "Nothing is encrypted yet; GRE is plain encapsulation until Internet Protocol Security (IPsec) is added in the next lab."
```

## Part 2: route over the overlay

In this Part BGP runs over the overlay, so each router learns which LANs sit behind which overlay address.

**Predict.** With the hub advertising only `10.0.0.0/8` to the spokes, which path will a packet from `pc2` to `pc3` take, and how many hops will traceroute show?

**Task 2.** Run iBGP over the overlay. On the `hub`, accept any spoke in `10.255.0.0/24` and advertise the HQ LAN plus a summary:

```on:hub
configure terminal
router bgp 65000
 bgp router-id 10.1.0.1
 neighbor SPOKES peer-group
 neighbor SPOKES remote-as 65000
 neighbor SPOKES description DMVPN spokes, any address in the overlay
 bgp listen range 10.255.0.0/24 peer-group SPOKES
 address-family ipv4 unicast
  network 10.1.0.0/24
  aggregate-address 10.0.0.0/8 summary-only
 exit-address-family
end
```

On `spoke1` (and on `spoke2` with router ID `10.3.0.1` and `network 10.3.0.0/24`):

```on:spoke1
configure terminal
router bgp 65000
 bgp router-id 10.2.0.1
 neighbor 10.255.0.1 remote-as 65000
 neighbor 10.255.0.1 description the hub, over gre1
 address-family ipv4 unicast
  network 10.2.0.0/24
 exit-address-family
end
```

```on:spoke2
configure terminal
router bgp 65000
 bgp router-id 10.3.0.1
 neighbor 10.255.0.1 remote-as 65000
 neighbor 10.255.0.1 description the hub, over gre1
 address-family ipv4 unicast
  network 10.3.0.0/24
 exit-address-family
end
```

```on:hub
show bgp summary
show bgp ipv4 unicast
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
*10.255.0.2     4      65000         4         4        4    0    0 00:00:11            1        1 FRRouting/10.4.1_git
*10.255.0.3     4      65000         4         4        4    0    0 00:00:11            1        1 FRRouting/10.4.1_git
* - dynamic neighbor

     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.0.0.0/8       0.0.0.0                  0         32768 i
 s>  10.1.0.0/24      0.0.0.0                  0         32768 i
 s>i 10.2.0.0/24      10.255.0.2               0    100      0 i
 s>i 10.3.0.0/24      10.255.0.3               0    100      0 i
```

```on:spoke1
show ip route
```

```text
B>* 10.0.0.0/8 [200/0] via 10.255.0.1, gre1 onlink, weight 1, 00:00:11
N>* 10.255.0.1/32 [10/0] is directly connected, gre1, weight 1, 00:00:12
S>* 0.0.0.0/0 [1/0] via 203.0.113.1, eth2, weight 1, 00:00:23
```

```bash on:pc2
traceroute -n -q1 -w1 10.3.0.10
```

```text
 1  10.2.0.1  0.053 ms
 2  10.255.0.1  0.069 ms
 3  10.255.0.3  0.065 ms
 4  10.3.0.10  0.057 ms
```

```show
title: Branch to branch, through the hub
text: Simulated. Every spoke-to-spoke packet crosses the Internet twice and turns around at the hub.
simulate:
  - caption: pc2 sends to pc3. spoke1's only route is the summary 10.0.0.0/8 via 10.255.0.1, and its NHRP entry says 10.255.0.1 is at 198.51.100.2.
    send:
      - {path: [pc2, spoke1], label: "to 10.3.0.10", color: "#e8590c"}
      - {path: [spoke1, isp, hub], label: "GRE to 198.51.100.2", color: "#2b8a3e", at: 0.8, pdu: {proto: "GRE", Key: "42", Src address: "203.0.113.2", Dst address: "198.51.100.2", Inner: "10.2.0.10 → 10.3.0.10"}}
  - caption: The hub's BGP route for 10.3.0.0/24 points at 10.255.0.3, which its NHRP cache maps to 192.0.2.2. It sends the packet back out of gre1.
    send:
      - {path: [hub, isp, spoke2], label: "GRE to 192.0.2.2", color: "#2b8a3e", pdu: {proto: "GRE", Key: "42", Src address: "198.51.100.2", Dst address: "192.0.2.2", Inner: "10.2.0.10 → 10.3.0.10"}}
      - {path: [spoke2, pc3], label: "to 10.3.0.10", color: "#e8590c", at: 1.4}
```

```show
title: GRE on the hub's Internet link
text: Live. Real GRE packets on hub–isp once Task 2 is done; run the traceroute or ping pc3 from pc2.
live: {link: "hub:eth2", filter: "proto gre", label: "GRE", color: "#2b8a3e"}
```

### What happened

The hub's `bgp listen range` turned each spoke's incoming session into a dynamic neighbor (the `*`). The hub knows every branch's prefix. The `s` means suppressed: learned and used, but hidden behind the summary. The spokes know only `10.0.0.0/8` via the hub.

So `pc2` to `pc3` goes up to the hub and back down. That costs two Internet crossings, the hub's bandwidth and the hub's latency, for traffic that has nothing to do with HQ. It works, and it is how traffic flows in the classic hub-and-spoke design ("phase 1").

Star designs like this are common, and their weakness is well known: a high load on the hub and on the links to it. The usual alternative, a tunnel between every pair of sites, needs too much configuration ([RFC 7018 §3.2](https://www.rfc-editor.org/rfc/rfc7018.html#section-3.2), [§2.2](https://www.rfc-editor.org/rfc/rfc7018.html#section-2.2)). What you build here is a widely known vendor design and not a standard (see the Introduction).

The capture on `hub:eth2` also shows the inner packets in plain view: GRE encapsulates, it doesn't encrypt. The next lab fixes that, and the lab after it removes the detour.

```quiz
question: "Why does the hub advertise only 10.0.0.0/8 to the spokes instead of every branch LAN?"
choices:
  - text: "So that 200 branches don't each carry 200 routes, and a new branch changes nothing on the others"
    correct: true
    why: "A summary keeps spoke routing tables small and stable; the hub knows the details."
  - text: "Because iBGP can't carry more than one prefix per session"
    why: "iBGP carries any number of prefixes; the hub itself learns two from the spokes."
  - text: "Because NHRP needs a /8 to work"
    why: "NHRP doesn't care about prefix length here; any summary that covers the overlay and the LANs would do."
```

```quiz
question: "A capture on hub–isp shows pc2's pings with their inner addresses readable. What does that tell you?"
choices:
  - text: "GRE only encapsulates; it provides no confidentiality"
    correct: true
    why: "GRE adds an outer IP header and a key field. The inner packet is copied as it is."
  - text: "The GRE key 42 is wrong"
    why: "The key only labels the overlay; with any key value the payload would still be readable."
  - text: "The capture was taken inside gre1 instead of on eth2"
    why: "The outer header shows 203.0.113.2 → 198.51.100.2: it is the Internet-side packet."
```

> **Think about it:** the hub has the whole directory. What happens to branch-to-branch traffic if the hub fails, and what would a second hub need?

## Summary

- Every overlay router has two addresses: a protocol address inside the overlay and an NBMA address on the network underneath. NHRP maps the first to the second by asking a server.
- A multipoint GRE interface has no fixed remote address, so one interface reaches every site. Each packet needs a mapping for its next hop, and without one it has nowhere to go.
- Each spoke registers with the hub, its Next Hop Server. Only the hub's Internet address is fixed; a spoke that moves registers again.
- NHRP says where a router is. It doesn't say which LANs are behind it, which is BGP's job here.
- The hub advertises one summary that it creates itself. That keeps the spokes' routing tables small and avoids the iBGP rule against passing on internal routes, but it hides which branches are down.
- You registered two spokes and saw a dynamic entry for each in the hub's cache, while each spoke learned only the hub.
- You ran iBGP over the overlay and traced branch-to-branch traffic: it goes up to the hub and back down, four hops in all.
- GRE only encapsulates. The capture showed the inner packets in plain view.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Protocol address | A router's address inside the overlay | Two address spaces |
| NBMA address | A router's address on the network the overlay runs over, here its Internet address | Two address spaces |
| NHRP | The protocol that maps a protocol address to an NBMA address by asking a server | Two address spaces |
| Multipoint GRE (mGRE) | A GRE interface without a fixed remote address, so one interface serves every peer | Multipoint GRE |
| GRE key | A number in every packet that marks which overlay it belongs to; not a protection | Multipoint GRE |
| Next Hop Server (NHS) | The router that keeps the directory, here the hub | Registration: the hub as the directory |
| Next Hop Client (NHC) | A router that registers with the server, here a spoke | Registration: the hub as the directory |
| NHRP cache | The table of protocol-to-NBMA mappings on a router | Registration: the hub as the directory |
| Hold time | How long a mapping may be used unless it is refreshed | Registration: the hub as the directory |
| Dynamic neighbor | A BGP neighbor accepted from an address range, without a configuration line of its own | Routing over the overlay |
| Summary | One short prefix advertised in place of every branch's prefix | Routing over the overlay |
| Claimed NBMA | The address a spoke says it has, which differs from the real one behind a NAT router | Part 1: register the spokes |

## Verify

```console
labctl check wan-dmvpn-mgre-nhrp
```

## Security lens

- Plain GRE and NHRP have no authentication here. Anyone who can send GRE with key 42 to the hub can register an overlay address and hijack it. They could also open BGP sessions from inside the listen range. The next lab adds Internet Protocol Security (IPsec), which authenticates every peer.
- Notice it: an unexpected `dynamic` entry in `show ip nhrp cache`, or a `Claimed NBMA` that doesn't match the `NBMA` it came from.
- `bgp listen range` accepts any peer in the range. In production, pair it with a maximum number of dynamic neighbors (`bgp listen limit`) and prefix limits per peer.

## Further consideration

1. A spoke behind a NAT registers with a private `Claimed NBMA`. How does the hub still reach it, and what does that mean for a later spoke-to-spoke path?
2. Why does the hub suppress the branch prefixes but not the overlay `/32` routes NHRP installs?

## Reference

- [RFC 2332](https://www.rfc-editor.org/rfc/rfc2332.html): NBMA Next Hop Resolution Protocol, registration and the NHS; §5: NHRP packet format, message types and CIEs
- [FRR NHRP documentation](https://docs.frrouting.org/en/latest/nhrpd.html): `nhrpd`, `ip nhrp nhs`, the DMVPN example with strongSwan, registrations every third of the holdtime, `registration no-unique`
- [FRR BGP: dynamic neighbors](https://docs.frrouting.org/en/latest/bgp.html): `bgp listen range`, `aggregate-address ... summary-only`
- [RFC 2784 §2](https://www.rfc-editor.org/rfc/rfc2784.html#section-2), [RFC 2890 §2](https://www.rfc-editor.org/rfc/rfc2890.html#section-2): GRE and the GRE key field; the GRE header, Protocol Type, version 0, the K bit and the Key field
- [draft-detienne-dmvpn §3, §5.1](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn): NHRP carried in GRE, the Traffic Indication message (type 8)
- [FRR source nhrpd/nhrp_protocol.h, nhrpd.h (stable/10.4)](https://github.com/FRRouting/frr/tree/stable/10.4/nhrpd): `ETH_P_NHRP` 0x2001, `NHRP_PACKET_TRAFFIC_INDICATION` 8, `NHRPD_DEFAULT_HOLDTIME` 7200
- [FRR nhrp_nhs.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_nhs.c), [FRR nhrp_peer.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_peer.c), [FRR nhrp_main.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_main.c), [README.nhrpd](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/README.nhrpd) (stable/10.4): registration retries, registration handling on the hub, copyright, design goal
- [RFC 2332 §1](https://www.rfc-editor.org/rfc/rfc2332.html#section-1), [§5.2.3](https://www.rfc-editor.org/rfc/rfc2332.html#section-5.2.3), [§6.2.2](https://www.rfc-editor.org/rfc/rfc2332.html#section-6.2.2) (J. Luciani, D. Katz, D. Piscitello, B. Cole, N. Doraswamy, April 1998): purpose, registration refresh, stale entries
- [RFC 1735](https://www.rfc-editor.org/rfc/rfc1735.html) (J. Heinanen, R. Govindan, December 1994): the NBMA Address Resolution Protocol, NHRP's forerunner
- [RFC 1701](https://www.rfc-editor.org/rfc/rfc1701.html) (S. Hanks, T. Li, D. Farinacci, P. Traina, October 1994): the first GRE, and why one general wrapper
- [RFC 2784 §1 and §5](https://www.rfc-editor.org/rfc/rfc2784.html#section-5), [RFC 2890 §1](https://www.rfc-editor.org/rfc/rfc2890.html#section-1): what the year 2000 revisions dropped and brought back
- [RFC 4271 §9.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2): routes from one internal BGP neighbor are not passed to another
- [RFC 7018 §3.2](https://www.rfc-editor.org/rfc/rfc7018.html#section-3.2), [§2.2](https://www.rfc-editor.org/rfc/rfc7018.html#section-2.2) (V. Manral, S. Hanna, September 2013): limits of star topologies and of full meshes
- [DMVPN draft §1](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-1), [§8](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-8) (F. Detienne, M. Kumar, M. Sullenberger, all Cisco; expired Internet-Draft, December 2013): advantages of the layers, comparison with RFC 7018