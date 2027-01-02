# Source address validation: BCP 38 and uRPF

## Introduction

**What it is.** Source address validation means checking, at the edge, that a packet's source
address really belongs to the network it came from. Best Current Practice (BCP) 38 does it with a
filter on each customer link. Unicast Reverse Path Forwarding (uRPF) does it by asking the routing
table whether the source is reachable the way the packet came in.

**The problem it solves.** Routers forward on the destination address and never check the source,
so any host can forge one. Forged sources make reflection attacks possible: an innocent server
answers requests the victim never sent. The only router that knows which sources are honest is the
one at the customer's edge, and a customer with two providers makes the check harder than it looks.

**Where it came from.** `inet-reading-spoofing-and-ddos` told how the Internet Protocol (IP) came to carry unchecked source
addresses, and who wrote BCP 38 and the uRPF documents. This lab puts those documents to work on
one edge router.

**Where this lab fits.** This is the first hands-on lab of the last part of the Internet edge module,
after `inet-reading-spoofing-and-ddos`. You watch a forged ping reach a victim, filter it with BCP
38, try strict and loose uRPF on a multihomed customer, and filter by what the customer announces.
`inet-ddos-rtbh` comes next and deals with floods you can't filter yourself.

## Before you start

<!-- only: srl -->
- `inet-session-hardening`: protecting the Border Gateway Protocol (BGP) session itself, and why the edge is where you
<!-- /only -->
<!-- only: frr -->
- `inet-session-hardening-frr`: protecting the Border Gateway Protocol (BGP) session itself, and why the edge is where you
<!-- /only -->
  enforce rules; also what a bogon is (an address that should never appear on the public Internet).
- `inet-multihoming-te`: AS-path prepending and why inbound and outbound paths differ.
- General networking: how a router picks a route by longest match, what a ping request and reply are,
  and how to read a packet capture.

## Scenario

You run `pe` (Autonomous System (AS) 65001), an Internet Service Provider (ISP) edge router.
Two kinds of customer connect to it. Broadband users sit on a local area network (LAN),
`198.51.100.0/24`, and one of them is `attacker`. The other is `cust` (AS 65010), a business that
buys service from you *and* from `up` (AS 65002). A customer with two providers is
**multihomed**. Its web server, `server`, lives on `203.0.113.0/24`.

This morning `cust` called: `server` is being flooded with replies to pings it never sent. The
replies come from `reflector`, an ordinary public server. Your job has three parts: find out how
that's possible, make sure none of the forged traffic starts in your network, and keep `cust`'s
multihoming working.

| Node | Role | AS | Addresses |
|---|---|---|---|
<!-- only: srl -->
| `pe` | your edge router (SR Linux) | 65001 | system0 `10.255.0.1`, e1-1 `198.51.100.1/24` → attacker, e1-2 `10.0.1.0/31` → cust, e1-3 `10.0.2.0/31` → up |
<!-- /only -->
<!-- only: frr -->
| `pe` | your edge router (FRR) | 65001 | lo `10.255.0.1`, eth1 `198.51.100.1/24` → attacker, eth2 `10.0.1.0/31` → cust, eth3 `10.0.2.0/31` → up |
<!-- /only -->
| `cust` | multihomed business (FRR) | 65010 | lo `10.255.0.10`, eth1 `10.0.1.1/31` → pe, eth2 `10.0.3.1/31` → up, eth3 `203.0.113.1/24` → server |
| `up` | another provider, the rest of the Internet (FRR) | 65002 | lo `10.255.0.2`, eth1 `10.0.2.1/31` → pe, eth2 `10.0.3.0/31` → cust, eth3 `192.0.2.1/24` → reflector |
| `attacker` | one of your broadband users | | `198.51.100.10` |
| `server` | cust's web server | | `203.0.113.10` |
| `reflector` | any public server that answers pings | | `192.0.2.10` |

`cust` does its own traffic engineering. It prepends toward `up`: it makes its path through `up`
look longer, so traffic for `203.0.113.0/24` *arrives* via `pe`. Its own outbound traffic takes the
shortest path, so traffic to `reflector` *leaves* via `up`. Remember this asymmetry for Part 3.

## Concepts for this lab

For the full background on source address validation and Distributed Denial of Service (DDoS)
mitigation, read `inet-reading-spoofing-and-ddos`. Everything you need for this lab is taught here.

### Source spoofing, reflection and amplification

A router forwards a packet by its **destination** address only. It looks that address up in its
Forwarding Information Base (FIB), the table of routes it actually forwards with. Standard Internet
Protocol (IP) forwarding is stateless and never checks the **source** address. Nothing asks whether
the source belongs on the interface where the packet arrived. So any host that can craft raw packets
can write a victim's address in the source field. That is **source spoofing**.

Spoofing powers **reflection attacks**. The attacker sends requests to public servers with the
victim's address as the source. Every server obediently replies to the victim, and the attacker's
real address stays hidden. The requests are stateless ones, such as Internet Control Message
Protocol (ICMP) pings, Domain Name System (DNS) queries or Network Time Protocol (NTP) queries. In
this lab, `attacker` (`198.51.100.10`) sends them to `reflector` (`192.0.2.10`) with `server`'s
address (`203.0.113.10`) as the source.

Sometimes a small User Datagram Protocol (UDP) request triggers a much larger reply. Then reflection
becomes **amplification**, multiplying the attacker's bandwidth dozens of times over. The United
States Computer Emergency Readiness Team (US-CERT) reported research by Christian Rossow that put DNS
replies at 28 to 54 times the size of the query.

<!-- only: frr -->
<details class="deeper"><summary>Going deeper: amplification factors and real attacks</summary>

The **bandwidth amplification factor** is the reply size divided by the request size. Published
values from the United States Computer Emergency Readiness Team's 2014 advisory and later
reports:

| Protocol (UDP port) | Request that's abused | Amplification |
|---|---|---|
| DNS (53) | an `ANY` query to an open resolver | 28 to 54× |
| NTP (123) | the old `monlist` command, which returns the last 600 clients | up to 557× |
| Simple Service Discovery Protocol (1900) | a discovery request to home devices | about 30× |
| Connection-less Lightweight Directory Access Protocol (389) | a directory query to an exposed server | 56 to 70× |
| memcached (11211) | a `get` of a large stored value | 10,000× and more |

Every one of them needs a spoofed source to aim the replies, and every one runs over UDP, which has
no handshake to prove the source address is real. A Transmission Control Protocol (TCP) server
is a much poorer reflector. It answers a synchronize (SYN) with one small SYN-ACK, which it may
repeat a few times if no answer comes, and sends nothing more until the forged client completes the
handshake, which it never does
([Request for Comments (RFC) 4987 §2](https://www.rfc-editor.org/rfc/rfc4987.html#section-2)).

In February 2018 GitHub received 1.35 terabits per second from exposed memcached servers. The
traffic came from tens of thousands of endpoints. The attack only worked because the requests
carried GitHub's addresses as their source, which is exactly what Best Current Practice (BCP) 38
filtering stops where it is deployed
([GitHub, 2018](https://github.blog/news-insights/company-news/ddos-incident-report/)).

</details>

<!-- /only -->
Why not simply make every router check? The router requirements of 1995 did ask for the ability to
compare a packet's source with the forwarding table. They also said it must be off by default,
because it can discard valid packets where paths are asymmetric
([Request for Comments (RFC) 1812 §5.3.8](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.8)).
Whoever turns the check on therefore has to know their links. Parts 2 to 4 of this lab are about
learning which check suits which link.

### Ingress filtering: BCP 38 (RFC 2827)

<!-- only: srl -->
Once a spoofed packet is inside the Internet core, nobody can catch it. Transit routers carry
traffic for thousands of prefixes on every link, so they can't tell which source address belongs on
which interface. Only one place knows the truth: the customer access edge, where the customer
connects. A router further away can only tell that a source could exist somewhere in a prefix, not
that this customer owns it ([RFC 3704 §5](https://www.rfc-editor.org/rfc/rfc3704.html#section-5)).
**Best Current Practice (BCP) 38** (RFC 2827 §3) stops spoofing there.
<!-- /only -->
<!-- only: frr -->
Filtering works best next to the source. A first-hop router can check that traffic from its
neighboring end system is correctly addressed, while a router further away can only check that such
a system could exist in the indicated prefix
([RFC 3704 §5](https://www.rfc-editor.org/rfc/rfc3704.html#section-5)). The lesson's own reasoning
adds that transit routers carry traffic for thousands of prefixes on every link, so they have no
short list of sources that belong on each interface. The customer access edge does, because the
customer connects there. **Best Current Practice (BCP) 38** (RFC 2827 §3) stops spoofing there.
<!-- /only -->

The tool is an inbound **Access Control List (ACL)** on each customer-facing interface. An ACL is a
list of numbered rules, checked from top to bottom; the first match wins. This one accepts packets
whose source falls inside that customer's assigned prefixes and drops everything else. Part 2
builds one for the broadband LAN, and Part 4 one for `cust`'s BGP link.

The filter buys two things. Forged packets stop at the edge, and the ones that remain are
**traceable**: if a flood does leave your network, its sources lie in prefixes you know, so you can
find the customer. It has limits as well. It does nothing against a flood sent from real addresses
([RFC 2827 §1](https://www.rfc-editor.org/rfc/rfc2827.html#section-1)), and it needs upkeep, since a
list that misses a customer's new prefix drops that customer's honest traffic.
<!-- only: frr -->

FRR itself has no interface ACLs for forwarded packets: its access lists filter routing information,
and the Linux kernel underneath does the forwarding
([FRR: Filtering](https://docs.frrouting.org/en/latest/filter.html)). So on `pe` you build the ACL in the kernel, with **tc** (traffic control) and its
**flower** classifier. A `clsact` queueing discipline gives an interface an `ingress` hook. Each
`tc filter` on it is one ACL entry, with three parts: a `pref` (the entry number, lowest first), a
match such as `src_ip 198.51.100.0/24`, and an action, `pass` or `drop`. The first entry that matches decides.

<details class="deeper"><summary>Going deeper: where tc ingress sits in the Linux receive path</summary>

A received packet passes these stages in order: the driver, packet capture taps (what `tcpdump`
reads), **tc ingress** (the `clsact` hook), netfilter's `ingress` hook if a table uses it, netfilter
`prerouting`, the **routing decision** (where `rp_filter` runs), then `forward` or
`input`. So a `tc` drop happens before connection tracking, before Network Address Translation
(NAT) and before any route lookup: the cheapest place to throw a packet away. It also means a tc filter sees the packet exactly as it
arrived on the wire, with the forged source unchanged.

`clsact` isn't really a queueing discipline: it queues nothing. It exists only to give an
interface two attachment points, `ingress` and `egress`, for classifiers like `flower`
(Linux kernel source, net/sched/sch_ingress.c). Each filter
has a `pref` (priority) and is tried in ascending order; `flower` matches on parsed header fields
(addresses, ports, virtual LAN tags, protocol). On network cards that support it, the same flower
rules can be **offloaded** to hardware. The kernel flag behind `not_in_hw` means the filter isn't
offloaded, which is the case here (Linux kernel source, include/uapi/linux/pkt_cls.h).

</details>
<!-- /only -->

### Unicast Reverse Path Forwarding (uRPF, RFC 3704 and RFC 8704)

Keeping ACLs right by hand for hundreds of BGP customers, whose prefixes change, is error-prone.
**Unicast Reverse Path Forwarding (uRPF)** automates ingress filtering by turning the FIB lookup
around. Before forwarding a packet by its destination, the router also looks up the packet's
**source** in the FIB. Then it asks: is that source reachable via the interface where the packet
arrived?

There are four standard strengths of that check. Each answers the question a little differently:

| Mode | RFC | Accepts the packet when… |
|---|---|---|
| **Strict** | RFC 3704 §2.2 | the *best* route back to the source leaves by the arrival interface |
| **Feasible-path** | RFC 3704 §2.3 | *any* feasible (alternate) BGP route to the source points out the arrival interface, even one that lost best-path selection |
| **Enhanced Feasible-Path (EFP-uRPF)** | RFC 8704 §3.1.1 | the source is in any prefix originated by that customer's AS, announced on *any* interface |
| **Loose** | RFC 3704 §2.4 | *any* route to the source exists in the FIB, on any interface |

Each mode trades precision against tolerance for multihoming. Part 3 tries strict and loose and
shows what each one costs. Part 4 covers the other two, and ends with all four side by side.

<details class="deeper"><summary>Going deeper: who built the uRPF variants</summary>

**Who built the uRPF variants.** Neil Jarvis and Barry Greene created loose uRPF
([RFC 5635, Appendix C](https://www.rfc-editor.org/rfc/rfc5635.html#appendix-C)). The authors of
EFP-uRPF came from the United States National Institute of Standards and Technology (NIST) and Juniper
([RFC 8704 §1](https://www.rfc-editor.org/rfc/rfc8704.html#section-1)).

</details>

On Linux (which FRR uses for its data plane), uRPF is a per-interface setting,
`net.ipv4.conf.<iface>.rp_filter`: `0` = off, `1` = strict, `2` = loose. The kernel applies the
higher of the `all` value and the interface's own value. Every packet it drops adds one to the
counter `TcpExtIPReversePathFilter`.

<!-- only: frr -->
<details class="deeper"><summary>Going deeper: how Linux runs the reverse-path check</summary>

When a packet arrives and must be routed, the kernel calls `fib_validate_source()`: it does a
second route lookup with source and destination swapped, as though replying. In strict mode the
packet passes if that lookup's egress device is the interface the packet came in on. With an
equal-cost multipath route, any of the next hops counts, so strict mode doesn't break
load-balanced links. In loose mode it passes if the lookup finds any route at all that isn't a
blackhole or unreachable route.

Three details catch people. The check runs only for packets the kernel routes, so a packet dropped
earlier by tc never reaches it, yet `tcpdump` still shows it, because capture taps the packet
first. `rp_filter` is IPv4 only: for IPv6 you write the same check in nftables, `fib saddr . iif oif missing drop` (strict) or
`fib saddr oif missing drop` (loose). And drops are silent: there's no ICMP error, only the
`TcpExtIPReversePathFilter` counter, plus a log line if `log_martians` is on.

</details>

<!-- /only -->
### Reading the `show` and shell output in this lab

- `ip route get <ip>` prints the exact FIB lookup Linux makes to reach `<ip>`. Look for
  `via <next-hop> dev <iface>`: that interface is the arrival interface strict uRPF demands.
- `nstat -az TcpExtIPReversePathFilter` prints how many packets Linux reverse-path filtering has
  dropped since the node started. After `nstat -n`, a plain `nstat -z TcpExtIPReversePathFilter`
  prints only the drops since then.
<!-- only: srl -->
- `show network-instance default protocols bgp neighbor 10.0.1.1 received-routes ipv4` on SR Linux
  lists every prefix `cust` advertised to `pe`. That list is the source of truth for an ingress ACL
  built from the customer's prefixes.
<!-- /only -->
<!-- only: frr -->
- `show bgp ipv4 unicast neighbors 10.0.1.1 received-routes` on `pe` lists every prefix `cust`
  advertised to `pe`. That list is the source of truth for an ingress ACL built from the customer's
  prefixes.
- `tc -s filter show dev <iface> ingress` lists the filter entries on an interface, with a counter
  each: `Sent <bytes> <n> pkt (dropped <n>, …)`. On a `pass` entry, `Sent` counts the packets it
  let through; on a `drop` entry, `dropped` counts the packets it threw away.
<!-- /only -->

## Part 1 — A forged return address

### The idea

Every IP packet carries a **source address**, and nothing in IP checks it. The sender writes it,
like the return address on a letter. Anyone who can send raw packets can write someone else's
address there. That's **spoofing**.

On its own, a spoofed packet is a one-way shout: the answer goes to the forged address, not to the
attacker. Attackers use exactly that. In a **reflection attack**, the attacker sends requests to
lots of public servers with the victim's address as the source. Every server answers the victim.

```mermaid
sequenceDiagram
    participant attacker
    participant reflector
    participant server
    attacker->>reflector: echo request, source 203.0.113.10
    reflector->>server: echo reply
    Note over server: replies to pings it never sent
```

The attacker stays hidden: the victim only sees the reflectors. Some services, such as DNS or NTP,
answer a small question with a big reply. With them this also becomes **amplification**: a few
bytes from the attacker turn into many times more at the victim.

<!-- only: srl -->
Step through one reflected ping in this lab:

```show
title: A spoofed ping, reflected
text: The request carries server's address as its source, so the reply goes to server.
simulate:
  - caption: attacker writes server's address 203.0.113.10 in the source field of a ping for reflector. pe and up route it by its destination address and never look at the source.
    send:
      - {path: [attacker, pe, up, reflector], label: "echo, src 203.0.113.10", color: "#e8590c", pdu: {proto: ICMP echo request, Source IP: 203.0.113.10, Destination IP: 192.0.2.10}, tag: [Source IP]}
  - caption: reflector does what any host does and answers the source address. The reply travels to server, which never sent a ping, and attacker sees nothing.
    send:
      - {path: [reflector, up, pe, cust, server], label: "echo reply", color: "#c2255c", pdu: {proto: ICMP echo reply, Source IP: 192.0.2.10, Destination IP: 203.0.113.10}, tag: [Destination IP]}
```

<!-- /only -->
### See it happen

<!-- only: srl -->
**Predict:** `attacker` sends five pings to `reflector` with `server`'s address as the source. How
many lines will `server`'s capture show, and will any of them be echo requests?
<!-- /only -->
<!-- only: frr -->
Step through the forged request you're about to send. The **Predict** below asks where the answer
goes:

```show
title: A spoofed ping, reflected
text: "The request carries server's address as its source. Follow it to reflector, then predict where the reply goes. Or run Spoof: attacker pings reflector as server and watch the real forged request and its reply on reflector's link."
live: {link: "up:eth3", filter: "ICMP", match: "request|reply"}
simulate:
  - caption: attacker builds an echo request with destination address 192.0.2.10 (reflector) and source address 203.0.113.10, which belongs to server. pe receives it on ingress interface eth1 and forwards it by destination, as routers do.
    send:
      - {path: [attacker, pe, up], label: "echo, src 203.0.113.10", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 203.0.113.10 (forged), Destination IP: 192.0.2.10}, tag: [Source IP]}
  - caption: up delivers it to reflector. All reflector can see is the packet itself, with source address 203.0.113.10 written in it.
    send:
      - {path: [up, reflector], label: "echo, src 203.0.113.10", color: "#e8590c"}
```

**Predict:** `attacker` sends five pings to `reflector` with `server`'s address as the source. Where
do the replies go, how many lines will `server`'s capture show, and does `attacker` see any of
them?
<!-- /only -->

Start the capture on `server` first; it stops by itself after 15 seconds:

```bash on:server
timeout 15 tcpdump -lni eth1 icmp
```

Within those 15 seconds, send the forged pings from `attacker` with Scapy, a packet-crafting tool:

```bash on:attacker
python3 -c "from scapy.all import *; send(IP(src='203.0.113.10', dst='192.0.2.10')/ICMP(), count=5, inter=0.2)"
```

### What happened

`server`'s capture shows five lines like `IP 192.0.2.10 > 203.0.113.10: ICMP echo reply`, and no
requests. `reflector` did nothing wrong: it answered a ping. `pe` did nothing wrong by today's rules
either: it routes packets by their *destination* and never looked at the source. That's the gap.
The **Tests** panel has both steps as buttons: **Watch for reflected replies on server (8 s)** and
**Spoof: attacker pings reflector as server**.

Here is the header Scapy built, as `pe` receives it from `attacker`. Every field is just bytes the
sender chose:

```figure
type: header
title: IPv4 header of attacker's forged echo request
note: "Layout from RFC 791 §3.1; values from the Scapy line above (Scapy's default TTL is 64)."
fields:
  - {name: Version, short: Ver, bits: 4, value: 4}
  - {name: Internet Header Length, short: IHL, bits: 4, value: 5}
  - {name: Type of Service, short: ToS, bits: 8, value: 0}
  - {name: Total Length, bits: 16}
  - {name: Identification, bits: 16}
  - {name: Flags, bits: 3}
  - {name: Fragment Offset, bits: 13}
  - {name: Time to Live, short: TTL, bits: 8, value: 64}
  - {name: Protocol, short: Proto, bits: 8, value: 1, about: ICMP}
  - {name: Header Checksum, bits: 16, about: "computed by Scapy over the forged header, so it is valid"}
  - {name: Source Address, bits: 32, value: 203.0.113.10, highlight: true, about: "server's address, written by attacker"}
  - {name: Destination Address, bits: 32, value: 192.0.2.10, about: "reflector: the only field pe's route lookup reads"}
```

The Header Checksum doesn't help. RFC 791 defines it as a checksum on the header only. Every router
recomputes it, because fields such as the Time to Live (TTL) change on the way. So a sender that
forges the source simply computes it over the forged header. Nothing in IPv4 authenticates the
source. A check has to come from the network, using what it knows about which addresses belong on
which link. That is the rest of this lab.

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: how a host forges a source, and how common it still is</summary>

A normal program can't choose its source address: the kernel fills it in from the outgoing
interface. A tool such as Scapy instead builds the whole packet itself and hands it to the kernel
through a **raw socket** (with the `IP_HDRINCL` option on, "the packet must contain an IP header")
or a packet socket, so the kernel sends the source address as written. Only a privileged process
(root, or one with the `CAP_NET_RAW` capability) may open a raw socket. On a botnet of compromised
machines, attackers have that.

ICMP echo is a weak reflector: the reply is the same size as the request, so it reflects without
amplifying. The lab uses it because it's harmless and easy to see. The same Scapy line with a
UDP packet to port 53 or 123 of an open server is what a real amplification attack sends.

How many networks still let forged sources out? The Center for Applied Internet Data Analysis
(CAIDA) Spoofer project runs tests from volunteers' machines and publishes the results. Its
summary of the last year's tests still lists hundreds of tested IP blocks and ASes that let spoofed
packets leave, more than two decades after BCP 38 (RFC 2827, 2000).

</details>

```show
title: What pe looked at, and what it didn't
text: Step through one forged ping from attacker and the reply that lands on server.
simulate:
  - caption: attacker writes server's address 203.0.113.10 as the source. pe enters it on e1-1, looks only at the destination 192.0.2.10, and forwards it to up.
    send: [{path: [attacker, pe, up, reflector], label: "echo, forged source", color: "#e8590c", pdu: {proto: ICMP echo request, Source: 203.0.113.10 (forged), Destination: 192.0.2.10}, tag: [Source]}]
    ports: {pe:e1-1: {text: "no source check", tone: warn}}
  - caption: reflector answers the source address it was given. The reply travels to server, which never sent a ping.
    send: [{path: [reflector, up, pe, cust, server], label: "echo reply", color: "#c2255c", pdu: {proto: ICMP echo reply, Source: 192.0.2.10, Destination: 203.0.113.10}, tag: [Destination]}]
  - caption: attacker sees nothing back, and server's capture shows only replies from reflector. The real sender stays hidden.
```
<!-- /only -->
<!-- only: frr -->
```show
title: What pe looked at, and what it didn't
text: "Step through one forged ping from attacker and the reply that lands on server. Or run Spoof: attacker pings reflector as server and watch the real replies arrive at server, which never sent a ping."
live: {link: "server:eth1", filter: "ICMP", match: "reply", label: "reflected reply", color: "#c92a2a"}
simulate:
  - caption: attacker writes server's address 203.0.113.10 as the source. pe receives it on eth1, looks only at the destination 192.0.2.10, and forwards it to up.
    send: [{path: [attacker, pe, up, reflector], label: "echo, forged source", color: "#e8590c", pdu: {proto: ICMP echo request, Source: 203.0.113.10 (forged), Destination: 192.0.2.10}, tag: [Source]}]
    ports: {pe:eth1: {text: "no source check", tone: warn}}
  - caption: reflector answers the source address it was given. The reply travels to server, which never sent a ping.
    send: [{path: [reflector, up, pe, cust, server], label: "echo reply", color: "#c2255c", pdu: {proto: ICMP echo reply, Source: 192.0.2.10, Destination: 203.0.113.10}, tag: [Destination]}]
  - caption: attacker sees nothing back, and server's capture shows only replies from reflector. The real sender stays hidden.
```
<!-- /only -->

```quiz
question: "attacker sends pings with source 203.0.113.10. Where do the echo replies go?"
choices:
  - text: "To server, because reflector replies to the source address written in the packet"
    correct: true
    why: "Replies go to the source address, whoever really sent the request. That's how reflection attacks hide the attacker."
  - text: "Back to attacker, because pe remembers who sent the request"
    why: "Routers forward each packet on its own and keep no record of who sent what."
  - text: "Nowhere, because reflector detects the forgery"
    why: "reflector has no way to know the source is forged; it just answers."
```

<!-- only: srl -->
```quiz
question: "Why did pe forward the forged packets without complaint?"
choices:
  - text: "Normal forwarding looks only at the destination address; nothing checked the source"
    correct: true
    why: "That's the gap BCP 38 and uRPF close: a source check at the edge."
  - text: "203.0.113.10 is in pe's routing table, so it's allowed"
    why: "pe didn't look at the source at all before Task 1."
  - text: "ICMP is never filtered"
    why: "ACLs can filter ICMP like anything else; none was configured."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why did pe forward the forged packets without complaint?"
choices:
  - text: "Normal forwarding looks only at the destination address; nothing checked the source"
    correct: true
    why: "That's the gap BCP 38 and uRPF close: a source check at the edge."
  - text: "203.0.113.10 is in pe's routing table, so it's allowed"
    why: "pe didn't look at the source at all before Task 1."
  - text: "ICMP is never filtered"
    why: "Filters can match ICMP like anything else; none was configured yet."
```
<!-- /only -->

## Part 2 — Ingress filtering: BCP 38

### The idea

The forged packets entered the Internet through *your* network. Only one place knows for sure which
addresses `attacker` may use: the router that connects it. `pe` knows its broadband LAN is
`198.51.100.0/24`. Anything arriving from that LAN with another source address is forged.

Dropping it there is **ingress filtering**, written up in 2000 as BCP 38 (RFC 2827 §3). It's like a
<!-- only: srl -->
post office that refuses letters with a return address from another town. Most of the benefit goes
<!-- /only -->
<!-- only: frr -->
post office that refuses letters with a return address from another town. Much of the benefit goes
<!-- /only -->
to others: it stops your customers from attacking everyone else, so it works best when most networks
do it.

You do get something back. A filter that also refuses packets claiming *your own* addresses, on
<!-- only: srl -->
every border, stops outsiders from posing as your management systems to reach your routers
<!-- /only -->
<!-- only: frr -->
every border, helps keep outsiders from posing as your management systems to reach your routers
<!-- /only -->
([RFC 3704 §3.2](https://www.rfc-editor.org/rfc/rfc3704.html#section-3.2)). And when somebody
reports an attack from your network, the source address in the report at least points at the right
customer LAN.

<!-- only: srl -->
`pe` does it with an ACL: a numbered list of rules, checked in order until one matches.
<!-- /only -->
<!-- only: frr -->
`pe` does it with an ACL: a numbered list of rules, checked in order until one matches. On `pe` the list lives in the Linux kernel as `tc` filters (see Concepts), and the entry
number is the filter's `pref`.
<!-- /only -->

<!-- only: srl -->
| Entry | Matches | Action |
<!-- /only -->
<!-- only: frr -->
| Entry (`pref`) | Matches | Action |
<!-- /only -->
|---|---|---|
<!-- only: srl -->
| 10 | source in `198.51.100.0/24` | accept |
| 20 | anything | drop |
<!-- /only -->
<!-- only: frr -->
| 10 | source in `198.51.100.0/24` | pass |
| 20 | any IPv4 packet | drop |
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart TD
    A["packet in on e1-1"] --> B{"source in 198.51.100.0/24?"}
    B -->|"yes: entry 10"| C["accept, route as usual"]
    B -->|"no: entry 20"| D["drop"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart TD
    A["packet in on eth1"] --> B{"source in 198.51.100.0/24?"}
    B -->|"yes: entry 10"| C["accept, route as usual"]
    B -->|"no: entry 20"| D["drop"]
```
<!-- /only -->

**Predict:** once the filter is on, what will Scapy on `attacker` report, and what will `server`
capture?

<!-- only: srl -->
**Task 1.** Create the filter and attach it to `pe`'s broadband interface, inbound:
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `pe`'s **Shell** tab, give the broadband interface `eth1` an ingress hook and add
the two entries:
<!-- /only -->

<!-- only: srl -->
```on:pe
enter candidate
set / acl acl-filter home-in type ipv4 description "BCP 38: only home's own addresses may enter"
set / acl acl-filter home-in type ipv4 entry 10 description "home's prefix"
set / acl acl-filter home-in type ipv4 entry 10 match ipv4 source-ip prefix 198.51.100.0/24
set / acl acl-filter home-in type ipv4 entry 10 action accept
set / acl acl-filter home-in type ipv4 entry 20 description "anything else is spoofed"
set / acl acl-filter home-in type ipv4 entry 20 action drop
set / acl interface ethernet-1/1.0 interface-ref interface ethernet-1/1
set / acl interface ethernet-1/1.0 interface-ref subinterface 0
set / acl interface ethernet-1/1.0 input acl-filter home-in type ipv4
commit now
```
<!-- /only -->
<!-- only: frr -->
```bash on:pe
tc qdisc add dev eth1 clsact
tc filter add dev eth1 ingress pref 10 protocol ip flower src_ip 198.51.100.0/24 action pass
tc filter add dev eth1 ingress pref 20 protocol ip flower action drop
tc filter show dev eth1 ingress
```
<!-- /only -->

<!-- only: srl -->
```on:pe
info acl interface ethernet-1/1.0
```
<!-- /only -->
<!-- only: frr -->
```text
filter protocol ip pref 10 flower chain 0 handle 0x1
  eth_type ipv4
  src_ip 198.51.100.0/24
  not_in_hw
	action order 1: gact action pass
...
filter protocol ip pref 20 flower chain 0 handle 0x1
  eth_type ipv4
  not_in_hw
	action order 1: gact action drop
```

`protocol ip` limits each entry to IPv4, so Address Resolution Protocol (ARP), which the LAN needs
to find `pe` at all, passes untouched. `not_in_hw` means the kernel does the matching in software;
on a router with a hardware data plane the same list would be programmed into the forwarding chip.
<!-- /only -->

Repeat the experiment: start the capture on `server`, then send the forged pings from `attacker`.

```bash on:server
timeout 15 tcpdump -lni eth1 icmp
```

```bash on:attacker
python3 -c "from scapy.all import *; send(IP(src='203.0.113.10', dst='192.0.2.10')/ICMP(), count=5, inter=0.2)"
ping -c3 -W1 192.0.2.10
```

<!-- only: frr -->
Then read the counters on `pe`:

```bash on:pe
tc -s filter show dev eth1 ingress
```

```text
filter protocol ip pref 10 flower chain 0 handle 0x1
  src_ip 198.51.100.0/24
	action order 1: gact action pass
	Sent 252 bytes 3 pkt (dropped 0, overlimits 0 requeues 0)
...
filter protocol ip pref 20 flower chain 0 handle 0x1
	action order 1: gact action drop
	Sent 140 bytes 5 pkt (dropped 5, overlimits 0 requeues 0)
```

<!-- /only -->
### What happened

Scapy still reports `Sent 5 packets`, but `server` captures `0 packets`: `pe` dropped them on the way
<!-- only: srl -->
in. The normal ping from `attacker`'s own address still gets its replies. The filter costs honest
users nothing.
<!-- /only -->
<!-- only: frr -->
in. Entry 20's counter says exactly that: `5 pkt (dropped 5)`. Entry 10 counted the three normal
pings from `attacker`'s own address, which still got their replies. The filter costs honest users
nothing.
<!-- /only -->

Two details matter when you do this on a real network:

- **A neighbor's address still works.** The attacker could forge another address from its own
  198.51.100.0/24, and entry 10 would accept it. BCP 38 admits this. What you keep is a short list
  of suspects: the sender is certainly on that LAN
  ([RFC 2827 §5](https://www.rfc-editor.org/rfc/rfc2827.html#section-5)).
- **Address assignment starts without an address.** A host asking for one with the Dynamic Host
  Configuration Protocol (DHCP) sends from 0.0.0.0, which entry 20 would drop. RFC 2827 §5 tells you
  to let that packet reach the relay. This lab's hosts have fixed addresses, so nothing breaks here.

RFC 2827 §3 also asks you to log what the filter drops. A customer who keeps hitting entry 20 has
either a mistake in their setup or a hijacked machine, and will want to know.

This was easy because the broadband LAN is **single-homed**: one way in, one known prefix. Writing a
list per customer gets harder when customers announce several prefixes, change them, or have more
than one provider. Part 3 tries to let the routing table do it instead.

<!-- only: srl -->
```show
title: Task 1, ACL home-in on e1-1
text: Step through pe checking each packet that enters on its broadband interface.
simulate:
  - caption: A forged ping with source 203.0.113.10 doesn't match entry 10, so entry 20 drops it. Scapy still says Sent 5 packets; it can't know.
    send: [{path: [attacker, pe, up], label: "src 203.0.113.10", color: "#c92a2a", drop: "home-in entry 20", pdu: {proto: ICMP echo request, Source: 203.0.113.10 (forged), Destination: 192.0.2.10}, tag: [Source]}]
    ports: {pe:e1-1: {text: "home-in", tone: ok}}
  - caption: attacker's normal ping comes from 198.51.100.10, matches entry 10, and is routed as usual.
    send: [{path: [attacker, pe, up, reflector], label: "src 198.51.100.10", color: "#2b8a3e", pdu: {proto: ICMP echo request, Source: 198.51.100.10, Destination: 192.0.2.10}, tag: [Source]}]
  - caption: The reply comes back to attacker. Honest users notice nothing.
    send: [{path: [reflector, up, pe, attacker], label: "echo reply", color: "#2b8a3e", pdu: {proto: ICMP echo reply, Destination: 198.51.100.10}, tag: [Destination]}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Task 1, tc filters on eth1
text: "Step through pe checking each packet that enters on its broadband interface. After Task 1, run Spoof: attacker pings reflector as server and attacker → reflector (normal ping): only the normal ping crosses pe's link to up."
live: {link: "pe:eth3", filter: "ICMP", match: "request|reply"}
simulate:
  - caption: A forged ping with source 203.0.113.10 doesn't match pref 10, so pref 20 drops it and its counter reads dropped 5. Scapy still says Sent 5 packets; it can't know.
    send: [{path: [attacker, pe, up], label: "src 203.0.113.10", color: "#c92a2a", drop: "pref 20 drop", pdu: {proto: ICMP echo request, Source: 203.0.113.10 (forged), Destination: 192.0.2.10}, tag: [Source]}]
    ports: {pe:eth1: {text: "tc ingress filter", tone: ok}}
  - caption: attacker's normal ping comes from 198.51.100.10, matches pref 10, and is routed as usual.
    send: [{path: [attacker, pe, up, reflector], label: "src 198.51.100.10", color: "#2b8a3e", pdu: {proto: ICMP echo request, Source: 198.51.100.10, Destination: 192.0.2.10}, tag: [Source]}]
  - caption: The reply comes back to attacker. Honest users notice nothing.
    send: [{path: [reflector, up, pe, attacker], label: "echo reply", color: "#2b8a3e", pdu: {proto: ICMP echo reply, Destination: 198.51.100.10}, tag: [Destination]}]
```
<!-- /only -->

```quiz
question: "Who does pe's BCP 38 filter protect?"
choices:
  - text: "Everyone else on the Internet, by stopping pe's own customers from sending forged packets"
    correct: true
    why: "Ingress filtering mostly protects other networks, so it works best when most networks do it. Refusing your own addresses at every border also helps protect your own routers."
  - text: "pe's own customers, from incoming attacks"
    why: "The filter checks packets entering from the broadband LAN, not packets arriving for it."
  - text: "Only reflector"
    why: "It stops forged packets to any destination, reflector or not."
```

<!-- only: srl -->
```quiz
question: "Why was BCP 38 easy to write for the broadband LAN?"
choices:
  - text: "It's single-homed with one known prefix, 198.51.100.0/24, so one accept entry covers every honest packet"
    correct: true
    why: "With one way in and one prefix, the list never changes. Multihomed customers with changing prefixes are harder."
  - text: "Broadband users never spoof"
    why: "attacker is a broadband user, and it did."
  - text: "SR Linux writes the ACL automatically"
    why: "You wrote it by hand in Task 1."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why was BCP 38 easy to write for the broadband LAN?"
choices:
  - text: "It's single-homed with one known prefix, 198.51.100.0/24, so one pass entry covers every honest packet"
    correct: true
    why: "With one way in and one prefix, the list never changes. Multihomed customers with changing prefixes are harder."
  - text: "Broadband users never spoof"
    why: "attacker is a broadband user, and it did."
  - text: "FRR builds the filter from BGP automatically"
    why: "FRR has no interface ACLs at all; you wrote the tc filters by hand in Task 1."
```
<!-- /only -->

## Part 3 — uRPF: let the routing table decide

### The idea

**uRPF** turns the routing table around. For each arriving packet
the router asks: "if I were sending *to* this source, which way would I go?" (RFC 3704 §2). There
are two common strengths:

| Mode | Accept the packet if… | Question it answers |
|---|---|---|
| **Strict** (§2.2) | the best route back to the source uses the interface it arrived on | "Is this the way I'd reach you?" |
| **Loose** (§2.4) | there is any route back to the source at all | "Does your address exist?" |

```mermaid
flowchart TD
    A["packet arrives on an interface"] --> B{"route back to its source?"}
    B -->|"none"| D["strict: drop, loose: drop"]
    B -->|"yes, same interface"| C["strict: accept, loose: accept"]
    B -->|"yes, another interface"| E["strict: drop, loose: accept"]
```

On a single-homed link, strict uRPF is BCP 38 with no list to maintain: the only route to the LAN is
that interface. On a multihomed customer it's a trap. Recall `cust`'s traffic engineering: its
packets to `reflector` leave via `up`, but `up`'s best route *back* to `203.0.113.0/24` goes via
`pe`, because `cust` prepends toward `up`.

None of this was a surprise. The authors of BCP 38 looked at this check in 2000 and chose not to
recommend it, because the Internet has so many asymmetric routes
([RFC 2827 §4](https://www.rfc-editor.org/rfc/rfc2827.html#section-4)). RFC 3704 took it up again
four years later, in a document about ingress filtering for multihomed networks. It calls strict mode "a simple, cheap, fast, and dynamic filter" for an edge network, as
long as traffic in both directions uses the same link
([RFC 3704 §2.2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.2)).

<!-- only: srl -->
SR Linux 25.10 in this lab has no uRPF setting, so run this experiment on `up`. Its FRR runs on a
<!-- /only -->
<!-- only: frr -->
The asymmetry shows up on `up`, so run this experiment there. Like `pe`, `up` forwards with the
<!-- /only -->
Linux kernel, which has uRPF built in as `rp_filter` (1 = strict, 2 = loose). You're playing `up`'s
operator, who just turned it on after a security audit.

### See it happen

**Predict:** with strict uRPF on `up`'s link to `cust`, can `server` still ping `reflector`?

First check `up`'s route back to `server`, turn on strict mode on `eth2`, and reset the drop
counter you'll read in a moment. The kernel's counters only ever go up. So `nstat -n` prints nothing
and saves every counter's current value; a later `nstat -z` (no `-a`) prints only how much each one
grew since.

```bash on:up
ip route get 203.0.113.10
sysctl -w net.ipv4.conf.eth2.rp_filter=1
nstat -n
```

```vendors
ios-xe:
  cmd: show ip bgp 203.0.113.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 203.0.113.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```bash on:server
ping -c3 -W1 192.0.2.10
```

```bash on:up
nstat -z TcpExtIPReversePathFilter
```

You should see `100% packet loss`. The kernel's `TcpExtIPReversePathFilter` counter has gone up by
3, one per ping; it did exactly that in each of two test runs of this lab. Now try loose mode:

```bash on:up
sysctl -w net.ipv4.conf.eth2.rp_filter=2
```

```bash on:server
ping -c3 -W1 192.0.2.10
```

Loose mode lets `server` through. But does it stop a spoof? Pretend `server` is compromised and
forges the address of one of *your* broadband users.

**Predict:** with loose mode on `up`'s `eth2`, will the forged pings get through, and will
`attacker` receive anything?

Capture on `attacker`, then send from `server`:

```bash on:attacker
timeout 15 tcpdump -lni eth1 icmp
```

```bash on:server
python3 -c "from scapy.all import *; send(IP(src='198.51.100.10', dst='192.0.2.10')/ICMP(), count=3, inter=0.2)"
```

Finally, put `up` back the way it was:

```bash on:up
sysctl -w net.ipv4.conf.eth2.rp_filter=0
```

### What happened

`ip route get` showed `up` reaching `203.0.113.10` `via 10.0.2.0 dev eth1`, through `pe`. Strict mode
saw `server`'s packets arrive on `eth2`, not `eth1`, and dropped every one: `cust`'s legitimate
traffic broke, and nobody was spoofing. That's the classic way strict uRPF breaks multihoming:
traffic is often asymmetric, and strict mode treats asymmetry as forgery.

Look at how quiet the failure was. The server got no error message, only silence, and the BGP
session stayed up. The one sign was a kernel counter on a router in somebody else's network. The
silence is by design: RFC 1812 §5.3.8 requires a router to discard such packets silently.

RFC 3704 §2.2 describes one repair that keeps strict mode. The upstream could prefer the route it
hears directly from the customer, using a preference that stays inside its own router. The best
<!-- only: srl -->
route would then always point at the customer's link, and the check would pass.

The RFC doesn't
list a price, but the lesson's own reasoning gives one: a route that is best in the table is also the
one the router forwards on, so the upstream would *send* its traffic for the customer over that link,
which is what the customer's prepending asks it not to do.
<!-- /only -->
<!-- only: frr -->
route would then always point at the customer's link, and the check would pass. The price, by the
lesson's own reasoning, is that the route the upstream prefers for forwarding would then be the
customer's link too, so the upstream would also *send* its traffic for the customer over it, which is
what the customer's prepending asks it not to do.
<!-- /only -->

```mermaid
flowchart TD
  A["Packet from 203.0.113.10 arrives on up:eth2"] --> B["FIB lookup for 203.0.113.10"]
  B --> C["Best route points out up:eth1 (via pe)"]
  C --> D["Strict uRPF: eth2 != eth1 -> DROP"]
  C --> E["Loose uRPF: route exists -> ACCEPT"]
```

Loose mode fixed `cust`, but `attacker` received three `echo reply` packets it never asked for. The
forged source `198.51.100.10` is a real, routed address, so loose mode had no objection. Loose uRPF
only drops sources with no route at all, such as unallocated space. A router with a default route has
<!-- only: srl -->
a route to everything, so loose mode on it drops nothing (RFC 3704 §2.4). RFC 3704 §2.5 describes
a variant that leaves the default route out of the check.
<!-- /only -->
<!-- only: frr -->
a route to everything, so in the basic form of loose mode the default route cancels the check
completely (RFC 3704 §2.4). Some implementations also check where the default route points, and RFC
3704 §2.5 describes a variant that leaves the default route out of the check.
<!-- /only -->

So why does loose mode exist, if it stops so little? It was built for another job, as
one half of a fast reaction tool against floods: a discard route (a route that throws matching packets
away) for an attacker's address makes that one source fail the check
([RFC 5635, Appendix C](https://www.rfc-editor.org/rfc/rfc5635.html#appendix-C)). You'll use it that
way in the lab on blackholing. As a spoofing filter toward customers, RFC 3704
§4.1 doesn't recommend it.

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: exactly what Linux checks, and IPv6</summary>
<!-- /only -->
<!-- only: frr -->
```show
title: Strict and loose uRPF on up's eth2
text: "Step through up checking packets from cust's side, first in strict mode, then in loose mode. Run server → reflector (via up) in each mode to watch whether server's real ping reaches reflector."
live: {link: "up:eth3", filter: "ICMP", match: "request|reply"}
tables:
  "up: route to 203.0.113.10":
    columns: [best via, interface]
    rows: [["10.0.2.0 (pe)", eth1]]
simulate:
  - caption: "Strict (rp_filter 1): server's genuine ping arrives on eth2, but up's best route back to 203.0.113.10 uses eth1. Dropped."
    send: [{path: [server, cust, up], label: "src 203.0.113.10", color: "#c92a2a", drop: "strict: best route is eth1", pdu: {proto: ICMP echo request, Source: 203.0.113.10, Destination: 192.0.2.10, Ingress: up eth2}, tag: [Source, Ingress]}]
    ports: {up:eth2: {text: "strict: drops cust", tone: bad}}
  - caption: "Loose (rp_filter 2): any route to 203.0.113.10 is enough. server's ping passes."
    send: [{path: [server, cust, up, reflector], label: "src 203.0.113.10", color: "#2b8a3e", pdu: {proto: ICMP echo request, Source: 203.0.113.10, Destination: 192.0.2.10}, tag: [Source]}]
    ports: {up:eth2: {text: "loose", tone: warn}}
  - caption: But a forged source 198.51.100.10 is routed too, so loose mode lets it through, and the reply lands on attacker.
    send:
      - {path: [server, cust, up, reflector], label: "src 198.51.100.10", color: "#e8590c", pdu: {proto: ICMP echo request, Source: 198.51.100.10 (forged)}, tag: [Source]}
      - {path: [reflector, up, pe, attacker], label: "echo reply", color: "#c2255c", at: 1.0}
```
<!-- /only -->

<!-- only: srl -->
For each IPv4 packet that arrives on an interface with `rp_filter` set, the kernel does a routing
lookup *towards the source*, pretending the packet came in on that interface.

- **Strict (1):** the kernel documentation says the check fails "if the interface is not the best
  reverse path", that is, if the route back to the source doesn't leave by the arrival interface.
- **Loose (2):** the check fails only if the source "is not reachable via any interface"; which
  interface doesn't matter.
- **Which value applies:** the higher of `conf/all/rp_filter` and `conf/<interface>/rp_filter`.
  The kernel default is 0, but the kernel documentation notes that "some distributions enable it
  in startup scripts", which surprises people who set 0 on one interface. That's why the lab
  touches only `eth2` and leaves `all` alone.
- **Logging.** With `log_martians` on, the kernel logs "packets with impossible addresses", so
  these drops show up in the kernel log.

`rp_filter` is an IPv4 setting. For IPv6 (or IPv4) the same check can be written in nftables with
the `fib` expression. As the nft man page explains, a lookup keyed on the source address and the
arrival interface returns output interface 0 when there is no strict reverse path, which a rule such
as `fib saddr . iif oif eq 0 drop` can drop (the man page's own example spells the test with the word missing).

A lookup keyed on the source address alone, as in `fib saddr oif accept`, fails only when no route
exists at all, and a default route usually prevents that. Check the exact syntax against your nft
version.

</details>

```show
title: Strict and loose uRPF on up's eth2
text: Step through up checking packets from cust's side, first in strict mode, then in loose mode.
tables:
  "up: route to 203.0.113.10":
    columns: [best via, interface]
    rows: [["10.0.2.0 (pe)", eth1]]
simulate:
  - caption: "Strict (rp_filter 1): server's genuine ping arrives on eth2, but up's best route back to 203.0.113.10 uses eth1. Dropped."
    send: [{path: [server, cust, up], label: "src 203.0.113.10", color: "#c92a2a", drop: "strict: best route is eth1", pdu: {proto: ICMP echo request, Source: 203.0.113.10, Destination: 192.0.2.10, Ingress: up eth2}, tag: [Source, Ingress]}]
    ports: {up:eth2: {text: "strict: drops cust", tone: bad}}
  - caption: "Loose (rp_filter 2): any route to 203.0.113.10 is enough. server's ping passes."
    send: [{path: [server, cust, up, reflector], label: "src 203.0.113.10", color: "#2b8a3e", pdu: {proto: ICMP echo request, Source: 203.0.113.10, Destination: 192.0.2.10}, tag: [Source]}]
    ports: {up:eth2: {text: "loose", tone: warn}}
  - caption: But a forged source 198.51.100.10 is routed too, so loose mode lets it through, and the reply lands on attacker.
    send:
      - {path: [server, cust, up, reflector], label: "src 198.51.100.10", color: "#e8590c", pdu: {proto: ICMP echo request, Source: 198.51.100.10 (forged)}, tag: [Source]}
      - {path: [reflector, up, pe, attacker], label: "echo reply", color: "#c2255c", at: 1.0}
```

```show
title: Strict and loose uRPF, in a real run
text: "up's eth2 faces the customer side, in a run of this lab. Three kinds of packet come in from server's side: its genuine address, a forged one that is routed, and an unrouted one."
simplifies: "Three packets of each kind per mode, one mode at a time; 'reached' is what tcpdump on reflector saw, 'dropped' is up's TcpExtIPReversePathFilter counter."
scene:
  type: table
  from: "inet-anti-spoofing, sysctl and nstat on up, tcpdump on reflector and attacker"
tables:
  "up eth2: what got through":
    columns: [rp_filter, src 203.0.113.10, src 198.51.100.10, src 10.9.9.9]
    rows:
      - ["0 (off)", "", "", ""]
      - ["1 (strict)", "", "", ""]
      - ["2 (loose)", "", "", ""]
simulate:
  - caption: "rp_filter 0, no check: all three sources reach reflector. Its replies to the forged 198.51.100.10 land on attacker, the victim of a reflection."
    tables: {"up eth2: what got through": {set: [["0 (off)", reached, "reached, replies hit attacker", reached]]}}
    mark: {"up eth2: what got through": {"0 (off)": bad}}
  - caption: "rp_filter 1, strict: up's best route back to 203.0.113.10 leaves by another interface, so even the genuine ping is dropped. The counter reads 9: every packet."
    tables: {"up eth2: what got through": {set: [["1 (strict)", dropped, dropped, dropped]]}}
    mark: {"up eth2: what got through": {"1 (strict)": warn}}
  - caption: "rp_filter 2, loose: any route to the source is enough. The genuine ping passes, but so does the forged 198.51.100.10, which is routed too. Only 10.9.9.9, with no route at all, is dropped: counter 3."
    tables: {"up eth2: what got through": {set: [["2 (loose)", reached, "reached, replies hit attacker", dropped]]}}
    mark: {"up eth2: what got through": {"2 (loose)": warn}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Strict and loose uRPF, in a real run
text: "up's eth2 faces the customer side, in a run of this lab. Three kinds of packet come in from server's side: its genuine address, a forged one that is routed, and an unrouted one."
simplifies: "Three packets of each kind per mode, one mode at a time; 'reached' is what tcpdump on reflector saw, 'dropped' is up's TcpExtIPReversePathFilter counter."
scene:
  type: table
  from: "inet-anti-spoofing-frr run (Dec 21): sysctl and nstat on up, tcpdump on reflector and attacker"
tables:
  "up eth2: what got through":
    columns: [rp_filter, src 203.0.113.10, src 198.51.100.10, src 10.9.9.9]
    rows:
      - ["0 (off)", "", "", ""]
      - ["1 (strict)", "", "", ""]
      - ["2 (loose)", "", "", ""]
simulate:
  - caption: "rp_filter 0, no check: all three sources reach reflector. Its replies to the forged 198.51.100.10 land on attacker, the victim of a reflection."
    tables: {"up eth2: what got through": {set: [["0 (off)", reached, "reached, replies hit attacker", reached]]}}
    mark: {"up eth2: what got through": {"0 (off)": bad}}
  - caption: "rp_filter 1, strict: up's best route back to 203.0.113.10 leaves by eth1, through pe, so even the genuine ping is dropped. The counter reads 9: every packet."
    tables: {"up eth2: what got through": {set: [["1 (strict)", dropped, dropped, dropped]]}}
    mark: {"up eth2: what got through": {"1 (strict)": warn}}
  - caption: "rp_filter 2, loose: any route to the source is enough. The genuine ping passes, but so does the forged 198.51.100.10, which is routed too. Only 10.9.9.9, with no route at all, is dropped: counter 3."
    tables: {"up eth2: what got through": {set: [["2 (loose)", reached, "reached, replies hit attacker", dropped]]}}
    mark: {"up eth2: what got through": {"2 (loose)": warn}}
```
<!-- /only -->

```quiz
question: "With strict uRPF on up's eth2, server's genuine pings were dropped. Why?"
choices:
  - text: "up's best route back to 203.0.113.0/24 goes out of eth1 via pe, so packets from that source arriving on eth2 look forged"
    correct: true
    why: "cust prepends toward up, so up prefers the path through pe. Strict mode treats that asymmetry as spoofing."
  - text: "server was spoofing"
    why: "server used its own real address; that's the point of the experiment."
  - text: "rp_filter 1 drops all ICMP"
    why: "It checks sources against the routing table, whatever the protocol."
```

```quiz
question: "Why is loose uRPF useless on a router with a default route?"
choices:
  - text: "A default route is a route to every address, so no source ever fails the check"
    correct: true
    why: "Loose mode only drops sources with no route at all. A default route leaves none."
  - text: "Loose mode turns itself off when a default route exists"
    why: "It keeps running; it just never finds a source to drop."
  - text: "Default routes are dropped by uRPF"
    why: "uRPF checks packet sources, not routes."
```

## Part 4 — Filter by what the customer announces

### The idea

Strict uRPF asks the wrong question for a multihomed customer: "is my *best* path to you through
this interface?" The useful question is: "did you *announce* this prefix to me on this interface?"
`cust` announces `203.0.113.0/24` to both providers, so it may send from it to both, whichever
path either provider prefers.

That's **feasible-path uRPF** (RFC 3704 §2.3): accept a source if the customer *offered* a route to
it on that interface, even if the router didn't pick that route as best. RFC 8704 improves it as
<!-- only: srl -->
EFP-uRPF, which builds the allowed list from all the prefixes in the
customer's announcements, including those that reach you over other links (§3.1.1).
<!-- /only -->
<!-- only: frr -->
EFP-uRPF. Its Algorithm A builds the allowed list from all the prefixes that share an origin AS with
the customer's announcements, including those that reach you over other links (§3.1.1). The RFC's
own summary recommends its Algorithm B on customer interfaces and loose uRPF on lateral peer and
transit provider interfaces (§3.7).
<!-- /only -->

The step from "best" to "offered" helps, but it ties the filter to what the customer announces. RFC
3704 puts it bluntly: if an advertisement is filtered, the packets will be filtered as well
([§2.3](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.3)). A customer that announces a
prefix only to its other provider, but sends some of its traffic through you, would be dropped
<!-- only: srl -->
again. EFP-uRPF was written in 2020 for that case. Its authors wrote that even with feasible-path uRPF, providers were
often apprehensive about dropping their customers' genuine packets
<!-- /only -->
<!-- only: frr -->
again. EFP-uRPF was written in 2020 for that case. Its authors wrote that providers are often wary of
dropping their customers' genuine packets, even with feasible-path uRPF
<!-- /only -->
([RFC 8704 §1](https://www.rfc-editor.org/rfc/rfc8704.html#section-1)).

<!-- only: srl -->
Neither router in this lab offers it, so check your vendor's documentation before relying on it. A common way to get the same result is the
one you used in Part 2: an ACL built from the customer's announced prefixes, regenerated when they
change. Check what `cust` announces:
<!-- /only -->
<!-- only: frr -->
Linux, which forwards for FRR, offers only strict and loose, and many routers offer no more. The
common way to get the same result is the one you used in Part 2: an ACL built from the customer's
announced prefixes, regenerated when they change. Check what `cust` announces:
<!-- /only -->

<!-- only: srl -->
```on:pe
show network-instance default protocols bgp neighbor 10.0.1.1 received-routes ipv4
```
<!-- /only -->
<!-- only: frr -->
```on:pe
show bgp ipv4 unicast neighbors 10.0.1.1 received-routes
```
<!-- /only -->

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.1.1 received-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route receive-protocol bgp 10.0.1.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```
<!-- only: frr -->

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *> 203.0.113.0/24   10.0.1.1                 0             0 65010 i

Total number of prefixes 1
```
<!-- /only -->

**Predict:** besides `203.0.113.0/24`, which source addresses will `cust`'s router itself use when
it talks to `pe`?

**Task 2.** Filter `cust`'s link by its announced prefix, and keep the link itself working:

<!-- only: srl -->
```on:pe
enter candidate
set / acl acl-filter cust-in type ipv4 description "cust may send from the prefixes it announces to us"
set / acl acl-filter cust-in type ipv4 entry 10 description "cust's announced prefix"
set / acl acl-filter cust-in type ipv4 entry 10 match ipv4 source-ip prefix 203.0.113.0/24
set / acl acl-filter cust-in type ipv4 entry 10 action accept
set / acl acl-filter cust-in type ipv4 entry 20 description "the link itself: BGP, traceroute replies"
set / acl acl-filter cust-in type ipv4 entry 20 match ipv4 source-ip prefix 10.0.1.0/31
set / acl acl-filter cust-in type ipv4 entry 20 action accept
set / acl acl-filter cust-in type ipv4 entry 30 description "anything else is spoofed"
set / acl acl-filter cust-in type ipv4 entry 30 action drop
set / acl interface ethernet-1/2.0 interface-ref interface ethernet-1/2
set / acl interface ethernet-1/2.0 interface-ref subinterface 0
set / acl interface ethernet-1/2.0 input acl-filter cust-in type ipv4
commit now
```
<!-- /only -->
<!-- only: frr -->
| Entry (`pref`) | Matches | Action |
|---|---|---|
| 10 | source in `203.0.113.0/24`, the prefix `cust` announces | pass |
| 20 | source in `10.0.1.0/31`, the link itself: BGP, traceroute replies | pass |
| 30 | any IPv4 packet | drop |

```bash on:pe
tc qdisc add dev eth2 clsact
tc filter add dev eth2 ingress pref 10 protocol ip flower src_ip 203.0.113.0/24 action pass
tc filter add dev eth2 ingress pref 20 protocol ip flower src_ip 10.0.1.0/31 action pass
tc filter add dev eth2 ingress pref 30 protocol ip flower action drop
```
<!-- /only -->

Test both kinds of traffic from `server`: a normal ping into your network, then a forged one.
Capture on `attacker` first:

```bash on:attacker
timeout 15 tcpdump -lni eth1 icmp
```

```bash on:server
ping -c3 -W1 198.51.100.10
python3 -c "from scapy.all import *; send(IP(src='192.0.2.77', dst='198.51.100.10')/ICMP(), count=3, inter=0.2)"
```

<!-- only: srl -->
```on:pe
show network-instance default protocols bgp neighbor
```
<!-- /only -->
<!-- only: frr -->
```on:pe
show bgp ipv4 unicast summary
```
<!-- /only -->

```vendors
ios-xe:
  cmd: show ip bgp summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

### What happened

`attacker`'s capture shows the three normal pings and their replies, and nothing from `192.0.2.77`.
<!-- only: srl -->
`server` can reach your network from the address `cust` announces, and nothing else. The BGP session
to `10.0.1.1` stays `established` because entry 20 allows the link's own addresses.
<!-- /only -->
<!-- only: frr -->
`server` can reach your network from the address `cust` announces, and nothing else. In the BGP
summary, `10.0.1.1` still shows an up time and `1` prefix received, because entry 20 allows the
link's own addresses. Run `tc -s filter show dev eth2 ingress` on `pe` to see it in the counters:
entry 20 counts `cust`'s BGP packets, and entry 30 shows `3 pkt (dropped 3)`, the forged pings.
<!-- /only -->

This filter doesn't care which path `pe` prefers for `203.0.113.0/24`. If `cust` changes its
prepending tomorrow, or a link fails and traffic shifts, nothing breaks. If `cust` starts announcing
a new prefix, the filter must change too, which is why providers generate these lists from the same
data as their BGP prefix filters.

RFC 3704 weighs it the same way. Access lists are "the most bulletproof when done properly", and
they usually need work by hand ([§5](https://www.rfc-editor.org/rfc/rfc3704.html#section-5)). When
the list falls behind, the customer sees what happened in Part 3: some traffic disappears, no error
comes back, and every BGP table looks healthy.

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: how EFP-uRPF builds its list</summary>

RFC 8704 §3.1.1 (Algorithm A) builds the allowed source lists for customer interfaces from BGP
data, not from the forwarding table:

1. Take every route received on the customer interfaces, and note each route's origin AS. Here:
   `203.0.113.0/24` with origin `65010`, so the set is {65010}.
2. Collect every prefix, received on *any* interface (customers, peers, transit), whose origin AS
   is in that set.
3. Allow sources in all of those prefixes on every customer interface where at least one of them
   was received (here, `cust`'s link).

The second step is the improvement over feasible-path uRPF. If `cust` announced a second prefix
only to `up`, `pe` would still learn it through `up`, see origin `65010`, and allow it on `cust`'s link, which feasible-path
uRPF would not. Step 2 also means the list trusts origin ASes: a prefix that anyone announces
with origin `65010` lands on `cust`'s allowed list too.

RFC 8704 §3.7.1 says Algorithm A "can be used in limited circumstances". NO_EXPORT is a BGP community
that keeps a route inside the AS that receives it, and a customer cone is the customer plus every AS
reached through its customers. Routes held back with NO_EXPORT inside the customer cone can make it drop legitimate traffic (§3.3), and an ISP may find it hard to track where NO_EXPORT is
used. Algorithm B (§3.4) relaxes the lists for that case.

</details>

<!-- /only -->
Here are all four uRPF modes side by side, with what each one costs:

| Mode | RFC | Accepts packet when… | Trade-off |
|---|---|---|---|
| **Strict** | RFC 3704 §2.2 | Best route to source points out the arrival interface | Exact BCP 38 on single-homed links; **breaks multihomed asymmetric traffic** |
| **Feasible-path** | RFC 3704 §2.3 | Any feasible (alternate) BGP route to source points out the arrival interface | Handles symmetric multihomed announcements; misses prefixes announced only to another provider |
<!-- only: srl -->
| **EFP-uRPF** | RFC 8704 §3.1.1 | Source matches any prefix announced by that customer's AS on *any* interface | Handles partial announcements on multihomed links; check vendor support |
| **Loose** | RFC 3704 §2.4 | *Any* route to source exists in the FIB (any interface) | Never breaks asymmetry; only drops unrouted or bogon sources (useless with a default route, unless it ignores it, §2.5) |
<!-- /only -->
<!-- only: frr -->
| **EFP-uRPF** | RFC 8704 §3.1.1 | Source matches any prefix announced by that customer's AS on *any* interface | Handles partial announcements on multihomed links; needs router software that implements it |
| **Loose** | RFC 3704 §2.4 | *Any* route to source exists in the FIB (any interface) | Never breaks asymmetry; only drops unrouted or bogon sources (a default route cancels it in the basic form; §2.4, §2.5) |
<!-- /only -->

<!-- only: srl -->
```show
title: Task 2, ACL cust-in on e1-2
text: Step through pe checking packets that enter from cust, whichever path pe prefers for 203.0.113.0/24.
simulate:
  - caption: server's ping from 203.0.113.10 matches entry 10, the prefix cust announces to pe. Accepted.
    send: [{path: [server, cust, pe, attacker], label: "src 203.0.113.10", color: "#2b8a3e", pdu: {proto: ICMP echo request, Source: 203.0.113.10, Destination: 198.51.100.10}, tag: [Source]}]
    ports: {pe:e1-2: {text: "cust-in", tone: ok}}
  - caption: cust's own BGP keepalives come from 10.0.1.1 and match entry 20. The session stays established.
    send: [{from: cust, to: pe, label: KEEPALIVE, color: "#1c7ed6", pdu: {proto: BGP KEEPALIVE, Source: 10.0.1.1, Destination port: 179}, tag: [Source]}]
  - caption: A forged source 192.0.2.77 matches neither and hits entry 30. Dropped.
    send: [{path: [server, cust, pe, attacker], label: "src 192.0.2.77", color: "#c92a2a", drop: "cust-in entry 30", pdu: {proto: ICMP echo request, Source: 192.0.2.77 (forged), Destination: 198.51.100.10}, tag: [Source]}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Task 2, tc filters on eth2
text: "Step through pe checking packets that enter from cust, whichever path pe prefers for 203.0.113.0/24. After Task 2, run server → attacker's LAN (via pe) to watch server's accepted ping reach attacker."
live: {link: "pe:eth1", filter: "ICMP", match: "request|reply"}
simulate:
  - caption: server's ping from 203.0.113.10 matches pref 10, the prefix cust announces to pe. Accepted.
    send: [{path: [server, cust, pe, attacker], label: "src 203.0.113.10", color: "#2b8a3e", pdu: {proto: ICMP echo request, Source: 203.0.113.10, Destination: 198.51.100.10}, tag: [Source]}]
    ports: {pe:eth2: {text: "tc ingress filter", tone: ok}}
  - caption: cust's own BGP keepalives come from 10.0.1.1 and match pref 20. The tc ingress hook sees traffic to pe itself too, so without it the session would die.
    send: [{from: cust, to: pe, label: KEEPALIVE, color: "#1c7ed6", pdu: {proto: BGP KEEPALIVE, Source: 10.0.1.1, Destination port: 179}, tag: [Source]}]
  - caption: A forged source 192.0.2.77 matches neither and hits pref 30. Dropped.
    send: [{path: [server, cust, pe, attacker], label: "src 192.0.2.77", color: "#c92a2a", drop: "pref 30 drop", pdu: {proto: ICMP echo request, Source: 192.0.2.77 (forged), Destination: 198.51.100.10}, tag: [Source]}]
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Why does cust-in need entry 20 for 10.0.1.0/31?"
choices:
  - text: "cust's router uses its link address for BGP and traceroute replies; without it the session would die"
    correct: true
    why: "The link subnet isn't in cust's announced prefix, but its own router legitimately sends from it."
  - text: "10.0.1.0/31 is a bogon that must be accepted"
    why: "It's private space used on the link, not something to accept from the Internet."
  - text: "It lets attacker reach cust"
    why: "Entry 20 matches sources on cust's link, not attacker's."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why do pe's filters on eth2 need pref 20 for 10.0.1.0/31?"
choices:
  - text: "cust's router uses its link address for BGP and traceroute replies; without it the session would die"
    correct: true
    why: "The link subnet isn't in cust's announced prefix, but its own router legitimately sends from it."
  - text: "10.0.1.0/31 is a bogon that must be accepted"
    why: "It's private space used on the link, not something to accept from the Internet."
  - text: "It lets attacker reach cust"
    why: "Pref 20 matches sources on cust's link, not attacker's."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "cust changes its prepending tomorrow so pe becomes its backup path. What happens to cust-in?"
choices:
  - text: "Nothing: it checks announced prefixes, not which path pe prefers"
    correct: true
    why: "That's the advantage over strict uRPF. Only a new announced prefix needs the list to change."
  - text: "It starts dropping cust's traffic, like strict uRPF"
    why: "The ACL never consults the best path, so asymmetry doesn't affect it."
  - text: "It must be rewritten for the new path"
    why: "Paths can change freely; only the list of prefixes matters."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "cust changes its prepending tomorrow so pe becomes its backup path. What happens to pe's filters on eth2?"
choices:
  - text: "Nothing: it checks announced prefixes, not which path pe prefers"
    correct: true
    why: "That's the advantage over strict uRPF. Only a new announced prefix needs the list to change."
  - text: "It starts dropping cust's traffic, like strict uRPF"
    why: "The filters never consult the best path, so asymmetry doesn't affect them."
  - text: "It must be rewritten for the new path"
    why: "Paths can change freely; only the list of prefixes matters."
```
<!-- /only -->

## Implementation notes

<!-- only: srl -->
- **SR Linux interface ACLs also see traffic to the router.** An input filter on a subinterface
  checks everything arriving there, including BGP to `pe` itself. Leave out entry 20 in Task 2 and
  the session works until it next resets, then never comes back. SR Linux protects its own control
  plane separately with Control Processor Module (CPM) filters (the `cpm` filters you'll see in `info acl`).
- **ACL counters.** SR Linux has per-entry statistics (`statistics-per-entry true`), but this
  container image's software data plane doesn't count matches, so the lab shows the effect with
  captures instead.
- **No uRPF on SR Linux here.** The 25.10 image's models have no unicast RPF setting, so Part 3 runs
  on Linux. On routers that have it, it's usually one line per interface.
<!-- /only -->
<!-- only: frr -->
- **FRR has no interface ACLs.** It programs routes into the Linux kernel, and the kernel
  forwards. Filtering packets is the kernel's job, so the ACLs here are `tc` flower filters on a
  `clsact` ingress hook. nftables (`nft` is in the image) would work too. tc flower was chosen
  because it keeps the shape of a router ACL: numbered entries, each with one match, one action and
  its own counter.
- **A tc ingress filter also sees traffic to the router.** It checks everything arriving on the
  interface, including BGP to `pe` itself. Leave out entry 20 in Task 2 and entry 30's drop counter
  climbs as `cust`'s BGP keepalives are thrown away; the session goes down when its 180-second hold
  timer runs out. Routers with hardware data planes usually protect their own control plane with a
  separate filter as well.
- **ARP isn't IP.** Every entry says `protocol ip`, so ARP passes. A catch-all drop for every
  protocol would also drop ARP, and the LAN would lose `pe` entirely.
- **tc filters aren't FRR configuration.** They don't appear in `show running-config` and are lost
  when the node restarts; a real Linux router would load them from a boot script.
- **Feasible-path uRPF isn't available.** Linux `rp_filter` has only strict and loose modes, so
  Part 4 builds the feasible-path result by hand.
<!-- /only -->
- **Linux `rp_filter`.** The kernel uses the higher of `conf/all/rp_filter` and the interface's own
  value, so `all=1` would override the per-interface 0. Drops show in `nstat` as
  `TcpExtIPReversePathFilter`.

## Summary

- Routers forward by destination and never check the source. You sent pings with a forged source, and the replies landed on a server that never asked for them.
- The customer-facing edge is the only place that knows which source addresses belong on a link, so ingress filtering (BCP 38) belongs there.
<!-- only: srl -->
- You filtered the broadband LAN with a two-entry ACL. The forged pings stopped at your router, and honest traffic still passed.
<!-- /only -->
<!-- only: frr -->
- You filtered the broadband LAN with a two-entry list in the Linux kernel, because FRR has no interface ACLs. The forged pings stopped at your router, and honest traffic still passed.
<!-- /only -->
- Strict uRPF needs no list, but it dropped the multihomed customer's genuine pings, because the best route back to the source used another interface.
- Loose uRPF let those pings through, and let a forged but routed address through too. It stops only sources with no route at all.
- You filtered the multihomed customer by the prefix it announces, plus the link's own subnet so that BGP keeps working. This filter doesn't depend on which path is best.
- A source filter fails quietly: the sender gets no error message, and the BGP session can stay up. Look for a drop counter or a capture.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Source spoofing | Writing someone else's address in a packet's source field | Source spoofing, reflection and amplification |
| Reflection attack | Sending requests with the victim's address as source, so that servers reply to the victim | Source spoofing, reflection and amplification |
| Amplification | Reflection in which a small request triggers a much larger reply | Source spoofing, reflection and amplification |
| Best Current Practice (BCP) 38 | The guidance to accept from a customer only sources in that customer's assigned prefixes | Ingress filtering: BCP 38 (RFC 2827) |
| Access Control List (ACL) | A list of numbered rules, checked from top to bottom, in which the first match wins | Ingress filtering: BCP 38 (RFC 2827) |
| Unicast Reverse Path Forwarding (uRPF) | A check that looks up a packet's source in the forwarding table | Unicast Reverse Path Forwarding (uRPF, RFC 3704 and RFC 8704) |
| Strict uRPF | Accepts a packet if the best route back to its source leaves by the arrival interface | Unicast Reverse Path Forwarding (uRPF, RFC 3704 and RFC 8704) |
| Loose uRPF | Accepts a packet if any route to its source exists, on any interface | Unicast Reverse Path Forwarding (uRPF, RFC 3704 and RFC 8704) |
| Feasible-path uRPF | Accepts a packet if any route offered on the arrival interface leads to its source, even one that isn't best | Unicast Reverse Path Forwarding (uRPF, RFC 3704 and RFC 8704) |
| Enhanced Feasible-Path uRPF (EFP-uRPF) | Accepts sources in any prefix that the customer's AS originates, wherever it was announced | Unicast Reverse Path Forwarding (uRPF, RFC 3704 and RFC 8704) |

## Verify

<!-- only: srl -->
```console
labctl check inet-anti-spoofing
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check inet-anti-spoofing-frr
```
<!-- /only -->

## Further consideration

1. BCP 38 has been best practice since 2000, yet spoofing still works from many networks. Filtering
   mostly protects everyone *except* the network that does it. How would you persuade a network to
   spend effort on it?
2. A customer announces a prefix to you that it also announces to another provider, and later stops
   announcing it to you but keeps sending traffic from it. Should your filter follow its BGP
   announcements exactly, or its registered address space? What goes wrong either way?
3. Your network has 20,000 business customers. How would you build, deploy and audit per-customer
   source filters, and what happens on the day the generator has a bug?
<!-- only: srl -->
4. RFC 8704's EFP-uRPF works on a provider's interface toward its customers. Why is uRPF of any kind
   much less useful on a link to a peer or a transit provider?
<!-- /only -->
<!-- only: frr -->
4. RFC 8704's EFP-uRPF is aimed mainly at a provider's interfaces toward its customers, and the RFC
   recommends only loose uRPF on links to peers and transit providers (§3.7). Why is a stricter
   check harder to use on those links?
<!-- /only -->

## Reference

- [RFC 791 §3.1](https://www.rfc-editor.org/rfc/rfc791.html#section-3.1): IPv4 header; the header checksum covers the header only and is recomputed where the header changes (Part 1)
- [Scapy `scapy/layers/inet.py`](https://github.com/secdev/scapy/blob/master/scapy/layers/inet.py): IP defaults, TTL 64, checksum computed when the packet is built (Part 1)
<!-- only: srl -->
- [CISA alert TA14-017A](https://www.cisa.gov/news-events/alerts/2014/01/17/udp-based-amplification-attacks) (US-CERT, 2014): UDP-based amplification factors from Christian Rossow's research, DNS 28 to 54 times (Concepts)
<!-- /only -->
- [RFC 2827 §3](https://www.rfc-editor.org/rfc/rfc2827.html#section-3) (BCP 38): ingress filtering, allowing only the downstream network's own sources (Part 2)
- [RFC 2827 §1, §4, §5](https://www.rfc-editor.org/rfc/rfc2827.html): what the filter doesn't stop, why a reverse-path check wasn't recommended, forged neighbors and DHCP (Concepts, Parts 2 and 3)
- [RFC 1812 §5.3.8](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.8): source address validation in routers, off by default, silent discard (Concepts, Part 3)
- [RFC 3704 §2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2) (BCP 84): ingress filtering methods: strict (§2.2), feasible path (§2.3), loose (§2.4), loose ignoring default routes (§2.5) (Concepts, Parts 3–4)
- [RFC 3704 §4](https://www.rfc-editor.org/rfc/rfc3704.html#section-4): ingress filtering with multihoming (Part 3)
<!-- only: srl -->
- [RFC 3704 §3.2, §4.1, §5](https://www.rfc-editor.org/rfc/rfc3704.html#section-3.2): protecting your own infrastructure, why loose mode isn't recommended toward customers, why distant routers can't check ownership, and how the methods compare (Concepts, Parts 2, 3 and 4)
<!-- /only -->
<!-- only: frr -->
- [RFC 8704 §3.1.1](https://www.rfc-editor.org/rfc/rfc8704.html#section-3.1.1): Enhanced Feasible-Path uRPF, Algorithm A (Concepts, Part 4)
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `rp_filter` 0, 1 (strict) and 2 (loose), and how `all` and the interface value combine (Concepts, Part 3)
- [CISA alert TA14-017A](https://www.cisa.gov/news-events/alerts/2014/01/17/udp-based-amplification-attacks) (US-CERT, 2014, revised 2019): UDP-based amplification factors: DNS 28 to 54, NTP 556.9, SSDP 30.8, CLDAP 56 to 70, memcached 10,000 to 51,000 (Concepts)
- [GitHub engineering, February 28th DDoS incident report](https://github.blog/news-insights/company-news/ddos-incident-report/) (2018): the memcached attack (Concepts)
- [nftables wiki: Matching routing information](https://wiki.nftables.org/wiki-nftables/index.php/Matching_routing_information): the `fib` expression for IPv6 reverse-path checks (Concepts)
- [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html) and [tc(8)](https://man7.org/linux/man-pages/man8/tc.8.html): the flower classifier, `clsact` ingress hooks (the kernel source below defines them), `pref` order and `-s` statistics (Parts 2, 4)
- Linux source, [net/sched/sch_ingress.c](https://github.com/torvalds/linux/blob/master/net/sched/sch_ingress.c) and [include/uapi/linux/pkt_cls.h](https://github.com/torvalds/linux/blob/master/include/uapi/linux/pkt_cls.h): the clsact qdisc with ingress and egress hooks, and the NOT_IN_HW flag (Concepts)
- Linux source, [net/ipv4/fib_frontend.c](https://github.com/torvalds/linux/blob/master/net/ipv4/fib_frontend.c), function __fib_validate_source: the reverse lookup, multipath and blackhole handling (Concepts)
- [RFC 4987 §2](https://www.rfc-editor.org/rfc/rfc4987.html#section-2): TCP SYN-ACK retransmission (Concepts)
- [RFC 8704 §3.7](https://www.rfc-editor.org/rfc/rfc8704.html#section-3.7): recommended uRPF mode per interface type (Part 4)
- [CISA alert TA13-088A](https://www.cisa.gov/news-events/alerts/2013/03/29/dns-amplification-attacks): DNS amplification uses ANY queries (Concepts)
- Cloudflare, [Memcrashed](https://blog.cloudflare.com/memcrashed-major-amplification-attacks-from-port-11211/) (2018): a stored large value fetched with a spoofed get request, 10,000x (Concepts)
- [FRR: Filtering](https://docs.frrouting.org/en/latest/filter.html): access lists filter routing information (Concepts)
- [CISA alert TA14-013A](https://www.cisa.gov/news-events/alerts/2014/01/13/ntp-amplification-attacks-using-cve-2013-5211): `monlist` returns the last 600 addresses (Concepts)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `fib saddr . iif oif missing drop` (Concepts)
- Linux source, [net/core/dev.c `__netif_receive_skb_core()`](https://github.com/torvalds/linux/blob/master/net/core/dev.c): capture taps, then tc ingress, then netfilter ingress (Concepts)
- [RFC 3704 §3.2, §4.1, §5](https://www.rfc-editor.org/rfc/rfc3704.html#section-3.2): protecting your own infrastructure, why loose mode isn't recommended toward customers, and how the methods compare (Parts 2, 3 and 4)
<!-- /only -->
- [RFC 5635, Appendix C](https://www.rfc-editor.org/rfc/rfc5635.html#appendix-C): Barry Greene's history of loose uRPF (Part 3, Concepts fold)
- [RFC 8704 §1](https://www.rfc-editor.org/rfc/rfc8704.html#section-1): why EFP-uRPF was written (Part 4, Concepts fold)
<!-- only: srl -->
- [RFC 8704 §1.1](https://www.rfc-editor.org/rfc/rfc8704.html#section-1.1): the definition of a customer cone (Going deeper: how EFP-uRPF builds its list)
- [RFC 8704 §3.1.1, §3.3, §3.4, §3.7.1](https://www.rfc-editor.org/rfc/rfc8704.html#section-3.1.1): Enhanced Feasible-Path uRPF, Algorithm A and where it applies (Concepts; Part 4 and its fold, how EFP-uRPF builds its list)
- [Linux kernel documentation, IP sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `rp_filter` 0, 1 (strict) and 2 (loose), the higher of `all` and the interface value, default 0; `log_martians` (Concepts; Part 3 and its fold, exactly what Linux checks)
- [SR Linux: Access control lists](https://documentation.nokia.com/srlinux/25-10/books/acl-policy-based-routing/access-control-lists.html): `acl-filter`, interface filters and CPM filters (Parts 2, 4)
- [nft(8) manual, fib expression](https://www.netfilter.org/projects/nftables/manpage.html): `fib` reverse path filtering examples (Going deeper: exactly what Linux checks)
- [raw(7)](https://man7.org/linux/man-pages/man7/raw.7.html): `IP_HDRINCL` and `CAP_NET_RAW` (Going deeper: how a host forges a source)
- [CAIDA Spoofer, State of IP Spoofing](https://spoofer.caida.org/summary.php): summary of spoofable networks from the last year's tests (Going deeper: how a host forges a source)
<!-- /only -->
- [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): `-n` updates the history without printing, a plain call prints the increments since the last one, `-a` absolute values, `-z` zeros
- Live output from this lab (Dec 11 2026): after `nstat -n`, `TcpExtIPReversePathFilter` +3 for `server`'s three pings under strict mode, in each of two runs (Part 3)
