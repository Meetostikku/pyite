# Hardening BGP sessions

## Introduction

**What it is.** Every Border Gateway Protocol (BGP) session is an ordinary Transmission Control
Protocol (TCP) connection, and the checks on routes that earlier labs built don't help if someone can
simply knock that connection down. Session hardening protects the connection itself: a distance
check on each packet, a signature on each segment, and, at the customer edge, a filter for address
space that should never be routed at all.

**Where it came from.** `inet-primer` told why BGP trusts what its neighbors say; this lab is about
trusting who is speaking. Part 1 tells how, in 2004, Paul Watson showed that forging a reset was far
easier than people assumed. The attack wasn't new in 2004. Resets against BGP had been known since
1998, and were the reason TCP-MD5 was created. When Convery presented the attack to network operators
in 2003, the analysis still assumed an attacker must cover all 2^32 sequence numbers
([Request for Comments (RFC) 4953 §1](https://www.rfc-editor.org/rfc/rfc4953.html#section-1)).

**Where this lab fits.** This is the third hands-on lab of the Internet edge module, after
`inet-rpki-rov` and `inet-route-leaks` checked the routes on a session. Here you attack your own
session from two hops away and close the holes one layer at a time. `inet-bmp-monitoring` comes next
and watches what the sessions carry.

## Before you start

<!-- only: srl -->
- `bgp-ebgp-fundamentals-fsm-session`: how two routers open a Border Gateway Protocol (BGP) session over
<!-- /only -->
<!-- only: frr -->
- `bgp-ebgp-fundamentals-fsm-session-frr`: how two routers open a Border Gateway Protocol (BGP) session over
<!-- /only -->
  Transmission Control Protocol (TCP) port 179, the states it passes through, and how to read a
  neighbor's state.
<!-- only: srl -->
- `inet-route-leaks`: filtering what a customer may send you with prefix lists and route-maps.
<!-- /only -->
<!-- only: frr -->
- `inet-route-leaks-frr`: filtering what a customer may send you with prefix lists and route-maps.
<!-- /only -->
- General networking: what a TCP port, sequence number and acknowledgment are, what an IPv4 prefix
  length means, and how to read a packet capture.

## Scenario

You run `edge` (Autonomous System (AS) 65001). Your customer `cust` (AS 65010) connects to you directly, and you peer
with `far` (AS 65002). Somewhere behind `far` sits `mallory`, two router hops away from you, who
would like to knock your customer offline.

Your BGP sessions work, and that's the problem: they trust whatever arrives. In this lab you'll
attack your own session from `mallory`, then close the holes one at a time. You'll also clean up
what your customer sends you, because the customer's router is sloppy too.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | you (FRR) | 65001 | lo `10.255.0.1`; eth1 `10.0.1.0/31` → cust; eth2 `10.0.2.0/31` → far; eth3 `192.168.1.1/24` → client |
<!-- only: srl -->
| `cust` | your customer (SR Linux) | 65010 | system0 `10.255.0.10`; e1-1 `10.0.1.1/31`; e1-2 `203.0.113.1/24` → office |
<!-- /only -->
<!-- only: frr -->
| `cust` | your customer (FRR) | 65010 | lo `10.255.0.10`; eth1 `10.0.1.1/31`; eth2 `203.0.113.1/24` → office |
<!-- /only -->
| `far` | a peer (FRR) | 65002 | lo `10.255.0.2`; eth1 `10.0.2.1/31`; eth2 `198.51.100.1/24` |
| `mallory` | attacker behind far | | `198.51.100.66` |
| `client`, `office` | hosts | | `192.168.1.10`, `203.0.113.10` |

The lab uses the documentation ranges (`203.0.113.0/24`, `198.51.100.0/24`) as stand-ins for
public space. On the real Internet you would filter those too.

## Concepts for this lab

BGP runs over an ordinary TCP connection to port 179. Tools that
check the routes inside BGP, such as Resource Public Key Infrastructure (RPKI) or BGP roles, can't
help if an attacker can simply knock that TCP connection down. They also can't stop a customer
from sending you address space that should never be routed. This lab adds four layers of session
and edge hygiene:

| Layer | What it stops | Part |
|---|---|---|
| Exact-sequence reset checks (already in the kernel) | most blind guesses, but not a right one | 1 |
| A distance check on each packet | packets from more than one hop away | 2 |
| A signature on each segment | packets from anyone without the shared key | 3 |
| A bogon filter | address space that must never be routed | 4 |

### Blind TCP RST injection and exact-sequence checks

**The plain idea.** A TCP connection ends at once when it receives a segment with the **Reset
(RST)** flag set, as long as the segment looks like it belongs to the connection. "Looks like it
belongs" means two things:

- the 4-tuple matches: source Internet Protocol (IP) address, destination IP address, source port
  and destination port;
- the sequence number is acceptable.

Original TCP accepted a reset with any sequence number inside the receive window. That made blind
guessing practical against long-lived BGP sessions (Request for Comments (RFC) 4953). "Blind"
means the attacker is off the path and never sees the traffic.

Most connections hide behind those numbers well enough. A web download is over in seconds, between
a client nobody has heard of and a random port. A BGP session is the opposite: both routers'
addresses are easy to work out, one port is always 179, and the connection stays up for months. The
damage is larger too, because a router that loses the connection may throw away every route it
learned over it ([RFC 4953 §2.2](https://www.rfc-editor.org/rfc/rfc4953.html#section-2.2)).

The window check wasn't careless. It let TCP ignore stray resets from old connections. What changed
was the network around it: faster links needed bigger receive windows, and a bigger window is a
bigger target ([RFC 4953 §2.4](https://www.rfc-editor.org/rfc/rfc4953.html#section-2.4)).

Modern stacks follow RFC 5961 §3. They accept a reset at once only if its sequence number is
**exactly** the next byte expected (`RCV.NXT`). A reset that is inside the window but not exact
draws a Challenge Acknowledgment (ACK) instead of a teardown. That raises the bar but doesn't
close the hole: an attacker who learns or guesses the number can still kill an unprotected
session. Part 1 shows it.

Why answer a near miss instead of ignoring it? A genuine reset can arrive out of order, so its
number is in the window but not exact. The challenge asks the peer, "did you mean that?" If the peer
really has closed, it no longer knows the connection and replies with a second reset, this time with
the exact number. A forger off the path never sees the question
([RFC 5961 §3.2](https://www.rfc-editor.org/rfc/rfc5961.html#section-3.2)).

<!-- only: frr -->
<details class="deeper"><summary>Going deeper: how many guesses a blind reset takes</summary>

The sequence number is 32 bits: about 4.3 billion values. Before RFC 5961, any reset whose sequence
number fell inside the receiver's window was accepted. With a 64-kilobyte window, one guess in every
65,536 values works, so an attacker needs at most 2^32 ÷ 2^16 = 65,536 packets. Window scaling makes it worse: a 1-megabyte window needs only 4,096 guesses.

The attacker also needs the four-tuple. For BGP, three parts are public: both addresses (the
peering link is in the documentation or a traceroute) and one port, 179. The other port is the
client's ephemeral port. RFC 4953 §2 points out there are only about 65,000 possible values, few
enough to try them all, so it adds work but no real protection. Paul Watson's 2004 talk "Slipping in
the Window" is what showed that one reset anywhere in the window was enough.

RFC 5961 changes the rule. A reset that's in the window but not exact draws a **challenge ACK**: the
receiver sends an ACK with its real expected sequence number to the real peer. A genuine peer that
really did reset answers with a reset at the exact number; a blind attacker never sees the
challenge. So the attacker now needs the exact value, a 1 in 4.3 billion guess. A synchronize (SYN)
segment on an established connection gets the same treatment.

Linux rate-limits challenge ACKs. In 2016 its global
limit of 100 per second turned out to leak whether a guess was in the window (CVE-2016-5696). The
fix raised that limit and randomized it, and current kernels leave the global limit off by default, keeping only
a per-socket one. The limit itself was a recommended safety measure: RFC 5961 suggested throttling
challenge ACKs, while noting that its authors knew of no way to exploit leaving it out
([RFC 5961 §7](https://www.rfc-editor.org/rfc/rfc5961.html#section-7)).

The lesson: TCP's own checks keep getting better, but they rest on the attacker guessing badly. The
next two protections, a distance check and a signature, test something a distant attacker can't
produce, however many guesses it gets.

</details>

<!-- /only -->
### Generalized TTL Security Mechanism (GTSM, RFC 5082)

**The plain idea.** Every packet carries a Time to Live (TTL) that each router lowers by one, so
the TTL on arrival tells you how far a packet traveled.

<!-- only: srl -->
The problem GTSM was designed for is wider than resets: a router's Central Processing Unit (CPU) is a
scarce resource, and a flood of plausible-looking BGP packets can exhaust it. The RFC says that
cryptographic techniques can protect routing from many attacks, but that many CPU-overload attacks
can be prevented by a much simpler mechanism, one that sorts packets before they reach the scarce
resource ([RFC 5082 §1, §2](https://www.rfc-editor.org/rfc/rfc5082.html#section-1)).
<!-- /only -->
<!-- only: frr -->
The problem GTSM was designed for is wider than resets: a router's Central Processing Unit (CPU) is slow compared with its
links, so a flood of plausible-looking BGP packets can exhaust it. The RFC notes that cryptography
can protect the routing protocol, yet many CPU-overload attacks can be prevented by a much simpler
test, applied before the packet reaches the scarce resource
([RFC 5082 §1, §2](https://www.rfc-editor.org/rfc/rfc5082.html#section-1)). The lesson's reading: checking
each forged signature would itself cost CPU.
<!-- /only -->

Classic external BGP (eBGP) sends its packets with TTL `1`, so they can't travel past a directly
connected link. That stops *your* packets from going far. It does nothing to stop a remote
attacker from sending packets *to* you. **GTSM** (RFC 5082 §3) flips the logic:

- Both directly connected peers send BGP packets with **TTL `255`**, the maximum 8-bit value.
<!-- only: srl -->
- Each receiver accepts only packets that arrive with **TTL `255`** (RFC 5082 §2.2 and §3).
  FRR's `ttl-security hops N` generalizes this to `TTL ≥ 255 - N + 1`, so `hops 1` means exactly
  `255`. Other vendors' commands may count hops differently. Check the platform's documentation
  before matching numbers across vendors.
<!-- /only -->
<!-- only: frr -->
- Each receiver requires incoming packets on that session to arrive with `TTL ≥ 255 - hops + 1`.
  For a 1-hop directly connected peer (`hops 1`), the minimum accepted TTL is **`255`**.
<!-- /only -->

<!-- only: srl -->
Every router along a path decrements TTL by `1`, and no router can increment it. RFC 5082 §5.1 calls a TTL of `255` impossible to engineer from a location that is not directly connected, as long as no tunnel delivers the packet and no router on the path is compromised. An
attacker one router away is limited to `254`.
<!-- /only -->
<!-- only: frr -->
Every router along a path decrements TTL by `1`. RFC 5082 §5.1 calls a TTL of `255` impossible to
engineer from a location that is not directly connected, as long as no tunnel delivers the packet
and no router on the path is compromised. An attacker one router away is limited to `254`.
<!-- /only -->

On Linux/FRR, `ttl-security hops 1` sets the `IP_MINTTL` socket option in the kernel. The
kernel then discards low-TTL packets before TCP processes them, and counts each one in
`TcpExtTCPMinTTLDrop` (shown by `nstat`).

The trick needed no new packet field and no change to BGP, only two routers that agree on a number.

GTSM rests on a few assumptions, and each one is a limit
<!-- only: srl -->
([RFC 5082 §2.2, §5](https://www.rfc-editor.org/rfc/rfc5082.html#section-5)):
<!-- /only -->
<!-- only: frr -->
([RFC 5082 §2, §2.2, §5, §6](https://www.rfc-editor.org/rfc/rfc5082.html#section-5)):
<!-- /only -->

<!-- only: srl -->
- **Neighbors are adjacent.** The RFC describes only the single-hop case. For sessions over several
  hops it calls the protection small and hard to quantify
  ([RFC 5082 §5.5](https://www.rfc-editor.org/rfc/rfc5082.html#section-5.5)).
<!-- /only -->
<!-- only: frr -->
- **Neighbors are adjacent.** The RFC specifies only the directly connected case. A check over
  several hops is described only in a non-normative appendix, and anyone inside that distance passes it.
<!-- /only -->
- **Every router on the way lowers the TTL.** A tunnel that ends on your router can deliver a packet
  whose inner TTL is still 255.
- **Directly connected networks are trusted.** The check measures distance, not which link the
  packet came in on. An attacker attached to any of your interfaces is as close as your neighbor,
  unless you also filter forged source addresses there.
<!-- only: srl -->
- **Both ends are configured by hand.** There is no negotiation, and it stays off by default so that
  unmodified neighbors keep working ([RFC 5082 §3](https://www.rfc-editor.org/rfc/rfc5082.html#section-3)). Part 2 shows what happens when
<!-- /only -->
<!-- only: frr -->
- **Both ends are configured by hand.** There is no negotiation
  ([§2.1](https://www.rfc-editor.org/rfc/rfc5082.html#section-2.1)), and it stays off by default so that
  unmodified neighbors keep working ([§3](https://www.rfc-editor.org/rfc/rfc5082.html#section-3)). Part 2 shows what happens when
<!-- /only -->
  only one end turns it on.

### TCP-MD5 (RFC 2385) and TCP Authentication Option (TCP-AO) (RFC 5925)

<!-- only: srl -->
GTSM checks only how far a packet has traveled, and the RFC says it is not a substitute for authentication (RFC 5082 §1). Cryptographic authentication shows that a packet came from someone who holds the shared key.
<!-- /only -->
<!-- only: frr -->
GTSM checks only how far a packet has traveled, and the RFC says it is not a substitute for
authentication ([RFC 5082 §1](https://www.rfc-editor.org/rfc/rfc5082.html#section-1)). Cryptographic
authentication shows that a packet came from someone who holds the shared key.
<!-- /only -->

You might expect encryption of the BGP data, as on a website, to do this job. It can't. Transport
Layer Security (TLS) protects what TCP carries, not TCP itself, so a forged reset would still kill
the connection underneath it. The signature has to sit in the TCP header, where it covers every
segment, resets included ([RFC 5925 §1.2](https://www.rfc-editor.org/rfc/rfc5925.html#section-1.2)).

**TCP-MD5** (RFC 2385) adds **TCP Option 19**:

- **Format.** It is 18 bytes: kind `19`, length `18`, and a 16-byte Message Digest 5 (MD5) hash. The
  hash covers the IP pseudo-header, the TCP header (without its options), the payload and a shared
  secret password.
- **Check.** The kernel silently drops any segment with a missing or wrong digest. It counts
  `TcpExtTCPMD5NotFound` (missing option) or `TcpExtTCPMD5Failure` (wrong digest) in `nstat`.
<!-- only: srl -->
- **Weakness.** MD5 is weak, and nothing in the option says which key was used, so a key change can lose
  segments in transit unless both ends switch at nearly the same moment
  ([RFC 5925 §1.3](https://www.rfc-editor.org/rfc/rfc5925.html#section-1.3)). A 2013 Internet Engineering Task Force (IETF) analysis
  notes that most routers with static keys have never had them changed, the usual reason being the
  difficulty of coordinating the change between two routers
<!-- /only -->
<!-- only: frr -->
- **Weakness.** MD5 is weak, and nothing in the option says which key was used, so segments can
  be lost, or several keys tried, while the two ends change the key
  ([RFC 5925 §1.3](https://www.rfc-editor.org/rfc/rfc5925.html#section-1.3)). A 2013 analysis published as an RFC notes
  that most routers configured with static keys have never had the key changed, and gives the
  difficulty of coordinating the change between a pair of routers as the common reason
<!-- /only -->
  ([RFC 6952 §2.2](https://www.rfc-editor.org/rfc/rfc6952.html#section-2.2)).

**TCP-AO** (RFC 5925, RFC 5926) replaces TCP-MD5 with **TCP Option 29**. It supports modern Message
Authentication Codes, such as HMAC-SHA-1-96, built on the Secure Hash Algorithm 1 (SHA-1), and
AES-128-CMAC-96, built on the Advanced Encryption Standard (AES). It carries a **KeyID** (the key that
signed this segment) and an **RNextKeyID** (the key the sender wants to receive next), so peers can
roll to a new key without resetting the BGP session.
<!-- only: frr -->

<details class="deeper"><summary>Going deeper: inside TCP-AO</summary>

TCP-AO is configured with **Master Key Tuples**: each has a secret, a SendID and RecvID (one
byte each, the KeyID values on the wire), an algorithm, and the connection it applies to. The
master key is never used directly. For every connection, each side derives **traffic keys** from the
master key, both addresses, both ports and both initial sequence numbers (RFC 5925 §5.2, RFC 5926 §3.1). So a
segment recorded on one connection can't be replayed into the next, even with the same addresses
and ports, which TCP-MD5 could not promise.

The option is kind `29`, length `16` with the usual 12-byte authentication code: kind, length,
KeyID (the key that signed this segment), RNextKeyID (the key the sender wants to *receive* with
next), then the code.
Key rollover is a handshake carried in ordinary segments: configure the new tuple on both ends, one
side sets RNextKeyID to it, the other starts signing with it, and the old tuple can be removed once
nothing uses it. No reset, no flap.

The algorithms are HMAC-SHA-1-96 and AES-128-CMAC-96 (RFC 5926), with more allowed. Linux gained
TCP-AO in kernel 6.7 (January 2024). TCP-AO and TCP-MD5 can't both protect one connection.

Two choices in this design have reasons on record:

- **Why two mandatory algorithms?** The one based on Secure Hash Algorithm 1 (SHA-1) was already
  widely deployed. The one based on the Advanced Encryption Standard (AES) was considered stronger but
  less common. Requiring both pushes vendors to build the second, and leaves a fallback if the first is
  ever broken ([RFC 5926 §4](https://www.rfc-editor.org/rfc/rfc5926.html#section-4)).
- **Why no automatic key exchange?** The first segments of a connection don't have enough option space
  left for one ([RFC 5925 §1](https://www.rfc-editor.org/rfc/rfc5925.html#section-1)). Keys still have to reach both routers some other way.

It shares one weakness with MD5: a rebooted router has lost its keys for the old connection, so
its resets are ignored. The RFC's answer is keepalives, plus BGP graceful restart
([RFC 5925 §7.7](https://www.rfc-editor.org/rfc/rfc5925.html#section-7.7)).

</details>
<!-- /only -->

```figure
type: header
title: TCP MD5 Signature option, kind 19
note: "Layout from RFC 2385 §3."
fields:
  - {name: Kind, bits: 8, value: 19, about: "19 means MD5 Signature"}
  - {name: Length, bits: 8, value: 18, about: "Whole option in bytes"}
  - {name: MD5 Digest, bits: 128, highlight: true, about: "MD5 over the TCP pseudo-header, header, data and the shared password"}
```

### Bogons, martians and prefix-list evaluation

**The plain idea.** Some addresses should never show up in the public Internet's routing table. A
**bogon** is such a prefix: unallocated space, or a special-purpose block reserved by RFC 6890.
The ones this lab filters:

| Prefix | What it is |
|---|---|
| `0.0.0.0/0` | the default route |
| `0.0.0.0/8` | "this host" |
| `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16` | private space (RFC 1918) |
| `100.64.0.0/10` | Carrier-Grade Network Address Translation (CGNAT) space (RFC 6598) |
| `127.0.0.0/8` | loopback |
| `169.254.0.0/16` | link-local |
| `224.0.0.0/3` | multicast and reserved |

Why filter by list at all? BGP itself doesn't tell a router which blocks everyone has agreed never
to route, as the private ranges your customer sends you in Part 4 show. That knowledge lives in a registry kept by the Internet Assigned Numbers Authority (IANA),
<!-- only: srl -->
which since RFC 6890 in 2013 records in one place whether each special block is meant to be reachable
globally. The operations guide's rule is short: if the registry says it isn't global, discard it on
Internet sessions ([RFC 7454 §6.1.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.1)).
<!-- /only -->
<!-- only: frr -->
which since RFC 6890 in 2013 lists the special blocks in one place, with a "Global" flag for each
([RFC 6890 §2.2.1](https://www.rfc-editor.org/rfc/rfc6890.html#section-2.2.1)). The operations guide's
rule is short: if the registry says a block is not global, discard it on Internet sessions
([RFC 7454 §6.1.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.1)).
<!-- /only -->

<!-- only: srl -->
Edge routers also commonly drop IPv4 prefixes longer than `/24` (RFC 7454 §6.1.3).
<!-- /only -->
<!-- only: frr -->
Edge routers also commonly drop IPv4 prefixes longer than `/24`
([RFC 7454 §6.1.3](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.3)).
<!-- /only -->

The 24-bit line is a custom, not a protocol rule. RFC 7454 declines to judge what the right limit is.
It reports that networks generally neither announce nor accept anything longer, and says the value
may change ([RFC 7454 §6.1.3](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.3)). It works because nearly everyone does the same.

An FRR `ip prefix-list` checks its entries in ascending sequence order and stops at the first
match. A route that matches no entry hits an **implicit deny** at the end. Part 4 shows why the
order of the entries matters.

### Reading the `show` and `nstat` output in this lab

- `tcpdump -S` prints **absolute** (not relative) TCP sequence (`seq`) and acknowledgment (`ack`)
  numbers. The `ack` is the exact next sequence number `edge` expects from `cust`.
<!-- only: srl -->
- `show bgp neighbors <ip>` shows `BGP state`, `Last reset`, and, once MD5 is active,
  `Peer Authentication Enabled`. On FRR 10.4.1 it doesn't show GTSM: the line `External BGP
  neighbor may be up to 1 hops away.` reads the same with or without `ttl-security hops 1`. Check
  `show running-config` for the `ttl-security` line instead.
- `nstat -az` displays the absolute values of the Linux kernel's Simple Network Management
  Protocol (SNMP) and TCP counters: `TcpExtTCPMinTTLDrop` for GTSM drops, `TcpExtTCPMD5NotFound`
  for missing MD5 signatures. They are cumulative, counted since the `edge` container started. So
  the tasks reset them before they measure. `nstat -n` prints nothing and saves every counter's
  current value. A later `nstat -z` (no `-a`) prints only how much each one grew since that save.
<!-- /only -->
<!-- only: frr -->
- `show bgp neighbors <ip>` shows `BGP state`, `Last reset` and, once MD5 is active,
  `Peer Authentication Enabled`. FRR prints only a generic "may be up to N hops away" line there,
  the same line with or without GTSM; look for
  `neighbor <ip> ttl-security hops 1` in `show running-config`.
- `nstat -az` displays the Linux kernel's Simple Network Management Protocol (SNMP) and TCP
  counters: `TcpExtTCPMinTTLDrop` for GTSM drops, `TcpExtTCPMD5NotFound` for missing MD5
  signatures. They only ever go up, from the moment the container started. So the tasks reset
  them before they measure. `nstat -n` prints nothing and saves every counter's current value. A
  later `nstat -z` (no `-a`) prints only how much each one grew since that save.
<!-- /only -->
- `received-routes` shows the pre-policy Adj-RIB-In (what the neighbor sent); `routes` shows the
  post-policy accepted routes.

## Part 1 — A BGP session is just a TCP connection

### The problem

Under BGP is an ordinary TCP connection. TCP will tear a connection down for a single reset
(**RST**) segment, if it carries the right addresses, ports and a sequence number the receiver
expects. Nothing in plain TCP proves who sent it.

So anyone who can get a packet to your router can try to forge one. They don't need to see the
traffic. If they guess right, your session drops and every route on it is withdrawn.

### A real one

In 2004, researcher Paul Watson showed that guessing was far easier than people assumed. A
receiver accepted any sequence number inside its window. For a long-lived BGP session with fixed,
<!-- only: srl -->
well-known ports, that shrank the search enormously. The IETF
documented the attack and the defenses in 2007
([RFC 4953](https://www.rfc-editor.org/rfc/rfc4953.html#section-1)). Linux and others now accept a reset only at the exact next sequence number
(RFC 5961), but that only raises the bar.
<!-- /only -->
<!-- only: frr -->
well-known ports, that shrank the search enormously (2004 CanSecWest talk "Slipping in the Window",
cited in RFC 4953). The Internet Engineering Task Force (IETF) published an informational survey of
the attack and its defenses (RFC 4953). Linux and others now accept a reset only at the exact next
sequence number (RFC 5961), but that only raises the bar.
<!-- /only -->

Watson's point was that one packet anywhere in the window is enough. The attacker doesn't have to cover
all 2^32 sequence numbers, so the work is divided by the window size
([RFC 4953 §1](https://www.rfc-editor.org/rfc/rfc4953.html#section-1)). With a 65,535-byte window that is 32,768 packets on average, for an
attacker who already knows the addresses and ports ([RFC 5961 §1.3](https://www.rfc-editor.org/rfc/rfc5961.html#section-1.3)).
<!-- only: srl -->

<details class="deeper"><summary>Going deeper: how many guesses a blind reset really takes</summary>

The attacker must match four things: both addresses (known), the BGP port 179 on one side (known),
the other side's port, and the sequence number.

- **The other port.** One end opened the connection from an ephemeral port. On Linux the default
  range is 32768–60999, about 28,000 choices; a stack that
  picks its port predictably leaves far fewer to try.
- **The sequence number.** Before RFC 5961, any value inside the receive window was accepted. With a
  64-kilobyte window, the 2^32 sequence space splits into about 65,000 slots, so one guess per slot
  covers it. With exact matching, all 2^32 values must be tried per port.
- **Challenge ACK.** An in-window but inexact RST (or Synchronize, SYN) now makes the receiver send an ACK with
  the right numbers to the *real* peer. The real peer ignores it, and the attacker never sees it.

In 2016, Yue Cao and colleagues found that the way Linux limited challenge ACKs made blind in-window
attacks easier (CVE-2016-5696, fixed in Linux 4.7;
[Ubuntu's notice](https://ubuntu.com/security/CVE-2016-5696)). The limit itself was a recommended safety measure: RFC 5961 suggested throttling challenge
ACKs, while noting that its authors knew of no way to exploit leaving it out
([RFC 5961 §7](https://www.rfc-editor.org/rfc/rfc5961.html#section-7)).

The lesson: TCP's own checks keep getting better, but they rest on the attacker guessing badly. GTSM
and authentication test something a distant attacker can't produce, however many guesses it gets.

</details>
<!-- /only -->

### What if mallory guessed right?

**Predict:** `mallory` sits two hops away behind `far` on `eth2`, not on `cust`'s link (`eth1`).
Say `mallory` sends a forged TCP RST that claims to be from `10.0.1.1`, with the right ports and
sequence number. Will `edge` drop it, or tear down `cust`'s session?

In this lab you'll cheat for mallory, reading the numbers off `edge` that a real attacker would
have to guess. On `edge`'s **Shell** tab, catch one packet from the session:

```bash on:edge
tcpdump -S -c1 -nni eth1 'src 10.0.1.0 and dst 10.0.1.1 and tcp port 179 and tcp[tcpflags] & tcp-push != 0' &
sleep 1; vtysh -c 'clear bgp ipv4 unicast 10.0.1.1 soft out' >/dev/null; wait
```

<!-- only: srl -->
```text
IP 10.0.1.0.50092 > 10.0.1.1.179: Flags [P.], seq 3204387739:3204387968, ack 623984663, ...
```
<!-- /only -->
<!-- only: frr -->
```text
IP 10.0.1.0.60126 > 10.0.1.1.179: Flags [P.], seq 1694675178:1694675407, ack 3322873599, ...
```
<!-- /only -->

Read it as `10.0.1.0.<edge port> > 10.0.1.1.<cust port>`. The `ack` value is the sequence number
`edge` expects next from `cust`. Here:

| Value | In this capture | Note |
|---|---|---|
<!-- only: srl -->
| edge port | `50092` | whichever side opened the connection has the random port |
<!-- /only -->
<!-- only: frr -->
| edge port | `60126` | whichever side opened the connection has the random port |
<!-- /only -->
| cust port | `179` | |
<!-- only: srl -->
| next sequence | `623984663` | the `ack` value |
<!-- /only -->
<!-- only: frr -->
| next sequence | `3322873599` | the `ack` value |
<!-- /only -->

Your numbers will differ. Now send **one** forged reset from mallory, with *your* numbers in the
<!-- only: srl -->
order cust port, edge port, sequence:
<!-- /only -->
<!-- only: frr -->
order cust port, edge port, sequence. Be quick: every keepalive `cust` sends moves the number on by 19 bytes.
<!-- /only -->

<!-- only: srl -->
```bash on:mallory
rst-inject 179 50092 623984663
```
<!-- /only -->
<!-- only: frr -->
```bash on:mallory
rst-inject 179 60126 3322873599
```
<!-- /only -->

```on:edge
show bgp neighbors 10.0.1.1
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.1.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 10.0.1.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

<!-- only: srl -->
```text
  BGP state = Idle
  Last reset 00:00:00,  Peer closed the session (n/a)
```
<!-- /only -->
<!-- only: frr -->
```text
  BGP state = Idle
  Connections established 2; dropped 2
  Last reset 00:00:03,  Notification received (Cease/Connection Collision Resolution)
```
<!-- /only -->

<!-- only: srl -->
Right after the reset the state is `Idle`; a couple of seconds later `edge` is trying again and
shows `Active`.
<!-- /only -->
<!-- only: frr -->
The session is down (`dropped` went up by one). The reset reason FRR shows is not the RST itself
but a connection collision it recorded while the two routers set up a new connection. The session
doesn't come straight back: in our three runs it was down for 30, 37 and 58 seconds. **What
happened** below shows what decides that.
<!-- /only -->

<!-- only: srl -->
```show
title: One forged packet ends the session
text: Step through the rst-inject you just ran. mallory sends a reset that claims to come from cust, and edge believes it.
simulate:
  - caption: mallory sends one TCP reset with cust's address 10.0.1.1 as source and your ports and sequence number. far routes it like any packet, and it enters edge on eth2.
    send:
      - {path: [mallory, far, edge], label: "RST src 10.0.1.1 (forged)", color: "#c92a2a", speed: 600, pdu: {proto: TCP RST, Source: "10.0.1.1:179", Destination: "10.0.1.0:50092", Seq: 623984663, TTL: 63}, tag: [Source, Seq]}
  - caption: Addresses, ports and sequence number all match the BGP connection, so edge's TCP accepts the reset and closes it. BGP drops to Active and edge forgets every route from cust.
    ports: {edge:eth1: {text: Active, tone: bad}}
  - caption: cust doesn't know yet. Its next segment reaches a connection edge no longer has, so edge answers with a reset of its own, and cust tears down its side too.
    send:
      - {from: cust, to: edge, label: "BGP KEEPALIVE", color: "#1c7ed6", pdu: {proto: TCP, Source: "10.0.1.1:179", Destination: "10.0.1.0:50092", Flags: PSH ACK}}
      - {from: edge, to: cust, label: "RST: session gone", at: 0.8, color: "#c92a2a", pdu: {proto: TCP RST, Source: "10.0.1.0:50092", Destination: "10.0.1.1:179"}}
    ports: {edge:eth1: {text: reconnecting, tone: warn}}
```
<!-- /only -->
<!-- only: frr -->
Step through what that one packet did:

```show
title: One forged packet ends the session
text: "Mallory sends a reset that claims to come from cust. edge believes it and closes the connection. Start the card and run rst-inject on mallory to watch the real forged reset arrive on edge's far side."
live: {link: "edge:eth2", filter: "tcp port 179", match: "RST", label: "forged RST", color: "#c92a2a", test: false}   # rst-inject needs the ports and sequence number read off edge (Gitea #1509)
start:
  ports:
    edge:eth1: {text: Established, tone: ok}
    cust:eth1: {text: Established, tone: ok}
simulate:
  - caption: mallory sends a TCP reset with source address 10.0.1.1, cust's address, and the ports and sequence number it read from the capture. It travels through far and arrives on edge's ingress interface eth2, two hops away from where cust really is.
    send:
      - {path: [mallory, far, edge], label: "RST src 10.0.1.1 (forged)", color: "#c92a2a", speed: 600, pdu: {proto: TCP RST, Source IP: 10.0.1.1, Destination IP: 10.0.1.0, Source port: "179", Dst port: "60126", Seq: "3322873599"}, tag: [Source IP, Seq]}
  - caption: edge's TCP checks the addresses, the ports and that the sequence number is the one it expects. All match, so it closes the connection and BGP drops to Idle. Nothing checked where the packet came from.
    ports: {edge:eth1: {text: Idle, tone: bad}}
  - caption: edge opens a new connection, but cust never saw the reset and still thinks the old session is up. It answers with a NOTIFICATION, Cease, Connection Collision Resolution, and the outage lasts until cust notices its old connection is dead, up to a minute here (its next KEEPALIVE).
    send:
      - {from: edge, to: cust, label: "new OPEN", color: "#1c7ed6", pdu: {proto: BGP OPEN, Source IP: 10.0.1.0, Destination IP: 10.0.1.1, Dst port: "179"}}
      - {from: cust, to: edge, label: "NOTIFICATION Cease (collision)", color: "#c92a2a", at: 0.7, pdu: {proto: BGP NOTIFICATION, Error code: 6 (Cease), Subcode: 7 (Collision)}, tag: [Subcode]}
```

```show
title: The three numbers mallory needs, and what edge says after
text: Read the numbers off one captured segment, then edge's own account once the forged reset has landed.
simplifies: "The capture filter is shortened (the workbook's also names dst 10.0.1.1); three lines of the neighbor output; mallory's rst-inject runs on another node and is left out."
scene: {type: terminal, host: "root@edge", prompt: "#", from: "inet-session-hardening-frr run (Dec 22), tcpdump on edge eth1 and FRR 10.4.1"}
simulate:
  - caption: "One BGP segment from edge to cust. In this run cust opened the connection, so cust has the random port, 59258, and edge's side is 179. The ack, 3114336684, is the sequence number edge expects next from cust: a reset claiming to be cust must carry exactly that."
    run:
      cmd: "tcpdump -S -c1 -nni eth1 'src 10.0.1.0 and tcp port 179 and tcp[tcpflags] & tcp-push != 0'"
      out: "IP 10.0.1.0.179 > 10.0.1.1.59258: Flags [P.], seq 516505452:516505681, ack 3114336684, ..."
      hl: {"10.0.1.0.179": info, "10.0.1.1.59258": info, "ack 3114336684": warn}
  - caption: "mallory sends one reset with source 10.0.1.1, ports 59258 and 179 and sequence 3114336684. edge's TCP accepts it: dropped goes from 0 to 1 and the session is down. No interface or TTL was checked. The reason edge records is not the RST itself but a connection collision, received while the two routers set up a new connection."
    run:
      cmd: show bgp neighbors 10.0.1.1
      out: |
          BGP state = Idle
          Connections established 1; dropped 1
          Last reset 00:00:05,  Notification received (Cease/Connection Collision Resolution)
      hl: {"BGP state = Idle": bad, "dropped 1": warn}
```
<!-- /only -->

### What happened

`edge` received a reset with the right addresses, ports and sequence number, and closed the
connection, exactly as TCP is designed to. It never asked *where the packet came from*. The
<!-- only: srl -->
forged reset arrived on the wrong interface, from two hops away, and nothing checked. The session
comes back on its own: in three runs on the lab it took 19 to 22 seconds, and in two later runs
under a second and about 5 seconds. But an attacker can repeat this all day.
<!-- /only -->
<!-- only: frr -->
forged reset arrived on the wrong interface, from two hops away, and nothing checked.
<!-- /only -->

<!-- only: srl -->
```show
title: What edge checks on a reset, and what it doesn't
text: Step through a normal BGP segment from cust, then mallory's forged reset with the same numbers.
simulate:
  - caption: A normal segment from cust arrives on eth1. Its source 10.0.1.1, the ports and the sequence number all match the connection.
    send: [{from: cust, to: edge, label: "BGP KEEPALIVE", color: "#1c7ed6", pdu: {proto: TCP, Source: "10.0.1.1:179", Destination: "10.0.1.0:50092", Seq: 623984663, Flags: PSH ACK}, tag: [Seq]}]
    ports: {edge:eth1: {text: Established, tone: ok}}
  - caption: mallory forges a reset with cust's address as source and the exact next sequence number. It enters edge on eth2, two hops away, but TCP never looks at the ingress interface.
    send: [{path: [mallory, far, edge], label: "forged RST", color: "#c92a2a", pdu: {proto: TCP RST, Source: "10.0.1.1:179 (forged)", Destination: "10.0.1.0:50092", Seq: 623984663, TTL at edge: 63}, tag: [Source, Seq]}]
  - caption: Addresses, ports and sequence all match, so the kernel closes the connection. BGP withdraws every route it learned from cust.
    links: {edge:eth1: down}
    ports: {edge:eth1: {text: Active, tone: bad}}
```
<!-- /only -->
<!-- only: frr -->
Run `show bgp neighbors 10.0.1.1` again a few seconds later and the reason changes to
`Notification received (Cease/Connection Collision Resolution)`. `cust` never saw the reset, so
it still believes the old session is up, and it turns away `edge`'s new connection (RFC 4271
§6.8). `edge` keeps trying, after 2, 4, 8 and 16 seconds in our capture, and every new connection
gets the same collision `NOTIFICATION`.
<!-- /only -->

<!-- only: srl -->
```show
title: The three numbers mallory needs, and what edge says after
text: Read the numbers off one captured segment, then edge's own account once the forged reset has landed.
simplifies: "The capture filter is shortened (the workbook's also names dst 10.0.1.1); two lines of the neighbor output; mallory's rst-inject runs on another node and is left out."
scene: {type: terminal, host: "root@edge", prompt: "#", from: "inet-session-hardening, tcpdump on edge eth1 and FRR 10.4 show bgp neighbors"}
simulate:
  - caption: "One BGP segment from edge to cust. edge opened the connection, so it has the random port, 50092; cust's side is 179. The ack, 623984663, is the sequence number edge expects next from cust: a reset claiming to be cust must carry exactly that."
    run:
      cmd: "tcpdump -S -c1 -nni eth1 'src 10.0.1.0 and tcp port 179 and tcp[tcpflags] & tcp-push != 0'"
      out: "IP 10.0.1.0.50092 > 10.0.1.1.179: Flags [P.], seq 3204387739:3204387968, ack 623984663, ..."
      hl: {"10.0.1.0.50092": info, "10.0.1.1.179": info, "ack 623984663": warn}
  - caption: mallory sends one reset with source 10.0.1.1, ports 179 and 50092 and sequence 623984663. edge's TCP accepts it, and BGP records that the peer closed the session. No interface or TTL was checked.
    run:
      cmd: show bgp neighbors 10.0.1.1
      out: |
          BGP state = Idle
          Last reset 00:00:00,  Peer closed the session (n/a)
      hl: {"BGP state = Idle": bad, "Peer closed the session": warn}
```
<!-- /only -->
<!-- only: frr -->
The session only comes back once `cust` notices its old connection is dead. That happens when
`cust` sends its next `KEEPALIVE` on the old connection: every 60 seconds here, `keepalive
interval is 60 seconds` in `show bgp neighbors`. `edge`'s kernel no longer knows that connection
and answers with a TCP RST. `cust` closes its old session
(`Last reset ... Peer closed the session` on `cust`) and opens a new one about a second later,
which succeeds. So one forged packet costs up to a minute of outage, and an attacker can repeat it
all day.

```show
title: What edge checks on a reset, and what it doesn't
text: "Step through a normal BGP segment from cust, mallory's forged reset with the same numbers, and the slow recovery. Live shows the real session on edge's link to cust: KEEPALIVEs, then after the reset the collision NOTIFICATION and the new OPEN."
live: {link: "edge:eth1", filter: "BGP", match: "KEEPALIVE|NOTIFICATION|OPEN"}
simulate:
  - caption: A normal segment from cust arrives on eth1. Its source 10.0.1.1, the ports and the sequence number all match the connection.
    send: [{from: cust, to: edge, label: "BGP KEEPALIVE", color: "#1c7ed6", pdu: {proto: TCP, Source: "10.0.1.1:179", Destination: "10.0.1.0:60126", Seq: 3322873599, Flags: PSH ACK}, tag: [Seq]}]
    ports: {edge:eth1: {text: Established, tone: ok}}
  - caption: mallory forges a reset with cust's address as source and the exact next sequence number. It enters edge on eth2, two hops away, but TCP never looks at the ingress interface.
    send: [{path: [mallory, far, edge], label: "forged RST", color: "#c92a2a", pdu: {proto: TCP RST, Source: "10.0.1.1:179 (forged)", Destination: "10.0.1.0:60126", Seq: 3322873599, TTL at edge: 63}, tag: [Source, Seq]}]
  - caption: Everything matches, so edge's kernel closes the connection and BGP withdraws cust's routes.
    links: {edge:eth1: down}
    ports: {edge:eth1: {text: Idle, tone: bad}}
  - caption: cust never saw the reset and still thinks the old session is up. It turns away edge's new connection with a collision Cease until its next KEEPALIVE on the old connection draws a reset from edge, up to a minute later.
    send: [{from: cust, to: edge, label: NOTIFICATION, color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error: 6 Cease, Subcode: 7 Collision Resolution}, tag: [Subcode]}]
```
<!-- /only -->

```quiz
question: "Before GTSM, mallory's forged reset ended the session although it arrived on eth2. Why didn't edge notice the wrong interface?"
choices:
  - text: "TCP only checks addresses, ports and sequence number, never which interface or how far away a packet came from"
    correct: true
    why: "That's the gap GTSM fills: TTL reveals the distance, which a remote attacker can't fake unless a tunnel or a compromised router on the path helps."
  - text: "eth2 and eth1 are in the same subnet"
    why: "They're separate /31 links; TCP just doesn't look at the ingress interface."
  - text: "mallory spoofed edge's MAC address"
    why: "mallory is two IP hops away; MAC addresses never reach edge from it."
```

## Part 2 — GTSM: TTL 255 as a distance check

### The idea

Every IP packet carries a **TTL**. Each router it crosses subtracts one, and no router can add
any back. Think of it as a fuel gauge: a packet that leaves with a full tank of 255
and crosses no routers arrives full. Anything that traveled further arrives with less.

**GTSM** (RFC 5082) uses that. Both neighbors send their BGP
packets with TTL 255, and each one accepts only packets that arrive with 255. Mallory can send TTL
255 too, but `far` burns one on the way, so it arrives with 254 and is dropped before TCP ever sees
<!-- only: srl -->
it. The check is cheap, and nobody further away can normally forge it, unless a tunnel carries the packet past
<!-- /only -->
<!-- only: frr -->
it. The check is cheap, and nobody further away can forge it unless a tunnel carries the packet past
<!-- /only -->
the routers in between or a router on the path is compromised (RFC 5082 §5.1, §5.2).

The older habit, sending with TTL 1, looks similar but protects the wrong side. It limits how far
*your* packets go. An attacker simply starts with a larger TTL and arrives with
plenty left. Checking for some lower number would prove little, because a distant sender can, with some
effort, arrange to arrive with it. Only the maximum can't be reached from further away
([RFC 5082 §5.1](https://www.rfc-editor.org/rfc/rfc5082.html#section-5.1)).

<details class="deeper"><summary>Going deeper: who thought of GTSM</summary>

**Who thought of GTSM.** RFC 5082 says the idea came from many people, naming Paul Traina and Jon
<!-- only: srl -->
Stewart among them ([§4](https://www.rfc-editor.org/rfc/rfc5082.html#section-4)). Vijay Gill, John
Heasley and David Meyer wrote it up as an experimental RFC in 2004
([RFC 3682](https://www.rfc-editor.org/rfc/rfc3682.html)), and the standards-track version, RFC 5082,
followed in 2007.
<!-- /only -->
<!-- only: frr -->
Stewart among them. Vijay Gill, John Heasley and David Meyer wrote it up as an experiment in February
2004 ([RFC 3682](https://www.rfc-editor.org/rfc/rfc3682.html)), and the standards-track
[RFC 5082](https://www.rfc-editor.org/rfc/rfc5082.html) followed in October 2007
(acknowledgments: [§4](https://www.rfc-editor.org/rfc/rfc5082.html#section-4)).
<!-- /only -->

</details>

<!-- only: srl -->
```show
title: The TTL fuel gauge
text: Step through two packets aimed at edge's BGP port once both ends run GTSM.
simulate:
  - caption: cust is directly connected. Its packet leaves with TTL 255 and crosses no router, so it arrives with 255. Accepted.
    send: [{from: cust, to: edge, label: "TTL 255", color: "#1c7ed6", pdu: {proto: TCP, Source: 10.0.1.1, Destination port: 179, TTL sent: 255, TTL at edge: 255}, tag: [TTL at edge]}]
    ports: {edge:eth1: {text: "needs TTL 255", tone: ok}}
  - caption: mallory sends its forged reset with TTL 255 too. far takes one off, so it arrives with 254 and is dropped before TCP sees it.
    send: [{path: [mallory, far, edge], label: "forged RST", color: "#c92a2a", drop: "TTL 254 < 255", pdu: {proto: TCP RST, Source: 10.0.1.1 (forged), TTL sent: 255, TTL at edge: 254}, tag: [TTL at edge]}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: The TTL fuel gauge
text: "Step through two packets aimed at edge's BGP port once both ends run GTSM. Live shows cust's real BGP segments arriving on edge's link; after Task 1 they carry TTL 255."
live: {link: "edge:eth1", filter: "BGP"}
simulate:
  - caption: cust is directly connected. Its packet leaves with TTL 255 and crosses no router, so it arrives with 255. Accepted.
    send: [{from: cust, to: edge, label: "TTL 255", color: "#1c7ed6", pdu: {proto: TCP, Source: 10.0.1.1, Destination port: 179, TTL sent: 255, TTL at edge: 255}, tag: [TTL at edge]}]
    ports: {edge:eth1: {text: "needs TTL 255", tone: ok}}
  - caption: mallory sends its forged reset with TTL 255 too. far takes one off, so it arrives with 254 and is dropped before TCP sees it.
    send: [{path: [mallory, far, edge], label: "forged RST", color: "#c92a2a", drop: "TTL 254 < 255", pdu: {proto: TCP RST, Source: 10.0.1.1 (forged), TTL sent: 255, TTL at edge: 254}, tag: [TTL at edge]}]
```
<!-- /only -->

```mermaid
flowchart TD
  A["cust sends BGP (TTL 255)"] --> B["Arrives at edge with TTL 255 -> Accepted"]
  C["mallory sends forged RST (TTL 255)"] --> D["far decrements TTL to 254"]
  D --> E["Arrives at edge with TTL 254 -> Dropped"]
```

**Predict:** you turn on GTSM on `edge` only. What happens to the session?

**Task 1.** Enable GTSM on `edge`:

```on:edge
configure terminal
router bgp 65001
 neighbor 10.0.1.1 ttl-security hops 1
end
```

Wait a few seconds, then look:

```on:edge
show bgp neighbors 10.0.1.1
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     neighbor 10.0.1.1 ttl-security hops 1
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-neighbor-0.html
eos:
  cmd: |
    # drops packets with a TTL below 255 minus the hop count
    router bgp 65001
     neighbor 10.0.1.1 ttl maximum-hops 1
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
sros:
  cmd: |
    # the number is the lowest TTL accepted, not a hop count
    configure router "Base" bgp neighbor "10.0.1.1" ttl-security 255
  doc: https://documentation.nokia.com/sr/25-3/7750-sr/books/md-cli-command-reference/router-router_0.html
```

<!-- only: srl -->
The session drops and stays down. Look at the connections `cust` opens itself, its Synchronize
(SYN) segments. `cust` retries every 120 seconds (SR Linux's connect-retry timer), so this can
take up to two minutes:
<!-- /only -->
<!-- only: frr -->
The session drops and stays down:
<!-- /only -->

<!-- only: srl -->
```bash on:edge
timeout 130 tcpdump -c1 -nvi eth1 'src 10.0.1.1 and tcp port 179 and tcp[tcpflags] == tcp-syn'
```
<!-- /only -->
<!-- only: frr -->
```text
  BGP state = Active
  Last reset 00:00:04,  Waiting for peer OPEN (n/a)
```
<!-- /only -->

<!-- only: srl -->
```text
IP (tos 0xc0, ttl 1, id 40116, offset 0, flags [DF], proto TCP (6), length 60)
    10.0.1.1.43459 > 10.0.1.0.179: Flags [S], ...
```
<!-- /only -->
<!-- only: frr -->
Look at what `cust` sends:
<!-- /only -->

<!-- only: srl -->
`ttl 1`. SR Linux sends eBGP packets with TTL 1, the classic default, and has no GTSM setting of
its own. It can still play along: telling it the neighbor may be up to 255 hops away makes it send
TTL 255.
<!-- /only -->
<!-- only: frr -->
```bash on:edge
timeout 70 tcpdump -c1 -nvi eth1 'tcp port 179 and src 10.0.1.1'
```
<!-- /only -->

<!-- only: srl -->
Why the SYN filter? Without it you would mostly catch `cust`'s Synchronize-Acknowledge (SYN-ACK)
replies to `edge`'s own attempts, `Flags [S.]` at `ttl 64`. Change 3 below explains those.
<!-- /only -->
<!-- only: frr -->
```text
IP (tos 0xc0, ttl 1, id 39045, offset 0, flags [DF], proto TCP (6), length 64)
    10.0.1.1.42126 > 10.0.1.0.179: Flags [.], ...
```
<!-- /only -->

<!-- only: srl -->
Now finish Task 1 on `cust` so it sends TTL 255 from the link address:
<!-- /only -->
<!-- only: frr -->
`ttl 1`. Like most routers, FRR sends single-hop eBGP packets with TTL 1, the classic default.
`edge` now wants 255, so its kernel drops every packet from `cust` before BGP sees it. GTSM only
works when both ends turn it on.
<!-- /only -->

<!-- only: srl -->
```on:cust
enter candidate
set / network-instance default protocols bgp group provider multihop admin-state enable
set / network-instance default protocols bgp group provider multihop maximum-hops 255
set / network-instance default protocols bgp neighbor 10.0.1.0 transport local-address 10.0.1.1
commit now
```
<!-- /only -->
<!-- only: frr -->
Now finish Task 1 on `cust`:
<!-- /only -->

<!-- only: srl -->
Then, on `edge`, let `cust` be the one that opens the connection:
<!-- /only -->
<!-- only: frr -->
```on:cust
configure terminal
router bgp 65010
 neighbor 10.0.1.0 ttl-security hops 1
end
```
<!-- /only -->

<!-- only: srl -->
```on:edge
configure terminal
router bgp 65001
 neighbor 10.0.1.1 passive
end
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    router bgp 65010
     neighbor 10.0.1.0 ttl-security hops 1
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-neighbor-0.html
```
<!-- /only -->

<!-- only: srl -->
Check with `show bgp summary`. On the lab the session was back 4 seconds after `passive`.
It can take up to SR Linux's connect-retry timer, 120 seconds, if `cust` has to wait for its
next attempt. In a later run `cust` opened a connection itself within 20 seconds of its `commit`,
so the session was up before `passive`; the `passive` line then reset it, and it was back 33
seconds later.
<!-- /only -->
<!-- only: frr -->
The session comes back within about 30 seconds, the next time one side retries the connection.
Check with `show bgp summary`, then capture both directions:
<!-- /only -->

<!-- only: srl -->
### What happened, and why it took three changes
<!-- /only -->
<!-- only: frr -->
```bash on:edge
timeout 70 tcpdump -c2 -nvi eth1 'tcp port 179' | grep ttl
```
<!-- /only -->

<!-- only: srl -->
Each change fixed something you can see in a capture:
<!-- /only -->
<!-- only: frr -->
```text
IP (tos 0xc0, ttl 255, id 27335, offset 0, flags [DF], proto TCP (6), length 356)
IP (tos 0xc0, ttl 255, id 34204, offset 0, flags [DF], proto TCP (6), length 52)
```
<!-- /only -->

<!-- only: srl -->
1. **`maximum-hops 255`**: `cust`'s packets now leave with TTL 255.
2. **`local-address`**: in multihop mode, SR Linux sources the session from its loopback
   (`10.255.0.10`) by default. `edge` expects `10.0.1.1`, so it ignored those connections.
3. **`passive`**: when `edge` opened the connection, `cust` answered with a SYN-ACK at TTL **64**.
   The multihop TTL only applies to connections SR Linux opens itself; the kernel answers an
   incoming one with its default TTL. `edge` dropped that SYN-ACK. With `edge` passive, `cust`
   always opens the connection, and every packet carries 255.
<!-- /only -->
<!-- only: frr -->
### What happened
<!-- /only -->

<!-- only: srl -->
```show
title: Task 1, three changes to get TTL 255 both ways
text: Step through the session with GTSM on edge, and each fix on cust.
simulate:
  - caption: GTSM on edge only. cust still sends eBGP with TTL 1, so edge drops it and the session stays down.
    send: [{from: cust, to: edge, label: "SYN TTL 1", color: "#c92a2a", drop: "TTL 1 < 255", pdu: {proto: TCP SYN, Source: 10.0.1.1, Destination port: 179, TTL: 1}, tag: [TTL]}]
    ports: {edge:eth1: {text: "down", tone: bad}}
  - caption: With multihop maximum-hops 255, cust sends TTL 255, but from its loopback 10.255.0.10. edge only expects 10.0.1.1 and ignores it.
    send: [{from: cust, to: edge, label: "SYN src loopback", color: "#c92a2a", drop: "unknown source", pdu: {proto: TCP SYN, Source: 10.255.0.10, Destination port: 179, TTL: 255}, new: [TTL], tag: [Source, TTL]}]
  - caption: With local-address 10.0.1.1 the source is right. But when edge opens the connection, cust's kernel answers with a SYN-ACK at TTL 64, and edge drops it.
    send:
      - {from: edge, to: cust, label: SYN, color: "#1c7ed6", pdu: {proto: TCP SYN, Source: 10.0.1.0, Destination port: 179, TTL: 255}}
      - {from: cust, to: edge, label: "SYN-ACK TTL 64", color: "#c92a2a", at: 0.6, drop: "TTL 64 < 255", pdu: {proto: TCP SYN-ACK, Source: "10.0.1.1:179", TTL: 64}, tag: [TTL]}
  - caption: edge is made passive, so cust always opens the connection and every packet it sends carries TTL 255. The session comes up.
    send: [{from: cust, to: edge, label: "SYN TTL 255", color: "#2b8a3e", pdu: {proto: TCP SYN, Source: 10.0.1.1, Destination port: 179, TTL: 255}, tag: [TTL]}]
    ports: {edge:eth1: {text: "Established, GTSM", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
One line on each end did two jobs. `ttl-security hops 1` makes the router **send** every BGP
packet on that session with TTL 255, and tells the kernel to **accept** only packets that arrive
with at least 255 (255 − hops + 1). It covers both connections a router opens and connections it
accepts, so it doesn't matter which side dials first.

Notice the order of events: GTSM on one side only is not "half protected", it's an outage. In a
real network you agree a change window with the customer and turn it on at both ends together.

```show
title: Task 1, GTSM on one end, then both
text: "Step through the session as each end turns on ttl-security hops 1. Start the card, then do Task 1 to watch the real session drop and come back on edge's link to cust."
live: {link: "edge:eth1", filter: "BGP"}
simulate:
  - caption: GTSM on edge only. cust still sends single-hop eBGP with TTL 1, so edge's kernel drops it and the session stays down.
    send: [{from: cust, to: edge, label: "TTL 1", color: "#c92a2a", drop: "TTL 1 < 255", pdu: {proto: TCP, Source: 10.0.1.1, Destination port: 179, TTL: 1}, tag: [TTL]}]
    ports: {edge:eth1: {text: "Active", tone: bad}}
  - caption: cust turns on ttl-security hops 1 too. It now sends every BGP packet with TTL 255, whichever side opens the connection.
    send: [{from: cust, to: edge, label: "TTL 255", color: "#2b8a3e", pdu: {proto: TCP, Source: 10.0.1.1, Destination port: 179, TTL: 255}, new: [TTL], tag: [TTL]}]
  - caption: edge sends with 255 as well, and each side accepts only 255. The session comes back.
    send: [{from: edge, to: cust, label: "TTL 255", color: "#2b8a3e", pdu: {proto: TCP, Source: 10.0.1.0, Destination port: 179, TTL: 255}, tag: [TTL]}]
    ports: {edge:eth1: {text: "Established, GTSM", tone: ok}}
```
<!-- /only -->

### Run the attack again

<!-- only: srl -->
The drop counter is cumulative, and it already counts the TTL 64 SYN-ACKs `edge` dropped during
Task 1 (95 on our lab). So reset it first, and the count you read afterwards is the attack's alone:
<!-- /only -->
<!-- only: frr -->
The drop counter already holds every packet `edge` dropped while GTSM was on at one end only: on
our lab `nstat -az TcpExtTCPMinTTLDrop` read 20 by the time the session was back. So reset it
first, then the count you read afterwards is the attack's alone:
<!-- /only -->

```bash on:edge
nstat -n
```

<!-- only: srl -->
Repeat the capture and `rst-inject` from Part 1 with fresh numbers, then read it:
<!-- /only -->
<!-- only: frr -->
Repeat the capture and `rst-inject` from Part 1 with fresh numbers, then:
<!-- /only -->

```bash on:edge
nstat -z TcpExtTCPMinTTLDrop
```

```on:edge
show bgp neighbors 10.0.1.1
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.1.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 10.0.1.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

<!-- only: srl -->
The session is still `Established`, and the kernel's MinTTL drop counter went up by one: `1` in
each of our three attacks. The forged reset arrived with TTL 63 (mallory's 64, minus one at `far`)
and was discarded before TCP saw it.
<!-- /only -->
<!-- only: frr -->
The session is still `Established`, and the kernel's MinTTL drop counter went up by one: `1` in each
of our three attacks. The forged reset arrived with TTL 63 (mallory's 64, minus one at `far`) and
was discarded before TCP saw it.
<!-- /only -->

<!-- only: srl -->
```show
title: The same attack, after Task 1
text: Step through mallory's forged reset meeting edge's minimum-TTL check.
simulate:
  - caption: mallory sends the same forged reset with fresh numbers. Its kernel default TTL is 64, and far takes one off.
    send: [{path: [mallory, far, edge], label: "forged RST", color: "#c92a2a", drop: "TTL 63 < 255", pdu: {proto: TCP RST, Source: "10.0.1.1:179 (forged)", Seq: right, TTL at edge: 63}, tag: [TTL at edge]}]
    ports: {edge:eth1: {text: "Established", tone: ok}}
  - caption: The kernel drops it below TCP and adds one to TcpExtTCPMinTTLDrop. The sequence number was right, but it no longer matters.
    ports: {edge:eth2: {text: "MinTTLDrop +1", tone: info}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: The same attack, after Task 1
text: "Step through mallory's forged reset meeting edge's minimum-TTL check. Run rst-inject on mallory again to watch the real reset arrive on edge's far side; the session stays up."
live: {link: "edge:eth2", filter: "tcp port 179", match: "RST", label: "forged RST", color: "#c92a2a", test: false}   # rst-inject needs the ports and sequence number read off edge (Gitea #1509)
simulate:
  - caption: mallory sends the same forged reset with fresh numbers. Its kernel default TTL is 64, and far takes one off.
    send: [{path: [mallory, far, edge], label: "forged RST", color: "#c92a2a", drop: "TTL 63 < 255", pdu: {proto: TCP RST, Source: "10.0.1.1:179 (forged)", Seq: right, TTL at edge: 63}, tag: [TTL at edge]}]
    ports: {edge:eth1: {text: "Established", tone: ok}}
  - caption: The kernel drops it below TCP and adds one to TcpExtTCPMinTTLDrop. The sequence number was right, but it no longer matters.
    ports: {edge:eth2: {text: "MinTTLDrop +1", tone: info}}
```

<details class="deeper"><summary>Going deeper: GTSM for multihop sessions, and IPv6</summary>

GTSM generalizes to neighbors more than one hop apart: with `ttl-security hops 2`, the receiver
accepts TTL 254 and above. Every extra hop allowed is a hop an attacker can be, so for loopback-to-
loopback eBGP across one intermediate router you'd allow exactly the hops the path has. For IPv6 the
same check uses the Hop Limit field, with the `IPV6_MINHOPCOUNT` socket option on Linux.

The FRR documentation says GTSM and `ebgp-multihop` are mutually exclusive on a neighbor, and FRR's
code refuses the combination. The lesson's reading: one sets "send with TTL 255 and demand at least
255 − hops + 1", the other sets "send with TTL N", so they can't both apply.

</details>
<!-- /only -->

<details class="deeper"><summary>Going deeper: what GTSM does and doesn't cover in FRR</summary>

FRR applies the TTL check with the kernel's `IP_MINTTL` option on the session's own socket. A
<!-- only: srl -->
spoofed SYN aimed at the *listening* socket still gets a SYN-ACK in this lab, sent to the real
<!-- /only -->
<!-- only: frr -->
spoofed Synchronize (SYN) segment aimed at the *listening* socket still gets a SYN-ACK in this lab, sent to the real
<!-- /only -->
`cust`, which ignores it. A blind attacker never sees that reply, so it can't complete a
connection, but GTSM here doesn't stop SYN floods against port 179.

That's the job of a
<!-- only: srl -->
control-plane filter: SR Linux has `system control-plane-traffic input acl`, and Linux hosts use
iptables/nftables. A filter on source address alone is easy to fool by spoofing; TTL is not.
<!-- /only -->
<!-- only: frr -->
control-plane filter: an infrastructure Access Control List (ACL) or control-plane policing on
most routers, and iptables/nftables on Linux hosts. A filter on source address alone is easy to fool by spoofing; a TTL of 255 is much harder to fake from far away (RFC 5082 §5.1).
<!-- /only -->

</details>

```quiz
question: "With GTSM on, why can't mallory beat the check by sending its reset with TTL 255?"
choices:
  - text: "far subtracts one on the way, so the reset reaches edge with at most 254"
    correct: true
    why: "No router can add TTL back. Only a directly connected sender can deliver 255, unless a tunnel or a compromised router on the path helps."
  - text: "edge only accepts TTL 1 from neighbors"
    why: "GTSM flips the old rule: neighbors send 255, and edge accepts only 255."
  - text: "mallory's kernel can't set TTL above 64"
    why: "Any host can set TTL 255; the problem is the hop in between."
```

<!-- only: srl -->
```quiz
question: "After GTSM was turned on at edge, the session still failed when edge opened the connection. Why?"
choices:
  - text: "cust's kernel answered edge's SYN with a SYN-ACK at its default TTL 64, which edge dropped"
    correct: true
    why: "SR Linux applies the multihop TTL only to connections it opens. Making edge passive means cust always opens, so every packet carries 255."
  - text: "edge's SYN had TTL 254"
    why: "edge sends 255 and cust doesn't check TTL; the drop was on edge's side."
  - text: "The MD5 key was missing"
    why: "No key is configured yet; that's Part 3."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "You turned on GTSM on edge only. Why did the session go down?"
choices:
  - text: "cust still sent TTL 1, and edge now accepts only packets that arrive with 255"
    correct: true
    why: "GTSM on one side is an outage, not half protection. Both ends must send 255."
  - text: "edge stopped sending to cust"
    why: "edge kept sending; it was cust's packets that were dropped on arrival."
  - text: "The MD5 key was missing"
    why: "No key is configured yet; that's Part 3."
```
<!-- /only -->

## Part 3 — TCP-MD5 and TCP-AO: sign every segment

### The idea

GTSM only checks how far a packet has traveled. Authentication checks that its sender holds a
secret only you and your neighbor know. With **TCP-MD5** (RFC 2385), every TCP segment carries a
signature made from the packet and a shared key. A packet without a valid signature is dropped,
however good its TTL or sequence number.

<!-- only: srl -->
It's the difference between "this letter was hand-delivered" (GTSM) and "this letter has my
neighbor's signature" (MD5). You want both: GTSM is free and stops distant attackers; MD5 stops
anyone, even on the same link, who doesn't have the key.
<!-- /only -->
<!-- only: frr -->
It's the difference between "this letter reached me from nearby" (GTSM) and "this letter carries my
neighbor's signature" (MD5). The lesson uses both: GTSM is cheap and stops most distant senders; MD5
stops anyone, even on the same link, who can't produce a valid signature without the key.
<!-- /only -->

```mermaid
flowchart TD
  A["TCP segment arrives"] --> B["Kernel computes MD5(segment + shared key)"]
  B --> C{"Matches TCP Option 19?"}
  C -->|yes| D["Pass segment to BGP"]
  C -->|option missing| E["Drop silently (TCPMD5NotFound)"]
  C -->|wrong digest| F["Drop silently (TCPMD5Failure)"]
```

The option was written up in 1998, with spoofed resets named as the main worry ([RFC 2385 §1](https://www.rfc-editor.org/rfc/rfc2385.html#section-1)). It described what operators were already running. Its opening
note, from the IETF's own steering group, admits that it is weak against a concerted attack.

Two of its decisions explain what you're about to see:

<!-- only: srl -->
- **There is no negotiation.** Signing is purely each site's policy. If a missing signature could
  switch it off, an attacker would only have to leave it out
  ([RFC 2385 §1, §2](https://www.rfc-editor.org/rfc/rfc2385.html#section-2)).
<!-- /only -->
<!-- only: frr -->
- **There is no negotiation.** Signing is purely each site's policy
  ([RFC 2385 §1](https://www.rfc-editor.org/rfc/rfc2385.html#section-1)). The RFC adds that a missing
  option in the SYN-ACK must not make the sender stop signing: that stays under the application's
  control, not at the mercy of the remote host
  ([§2](https://www.rfc-editor.org/rfc/rfc2385.html#section-2)).
<!-- /only -->
- **A bad segment gets no reply.** The receiver must drop it without answering
  ([RFC 2385 §2](https://www.rfc-editor.org/rfc/rfc2385.html#section-2)). So the other end sees only a timeout, never "wrong key".

It has a price beyond the CPU time. If your neighbor crashes and reboots, the resets it would send to clear
the old connection are unsigned, so you ignore them, and recovery is slower
([RFC 2385 §4.1](https://www.rfc-editor.org/rfc/rfc2385.html#section-4.1)).

<details class="deeper"><summary>Going deeper: who wrote the signature options</summary>

<!-- only: srl -->
**Who wrote the signature options.** Andy Heffernan of Cisco Systems wrote up TCP-MD5 in 1998
<!-- /only -->
<!-- only: frr -->
**Who wrote the signature options.** A. Heffernan of Cisco Systems wrote up TCP-MD5 in August 1998
<!-- /only -->
([RFC 2385](https://www.rfc-editor.org/rfc/rfc2385.html)). TCP-AO's authors, Joe Touch, Allison Mankin
and Ron Bonica, published RFC 5925 in 2010.

</details>

**Predict:** when you enable TCP-MD5 on `edge` before configuring the key on `cust`, what happens to the BGP session, and where will you see the drops?

**Task 2.** Configure the same key on both ends. First reset the counters you will watch:

```bash on:edge
nstat -n
```

Then, on `edge`:

```on:edge
configure terminal
router bgp 65001
 neighbor 10.0.1.1 password nf-lab-md5-key
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     neighbor 10.0.1.1 password nf-lab-md5-key
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-m1.html
eos:
  cmd: |
    router bgp 65001
     neighbor 10.0.1.1 password 0 nf-lab-md5-key
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

The session drops: only one side has the key. Watch the kernel reject `cust`'s unsigned packets:

<!-- only: srl -->
```bash on:edge
nstat -sz | grep TcpExtTCPMD5NotFound
```
<!-- /only -->
<!-- only: frr -->
```bash on:edge
nstat -sz | grep TcpExtTCPMD5
```
<!-- /only -->

<!-- only: srl -->
```text
TcpExtTCPMD5NotFound            21                 0.0
```
<!-- /only -->
<!-- only: frr -->
```text
TcpExtTCPMD5NotFound            18                 0.0
TcpExtTCPMD5Unexpected          0                  0.0
TcpExtTCPMD5Failure             0                  0.0
```
<!-- /only -->

<!-- only: srl -->
The count keeps climbing while the keys differ, as `cust` keeps retrying: on the lab it read 7
five seconds after the `password` line, 12 after a minute and 21 after two minutes. Your number
depends on when you look. `-s` leaves the saved values alone, so you can run it again and still see
the total since your `nstat -n`.
<!-- /only -->
<!-- only: frr -->
`TcpExtTCPMD5NotFound` counts `cust`'s segments that arrived without a signature while `edge`
expects one. It keeps climbing while the keys differ, because `cust` keeps retrying: on our lab it
read 3 five seconds after the `password` line, 9 after 30 seconds and 18 after a minute. Your
number depends on when you look. `-s` leaves the saved values alone, so you can run it again and
still see the total since your `nstat -n`.
<!-- /only -->

<!-- only: srl -->
Now give `cust` the key. On SR Linux it lives in a keychain:
<!-- /only -->
<!-- only: frr -->
`show bgp neighbors 10.0.1.1` on `edge` says why the session went: `Notification sent
(Cease/Other Configuration Change)`. FRR resets a session itself when you change its password
(FRR's source, in the function peer_password_set, records the reason as a password change).
<!-- /only -->

<!-- only: srl -->
```on:cust
enter candidate
set / system authentication keychain bgp-edge admin-state enable
set / system authentication keychain bgp-edge type tcp-md5
set / system authentication keychain bgp-edge key 1 algorithm md5
set / system authentication keychain bgp-edge key 1 authentication-key nf-lab-md5-key
set / network-instance default protocols bgp neighbor 10.0.1.0 authentication keychain bgp-edge
commit now
```
<!-- /only -->
<!-- only: frr -->
```show
title: The kernel counts the unsigned segments
text: With the key on edge only, cust's segments are dropped below BGP. The only trace is a kernel counter.
simplifies: "One reading, two minutes after the password line; only the counter's line of nstat is shown."
scene: {type: terminal, host: "root@edge", prompt: "#", from: "inet-session-hardening-frr run (Dec 21), nstat on edge after Task 2's password line"}
simulate:
  - caption: "nstat -n saves every counter's current value and prints nothing, so later readings count from now."
    run: {cmd: nstat -n, out: ""}
  - caption: "Two minutes later, 29 segments from cust arrived with no MD5 signature and were dropped (in the same run it read 5 after five seconds, 18 after a minute). BGP logs nothing; this counter is the evidence."
    run:
      cmd: nstat -sz | grep TcpExtTCPMD5NotFound
      out: "TcpExtTCPMD5NotFound            29                 0.0"
      hl: {"TcpExtTCPMD5NotFound            29": bad}
```

Now give `cust` the key. On FRR it's a neighbor setting, the same as on `edge`:

```on:cust
configure terminal
router bgp 65010
 neighbor 10.0.1.0 password nf-lab-md5-key
end
```
<!-- /only -->


### What happened

`TCPMD5NotFound` counts segments that arrived *without* a signature on a connection that requires
one. They are dropped in the kernel, below BGP, so the router logs nothing. That counter is the
first thing to check when an authenticated session won't come up. Once both keys match, look at
`show bgp neighbors 10.0.1.1`: it shows `Peer Authentication Enabled`.

<!-- only: srl -->
```show
title: Task 2, every segment signed with the shared key
text: Step through the session with the key on edge only, then on both ends, then a forged reset.
simulate:
  - caption: Only edge has the key. cust's segments carry no MD5 option, so edge's kernel drops them and counts TCPMD5NotFound. BGP logs nothing.
    send: [{from: cust, to: edge, label: "unsigned SYN", color: "#c92a2a", drop: "MD5 not found", pdu: {proto: TCP SYN, Source: 10.0.1.1, Destination port: 179, TCP option 19: none}, tag: [TCP option 19]}]
    ports: {edge:eth1: {text: "TCPMD5NotFound +1", tone: bad}}
  - caption: cust's keychain bgp-edge now holds the same key. Every segment carries a signature over the segment and the key, and edge's matches.
    send: [{from: cust, to: edge, label: "signed SYN", color: "#2b8a3e", pdu: {proto: TCP SYN, Source: 10.0.1.1, Destination port: 179, TTL: 255, TCP option 19: MD5 signature}, new: [TCP option 19], tag: [TCP option 19]}]
    ports: {edge:eth1: {text: "Established, MD5", tone: ok}}
  - caption: A forged reset, even with the right TTL and sequence, has no valid signature without the key. Dropped.
    send: [{path: [mallory, far, edge], label: "forged RST", color: "#c92a2a", drop: "MD5 not found", pdu: {proto: TCP RST, Source: 10.0.1.1 (forged), TCP option 19: none}, tag: [TCP option 19]}]
```

```show
title: The kernel counts the unsigned segments
text: With the key on edge only, cust's segments are dropped below BGP. The only trace is a kernel counter.
simplifies: "One reading, two minutes after the password line; only the counter's line of nstat is shown."
scene: {type: terminal, host: "root@edge", prompt: "#", from: "inet-session-hardening, nstat on edge after Task 2's password line (iproute2, FRR 10.4)"}
simulate:
  - caption: "nstat -n saves every counter's current value and prints nothing, so later readings count from now."
    run: {cmd: nstat -n, out: ""}
  - caption: "Two minutes later, 21 segments from cust arrived with no MD5 signature and were dropped (on the lab it read 7 after five seconds, 12 after a minute). BGP logs nothing; this counter is the evidence."
    run:
      cmd: nstat -sz | grep TcpExtTCPMD5NotFound
      out: "TcpExtTCPMD5NotFound            21                 0.0"
      hl: {"TcpExtTCPMD5NotFound            21": bad}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Task 2, every segment signed with the shared key
text: "Step through the session with the key on edge only, then on both ends, then a forged reset. Start the card, then do Task 2 to watch cust's real SYNs retry until both ends share the key."
live: {link: "edge:eth1", filter: "tcp port 179", match: "SYN"}
simulate:
  - caption: Setting the password reset the session (Cease, Other Configuration Change). Only edge has the key. cust's segments carry no MD5 option, so edge's kernel drops them and counts TCPMD5NotFound. BGP logs nothing.
    send: [{from: cust, to: edge, label: "unsigned SYN", color: "#c92a2a", drop: "MD5 not found", pdu: {proto: TCP SYN, Source: 10.0.1.1, Destination port: 179, TCP option 19: none}, tag: [TCP option 19]}]
    ports: {edge:eth1: {text: "TCPMD5NotFound +1", tone: bad}}
  - caption: cust's neighbor now has the same password. Every segment carries a signature over the segment and the key, and edge's matches.
    send: [{from: cust, to: edge, label: "signed SYN", color: "#2b8a3e", pdu: {proto: TCP SYN, Source: 10.0.1.1, Destination port: 179, TTL: 255, TCP option 19: MD5 signature}, new: [TCP option 19], tag: [TCP option 19]}]
    ports: {edge:eth1: {text: "Established, MD5", tone: ok}}
  - caption: A forged reset, even with the right TTL and sequence, has no valid signature without the key. Dropped.
    send: [{path: [mallory, far, edge], label: "forged RST", color: "#c92a2a", drop: "MD5 not found", pdu: {proto: TCP RST, Source: 10.0.1.1 (forged), TCP option 19: none}, tag: [TCP option 19]}]
```
<!-- /only -->

**What if** you remove GTSM now, so only MD5 protects the session, and repeat the attack? The
session survives: the forged reset has no valid signature.

### Why MD5 is not the end

<!-- only: srl -->
TCP-MD5 is from 1998. MD5 is a weak hash, and the bigger operational problem is changing the key:
<!-- /only -->
<!-- only: frr -->
TCP-MD5 is from 1998. MD5 is a weak hash, and the bigger operational problem is changing the key.
<!-- /only -->
TCP-MD5 has no key identifier, so segments in transit can be lost while the two ends switch over
<!-- only: srl -->
(RFC 5925 §1.3). **TCP-AO** (RFC 5925) replaces it with stronger algorithms (RFC 5926) and
several keys at once, so you can roll to a new key without a reset. SR Linux supports it (keychain `type tcp-ao`); FRR 10.4 does
not, so this lab can't run it.
<!-- /only -->
<!-- only: frr -->
(RFC 5925 §1.3). FRR adds a cost of its own, as you saw in Task 2: it resets the session whenever the
password changes.

**TCP-AO** (RFC 5925) replaces TCP-MD5 with stronger algorithms (RFC 5926) and
several keys at once, so you can roll to a new key without a reset. FRR 10.4 doesn't support it, so
this lab can't run it. Where a router does, the keys usually live in a keychain, each with its own
KeyID, so both ends can hold the old and the new key during the change.
<!-- /only -->

Why was MD5 chosen, and why couldn't it simply be swapped out? By the time RFC 2385 was published,
MD5 was already known to have weaknesses. The RFC kept it because routers were already using the
option, and the option has no field to say which algorithm is in use. The designers had left that
field out on purpose: a TCP header has room for only 40 bytes of options, and one more byte
seemed too much ([RFC 2385 §4.3, §4.4](https://www.rfc-editor.org/rfc/rfc2385.html#section-4.4)). A byte saved then meant a whole new option
later.

TCP-AO, published in 2010, is that new option, with a different option number. A connection uses one or the other and can't switch from MD5 to TCP-AO while
it's up ([RFC 5925 §1](https://www.rfc-editor.org/rfc/rfc5925.html#section-1)). Its designers solved the space problem another way: the option carries a key number, and
the algorithm belongs to that key's configuration at each end
([RFC 5925 §2.2](https://www.rfc-editor.org/rfc/rfc5925.html#section-2.2)).
<!-- only: srl -->

<details class="deeper"><summary>Going deeper: inside TCP-AO</summary>

TCP-AO keeps the shared secret but stops using it directly.

- **Master Key Tuple (MKT).** Each configured key has a SendID and a RecvID (one byte each), an
  algorithm, and the secret. A router can hold several MKTs for one neighbor at once.
- **Traffic keys.** For every connection, both ends derive fresh keys from the MKT secret plus the
  addresses, ports and both Initial Sequence Numbers (ISNs) (RFC 5926). A segment recorded from an
  old connection can't be replayed into a new one, which TCP-MD5 couldn't prevent.
- **The option** (kind 29): kind (1 byte), length (1), KeyID (1), RNextKeyID (1), then the message
  authentication code, 12 bytes for both mandatory algorithms: 16 bytes in all, 2 fewer than
  MD5's 18.
- **Key rollover.** KeyID says which key signed this segment; RNextKeyID says which key the sender
  wants to receive next. To roll, configure the new key on both ends, switch RNextKeyID on one side,
  and the other side follows. No segment is ever unsigned, and the session never resets.
- **Long sessions.** A Sequence Number Extension (SNE), counted but not sent, is added into the
  authentication code. So a session older than one sequence-number wrap can't be attacked with
  replayed segments.

Two choices in this design have reasons on record:

- **Why two mandatory algorithms?** The one based on Secure Hash Algorithm 1 (SHA-1) was already
  widely deployed. The one based on the Advanced Encryption Standard (AES) was considered stronger but
  less common. Requiring both pushes vendors to build the second, and leaves a fallback if the first is
  ever broken ([RFC 5926 §4](https://www.rfc-editor.org/rfc/rfc5926.html#section-4)).
- **Why no automatic key exchange?** The first segments of a connection don't have enough option space
  left for one ([RFC 5925 §1](https://www.rfc-editor.org/rfc/rfc5925.html#section-1)). Keys still have to reach both routers some other way.

It shares one weakness with MD5: a rebooted router has lost its keys for the old connection, so
its resets are ignored. The RFC's answer is keepalives, plus BGP graceful restart
([RFC 5925 §7.7](https://www.rfc-editor.org/rfc/rfc5925.html#section-7.7)).

The Linux kernel gained TCP-AO in version 6.7 (2024), so open-source routing stacks can now add it.

</details>
<!-- /only -->

```quiz
question: "You set the MD5 key on edge but not on cust. Where do you see why the session won't come up?"
choices:
  - text: "In the kernel counter TCPMD5NotFound, because the unsigned segments are dropped below BGP"
    correct: true
    why: "BGP never receives the packets, so it has nothing to log. The kernel counts them."
  - text: "In a BGP NOTIFICATION saying the key is wrong"
    why: "The TCP connection never opens, so no BGP messages, NOTIFICATION included, are exchanged."
  - text: "In `show bgp summary` as Authentication Failed"
    why: "BGP only sees a session that won't connect; the reason lives in the kernel counters."
```

```quiz
question: "Why use both GTSM and MD5 rather than one of them?"
choices:
  - text: "GTSM cheaply stops most senders from further than one hop; MD5 also stops someone on the same link who lacks the key"
    correct: true
    why: "They answer different questions: how far did it travel, and does the sender hold the key?"
  - text: "MD5 doesn't work without GTSM"
    why: "Each works alone; the lab's what-if shows MD5 surviving the attack without GTSM."
  - text: "GTSM encrypts the BGP messages"
    why: "Neither encrypts anything; GTSM checks TTL and MD5 signs segments."
```

```quiz
question: "What does TCP-AO fix that TCP-MD5 can't?"
choices:
  - text: "It allows stronger algorithms and several keys at once, so you can change the key without resetting the session"
    correct: true
    why: "An MD5 segment doesn't say which key signed it, so a key change can lose segments unless both ends switch at nearly the same moment. TCP-AO segments carry a key ID, which lets both keys be valid during the change."
  - text: "It encrypts the routes"
    why: "TCP-AO authenticates segments; it doesn't hide their contents."
  - text: "It replaces GTSM"
    why: "TTL checks are still a cheap first filter alongside TCP-AO."
```

## Part 4 — Bogons: what a customer should never send

### The idea

Some address space must never appear in the Internet's routing table: private ranges, shared
address space, loopback, multicast, and a **default route**. These are **bogons**. A customer
announcing them is always a mistake, and accepting one can be dangerous. A default route from a
customer, for instance, tells your router to send it any traffic you don't otherwise know how to
deliver.

<!-- only: srl -->
Prefix length matters too. Most networks refuse anything longer than a /24 for IPv4. In April 1997
the router of AS 7007, run by Management Analysis, Inc., took in about 23,000 routes from a
downstream network and, for a reason its operator couldn't explain, announced them again
de-aggregated and with the AS path removed
([Bono, 1997](http://seclists.org/nanog/1997/Apr/444)). More-specific routes win, so as far as other
routers could tell, much of the Internet was reachable through AS 7007
([Chadd, 2006](https://lists.ucc.gu.uwa.edu.au/pipermail/lore/2006-August/000040.html)).
<!-- /only -->
<!-- only: frr -->
Prefix length matters too. Most networks refuse anything longer than a /24 for IPv4. On 25 April 1997 a
router in AS 7007 (MAI Network Services) accidentally de-aggregated routes it had learned into
/24s and announced them with the AS path stripped, so they looked like its own
([Bono, 1997](https://seclists.org/nanog/1997/Apr/444); [Chadd, 2006](https://lists.ucc.gu.uwa.edu.au/pipermail/lore/2006-August/000040.html)).
More-specific routes win, so much of the Internet's traffic headed for AS 7007.
<!-- /only -->

<!-- only: srl -->
The operator disconnected the router within about an hour, but that didn't end it. Other networks' routers kept
<!-- /only -->
<!-- only: frr -->
The faulty router was unplugged quickly, but that didn't end it. Other networks' routers kept
<!-- /only -->
passing the bogus routes around for hours, and many crashed under the size of the table. Some
backbones recovered by shutting ports, adding route filters and only then reconnecting
([Chadd, 2006](https://lists.ucc.gu.uwa.edu.au/pipermail/lore/2006-August/000040.html)). That is the
case for filtering at your own edge: once a bad route is out, the network that caused it can't take
it back on its own.

Look at what `cust` sends you today:

```on:edge
show bgp ipv4 unicast neighbors 10.0.1.1 received-routes
```

<!-- only: srl -->
```text
 *> 0.0.0.0/0        10.0.1.1          0 65010 ?
 *> 10.0.1.0/31      10.0.1.1          0 65010 i
 *> 10.20.0.0/16     10.0.1.1          0 65010 ?
 *> 10.255.0.10/32   10.0.1.1          0 65010 i
 *> 100.64.0.0/10    10.0.1.1          0 65010 ?
 *> 203.0.113.0/24   10.0.1.1          0 65010 i
 *> 203.0.113.128/26 10.0.1.1          0 65010 ?
```
<!-- /only -->
<!-- only: frr -->
```text
     Network          Next Hop            Metric LocPrf Weight Path
 *> 0.0.0.0/0        10.0.1.1                 0             0 65010 i
 *> 10.0.1.0/31      10.0.1.1                 0             0 65010 ?
 *> 10.20.0.0/16     10.0.1.1                 0             0 65010 ?
 *> 10.255.0.10/32   10.0.1.1                 0             0 65010 ?
 *> 100.64.0.0/10    10.0.1.1                 0             0 65010 ?
 *> 203.0.113.0/24   10.0.1.1                 0             0 65010 ?
 *> 203.0.113.128/26 10.0.1.1                 0             0 65010 ?

Total number of prefixes 7
```
<!-- /only -->

<!-- only: srl -->
Only `203.0.113.0/24` belongs in your table. The rest are a default route, private space, CGNAT
<!-- /only -->
<!-- only: frr -->
`cust` redistributes all its connected and static routes into BGP (origin `?`, incomplete) and
sends you a default route with `default-originate` (origin `i`). Only `203.0.113.0/24` belongs in
your table. The rest are a default route, private space, CGNAT
<!-- /only -->
space (`100.64.0.0/10`), a /26, and the customer's own link and loopback addresses.

```mermaid
flowchart TD
  A["Route from cust"] --> B{"Default 0.0.0.0/0 or RFC 6890 bogon?"}
  B -->|yes| C["Deny"]
  B -->|no| D{"Prefix length <= /24?"}
  D -->|yes| E["Permit (e.g. 203.0.113.0/24)"]
  D -->|no| C
```

**Predict:** why does `CUST-IN` need an explicit `deny 0.0.0.0/0` at sequence 5 before `permit 0.0.0.0/0 le 24` at sequence 100?

**Task 3.** Filter the customer session: deny the bogon ranges, then allow anything up to /24.

```on:edge
configure terminal
ip prefix-list CUST-IN seq 5 deny 0.0.0.0/0
ip prefix-list CUST-IN seq 10 deny 0.0.0.0/8 le 32
ip prefix-list CUST-IN seq 15 deny 10.0.0.0/8 le 32
ip prefix-list CUST-IN seq 20 deny 100.64.0.0/10 le 32
ip prefix-list CUST-IN seq 25 deny 127.0.0.0/8 le 32
ip prefix-list CUST-IN seq 30 deny 169.254.0.0/16 le 32
ip prefix-list CUST-IN seq 35 deny 172.16.0.0/12 le 32
ip prefix-list CUST-IN seq 40 deny 192.168.0.0/16 le 32
ip prefix-list CUST-IN seq 45 deny 224.0.0.0/3 le 32
ip prefix-list CUST-IN seq 100 permit 0.0.0.0/0 le 24
route-map CUST-IN permit 10
 match ip address prefix-list CUST-IN
exit
router bgp 65001
 address-family ipv4 unicast
  neighbor 10.0.1.1 route-map CUST-IN in
 exit-address-family
end
```

FRR applies the new inbound route-map a few seconds later. Wait a moment, then look:

```on:edge
show bgp ipv4 unicast neighbors 10.0.1.1 routes
```

<!-- only: frr -->
```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  203.0.113.0/24   10.0.1.1                 0             0 65010 ?

Displayed 1 routes and 3 total paths
```

If you run it in the same second as the change, the rejected routes may still be listed with
`Ru` (`R`, Removed) while FRR withdraws them; run it again.

<!-- /only -->
### What happened

`received-routes` still lists all seven (that's what the customer *sent*), while `routes` lists
only `203.0.113.0/24` (what you *accepted*). `0.0.0.0/0` needs its own exact deny, because
`permit 0.0.0.0/0 le 24` would otherwise match it.

<!-- only: srl -->
```show
title: Task 3, CUST-IN checks each route in sequence order
text: Each of cust's seven routes is checked top down against prefix-list CUST-IN. The first matching line decides; the arrow shows which one.
simplifies: The route-map that calls the list is left out; it permits whatever the list permits.
scene:
  type: table
  from: "inet-session-hardening: received-routes from cust and Task 3's CUST-IN, FRR 10.4"
  refs: {"routes from cust": {"first match": CUST-IN}}
tables:
  CUST-IN:
    columns: [line (seq), action, prefix]
    rows:
      - ["5", deny, 0.0.0.0/0]
      - ["10", deny, 0.0.0.0/8 le 32]
      - ["15", deny, 10.0.0.0/8 le 32]
      - ["20", deny, 100.64.0.0/10 le 32]
      - ["25", deny, 127.0.0.0/8 le 32]
      - ["30", deny, 169.254.0.0/16 le 32]
      - ["35", deny, 172.16.0.0/12 le 32]
      - ["40", deny, 192.168.0.0/16 le 32]
      - ["45", deny, 224.0.0.0/3 le 32]
      - ["100", permit, 0.0.0.0/0 le 24]
  "routes from cust":
    columns: [prefix, first match, result]
    rows: []
simulate:
  - caption: "The default route 0.0.0.0/0 matches seq 5, the exact deny. Without that line, seq 100 would accept it: 0.0.0.0/0 le 24 includes /0."
    tables: {"routes from cust": {set: [["0.0.0.0/0", "5", denied]]}}
    mark: {"routes from cust": {"0.0.0.0/0": {result: bad}}}
  - caption: "10.0.1.0/31, 10.20.0.0/16 and 10.255.0.10/32 are private space. Each one matches seq 15, deny 10.0.0.0/8 le 32."
    tables: {"routes from cust": {set: [["10.0.1.0/31", "15", denied], ["10.20.0.0/16", "15", denied], ["10.255.0.10/32", "15", denied]]}}
    mark: {"routes from cust": {"10.0.1.0/31": {result: bad}, "10.20.0.0/16": {result: bad}, "10.255.0.10/32": {result: bad}}}
  - caption: Shared address space (CGNAT), 100.64.0.0/10, matches seq 20.
    tables: {"routes from cust": {set: [["100.64.0.0/10", "20", denied]]}}
    mark: {"routes from cust": {"100.64.0.0/10": {result: bad}}}
  - caption: "203.0.113.128/26 is no bogon, but /26 is longer than le 24, so seq 100 doesn't match either. No line matches, and the list denies it."
    tables: {"routes from cust": {set: [["203.0.113.128/26", "none", denied]]}}
    mark: {"routes from cust": {"203.0.113.128/26": {result: bad}}}
  - caption: 203.0.113.0/24 passes every deny and matches seq 100. It is the only route in `routes`, while `received-routes` still lists all seven.
    tables: {"routes from cust": {set: [["203.0.113.0/24", "100", accepted]]}}
    mark: {"routes from cust": {"203.0.113.0/24": {result: ok}}}
```
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: how ge and le match, with worked examples</summary>
<!-- /only -->

<!-- only: srl -->
A bogon list is the floor, not the ceiling. The stronger filter is the one from `inet-route-leaks`: accept
<!-- /only -->
<!-- only: frr -->
A prefix-list entry has a **prefix** and optional **length bounds**. A route matches if its first
bits equal the entry's prefix (as many bits as the entry's length) *and* its own length is within
the bounds:

| Entry | Matches | Doesn't match |
|---|---|---|
| `10.0.0.0/8` | exactly `10.0.0.0/8` | `10.1.0.0/16` (wrong length) |
| `10.0.0.0/8 le 32` | `10.0.0.0/8` and every more-specific inside it | `11.0.0.0/8` (wrong bits) |
| `10.0.0.0/8 ge 24` | `/24` to `/32` inside `10.0.0.0/8` | `10.0.0.0/16` (too short) |
| `0.0.0.0/0 le 24` | every IPv4 route from `/0` to `/24` | `203.0.113.0/26` (too long) |
| `0.0.0.0/0 ge 25` | every IPv4 route `/25` or longer | anything `/24` or shorter |

With no `ge` or `le`, the match is exact. With only `le`, the lower bound is the entry's own length.
That's why `0.0.0.0/0 le 24` includes the default route: its length, 0, is inside 0 to 24.

A fuller IPv4 bogon list than this lab's, from the special-purpose registry (RFC 6890) and the
documentation and benchmarking blocks: `0.0.0.0/8`, `10.0.0.0/8`, `100.64.0.0/10`, `127.0.0.0/8`,
`169.254.0.0/16`, `172.16.0.0/12`, `192.0.0.0/24`, `192.0.2.0/24`, `192.168.0.0/16`,
`198.18.0.0/15`, `198.51.100.0/24`, `203.0.113.0/24`, `224.0.0.0/4`, `240.0.0.0/4`. The three
documentation ranges (`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`) are the ones this lab
uses as stand-ins. A "full bogon" list also adds space
that a Regional Internet Registry hasn't allocated yet; it changes as space is handed out, so it's
usually fetched from a service rather than typed.

Keep the two kinds of list apart, because only one of them goes stale. Special-purpose blocks rarely
change, so the core list is safe to type in. Unallocated space changes all the time, and an old list
blocks real networks that have just received their addresses. RFC 7454 warns that if you can't keep
that list up to date, you shouldn't filter on it at all, because the damage would probably be worse
than the risk ([RFC 7454 §6.1.2](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.2)).

</details>

```show
title: Task 3, CUST-IN checks each route in sequence order
text: Step through edge evaluating cust's seven routes against prefix-list CUST-IN. The first matching sequence decides.
tables:
  "edge: routes from cust":
    columns: [prefix, first match, result]
    rows: []
simulate:
  - caption: 0.0.0.0/0 hits seq 5, the exact deny. Without it, seq 100 would accept a default route.
    send: [{from: cust, to: edge, label: "0.0.0.0/0", color: "#c92a2a", drop: "seq 5 deny", pdu: {proto: BGP UPDATE, NLRI: 0.0.0.0/0, AS_PATH: 65010}, tag: [NLRI]}]
    tables: {"edge: routes from cust": {set: [["0.0.0.0/0", "seq 5", denied]]}}
  - caption: Private space 10.0.1.0/31, 10.20.0.0/16 and 10.255.0.10/32 all hit seq 15, deny 10.0.0.0/8 le 32.
    send: [{from: cust, to: edge, label: "10.x routes", color: "#c92a2a", drop: "seq 15 deny", pdu: {proto: BGP UPDATE, NLRI: "10.20.0.0/16 …", AS_PATH: 65010}, tag: [NLRI]}]
    tables: {"edge: routes from cust": {set: [["10.x (3 routes)", "seq 15", denied]]}}
  - caption: CGNAT space 100.64.0.0/10 hits seq 20.
    send: [{from: cust, to: edge, label: "100.64.0.0/10", color: "#c92a2a", drop: "seq 20 deny", pdu: {proto: BGP UPDATE, NLRI: 100.64.0.0/10, AS_PATH: 65010}, tag: [NLRI]}]
    tables: {"edge: routes from cust": {set: [["100.64.0.0/10", "seq 20", denied]]}}
  - caption: 203.0.113.128/26 isn't a bogon, but /26 is longer than /24, so seq 100 doesn't match and the implicit deny at the end drops it.
    send: [{from: cust, to: edge, label: "203.0.113.128/26", color: "#c92a2a", drop: "longer than /24", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.128/26, AS_PATH: 65010}, tag: [NLRI]}]
    tables: {"edge: routes from cust": {set: [["203.0.113.128/26", none, "denied (implicit)"]]}}
  - caption: 203.0.113.0/24 passes every deny and matches seq 100. It's the only route accepted.
    send: [{from: cust, to: edge, label: "203.0.113.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65010}, tag: [NLRI]}]
    tables: {"edge: routes from cust": {set: [["203.0.113.0/24", "seq 100", accepted]]}}
```

A bogon list is the floor, not the ceiling. The stronger filter is the one from `inet-route-leaks-frr`: accept
<!-- /only -->
only the prefixes this customer actually holds. The bogon list catches what that list misses, on
every session, including peers.
<!-- only: srl -->

<details class="deeper"><summary>Going deeper: a complete bogon policy, prefixes and AS numbers</summary>

The lab's list is the core. A production list adds the rest of RFC 6890's special-purpose IPv4
blocks: `192.0.0.0/24` (protocol assignments), `192.0.2.0/24`, `198.51.100.0/24` and
`203.0.113.0/24` (documentation), `198.18.0.0/15` (benchmarking) and `240.0.0.0/4` (reserved).
The lab keeps the documentation ranges because it uses them as public space.

A list like this goes stale in only one direction. In the lesson's own judgment, special-purpose
blocks change rarely enough that the core list is safe to type in. Unallocated space changes
constantly, and an old list blocks real networks that have just received their addresses. RFC 7454 warns that if you can't automate the updates, you
shouldn't filter on it at all, because the damage would probably be worse than the risk
([RFC 7454 §6.1.2](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.2)).

Two other lists matter:

- **Full bogons**: address space not yet handed out to any network, including space a Regional
  Internet Registry (RIR) holds but hasn't assigned yet ([Team Cymru](https://www.team-cymru.com/bogon-networks)). It changes as space is
  handed out, so operators fetch it from a feed (for example Team Cymru's) rather than typing it in.
- **Bogon AS numbers** in the AS path:
  - 0 (reserved, RFC 7607);
  - 23456 (AS_TRANS, a placeholder used by old 2-byte-only routers, RFC 6793);
  - 64496–64511 and 65536–65551 (documentation, RFC 5398);
  - 64512–65534 and 4200000000–4294967294 (private use, RFC 6996);
  - 65535 and 4294967295 (reserved, RFC 7300).

  A route from the Internet with one of these in its path is a leak or a
  configuration mistake; RFC 7454 §9 says not to accept private AS numbers in paths from anyone
  but customers. This lab's own ASes are private numbers, so it can't filter them.

RFC 7454 §6.1 collects the prefix recommendations, together with the /24 and /48 length limits
(§6.1.3).

</details>
<!-- /only -->

```quiz
question: "Why does CUST-IN need `seq 5 deny 0.0.0.0/0` when seq 100 only permits up to /24?"
choices:
  - text: "0.0.0.0/0 le 24 matches the default route itself, since /0 is within 0 to 24"
    correct: true
    why: "le 24 means any length from the prefix's own /0 up to /24, so the default route would be permitted without an exact deny first."
  - text: "Prefix-lists are evaluated from the highest sequence down"
    why: "They're evaluated from the lowest sequence up; the first match wins."
  - text: "Default routes are always permitted unless denied explicitly"
    why: "A route that matches nothing hits the implicit deny; the problem is that seq 100 does match it."
```

```quiz
question: "After Task 3, `received-routes` still lists seven routes from cust. Is the filter broken?"
choices:
  - text: "No: received-routes shows what cust sent; `routes` shows the one you accepted"
    correct: true
    why: "With soft-reconfiguration inbound, edge keeps the raw copy. The filter applies between the two views."
  - text: "Yes: the routes should vanish from received-routes"
    why: "Received-routes is the pre-policy view by design."
  - text: "Yes: cust should stop sending them"
    why: "edge can't make cust stop; it can only refuse to accept them."
```

```quiz
question: "Why is a customer's default route especially dangerous to accept?"
choices:
  - text: "It would attract every packet edge has no better route for, sending it through the customer"
    correct: true
    why: "A default route matches every destination, so any gap in edge's table would leak traffic into the customer."
  - text: "Default routes crash BGP"
    why: "BGP handles them fine; the harm is where traffic would go."
  - text: "It replaces all of edge's other routes"
    why: "Longer matches still win; the default only catches what nothing else matches."
```

## Implementation notes

<!-- only: srl -->
- **SR Linux 25.10 has no GTSM**, and its Access Control Lists (ACLs) can't match TTL. It can satisfy a GTSM peer by
  sending TTL 255 (`multihop maximum-hops 255`), but only on connections it opens: its SYN-ACK
  used TTL 64. Make the GTSM side `passive`. In multihop mode it also sources the session from
  `system0` unless `transport local-address` says otherwise.
- **SR Linux keychains default to `admin-state disable`.** A disabled keychain shows
  `usable false` in `info from state / system authentication keychain <name>` and the router
  sends no signature at all. TCP-MD5 keychains also require key index 1.
- **SR Linux's candidate is shared.** A failed `commit now` leaves its changes in the candidate,
  and the next session inherits them. Use `discard now` after a failed commit.
<!-- /only -->
- **FRR 10.4 supports TCP-MD5 (`password`) but not TCP-AO.** GTSM is applied to the session's own
<!-- only: srl -->
  socket with `IP_MINTTL`; drops show in `nstat` as `TcpExtTCPMinTTLDrop`.
<!-- /only -->
<!-- only: frr -->
  socket with `IP_MINTTL`; drops show in `nstat` as `TcpExtTCPMinTTLDrop`. `ttl-security hops 1`
  sets the outgoing TTL to 255 on connections the router opens and on those it accepts.
- **Changing `password` resets the session** (`Cease/Other Configuration Change`). FRR's source
  does this for any password change on an existing session.
- **A forged reset costs up to a minute here** (30 to 58 s in our runs). The far end never sees the
  reset, keeps its old session, and refuses the new connection as a collision until its next
  `KEEPALIVE` (60 s interval) draws a TCP RST from `edge`.
- **`cust` is sloppy on purpose.** It redistributes connected and static routes and sends a
  default route. Its export route-map only stops it from echoing your own routes back to you, and
  a route-map denies its management interface `eth0`, which is a lab artifact.
<!-- /only -->

## Summary

- A BGP session is a TCP connection, and TCP checks only addresses, ports and the sequence number. Your one forged reset from two hops away closed the session.
- Requiring the exact sequence number stops most blind guesses, but not an attacker who learns or guesses the right one.
- GTSM has both neighbors send with TTL 255 and accept only 255. Every router lowers the TTL, so a distant packet arrives with less, unless a tunnel or a compromised router on the path helps it.
<!-- only: srl -->
- GTSM needs both ends. SR Linux has no GTSM setting, so it took three changes to make every packet from cust arrive with TTL 255: a larger hop limit, the link address as source, and a passive edge.
<!-- /only -->
<!-- only: frr -->
- GTSM on one end only is an outage, not half protection. The session came back once both ends had the same setting.
<!-- /only -->
- TCP-MD5 signs every segment with a shared key. An unsigned segment is dropped in the kernel without a reply, so the evidence is a kernel counter, not a BGP message.
- TCP-AO replaces TCP-MD5 with stronger algorithms and key identifiers, so a key can change without a reset. FRR 10.4 doesn't support it.
- A customer should never send you private space, shared address space or a default route. Your inbound prefix list accepted one of the seven routes cust sent.
- A prefix list stops at its first match, so the default route needs its own deny line before the line that permits everything up to /24.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Blind reset attack | Forging a TCP reset for a connection whose traffic the attacker can't see | Blind TCP RST injection and exact-sequence checks |
| Receive window | The range of sequence numbers a TCP receiver accepts | Blind TCP RST injection and exact-sequence checks |
| Challenge ACK | The reply to a reset that is in the window but not exact; it asks the real peer to confirm | Blind TCP RST injection and exact-sequence checks |
| Time to Live (TTL) | A packet field that every router lowers by one, so it shows how far the packet traveled | Generalized TTL Security Mechanism (GTSM, RFC 5082) |
| Generalized TTL Security Mechanism (GTSM) | A check that a directly connected peer's packets arrive with TTL 255 | Generalized TTL Security Mechanism (GTSM, RFC 5082) |
| TCP-MD5 | TCP Option 19, a signature over each segment made with a shared password | TCP-MD5 (RFC 2385) and TCP Authentication Option (TCP-AO) (RFC 5925) |
| TCP Authentication Option (TCP-AO) | TCP Option 29, the successor to TCP-MD5, with stronger algorithms and key identifiers | TCP-MD5 (RFC 2385) and TCP Authentication Option (TCP-AO) (RFC 5925) |
| KeyID and RNextKeyID | The TCP-AO fields that name the key in use and the key wanted next | TCP-MD5 (RFC 2385) and TCP Authentication Option (TCP-AO) (RFC 5925) |
| Bogon | A prefix that should never appear in the public Internet's routing table | Bogons, martians and prefix-list evaluation |
| Implicit deny | The refusal of any route that matches no line of a prefix list | Bogons, martians and prefix-list evaluation |

## Verify

<!-- only: srl -->
```console
labctl check inet-session-hardening
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check inet-session-hardening-frr
```
<!-- /only -->

## Further consideration

1. GTSM needs both ends. You have 400 customer sessions on routers you don't control. How would
   you roll GTSM out without breaking anyone, and how would you find the ones that can't do it?
<!-- only: srl -->
2. Some operators argue that TCP-MD5 on eBGP causes more outages (mismatched or lost keys) than it
<!-- /only -->
<!-- only: frr -->
2. Many operators argue that TCP-MD5 on eBGP causes more outages (mismatched or lost keys) than it
<!-- /only -->
   prevents. When is it worth it, and what would make TCP-AO change that calculation?
3. Should a bogon list live on every router or in a central policy system? How do you keep it
   current as IANA reassigns space?
4. GTSM stops attackers more than one hop away. Who is left, and what protects you from them?

## Reference

<!-- only: srl -->
- [RFC 4953](https://www.rfc-editor.org/rfc/rfc4953.html): spoofed reset attacks against long-lived TCP sessions such as BGP (Part 1)
- [RFC 5961 §3](https://www.rfc-editor.org/rfc/rfc5961.html#section-3): exact-sequence RST handling (Part 1)
- [RFC 5082 §2.2, §3](https://www.rfc-editor.org/rfc/rfc5082.html#section-3): GTSM, send TTL 255 and accept only 255 for directly connected peers (§3 is the procedure, §2.2 the reasoning) (Part 2)
<!-- /only -->
<!-- only: frr -->
- [RFC 4953](https://www.rfc-editor.org/rfc/rfc4953.html): spoofed reset attacks against long-lived TCP sessions such as BGP; §1 and §2: blind reset attacks, Watson's 2004 CanSecWest talk, the source-port range (Concepts fold, Part 1, Introduction)
- [RFC 5961 §3–4](https://www.rfc-editor.org/rfc/rfc5961.html#section-3): exact-sequence RST handling, and challenge ACKs for RST and SYN (Concepts, Part 1)
- [CVE-2016-5696](https://nvd.nist.gov/vuln/detail/CVE-2016-5696): the challenge-ACK side channel (Concepts fold)
- [Linux ip-sysctl, `tcp_challenge_ack_limit`](https://docs.kernel.org/networking/ip-sysctl.html): global limit off by default, per-socket limits (Concepts fold)
- [Linux commit 75ff39ccc1bd, "tcp: make challenge acks less predictable"](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/commit/?id=75ff39ccc1bd5d3c455b6822ab09e533c551f758): the old limit of 100, raised to 1000 and randomized (Concepts fold)
- Linux 6.7 source, [net/ipv4/proc.c](https://github.com/torvalds/linux/blob/v6.7/net/ipv4/proc.c) and [include/net/tcp.h](https://github.com/torvalds/linux/blob/v6.7/include/net/tcp.h): TCPMD5NotFound counts a missing signature, TCPMD5Failure a wrong one; TCPMinTTLDrop counts the minimum-TTL drops (Concepts)
- FRR 10.4 source, [bgpd/bgp_network.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_network.c) and [lib/sockunion.c](https://github.com/FRRouting/frr/blob/stable/10.4/lib/sockunion.c): GTSM sets TTL 255 and IP_MINTTL (IPV6_MINHOPCOUNT for IPv6) on connections the router opens and accepts; no TCP-AO code (Part 2, Implementation notes)
- [RFC 5082 §3](https://www.rfc-editor.org/rfc/rfc5082.html#section-3): GTSM, send TTL 255 and accept only 255 for directly connected peers (Part 2); [§5.5 and Appendix A](https://www.rfc-editor.org/rfc/rfc5082.html#section-5.5): GTSM for multihop sessions, not specified by the RFC (Part 2 fold)
<!-- /only -->
- [RFC 2385](https://www.rfc-editor.org/rfc/rfc2385.html): TCP-MD5 signature option (Part 3)
<!-- only: srl -->
- [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925.html) and [RFC 5926](https://www.rfc-editor.org/rfc/rfc5926.html): TCP-AO and its algorithms (Part 3)
- [RFC 4953 §1, §2](https://www.rfc-editor.org/rfc/rfc4953.html#section-1): the history of reset attacks on BGP, why BGP sessions are easy targets, and the effect of larger windows (Concepts, Part 1, Introduction)
<!-- /only -->
<!-- only: frr -->
- [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925.html) and [RFC 5926 §3.1](https://www.rfc-editor.org/rfc/rfc5926.html#section-3.1): TCP-AO and its algorithms, the option, KeyID/RNextKeyID, traffic keys, no TCP-AO with TCP-MD5 (Concepts fold, Part 3)
- [Linux TCP-AO documentation](https://docs.kernel.org/networking/tcp_ao.html): Master Key Tuples and traffic keys (Concepts fold)
- [Kernel Newbies: Linux 6.7](https://kernelnewbies.org/Linux_6.7) (released 7 January 2024): TCP-AO support added (Concepts fold)
- [RFC 6890](https://www.rfc-editor.org/rfc/rfc6890.html): the special-purpose address registries behind bogon lists (Concepts, Part 4)
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `ttl-security hops` (GTSM, mutually exclusive with `ebgp-multihop`), `password`, `default-originate`, prefix-lists (Tasks 1–3)
- [RFC 7454 §6](https://www.rfc-editor.org/rfc/rfc7454.html#section-6): BGP operations and security, prefix filters and the /24 limit (Concepts)
- [RFC 4953 §1, §2](https://www.rfc-editor.org/rfc/rfc4953.html#section-1): the history of reset attacks on BGP, why BGP sessions are easy targets, and the effect of larger windows (Concepts, Part 1)
<!-- /only -->
- [RFC 5961 §1.3, §3.2, §7](https://www.rfc-editor.org/rfc/rfc5961.html#section-3.2): average guesses needed, the reason for the challenge ACK, and ACK throttling (Concepts, Part 1)
<!-- only: srl -->
- [RFC 5082 §1–§5](https://www.rfc-editor.org/rfc/rfc5082.html#section-1): GTSM's goal, assumptions, origins and limits (Concepts, Part 2 and its fold)
- [RFC 3682](https://www.rfc-editor.org/rfc/rfc3682.html): the first, experimental GTSM specification, 2004 (Going deeper: who thought of GTSM)
<!-- /only -->
<!-- only: frr -->
- [RFC 5082 §1–§6](https://www.rfc-editor.org/rfc/rfc5082.html#section-1): GTSM's goal, assumptions, negotiation, default-off, origins (§4), limits and applicability; October 2007 (Concepts, Part 2 and its fold)
- [RFC 3682](https://www.rfc-editor.org/rfc/rfc3682.html): the first, experimental GTSM specification, February 2004 (Going deeper: who thought of GTSM)
<!-- /only -->
- [RFC 2385 §1, §2, §4](https://www.rfc-editor.org/rfc/rfc2385.html#section-4): why the MD5 option exists, no negotiation, silent drops, lost resets, and why it has no algorithm field (Part 3)
- [RFC 5925 §1, §2.2, §7.7](https://www.rfc-editor.org/rfc/rfc5925.html#section-1) and [RFC 5926 §4](https://www.rfc-editor.org/rfc/rfc5926.html#section-4): why TCP-AO replaced TCP-MD5, how it names keys, resets after a reboot, and why two algorithms are mandatory (Concepts, Part 3)
<!-- only: srl -->
- [RFC 6952 §2.2](https://www.rfc-editor.org/rfc/rfc6952.html#section-2.2): static keys on routers are seldom changed (Concepts)
- [RFC 7454 §6.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1): special-purpose prefixes, the danger of stale lists, and prefix length as a custom (Concepts, Part 4)
- V. Bono, [7007 Explanation and Apology](http://seclists.org/nanog/1997/Apr/444) (North American Network Operators' Group (NANOG) mailing list post by the AS 7007 operator, 26 April 1997): what happened on 25 April 1997, in the operator's words (Part 4)
<!-- /only -->
<!-- only: frr -->
- [RFC 6952 §2.2](https://www.rfc-editor.org/rfc/rfc6952.html#section-2.2): most routers with static keys have never changed them, and the common reason given (Concepts)
- [RFC 7454 §6.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1): special-purpose prefixes (§6.1.1), the danger of stale lists (§6.1.2), and prefix length as a custom (§6.1.3) (Concepts, Part 4)
- [RFC 6890 §2.2.1](https://www.rfc-editor.org/rfc/rfc6890.html#section-2.2.1): the "Global" field of the special-purpose registries (Concepts)
- [RFC 4271 §6.8](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.8): connection collision detection, which makes cust turn away edge's new connection (Part 1)
- [RFC 5925 §1.2, §1.3, §5.2](https://www.rfc-editor.org/rfc/rfc5925.html#section-1.3): TCP-AO versus TLS and TCP-MD5, key changes without a key ID, and the key-derivation context (Concepts)
- [RFC 4953 §2.2, §2.4](https://www.rfc-editor.org/rfc/rfc4953.html#section-2.4): why BGP sessions are easy targets and why larger windows weakened the sequence check; the 2004 Watson talk is its reference [48] (Concepts, Part 1)
<!-- /only -->
- A. Chadd, [Murphy's Law Strikes Again: AS7007](https://lists.ucc.gu.uwa.edu.au/pipermail/lore/2006-August/000040.html) (mailing list post, 2006): what happened after the AS 7007 router was disconnected (Part 4)
<!-- only: srl -->
- [RFC 6890](https://www.rfc-editor.org/rfc/rfc6890.html): the special-purpose address registries behind bogon lists (Part 4)
- [FRR 10.4 bgp_network.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_network.c) and [Linux net/ipv4/tcp_ipv4.c](https://github.com/torvalds/linux/blob/master/net/ipv4/tcp_ipv4.c): FRR sets the socket's minimum TTL to 256 minus the ttl-security hop count; the kernel counts drops in TCPMinTTLDrop (Concepts, Part 2)
- [RFC 7454 §6.1, §9](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1): BGP operations and security: prefix filters, /24 and /48 limits, private AS numbers in paths (Going deeper: a complete bogon policy)
- [RFC 7607](https://www.rfc-editor.org/rfc/rfc7607.html), [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793.html), [RFC 5398](https://www.rfc-editor.org/rfc/rfc5398.html), [RFC 6996](https://www.rfc-editor.org/rfc/rfc6996.html), [RFC 7300](https://www.rfc-editor.org/rfc/rfc7300.html): AS 0, AS_TRANS, documentation, private-use and last ASNs (Going deeper: a complete bogon policy)
- [Team Cymru: Bogon networks](https://www.team-cymru.com/bogon-networks): fullbogons, including RIR space not yet assigned, as BGP, DNS and HTTP feeds (Going deeper: a complete bogon policy)
- [Linux ip-sysctl, `ip_local_port_range`](https://docs.kernel.org/networking/ip-sysctl.html): default ephemeral range 32768–60999 (Going deeper: blind reset)
- [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html): `ttl-security`, `passive`, `password`, prefix-lists (Tasks 1–3)
- [SR Linux documentation](https://documentation.nokia.com/srlinux/): BGP multihop, transport local-address, keychains (Tasks 1–2)
- [Nokia SR Linux YANG models v25.10.1, `srl_nokia-keychains.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-keychains.yang): keychain `type` enum includes `tcp-ao` in the release this lab runs
<!-- /only -->
<!-- only: frr -->
- V. Bono (MAI Network Services), [7007 Explanation and Apology](https://seclists.org/nanog/1997/Apr/444) (North American Network Operators' Group mailing list, 26 April 1997): the operator's account, with times, of the incident (Part 4)
<!-- /only -->
- Wikipedia, [AS 7007 incident](https://en.wikipedia.org/wiki/AS_7007_incident): the 1997 de-aggregation leak (Part 4)
<!-- only: srl -->
- [Ubuntu security notice for CVE-2016-5696](https://ubuntu.com/security/CVE-2016-5696): challenge ACK rate in Linux before 4.7 (Going deeper: how many guesses a blind reset really takes)
- [Kernel Newbies, Linux 6.7](https://kernelnewbies.org/Linux_6.7): adds TCP-AO, RFC 5925; released 7 January 2024 (Going deeper: inside TCP-AO)
<!-- /only -->
- [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): `-n` updates the history without printing, a plain call prints the increments since the last one, `-a` absolute values, `-s` leaves the history alone, `-z` zeros (Concepts, Parts 2 and 3)
<!-- only: srl -->
- Live output from this lab (Dec 11 2026): after `nstat -n`, `TcpExtTCPMinTTLDrop` +1 for each of three forged resets; `TcpExtTCPMD5NotFound` +7, +12, +21 at 5, 60 and 120 s after the `password` line (Parts 2 and 3)
<!-- /only -->
<!-- only: frr -->
- Live capture from this lab (Dec 2026, FRR 10.4): after the forged reset, `edge` retried after 2, 4, 8 and 16 s and got `Cease/Connection Collision Resolution` each time; `cust`'s next `KEEPALIVE` on the old connection drew a TCP RST from `edge`, and `cust` reconnected about 1 s later (outages of 30, 37 and 58 s in three runs) (Part 1)
- Live output from this lab (Dec 11 2026): `TcpExtTCPMinTTLDrop` 16 after 20 s of one-sided GTSM and 20 once the session was back; after `nstat -n`, +1 for each of three forged resets; `TcpExtTCPMD5NotFound` +3, +9, +18 at 5, 30 and 60 s after the `password` line (Parts 2 and 3)
<!-- /only -->
