# Sharing addresses: NAT and PAT

## Introduction

**What NAT is.** Network Address Translation (NAT) lets machines with private Internet Protocol (IP)
addresses use a router's public one. As a packet leaves, the router rewrites its private source address, and with
Port Address Translation (PAT) its source port too, and writes the change down so the reply can be
rewritten back. Request for Comments (RFC) 3022 describes both kinds ([RFC 3022 §2](https://www.rfc-editor.org/rfc/rfc3022.html#section-2)). The problem
it solves is the one Part 1 shows first: a packet from a private RFC 1918 address can get out, but
its reply has nowhere to go, because Internet routers are expected to filter routes to those
addresses ([RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3)).

**Where it came from.** The idea was written down in May 1994, in RFC 1631, by Kjeld Egevang of Cray
Communications and Paul Francis of NTT. They judged that NAT "may be a good short term solution to
the address depletion and scaling problems", while new protocols with larger addresses were worked
out ([RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html)). The short-term fix stayed;
`services-primer` tells the rest of that story.

**Where it's used today.** NAT now runs at two levels. Office and home routers share one address,
as `edge` does in this lab, and providers can put thousands of customers behind one address with
Carrier-Grade NAT (CGN). In April 2012, RFC 6598 set aside a shared address block for the links
between those provider NATs and their customers' routers ([RFC 6598](https://www.rfc-editor.org/rfc/rfc6598.html)).
Part 4 shows what that scale costs when someone has to find out who used an address.

**Where this lab fits.** This is the first hands-on lab of the IP services and security module.
`services-primer` gave the ideas and `services-reading-netfilter-conntrack` the Linux machinery;
here you build the translations yourself. The next lab, `services-acls`, filters traffic with the
same connection-tracking table.

## Before you start

- `services-primer`: the ideas behind Network Address Translation, private addresses and the
  translation table.
- `routing-static`: you should be able to read a routing table and follow a packet hop by hop.
- From the Basics and TCP modules: Internet Protocol (IP) addresses and prefixes, ports, and how a
  Transmission Control Protocol (TCP) connection opens.

## Scenario

A small office has three machines on a private Local Area Network (LAN), one router called `edge`,
and one public address from its Internet Service Provider (ISP). Today nothing in the office can
reach the Internet. You'll turn on Port Address Translation (PAT) so everyone shares that address,
then let the Internet in to two machines on purpose: a server with its own public address, and one
web page forwarded through a port.

`edge` is an FRR router. FRR routes; the translating is done by the Linux kernel underneath it,
with nftables rules you type in `edge`'s shell. `web` runs a small "what is my address?" service on
port 8000, like the ones real websites offer: it answers with the source address and port it sees.

| Node | Role | Interfaces |
|---|---|---|
| `pc1`, `pc2` | office PCs | eth1 `192.168.1.10/24`, `192.168.1.11/24`, gateway `.1` |
| `srv` | office server | eth1 `192.168.1.20/24` |
| `sw1` | office switch (Linux bridge) | eth1 → edge, eth2–eth4 → pc1, pc2, srv |
| `edge` | the office router (FRR + nftables) | eth1 `192.168.1.1/24` (inside); eth2 `203.0.113.2/24` and `203.0.113.20/32` (outside); default route via isp |
| `isp` | the Internet (FRR) | eth1 `203.0.113.1/24` → edge; eth2 `198.51.100.1/24` → web |
| `web` | a server on the Internet | eth1 `198.51.100.10/24`; tcp/8000 "what is my address?", tcp/80 web page |

The ISP gave the office `203.0.113.2` for everyone and `203.0.113.20` for the server. Both are
already on `edge eth2`; nothing uses them yet.

## Concepts for this lab

This section teaches everything the tasks rely on. `services-reading-netfilter-conntrack` goes
deeper, and `services-primer` has the short version.

### A conversation has five names

A router that translates has to tell conversations apart. It does it with five values from each
packet, the **5-tuple**:

- the source Internet Protocol (IP) address and the destination address;
- the protocol: the Transmission Control Protocol (TCP) is `6`, the User Datagram Protocol (UDP)
  is `17`;
- the source port and the destination port.

Two packets with the same 5-tuple belong to the same conversation. A laptop opening a web page
picks a random **ephemeral** source port, from 32768–60999 by default on Linux ([kernel docs](https://docs.kernel.org/networking/ip-sysctl.html)). The server answers to
that port.

```figure
type: header
title: IPv4 header, with fields rewritten by NAT highlighted
note: "Layout from RFC 791."
fields:
  - {name: Version, short: Ver, bits: 4, value: 4, about: "IP version (4 for IPv4)"}
  - {name: Internet Header Length, short: IHL, bits: 4, about: "Header length in 32-bit words (5 = 20 bytes)"}
  - {name: Differentiated Services Code Point, short: DSCP, bits: 6, about: "Traffic class for quality of service (RFC 2474)"}
  - {name: Explicit Congestion Notification, short: ECN, bits: 2, about: "End-to-end congestion signal (RFC 3168)"}
  - {name: Total Length, bits: 16, about: "Entire packet size in bytes (header plus payload)"}
  - {name: Identification, bits: 16, about: "Groups fragments of the same datagram"}
  - {name: Reserved, short: R, bits: 1, value: 0, about: "Reserved bit, must be zero"}
  - {name: "Don't Fragment", short: DF, bits: 1, about: "Do not fragment this packet"}
  - {name: More Fragments, short: MF, bits: 1, about: "More fragments follow this one"}
  - {name: Fragment Offset, short: Frag Offset, bits: 13, about: "Position of this fragment in 8-byte units"}
  - {name: Time to Live, short: TTL, bits: 8, about: "Hop limit; decremented by each router"}
  - {name: Protocol, bits: 8, value: 6, about: "Upper-layer protocol (6 = TCP, 17 = UDP)"}
  - {name: Header Checksum, bits: 16, highlight: true, about: "Checksum over the IPv4 header; recalculated after NAT"}
  - {name: Source IP Address, bits: 32, highlight: true, about: "Sender's IPv4 address; rewritten by source NAT and PAT"}
  - {name: Destination IP Address, bits: 32, highlight: true, about: "Receiver's IPv4 address; rewritten by destination NAT"}
```

```figure
type: header
title: TCP header, with fields rewritten by NAT highlighted
note: "Layout from RFC 9293."
fields:
  - {name: Source Port, bits: 16, highlight: true, about: "Sender's port; rewritten by PAT when needed"}
  - {name: Destination Port, bits: 16, highlight: true, about: "Receiver's port; rewritten by port forwarding"}
  - {name: Sequence Number, bits: 32, about: "Position of the first payload byte in the stream"}
  - {name: Acknowledgment Number, short: Ack Number, bits: 32, about: "Next sequence number expected from the peer"}
  - {name: Data Offset, short: Off, bits: 4, about: "TCP header length in 32-bit words (minimum 5 = 20 bytes)"}
  - {name: Reserved, short: Res, bits: 4, value: 0, about: "Reserved for future use, must be zero"}
  - {name: Congestion Window Reduced, short: CWR, bits: 1, about: "Congestion window reduced"}
  - {name: ECN-Echo, short: ECE, bits: 1, about: "Explicit congestion notification echo"}
  - {name: Urgent, short: URG, bits: 1, about: "Urgent pointer field is significant"}
  - {name: Acknowledgment, short: ACK, bits: 1, about: "Acknowledgment number field is significant"}
  - {name: Push, short: PSH, bits: 1, about: "Push buffered data to the application"}
  - {name: Reset, short: RST, bits: 1, about: "Reset the connection"}
  - {name: Synchronize, short: SYN, bits: 1, about: "Synchronize sequence numbers"}
  - {name: Finish, short: FIN, bits: 1, about: "No more data from sender"}
  - {name: Window, bits: 16, about: "Receive buffer space available, in bytes"}
  - {name: Checksum, bits: 16, highlight: true, about: "Covers TCP header, payload and IP pseudo-header; recalculated after NAT"}
  - {name: Urgent Pointer, bits: 16, about: "Offset to urgent data when URG is set"}
```

When Network Address Translation (NAT) rewrites an address or a port, it also fixes the
**checksums**. The IPv4 header checksum covers the header. The TCP and UDP checksums cover a
"pseudo-header" that includes both addresses. So changing an address changes both sums. The kernel
recalculates them and you never see it. A box that forgot would produce packets every receiver
throws away.

### Five kinds of translation

| Kind | Rewrites | Who starts the conversation | In this lab |
|---|---|---|---|
| Source NAT (SNAT) | the source address, as packets leave | inside | Task 1 |
| PAT, also Network Address Port Translation (NAPT), Request for Comments (RFC) 3022 §2.2 | the source address, and the port when it must | inside | Task 1 |
| Destination NAT (DNAT) | the destination address, as packets arrive | outside | Task 2 |
| Static NAT | both, one address for one address, always | either side | Task 2 |
| Port forward | the destination address and port, for one port only | outside | Task 3 |

Every kind writes the reverse rewrite for the reply automatically. You only ever write the rule
for the direction the conversation starts in.

<details class="deeper"><summary>Going deeper: Cisco's four address names, and masquerade versus snat</summary>

Cisco documentation, and many exam questions, name every address from the router's point of view
with two words: **inside** or **outside** (which side the host is on) and **local** or **global**
(how the address looks on the inside or the outside network). In this lab, after Task 1:

| Cisco term | Meaning | Value for pc1 → web |
|---|---|---|
| inside local | the inside host's real address | `192.168.1.10` |
| inside global | the inside host as the Internet sees it | `203.0.113.2` |
| outside global | the outside host's real address | `198.51.100.10` |
| outside local | the outside host as the inside sees it (differs only with outside NAT) | `198.51.100.10` |

`show ip nat translations` on Cisco prints exactly these four columns.

nftables has two source-NAT verbs. `snat to 203.0.113.2` names the address. `masquerade` uses
whatever address the egress interface has at that moment. That suits a home router whose ISP hands
out a new address by the Dynamic Host Configuration Protocol (DHCP). The difference matters on
failure. When an interface goes down, the kernel looks for every masquerade row that used it and forgets it ([nf_nat_masquerade.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/nf_nat_masquerade.c)). `snat` rows are left to time out.

</details>

### Where in the router it happens

Linux lets rules hook into five points of a packet's path, the **netfilter hooks**. A packet
arriving on an interface meets **prerouting** first, then the routing decision. If it's for the
router itself it goes to **input**; if it's passing through it goes to **forward**, then
**postrouting**, then out. Packets the router makes itself start at **output**.

```mermaid
flowchart LR
  IN["packet in"] --> PRE["prerouting<br/>(DNAT here)"]
  PRE --> RD{"routing<br/>decision"}
  RD -- "for edge itself" --> INP["input"]
  RD -- "passing through" --> FWD["forward<br/>(filters here)"]
  FWD --> POST["postrouting<br/>(SNAT here)"]
  OUTP["output<br/>(edge's own packets)"] --> POST
  POST --> OUT["packet out"]
```

DNAT has to be in prerouting because the new destination decides the route. SNAT waits for
postrouting. Only then does the router know which interface the packet leaves by, which is what
`oifname eth2` tests.

In nftables you make a **table**, a named box for your rules. Then you make **chains** in it. Each
chain is attached to one hook, with a type (`nat`) and a **priority** (`dstnat`, `srcnat`). The
priority orders it against other chains on the same hook.

### The translation table: conntrack

The rules decide; **connection tracking** (conntrack) remembers. The first packet of a new
conversation is looked up, finds no row, and runs through the NAT chains. Whatever they decide is
written into a new conntrack row. Every later packet, in either direction, is translated from the
row without reading the rules again. Part 2 walks through this on `edge`.

Each row stores the conversation twice:

- the **original** tuple, as the first packet looked;
- the **reply** tuple, what the router expects back.

If the reply tuple doesn't simply mirror the original, a translation is in place. Here is a row
from this lab before Task 1, and one after:

```text
tcp 6 102 SYN_SENT src=192.168.1.10 dst=198.51.100.10 sport=36548 dport=8000 [UNREPLIED] src=198.51.100.10 dst=192.168.1.10 sport=8000 dport=36548 mark=0 use=1
tcp 6 111 TIME_WAIT src=192.168.1.10 dst=198.51.100.10 sport=40000 dport=8000 src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=40000 [ASSURED] mark=0 use=1
```

| Field | Meaning |
|---|---|
| `tcp 6` | the protocol, by name and number |
| `102`, `111` | seconds until the row is deleted if nothing more is seen |
| `SYN_SENT`, `TIME_WAIT` | the TCP state conntrack has followed: the first saw only a synchronize (SYN) packet, the second a whole connection, now closed |
| first `src= dst= sport= dport=` | the original tuple |
| second `src= dst= sport= dport=` | the reply tuple: in the second row `dst=203.0.113.2`, so replies are translated back |
| `[UNREPLIED]` | nothing has come back yet. In the first row the reply tuple is the plain mirror, `dst=192.168.1.10`: no NAT, and no reply ever arrived |
| `[ASSURED]` | traffic was seen both ways |
| `mark=0 use=1` | a tag rules can set (unused here) and a reference count |

Rows age out on timers. On this kernel:

| Row | Timer |
|---|---|
| UDP, seen one way | 30 seconds |
| UDP, seen both ways | 120 seconds |
| TCP, established | 432,000 seconds (five days) |

A row that expires while the conversation is still alive breaks it: the next packet from outside
finds nothing.

### Why the outside can't get in

A PAT row only exists after someone inside sends the first packet. A connection that starts
outside arrives addressed to `edge`'s own public address. It finds no row and no DNAT rule, so
nothing tells `edge` which inside host it's for. Part 3 lets you see where it ends up.

Opening a door means writing a DNAT rule ahead of time. Static NAT opens every port of one address;
a port forward opens one port.

## Part 1 — Why private addresses need translating

### The problem

IP version 4 has about four billion addresses, and there are far more devices than that. RFC 1918
set aside three blocks, such as `192.168.0.0/16`, that anyone may use inside their own network. The
catch: because everyone uses them, Internet routers are expected to filter routes to them ([RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3)). A packet from `192.168.1.10` can get *out*, but the reply has
nowhere to go.

See it for yourself first:

```bash on:pc1
curl -s -m 3 http://198.51.100.10:8000/; echo "exit code $?"
```

```on:isp
show ip route 192.168.1.10
```

`isp` has no route to the office LAN, and it never will: ISPs are expected to filter private addresses at
their borders. The request reached `web`; the reply died at `isp`.

```show
title: Out works, back doesn't
text: "Simulated, before Task 1. The request leaves with its private source address; the reply has nowhere to go."
simulate:
  - caption: "pc1 opens a connection to web. Its source address is 192.168.1.10, a private RFC 1918 address. edge routes it untouched."
    send:
      - path: [pc1, sw1, edge, isp, web]
        label: "SYN · src 192.168.1.10"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 192.168.1.10, Destination IP: 198.51.100.10, Source port: "36548", Dest port: "8000"}
        tag: [Source IP, Destination IP]
  - caption: "web answers. The reply's destination address is 192.168.1.10, so it goes back to its default router, isp."
    send:
      - path: [web, isp]
        label: "SYN-ACK · dst 192.168.1.10"
        color: "#c2255c"
        pdu: {proto: TCP SYN-ACK, Source IP: 198.51.100.10, Destination IP: 192.168.1.10, Source port: "8000", Dest port: "36548"}
        tag: [Destination IP]
  - caption: "isp has no route to 192.168.1.0/24 (no Internet router does), so it drops the reply. pc1's curl times out."
    send:
      - {path: [isp, edge], label: "no route", color: "#c92a2a", drop: "no route to 192.168.1.10"}
```

### The fix: borrow the router's address

**NAT** rewrites the private source address to a public one as each packet leaves, and writes down
what it did. **PAT** (NAPT in RFC 3022 §2.2) also rewrites the source port when it must, so a whole
office can share one address.

NAT was proposed in 1994 as a short-term answer to the shortage of addresses (see Introduction).

```mermaid
sequenceDiagram
  participant P as pc1
  participant E as edge
  participant W as web
  P->>E: from 192.168.1.10:51000
  Note over E: rewrite source, write a row
  E->>W: from 203.0.113.2:51000
  W->>E: to 203.0.113.2:51000
  Note over E: look up the row, rewrite back
  E->>P: to 192.168.1.10:51000
```

On Linux, NAT rules live in a **chain** hooked to a point in the packet's path. Source NAT belongs
at **postrouting**, after the routing decision, when the router knows the packet leaves by the
outside interface. The rule says: from the office LAN, out of `eth2`, change the source to
`203.0.113.2`.

```show
title: One request through PAT
text: "Simulated. The source address changes at edge on the way out, and changes back on the way in."
simulate:
  - caption: pc1 sends its request with its own private source address and port. It reaches edge on the ingress interface eth1.
    send: [{path: [pc1, sw1, edge], label: "src 192.168.1.10", color: "#e8590c", pdu: {proto: TCP SYN, Source IP: "192.168.1.10", Source port: "51000", Destination IP: "198.51.100.10", Dst port: "8000"}, tag: [Source IP, Source port]}]
  - caption: Routing picks egress interface eth2. In postrouting the rule matches, so edge rewrites the source to its outside address 203.0.113.2, keeps the port, and writes a row in its table.
    send: [{path: [edge, isp, web], label: "src 203.0.113.2", color: "#e8590c", pdu: {proto: TCP SYN, Source IP: "203.0.113.2", Source port: "51000", Destination IP: "198.51.100.10", Dst port: "8000"}, new: [Source IP], tag: [Source IP, Source port]}]
  - caption: web answers the address it saw, 203.0.113.2. It never learns that pc1 exists.
    send: [{path: [web, isp, edge], label: "dst 203.0.113.2", color: "#c2255c", pdu: {proto: TCP SYN-ACK, Source IP: "198.51.100.10", Destination IP: "203.0.113.2", Dst port: "51000"}, tag: [Destination IP, Dst port]}]
  - caption: edge finds the row for 203.0.113.2 port 51000, rewrites the destination back to 192.168.1.10, and delivers the reply to pc1.
    send: [{path: [edge, sw1, pc1], label: "dst 192.168.1.10", color: "#c2255c", pdu: {proto: TCP SYN-ACK, Source IP: "198.51.100.10", Destination IP: "192.168.1.10", Dst port: "51000"}, new: [Destination IP], tag: [Destination IP, Dst port]}]
```

**Predict:** once the rule is in, which source address will `web` report for `pc1`? And for `pc2`,
which you won't mention in the rule by name?

**Task 1.** On `edge`, create a table and a source-NAT chain, and translate everything from
`192.168.1.0/24` leaving by `eth2` to `203.0.113.2`.

```bash on:edge
nft add table ip edge
nft add chain ip edge postrouting '{ type nat hook postrouting priority srcnat; }'
nft add rule ip edge postrouting oifname eth2 ip saddr 192.168.1.0/24 snat to 203.0.113.2
nft list table ip edge
```

```vendors
ios-xe:
  cmd: |
    access-list 1 permit 192.168.1.0 0.0.0.255
    ip nat inside source list 1 interface GigabitEthernet0/0/1 overload
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iadnat-addr-consv-xe.html
junos:
  cmd: |
    set security nat source rule-set office from zone trust
    set security nat source rule-set office to zone untrust
    set security nat source rule-set office rule pat match source-address 192.168.1.0/24
    set security nat source rule-set office rule pat then source-nat interface
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/nat/nat.pdf
```

```show
title: The translated request on the outside link
text: "Live on edge eth2, the outside link. Run the curl below: every packet here carries 203.0.113.2, never 192.168.1.x."
live:
  link: edge:eth2
  filter: tcp port 8000
```

Now ask `web` again, from both PCs (or run **pc1 asks web: what is my address?** and **pc2 asks
web: what is my address?** in **Tests**):

```bash on:pc1
curl -s -m 3 http://198.51.100.10:8000/
```

```bash on:pc2
curl -s -m 3 http://198.51.100.10:8000/
```

### What happened

Both PCs now report `you are 203.0.113.2`, each with its own port. Your rule matched on the whole
`/24`, so it covers every machine on the LAN, present and future. `isp` still has no route to
`192.168.1.0/24`, and doesn't need one: every packet it sees from the office comes from
`203.0.113.2`, which is on its own link.

Look at the ports: the number `web` reports is usually the port the PC chose itself. Linux keeps the
inside port when it's free on the outside address, which RFC 4787 §4.2.1 calls **port
preservation**. It rewrites the port only when it has to, and Part 2 shows when.

```show
title: The two header fields edge rewrites
text: "Simulated, after Task 1. Watch the source address change at edge's egress interface eth2, and the destination change back on the reply."
tables:
  "edge: conntrack":
    columns: [original, reply expected]
    rows: []
simulate:
  - caption: "pc1 sends its SYN with its own address and a port it picked. It arrives on edge's ingress interface eth1."
    send:
      - path: [pc1, sw1, edge]
        label: "src 192.168.1.10:40000"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 192.168.1.10, Destination IP: 198.51.100.10, Source port: "40000", Dest port: "8000"}
        tag: [Source IP, Source port]
  - caption: "Routing picks eth2. In postrouting the rule matches (192.168.1.0/24, egress eth2): the source becomes 203.0.113.2. Port 40000 is free, so it stays. edge writes the row."
    send:
      - path: [edge, isp, web]
        label: "src 203.0.113.2:40000"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 203.0.113.2, Destination IP: 198.51.100.10, Source port: "40000", Dest port: "8000"}
        new: [Source IP]
        tag: [Source IP, Source port]
    tables: {"edge: conntrack": {set: [["192.168.1.10:40000 → 198.51.100.10:8000", "198.51.100.10:8000 → 203.0.113.2:40000"]]}}
  - caption: "web replies to the only address it has seen, 203.0.113.2. isp has a route for that: it's on isp's own link."
    send:
      - path: [web, isp, edge]
        label: "dst 203.0.113.2:40000"
        color: "#c2255c"
        pdu: {proto: TCP SYN-ACK, Source IP: 198.51.100.10, Destination IP: 203.0.113.2, Source port: "8000", Dest port: "40000"}
        tag: [Destination IP, Dest port]
  - caption: "The reply matches the row's reply view, so edge rewrites the destination back to 192.168.1.10 and sends it out eth1. pc1 never knows."
    send:
      - path: [edge, sw1, pc1]
        label: "dst 192.168.1.10:40000"
        color: "#c2255c"
        pdu: {proto: TCP SYN-ACK, Source IP: 198.51.100.10, Destination IP: 192.168.1.10, Source port: "8000", Dest port: "40000"}
        new: [Destination IP]
        tag: [Destination IP, Dest port]
```

> **Think about it:** the rule names `eth2`, not an address on the far side. What would happen to
> traffic between two office PCs if the rule had no `oifname`?

<details class="deeper"><summary>Going deeper: what NAT does to pings and ICMP errors</summary>

A ping has no ports, so conntrack uses the Internet Control Message Protocol (ICMP) echo
**identifier**, a 16-bit field the sender picks, in their place. If two PCs ping the same server with
the same identifier, edge rewrites one identifier exactly as it would rewrite a port. A ping row
lives 30 seconds.

ICMP *errors* are harder. A "fragmentation needed" or "port unreachable" message carries a copy of
the IP header and first 8 bytes of the packet that caused it. When such an error comes back for a
translated connection, edge must rewrite the outer destination address *and* the inner, quoted
source address and port, or pc1 won't recognize the error as being about its own packet. Linux
does both, through the `related` lookup. Path maximum transmission unit (MTU) discovery through NAT
depends on it (`tshoot-mtu-blackholes`).

</details>

```quiz
question: "Before Task 1, pc1's curl to web timed out. Where did the conversation actually break?"
choices:
  - text: "At isp, on the reply: it has no route to 192.168.1.10"
    correct: true
    why: "The request carried a private source address and still reached web. Only the reply, addressed to 192.168.1.10, had nowhere to go."
  - text: "At edge, on the request: routers refuse to forward private source addresses"
    why: "edge forwarded it fine. Routers choose the egress interface by destination address, and 198.51.100.10 has a route."
  - text: "At web: servers ignore requests from private addresses"
    why: "web answered. It has no idea the address is private; it just replies to the source address it was given."
```

```quiz
question: "Why does the source-NAT rule live in postrouting and not prerouting?"
choices:
  - text: "Only after the routing decision does edge know the egress interface, which the rule tests with oifname eth2"
    correct: true
    why: "The rule should translate only traffic leaving towards the Internet. That fact exists only once the route is chosen."
  - text: "Prerouting is only for packets addressed to edge itself"
    why: "Prerouting sees every arriving packet, for edge or passing through. That's the input hook's job, after routing."
  - text: "The order doesn't matter; postrouting is just a convention"
    why: "It matters: changing the source before routing gains nothing, and the egress interface would be unknown there."
```

```quiz
question: "Your rule names 192.168.1.0/24, not pc2. Which source address does web see for pc2?"
choices:
  - text: "203.0.113.2, because pc2's address 192.168.1.11 is inside the /24 the rule matches"
    correct: true
    why: "A prefix match covers every host in it, present and future. That's why one rule serves a whole office."
  - text: "192.168.1.11, because pc2 isn't named in the rule"
    why: "Rules match on prefixes. pc2 doesn't need to be listed; its address falls in 192.168.1.0/24."
  - text: "A second public address, because two PCs can't share one"
    why: "Sharing one address is exactly what PAT does; the ports keep the conversations apart."
```

## Part 2 — The translation table

### Where the router writes things down

A rule only says what to do. The memory lives in the kernel's **connection tracking** table,
conntrack for short: one row per conversation. Each row holds two views of the same connection:
the **original** direction, as the inside host sent it, and the **reply** direction, as the
outside world will answer. A reply that matches the second view is rewritten back to the first.

Here is one row from `edge` (yours will have other ports):

```text
tcp 6 117 TIME_WAIT src=192.168.1.10 dst=198.51.100.10 sport=50526 dport=8000
                     src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=50526 [ASSURED] mark=0 use=1
```

Read it left to right: the protocol, seconds left before the row is forgotten (`117`), the state of
the TCP connection, then the two views. In the reply view, `dst=203.0.113.2` is the translation:
replies to that address and port go back to `192.168.1.10:50526`. `[ASSURED]` means traffic was
seen both ways.

An important detail: the nftables NAT rules run only for the **first** packet of a connection.
Every later packet is translated from the row, without reading the rules again. That's why changing
a NAT rule doesn't affect connections that are already open.

```show
title: Rules for the first packet, the row for the rest
text: "Simulated. Only a connection's first packet reads the NAT chain; every later packet, both ways, uses the conntrack row."
tables:
  "edge: conntrack":
    columns: [connection, translated source, rules read]
    rows: []
simulate:
  - caption: "pc1's first packet (the SYN) finds no row. edge reads the postrouting chain, applies snat, and writes a row."
    send:
      - path: [pc1, sw1, edge, isp, web]
        label: "SYN (new)"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 192.168.1.10, Source port: "50526", conntrack: no row → read rules}
        tag: [conntrack]
    tables: {"edge: conntrack": {set: [["192.168.1.10:50526 → web:8000", "203.0.113.2:50526", "once"]]}}
  - caption: "Every later packet of that connection matches the row: edge translates it without looking at the rules again."
    send:
      - path: [pc1, sw1, edge, isp, web]
        label: "ACK, GET (row)"
        color: "#e8590c"
        pdu: {proto: TCP ACK, Source IP: 192.168.1.10, Source port: "50526", conntrack: row found}
        tag: [conntrack]
      - path: [web, isp, edge, sw1, pc1]
        label: "reply (row)"
        color: "#c2255c"
        at: 0.8
  - caption: "Now you delete the NAT rule. The open connection carries on with its old translation: its row is still there. Only new connections feel the change."
    send:
      - path: [pc1, sw1, edge, isp, web]
        label: "still 203.0.113.2"
        color: "#e8590c"
    tables: {"edge: conntrack": {set: [["192.168.1.10:50526 → web:8000", "203.0.113.2:50526", "no, row kept"]]}}
```

```show
title: edge's NAT rule and the row it wrote
text: "The postrouting rule from Task 1, then the conntrack row pc1's request left behind."
simplifies: "One rule and one row; the row's mark= and use= fields are left out, and the addresses are shortened in the reply column."
scene:
  type: table
  from: "services-nat, nft and conntrack 1.4.8 on edge (pyite/frr), curl on pc1"
  refs: {"edge: conntrack -L -p tcp": {made by: "edge: postrouting"}}
tables:
  "edge: postrouting":
    columns: [handle, matches, action]
    rows:
      - ["handle 2", "oifname eth2, 192.168.1.0/24", "snat to 203.0.113.2"]
  "edge: conntrack -L -p tcp":
    columns: [state, original, reply, made by]
    rows: []
simulate:
  - caption: "After Task 1, postrouting holds one rule. It runs only when a connection's first packet finds no row."
    mark: {"edge: postrouting": {"handle 2": info}}
  - caption: "pc1 asks web which address it sees: 'you are 203.0.113.2 port 36956'. The SYN read the rule once, and conntrack wrote a row."
    tables: {"edge: conntrack -L -p tcp": {set: [["TIME_WAIT [ASSURED]", "192.168.1.10:36956 → :8000", "web:8000 → 203.0.113.2:36956", "handle 2"]]}}
    mark: {"edge: conntrack -L -p tcp": {"TIME_WAIT [ASSURED]": {reply: ok}}}
  - caption: "The reply view is the translation: answers to 203.0.113.2:36956 go back to 192.168.1.10. Every later packet used this row, not the rule. TIME_WAIT: the connection had already closed."
```

List the rows yourself (or run **edge's translation table** in **Tests**):

```bash on:edge
conntrack -L -p tcp
```

```vendors
ios-xe:
  cmd: show ip nat translations
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iadnat-addr-consv-xe.html
junos:
  cmd: show security nat source summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/nat/nat.pdf
```

### What if two PCs pick the same port?

Port preservation works until two inside hosts choose the same source port to the same server.
Then both would leave as `203.0.113.2:40000`, and the replies would be identical. The router
must pick another port for the second one.

```show
title: Two PCs, one public address, the same source port
text: "Simulated. pc1 keeps port 40000 on the outside; pc2's connection needs a different one."
tables:
  "edge: translations":
    columns: [inside, outside]
    rows: []
simulate:
  - caption: "pc1 connects to web from port 40000. That port is free on 203.0.113.2, so edge keeps it."
    send:
      - {path: [pc1, sw1, edge, isp, web], label: "from :40000", color: "#e8590c"}
    tables: {"edge: translations": {set: [["192.168.1.10:40000", "203.0.113.2:40000"]]}}
  - caption: "pc2 also connects to web from port 40000. The same outside address and port to the same server would make the replies ambiguous."
    send:
      - {path: [pc2, sw1, edge], label: "from :40000", color: "#e8590c"}
  - caption: "So edge chooses another outside port for pc2, and writes a second row. What port? Run it and see."
    send:
      - {path: [edge, isp, web], label: "from :?", color: "#e8590c"}
    tables: {"edge: translations": {set: [["192.168.1.11:40000", "203.0.113.2:?"]]}}
```

```show
title: Two rows for source port 40000
text: "conntrack -L -p tcp --orig-port-src 40000 on edge, after pc1 and then pc2 used port 40000."
simplifies: "Each row trimmed to the inside source and the reply view's port; both rows are in TIME_WAIT [ASSURED]."
scene:
  type: table
  from: "services-nat, conntrack 1.4.8 on edge (pyite/frr), curl --local-port 40000 on pc1 and pc2"
tables:
  "edge: rows with source port 40000":
    columns: [inside source, outside source, web said]
    rows: []
simulate:
  - caption: "pc1 connects from port 40000. 203.0.113.2:40000 to web is free, so edge keeps the port."
    tables: {"edge: rows with source port 40000": {set: [["192.168.1.10:40000", "203.0.113.2:40000", "you are 203.0.113.2 port 40000"]]}}
    mark: {"edge: rows with source port 40000": {"192.168.1.10:40000": ok}}
  - caption: "pc2 connects from port 40000 too. Keeping it would give the same reply tuple as pc1's row, so edge picked a free port at random: 38367."
    tables: {"edge: rows with source port 40000": {set: [["192.168.1.11:40000", "203.0.113.2:38367", "you are 203.0.113.2 port 38367"]]}}
    mark: {"edge: rows with source port 40000": {"192.168.1.11:40000": {outside source: warn}}}
```

**Predict:** which port will `web` report for each PC?

Run **pc1 and pc2 both use source port 40000** and then **pc2 also uses source port 40000** in
**Tests**, or:

```bash on:pc1
curl -s -m 3 --local-port 40000 http://198.51.100.10:8000/
```

```bash on:pc2
curl -s -m 3 --local-port 40000 http://198.51.100.10:8000/
```

Then look at the table, filtered to the two connections:

```bash on:edge
conntrack -L -p tcp --orig-port-src 40000
```

### What happened

`pc1` kept `40000`. `pc2` got a different, random port, and its row shows it in the reply view:
`dst=203.0.113.2 … dport=<new port>`. One outside address has about 64,000 ports per protocol, per
server, which is how one address can serve a large office. RFC 4787 §4.2.1 (REQ-3) forbids the shortcut
of giving both the same port ("port overloading"), because the router could no longer tell their
replies apart.

### Rows don't last forever

A row is deleted after a quiet period, so the table doesn't fill up. Linux forgets an idle UDP row
after 30 seconds (120 once it has seen traffic both ways). It forgets an established TCP row after
five days:

```bash on:edge
sysctl net.netfilter.nf_conntrack_udp_timeout net.netfilter.nf_conntrack_tcp_timeout_established
```

When a row expires, the next reply from outside finds nothing and is dropped. A chat app or a Voice over IP (VoIP) phone behind NAT can prevent that with small **keepalives**:
an outbound packet refreshes the row's timer ([RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3)).

```show
title: A row that expired
text: "Simulated, with the timer from this lab's run (sysctl and conntrack -L on edge). A UDP conversation goes quiet for longer than its timeout; the next packet from outside finds no row."
simplifies: "The row is named by pc1's address and port only; its timer is the one-way UDP timeout this lab's edge printed (nf_conntrack_udp_timeout = 30)."
tables:
  "edge: conntrack":
    columns: [connection, timeout left]
    rows: []
simulate:
  - caption: "An app on pc1 sends a UDP packet to web port 5060, and nothing answers. The row is written as [UNREPLIED] (seen one way only), so its timer is 30 seconds."
    send:
      - path: [pc1, sw1, edge, isp, web]
        label: "UDP src 192.168.1.10:5060"
        color: "#e8590c"
        pdu: {proto: UDP, Source IP: 192.168.1.10, Source port: "5060", Destination IP: 198.51.100.10}
    tables: {"edge: conntrack": {set: [["udp 192.168.1.10:5060 → web", "30 s"]]}}
  - caption: "Nothing is sent for half a minute. The timer runs out and the kernel deletes the row."
    tables: {"edge: conntrack": {del: ["udp 192.168.1.10:5060 → web"]}}
  - caption: "web now sends something (an incoming call, say). edge has no row for destination 203.0.113.2:5060, so the packet goes nowhere. A keepalive from pc1, sent more often than the timer runs out, would have kept the row."
    send:
      - {path: [web, isp, edge], label: "UDP dst 203.0.113.2:5060", color: "#c92a2a", drop: "no conntrack row"}
```

```show
title: A one-way UDP row counts down
text: "pc1 sends one UDP packet to web port 5060 and nothing answers. edge's conntrack -L -p udp, sampled over a minute."
simplifies: "One row, read four times; the sample times are when each read ran. The row's tuples are left out."
scene:
  type: lanes
  from: "services-nat, conntrack 1.4.8 on edge (pyite/frr), nc -u on pc1"
  lanes: [{row: "udp :5060 row"}]
  slots: [{a: "18:56:43"}, {b: "18:56:58"}, {c: "18:57:12"}, {d: "18:57:25"}]
simulate:
  - caption: "The row is [UNREPLIED]: seen one way only, so it gets nf_conntrack_udp_timeout, 30 s. A few seconds later 26 are left."
    pins: {now: a}
    mark: {row.a: {text: 26 s left, tone: ok}}
  - caption: "No packet came back, so nothing resets the timer. 15 seconds later: 11 s left."
    pins: {now: b}
    mark: {row.b: {text: 11 s left, tone: warn}}
  - caption: "The timer ran out, and the kernel deleted the row: 0 flow entries."
    pins: {now: c}
    mark: {row.c: {text: gone, tone: bad}}
  - caption: "A packet from web to 203.0.113.2:5060 now would find no row, so edge wouldn't know it's for pc1."
    pins: {now: d}
    mark: {row.d: {text: 0 entries, tone: bad}}
```

<details class="deeper"><summary>Going deeper: what the RFCs ask of a NAT</summary>

RFC 4787 (UDP) and RFC 5382 (TCP) are the "behavioral requirements" every NAT should meet so
applications can work through it. Two that matter here: a UDP mapping must last at least two
minutes (RFC 4787 REQ-5), and an established TCP mapping at least 2 hours and 4 minutes (RFC 5382
REQ-5).

RFC 4787 also asks for **endpoint-independent mapping** (REQ-1): one inside address and
port keeps the same outside port whoever it talks to. Without it, applications that must discover their outside address are "forced to use a UDP relay". Linux
doesn't promise that; it chooses per connection and only keeps the port when it can.

**Hairpinning** is the other requirement people meet in practice (RFC 4787 REQ-9). An office PC
browses to the server's *public* address, `203.0.113.20`. edge's DNAT rule rewrites the destination
to `192.168.1.20`, but the source is still `pc1`'s private address, so `srv` replies straight to
`pc1` across the switch, and `pc1` drops a reply from an address it never contacted.

A NAT that
supports hairpinning also source-NATs such connections back through itself. On Linux you add a
second SNAT (or masquerade) rule for inside-to-inside traffic that was destination-translated. The
common alternative is **split DNS**: inside users get the private address from the Domain Name
System (DNS) server.

</details>

```quiz
question: "pc1 and pc2 both connect to web with source port 40000. What does edge do with pc2's connection?"
choices:
  - text: "Gives it a different outside source port, so the replies can be told apart"
    correct: true
    why: "Both would otherwise be 203.0.113.2:40000 to the same server, and the replies would be identical. The second gets a free random port."
  - text: "Sends both as 203.0.113.2:40000 and works out the replies from the content"
    why: "That's port overloading, which RFC 4787 forbids. NAT reads headers, not content; identical replies can't be sorted."
  - text: "Drops pc2's packet until pc1's connection closes"
    why: "Linux never blocks a connection for this; it has about 64,000 other ports to choose from."
```

```quiz
question: "A long download is running through edge when you delete the NAT rule. What happens to the download?"
choices:
  - text: "It carries on: its packets are translated from the conntrack row, not the rules"
    correct: true
    why: "Only a connection's first packet reads the NAT chain. The row keeps the translation until it expires or you remove it with conntrack -D."
  - text: "It breaks at once, because the next packet leaves with 192.168.1.10"
    why: "That's how it would look if rules ran per packet. They run once per connection."
  - text: "It pauses until the rule comes back"
    why: "Nothing waits for rules; the row alone decides for this connection."
```

```quiz
question: "A VoIP phone behind edge sends nothing over UDP for three minutes. Then an incoming call arrives from outside. What happens?"
choices:
  - text: "The call's packet is dropped: the row expired after 120 seconds of silence"
    correct: true
    why: "With no row, edge doesn't know which inside host owns that port. A keepalive sent often enough would have kept the row."
  - text: "edge remembers the phone because UDP rows never expire"
    why: "They do, and faster than TCP rows: 30 seconds seen one way, 120 once seen both ways."
  - text: "edge sends the packet to every inside host to find the phone"
    why: "NAT never floods; without a row or a DNAT rule the packet has no inside destination."
```

## Part 3 — Coming in from outside: static NAT

### What PAT can't do

A row is written only when someone inside starts a conversation. When a connection arrives from
the Internet first, there's no row, and `edge` has no idea which inside host it's for.

**Predict:** `web` connects to `203.0.113.2` port 80. Which machine answers?

```bash on:web
curl -s -m 3 http://203.0.113.2/; echo "exit code $?"
```

(The **web connects in to 203.0.113.2** test in **Tests** runs the same thing.)

Nobody in the office: `edge` itself gets the packet, has nothing listening on port 80, and refuses
it (exit code 7). Inside hosts can't be reached unless
someone opens a door, but that is a side effect, not a security design: RFC 4864 says "IPv4 NAT was not developed as a security mechanism" ([RFC 4864 §4.2](https://www.rfc-editor.org/rfc/rfc4864.html#section-4.2)). But a server *must* be reachable.

```show
title: A connection from outside, with no door open
text: "Simulated, before Task 2. web connects to edge's public address; edge has no row and no DNAT rule for it."
simulate:
  - caption: "web sends a SYN to 203.0.113.2 port 80. It arrives on edge's ingress interface eth2."
    send:
      - path: [web, isp, edge]
        label: "SYN dst 203.0.113.2:80"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 198.51.100.10, Destination IP: 203.0.113.2, Dest port: "80"}
        tag: [Destination IP, Dest port]
  - caption: "No conntrack row matches: nobody inside started this. No prerouting rule rewrites it. The destination is edge's own address, so edge delivers it to itself."
  - caption: "Nothing on edge listens on port 80, so edge answers with a reset (RST). curl exits with code 7, 'connection refused'. Nothing in the office ever saw it."
    send:
      - path: [edge, isp, web]
        label: "RST"
        color: "#c92a2a"
        pdu: {proto: TCP RST, Source IP: 203.0.113.2, Destination IP: 198.51.100.10, Source port: "80"}
```

### A permanent row

**Static NAT** is a fixed one-to-one mapping: `203.0.113.20` always means `192.168.1.20`, in both
directions. It needs two rules, one for each direction:

| Direction | Hook | Rule |
|---|---|---|
| in: someone connects to `203.0.113.20` | prerouting, **before** routing | rewrite the destination to `192.168.1.20` (DNAT) |
| out: `srv` starts a connection | postrouting, after routing | rewrite the source to `203.0.113.20` (SNAT) |

DNAT has to happen before the routing decision, because it changes where the packet goes.

```show
title: Static NAT, connection in
text: "Simulated, after Task 2. DNAT rewrites the destination in prerouting, so the routing decision sends the packet inside."
tables:
  "edge: conntrack":
    columns: [original, reply expected]
    rows: []
simulate:
  - caption: "web connects to 203.0.113.20. isp delivers it to edge, which holds that address on eth2 as well."
    send:
      - path: [web, isp, edge]
        label: "dst 203.0.113.20:80"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 198.51.100.10, Destination IP: 203.0.113.20, Dest port: "80"}
        tag: [Destination IP]
  - caption: "Prerouting, before routing: the DNAT rule (ingress eth2, destination 203.0.113.20) rewrites the destination to 192.168.1.20 and writes a row. Now routing sees an inside address and picks eth1."
    send:
      - path: [edge, sw1, srv]
        label: "dst 192.168.1.20:80"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 198.51.100.10, Destination IP: 192.168.1.20, Dest port: "80"}
        new: [Destination IP]
        tag: [Destination IP]
    tables: {"edge: conntrack": {set: [["198.51.100.10 → 203.0.113.20:80", "192.168.1.20:80 → 198.51.100.10"]]}}
  - caption: "srv answers with its own address. The reply matches the row, so edge rewrites the source back to 203.0.113.20: web only ever sees the public address."
    send:
      - path: [srv, sw1, edge]
        label: "src 192.168.1.20:80"
        color: "#c2255c"
        pdu: {proto: TCP SYN-ACK, Source IP: 192.168.1.20, Destination IP: 198.51.100.10, Source port: "80"}
        tag: [Source IP]
      - path: [edge, isp, web]
        label: "src 203.0.113.20:80"
        color: "#c2255c"
        at: 1.2
        pdu: {proto: TCP SYN-ACK, Source IP: 203.0.113.20, Destination IP: 198.51.100.10, Source port: "80"}
        new: [Source IP]
        tag: [Source IP]
```

```mermaid
flowchart TD
  A["packet in on eth2"] --> B["prerouting: DNAT"]
  B --> C["routing decision"]
  C --> D["postrouting: SNAT"]
  D --> E["packet out"]
```

### First match wins

NAT rules in a chain are read from the top, and the first one that matches decides, just like an
Access Control List (ACL). `srv` is inside `192.168.1.0/24`, so your PAT rule from Task 1 matches
it too.

**Predict:** if you *add* srv's SNAT rule at the bottom of `postrouting`, which address will `web`
report for `srv`?

Try it: this is the mistake to make once.

```bash on:edge
nft add rule ip edge postrouting oifname eth2 ip saddr 192.168.1.20 snat to 203.0.113.20
nft -a list chain ip edge postrouting
```

```bash on:srv
curl -s -m 3 http://198.51.100.10:8000/
```

`web` reports `203.0.113.2`: the broad rule above shadowed the specific one. Remove the misplaced
rule by its handle, the number `nft -a` printed after it:

```bash on:edge
nft delete rule ip edge postrouting handle <handle>
```

```show
title: First match wins
text: "edge's postrouting chain as nft -a lists it, with srv's rule added at the bottom and then inserted at the top."
simplifies: "Each rule trimmed to its match and action; every rule also says oifname eth2."
scene:
  type: table
  from: "services-nat, nft -a list chain on edge (pyite/frr), curl on srv"
tables:
  "edge: postrouting":
    columns: [pos, handle, matches, snat to]
    rows:
      - ["1", "2", "192.168.1.0/24", "203.0.113.2"]
  "srv asks web":
    columns: [try, web said]
    rows: []
simulate:
  - caption: "You add srv's rule with 'add'. nft lists it second, handle 3, under the PAT rule."
    tables: {"edge: postrouting": {set: [["2", "3", "192.168.1.20", "203.0.113.20"]]}}
    mark: {"edge: postrouting": {"2": warn}}
  - caption: "srv asks web. Rule 1 is read first, and 192.168.1.20 is inside 192.168.1.0/24, so it decides. Rule 2 is never read."
    tables: {"srv asks web": {set: [[after add, "you are 203.0.113.2 port 37424"]]}}
    mark: {"srv asks web": {after add: bad}, "edge: postrouting": {"1": info}}
  - caption: "You delete handle 3 and run Task 2, which uses 'insert'. The new rule, handle 6, is listed first."
    tables: {"edge: postrouting": {set: [["1", "6", "192.168.1.20", "203.0.113.20"], ["2", "2", "192.168.1.0/24", "203.0.113.2"]]}}
    mark: {"edge: postrouting": {"1": ok}}
  - caption: "srv matches handle 6 first and leaves as 203.0.113.20; every other PC falls through to the PAT rule."
    tables: {"srv asks web": {set: [[after insert, "you are 203.0.113.20 port 58198"]]}}
    mark: {"srv asks web": {after insert: ok}}
```

**Task 2.** Give `srv` static NAT on `203.0.113.20`: a DNAT rule in a new prerouting chain for
connections in, and an SNAT rule **inserted** at the top of postrouting for connections out.

```bash on:edge
nft add chain ip edge prerouting '{ type nat hook prerouting priority dstnat; }'
nft add rule ip edge prerouting iifname eth2 ip daddr 203.0.113.20 dnat to 192.168.1.20
nft insert rule ip edge postrouting oifname eth2 ip saddr 192.168.1.20 snat to 203.0.113.20
nft -a list table ip edge
```

```vendors
ios-xe:
  cmd: ip nat inside source static 192.168.1.20 203.0.113.20
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iadnat-addr-consv-xe.html
junos:
  cmd: |
    set security nat static rule-set from-isp from zone untrust
    set security nat static rule-set from-isp rule srv match destination-address 203.0.113.20/32
    set security nat static rule-set from-isp rule srv then static-nat prefix 192.168.1.20/32
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/nat/nat.pdf
```

Test both directions:

```bash on:web
curl -s -m 3 http://203.0.113.20/
```

```bash on:srv
curl -s -m 3 http://198.51.100.10:8000/
```

### What happened

`web` got `hello from srv`, and `srv` now leaves as `203.0.113.20`. In `conntrack -L` on `edge`,
the inbound connection's row is the mirror image of an outbound one: the original view is
`src=198.51.100.10 dst=203.0.113.20`, and the reply view says the answer will come from
`192.168.1.20`. The row was written by the DNAT rule this time, on the first packet in. Because
`insert` put srv's rule first, `srv` matches it before the PAT rule ever gets a look.

```quiz
question: "Before Task 2, web connects to 203.0.113.2 port 80. Which machine answers, and how?"
choices:
  - text: "edge itself, with a reset: the packet is addressed to edge and nothing listens on port 80"
    correct: true
    why: "No row and no DNAT rule, so the packet is for edge. edge refuses it; nothing inside ever sees it."
  - text: "pc1, because it was the last host to use 203.0.113.2"
    why: "PAT rows match only replies to conversations started inside. A new connection from outside matches none."
  - text: "Every inside host, and the one with a web server answers"
    why: "NAT never broadcasts a packet inside; it either has a translation or it doesn't."
```

```quiz
question: "Why must the DNAT rule for 203.0.113.20 be in prerouting?"
choices:
  - text: "The new destination decides the route, so it must be written before the routing decision"
    correct: true
    why: "Rewritten first, the packet routes to 192.168.1.20 via eth1. Rewritten after routing, edge would already have treated it as its own."
  - text: "Because postrouting can only change source addresses"
    why: "That's a convention of where each makes sense, not the reason. The reason is the route depends on the destination."
  - text: "Because prerouting runs only for packets arriving on eth2"
    why: "Prerouting runs for every arriving packet; the rule itself tests iifname eth2."
```

```quiz
question: "srv's SNAT rule was added below the PAT rule. Which source does web see for srv, and why?"
choices:
  - text: "203.0.113.2: the /24 PAT rule matches srv first, and the first match decides"
    correct: true
    why: "NAT chains are read top down, like an ACL. Insert the specific rule above the broad one."
  - text: "203.0.113.20: the more specific rule always wins"
    why: "That's how routing tables work (longest prefix), not rule chains. Order decides here."
  - text: "Both, alternately, because two rules match"
    why: "Only the first matching rule acts; a connection gets one translation for its life."
```

## Part 4 — Port forwarding, and what NAT breaks

### One address, many doors

Static NAT costs one public address per server, and public IPv4 addresses are scarce and sold by
the block. A **port forward** shares the PAT address instead: "connections to `203.0.113.2` port
8080 go to `pc1` port 80". The address and port pair is the door; everything else on
`203.0.113.2` stays closed.

```show
title: A port forward
text: "Simulated. Port 8080 on the public address leads to pc1's port 80; nothing else gets in."
simulate:
  - caption: web connects to edge's public address 203.0.113.2, destination port 8080. The packet arrives on edge's ingress interface eth2.
    send: [{path: [web, isp, edge], label: "dst 203.0.113.2:8080", color: "#e8590c", pdu: {proto: TCP SYN, Source IP: "198.51.100.10", Destination IP: "203.0.113.2", Dst port: "8080"}, tag: [Destination IP, Dst port]}]
  - caption: In prerouting the port-forward rule matches and rewrites both the destination address and the port, to pc1 port 80. Routing then sends it inside, out of eth1.
    send: [{path: [edge, sw1, pc1], label: "dst 192.168.1.10:80", color: "#e8590c", pdu: {proto: TCP SYN, Source IP: "198.51.100.10", Destination IP: "192.168.1.10", Dst port: "80"}, new: [Destination IP, Dst port], tag: [Destination IP, Dst port]}]
  - caption: pc1 answers from its port 80. edge's row turns the source back into 203.0.113.2 port 8080, so web sees the answer come from the address it asked.
    send:
      - {path: [pc1, sw1, edge], label: "src 192.168.1.10:80", color: "#c2255c", pdu: {proto: TCP SYN-ACK, Source IP: "192.168.1.10", Source port: "80", Destination IP: "198.51.100.10"}, tag: [Source IP, Source port]}
      - {path: [edge, isp, web], label: "src 203.0.113.2:8080", color: "#c2255c", at: 1.6, pdu: {proto: TCP SYN-ACK, Source IP: "203.0.113.2", Source port: "8080", Destination IP: "198.51.100.10"}, new: [Source IP, Source port], tag: [Source IP, Source port]}
```

**Predict:** after Task 3, does `web` reach `pc2` or `srv` through `203.0.113.2` too?

**Task 3.** On `edge`, forward TCP port 8080 on `203.0.113.2` to `192.168.1.10` port 80.

```bash on:edge
nft add rule ip edge prerouting iifname eth2 ip daddr 203.0.113.2 tcp dport 8080 dnat to 192.168.1.10:80
```

Watch it arrive: this card captures on edge's inside link while you connect from `web`.

```show
title: The forwarded connection on the office LAN
text: "Live on edge eth1, the inside link. Run the curl on web while the card is active."
live:
  link: edge:eth1
  filter: tcp port 80
  label: to pc1:80
```

```bash on:web
curl -s -m 3 http://203.0.113.2:8080/
```

### What happened

`web` got `hello from pc1`. On the inside link, the packets are addressed to `192.168.1.10:80`:
`pc1` never knows it was reached through port 8080. Only the one door is open; `curl
http://203.0.113.2/` still fails.

```show
title: One door, port 8080 only
text: "Simulated, after Task 3. The port forward rewrites the destination address and port; other ports on 203.0.113.2 stay closed."
simulate:
  - caption: "web connects to 203.0.113.2 port 8080. The prerouting rule (ingress eth2, destination 203.0.113.2, TCP port 8080) matches."
    send:
      - path: [web, isp, edge]
        label: "dst 203.0.113.2:8080"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 198.51.100.10, Destination IP: 203.0.113.2, Dest port: "8080"}
        tag: [Destination IP, Dest port]
  - caption: "DNAT rewrites both the destination address and the port: pc1 port 80. pc1 sees an ordinary connection to its web server."
    send:
      - path: [edge, sw1, pc1]
        label: "dst 192.168.1.10:80"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 198.51.100.10, Destination IP: 192.168.1.10, Dest port: "80"}
        new: [Destination IP, Dest port]
        tag: [Destination IP, Dest port]
  - caption: "web tries port 80 on the same address. No rule matches port 80, so the packet is for edge, which refuses it."
    send:
      - path: [web, isp, edge]
        label: "dst 203.0.113.2:80"
        color: "#c92a2a"
        drop: "refused, no forward for :80"
        pdu: {proto: TCP SYN, Destination IP: 203.0.113.2, Dest port: "80"}
```

### What NAT breaks

NAT works by keeping state in the middle of the network, so anything that assumes the addresses
are real end to end is hurt:

- **Inbound connections** need a door opened by hand, as you just did. Peer-to-peer apps, games
  and phones need workarounds such as relays, which is why RFC 4787 asks for endpoint-independent mapping.
- **Protocols that write addresses inside the payload**, such as the File Transfer Protocol (FTP)
  and the Session Initiation Protocol (SIP) for phone calls, send an inside address the far end
  can't use. NAT devices carry an **Application Layer Gateway (ALG)** to rewrite those too.
- **Knowing who did what.** A complaint about `203.0.113.2` at 14:02 could be anyone in the office.
  Only the translation table knows, and its rows disappear.

```show
title: An address inside the payload
text: "Simulated. Pretend web is a phone server and pc1 a phone using SIP. NAT fixes the headers, but the message body still names the private address."
simulate:
  - caption: "pc1's phone sends a SIP call setup (INVITE). Inside the message it writes where to send the audio: its own address, 192.168.1.10."
    send:
      - path: [pc1, sw1, edge]
        label: "INVITE"
        color: "#e8590c"
        pdu: {proto: SIP INVITE, Source IP: 192.168.1.10, Destination IP: 198.51.100.10, Audio to (body): 192.168.1.10:49170}
        tag: [Source IP, Audio to (body)]
  - caption: "Without an ALG, edge rewrites only the IP header. The server now knows the source 203.0.113.2, but the body still says 192.168.1.10."
    send:
      - path: [edge, isp, web]
        label: "INVITE (body unchanged)"
        color: "#e8590c"
        pdu: {proto: SIP INVITE, Source IP: 203.0.113.2, Destination IP: 198.51.100.10, Audio to (body): 192.168.1.10:49170}
        new: [Source IP]
        tag: [Source IP, Audio to (body)]
  - caption: "The far end sends audio to the address in the body. isp has no route to 192.168.1.10: the call connects with no sound. An ALG on edge rewrites the body too, and opens that port."
    send:
      - {path: [web, isp], label: "audio dst 192.168.1.10", color: "#c92a2a", drop: "no route to 192.168.1.10"}
```

That last one matters to real investigations. Providers can put thousands of
customers behind one address with Carrier-Grade NAT (CGN). In 2017 Europol called on network operators to
stop using it, saying it had created "a serious online capability gap" for investigating and attributing crime ([The Register](https://www.theregister.com/2017/10/18/europol_cgnat/)). RFC 6302 asks servers to log the **source port** and an exact time with every address, and NAT
operators log their translations. `conntrack` can print each new row as it's made:

```bash on:edge
timeout 20 conntrack -E -e NEW -o timestamp
```

Run a curl from `pc2` while it watches: one line per new translation, with the time. Point that at
a log server (`services-logging-snmp`) and keep the clocks right (`services-device-management`),
and the question "who was `203.0.113.2:51234` at 14:02?" has an answer.

<details class="deeper"><summary>Going deeper: carrier-grade NAT and port-block allocation</summary>

Carrier-grade NAT puts a second NAT in the ISP, in front of the customer's own home NAT, so a
packet is translated twice ("NAT444": private, shared, public). The middle segment uses the
**shared address space** `100.64.0.0/10` (RFC 6598), reserved for exactly this, so it can't clash
with a customer's own RFC 1918 network.

Logging every connection at CGN scale is billions of rows a day. **Port-block allocation**
fixes that: each customer gets a block of, say, 512 outside ports on one public address, and the NAT
logs only when a block is assigned or released. "Who was `203.0.113.2:51234` at 14:02?" then has
the answer "whoever held block 51200–51711 at that time", from one log line per customer per day.

The cost: a customer who needs more than the block holds must be given extra blocks, which then have to be logged. RFC 7422 goes
further: blocks are assigned by a fixed formula, so a preallocated block needs no log line at all,
and only extra blocks handed out on demand are logged.

</details>

```show
title: Who was 203.0.113.2 at 19:28?
text: "conntrack -E -e NEW -o timestamp on edge while pc1 and then pc2 asked web for a page, in one run of this lab."
simplifies: "Each event trimmed to its time (UTC, from the Unix timestamp conntrack printed) and the two sources; both rows started as SYN_SENT [UNREPLIED]."
scene:
  type: table
  from: "services-nat, conntrack 1.4.8 -E on edge (pyite/frr), curl on pc1 and pc2"
tables:
  "edge: NAT log":
    columns: [time (UTC), outside source, inside source]
    rows: []
simulate:
  - caption: "pc1 connects to web. conntrack prints the new row the moment the SYN passes, with a timestamp to the microsecond."
    tables: {"edge: NAT log": {set: [["19:28:05.307142", "203.0.113.2:38834", "192.168.1.10:38834 (pc1)"]]}}
  - caption: "pc2 connects three and a half seconds later. Same outside address, a different port."
    tables: {"edge: NAT log": {set: [["19:28:08.844817", "203.0.113.2:54144", "192.168.1.11:54144 (pc2)"]]}}
  - caption: "A complaint that names only 203.0.113.2 at 19:28 fits both PCs."
    mark: {"edge: NAT log": {"19:28:05.307142": warn, "19:28:08.844817": warn}}
  - caption: "A complaint that also names source port 54144 points at pc2, but only if web logged the port, and both clocks were right."
    mark: {"edge: NAT log": {"19:28:05.307142": muted, "19:28:08.844817": ok}}
```

> **Think about it:** IPv6 has enough addresses for every device. Which of the problems above go
> away without NAT, and what does the office lose?

```quiz
question: "After Task 3, web connects to 203.0.113.2 port 22 (Secure Shell, SSH). What happens?"
choices:
  - text: "edge refuses it: only TCP port 8080 has a forward, so the packet is for edge itself"
    correct: true
    why: "A port forward opens exactly one address and port pair. Everything else on 203.0.113.2 stays as closed as before."
  - text: "It reaches pc1 on port 22, because pc1 owns the forward"
    why: "The rule matches tcp dport 8080 only; a connection to port 22 doesn't match it."
  - text: "It reaches srv, which has static NAT"
    why: "srv's static NAT is on 203.0.113.20, a different address."
```

```quiz
question: "A phone call through edge connects but there's no sound. NAT translated the IP headers correctly. What's the likely cause?"
choices:
  - text: "The call setup carried pc1's private address inside the message, and no ALG rewrote it"
    correct: true
    why: "SIP (and FTP) write addresses in the payload. The far end sends media to 192.168.1.10, which isn't routable on the Internet."
  - text: "The audio packets are too big for NAT"
    why: "NAT doesn't care about packet size; it rewrites headers of any size packet."
  - text: "NAT can't translate UDP"
    why: "It translates UDP fine, as Part 2 showed; the problem is the address in the body."
```

```quiz
question: "A complaint says 'abuse from 203.0.113.2 at 14:02'. What does the office need to name one PC?"
choices:
  - text: "The source port too, an accurate time, and edge's logged translations"
    correct: true
    why: "Many PCs share the address. Port plus exact time, matched to a logged row, identifies one inside host (RFC 6302)."
  - text: "Just the address: edge's routing table maps it to a PC"
    why: "The routing table knows 203.0.113.2 is edge's own address; it holds no record of who used it."
  - text: "The live conntrack table, whenever someone gets round to looking"
    why: "Rows expire after the connection ends. Without a log, the evidence is gone in minutes."
```

## Implementation notes

- **FRR doesn't do NAT.** On an FRR router the Linux kernel forwards packets, so NAT is Linux's
  nftables and conntrack. FRR's user guide has no NAT chapter ([FRR docs](https://docs.frrouting.org/en/latest/)).
- **Docker's own NAT table.** `nft list ruleset` on `edge` also shows a table `ip nat` with
  `DOCKER_OUTPUT` chains: the container runtime uses it for its internal name server. Leave it
  alone and work in your own table, `ip edge`.
- **Rules run once per connection.** Only a connection's first packet reads the NAT chains; the
  rest are translated from the conntrack row. After you change a rule, old rows keep their old
  translation until they expire, or until you remove them with `conntrack -D`.
- **Port choice.** Linux keeps the inside source port if it's free on the outside address, and
  otherwise picks a random free one. It does not promise RFC 4787's endpoint-independent mapping for every case.
- **Port classes.** When Linux must change a port, it picks one from the same class as the
  original: 1–511, 600–1023, or 1024–65535, so a privileged source port stays privileged.
- **IPv6.** There's no NAT-for-sharing in IPv6; every device gets a global address. Prefix
  translation (NPTv6, RFC 6296) swaps one prefix for another, with no port translation (RFC 6296 §3.4 covers a /48 or shorter).
  NAT64 (RFC 6146) translates between IPv6 clients and IPv4 servers.
- **Traffic** is a handful of `curl` requests.

## Summary

- Private addresses are not routed on the Internet. A request can get out, but the reply has
  nowhere to go.
- Source NAT rewrites the inside address as the packet leaves, and a conntrack row remembers how to
  undo it on the reply. You gave a whole office one public address with one rule.
- Each row holds the conversation twice, as the inside host sent it and as the reply will look.
  Where the two do not mirror each other, a translation is in place.
- NAT rules are read only for a connection's first packet. Later packets, in both directions, are
  translated from the row.
- PAT keeps the inside port when it can. You made two PCs choose the same port and saw the second
  one get another.
- Nothing outside can start a conversation until a rule opens the way. You built static NAT for a
  server and a port forward for one web page.
- Destination NAT belongs before the routing decision and source NAT after it, and the first
  matching rule in a chain decides.
- NAT hurts protocols that carry addresses in the payload, and it hides who did what unless the
  translations are logged with the right time.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| 5-tuple | Source and destination address, protocol, and source and destination port | A conversation has five names |
| Source NAT (SNAT) | Rewriting the source address as packets leave | Five kinds of translation |
| Destination NAT (DNAT) | Rewriting the destination address as packets arrive | Five kinds of translation |
| Port Address Translation (PAT) | Source NAT that also rewrites the port when it must, so many hosts share one address | Five kinds of translation |
| Static NAT | One inside address for one outside address, always, in both directions | Five kinds of translation |
| Port forward | Destination NAT for one port only | Five kinds of translation |
| Netfilter hook | One of five points on a packet's path where Linux runs rules | Where in the router it happens |
| Connection tracking (conntrack) | The kernel's table, with one row per conversation | The translation table: conntrack |
| Original and reply tuple | The first packet as it looked, and what the router expects back | The translation table: conntrack |
| Port preservation | Keeping the inside port when it is free on the outside address | Part 1 — Why private addresses need translating |
| Application Layer Gateway (ALG) | A helper in the NAT device that rewrites addresses inside the payload | What NAT breaks |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check services-nat
```

## Further consideration

1. An ISP puts 2,000 customers behind one CGN address and must answer "who was this address and
   port at this time?" for a year. How much logging is that, and how would port-block allocation
   (each customer gets a fixed range of ports) change it?
2. You need two web servers reachable on port 443, but have one public address. What are your
   options, and what does each cost?
3. A firewall reboots and loses its conntrack table. What happens to every open connection, and
   how do high-availability firewall pairs avoid it?
4. IPv6 removes the need for NAT, but many networks still want "nothing inside is reachable unless
   I open it". What gives you that without translation?

## Reference

- [RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3): the private address blocks, and why they aren't routed on the Internet (Introduction, Part 1)
- [RFC 3022 §2](https://www.rfc-editor.org/rfc/rfc3022.html#section-2): traditional NAT, basic NAT and NAPT (Introduction, Parts 1 and 3)
- [RFC 2663](https://www.rfc-editor.org/rfc/rfc2663.html): NAT terminology, static and dynamic mappings, ALGs (Parts 3 and 4)
- [RFC 4787 §4.1–4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.1) and [§6](https://www.rfc-editor.org/rfc/rfc4787.html#section-6): UDP mapping behavior, port preservation (§4.2.1, Parts 1 and 2), no port overloading, mapping timers, and hairpinning (§6, Part 2 fold)
- [RFC 5382 §5](https://www.rfc-editor.org/rfc/rfc5382.html#section-5): TCP requirements, the established idle timeout (Part 2)
- [RFC 1071](https://www.rfc-editor.org/rfc/rfc1071.html) and [RFC 1624](https://www.rfc-editor.org/rfc/rfc1624.html): the Internet checksum, and updating it when a field changes (Concepts)
- [Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): prerouting, input, forward, output, postrouting (Concepts)
- [RFC 6302](https://www.rfc-editor.org/rfc/rfc6302.html): logging source ports and accurate times for servers behind NAT (Part 4)
- [nftables wiki: Performing Network Address Translation](https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)): `snat`, `dnat`, hooks and priorities (Parts 1, 3, 4)
- [conntrack(8)](https://manpages.debian.org/testing/conntrack/conntrack.8.en.html): `-L`, `-E` and the filters (Parts 2 and 4)
- [Linux nf_conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): the UDP, ICMP and TCP timeouts (Concepts, Part 2)
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): ip_local_port_range default 32768–60999 (Concepts)
- [RFC 4864 §4.2](https://www.rfc-editor.org/rfc/rfc4864.html#section-4.2): NAT was not developed as a security mechanism (Part 3)
- [FRR user guide](https://docs.frrouting.org/en/latest/): no NAT chapter (Implementation notes)
- [RFC 6598](https://www.rfc-editor.org/rfc/rfc6598.html) and [RFC 7422](https://www.rfc-editor.org/rfc/rfc7422.html): shared address space for CGN, and port-block allocation logging (Introduction, Part 4)
- [The Register, 18 October 2017](https://www.theregister.com/2017/10/18/europol_cgnat/): Europol's call to end CGN, thousands of customers behind one address (Introduction, Part 4)
- [RFC 6296 §3.4–3.5](https://www.rfc-editor.org/rfc/rfc6296.html#section-3.4): NPTv6 for /48 and longer prefixes (Implementation notes)
- [Linux nf_nat_masquerade.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/nf_nat_masquerade.c): masquerade rows deleted when the interface goes down (Concepts)
- [Linux nf_nat_core.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/nf_nat_core.c): port classes 1–511, 600–1023, 1024–65535 (Implementation notes)
- [Cisco, NAT: Local and Global Definitions](https://www.cisco.com/c/en/us/support/docs/ip/network-address-translation-nat/4606-8.html): inside/outside, local/global and `show ip nat translations` (Concepts)
- K. Egevang and P. Francis, ["The IP Network Address Translator (NAT)"](https://www.rfc-editor.org/rfc/rfc1631.html), RFC 1631, May 1994: NAT as a short-term solution to address depletion (Introduction)
