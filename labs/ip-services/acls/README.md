# Filtering traffic: ACLs

## Introduction

**What it is.** A router forwards anything it has a route for. An Access Control List (ACL) is
how it says no: an ordered list of rules, each matching a packet's addresses, protocol and ports,
and each saying accept or drop. A stateless list judges every packet on its own; a stateful filter
also remembers each conversation, so it can tell a reply from an attempt to start one.

**Where it came from.** In March 1989, Jeffrey Mogul of Digital Equipment Corporation's
Western Research Laboratory described screend, a packet filter for Unix-based gateways. His problem
is this lab's: connecting organizations at the datagram level is "an 'all or none' mechanism", so
every host inside must be made secure, "no small feat when it involves tens of thousands of
poorly-managed workstations". He set aside the alternative, an application gateway for each
approved service, as painful, "too draconian for some organizations" and slow ([Mogul, 1989, §1](https://ftp.mirrorservice.org/sites/www.bitsavers.org/pdf/dec/tech_reports/WRL-89-4.pdf)).

**Where this lab fits.** This is the second hands-on lab of the Internet Protocol (IP) services and security module,
after `services-nat`. `services-primer` gave the ideas, and `services-reading-netfilter-conntrack`
the Linux table that Part 3's stateful filter uses. The next lab that filters,
`services-router-protection`, turns the same tools on traffic aimed at the router itself.

## Before you start

- `services-primer`: the ideas behind access control lists, first match, and stateless and stateful
  filters.
- `routing-static`: routes and next hops. You should be able to follow a packet through two routers
  and back.
- The Network Address Translation (NAT) lab of this module helps: it introduces the kernel's hooks
  and the connection tracking table, which Part 3 uses again.

## Scenario

A small office has staff (`pc1`), a guest Wi-Fi network (`guest`) and a server room (`srv`). Today
every machine can reach every other one on any port: a visitor's laptop can try to log in to the
server, and a compromised server could reach into the staff network. You'll write the rules that
say who may talk to whom.

<!-- only: srl -->
`r1` is the office router, an SR Linux router, where you'll write stateless Access Control Lists
(ACLs). `r2`, an FRR router in front of the server room, is where you'll add a stateful filter. `srv`
<!-- /only -->
<!-- only: frr -->
`r1` is the office router, a Linux router running FRR, where you'll write stateless Access Control
Lists (ACLs). `r2`, another FRR router in front of the server room, is where you'll add a stateful
filter. `srv`
<!-- /only -->
listens on Transmission Control Protocol (TCP) ports 22, 80 and 443 and User Datagram Protocol
(UDP) port 53, like a real server.

| Node | Role | Interfaces |
|---|---|---|
| `pc1` | staff PC | eth1 `192.168.1.10/24`, gateway `.1` |
| `guest` | visitor's laptop | eth1 `192.168.3.10/24`, gateway `.1` |
<!-- only: srl -->
| `r1` | office router (SR Linux) | e1-1 `192.168.1.1/24` staff; e1-3 `192.168.3.1/24` guest; e1-2 `10.0.1.0/31` → r2 |
<!-- /only -->
<!-- only: frr -->
| `r1` | office router (FRR + nftables) | eth1 `192.168.1.1/24` staff; eth3 `192.168.3.1/24` guest; eth2 `10.0.1.0/31` → r2 |
<!-- /only -->
| `r2` | server-room router (FRR + nftables) | eth1 `10.0.1.1/31` → r1; eth2 `192.168.2.1/24` server room |
| `srv` | server | eth1 `192.168.2.10/24`; tcp 22, 80, 443 and udp 53 |

Static routes connect the three Local Area Networks (LANs). The **Tests** panel has one button for each probe the
workbook asks you to run.

## Concepts for this lab

Everything the tasks use is here. For more on stateful filtering, and on the Network Address
Translation (NAT) that `services-nat` used, read `services-reading-netfilter-conntrack`.
`services-primer` has the short version.

### What a filter can see

A router filtering traffic looks only at the headers of each packet, never at what the user meant.
The fields it can match on are:

| Field | Where it lives | Examples in this lab |
|---|---|---|
| source and destination address | Internet Protocol (IP) header | `192.168.3.0/24` (guests), `192.168.2.10` (srv) |
| protocol number | IP header | `6` TCP, `17` UDP, `1` Internet Control Message Protocol (ICMP) |
| source and destination port | TCP or UDP header | `80` web, `443` secure web, `22` Secure Shell (SSH), `53` Domain Name System (DNS) |
| TCP flags | TCP header | `SYN` (synchronize), `ACK` (acknowledgment), `RST` (reset) |
| ICMP type | ICMP header | `8` echo request (ping), `0` echo reply |

<!-- only: srl -->
```figure
type: header
title: TCP header, the fields an ACL can match
note: "Layout from RFC 9293."
fields:
  - {name: Source Port, bits: 16, highlight: true, about: "Sender's port; random high port on a client, service port on replies"}
  - {name: Destination Port, bits: 16, highlight: true, about: "Receiver's service port (e.g. 80 web, 443 HTTPS, 22 SSH)"}
  - {name: Sequence Number, bits: 32, about: "Position of the first payload byte in the stream"}
  - {name: Acknowledgment Number, short: Ack Number, bits: 32, about: "Next sequence number expected from the peer"}
  - {name: Data Offset, short: Off, bits: 4, about: "TCP header length in 32-bit words (minimum 5 = 20 bytes)"}
  - {name: Reserved, short: Res, bits: 4, value: 0, about: "Reserved for future use, must be zero"}
  - {name: Congestion Window Reduced, short: CWR, bits: 1, about: "Congestion window reduced"}
  - {name: ECN-Echo, short: ECE, bits: 1, about: "Explicit congestion notification echo"}
  - {name: Urgent, short: URG, bits: 1, about: "Urgent pointer field is significant"}
  - {name: Acknowledgment, short: ACK, bits: 1, about: "Set on every packet after the opening SYN; matched by stateless ACLs"}
  - {name: Push, short: PSH, bits: 1, about: "Push buffered data to the application"}
  - {name: Reset, short: RST, bits: 1, about: "Abruptly closes or refuses a connection"}
  - {name: Synchronize, short: SYN, bits: 1, about: "Opens a new TCP connection"}
  - {name: Finish, short: FIN, bits: 1, about: "Gracefully closes the sender's half of the connection"}
  - {name: Window, bits: 16, about: "Receive buffer space available, in bytes"}
  - {name: Checksum, bits: 16, about: "Error check over the TCP header, payload and IP pseudo-header"}
  - {name: Urgent Pointer, bits: 16, about: "Offset to urgent data when URG is set"}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: TCP header, the fields an ACL can match
note: "Layout from RFC 9293 §3.1."
fields:
  - {name: Source Port, bits: 16, about: "The client's random high port on requests"}
  - {name: Destination Port, bits: 16, highlight: true, about: "Which service the packet is for: 80 web, 22 SSH"}
  - {name: Sequence Number, bits: 32, about: "Position of this data in the byte stream"}
  - {name: Acknowledgment Number, short: Ack Number, bits: 32, about: "Next byte the sender expects"}
  - {name: Data Offset, short: Offset, bits: 4, about: "Header length in 4-byte words"}
  - {name: Reserved, short: Rsv, bits: 4, about: "Sent as zero"}
  - {name: CWR, bits: 1, about: "Congestion Window Reduced"}
  - {name: ECE, bits: 1, about: "ECN-Echo"}
  - {name: URG, bits: 1, about: "Urgent pointer is valid"}
  - {name: ACK, bits: 1, highlight: true, about: "Acknowledgment number is valid: set on every packet after the first"}
  - {name: PSH, bits: 1, about: "Push the data to the application now"}
  - {name: RST, bits: 1, about: "Reset: abort the connection"}
  - {name: SYN, bits: 1, highlight: true, about: "Synchronize: opens a connection"}
  - {name: FIN, bits: 1, about: "Finish: the sender is done"}
  - {name: Window, bits: 16, about: "How many more bytes the receiver can take"}
  - {name: Checksum, bits: 16, about: "Over the header, data and a pseudo-header"}
  - {name: Urgent Pointer, short: Urgent Ptr, bits: 16, about: "Rarely used"}
  - {name: Options, bits: var, about: "Such as Maximum Segment Size, when Data Offset is over 5"}
```
<!-- /only -->

The **destination port** says which service a packet is for, so "TCP to srv port 80" means "srv's
web server" and nothing else on that machine. The client's own source port is usually a high number its operating system picks,
which is why filters on the way *out* match the destination port, and filters on replies match the
source port.

### How a TCP conversation looks on the wire

Every TCP connection opens with a **three-way handshake**. The flags tell you where in it a packet
is. The TCP standard, Request for Comments (RFC) 9293 §3.5, defines it:

```mermaid
sequenceDiagram
  participant C as pc1 (client)
  participant S as srv (server)
  C->>S: SYN (seq=x) "let's talk"
  S->>C: SYN+ACK (seq=y, ack=x+1) "yes, and I heard you"
  C->>S: ACK (ack=y+1)
  Note over C,S: every later packet, both ways, has ACK set
  C->>S: FIN+ACK "I'm done"
  S->>C: FIN+ACK, then ACK
```

Only the very first packet has SYN without ACK. A host that receives a packet for a connection it
doesn't have answers with **RST** (reset), and a closed port answers a SYN with RST too ([RFC 9293 §3.5.2](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5.2)). UDP has
no handshake and no flags at all: a DNS question and its answer are two unrelated-looking datagrams,
linked only by their addresses and ports.

### Entries, order and the default

An **ACL** is a numbered list of entries, each a match plus an action. The router walks the list in
order and stops at the **first** match. Two rules follow from that:

- A broad entry above a narrow one **shadows** it: the narrow one never runs.
<!-- only: srl -->
- Something has to decide what happens to a packet that matches nothing. Cisco's Internetwork Operating System (IOS) ends every list with an invisible **implicit deny** ([Cisco IPv4 ACL guide](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-17/configuration_guide/sec/b_1717_sec_9500_cg/configuring_ipv4_acls.html)). SR Linux's default is **accept**, so you write the final drop entry
  yourself.
<!-- /only -->
<!-- only: frr -->
- Something has to decide what happens to a packet that matches nothing. Cisco's Internetwork Operating System (IOS) ends every list with an invisible **implicit deny** ([Cisco IPv4 ACL guide](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-17/configuration_guide/sec/b_1717_sec_9500_cg/configuring_ipv4_acls.html)). The nftables chain you build here has the policy **accept** (so does
  SR Linux), so you write the final drop entry yourself.
<!-- /only -->

An ACL does nothing until it's **applied** to an interface in one **direction**: **input** filters
packets as they arrive on that interface, **output** as they leave. A good habit is to filter as
close to the source as you can, on the input side, so unwanted packets are dropped before they use
any more of the network. Part 1 builds such a list step by step; Part 2 is about where to put it.

The rule is an old one: a 1989 packet filter for Unix gateways already stopped at the first match and
had a default for the rest.

<details class="deeper"><summary>Going deeper: where first match came from</summary>

Mogul's filter, screend, reads its rules in the order they appear and stops at the first match, the same rule as
the lists in this lab. He is candid about why: the "in order of appearance rule" is "arbitrary but
easy to comprehend", and the cleverer data structures he considered all brought "complicated
implementations", while "a simple array of specifications, searched linearly" gives a
deterministic order.

A packet that matches nothing gets the default action, and "If not
specified, the default action is 'reject'". So the two rules of this lab's lists, first match and a default for
the rest, go back at least to 1989.

</details>

<details class="deeper"><summary>Going deeper: how a router runs a long list fast, and the cost of each entry</summary>

A list is read "top to bottom" in meaning, but routers don't do it one entry at a time.

**In hardware.** Switch and router chips compile ACLs into **Ternary Content-Addressable Memory**
(TCAM). Each TCAM row stores a pattern of 0, 1 and "don't care" bits across the header fields. The chip searches all the rows in one lookup instead of reading them one at a time, and returns the first matching row ([Wikipedia, Content-addressable memory](https://en.wikipedia.org/wiki/Content-addressable_memory)). Rows are ordered by priority, so the first match is the lowest-numbered entry, which reproduces first-match order. A long list therefore doesn't need to be read entry by entry.

What it costs is **space**. TCAM is small and shared with other features, and one entry can take
several rows. A port *range* is the classic example. TCAM matches bit patterns, so `1024–65535`
must be split into six prefix-like patterns (1024–2047, 2048–4095, … 32768–65535).

That is up to six rows for one line of config, unless the chip has separate range-checking hardware: on the Cisco Nexus 7000, for example, a range operator either uses a logical operation unit register or is expanded into several TCAM entries ([Cisco, TCAM Resource Issue Workarounds](https://www.cisco.com/c/en/us/support/docs/switches/nexus-7000-series-switches/214384-tcam-resource-issue-workarounds-explaine.html)).

**In software.** Linux nftables evaluates the rules of a chain in order ([nft manual](https://www.netfilter.org/projects/nftables/manpage.html)), so a long list costs processor time on every packet. Its answer is **sets** and **verdict maps**: `ip saddr @blocked drop` is one rule that looks the address up in a named set.

</details>

<details class="deeper"><summary>Going deeper: fragments and IPv6, the two classic holes</summary>

**Fragments.** A packet can be split into fragments (the IPv4 header fields More Fragments and
Fragment Offset). Only the *first* fragment carries the TCP or UDP header. A later fragment has an
IP header and raw payload, with no ports or flags to match. A port-based entry can't judge it, so
platforms do one of two things:

- Let non-first fragments through on the address match alone (Cisco IOS does this for a permit entry that has port fields: it assumes the Layer 4 part matches, [Cisco, ACLs and IP Fragments](https://www.cisco.com/c/en/us/support/docs/ip/generic-routing-encapsulation-gre/8014-acl-wp.html)).
- Reassemble before filtering. Linux's connection-tracking hook reassembles fragments first ([nf_defrag_ipv4.c](https://cregit.linuxsources.org/code/4.13/net/ipv4/netfilter/nf_defrag_ipv4.c.html)), so `ct state` and port rules see
  whole packets.

Attackers have used overlapping fragments to slip a forbidden port past filters that only checked
the first fragment ([RFC 1858 §4](https://www.rfc-editor.org/rfc/rfc1858.html#section-4)).

**IPv6.** An IPv4 list doesn't touch IPv6 packets: every platform keeps a separate IPv6 filter
(SR Linux `type ipv6`, nftables `ip6` or `inet`). An IPv6 list must also let **Neighbor Discovery**
through (ICMPv6 types 133–136, the IPv6 counterpart of the Address Resolution Protocol, ARP, [RFC 4861 §3.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-3.1)), or the
link itself stops working.

Cisco IOS adds implicit permit rules for neighbor discovery to each IPv6 ACL ([Cisco, IPv6 ACLs](https://www.cisco.com/en/US/docs/ios-xml/ios/sec_data_acl/configuration/15-2mt/ip6-acls.html)). SR Linux and nftables have no such rule in this lab, so you write the permits yourself. [RFC 4890 §4.4.1](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.4.1) lists the ICMPv6 messages that must not be dropped on traffic to a firewall's own interfaces.

</details>

### Stateless versus stateful

A **stateless** filter judges each packet on its own headers. It can't know whether an incoming
packet is an answer to something you sent, so the classic trick is to accept TCP with ACK or RST
set, because a brand-new connection always starts with a bare SYN. The weakness: anyone can set a
flag, and UDP has none to check.

A **stateful** filter keeps the **connection tracking** table (conntrack) the NAT lab used. It
places every packet in one of four **states** relative to that table:

- `new`: the packet starts a row.
- `established`: it belongs to a row that has seen traffic both ways.
- `related`: a new flow tied to an existing one, such as an ICMP error about it.
- `invalid`: conntrack can't make sense of it.

A stateful rule "accept `established` and `related` from the server room, drop the rest" lets every
answer in and nothing else, for TCP and UDP alike. Part 3 shows each state on `r2`.

<details class="deeper"><summary>Going deeper: how conntrack decides a TCP packet's state</summary>

For TCP, conntrack does more than spot SYN and ACK. It keeps, for each direction, the highest
sequence number seen and the window the receiver advertised, the same bookkeeping TCP itself does
(RFC 9293 §3.4). A packet is placed in its row only if its sequence and acknowledgment numbers fall
inside those windows.

The idea of tracking sequence numbers and windows in a packet filter comes from a talk by Guido van Rooij on IP Filter ([Security Symposium, 2001](https://www.usenix.org/conference/10th-usenix-security-symposium/real-stateful-tcp-packet-filtering-ip-filter)), whose abstract says it narrows the opportunity for malicious packets to pass the filter. A packet far outside the windows is `invalid`. An off-path attacker can't see the real sequence numbers, so a reply forged by guessing has to land inside the window to be accepted.

The weak point is the table's size. A **SYN flood** sends millions of SYNs from fake addresses.
Each one creates a `new` row (state `SYN_SENT`, a 120-second timer) that never completes. The table has a fixed limit (nf_conntrack_max), so enough half-open rows leave no room for new real connections (a half-open row never reaches `[ASSURED]`, the mark conntrack gives a row once it has seen traffic both ways) ([RFC 4987 §1](https://www.rfc-editor.org/rfc/rfc4987.html#section-1) describes the same exhaustion on a server).

Defenses are SYN cookies on the server (`net.ipv4.tcp_syncookies`, [kernel ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html)), rate limits on `ct state new`, and a bigger table.

</details>

### Two ways to write rules here

<!-- only: srl -->
`r1` is SR Linux: you write `acl-filter` entries in its configuration, commit them, and bind the
filter to a subinterface (`ethernet-1/3.0`). `r2` is FRR on Linux: FRR doesn't filter, so you write
nftables rules in `r2`'s shell, in a table and chain you create, hooked at **forward** (packets
passing through, see the NAT lab's hook diagram).
<!-- /only -->
<!-- only: frr -->
Both routers are FRR on Linux, and FRR doesn't filter: filtering is the kernel's job, so you write
nftables rules in the router's shell, in a table and chain you create, hooked at **forward**
(packets passing through, see the NAT lab's hook diagram). The difference is how you write them. On
`r1` every rule looks only at the packet in front of it (address, port, flags): a **stateless**
list, like a classic router ACL. On `r2` you'll add rules that ask the connection table: a
**stateful** filter.

nftables has no entry numbers. Rules run in the order they sit in the chain; `add` puts a rule at
the end and `insert` at the top. To keep the lists readable, each rule here carries a comment with
the entry number a router ACL would give it. A base chain, the one hooked into the kernel, only
sees packets; you send the right packets to a list with a rule such as
`iifname eth3 jump guest-in` ("packets arriving on eth3, check guest-in").
<!-- /only -->

## Part 1 — Rules read from the top

### The problem

A router forwards anything it has a route for. That's its job, and it's also the problem: the
guest network has a route to the server, so a visitor can try every port on it.

```bash on:guest
curl -s -m 3 http://192.168.2.10/
timeout 3 bash -c "</dev/tcp/192.168.2.10/22" && echo "SSH port: open"
ping -c1 -W1 192.168.2.10
```

The visitor should see the web page, and nothing else.

```show
title: A router forwards anything it has a route for
text: "Simulated, before any filter. Three different requests from the guest Wi-Fi, and r1 forwards all three."
simulate:
  - caption: "guest asks for srv's web page: TCP, destination port 80. r1 has a route to 192.168.2.0/24 via r2, so it forwards it. That one is wanted."
    send:
      - path: [guest, r1, r2, srv]
        label: "TCP dst port 80"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 192.168.3.10, Destination IP: 192.168.2.10, Dest port: "80"}
        tag: [Dest port]
  - caption: "guest tries srv's SSH port, 22. Routing looks only at the destination address, so this goes through too."
    send:
      - path: [guest, r1, r2, srv]
        label: "TCP dst port 22"
        color: "#c92a2a"
        pdu: {proto: TCP SYN, Source IP: 192.168.3.10, Destination IP: 192.168.2.10, Dest port: "22"}
        tag: [Dest port]
  - caption: "And a ping (ICMP echo). The route says nothing about protocols or ports; a filter has to."
    send:
      - path: [guest, r1, r2, srv]
        label: "ICMP echo"
        color: "#c92a2a"
        pdu: {proto: ICMP Echo Request, Source IP: 192.168.3.10, Destination IP: 192.168.2.10}
```

### How an ACL decides

An ACL is a numbered list of **entries**. Each entry has a **match** (protocol, source and
destination address, ports) and an **action** (accept or drop). The router checks a packet against
the entries in order, lowest number first, and the **first** entry that matches decides. The rest
are never read.

```mermaid
flowchart TD
  P["packet from guest"] --> A{"entry 10: TCP to<br/>srv port 80?"}
  A -- yes --> K1["accept"]
  A -- no --> B{"entry 20: TCP to<br/>srv port 443?"}
  B -- yes --> K2["accept"]
  B -- no --> C{"entry 1000:<br/>anything?"}
  C -- yes --> D["drop"]
```

A port tells the server which service a packet is for: 80 is web, 443 is secure web, 22 is SSH.
So "TCP to `192.168.2.10` port 80" means "the web page on srv", and nothing else on
that machine.

<!-- only: srl -->
What happens to a packet that matches no entry at all? On Cisco IOS it's dropped by an invisible last rule, the **implicit deny**. SR Linux is different: its documented default is
**accept**. So on SR Linux you write the deny yourself, as the last entry. Entry 1000 above has an
empty match, so it matches everything that reaches it.
<!-- /only -->
<!-- only: frr -->
What happens to a packet that matches no entry at all? On Cisco IOS it's dropped by an invisible last rule, the **implicit deny**. An nftables list is different: when a packet runs off
the end of `guest-in`, it goes back to the chain that jumped there, and that chain's **policy**
decides. Here the policy is **accept** (SR Linux's ACLs default to accept too). So you write the
deny yourself, as the last entry. Entry 1000 above has an empty match, so it matches everything
that reaches it.
<!-- /only -->

An ACL does nothing until it's **applied**: to one interface, in one direction. Traffic from the
<!-- only: srl -->
guest network enters `r1` on e1-3, so the list goes on `ethernet-1/3.0`, **input**.
<!-- /only -->
<!-- only: frr -->
guest network enters `r1` on eth3, so the list is applied to packets arriving on eth3
(`iifname eth3`), **input**.
<!-- /only -->

**Predict:** you apply only entries 10 and 20, with no entry 1000. Does the visitor still reach SSH
on srv?

Try it: add the two accept entries and apply them, then run **guest tries web, SSH and ping to srv**
in **Tests**.

<!-- only: srl -->
```on:r1
enter candidate
set / acl acl-filter guest-in type ipv4 entry 10 match ipv4 protocol tcp
set / acl acl-filter guest-in type ipv4 entry 10 match ipv4 destination-ip prefix 192.168.2.10/32
set / acl acl-filter guest-in type ipv4 entry 10 match transport destination-port value 80
set / acl acl-filter guest-in type ipv4 entry 10 action accept
set / acl acl-filter guest-in type ipv4 entry 20 match ipv4 protocol tcp
set / acl acl-filter guest-in type ipv4 entry 20 match ipv4 destination-ip prefix 192.168.2.10/32
set / acl acl-filter guest-in type ipv4 entry 20 match transport destination-port value 443
set / acl acl-filter guest-in type ipv4 entry 20 action accept
set / acl interface ethernet-1/3.0 interface-ref interface ethernet-1/3
set / acl interface ethernet-1/3.0 interface-ref subinterface 0
set / acl interface ethernet-1/3.0 input acl-filter guest-in type ipv4
commit now
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
nft add table inet acl
nft add chain inet acl forward '{ type filter hook forward priority filter; policy accept; }'
nft add chain inet acl guest-in
nft add rule inet acl guest-in ip daddr 192.168.2.10 tcp dport 80 accept comment '"entry 10"'
nft add rule inet acl guest-in ip daddr 192.168.2.10 tcp dport 443 accept comment '"entry 20"'
nft add rule inet acl forward iifname eth3 jump guest-in
```
<!-- /only -->

<!-- only: srl -->
SSH and ping still work. Nothing matched them, and the default let them through.
<!-- /only -->
<!-- only: frr -->
SSH and ping still work. Nothing in `guest-in` matched them, so they went back to `forward`, whose
policy let them through.
<!-- /only -->

<!-- only: srl -->
```show
title: guest-in with two entries and no deny
text: "Simulated. r1 reads guest-in at its ingress interface e1-3, top to bottom, for each packet."
ports: {"r1:e1-3": {text: "guest-in · input", tone: warn}}
tables:
  "r1: guest-in":
    columns: [entry, match, action]
    rows:
      - ["10", "TCP, dst 192.168.2.10, port 80", accept]
      - ["20", "TCP, dst 192.168.2.10, port 443", accept]
      - ["default", "(nothing matched)", "accept on SR Linux"]
simulate:
  - caption: "The web request matches entry 10, the first entry it's checked against. Accepted; entry 20 is never read."
    send:
      - path: [guest, r1, r2, srv]
        label: "port 80 · entry 10"
        color: "#2b8a3e"
        pdu: {proto: TCP SYN, Destination IP: 192.168.2.10, Dest port: "80", matched: entry 10, action: accept}
        tag: [Dest port, matched]
  - caption: "The SSH attempt fails entry 10 (port 22, not 80) and entry 20 (not 443). Nothing matched, so SR Linux's default decides: accept."
    send:
      - path: [guest, r1, r2, srv]
        label: "port 22 · default"
        color: "#c92a2a"
        pdu: {proto: TCP SYN, Destination IP: 192.168.2.10, Dest port: "22", matched: none (default), action: accept}
        tag: [Dest port, matched]
  - caption: "With entry 1000 (no match, drop) at the bottom, the same SSH packet meets it after 10 and 20 and stops at e1-3. That's Task 1."
    tables: {"r1: guest-in": {set: [["default", "entry 1000: matches anything", drop]]}}
    send:
      - {path: [guest, r1], label: "port 22 · entry 1000", color: "#c92a2a", drop: "entry 1000 drop"}
```

```show
title: guest-in on r1, entry by entry
text: What r1 printed for guest-in, and what the guest's three tests got, before and after entry 1000.
simplifies: The show acl output is trimmed to each entry's protocol, match and action. Its match counters read 0 here (entry statistics are off), so they are left out.
scene:
  type: table
  from: "services-acls, SR Linux 25.10 show acl; curl, bash /dev/tcp and ping on guest"
tables:
  "r1: show acl guest-in":
    columns: [entry, protocol, match, action]
    rows:
      - ["10", tcp, "(*)->192.168.2.10/32(80-80)", accept]
      - ["20", tcp, "(*)->192.168.2.10/32(443-443)", accept]
  "guest's tests":
    columns: [test, result]
    rows:
      - [web page, hello from srv]
      - [SSH port 22, open]
      - [ping, answered]
simulate:
  - caption: "Two entries, no deny. The web page matches entry 10. SSH and ping match nothing, and SR Linux's default lets them through."
    mark: {"guest's tests": {web page: ok, SSH port 22: bad, ping: bad}}
  - caption: "Task 1 adds entry 1000: no match, so it matches everything that reaches it, and drops it."
    tables: {"r1: show acl guest-in": {set: [["1000", "<undefined>", "(*)->(*)", drop]]}}
    mark: {"r1: show acl guest-in": {"1000": warn}}
  - caption: "The same tests again: the page still loads, SSH and ping are blocked."
    tables: {"guest's tests": {set: [[SSH port 22, blocked], [ping, blocked]]}}
    mark: {"guest's tests": {web page: ok, SSH port 22: ok, ping: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: guest-in with two entries and no deny
text: "Simulated. r1 reads guest-in at its ingress interface eth3, top to bottom, for each packet."
ports: {"r1:eth3": {text: "guest-in · input", tone: warn}}
tables:
  "r1: guest-in":
    columns: [entry, match, action]
    rows:
      - ["10", "TCP, dst 192.168.2.10, port 80", accept]
      - ["20", "TCP, dst 192.168.2.10, port 443", accept]
      - ["default", "(nothing matched)", "forward policy: accept"]
simulate:
  - caption: "The web request matches entry 10, the first entry it's checked against. Accepted; entry 20 is never read."
    send:
      - path: [guest, r1, r2, srv]
        label: "port 80 · entry 10"
        color: "#2b8a3e"
        pdu: {proto: TCP SYN, Destination IP: 192.168.2.10, Dest port: "80", matched: entry 10, action: accept}
        tag: [Dest port, matched]
  - caption: "The SSH attempt fails entry 10 (port 22, not 80) and entry 20 (not 443). Nothing in guest-in matched, so it returns to the forward chain, whose policy is accept."
    send:
      - path: [guest, r1, r2, srv]
        label: "port 22 · default"
        color: "#c92a2a"
        pdu: {proto: TCP SYN, Destination IP: 192.168.2.10, Dest port: "22", matched: none (default), action: accept}
        tag: [Dest port, matched]
  - caption: "With entry 1000 (no match, drop) at the bottom, the same SSH packet meets it after 10 and 20 and stops at eth3. That's Task 1."
    tables: {"r1: guest-in": {set: [["default", "entry 1000: matches anything", drop]]}}
    send:
      - {path: [guest, r1], label: "port 22 · entry 1000", color: "#c92a2a", drop: "entry 1000 drop"}
```
<!-- /only -->

**Task 1.** Finish `guest-in` so that guests reach only srv's web pages (TCP 80 and 443): add entry
1000 with no match and the action `drop`.

<!-- only: srl -->
```on:r1
enter candidate
set / acl acl-filter guest-in type ipv4 entry 1000 action drop
commit now
show acl acl-filter guest-in type ipv4
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
nft add rule inet acl guest-in counter drop comment '"entry 1000"'
nft list chain inet acl guest-in
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    ip access-list extended GUEST-IN
     permit tcp any host 192.168.2.10 eq 80
     permit tcp any host 192.168.2.10 eq 443
    interface GigabitEthernet0/0/3
     ip access-group GUEST-IN in
  doc: https://cisco.com/c/en/us/td/docs/ios-xml/ios/sec_data_acl/configuration/xe-17/sec-data-acl-xe-17-book/sec-acl-named.html
junos:
  cmd: show firewall
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/example/firewall-filter-stateless-example-match-port-and-protocol.html
```
<!-- only: frr -->

```text
table inet acl {
	chain guest-in {
		ip daddr 192.168.2.10 tcp dport 80 accept comment "entry 10"
		ip daddr 192.168.2.10 tcp dport 443 accept comment "entry 20"
		counter packets 0 bytes 0 drop comment "entry 1000"
	}
}
```

Read it top to bottom, the way the kernel does. Each line is a match followed by a verdict:
`ip daddr 192.168.2.10 tcp dport 80` is the match (to srv, TCP port 80), `accept` the verdict. The
last line has no match at all, only a `counter` (it counts the packets it drops) and `drop`.
<!-- /only -->

Run **guest tries web, SSH and ping to srv** again.

### What happened

The web page still loads; SSH and ping are now blocked. They fall past entries 10 and 20 and meet
entry 1000. On Cisco IOS you'd get the same result without entry 1000, because its lists end in an implicit deny. Writing the deny out is good practice anywhere: the next engineer can
read what the list does.

### What if a broad rule sits on top?

Someone adds "guests may reach anything on TCP" as entry 5, meaning it for a different server.

**Predict:** with entry 5 in place, is SSH to srv blocked or open?

<!-- only: srl -->
```on:r1
enter candidate
set / acl acl-filter guest-in type ipv4 entry 5 match ipv4 protocol tcp
set / acl acl-filter guest-in type ipv4 entry 5 action accept
commit now
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
nft insert rule inet acl guest-in meta l4proto tcp accept comment '"entry 5"'
```
<!-- /only -->

Run the guest test again: SSH is open. Entry 5 matches every TCP packet first, so entries 10 to
<!-- only: srl -->
1000 never see them: entry 5 **shadows** them. That's a classic ACL mistake, and the reason lists are numbered with gaps, so a specific rule can go above a broad one. Remove it:
<!-- /only -->
<!-- only: frr -->
1000 never see them: entry 5 **shadows** them. That's a classic ACL mistake, and the reason lists are numbered with gaps, so a specific rule can go above a broad one. (In nftables, `insert`
put it at the top; `nft insert rule … position <handle>` places a rule before a given one.)
Remove it.
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
delete / acl acl-filter guest-in type ipv4 entry 5
commit now
```
<!-- /only -->
<!-- only: frr -->
nftables deletes a rule by its **handle**, a number `nft -a list` shows at the end of
each line; this finds the handle of the rule commented "entry 5":
<!-- /only -->

<!-- only: srl -->
```show
title: A broad rule on top shadows the rest
text: "What r1 printed for guest-in as entry 5, 'any TCP: accept', goes in above the specific entries and comes out again."
simplifies: The show acl output is trimmed to each entry's protocol, match and action; the ping test is left out (entry 5 matches TCP only).
scene:
  type: table
  from: "services-acls, SR Linux 25.10 show acl; bash /dev/tcp from guest"
tables:
  "r1: show acl guest-in":
    columns: [entry, protocol, match, action]
    rows:
      - ["10", tcp, "(*)->192.168.2.10/32(80-80)", accept]
      - ["20", tcp, "(*)->192.168.2.10/32(443-443)", accept]
      - ["1000", "<undefined>", "(*)->(*)", drop]
  "guest's tests":
    columns: [test, result]
    rows:
      - [web page, hello from srv]
      - [SSH port 22, blocked]
simulate:
  - caption: "After Task 1: SSH falls past entries 10 and 20 and meets entry 1000."
    mark: {"guest's tests": {SSH port 22: ok}}
  - caption: "Entry 5 goes in. show acl lists it first: 5 is lower than 10, so it's read first."
    tables: {"r1: show acl guest-in": {set: [["5", tcp, "(*)->(*)", accept]]}}
    mark: {"r1: show acl guest-in": {"5": warn}}
  - caption: "guest's SSH packet is TCP, so entry 5 matches and accepts it. Entries 10 to 1000 never see it: entry 5 shadows them."
    tables: {"guest's tests": {set: [[SSH port 22, open]]}}
    mark: {"guest's tests": {SSH port 22: bad}}
  - caption: "Delete entry 5 and the SSH packet falls through to entry 1000 again."
    tables: {"r1: show acl guest-in": {del: ["5"]}, "guest's tests": {set: [[SSH port 22, blocked]]}}
    mark: {"guest's tests": {SSH port 22: ok}}
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
nft -a list chain inet acl guest-in
nft delete rule inet acl guest-in handle $(nft -a list chain inet acl guest-in | awk '/"entry 5"/ {print $NF}')
```

```show
title: A broad rule on top shadows the rest
text: "Simulated. Someone adds entry 5, 'any TCP: accept', above the specific entries."
ports: {"r1:eth3": {text: "guest-in · input", tone: warn}}
tables:
  "r1: guest-in":
    columns: [entry, match, action]
    rows:
      - ["10", "TCP, dst srv, port 80", accept]
      - ["20", "TCP, dst srv, port 443", accept]
      - ["1000", "anything", drop]
simulate:
  - caption: "Entry 5 goes in with insert, so it sits at the top of the chain and is read first."
    tables: {"r1: guest-in": {set: [["5", "any TCP", accept]]}}
  - caption: "guest's SSH packet is TCP, so entry 5 matches and accepts it. Entries 10 to 1000 never see it: entry 5 shadows them."
    send:
      - path: [guest, r1, r2, srv]
        label: "port 22 · entry 5"
        color: "#c92a2a"
        pdu: {proto: TCP SYN, Destination IP: 192.168.2.10, Dest port: "22", matched: entry 5, action: accept}
        tag: [Dest port, matched]
  - caption: "Delete entry 5 (by its handle) and the SSH packet falls through to entry 1000 again."
    tables: {"r1: guest-in": {del: ["5"]}}
    send:
      - {path: [guest, r1], label: "port 22 · entry 1000", color: "#c92a2a", drop: "entry 1000 drop"}
```
<!-- /only -->

```quiz
question: "An ACL has entry 10 'TCP port 80: accept' and entry 1000 'anything: drop'. A TCP packet for port 80 arrives. What does the router read?"
choices:
  - text: "Entry 10 only: it matches, so it decides and the rest are never read"
    correct: true
    why: "First match wins. The router stops at the first entry that matches."
  - text: "Both entries, and the drop wins because it's stricter"
    why: "ACLs don't weigh entries against each other; order alone decides."
  - text: "Both entries, and the last match wins"
    why: "That's backwards: the first match decides, which is why specific entries go on top."
```

<!-- only: srl -->
```quiz
question: "On SR Linux you apply guest-in with only the two accept entries. Why does SSH to srv still work?"
choices:
  - text: "Nothing matched the SSH packet, and SR Linux's default for unmatched packets is accept"
    correct: true
    why: "Cisco IOS ends lists with an implicit deny; SR Linux doesn't, so you write entry 1000 yourself."
  - text: "The ACL only applies to traffic leaving r1"
    why: "It's applied on e1-3 input, which is exactly where guest traffic enters r1."
  - text: "ACLs can't filter SSH, only web traffic"
    why: "An ACL matches any protocol and port; nothing in this list named port 22."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "You apply guest-in with only the two accept entries. Why does SSH to srv still work?"
choices:
  - text: "Nothing in guest-in matched the SSH packet, so it went back to the forward chain, whose policy is accept"
    correct: true
    why: "Cisco IOS ends lists with an implicit deny; this chain's policy is accept, so you write entry 1000 yourself."
  - text: "The ACL only applies to traffic leaving r1"
    why: "It's applied to packets arriving on eth3 (iifname eth3), exactly where guest traffic enters r1."
  - text: "ACLs can't filter SSH, only web traffic"
    why: "An ACL matches any protocol and port; nothing in this list named port 22."
```
<!-- /only -->

```quiz
question: "Entry 5 'any TCP: accept' was added above the web entries. What's the fix that keeps the intent?"
choices:
  - text: "Make entry 5 specific (the other server's address), or move it below the srv entries"
    correct: true
    why: "A broad rule on top shadows everything below it. Specific first, broad last; numbering with gaps leaves room."
  - text: "Nothing: entry 1000 still drops SSH because drop beats accept"
    why: "Entry 1000 never sees the SSH packet; entry 5 already accepted it."
  - text: "Renumber entry 1000 to 1, so the deny is read first"
    why: "An empty-match drop on top would drop everything, the web page included."
```

## Part 2 — Where to filter, and the return-traffic problem

### Close to the source

The guest list went on the interface where guest traffic **enters** `r1`, in the input direction.
Filtering at the first router a packet meets means a dropped packet costs nothing further along the
<!-- only: srl -->
path. You could have put the same entries on e1-2 in the *output* direction, but then they'd also
<!-- /only -->
<!-- only: frr -->
path. You could have applied the same entries to packets leaving on eth2 (`oifname eth2`, the *output*
direction), but then they'd also
<!-- /only -->
filter staff traffic, and you'd have to list both LANs.

<!-- only: srl -->
```show
title: Ingress on e1-3 versus egress on e1-2
text: "Simulated. The same deny placed at two points in r1: where guest traffic enters, or where all traffic leaves towards the servers."
ports: {"r1:e1-3": {text: "guest-in · input", tone: ok}}
simulate:
  - caption: "On e1-3 input, the list sees only guest traffic. A guest SSH packet is dropped the moment it enters r1; nothing further along carries it."
    send:
      - {path: [guest, r1], label: "SSH · dropped at ingress", color: "#c92a2a", drop: "guest-in, ingress e1-3"}
  - caption: "Staff traffic enters on e1-1 and never meets guest-in, so pc1's SSH session to srv is untouched."
    send:
      - {path: [pc1, r1, r2, srv], label: "staff SSH", color: "#2b8a3e"}
  - caption: "Move the same entries to e1-2 output and they'd see both LANs' packets as they leave towards r2: the staff SSH would be dropped too, unless the list named each source LAN."
    ports: {"r1:e1-3": null, "r1:e1-2": {text: "same list · output", tone: warn}}
    send:
      - {path: [pc1, r1], label: "staff SSH", color: "#c92a2a", drop: "list on egress e1-2"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Ingress on eth3 versus egress on eth2
text: "Simulated. The same deny placed at two points in r1: where guest traffic enters, or where all traffic leaves towards the servers."
ports: {"r1:eth3": {text: "guest-in · input", tone: ok}}
simulate:
  - caption: "On eth3 input, the list sees only guest traffic. A guest SSH packet is dropped the moment it enters r1; nothing further along carries it."
    send:
      - {path: [guest, r1], label: "SSH · dropped at ingress", color: "#c92a2a", drop: "guest-in, ingress eth3"}
  - caption: "Staff traffic enters on eth1 and never meets guest-in, so pc1's SSH session to srv is untouched."
    send:
      - {path: [pc1, r1, r2, srv], label: "staff SSH", color: "#2b8a3e"}
  - caption: "Move the same entries to eth2 output and they'd see both LANs' packets as they leave towards r2: the staff SSH would be dropped too, unless the list named each source LAN."
    ports: {"r1:eth3": null, "r1:eth2": {text: "same list · output", tone: warn}}
    send:
      - {path: [pc1, r1], label: "staff SSH", color: "#c92a2a", drop: "list on egress eth2"}
```
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart TD
  G["guest"] -->|"in on e1-3:<br/>guest-in"| R1["r1"]
  R1 -->|"out on e1-2"| R2["r2"]
  R2 --> S["srv"]
  S -->|"replies"| R2
  R2 -->|"in on e1-2:<br/>from-servers"| R1
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart TD
  G["guest"] -->|"in on eth3:<br/>guest-in"| R1["r1"]
  R1 -->|"out on eth2"| R2["r2"]
  R2 --> S["srv"]
  S -->|"replies"| R2
  R2 -->|"in on eth2:<br/>from-servers"| R1
```
<!-- /only -->

### Answers, not questions

The next rule protects the staff: the server room may **answer** staff, never **start** a
conversation with them. A compromised server shouldn't be able to reach into the office.

The trouble is that an ACL is **stateless**: it judges each packet alone, with no memory of what
came before. Every reply from srv also comes *from* the server room, so a list that drops
everything from srv breaks the staff's web browsing too.

The classic way out uses the TCP flags. The first packet of a TCP connection carries only SYN
("let's talk"). Every later packet, in both directions, has ACK set. So "accept TCP from the server
room only if ACK or RST is set" lets replies in and keeps new connections out. Cisco calls it the `established`
keyword.

<!-- only: srl -->
```show
title: What a stateless list sees from the server room
text: "Simulated. r1's from-servers list checks each packet's flags, one packet at a time."
simulate:
  - caption: "pc1 opens srv's web page. Its SYN goes out through r1; from-servers only filters what comes in on e1-2."
    send:
      - {path: [pc1, r1, r2, srv], label: "SYN", color: "#e8590c"}
  - caption: "srv answers with SYN+ACK. ACK is set, so entry 10 accepts it."
    send:
      - {path: [srv, r2, r1, pc1], label: "SYN+ACK", color: "#c2255c"}
  - caption: "srv tries to open its own connection to pc1. A bare SYN has no ACK, so it falls through to entry 1000."
    send:
      - {path: [srv, r2, r1], label: "SYN", color: "#c92a2a", drop: "entry 1000"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: What a stateless list sees from the server room
text: "Simulated. r1's from-servers list checks each packet's flags, one packet at a time."
simulate:
  - caption: "pc1 opens srv's web page. Its SYN goes out through r1; from-servers only filters what comes in on eth2."
    send:
      - {path: [pc1, r1, r2, srv], label: "SYN", color: "#e8590c"}
  - caption: "srv answers with SYN+ACK. ACK is set, so entry 10 accepts it."
    send:
      - {path: [srv, r2, r1, pc1], label: "SYN+ACK", color: "#c2255c"}
  - caption: "srv tries to open its own connection to pc1. A bare SYN has no ACK, so it falls through to entry 1000."
    send:
      - {path: [srv, r2, r1], label: "SYN", color: "#c92a2a", drop: "entry 1000"}
```
<!-- /only -->

**Predict:** srv sends a single packet with ACK set to `pc1` port 22, out of nowhere. There's no
connection. What does r1's list do with it?

<!-- only: srl -->
**Task 2.** On `r1`, create `from-servers` and apply it to e1-2 input: accept TCP with ACK or RST
<!-- /only -->
<!-- only: frr -->
**Task 2.** On `r1`, create `from-servers` and apply it to packets arriving on eth2: accept TCP with ACK or RST
<!-- /only -->
set, accept ping replies, drop everything else.

<!-- only: srl -->
```on:r1
enter candidate
set / acl acl-filter from-servers type ipv4 entry 10 match ipv4 protocol tcp
set / acl acl-filter from-servers type ipv4 entry 10 match transport tcp-flags "ack|rst"
set / acl acl-filter from-servers type ipv4 entry 10 action accept
set / acl acl-filter from-servers type ipv4 entry 20 match ipv4 protocol icmp
set / acl acl-filter from-servers type ipv4 entry 20 match ipv4 icmp type echo-reply
set / acl acl-filter from-servers type ipv4 entry 20 action accept
set / acl acl-filter from-servers type ipv4 entry 1000 action drop
set / acl interface ethernet-1/2.0 interface-ref interface ethernet-1/2
set / acl interface ethernet-1/2.0 interface-ref subinterface 0
set / acl interface ethernet-1/2.0 input acl-filter from-servers type ipv4
commit now
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
nft add chain inet acl from-servers
nft add rule inet acl from-servers 'tcp flags & (ack | rst) != 0 accept' comment '"entry 10"'
nft add rule inet acl from-servers icmp type echo-reply accept comment '"entry 20"'
nft add rule inet acl from-servers counter drop comment '"entry 1000"'
nft add rule inet acl forward iifname eth2 jump from-servers
nft list chain inet acl from-servers
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    ip access-list extended FROM-SERVERS
     permit tcp any any established
     permit icmp any any echo-reply
     deny ip any any
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-17/configuration_guide/sec/b_1717_sec_9500_cg/configuring_ipv4_acls.html
```
<!-- only: frr -->

`tcp flags & (ack | rst) != 0` reads "ACK or RST, or both, is set". `nft list` prints it back in a
shorter form, `tcp flags rst,ack`, which means the same.
<!-- /only -->

Check both directions: `pc1` still opens the page, and srv can't connect to pc1 (**srv tries to
connect to pc1** in **Tests**).

```bash on:pc1
curl -s -m 3 http://192.168.2.10/
```

```bash on:srv
timeout 3 bash -c "</dev/tcp/192.168.1.10/22" && echo connected || echo blocked
```

<!-- only: vm -->
Now play the attacker. `fake-ack`, a short scapy script on srv (`cat $(which fake-ack)`), sends
one crafted TCP packet with only ACK set:
<!-- /only -->
<!-- only: browser -->
Now play the attacker. `fake-ack`, a short Python script on srv (`cat $(which fake-ack)`), builds
one real TCP packet by hand, with only ACK set, and sends it on a raw socket. (The full lab uses scapy for
this; scapy takes too long to load in the browser.)
<!-- /only -->

```bash on:srv
fake-ack 192.168.1.10 22
```

### What happened

The web page works, and srv's own connection attempt is blocked: its SYN has no ACK. But the
crafted ACK **got through**: `pc1` answered it with a reset (flags `R`), which proves it arrived. A
stateless list can only ask "does this packet *look* like a reply?", and anyone can set a flag.
Attackers use exactly this to map hosts behind such filters (an "ACK scan").

<details class="deeper"><summary>Going deeper: what an ACK scan learns, and why stateless lists still exist</summary>

An ACK scan (`nmap -sA`) sends a bare ACK to each port and reads what comes back. A reset means the
packet reached the host: the port is *unfiltered*, whether or not anything listens there. Silence,
or an ICMP unreachable error such as type 3 code 13, means something in the path dropped
it: *filtered*. Against a stateless "permit established" list, every port answers "unfiltered", so the scan shows the attacker that the list isn't tracking connections ([Nmap book](https://nmap.org/book/man-port-scanning-techniques.html)).

A stateless list keeps no per-connection memory, so it has no table to fill. That is its trade-off against a stateful filter, which must keep a row for every connection it tracks.

</details>

<!-- only: srl -->
```show
title: A crafted ACK passes the stateless list
text: "Simulated. fake-ack on srv sends one TCP packet with only ACK set; no connection exists."
ports: {"r1:e1-2": {text: "from-servers · input", tone: warn}}
simulate:
  - caption: "srv sends a lone ACK, source port 40404, to pc1 port 22. r1's from-servers checks only the flags: ACK is set, so entry 10 accepts it."
    send:
      - path: [srv, r2, r1, pc1]
        label: "lone ACK · entry 10"
        color: "#c92a2a"
        pdu: {proto: TCP ACK, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Source port: "40404", Dest port: "22", Flags: A, matched: entry 10 (ack set)}
        tag: [Flags, matched]
  - caption: "pc1 has no such connection, so it answers with a reset. The reset reaching srv proves the probe got through, and that pc1 exists."
    send:
      - path: [pc1, r1, r2, srv]
        label: "RST"
        color: "#c2255c"
        pdu: {proto: TCP RST, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Source port: "22", Dest port: "40404", Flags: R}
        tag: [Flags]
```
<!-- /only -->
<!-- only: frr -->
```show
title: A crafted ACK passes the stateless list
text: "Simulated. fake-ack on srv sends one TCP packet with only ACK set; no connection exists."
ports: {"r1:eth2": {text: "from-servers · input", tone: warn}}
simulate:
  - caption: "srv sends a lone ACK, source port 40404, to pc1 port 22. r1's from-servers checks only the flags: ACK is set, so entry 10 accepts it."
    send:
      - path: [srv, r2, r1, pc1]
        label: "lone ACK · entry 10"
        color: "#c92a2a"
        pdu: {proto: TCP ACK, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Source port: "40404", Dest port: "22", Flags: A, matched: entry 10 (ack set)}
        tag: [Flags, matched]
  - caption: "pc1 has no such connection, so it answers with a reset. The reset reaching srv proves the probe got through, and that pc1 exists."
    send:
      - path: [pc1, r1, r2, srv]
        label: "RST"
        color: "#c2255c"
        pdu: {proto: TCP RST, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Source port: "22", Dest port: "40404", Flags: R}
        tag: [Flags]
```
<!-- /only -->

There's a second gap. UDP has no flags at all. Run **pc1 asks srv a UDP question (port 53)** in **Tests**:
no answer comes back, because entry 1000 drops srv's UDP reply. To let it in, you'd have to accept
"UDP from source port 53", and anyone can pick that port too.

<!-- only: srl -->
```show
title: UDP has no flags to look at
text: "Simulated. pc1 asks srv a UDP question on port 53; the answer meets from-servers on r1's ingress interface e1-2."
ports: {"r1:e1-2": {text: "from-servers · input", tone: warn}}
simulate:
  - caption: "pc1's UDP question leaves through r1. from-servers filters only what comes in on e1-2, so the question reaches srv."
    send:
      - path: [pc1, r1, r2, srv]
        label: "UDP dst port 53"
        color: "#e8590c"
        pdu: {proto: UDP, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Dest port: "53"}
  - caption: "srv answers. UDP has no ACK flag, so entry 10 can't match; it isn't an echo reply either. Entry 1000 drops it, and pc1 waits in vain."
    send:
      - path: [srv, r2, r1]
        label: "UDP answer"
        color: "#c92a2a"
        drop: "entry 1000"
        pdu: {proto: UDP, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Source port: "53", matched: entry 1000 (drop)}
        tag: [Source port, matched]
```
<!-- /only -->
<!-- only: frr -->
```show
title: UDP has no flags to look at
text: "Simulated. pc1 asks srv a UDP question on port 53; the answer meets from-servers on r1's ingress interface eth2."
ports: {"r1:eth2": {text: "from-servers · input", tone: warn}}
simulate:
  - caption: "pc1's UDP question leaves through r1. from-servers filters only what comes in on eth2, so the question reaches srv."
    send:
      - path: [pc1, r1, r2, srv]
        label: "UDP dst port 53"
        color: "#e8590c"
        pdu: {proto: UDP, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Dest port: "53"}
  - caption: "srv answers. UDP has no ACK flag, so entry 10 can't match; it isn't an echo reply either. Entry 1000 drops it, and pc1 waits in vain."
    send:
      - path: [srv, r2, r1]
        label: "UDP answer"
        color: "#c92a2a"
        drop: "entry 1000"
        pdu: {proto: UDP, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Source port: "53", matched: entry 1000 (drop)}
        tag: [Source port, matched]
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Why does the guest list go on r1's e1-3 input rather than e1-2 output?"
choices:
  - text: "On e1-3 input it sees only guest traffic, and drops it at the first router it meets"
    correct: true
    why: "Close to the source, a dropped packet costs nothing further on, and staff traffic never meets the list."
  - text: "Output filters can't drop packets, only count them"
    why: "Output lists drop as well. The problem with e1-2 output is that staff traffic leaves there too."
  - text: "e1-2 has no ACL support on SR Linux"
    why: "from-servers goes on e1-2 in Task 2; any subinterface can carry a list, in either direction."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why does the guest list go on r1's eth3 input rather than eth2 output?"
choices:
  - text: "On eth3 input it sees only guest traffic, and drops it at the first router it meets"
    correct: true
    why: "Close to the source, a dropped packet costs nothing further on, and staff traffic never meets the list."
  - text: "Output filters can't drop packets, only count them"
    why: "Output lists drop as well. The problem with eth2 output is that staff traffic leaves there too."
  - text: "eth2 can't carry a filter on this router"
    why: "from-servers goes on eth2 in Task 2; any interface can be matched, in either direction."
```
<!-- /only -->

```quiz
question: "from-servers accepts TCP with ACK or RST set. srv sends a crafted ACK to pc1 port 22 with no connection. What happens?"
choices:
  - text: "It passes r1 and pc1 answers with a reset, so the attacker learns pc1 is there"
    correct: true
    why: "A stateless list judges each packet alone; anyone can set the ACK flag. That's an ACK scan."
  - text: "r1 drops it, because no SYN came first"
    why: "A stateless list has no memory of earlier packets; it can't know whether a SYN came first."
  - text: "pc1 accepts it as part of a session"
    why: "pc1 has no matching connection, so it resets it; the harm is that the probe got through at all."
```

```quiz
question: "Why can't a stateless list let UDP answers in safely?"
choices:
  - text: "UDP has no flags, so the best it can do is trust a source port, which anyone can pick"
    correct: true
    why: "Accepting 'UDP from source port 53' would let any packet in that claims that port."
  - text: "UDP answers are always broadcast"
    why: "A UDP answer is unicast to the asker's address and port, like any reply."
  - text: "Routers can't read UDP ports"
    why: "ACLs match UDP ports fine; the problem is that a port proves nothing about being a reply."
```

## Part 3 — Filtering with memory

### Stateful filtering

A **stateful** filter keeps a table of the connections it has seen leave, the same connection
tracking table the NAT lab used (`services-nat`). A packet coming back is accepted only if it
belongs to a row. An ACK with no row is just noise, and it's dropped. UDP replies match their row
too, with no guessing about ports.

Linux sorts each packet into a **state** against that table:

| State | Meaning | Example |
|---|---|---|
| `new` | a packet that starts a row: the table has no connection for it yet | pc1's SYN to srv, and also the lone crafted ACK |
| `established` | part of a connection already seen both ways | srv's SYN+ACK and everything after |
| `related` | a new flow tied to an existing one | an ICMP "port unreachable" about pc1's UDP packet |
| `invalid` | conntrack can't make sense of it | a TCP segment far outside the connection's window, a truncated header |

You might expect the lone ACK to be `invalid`. On Linux it's `new`. By default
(`nf_conntrack_tcp_loose = 1`), conntrack will pick up a TCP connection it joined halfway, for
example after a reboot. So a stray ACK starts a fresh row instead of being rejected. That's fine for
this filter: what matters is that it isn't `established`. A rule that only dropped
`invalid` would let it through.

<!-- only: srl -->
```show
title: Four packets, four states
text: "Simulated. r2 sorts each packet against its connection table before the filter rules run."
tables:
  "r2: connections":
    columns: [connection, state of last packet]
    rows: []
simulate:
  - caption: "pc1's SYN to srv port 80 finds no row: state new. conntrack writes a row."
    send:
      - path: [pc1, r1, r2, srv]
        label: "SYN · new"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Dest port: "80", ct state: new}
        tag: [ct state]
    tables: {"r2: connections": {set: [["pc1:55626 → srv:80", new]]}}
  - caption: "srv's SYN+ACK matches the row in reverse: the connection has now been seen both ways, state established."
    send:
      - path: [srv, r2, r1, pc1]
        label: "SYN+ACK · established"
        color: "#c2255c"
        pdu: {proto: TCP SYN-ACK, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Source port: "80", ct state: established}
        tag: [ct state]
    tables: {"r2: connections": {set: [["pc1:55626 → srv:80", established]]}}
  - caption: "pc1 sends UDP to a srv port nothing listens on; srv answers with ICMP port unreachable. That ICMP isn't part of the UDP flow but is about it: state related."
    send:
      - {path: [pc1, r1, r2, srv], label: "UDP", color: "#e8590c"}
      - path: [srv, r2, r1, pc1]
        label: "ICMP unreachable · related"
        color: "#c2255c"
        at: 1.0
        pdu: {proto: ICMP Port Unreachable, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, ct state: related}
        tag: [ct state]
  - caption: "The crafted ACK matches no row. With loose pickup on, Linux calls it new, not invalid. What counts is that it isn't established."
    send:
      - path: [srv, r2]
        label: "lone ACK · new"
        color: "#c92a2a"
        pdu: {proto: TCP ACK, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Dest port: "22", ct state: new}
        tag: [ct state]
```

```show
title: r2's connection table after the four packets
text: "conntrack -L on r2, after Task 3, as each of the four packets goes by."
simplifies: "Rows trimmed to protocol, timer, state and the two tuples, with each address cut to its last two bytes (.1.10 is 192.168.1.10); mark= and use= are left out. The ports are that run's."
scene:
  type: table
  from: "services-acls, conntrack 1.4.8 and nft on r2 (pyite/frr), after Task 3"
tables:
  "r2: conntrack -L":
    columns: [proto, timer, state, original, reply]
    rows: []
  "r2: guard forward":
    columns: [rule, counter]
    rows:
      - ["eth2, established,related", accept]
      - ["eth2, counter drop", "packets 0"]
simulate:
  - caption: "pc1 fetches srv's web page. The SYN made the row; by the time conntrack -L runs, the connection has closed: TIME_WAIT, 115 s left, [ASSURED] because it was seen both ways."
    tables: {"r2: conntrack -L": {set: [[tcp, "115", "TIME_WAIT [ASSURED]", ".1.10:55626 → .2.10:80", ".2.10:80 → .1.10:55626"]]}}
    mark: {"r2: conntrack -L": {tcp: ok}}
  - caption: "pc1 sends UDP to srv port 9999, where nothing listens. A row is written. It stays [UNREPLIED] (no answer yet), with only 4 s left on its timer, because no UDP answer came back. The TCP row's timer has run down to 84."
    tables: {"r2: conntrack -L": {set: [[tcp, "84", "TIME_WAIT [ASSURED]", ".1.10:55626 → .2.10:80", ".2.10:80 → .1.10:55626"], [udp, "4", "[UNREPLIED]", ".1.10:33259 → .2.10:9999", ".2.10:9999 → .1.10:33259"]]}}
    mark: {"r2: conntrack -L": {udp: warn}}
  - caption: "srv tries to connect to pc1 port 22, then sends fake-ack's lone ACK. Neither is established, so both meet the drop rule, whose counter now reads 10 packets. No row appears for them: a dropped packet never gets its row confirmed."
    tables: {"r2: guard forward": {set: [["eth2, counter drop", "packets 10"]]}}
    mark: {"r2: guard forward": {"eth2, counter drop": bad}}
  - caption: "fake-ack reports 'no answer (dropped on the way)'. The table still holds only the two rows pc1 started."
```
<!-- /only -->
<!-- only: frr -->
```show
title: Four packets, four states
text: "Simulated. r2 sorts each packet against its connection table before the filter rules run."
tables:
  "r2: connections":
    columns: [connection, state of last packet]
    rows: []
simulate:
  - caption: "pc1's SYN to srv port 80 finds no row: state new. conntrack writes a row."
    send:
      - path: [pc1, r1, r2, srv]
        label: "SYN · new"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Dest port: "80", ct state: new}
        tag: [ct state]
    tables: {"r2: connections": {set: [["pc1:51000 → srv:80", new]]}}
  - caption: "srv's SYN+ACK matches the row in reverse: the connection has now been seen both ways, state established."
    send:
      - path: [srv, r2, r1, pc1]
        label: "SYN+ACK · established"
        color: "#c2255c"
        pdu: {proto: TCP SYN-ACK, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Source port: "80", ct state: established}
        tag: [ct state]
    tables: {"r2: connections": {set: [["pc1:51000 → srv:80", established]]}}
  - caption: "pc1 sends UDP to a srv port nothing listens on; srv answers with ICMP port unreachable. That ICMP isn't part of the UDP flow but is about it: state related."
    send:
      - {path: [pc1, r1, r2, srv], label: "UDP", color: "#e8590c"}
      - path: [srv, r2, r1, pc1]
        label: "ICMP unreachable · related"
        color: "#c2255c"
        at: 1.0
        pdu: {proto: ICMP Port Unreachable, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, ct state: related}
        tag: [ct state]
  - caption: "The crafted ACK matches no row. With loose pickup on, Linux calls it new, not invalid. What counts is that it isn't established."
    send:
      - path: [srv, r2]
        label: "lone ACK · new"
        color: "#c92a2a"
        pdu: {proto: TCP ACK, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Dest port: "22", ct state: new}
        tag: [ct state]
```
<!-- /only -->

On `r2`, the rule is: from the server room (`eth2`), forward only `established` or `related`
packets, and drop the rest.

<!-- only: srl -->
```show
title: The lone ACK meets a stateful filter
text: "Simulated. r2 looks up each packet from the server room in its connection table."
tables:
  "r2: connections":
    columns: [connection, state]
    rows:
      - ["pc1:55626 → srv:80", established]
simulate:
  - caption: "srv answers pc1's web request. The reply matches a row, so r2 forwards it."
    send:
      - {path: [srv, r2, r1, pc1], label: "HTTP reply", color: "#c2255c"}
  - caption: "srv sends the crafted ACK to pc1 port 22. There's no row for it, so it isn't established."
    send:
      - {from: srv, to: r2, label: "lone ACK", color: "#c92a2a", drop: "no connection"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: The lone ACK meets a stateful filter
text: "Simulated. r2 looks up each packet from the server room in its connection table."
tables:
  "r2: connections":
    columns: [connection, state]
    rows:
      - ["pc1:51000 → srv:80", established]
simulate:
  - caption: "srv answers pc1's web request. The reply matches a row, so r2 forwards it."
    send:
      - {path: [srv, r2, r1, pc1], label: "HTTP reply", color: "#c2255c"}
  - caption: "srv sends the crafted ACK to pc1 port 22. There's no row for it, so it isn't established."
    send:
      - {from: srv, to: r2, label: "lone ACK", color: "#c92a2a", drop: "no connection"}
```
<!-- /only -->

**Predict:** once r2 filters statefully, which of these change: the crafted ACK, srv's attempt to
connect, pc1's web page?

**Task 3.** On `r2`, add a stateful filter in a new table: in a forward chain, accept packets from
`eth2` that are `established` or `related`, then drop everything else from `eth2`.

```bash on:r2
nft add table inet guard
nft add chain inet guard forward '{ type filter hook forward priority filter; policy accept; }'
nft add rule inet guard forward iifname eth2 ct state established,related accept
nft add rule inet guard forward iifname eth2 counter drop
nft list table inet guard
```

```vendors
junos:
  cmd: |
    # SRX security policies are stateful by default: permit staff to servers,
    # and replies are allowed by the session table, with no rule for them
    show security flow session
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-security-flow-session.html
```

Run the attack again with this card active, then look at the drop counter and the table of
connections:

```show
title: The crafted ACK on the server-room link
text: "Live on r2 eth2. Run fake-ack on srv: the packet arrives here, and nothing goes further."
live:
  link: r2:eth2
  filter: tcp port 22
  label: lone ACK
```

```bash on:srv
fake-ack 192.168.1.10 22
```

```bash on:r2
nft list chain inet guard forward
conntrack -L
```

### What happened

The crafted ACK now dies at `r2`: `fake-ack` reports no answer, and the `counter drop` line counted
it. The web page still works, because the SYN from pc1 created a row (`new`), and everything srv
sent back matched it (`established`). `conntrack -L` shows those rows, with both directions of each
connection.

<!-- only: srl -->
```show
title: The same three packets through each kind of filter
text: "What this lab's two filters did with srv's three packets: from-servers on r1 (Task 2) and the guard table on r2 (Task 3)."
simplifies: "Three packets, one verdict each; the outputs behind them are the curl, bash /dev/tcp and fake-ack runs printed in Parts 2 and 3."
scene:
  type: table
  from: "services-acls, this README's runs of curl, bash /dev/tcp and fake-ack after Tasks 2 and 3"
tables:
  "stateless list (reads the flags)":
    columns: [packet, verdict]
    rows: []
  "stateful filter (asks conntrack)":
    columns: [packet, verdict]
    rows: []
simulate:
  - caption: "srv answers pc1's web request with a SYN+ACK. ACK is set, and the connection is in r2's table: both filters let it through, and the page loads."
    tables:
      "stateless list (reads the flags)": {set: [["reply SYN+ACK", "accept: ACK set"]]}
      "stateful filter (asks conntrack)": {set: [["reply SYN+ACK", "accept: established"]]}
    mark: {"stateless list (reads the flags)": {reply SYN+ACK: ok}, "stateful filter (asks conntrack)": {reply SYN+ACK: ok}}
  - caption: "srv tries to open its own connection to pc1: a bare SYN. No ACK, and no row: both filters drop it, and srv prints blocked."
    tables:
      "stateless list (reads the flags)": {set: [["new SYN", "drop: no ACK"]]}
      "stateful filter (asks conntrack)": {set: [["new SYN", "drop: new"]]}
    mark: {"stateless list (reads the flags)": {new SYN: ok}, "stateful filter (asks conntrack)": {new SYN: ok}}
  - caption: "fake-ack sends one packet with only ACK set. The flags look like a reply, so the stateless list lets it in. r2 has no row for it, so it's new, and the stateful filter drops it."
    tables:
      "stateless list (reads the flags)": {set: [["lone ACK", "accept: ACK set"]]}
      "stateful filter (asks conntrack)": {set: [["lone ACK", "drop: new, no row"]]}
    mark: {"stateless list (reads the flags)": {lone ACK: bad}, "stateful filter (asks conntrack)": {lone ACK: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: The same three packets through each kind of filter
text: "Simulated. A stateless list reads the flags; a stateful filter asks the connection table."
tables:
  "stateless (flags)":
    columns: [packet, verdict]
    rows: []
  "stateful (conntrack)":
    columns: [packet, verdict]
    rows: []
simulate:
  - caption: "srv answers pc1's web request: SYN+ACK. ACK is set, and the connection is in the table."
    send:
      - {path: [srv, r2, r1, pc1], label: "SYN+ACK", color: "#c2255c"}
    tables:
      "stateless (flags)": {set: [["reply SYN+ACK", "accept: ACK set"]]}
      "stateful (conntrack)": {set: [["reply SYN+ACK", "accept: established"]]}
  - caption: "srv tries to open its own connection: a bare SYN."
    send:
      - {path: [srv, r2], label: "SYN", color: "#c92a2a", drop: "both filters"}
    tables:
      "stateless (flags)": {set: [["reply SYN+ACK", "accept: ACK set"], ["new SYN", "drop: no ACK"]]}
      "stateful (conntrack)": {set: [["reply SYN+ACK", "accept: established"], ["new SYN", "drop: new"]]}
  - caption: "srv sends a crafted packet with only ACK set, belonging to no connection."
    send:
      - {path: [srv, r2], label: "lone ACK", color: "#c92a2a", drop: "stateful only"}
    tables:
      "stateless (flags)": {set: [["reply SYN+ACK", "accept: ACK set"], ["new SYN", "drop: no ACK"], ["lone ACK", "accept: ACK set"]]}
      "stateful (conntrack)": {set: [["reply SYN+ACK", "accept: established"], ["new SYN", "drop: new"], ["lone ACK", "drop: new, no row"]]}
```
<!-- /only -->

`r1`'s stateless list is still in place, so the UDP reply is still dropped there. On a real network
you'd keep the stateful filter and retire the guesswork: delete `from-servers` and UDP replies work.
Try it if you like, and run the UDP test again.

```show
title: The UDP answer, with memory instead of guesswork
text: "Simulated, with from-servers deleted on r1 and the stateful filter on r2."
tables:
  "r2: connections":
    columns: [connection, state]
    rows: []
simulate:
  - caption: "pc1's UDP question passes r2 and writes a row: pc1 port to srv port 53."
    send:
      - path: [pc1, r1, r2, srv]
        label: "UDP question"
        color: "#e8590c"
        pdu: {proto: UDP, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Dest port: "53", ct state: new}
        tag: [ct state]
    tables: {"r2: connections": {set: [["udp pc1 → srv:53", new]]}}
  - caption: "srv's answer enters r2 on eth2, matches the row in reverse, and is established. Accepted, with no rule about ports."
    send:
      - path: [srv, r2, r1, pc1]
        label: "UDP answer · established"
        color: "#2b8a3e"
        pdu: {proto: UDP, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Source port: "53", ct state: established}
        tag: [ct state]
    tables: {"r2: connections": {set: [["udp pc1 → srv:53", established]]}}
  - caption: "A UDP packet from srv with source port 53 that answers nothing finds no row and is dropped. Picking the port no longer helps."
    send:
      - {path: [srv, r2], label: "unasked UDP", color: "#c92a2a", drop: "not established"}
```

The trade-off is memory. A stateful filter must keep a row per connection, and an attacker who opens
millions of them can fill the table. That's why a stateful filter needs a table limit and a plan for when it fills.

<details class="deeper"><summary>Going deeper: which ICMP to let through</summary>

Dropping all ICMP looks safe and breaks things. Only ping (echo request, type 8, and echo reply,
type 0) is optional. The messages a network needs are errors:

| Type, code | Name | What breaks if you drop it |
|---|---|---|
| 3, 4 | destination unreachable, fragmentation needed | Path maximum transmission unit (MTU) Discovery: large TCP transfers hang while small ones work (`tshoot-mtu-blackholes`) |
| 3, other codes | destination unreachable | clients wait for a timeout instead of failing at once |
| 11, 0 | time exceeded in transit | `traceroute` shows only stars |

A stateful filter handles this neatly: an error about a connection you opened is `related`, so
"accept established, related" lets exactly the useful errors in and nothing else. A stateless list
has to permit ICMP types 3 and 11 from anywhere, which is possible because ICMP error messages can't themselves open a connection.

</details>

> **Think about it:** you have a stateful filter on `r2` and a stateless one on `r1`. If `r2` loses
> its connection table (a reboot), what happens to every open session through it?

```quiz
question: "On r2 the crafted ACK arrives from eth2. conntrack calls it new. Why is it dropped?"
choices:
  - text: "The accept rule takes only established or related packets; everything else from eth2 hits the drop"
    correct: true
    why: "A packet that matches no existing connection can't be established, whatever its flags say."
  - text: "Because Linux marks every lone ACK invalid"
    why: "With nf_conntrack_tcp_loose = 1 it's new, not invalid. A rule that dropped only invalid would let it through."
  - text: "Because r1's stateless list drops it first"
    why: "r1's list accepts it (ACK is set); r2 is what stops it now."
```

```quiz
question: "Why does pc1's web page still work through r2's stateful filter?"
choices:
  - text: "pc1's SYN, entering on eth1, wrote a row; everything srv sends back matches it and is established"
    correct: true
    why: "The filter only judges packets entering on eth2, and real replies always belong to a row."
  - text: "The filter has a rule accepting TCP port 80"
    why: "It names no ports at all; the connection table does the work."
  - text: "Web traffic isn't tracked by conntrack"
    why: "Every TCP connection through r2 gets a row; conntrack -L shows them."
```

```quiz
question: "What's the main cost of the stateful filter compared with the stateless list?"
choices:
  - text: "It keeps a row per connection, so memory can be exhausted by someone opening millions"
    correct: true
    why: "That's why core routers use fast stateless lists and firewalls with big tables sit at the edges."
  - text: "It can't filter UDP"
    why: "UDP is where it does better: answers match their row, with no guessing on ports."
  - text: "It must be rewritten whenever a new server is added"
    why: "The rule says 'established or related from eth2'; it names no servers."
```

## Implementation notes

<!-- only: srl -->
- **Default action.** An SR Linux ACL that matches nothing **accepts** the packet (the ACL guide).
  Cisco IOS filters end with an implicit deny. Always write the final drop on SR Linux.
- **Traffic to the router.** An input ACL on SR Linux also filters traffic addressed to the router
  itself: with `from-servers` applied, `r1` would drop a routing protocol on e1-2 too. SR Linux has
  a separate `cpm` filter (`show acl summary` lists it) for protecting the router's own control
  plane.
- **Counters.** SR Linux shows `Match Packets` per entry, but in the container datapath these stay
  at 0. On `r2`, nftables `counter` works, which is why the lab counts drops there.
<!-- /only -->
<!-- only: frr -->
- **Default action.** A packet that runs off the end of an nftables chain it jumped to returns to
  the base chain, whose `policy` decides; here it is `accept`. SR Linux ACLs also default to
  accept; Cisco IOS filters end with an implicit deny. Always write the final drop.
- **Traffic to the router.** A rule hooked at `forward` only sees packets *passing through* `r1`.
  Packets addressed to `r1` itself (a ping to `192.168.3.1`, a routing protocol, SSH to the
  router) go through the **input** hook instead, so `guest-in` never sees them. Protecting the
  router's own control plane is a separate chain at `hook input`, as SR Linux has a separate `cpm`
  filter and Cisco a control-plane policy.
- **Stateless on Linux.** Linux tracks connections whether or not you ask: nothing in `r1`'s rules
  consults that table, so they behave exactly like a stateless router ACL.
- **Counters.** `counter` on a rule counts the packets that matched it; `nft list` shows the
  numbers. A router ACL's per-entry counters do the same job.
<!-- /only -->
- **Linux state.** `nf_conntrack_tcp_loose` is 1 by default on Linux: conntrack can pick up a
  connection mid-stream. A lone ACK with no matching connection is classed `new` (checked on this
  lab: a `ct state new` counter on `r2` counts the `fake-ack` packet, a `ct state invalid` counter
  doesn't), never `established`, which is why the drop works.
<!-- only: srl -->
- **Flag expressions.** SR Linux's `tcp-flags` match takes a small logical expression over the
  flag names, `&` (and), `|` (or) and `!` (not): `ack|rst` is "ACK or RST set"; `syn&!ack` would be
  "an opening SYN". Cisco's `established` is the same as `ack|rst`.
- **Hardware model.** On SR Linux hardware, `acl-filter` entries are programmed into the chip's
  Ternary Content-Addressable Memory (TCAM); `show acl summary` lists the filters, and the platform's state data shows how much is used (Nokia, ACL guide). In this
  lab's container datapath there is no TCAM, and the per-entry counters stay at 0.
<!-- /only -->
<!-- only: frr -->
- **Flag expressions.** nftables matches flags with a mask: `tcp flags & (ack|rst) != 0` is "ACK
  or RST set", and `tcp flags & (syn|ack) == syn` is "an opening SYN". Cisco's `established` and
  SR Linux's `tcp-flags "ack|rst"` mean the same as the first.
- **Sets instead of long lists.** `tcp dport { 80, 443 } accept` is one rule and one lookup, where
  a router ACL needs two entries.
<!-- /only -->
- **Traffic** is single connections, pings and one crafted packet.

## Summary

- An ACL is a list of entries, each a match plus an action. The router reads it from the top and
  stops at the first entry that matches.
- A broad entry above a narrow one shadows it, so specific entries go first. You saw one "any TCP"
  entry reopen SSH to the guests.
<!-- only: srl -->
- Something must decide about a packet that matches nothing. Cisco IOS ends a list with an implicit
  deny, but SR Linux accepts by default, so you wrote the final drop entry yourself.
<!-- /only -->
<!-- only: frr -->
- Something must decide about a packet that matches nothing. The nftables chain here has the policy
  accept, and SR Linux accepts by default too, so you wrote the final drop entry yourself.
<!-- /only -->
- A list does nothing until it is applied to an interface in one direction. Filtering guests where
  they enter drops their packets early and leaves staff traffic alone.
- A stateless list can only ask whether a packet looks like a reply. Your crafted ACK passed it,
  and an honest UDP answer did not.
- A stateful filter asks the connection table. With "accept established and related, drop the rest"
  on r2, the crafted ACK died and the web page still loaded.
- The price of that memory is a table that can fill up, so a stateful filter needs a limit and a
  plan for when it is reached.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Access Control List (ACL) | A numbered list of entries, each a match plus an action | Entries, order and the default |
| First match | The first entry that matches decides, and the rest are never read | How an ACL decides |
| Shadowing | A broad entry above a narrow one keeps the narrow one from ever running | Entries, order and the default |
| Implicit deny | The invisible last rule of a Cisco IOS list, which drops what nothing matched | Entries, order and the default |
| Input and output direction | Input filters packets as they arrive on an interface, output as they leave | Entries, order and the default |
| Stateless filter | Judges each packet on its own headers, with no memory | Stateless versus stateful |
| Stateful filter | Accepts a returning packet only if it belongs to a connection in its table | Stateful filtering |
| Connection tracking (conntrack) | The table of connections that Linux sorts each packet against | Stateful filtering |
| Established and related | Part of a connection seen both ways; a new flow tied to an existing one | Stateful filtering |
| ACK scan | Probing with bare ACK packets to map hosts behind a stateless list | Part 2 — Where to filter, and the return-traffic problem |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check services-acls
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check services-acls-frr
```
<!-- /only -->

## Further consideration

1. An ACL with 3,000 entries is checked top to bottom. How do routers make that fast in hardware,
<!-- only: srl -->
   and what does "TCAM entries" (the switch chip's match table) in `show acl` suggest about the
   cost of each rule?
<!-- /only -->
<!-- only: frr -->
   and what does a "TCAM entry" (ternary content-addressable memory, the switch chip's match table)
   per rule suggest about the cost of each one? (nftables answers part of this in software with
   sets and maps: one lookup instead of a long list.)
<!-- /only -->
2. You must allow active-mode File Transfer Protocol (FTP), where the server opens a second
   connection back to the client. Why is that hard for a stateless list, and how does `related`
   help?
3. Where would you apply each of today's filters if the office had ten routers and three server
   rooms? What changes when you filter at the destination instead of the source?
4. A stateful filter is a table an attacker can fill. How would you notice it filling, and what
   would you do about it?

## Reference

- [RFC 9293 §3.1, §3.5 and §3.5.2](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5.2): the TCP header, its flags, the three-way handshake and reset generation for a closed port (Concepts, Parts 2 and 3)
<!-- only: srl -->
- [SR Linux 25.7 ACL guide: Access control lists](https://documentation.nokia.com/srlinux/25-7/books/acl-policy-based-routing/access-control-lists.html): entry order, default action accept, matching on ports and TCP flags (Parts 1 and 2)
<!-- /only -->
<!-- only: frr -->
- [nftables wiki: Simple rule management](https://wiki.nftables.org/wiki-nftables/index.php/Simple_rule_management): `add`, `insert`, handles and `delete` (Part 1)
- [nftables wiki: Configuring chains](https://wiki.nftables.org/wiki-nftables/index.php/Configuring_chains): base chains, hooks and the default policy (Parts 1 and 2)
<!-- /only -->
- [nftables wiki: Matching connection tracking stateful metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation): `ct state` new, established, related, invalid (Part 3)
- [conntrack(8)](https://manpages.debian.org/testing/conntrack/conntrack.8.en.html): listing the connection table (Part 3)
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): ICMP types and codes, including echo request (type 8) and echo reply (type 0) (Concepts, Part 3 fold)
- [RFC 1858](https://www.rfc-editor.org/rfc/rfc1858.html#section-4): fragment attacks on packet filters (Concepts)
- [RFC 4890 §4.4.1](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.4.1): ICMPv6 messages that must not be dropped on traffic to a firewall, including neighbor discovery (Concepts fold)
- [RFC 4987 §1 and §3.6](https://www.rfc-editor.org/rfc/rfc4987.html#section-1): state exhaustion by SYN flooding; SYN cookies (Concepts fold)
- [Linux nf_conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_tcp_loose` (default on), nf_conntrack_tcp_timeout_syn_sent (default 120 s), `nf_conntrack_max` (Concepts fold, Implementation notes)
- [Cisco IPv4 ACL guide, Catalyst 9500, release 17.17](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-17/configuration_guide/sec/b_1717_sec_9500_cg/configuring_ipv4_acls.html): the `established` keyword matches ACK or RST (Part 2)
- [Cisco, Access Control Lists and IP Fragments](https://www.cisco.com/c/en/us/support/docs/ip/generic-routing-encapsulation-gre/8014-acl-wp.html): how non-initial fragments meet entries with port fields (Concepts)
- Guido van Rooij, [Real Stateful TCP Packet Filtering in Ip-filter](https://www.usenix.org/conference/10th-usenix-security-symposium/real-stateful-tcp-packet-filtering-ip-filter), 10th Security Symposium, August 2001: sequence numbers and window sizes in a TCP state engine (Concepts fold)
- [Nmap reference guide, port scanning techniques](https://nmap.org/book/man-port-scanning-techniques.html): what an ACK scan reports (Part 2 fold)
- [Cisco, IPv6 Access Control Lists](https://www.cisco.com/en/US/docs/ios-xml/ios/sec_data_acl/configuration/15-2mt/ip6-acls.html): implicit permit rules for neighbor discovery and the implicit deny (Concepts fold)
- [RFC 4861 §3.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-3.1): Neighbor Discovery compared with ARP; ICMPv6 types 133–136 are in §4 (Concepts fold)
- [Linux nf_defrag_ipv4.c](https://cregit.linuxsources.org/code/4.13/net/ipv4/netfilter/nf_defrag_ipv4.c.html): the connection-tracking hook that reassembles IPv4 fragments (Concepts fold)
- [Wikipedia, Content-addressable memory](https://en.wikipedia.org/wiki/Content-addressable_memory): ternary matching with don't-care bits, searching the whole table in one lookup, first match returned (Concepts fold)
- [Cisco, TCAM Resource Issue Workarounds Explained](https://www.cisco.com/c/en/us/support/docs/switches/nexus-7000-series-switches/214384-tcam-resource-issue-workarounds-explaine.html): range operators use a logical operation unit or expand into several TCAM entries (Concepts fold)
- [Linux kernel ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): tcp_syncookies (Concepts fold)
<!-- only: srl -->
- [SR Linux data model, `srl_nokia-acl`](https://documentation.nokia.com/srlinux/24-7/books/data-model-reference/srl_nokia-acl_0.html): the `tcp-flags` expression with `&`, `|` and `!` (Part 2)
- [nft(8) manual](https://www.netfilter.org/projects/nftables/manpage.html): rules evaluated in order within a chain (Concepts fold)
<!-- /only -->
<!-- only: frr -->
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `tcp flags` matching and anonymous sets (Part 2)
<!-- /only -->
- Jeffrey C. Mogul, ["Simple and Flexible Datagram Access Controls for Unix-based Gateways"](https://ftp.mirrorservice.org/sites/www.bitsavers.org/pdf/dec/tech_reports/WRL-89-4.pdf), DEC Western Research Laboratory Research Report 89/4, March 1989: the "all or none" problem, rules read in order of appearance, the default reject (Introduction, Concepts)
