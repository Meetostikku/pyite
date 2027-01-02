# A policy-based site-to-site tunnel

## Introduction

**What this lab builds.** A site-to-site Virtual Private Network (VPN) joins two offices' private Local Area
Networks (LANs) across the Internet. The two gateways encrypt everything that passes between them, and the
computers behind them change nothing. Internet Protocol security (IPsec) is the standard way to build one. This
lab builds its simplest form, a **policy-based** tunnel: an ordered list of rules, much like a firewall's,
decides which packets are protected
([Request for Comments (RFC) 4301 §4.4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.4.1)).

**Where it came from.** The module's first lesson, `wan-primer`, tells how VPNs came about, and
`wan-reading-ipsec-ike` tells how IPsec itself was designed. The site-to-site tunnel is the use that IPsec's
first architecture of 1995 already pictured: an encrypting firewall giving "an encrypted IP tunnel among all
the company's sites" ([RFC 1825 §5.1](https://www.rfc-editor.org/rfc/rfc1825.html)).

**strongSwan**, the IPsec software in this lab, started in 2005 as a fork of FreeS/WAN (WAN stands for Wide Area Network), an open-source IPsec project that had been discontinued. Its Internet Key Exchange (IKE) daemon was then written again from scratch, at first for IKEv2 only. For several years it was maintained at the University of Applied Sciences Rapperswil in Switzerland by Andreas Steffen, Martin Willi and Tobias Brunner ([strongSwan, About](https://www.strongswan.org/about.html)).

**Where it's used today.** This is how a company's network is joined to the large clouds. Amazon Web Services
(AWS) Site-to-Site VPN supports IPsec connections, with IKE version 2 (IKEv2) and Network
Address Translation (NAT) traversal among its features
([AWS](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPC_VPN.html)). A Microsoft Azure site-to-site connection is
an IPsec/IKE tunnel ([Azure](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-about-vpngateways)),
and Google Cloud VPN connects a peer network through IPsec
([Google Cloud](https://cloud.google.com/network-connectivity/docs/vpn/concepts/overview)).

**Where this lab fits.** This is the module's first hands-on lab, and the first of four in the IPsec series.
You build one policy-based tunnel between `hq` and `branch` and read what IKEv2 leaves behind in the kernel.
The next labs keep the same sites: `route-based-bgp` swaps the policy for a tunnel interface with the Border
Gateway Protocol (BGP) over it, `nat-traversal` adds a home office behind NAT, and `rekey-dpd` keeps the tunnel
healthy.

## Before you start

- `routing-tunnels`: what an overlay tunnel is, with Generic Routing Encapsulation (GRE) and IP-in-IP; underlay and overlay; and what an extra header costs in packet size.
- `wan-reading-ipsec-ike`: the cryptography behind the Internet Key Exchange (IKE) and the Encapsulating Security Payload (ESP), in plain words. The section below repeats what the tasks need.
- Ordinary IPv4 forwarding: a default route, longest-prefix match, and reading a ping and a traceroute.

## Scenario

A company has two offices. Each has a private Local Area Network (LAN) and one Internet connection. The head office gateway `hq` and the branch gateway `branch` can reach each other's public addresses. But `isp`, the Internet in this lab, has no route to the private `10.x` LANs, so `pc1` can't reach `pc2`. In this lab you join the two LANs with an Internet Protocol Security (IPsec) tunnel. The Internet Key Exchange protocol version 2 (IKEv2) negotiates it.

| Node | Role | LAN side | Internet side |
|---|---|---|---|
| `pc1` | a computer at headquarters (HQ) | `10.1.0.10/24` | — |
| `hq` | HQ Virtual Private Network (VPN) gateway (FRRouting (FRR) + strongSwan) | `eth1` `10.1.0.1/24` | `eth2` `198.51.100.2/30` |
| `isp` | the Internet | — | `198.51.100.1`, `203.0.113.1`, `192.0.2.1` |
| `branch` | branch VPN gateway (FRR + strongSwan) | `eth1` `10.2.0.1/24` | `eth2` `203.0.113.2/30` |
| `pc2` | a computer at the branch | `10.2.0.10/24` | — |
| `nat`, `home` | a home office behind a Network Address Translation (NAT) router | used in `wan-ipsec-nat-traversal` | |

## Concepts for this lab

The reading `wan-reading-ipsec-ike` explains the cryptography; this section gives you everything the tasks use.

### The problem: a private conversation over a public road

Think of the Internet as a postal service. It delivers any envelope with a valid public address. It reads the outside of every envelope, and it could read the inside too. Two offices that want to talk privately over it need three things:

- **confidentiality**: nobody on the way can read the letter;
- **integrity**: nobody can change it unnoticed;
- **authentication**: each office knows the letter really came from the other office.

IPsec gives all three to Internet Protocol (IP) packets. It works below the applications, so `pc1` and `pc2` need no changes at all.

A VPN built this way is called **site-to-site**: the gateways do the work, and the computers behind them just route through them.

That convenience has a price. The protection starts at one gateway and ends at the other, so each LAN still carries the traffic in the clear. Securing the links of a private network this way is not the same as security from end to end, but it helps when the computers can't protect their own traffic ([Request for Comments (RFC) 3884 §2](https://www.rfc-editor.org/rfc/rfc3884.html#section-2)). In this lesson's reading, that means you trust everything between a computer and its gateway.

### Two jobs, two pieces of software

IPsec splits the work in two, and on Linux two different programs do the two halves:

- **Agreeing on keys** is a conversation between the gateways: the IKE protocol, on User Datagram Protocol (UDP) port 500. In this lab strongSwan's daemon `charon` speaks it. You configure it with `swanctl`.
- **Encrypting packets** happens in the kernel, packet by packet, with the keys IKE agreed. Linux's IPsec framework is called **XFRM** ("transform"); `ip xfrm` shows what it holds.

Why not type the keys in by hand and skip IKE? It is possible, and the standards advise against it. RFC 8221 calls manual keying "inherently dangerous", because nothing then refreshes the keys, keeps the numbers that identify keys unique or makes sure a per-packet value is used only once ([RFC 8221 §3](https://www.rfc-editor.org/rfc/rfc8221.html#section-3)).

That last point matters for this lab's cipher. Using the same key and per-packet value twice destroys its security guarantees, so its ESP specification demands automated key management ([RFC 4106 §2](https://www.rfc-editor.org/rfc/rfc4106.html#section-2)). The price is a second program, and a conversation that must succeed before any traffic flows.

```mermaid
flowchart TD
  C["charon (IKE daemon)<br/>talks to the peer on UDP 500/4500"] -->|installs SAs and policies| K["kernel XFRM<br/>encrypts and decrypts packets"]
  S["swanctl<br/>your configuration"] -->|loads connections| C
```

### Security associations and the SPI

A **Security Association (SA)** is one agreement: "packets in this direction use this algorithm with this key". IKEv2 builds two layers of them:

- the **IKE SA**: the protected channel the two `charon` daemons use to talk to each other;
- one or more **child SAs**: the keys for the user traffic. Each child SA is really a pair, one SA per direction.

Each SA has a 32-bit number, the **Security Parameter Index (SPI)**, chosen by the receiver. Every encrypted packet carries the SPI in the clear, so the receiver can find the right key in one lookup.

### ESP: what an encrypted packet looks like

The packets themselves use **ESP**, IP protocol 50. Site-to-site VPNs use **tunnel mode**. The whole original packet, `pc1`'s IP header included, is encrypted. It is then put inside a new IP packet between the two gateways' public addresses.

Why wrap the whole packet instead of encrypting only its contents? A gateway handles other computers' packets, and the IPsec architecture lists the trouble that causes ([RFC 4301 §4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.1)). An encrypted packet must reach the very gateway that holds the key, even if several paths lead to the same LAN. If it is cut into fragments on the way, all of them must arrive at that gateway too.

An outer header with the gateway's own address settles both. Because ESP encrypts the inner packet, the inner addresses are hidden as well. The cost, by simple counting, is a second IP header on every packet.

```figure
type: stack
title: pc1's ping to pc2 as it crosses isp, ESP tunnel mode
layers:
  - {name: Outer IPv4, bytes: 20, note: "198.51.100.2 → 203.0.113.2, protocol 50"}
  - {name: ESP header, bytes: 8, note: "SPI and sequence number, in the clear", highlight: true}
  - {name: IV, bytes: 8, note: "per-packet value for AES-GCM"}
  - {name: Inner IPv4, bytes: 20, note: "10.1.0.10 → 10.2.0.10", group: "encrypted"}
  - {name: ICMP echo, bytes: 64, group: "encrypted"}
  - {name: ESP trailer, bytes: 4, note: "padding, next header", group: "encrypted"}
  - {name: ICV, bytes: 16, note: "integrity check value"}
```

```figure
type: header
title: ESP header
note: "Layout from RFC 4303 section 2."
fields:
  - {name: Security Parameter Index, short: SPI, bits: 32, highlight: true, about: "Which SA (key and algorithm) the receiver must use"}
  - {name: Sequence Number, bits: 32, about: "Counts up per packet; the receiver rejects replays"}
  - {name: Payload Data, bits: var, about: "IV, then the encrypted inner packet"}
```

Two names in the figures need a definition. The **initialization vector (IV)** is a value that is different for every packet, so that no two packets under one key use the same value. The **Integrity Check Value (ICV)** is the tag at the end that shows the receiver whether the packet was changed.

Anyone watching `isp` sees only the two gateways' addresses, protocol 50, the SPI and a sequence number. They can't see that the packet was a ping between `pc1` and `pc2`.

<details class="deeper"><summary>Going deeper: the ESP packet, byte by byte</summary>

ESP adds a header in front of the encrypted data and a trailer behind it (Request for Comments (RFC) 4303 §2). With the lab's `aes256gcm16` the layout is:

| Part | Size | What it holds |
|---|---|---|
| Outer IPv4 header | 20 bytes | source `198.51.100.2`, destination `203.0.113.2`, protocol 50 |
| SPI | 4 bytes | picks the SA on the receiver, in the clear |
| Sequence number | 4 bytes | +1 per packet, in the clear, for anti-replay |
| Initialization vector (IV) | 8 bytes | per-packet value for Galois/Counter Mode (GCM) (RFC 4106 §3.1); Linux generates it with its `seqiv` generator (the sequence number XORed with a salt), so it never repeats under one key |
| Encrypted inner packet | original size | `pc1`'s whole IP packet, header included |
| Padding, pad length, next header | 2–5 bytes | aligns the trailer to 4 bytes; next header is `4` (IPv4) in tunnel mode |
| Integrity Check Value (ICV) | 16 bytes | the GCM authentication tag (the `16` in `aes256gcm16`) |

**Worked example.** `pc1`'s ping is 84 bytes (20 IP + 8 Internet Control Message Protocol (ICMP) + 56 data). 84 + 2 trailer bytes = 86, padded to 88. On the wire: 20 + 4 + 4 + 8 + 88 + 16 = **140 bytes**, 56 more than the original. Compare `swanctl --list-sas` later: `168 bytes, 2 packets` is 2 × 84, because the first ping was lost to the trap. So its counters count the inner packets' bytes, not the ESP packets.

GCM is an Authenticated Encryption with Associated Data (AEAD) cipher. One pass encrypts the payload and computes the tag over the payload *and* the clear SPI and sequence number (RFC 4106 §5). So a changed header fails the check too. The 12-byte GCM nonce is a 4-byte salt taken from the key material plus the 8-byte IV (§4, §8.1). RFC 4106 §3.1 forbids repeating an IV under one key, and the sequence-number-based IV guarantees that.

</details>

### What the wrapping costs: the packet budget

Every ESP packet is bigger than the packet it carries, but the Internet link's Maximum Transmission Unit (MTU), the largest packet it accepts, stays at 1500 bytes. So a full-size packet from a LAN no longer fits once it is wrapped. By the byte counts in the fold above, the largest inner packet that still fits in 1500 bytes here is 1446 bytes: 1446 + 2 trailer bytes = 1448, plus 20 + 8 + 8 + 16 = 1500.

Every kind of tunnel has this problem, and none of the four usual answers is free ([RFC 4459 §3](https://www.rfc-editor.org/rfc/rfc4459.html#section-3)):

- fragment the outer packet and reassemble it at the far gateway;
- tell the senders to send less;
- raise the MTU of the network underneath;
- fragment the inner packet before wrapping it.

On the Internet you don't control the network underneath, so in this lesson's reasoning the choice is among the other three. A common symptom of getting it wrong is easy to misread: small packets such as pings work, and large transfers hang.

### Policies and traffic selectors: which packets get protected

How does `hq` know a packet needs encrypting? In a **policy-based** VPN, the kernel holds a list of IPsec **policies**: a second lookup next to the routing table. Each policy says "packets with this source and destination go through this SA". The source and destination ranges are called **traffic selectors**. IKEv2 negotiates them: both sides must agree that `10.1.0.0/24` talks to `10.2.0.0/24`.

Why a second table, when the routing table already knows where packets go? The IPsec architecture makes "a clear separation between forwarding (routing) and security decisions", so that IPsec fits devices with two interfaces as well as complex routers. Its policy table is an ordered list, consistent with the access lists of firewalls and routers, and it is consulted for all traffic, whether the traffic ends up protected or not ([RFC 4301 §4.4](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.4)).

This lesson's own reading of the trade-off: the table buys a built-in filter, because the same selectors that choose what to encrypt also limit what the other site may send you through the tunnel. The cost is bookkeeping. Both sites must describe the same traffic, and every change of subnets has to be made twice.

| Policy direction | Meaning on `hq` |
|---|---|
| `out` | leaving `hq` with source `10.1.0.0/24`, destination `10.2.0.0/24`: encrypt with the child SA |
| `in` | arriving for `hq` itself: must have been decrypted |
| `fwd` | arriving to be forwarded to the LAN: must have been decrypted |

The `in` and `fwd` policies are a safety check. A packet that claims source `10.2.0.10` but arrived in the clear is dropped. So nobody on the Internet can inject traffic into the LAN by forging the branch's addresses.

<details class="deeper"><summary>Going deeper: the two databases and how Linux walks them</summary>

RFC 4301 §4.4 describes two databases. The **security policy database** (`SPD`) says *what* to protect (selectors → protect, bypass or discard); the **security association database** (`SAD`) holds *how* (SPI, keys, algorithm, counters). On Linux they are `ip xfrm policy` and `ip xfrm state`.

Outbound on `hq`, step by step:

1. The routing table picks the egress interface (`eth2`) as for any packet.
2. The kernel matches the packet against `dir out` policies. Several can match; the one with the lowest `priority` value wins (`net/xfrm/xfrm_policy.c`).
3. The policy's `tmpl` names an SA by destination, protocol, mode and `reqid` (the request ID, a number that ties a policy to its SAs). If one exists, the packet is encrypted and the new outer packet goes through the routing table again.
4. If none exists, the kernel creates a temporary state in the acquire state (`XFRM_STATE_ACQ`). It asks the key manager, `charon`, to negotiate an SA, and drops the packet (`xfrm_larval_drop = 1`). If IKE never finishes, the temporary state expires after `net.core.xfrm_acq_expires` (30 s by default).

Inbound, the SPI finds the SA directly. After decryption the kernel checks the inner packet against the `in` or `fwd` policy, whose template must match the SA's `reqid`. A packet that matches an IPsec policy but didn't come through its SA fails that check and is dropped.

**Traffic selector narrowing** (RFC 7296 §2.9): the responder may answer with a *subset* of the selectors the initiator proposed. If its configuration covers none of them, it refuses the child SA with a `TS_UNACCEPTABLE` notification. The IKE SA can still come up, so `swanctl --list-sas` shows an IKE SA with no child.

Why allow narrowing at all, instead of insisting on a perfect match? RFC 7296 §2.9 gives two situations. The two ends may be run by different people, so one side can be updated long before the other. And one end may be set to tunnel everything on purpose, relying on the other to hold the up-to-date list.

</details>

### IKEv2 in four messages

IKEv2 needs only two exchanges, four messages, to build the IKE SA and the first child SA (Request for Comments (RFC) 7296 §1.2):

```mermaid
sequenceDiagram
  participant hq
  participant branch
  hq->>branch: IKE_SA_INIT: proposals, key share, nonce
  branch->>hq: IKE_SA_INIT: chosen proposal, key share, nonce
  Note over hq,branch: both compute the same keys (Diffie-Hellman)
  hq->>branch: IKE_AUTH (encrypted): my identity, proof, child SA, TSi/TSr
  branch->>hq: IKE_AUTH (encrypted): my identity, proof, child SA, TSi/TSr
```

- **IKE_SA_INIT** agrees on algorithms and runs a Diffie-Hellman (DH) exchange. A **proposal** is a set of algorithms one side offers, and a **nonce** is a random number used once. Each side sends a public key share, and both compute the same secret, which was never on the wire. Everything after this is encrypted.
- **IKE_AUTH** proves identities. In this lab both sides know a **Pre-Shared Key (PSK)**, a password-like secret. Each side proves it knows the key without sending it. The same exchange creates the first child SA and settles the traffic selectors (`TSi` for the initiator, `TSr` for the responder).

## Part 1: the LANs can't see each other

The Internet only routes public addresses. Private `10.x` addresses are meant to stay inside a site, so `isp` has no route for them, just like a real Internet provider.

**Predict.** `pc1` pings `pc2`. Which is the last hop that answers a traceroute?

```bash on:pc1
ping -c2 -W1 10.2.0.10
traceroute -n -w1 -q1 -m4 10.2.0.10
```

```text
2 packets transmitted, 0 received, 100% packet loss, time 1058ms
traceroute to 10.2.0.10 (10.2.0.10), 4 hops max, 60 byte packets
 1  10.1.0.1  0.063 ms
 2  *
 3  *
 4  *
```

`hq` hands the packet to `isp` along its default route, and `isp` drops it. The gateways themselves can reach each other's public addresses. To see that, open the **Tests** panel and run **hq pings branch's public address**. That public path is the **underlay**; the tunnel you build is the **overlay** on top of it.

```show
title: Private addresses stop at the Internet
text: Step through pc1's ping, then the gateways' own ping across the underlay.
simulate:
  - caption: pc1 pings pc2. The destination address 10.2.0.10 is not on pc1's subnet, so the packet goes to its gateway, hq.
    send:
      - {from: pc1, to: hq, label: "→ 10.2.0.10", color: "#e8590c"}
  - caption: hq has no route for 10.2.0.0/24 either, so its default route sends the packet to isp. isp routes public addresses only and drops it.
    send:
      - {from: hq, to: isp, label: "→ 10.2.0.10", color: "#e8590c", drop: "no route"}
  - caption: The gateways' public addresses are another matter. hq pings 203.0.113.2, and isp routes it like any Internet packet.
    send:
      - {path: [hq, isp, branch], label: "→ 203.0.113.2", color: "#e8590c"}
      - {path: [branch, isp, hq], label: "reply", color: "#c2255c", at: 1.6}
    ports: {hq:eth2: {text: underlay ok, tone: ok}, branch:eth2: {text: underlay ok, tone: ok}}
  - caption: That working public path is the underlay. The tunnel will carry pc1's packet inside one that uses these public addresses.
```

```quiz
question: "hq can ping branch's public address, but pc1 can't reach pc2. Where is pc1's packet dropped?"
choices:
  - text: "On isp, which has no route to the private 10.2.0.0/24"
    correct: true
    why: "isp only routes public addresses; a destination of 10.2.0.10 matches nothing there, as traceroute's silent hop 2 shows."
  - text: "On hq, which has no default route"
    why: "hq does have a default route via 198.51.100.1, and traceroute shows hq forwarding the packet as hop 1."
  - text: "On branch, which filters private sources"
    why: "The packet never reaches branch: isp, one hop earlier, has nowhere to send it."
```

## Part 2: build the tunnel

strongSwan's `charon` is already running on `hq` and `branch`, with no connections. You write a connection in a file under `/etc/swanctl/conf.d/` and load it with `swanctl --load-all`. Here is how `hq`'s connection reads, block by block:

- `local_addrs` and `remote_addrs`: the public addresses of the two ends (the underlay).
- `proposals`: the algorithms for the IKE SA. `aes256gcm16-prfsha256-ecp256` has three parts:
  - `aes256gcm16`: the Advanced Encryption Standard (AES) with a 256-bit key, in Galois/Counter Mode (GCM);
  - `prfsha256`: a pseudo-random function based on the 256-bit Secure Hash Algorithm (SHA-256), for deriving keys;
  - `ecp256`: Diffie-Hellman on the National Institute of Standards and Technology (NIST) P-256 elliptic curve.
- `local` and `remote`: how each side proves who it is (`auth = psk`) and the identity it claims (`id`).
- `children`: the child SA. `local_ts` and `remote_ts` are the traffic selectors, and `esp_proposals` the ESP algorithms. `start_action = trap` installs the policies now, and starts IKE only when a matching packet appears.
- `secrets`: the pre-shared key for that pair of identities, in its own file.

```show
title: The first packet triggers IKE
text: Simulated. With start_action = trap, the kernel drops pc1's first ping, asks charon for keys, and charon runs the two IKEv2 exchanges.
start:
  ports:
    hq:eth2: {text: "policy · trap", tone: warn}
    branch:eth2: {text: "policy · trap", tone: warn}
simulate:
  - caption: pc1 pings pc2. hq's out policy matches 10.1.0.0/24 to 10.2.0.0/24, but there is no SA yet, so the kernel drops the packet and sends charon an "acquire".
    send:
      - {path: [pc1, hq], label: "ICMP echo", color: "#e8590c"}
  - caption: IKE_SA_INIT. hq offers its proposals, a Diffie-Hellman key share and a nonce on UDP port 500; branch picks a proposal and answers with its own share.
    send:
      - {path: [hq, isp, branch], label: "IKE_SA_INIT req", color: "#1c7ed6", pdu: {proto: "IKE_SA_INIT request", Dst port: "UDP 500", Proposal: "AES_GCM_16-256/PRF_SHA2_256", DH group: "ECP_256 (19)", Payloads: "SA, KE, Nonce, NAT-D", Initiator SPI: "b51881ecc4597c3a", Responder SPI: "0"}}
      - {path: [branch, isp, hq], label: "IKE_SA_INIT resp", color: "#1c7ed6", at: 1.6, pdu: {proto: "IKE_SA_INIT response", Chosen: "AES_GCM_16-256/PRF_SHA2_256", DH group: "ECP_256 (19)", Payloads: "SA, KE, Nonce, NAT-D", Initiator SPI: "b51881ecc4597c3a", Responder SPI: "e3435712c8b19af5"}}
  - caption: IKE_AUTH, now encrypted. Each side proves it knows the pre-shared key and the two agree on the traffic selectors for the child SA.
    send:
      - {path: [hq, isp, branch], label: "IKE_AUTH req", color: "#1c7ed6", pdu: {proto: "IKE_AUTH request", Encrypted: "yes", Auth: "PSK", IDi: "hq.example.net", Child SPI: "c6d1bd4e", TSi: "10.1.0.0/24", TSr: "10.2.0.0/24"}}
      - {path: [branch, isp, hq], label: "IKE_AUTH resp", color: "#1c7ed6", at: 1.6, pdu: {proto: "IKE_AUTH response", Encrypted: "yes", Auth: "PSK", IDr: "branch.example.net", Child SPI: "ca35bbca", TSi: "10.1.0.0/24", TSr: "10.2.0.0/24"}}
    ports:
      hq:eth2: {text: "child SA up", tone: ok}
      branch:eth2: {text: "child SA up", tone: ok}
  - caption: The next pings are encrypted. isp forwards ESP between the two public addresses and never sees the private ones.
    send:
      - {path: [pc1, hq], label: "ICMP echo", color: "#e8590c"}
      - {path: [hq, isp, branch], label: "ESP spi 0xc…", color: "#2b8a3e", at: 0.7, pdu: {proto: "ESP (tunnel mode)", SPI: "0xca35bbca", Src address: "198.51.100.2", Dst address: "203.0.113.2", IP protocol: "50"}}
      - {path: [branch, pc2], label: "ICMP echo", color: "#e8590c", at: 2.1}
```

```show
title: The same exchange as charon logs it
text: The messages of the card above, with the names hq's charon gives them in /var/log/charon.log.
simplifies: The log is trimmed to the lines that name a message; pc2's replies and the later pings are left out.
scene:
  type: ladder
  parties: [{pc1: pc1}, {hq: hq (charon)}, {branch: branch (charon)}]
  from: "wan-ipsec-site-to-site, strongSwan charon.log and swanctl --list-sas on hq"
simulate:
  - caption: pc1's first ping matches hq's out policy for reqid 1, which has no SA yet. The kernel drops it and hands charon an acquire, a request for keys for reqid 1.
    send:
      - {from: pc1, to: hq, label: "ping (ICMP echo) to 10.2.0.10", drop: "no SA yet"}
    mark: {hq: {text: "no keys yet: asks charon", tone: warn}}
  - caption: charon on hq starts IKE_SA_INIT, message ID 0, in the clear. branch answers, and both pick the same proposal (algorithms and key-exchange group).
    send:
      - {from: hq, to: branch, label: "agree keys: IKE_SA_INIT request 0", pdu: {proto: IKE_SA_INIT request, Payloads: "SA KE No N(NATD_S_IP) N(NATD_D_IP)", Initiator SPI: b51881ecc4597c3a}}
      - {from: branch, to: hq, label: "keys agreed: IKE_SA_INIT response 0", at: 1.2, pdu: {proto: IKE_SA_INIT response, Payloads: "SA KE No N(NATD_S_IP) N(NATD_D_IP)", Responder SPI: e3435712c8b19af5}, new: [Responder SPI]}
    mark: {hq: {text: "key group ECP_256", tone: info}}
  - caption: IKE_AUTH, message ID 1, encrypted with the new keys. Each side proves it knows the pre-shared key (PSK), and the two agree on the child SA, the pair of keys that encrypts the LAN traffic.
    send:
      - {from: hq, to: branch, label: "prove identity: IKE_AUTH request 1", pdu: {proto: IKE_AUTH request, Payloads: "IDi IDr AUTH SA TSi TSr", IDi: hq.example.net}}
      - {from: branch, to: hq, label: "identity proven: IKE_AUTH response 1", at: 1.2, pdu: {proto: IKE_AUTH response, Payloads: "IDr AUTH SA TSi TSr", IDr: branch.example.net}}
    mark: {hq: {text: "shared key checked", tone: ok}, branch: {text: "tunnel lans ready", tone: ok}}
  - caption: The next ping finds the child SA. hq sends it as ESP with the out SPI that swanctl lists, ca35bbca.
    send:
      - {from: pc1, to: hq, label: "next ping (ICMP echo)"}
      - {from: hq, to: branch, label: "encrypted ping (ESP spi ca35bbca)", at: 0.8, pdu: {proto: ESP (tunnel mode), SPI: "0xca35bbca", Src address: 198.51.100.2, Dst address: 203.0.113.2}}
    mark: {hq: {text: "encrypts with ca35bbca", tone: ok}}
```

**Predict.** The card shows `hq`'s trap starting IKE. `branch` has a trap of its own. Will `branch` need a packet of its own before traffic can flow back from `pc2`, or does `hq`'s exchange set up both directions?

**Task 1.** Write the connection on `hq`, then the mirror image on `branch`, and load them. On `hq`:

```bash on:hq
cat > /etc/swanctl/conf.d/branch.conf <<'CONF'
connections {
  branch {
    version = 2
    local_addrs = 198.51.100.2
    remote_addrs = 203.0.113.2
    proposals = aes256gcm16-prfsha256-ecp256
    local {
      auth = psk
      id = hq.example.net
    }
    remote {
      auth = psk
      id = branch.example.net
    }
    children {
      lans {
        local_ts = 10.1.0.0/24
        remote_ts = 10.2.0.0/24
        esp_proposals = aes256gcm16-ecp256
        start_action = trap
      }
    }
  }
}
CONF
cat > /etc/swanctl/conf.d/secrets.conf <<'CONF'
secrets {
  ike-branch {
    id-1 = hq.example.net
    id-2 = branch.example.net
    secret = "lab-only-psk-hq-branch"
  }
}
CONF
swanctl --load-all
```

```vendors
ios-xe:
  cmd: |
    ip access-list extended LANS
     permit ip 10.1.0.0 0.0.0.255 10.2.0.0 0.0.0.255
    crypto ipsec transform-set trans esp-aes-cbc-128 esp-sha-hmac
    crypto map cmap 1 ipsec-isakmp
     set peer 203.0.113.2
     set transform-set trans
     set ikev2-profile BRANCH
     match address LANS
    interface GigabitEthernet1
     crypto map cmap
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/sec_conn_ike2vpn/configuration/xe-16-9/sec-flex-vpn-xe-16-9-book/sec-apx-ikev2-legacy.html
```

On `branch`, the same with the two sides swapped:

```bash on:branch
cat > /etc/swanctl/conf.d/hq.conf <<'CONF'
connections {
  hq {
    version = 2
    local_addrs = 203.0.113.2
    remote_addrs = 198.51.100.2
    proposals = aes256gcm16-prfsha256-ecp256
    local {
      auth = psk
      id = branch.example.net
    }
    remote {
      auth = psk
      id = hq.example.net
    }
    children {
      lans {
        local_ts = 10.2.0.0/24
        remote_ts = 10.1.0.0/24
        esp_proposals = aes256gcm16-ecp256
        start_action = trap
      }
    }
  }
}
CONF
cat > /etc/swanctl/conf.d/secrets.conf <<'CONF'
secrets {
  ike-hq {
    id-1 = branch.example.net
    id-2 = hq.example.net
    secret = "lab-only-psk-hq-branch"
  }
}
CONF
swanctl --load-all
```

```vendors
ios-xe:
  cmd: |
    crypto ikev2 keyring HQ-KEYS
     peer hq
      address 198.51.100.2
      identity fqdn hq.example.net
      pre-shared-key lab-only-psk-hq-branch
    crypto ikev2 profile HQ
     match identity remote fqdn hq.example.net
     identity local fqdn branch.example.net
     authentication local pre-share
     authentication remote pre-share
     keyring local HQ-KEYS
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/sec-vpn/b-security-vpn/m_sec-cfg-ikev2-flex.html
```

```text
loaded ike secret 'ike-branch'
no authorities found, 0 unloaded
no pools found, 0 unloaded
loaded connection 'branch'
successfully loaded 1 connections, 0 unloaded
```

Open **Capture** on `hq:eth2` with the filter `udp port 500 or udp port 4500 or esp`, then ping from `pc1`:

```bash on:pc1
ping -c3 -W1 10.2.0.10
```

```show
title: IKE and ESP on hq's Internet link
text: Live. Shows real packets on hq–isp once Task 1 is done; ping from pc1 to see ESP.
live: {link: "hq:eth2", filter: "udp port 500 or udp port 4500 or esp", label: "IKE / ESP", color: "#2b8a3e"}
```

### What happened

The first ping matched `hq`'s `out` policy. That policy pointed at an SA that didn't exist yet, so the kernel dropped the packet and asked `charon` for keys. Linux drops rather than queues because `net.core.xfrm_larval_drop` is `1` by default.

The trap usually costs the first ping (`icmp_seq=1`). By the second, the child SA was in place, and the replies came back: one IKE exchange built the SAs for both directions, so `branch` never needed its own trap to fire.

Losing a packet on purpose sounds rude, but the kernel tried the alternative first. Linux used to make the sender wait until the keys were ready. The option to drop instead was added because waiting didn't work for a lot of people: a program that looks up a name, for example, can't tell the library underneath it not to wait ([kernel commit 14e50e57](https://github.com/torvalds/linux/commit/14e50e57aedb2a89cf79b77782879769794cab7b)).

A program or the Transmission Control Protocol (TCP) will often send a lost first packet again, so in that case the cost is a short delay.

<details class="deeper"><summary>Going deeper: when the drop option came in</summary>

David S. Miller added the option to drop packets while an SA is negotiated in 2007. He left it off at first ([kernel commit 14e50e57](https://github.com/torvalds/linux/commit/14e50e57aedb2a89cf79b77782879769794cab7b)).

</details>

`charon`'s log on `hq` tells the story line by line:

```bash on:hq
grep -E "acquire|IKE_SA_INIT|IKE_AUTH|selected proposal|successful" /var/log/charon.log
```

```text
[KNL] creating acquire job for policy 10.1.0.10/32[icmp/8] === 10.2.0.10/32[icmp/8] with reqid {1}
[ENC] generating IKE_SA_INIT request 0 [ SA KE No N(NATD_S_IP) N(NATD_D_IP) N(FRAG_SUP) N(HASH_ALG) N(REDIR_SUP) ]
[ENC] parsed IKE_SA_INIT response 0 [ SA KE No N(NATD_S_IP) N(NATD_D_IP) N(FRAG_SUP) N(HASH_ALG) N(CHDLESS_SUP) N(MULT_AUTH) ]
[CFG] selected proposal: IKE:AES_GCM_16_256/PRF_HMAC_SHA2_256/ECP_256
[ENC] generating IKE_AUTH request 1 [ IDi N(INIT_CONTACT) IDr AUTH SA TSi TSr N(MOBIKE_SUP) ... ]
[ENC] parsed IKE_AUTH response 1 [ IDr AUTH SA TSi TSr N(MOBIKE_SUP) ... ]
[IKE] authentication of 'branch.example.net' with pre-shared key successful
[CFG] selected proposal: ESP:AES_GCM_16_256/NO_EXT_SEQ
```

The payload names map onto the ladder: `SA` (proposals), `KE` (key exchange share), `No` (nonce), then `IDi`/`IDr`, `AUTH` and `TSi`/`TSr`. The `NATD_S_IP` and `NATD_D_IP` notifications are how IKEv2 detects a NAT; you use them in `wan-ipsec-nat-traversal`.

```quiz
question: "Which part of the IKEv2 exchange proves that hq really is hq?"
choices:
  - text: "IKE_SA_INIT, because it carries the Diffie-Hellman key share"
    why: "IKE_SA_INIT agrees on algorithms and a shared secret, but anyone can send a key share; it proves nothing about identity."
  - text: "IKE_AUTH, where each side shows it knows the pre-shared key for the identity it claims"
    correct: true
    why: "The AUTH payload is computed from the pre-shared key and the earlier messages, so only a peer holding the key can produce it."
  - text: "The first ESP packet, which is encrypted with the right key"
    why: "ESP keys come out of IKE; by the time ESP flows, authentication has already happened in IKE_AUTH."
```
```quiz
question: "Why did the first ping usually get lost with start_action = trap?"
choices:
  - text: "The trap policy dropped it on purpose to signal the peer"
    why: "The trap policy is local to hq; it asks charon for keys and nothing is sent to signal the peer."
  - text: "It matched the out policy before any SA existed, so the kernel dropped it while IKE ran"
    correct: true
    why: "The acquire starts IKE, but with xfrm_larval_drop = 1 (the Linux default) the triggering packet is discarded, not queued; pc1's next ping finds the child SA in place."
  - text: "isp dropped it because ESP was not yet allowed"
    why: "isp forwards anything with a public destination; it has no idea what ESP is allowed."
```

## Part 3: read the SAs and the policies

**Predict.** The child SA protects traffic in both directions. How many SPIs will `hq` list for it, and which one will appear in the packets `hq` sends?

```bash on:hq
swanctl --list-sas
```

```vendors
ios-xe:
  cmd: show crypto ikev2 sa detailed
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/security/s1/sec-s1-cr-book/sec-cr-s3.html
junos:
  cmd: show security ike security-associations detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-security-ike-security-associations.html
```

```text
branch: #1, ESTABLISHED, IKEv2, b51881ecc4597c3a_i* e3435712c8b19af5_r
  local  'hq.example.net' @ 198.51.100.2[4500]
  remote 'branch.example.net' @ 203.0.113.2[4500]
  AES_GCM_16-256/PRF_HMAC_SHA2_256/ECP_256
  established 4s ago, rekeying in 13988s
  lans: #2, reqid 1, INSTALLED, TUNNEL, ESP:AES_GCM_16-256
    installed 4s ago, rekeying in 3284s, expires in 3956s
    in  c6d1bd4e,    168 bytes,     2 packets,     1s ago
    out ca35bbca,    168 bytes,     2 packets,     1s ago
    local  10.1.0.0/24
    remote 10.2.0.0/24
```

- The first block is the **IKE SA**. It shows the two 64-bit IKE SPIs (`_i*` marks the side that started it, which is `hq`), the identities, and the algorithms both sides chose.
- `lans: ... INSTALLED, TUNNEL` is the **child SA** in tunnel mode. It has two SPIs, with byte and packet counters. Packets arriving from branch carry `in c6d1bd4e`; packets `hq` sends carry `out ca35bbca`.
- The IKE SA moved to port `4500` after the first exchange. strongSwan enables IKEv2 Mobility and Multihoming (MOBIKE, RFC 4555) by default. MOBIKE switches to the NAT traversal port, so that a later address change is painless.

<details class="deeper"><summary>Going deeper: why MOBIKE exists, and why it changes the port early</summary>

An IKE SA and its child SAs belong to the pair of addresses that built them, and plain IKEv2 has no way to change that pair later. A laptop that moves from the office network to a wireless one would have to start again, perhaps asking its user for a code from a token card. MOBIKE moves the existing SAs to a new address instead. Only the outer addresses change, so applications inside the tunnel hardly notice ([RFC 4555 §1.1](https://www.rfc-editor.org/rfc/rfc4555.html#section-1.1)).

The port change is a simplification. If a NAT is found, IKEv2 has to move from port 500 to port 4500. When both ends support MOBIKE and NAT traversal, they move at once, NAT or not. Then nothing has to change later if a new path turns out to have a NAT on it ([RFC 4555 §3.3](https://www.rfc-editor.org/rfc/rfc4555.html#section-3.3)).

strongSwan moves before it knows whether the peer supports MOBIKE, since the two only tell each other in IKE_AUTH. The practical consequence is that a firewall in front of a gateway must allow UDP 4500 as well as 500, even for two sites with fixed public addresses ([strongSwan, MOBIKE](https://docs.strongswan.org/docs/latest/features/mobike.html)).

The MOBIKE specification was edited by P. Eronen of Nokia and published in June 2006 ([RFC 4555](https://www.rfc-editor.org/rfc/rfc4555.html)).

</details>

Now the kernel's view: the `out` policy you predicted, and the SA it points at.

```bash on:hq
ip xfrm policy
ip xfrm state
```

```vendors
ios-xe:
  cmd: show crypto ipsec sa
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/security/s1/sec-s1-cr-book/sec-cr-s3.html
junos:
  cmd: show security ipsec security-associations detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-security-ipsec-security-associations.html
```

```text
src 10.1.0.0/24 dst 10.2.0.0/24
	dir out priority 375423
	tmpl src 198.51.100.2 dst 203.0.113.2
		proto esp spi 0xca35bbca reqid 1 mode tunnel
src 10.2.0.0/24 dst 10.1.0.0/24
	dir fwd priority 375423
	tmpl src 203.0.113.2 dst 198.51.100.2
		proto esp reqid 1 mode tunnel
src 10.2.0.0/24 dst 10.1.0.0/24
	dir in priority 375423
	tmpl src 203.0.113.2 dst 198.51.100.2
		proto esp reqid 1 mode tunnel
```

Below these, `charon`'s `socket in` and `socket out` policies (for all addresses) let its own IKE packets through unencrypted. There is one tunnel policy per direction:

- `out` for packets `hq` sends into the tunnel;
- `in` for decrypted packets addressed to `hq` itself;
- `fwd` for decrypted packets `hq` forwards onward to its LAN.

The policy's template (`tmpl`) says "wrap in ESP tunnel mode between `198.51.100.2` and `203.0.113.2`". Its SPI matches the `out` SPI `swanctl` showed.

`charon` also adds a route in routing table 220. With it, traffic that `hq` itself sends uses its LAN address as the source, and so matches the policy. `ip route show table 220` shows `10.2.0.0/24 via 198.51.100.1 dev eth2 proto static src 10.1.0.1`.

```show
title: The SPI tells branch which key to use
text: hq's kernel policies, and the child SA they point at, as Part 3's commands print them.
simplifies: The socket policies and the selectors' priority are left out; packet counts are swanctl's, read 4 s after the tunnel came up.
scene:
  type: table
  refs: {"hq: policies (ip xfrm policy)": {uses SA: "hq: tunnel keys (SA lans)"}}
  from: "wan-ipsec-site-to-site, ip xfrm policy and swanctl --list-sas on hq"
tables:
  "hq: policies (ip xfrm policy)":
    columns: [direction, src, dst, uses SA]
    rows:
      - [out, 10.1.0.0/24, 10.2.0.0/24, ca35bbca]
      - [fwd, 10.2.0.0/24, 10.1.0.0/24, reqid 1]
      - [in, 10.2.0.0/24, 10.1.0.0/24, reqid 1]
  "hq: tunnel keys (SA lans)":
    columns: [key number (SPI), direction, reqid, packets]
    rows:
      - [ca35bbca, out, "1", "2"]
      - [c6d1bd4e, in, "1", "2"]
simulate:
  - caption: pc1's packet from 10.1.0.10 to 10.2.0.10 reaches hq. The routing table says eth2; the out policy matches its source and destination.
    mark: {"hq: policies (ip xfrm policy)": {out: info}}
  - caption: The out policy's template says ESP in tunnel mode, reqid 1, SPI 0xca35bbca. That is the out SA, the one whose key hq encrypts with.
    mark: {"hq: policies (ip xfrm policy)": {out: ok}, "hq: tunnel keys (SA lans)": {ca35bbca: ok}}
  - caption: The SPI, the key's number, is in the ESP header in the clear. branch chose that number during IKE_AUTH, so one lookup on branch finds the key to decrypt with.
    mark: {"hq: tunnel keys (SA lans)": {ca35bbca: {key number (SPI): ok}}}
  - caption: "The way back: branch's packets carry c6d1bd4e, hq's in SA. The fwd and in policies name no SPI, only reqid 1: after decrypting, hq checks the inner addresses against fwd (to its LAN) or in (to hq itself)."
    mark: {"hq: policies (ip xfrm policy)": {out: null, fwd: ok, in: ok}, "hq: tunnel keys (SA lans)": {ca35bbca: null, c6d1bd4e: ok}}
```

### What happened

Two lookups decide a packet's fate on `hq`. The routing table picks the egress interface, and the IPsec policy decides whether the packet gets encrypted on the way. That is the defining property of a **policy-based VPN**: the tunnel isn't an interface, it's a rule. It works well for a fixed pair of subnets, and on Cisco routers the object that configures it is called a "crypto map".

Its limits show as soon as networks change. Every new subnet is a new pair of traffic selectors on both sides, and a routing protocol can't run "over" a rule. The next lab fixes both.

Cisco lists the same complaints about its crypto maps in a paper that asks customers to move away from them: access lists that must be updated whenever a network is added or removed, a "combinatory explosion" of source and destination pairs, and no support for multicast ([Cisco, migration to virtual tunnel interfaces](https://www.cisco.com/c/en/us/products/collateral/ios-nx-os-software/ios-ipsec/white-paper-c11-744879.html)).

> **Think about it:** if the branch adds a second LAN, `10.20.0.0/24`, what has to change on `hq` and on `branch` for `pc1` to reach it?

```quiz
question: "A packet arrives at branch with SPI ca35bbca. What does branch use the SPI for?"
choices:
  - text: "To find the SA, and so the key and algorithm, that decrypts the packet"
    correct: true
    why: "The receiver chose that SPI during IKE; one lookup finds the right SA."
  - text: "To decide which LAN host the packet is for"
    why: "The inner destination address, inside the encrypted part, decides that; the SPI only selects keys."
  - text: "To detect replayed packets"
    why: "Replays are caught by the sequence number next to the SPI, not by the SPI itself."
```
```quiz
question: "A packet arrives on branch's Internet link in the clear, with source 10.1.0.10 and destination 10.2.0.10. What happens?"
choices:
  - text: "branch forwards it to pc2, since the addresses match the tunnel's selectors"
    why: "Matching selectors is exactly why it's refused: the fwd policy says such packets must have been decrypted from the SA."
  - text: "branch drops it, because the fwd policy requires that packet to arrive through ESP"
    correct: true
    why: "Policies are checked on the way in as well as out, so spoofed cleartext can't bypass the tunnel."
  - text: "branch encrypts it and sends it back to hq"
    why: "Encryption applies to packets leaving through an out policy; this packet is arriving."
```

## Summary

- IPsec gives IP packets confidentiality, integrity and authentication. In a site-to-site VPN the gateways do the work, so each LAN still carries the traffic in the clear.
- IKE and packet encryption are two jobs. On Linux, charon agrees on keys with the peer, and the kernel's XFRM framework encrypts and decrypts the packets.
- IKEv2 needs two exchanges. IKE_SA_INIT agrees on algorithms and a shared secret, and IKE_AUTH proves identities and creates the first child SA.
- In a policy-based VPN, traffic selectors decide what gets encrypted. Both gateways must describe the same traffic, and the inbound policies drop packets that should have been encrypted but weren't.
- In ESP tunnel mode the whole original packet is encrypted and put inside a new packet between the gateways. Only the gateways' addresses, the SPI and the sequence number stay visible.
- The wrapping makes every packet bigger. With this lab's cipher, the largest inner packet that fits in 1500 bytes is 1446 bytes.
- You built the tunnel with trap policies. The first ping matched a policy with no SA, so the kernel dropped it and asked charon for keys, and one IKE exchange set up both directions.
- You matched the outbound SPI in the kernel's policy with the one strongSwan lists. The receiver chose that number and uses it to find the right key.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Security Association (SA) | One agreement: packets in this direction use this algorithm with this key | Security associations and the SPI |
| IKE SA | The protected channel the two IKE daemons use to talk to each other | Security associations and the SPI |
| Child SA | The keys for the user traffic, really a pair with one SA per direction | Security associations and the SPI |
| Security Parameter Index (SPI) | A 32-bit number, chosen by the receiver and sent in the clear, that identifies the SA | Security associations and the SPI |
| XFRM | Linux's IPsec framework, which encrypts and decrypts packets in the kernel | Two jobs, two pieces of software |
| Tunnel mode | The whole original packet is encrypted and put inside a new IP packet between the gateways | ESP: what an encrypted packet looks like |
| Integrity Check Value (ICV) | The tag at the end of an ESP packet that shows whether it was changed | ESP: what an encrypted packet looks like |
| Traffic selectors | The source and destination ranges a policy protects, negotiated by IKEv2 | Policies and traffic selectors: which packets get protected |
| Policy-based VPN | A VPN in which a list of IPsec policies, not an interface, decides what is encrypted | Policies and traffic selectors: which packets get protected |
| Pre-Shared Key (PSK) | A password-like secret both sides know and prove without sending it | IKEv2 in four messages |
| Trap | A policy installed without an SA; the first matching packet starts IKE | Part 2: build the tunnel |
| MOBIKE | The IKEv2 extension that moves existing SAs to a new address; it also makes IKE use port 4500 early | Part 3: read the SAs and the policies |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check wan-ipsec-site-to-site
```

## Security lens

- The pre-shared key is the whole secret: anyone who learns `lab-only-psk-hq-branch` and can reach UDP 500 on `hq` can pose as the branch. Real deployments use long random keys per peer, or certificates.
- An attacker on the path sees the gateways' addresses, packet sizes and timing, but not the inner addresses or data. ESP can hide sizes too, with extra padding inside the encrypted part ([RFC 4303 §2.7](https://www.rfc-editor.org/rfc/rfc4303.html#section-2.7)). strongSwan leaves that off by default (its Traffic Flow Confidentiality (TFC) padding option defaults to 0), and padding adds bytes to every packet.
- Replayed or altered ESP packets are dropped: the sequence number and the integrity check value catch them. `ip -s xfrm state` counts replay and integrity failures.
- A packet that arrives in the clear but claims a branch source address is refused by the `fwd` policy, so the tunnel can't be bypassed by spoofing.

## Further consideration

1. Both sides use `start_action = trap`. What happens if both send a first packet at the same moment, and how does IKEv2 cope with two IKE SAs for the same pair?
2. Why does the receiver, not the sender, choose the SPI?
3. The `in` and `fwd` policies drop cleartext packets that claim a branch source. Which other protection on `hq` would you still want, and why isn't the policy check enough on its own?

## Reference

- [RFC 7296 §1.2, §2.9](https://www.rfc-editor.org/rfc/rfc7296.html#section-1.2): IKEv2 initial exchanges; which notifications stop the IKE SA and which only the child SA; traffic selector negotiation and narrowing
- [RFC 4301 §4.4](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.4): the security policy and SA databases; the ordered policy database, §4.4.1 (Introduction)
- [RFC 4303 §2](https://www.rfc-editor.org/rfc/rfc4303.html#section-2): ESP packet format; padding alignment, pad length and next header 4 for IPv4 (§2.4–2.6)
- [RFC 4106](https://www.rfc-editor.org/rfc/rfc4106.html): AES-GCM in ESP; IV (§3.1), nonce and salt (§4, §8.1), what the tag covers (§5)
- [RFC 4555](https://www.rfc-editor.org/rfc/rfc4555.html): MOBIKE
- [strongSwan swanctl.conf](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html): every connection and child option used here
- [strongSwan: route-based and policy-based VPNs](https://docs.strongswan.org/docs/latest/features/routeBasedVpn.html): how charon installs policies and routes
- [Linux net/xfrm/xfrm_algo.c, crypto/seqiv.c](https://github.com/torvalds/linux/blob/v6.8/net/xfrm/xfrm_algo.c): `rfc4106(gcm(aes))` uses the `seqiv` IV generator
- [Linux net/xfrm/xfrm_policy.c, xfrm_state.c, xfrm_sysctl.c](https://github.com/torvalds/linux/tree/v6.8/net/xfrm): lowest priority wins, acquire state, `xfrm_larval_drop` = 1 and `xfrm_acq_expires` = 30 defaults
- S. Kent and K. Seo, [RFC 4301 §4.1 and §4.4](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.1), "Security Architecture for the Internet Protocol", December 2005: why gateways use tunnel mode, and why the policy table is separate from routing
- J. Touch, L. Eggert and Y. Wang, [RFC 3884 §2](https://www.rfc-editor.org/rfc/rfc3884.html#section-2), September 2004: securing the links of a virtual network is not end-to-end security
- [RFC 8221 §3](https://www.rfc-editor.org/rfc/rfc8221.html#section-3): why manual keying is discouraged; [RFC 4106 §2](https://www.rfc-editor.org/rfc/rfc4106.html#section-2): why AES-GCM in ESP needs automated key management
- P. Savola, [RFC 4459 §3](https://www.rfc-editor.org/rfc/rfc4459.html#section-3), April 2006: four ways to handle packets that a tunnel makes too big
- P. Eronen, [RFC 4555 §1.1 and §3.3](https://www.rfc-editor.org/rfc/rfc4555.html#section-1.1), June 2006, and [strongSwan: MOBIKE](https://docs.strongswan.org/docs/latest/features/mobike.html): what MOBIKE is for, and why IKE moves to port 4500 even without a NAT
- [RFC 4303 §2.7](https://www.rfc-editor.org/rfc/rfc4303.html#section-2.7): padding that hides packet sizes; the strongSwan default is in the swanctl.conf page above
- David S. Miller, [Linux commit 14e50e57](https://github.com/torvalds/linux/commit/14e50e57aedb2a89cf79b77782879769794cab7b), May 2007: dropping packets while an SA is negotiated
- [strongSwan: About](https://www.strongswan.org/about.html): the project's history, and its start as a fork of FreeS/WAN (Introduction)
- [Cisco: Migration to IPsec Virtual Tunnel Interface](https://www.cisco.com/c/en/us/products/collateral/ios-nx-os-software/ios-ipsec/white-paper-c11-744879.html), section 1: the limits of crypto maps
- R. Atkinson, [RFC 1825](https://www.rfc-editor.org/rfc/rfc1825.html), "Security Architecture for the Internet Protocol", August 1995: "an encrypted IP tunnel among all the company's sites" (§5.1) (Introduction)
- Amazon Web Services, [What is AWS Site-to-Site VPN?](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPC_VPN.html): IPsec VPN connections, with IKEv2 and NAT traversal among the features (Introduction)
- Microsoft, [What is Azure VPN Gateway?](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-about-vpngateways): a site-to-site connection is an IPsec/IKE VPN tunnel (Introduction)
- Google Cloud, [Cloud VPN overview](https://cloud.google.com/network-connectivity/docs/vpn/concepts/overview): Cloud VPN connects a peer network through an IPsec VPN connection (Introduction)
