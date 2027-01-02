# IP services basics

## Introduction

**What these services are.** A router does more than forward packets. It shares one public address among a whole office,
decides which traffic may pass, lets engineers log in safely, keeps the right time and reports what
it sees. These are the **Internet Protocol (IP) services**, and most networks you look after run them. This
lesson gives you the ideas behind the module's labs, with no commands.

**Where they came from.** Several of them began as fixes for the short term that stayed.
Network Address Translation (NAT) was proposed in 1994 as a stopgap until a protocol with larger
addresses was ready; "A stopgap from 1994", in the first section, tells that story. The idea was older than
Request for Comments (RFC) 1631. Its acknowledgments say it is based on a paper by Paul Francis
(formerly Tsuchiya) and Tony Eng in Computer Communication Review, January 1993, and that "Paul had
the concept of address reuse from Van Jacobson" ([RFC 1631, Acknowledgments](https://www.rfc-editor.org/rfc/rfc1631.html)).

**Syslog** is older than its standard. RFC 3164 (2001) credits Eric Allman as "the original inventor and
author of the syslog daemon and protocol", first developed on the Berkeley Software Distribution
(BSD) TCP/IP implementations, and it only describes "the observed behavior" of what was already deployed
([RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html)). The standard format came in 2009, with RFC 5424.

**The Simple Network Management Protocol (SNMP)** was chosen in 1988 as a short-term tool, because "The software is available and in
operation", while a larger framework from the International Organization for Standardization (ISO)
was expected to replace it ([RFC 1052](https://www.rfc-editor.org/rfc/rfc1052.html)). Its designers aimed
to keep the device's side, the agent, as small as they could ([RFC 1157 §3.1](https://www.rfc-editor.org/rfc/rfc1157.html#section-3.1)).

**Where they're used today.** These fixes are still in service, and still growing. Internet
providers now run NAT in their own networks too: in April 2012, RFC 6598 set aside a shared address
block for carrier-grade NAT devices ([RFC 6598](https://www.rfc-editor.org/rfc/rfc6598.html)). The
Network Time Protocol (NTP) is, in the words of a 2019 RFC, "one of the oldest protocols on the
Internet", widely used since it was first published ([RFC 8633](https://www.rfc-editor.org/rfc/rfc8633.html)).
The Terminal Access Controller Access-Control System Plus (TACACS+), for central device accounts, is "widely
deployed today" by its 2020 standard ([RFC 8907](https://www.rfc-editor.org/rfc/rfc8907.html)). And
Secure Shell (SSH) keeps moving: OpenSSH 10.0 (April 2025) made a post-quantum key agreement its
default ([OpenSSH 10.0 release notes](https://www.openssh.org/txt/release-10.0)).

**Where this lesson fits.** This is the first lesson of the IP services and security module, and
it gives the whole module's ideas at once. Three readings go deeper into the machinery
(`services-reading-netfilter-conntrack`, `services-reading-management-plane`,
`services-reading-network-time`), and the labs from `services-nat` to `services-troubleshooting` put
each service into practice; "Where you'll see this", at the end, lists them all.

## Before you start

From the Basics and TCP modules you should know:

- what an IP address and a prefix are, and that a router forwards packets between networks;
- what TCP and UDP ports are for;
- how a TCP connection opens, with SYN, SYN+ACK and ACK.

## Sharing addresses

There are only about four billion IP version 4 (IPv4) addresses, far fewer than the devices that
want one. So homes and offices number their machines with **private** addresses, such as
`192.168.1.0/24`. Anyone may reuse them, and routers on the public Internet are expected to filter them out. The blocks are set
out in Request for Comments (RFC) 1918 ([RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3)). To reach the Internet, a private machine borrows the
router's one **public** address.

**Network Address Translation (NAT)** is that borrowing. As a packet leaves, the router rewrites its
private source address to a public one, and writes down what it did. When the reply comes back to
the public address, the router looks up its note and puts the private address back.

The router's **inside** interface faces the private network; its **outside** interface faces the
Internet. Translation happens as packets cross between them.

```play
show: next
say: >-
  There are only about four billion IP version 4 addresses, far fewer than the devices that want one. So homes
  and offices number their machines with private addresses, like this laptop's 192.168.1.10. Anyone may reuse
  them, and Internet providers are expected to filter out routes to them. The blocks are set out in RFC 1918. To
  reach the Internet, a private machine borrows the router's one public address, here 203.0.113.5. That
  borrowing is called Network Address Translation, or NAT. The router's inside interface faces the private
  network, and its outside interface faces the Internet. Translation happens as packets cross between them.
  Watch the laptop fetch a page from a server. It sends a request with source 192.168.1.10, and that private
  address can't cross the Internet. As the packet leaves by the outside interface, the router rewrites the
  source to its public address. And it writes down what it did, in its NAT table: inside 192.168.1.10, outside
  203.0.113.5. The reply comes back to the public address, 203.0.113.5. The router looks up its note, and puts
  192.168.1.10 back as the destination before sending it inside.
card: [0, ~, ~, ~, ~, ~, ~, ~, ~, 1, 2, ~, 3, 4]
mark: [(none), 192.168.1.10, ~, ~, "outside 203.0.113.5", router, [inside, "outside 203.0.113.5"], ~, [192.168.1.10, 198.51.100.7], 192.168.1.10, "outside 203.0.113.5", [192.168.1.10, 203.0.113.5], ["outside 203.0.113.5", 203.0.113.5], [192.168.1.10, 203.0.113.5]]
```

```show
title: NAT rewrites on the way out and back on the way in
text: A laptop with a private address fetches a page through the office router.
simplifies: One laptop and one conversation; the table holds addresses only (PAT, next, adds ports).
stage:
  nodes:
    laptop: {at: [40, 130], kind: host, label: 192.168.1.10}
    rtr: {at: [260, 130], label: router}
    server: {at: [480, 130], kind: host, label: 198.51.100.7}
  links:
    - {a: laptop, b: rtr, b_if: inside}
    - {a: rtr, b: server, a_if: outside}
start:
  ports: {rtr:inside: {text: inside, tone: info}, rtr:outside: {text: "outside 203.0.113.5", tone: info}}
tables:
  "router: NAT table":
    columns: [inside address, outside address]
    rows: []
simulate:
  - caption: The laptop sends a request with source 192.168.1.10. That private address can't cross the Internet.
    send: [{from: laptop, to: rtr, label: "src 192.168.1.10", color: "#e8590c"}]
  - caption: As the packet leaves by the outside interface, the router rewrites the source to its public address and writes the mapping down.
    send: [{from: rtr, to: server, label: "src 203.0.113.5", color: "#e8590c"}]
    tables: {"router: NAT table": {set: [[192.168.1.10, 203.0.113.5]]}}
  - caption: The reply comes back to the router's public address, 203.0.113.5.
    send: [{from: server, to: rtr, label: "dst 203.0.113.5", color: "#c2255c"}]
  - caption: The router looks up its note and puts 192.168.1.10 back as the destination before sending it inside.
    send: [{from: rtr, to: laptop, label: "dst 192.168.1.10", color: "#c2255c"}]
```

### A stopgap from 1994

NAT was never meant to last. Picture the Internet in 1994: every machine on it needs its own
address, unique in the whole world, and the supply is running out. In May 1994, in RFC 1631, Kjeld
Egevang and Paul Francis named address depletion as one of the two most pressing problems the
Internet faced. The long-term answer was a new protocol with larger addresses, and it wasn't ready.

```play
zoom: next
say: >-
  NAT was never meant to last. Picture the Internet in 1994: every machine on it needs its own address,
  unique in the whole world, and the supply is running out. In May 1994, in RFC 1631, Kjeld Egevang and Paul
  Francis named address depletion as one of the two most pressing problems the Internet faced. The long-term
  answer was a new protocol with larger addresses, and it wasn't ready. So they proposed a short-term one:
  let every site reuse the same addresses inside, and translate them at the border.
mark: [(none), ["every host needs an address unique worldwide", "the supply is running out"], "the supply is running out", "long term: a new protocol with larger addresses", "short term: reuse addresses inside each site, translate at the border"]
```

```mermaid
flowchart LR
  U["every host needs an address unique worldwide"] --> R["the supply is running out"]
  R --> L["long term: a new protocol with larger addresses"]
  R --> S["short term: reuse addresses inside each site, translate at the border"]
```

Their proposal: **let every site reuse the same addresses inside, and put a translator at its
border**. Each translator keeps a table of pairs, a local address and a globally unique one, and
swaps them as packets cross. Only the hosts talking to the outside need a global address, and
the authors noted that it needs few of them to do so at once.

```play
show: next
say: >-
  Here are two sites, and both number a host 10.0.0.1. An address that two sites share can't be used on the
  Internet, so without help, neither host can talk out. Now let site A's border translate: as the packet
  leaves, it swaps 10.0.0.1 for its global address, 203.0.113.1, and writes the pair in its table. Site B's
  border does the same with 203.0.113.2, so the same local address is now two different global ones. The
  replies come back to each global address, and each border puts 10.0.0.1 back.
card: [1, ~, 2, 3, 4]
mark: [["10.0.0.1 (site A)", "10.0.0.1 (site B)"], ["border A", "border B"], ["border A", "203.0.113.1"], ["border B", "203.0.113.2"], ["10.0.0.1 (site A)", "10.0.0.1 (site B)"]]
```

```show
title: Two sites, one local address
text: Both sites number a host 10.0.0.1; translators at their borders let both reach the same server.
simplifies: One host per site and one global address per border; RFC 1631's boxes could hold a pool of global addresses.
stage:
  nodes:
    ha: {at: [40, 40], kind: host, label: 10.0.0.1 (site A)}
    ba: {at: [260, 40], label: border A}
    srv: {at: [480, 130], kind: host, label: server}
    bb: {at: [260, 220], label: border B}
    hb: {at: [40, 220], kind: host, label: 10.0.0.1 (site B)}
  links: [ha-ba, ba-srv, hb-bb, bb-srv]
tables:
  "NAT tables":
    columns: [border, local address, global address]
    rows: []
simulate:
  - caption: Without translation, an address shared by two sites can't be used on the Internet, so neither host can talk out.
    send:
      - {path: [ha, ba], label: "src 10.0.0.1", color: "#c92a2a", drop: not unique}
      - {path: [hb, bb], label: "src 10.0.0.1", color: "#c92a2a", drop: not unique, at: 1}
  - caption: Border A translates. It swaps 10.0.0.1 for its global address and writes the pair down.
    send:
      - {path: [ha, ba], label: "src 10.0.0.1", color: "#e8590c"}
      - {path: [ba, srv], label: "src 203.0.113.1", color: "#e8590c", at: 1}
    tables: {"NAT tables": {set: [[border A, 10.0.0.1, 203.0.113.1]]}}
  - caption: Border B does the same with its own global address. One local address is now two different global ones.
    send:
      - {path: [hb, bb], label: "src 10.0.0.1", color: "#e8590c"}
      - {path: [bb, srv], label: "src 203.0.113.2", color: "#e8590c", at: 1}
    tables: {"NAT tables": {set: [[border B, 10.0.0.1, 203.0.113.2]]}}
  - caption: Replies go to each global address, and each border puts 10.0.0.1 back. RFC 1631 called this a short-term fix in 1994.
    send:
      - {path: [srv, ba, ha], label: "dst 203.0.113.1 → 10.0.0.1", color: "#c2255c"}
      - {path: [srv, bb, hb], label: "dst 203.0.113.2 → 10.0.0.1", color: "#c2255c", at: 1.2}
```

The stopgap stayed. Egevang and Francis already warned that it breaks certain applications, the
subject of "What NAT breaks" below. In January 1995, RFC 1752 named the long-term protocol IPv6.
In February 1996, RFC 1918 set aside the three private blocks, to save global addresses for the
hosts that need them. And address sharing grew into port translation (PAT, next).

```play
zoom: next
say: >-
  The stopgap stayed. Egevang and Francis already warned that it breaks certain applications, as you'll see
  later in this lesson. In January 1995, RFC 1752 named the long-term protocol: IPv6. In February 1996, RFC 1918
  set aside the three private blocks, to save global addresses for the hosts that need them. And address sharing
  grew into port translation.
mark: ["1994, RFC 1631: NAT, a short-term fix", "it breaks certain applications", "1995, RFC 1752: the long-term protocol is named IPv6", "1996, RFC 1918: three private blocks set aside", "port translation: PAT"]
```

```mermaid
flowchart LR
  A["1994, RFC 1631: NAT, a short-term fix"] --> B["it breaks certain applications"]
  A --> C["1995, RFC 1752: the long-term protocol is named IPv6"]
  A --> D["1996, RFC 1918: three private blocks set aside"]
  D --> E["port translation: PAT"]
```

## Many hosts, one address: PAT

With one public address and a hundred laptops, rewriting the address alone isn't enough: two replies
to the same public address would be indistinguishable. **Port Address Translation (PAT)** rewrites
the source port as well, giving each conversation its own port on the public address. It suits a small office or home
office that gets a single address from its provider ([RFC 3022 §2.2](https://www.rfc-editor.org/rfc/rfc3022.html#section-2.2)). The standards, in RFC 3022, call it
Network Address Port Translation (NAPT) ([RFC 3022](https://www.rfc-editor.org/rfc/rfc3022.html)); vendors say PAT, "NAT overload" or "masquerade".

```play
zoom: next
say: >-
  With one public address and a hundred laptops, rewriting the address alone isn't enough: two replies to the
  same public address would be indistinguishable. Port Address Translation, or PAT, rewrites the source port as
  well, giving each conversation its own port on the public address. It suits a small office or home office that
  gets a single address from its provider.
  The standards, in RFC 3022, call it Network Address Port Translation, or NAPT; vendors say PAT, NAT overload,
  or masquerade. Here are three conversations through one router. In the first row, laptop .10 talks from port
  51734, and goes out as 203.0.113.5, port 40001. In the second row, laptop .11 happened to pick the same client
  port, 51734, by chance, and both talk to the same server, on port 443. The router gave it a different outside
  port, 40002, so their replies don't mix. In the third row, laptop .10 talks again, from a new port, 51990, to
  a different server, and goes out on port 40003. It's like a company switchboard: every call goes out from the
  same main number, and the operator remembers which extension each call belongs to.
mark: [(none), ["203.0.113.5:40001", "203.0.113.5:40002", "203.0.113.5:40003"], ~, ~, (none), ["192.168.1.10:51734", "203.0.113.5:40001"], ["192.168.1.11:51734", "203.0.113.5:40002", "198.51.100.7:443"], ["203.0.113.5:40001", "203.0.113.5:40002"], ["192.168.1.10:51990", "203.0.113.5:40003", "192.0.2.80:443"], ["203.0.113.5:40001", "203.0.113.5:40002", "203.0.113.5:40003"]]
```

| Inside (private) | Outside (public) | Remote server |
|---|---|---|
| `192.168.1.10:51734` | `203.0.113.5:40001` | `198.51.100.7:443` |
| `192.168.1.11:51734` | `203.0.113.5:40002` | `198.51.100.7:443` |
| `192.168.1.10:51990` | `203.0.113.5:40003` | `192.0.2.80:443` |

The two laptops picked the same client port, 51734, by chance. The router gave them different
outside ports, so their replies don't mix. It's like a company switchboard: every call goes out
from the same main number, and the operator remembers which extension each call belongs to.

<details class="deeper"><summary>Going deeper: what a translation entry really holds, and how long it lives</summary>

A real translation is keyed on more than an address and a port. For the Transmission Control
Protocol (TCP) and the User Datagram Protocol (UDP) the router tracks the **5-tuple**: protocol, source address, source port, destination
address, destination port. For a ping (Internet Control Message Protocol, ICMP), which has no
ports, it uses the echo **identifier** field in the same role as a port.

**How many conversations fit?** The port field is 16 bits, so one public address offers at most
65,535 ports per protocol, and fewer in practice: Linux, for example, gives an ordinary connection a
port from 1024 to 65535 only. It keeps the low ports for connections that already came from a
low port.

A NAT can reuse the same outside port for conversations to *different* remote servers,
which raises the ceiling. A carrier-grade NAT shared by many subscribers must cap the ports each one may use
([RFC 6888 REQ-4](https://www.rfc-editor.org/rfc/rfc6888.html#section-4)). Once a pool is full, new connections fail while old ones keep working.

**How long a row lives.** Rows are removed after a quiet period. RFC 4787 (REQ-5) says a UDP mapping
must last at least 2 minutes and recommends 5 minutes or more; RFC 5382 (REQ-5) says an established TCP mapping must
last at least 2 hours 4 minutes. Linux's defaults are 120 s for a UDP stream and 5 days for an
established TCP connection ([kernel docs](https://docs.kernel.org/networking/nf_conntrack-sysctl.html)).

A row that expires while the application still thinks the conversation
is open is the classic "the session dies after the user goes to lunch" ticket.

**Mapping behavior.** RFC 4787 also defines how a NAT reuses mappings. An **endpoint-independent**
NAT gives `192.168.1.10:51734` the same outside port whichever server it talks to; RFC 4787 REQ-1 requires it, because without it
applications that must discover their outside address are "forced to use a UDP relay". An **address- and port-dependent**
NAT picks a new outside port per destination.

</details>

```play
show: next
say: >-
  Watch two laptops do this on one stage. Laptop .10 sends from port 51734, and the router rewrites it to
  203.0.113.5, port 40001. The router records that in its PAT table: inside, outside, and
  the remote server. Laptop .11 also sends from port 51734, and the router gives it the same public address,
  but outside port 40002. The PAT table gets a second row, with outside port 40002. Now the replies arrive, for ports 40001 and 40002. With the address and the remote side
  identical, the outside port alone tells the router which laptop each reply belongs to.
card: [0, 1, ~, 2, ~, 3, ~]
mark: [[192.168.1.10, 192.168.1.11], 192.168.1.10, "192.168.1.10:51734", 192.168.1.11, "192.168.1.11:51734", ["203.0.113.5:40001", "203.0.113.5:40002"], ["192.168.1.10:51734", "203.0.113.5:40001", "192.168.1.11:51734", "203.0.113.5:40002"]]
```

```show
title: PAT keeps two laptops apart on one address
text: Two laptops happen to pick the same client port, 51734, and talk to the same server.
simplifies: Outside ports are numbered 40001 upward for clarity; real routers pick them more freely.
stage:
  nodes:
    l10: {at: [40, 40], kind: host, label: 192.168.1.10}
    l11: {at: [40, 220], kind: host, label: 192.168.1.11}
    rtr: {at: [260, 130], label: router}
    server: {at: [480, 130], kind: host, label: 198.51.100.7}
  links: [l10-rtr, l11-rtr, {a: rtr, b: server, a_if: outside}]
tables:
  "router: PAT table":
    columns: [inside, outside, remote]
    rows: []
simulate:
  - caption: Laptop .10 sends from port 51734. The router rewrites it to 203.0.113.5 port 40001.
    send:
      - {from: l10, to: rtr, label: "src .10:51734", color: "#e8590c"}
      - {from: rtr, to: server, label: "src 203.0.113.5:40001", color: "#e8590c", at: 0.8}
    tables: {"router: PAT table": {set: [["192.168.1.10:51734", "203.0.113.5:40001", "198.51.100.7:443"]]}}
  - caption: Laptop .11 also uses port 51734. Same public address, but the router gives it outside port 40002.
    send:
      - {from: l11, to: rtr, label: "src .11:51734", color: "#e8590c"}
      - {from: rtr, to: server, label: "src 203.0.113.5:40002", color: "#e8590c", at: 0.8}
    tables: {"router: PAT table": {set: [["192.168.1.11:51734", "203.0.113.5:40002", "198.51.100.7:443"]]}}
  - caption: The replies arrive for ports 40001 and 40002. The outside port alone tells the router which laptop each belongs to.
    send:
      - {path: [server, rtr, l10], label: "dst :40001 → .10", color: "#c2255c"}
      - {path: [server, rtr, l11], label: "dst :40002 → .11", color: "#c2255c", at: 0.5}
```

```quiz
question: "Two laptops behind one public address use the same client port to reach the same server. What keeps their replies apart?"
choices:
  - text: "PAT gives each conversation its own outside port, and the table maps each port back to its laptop"
    correct: true
    why: "With the address and remote side identical, the outside port is the only thing that differs, so the router makes sure it does."
  - text: "The server sends each reply to the laptop's private address"
    why: "The server only ever sees 203.0.113.5; private addresses never reach it."
  - text: "The replies are broadcast inside and each laptop keeps its own"
    why: "Replies are translated and delivered to one inside host each, never broadcast."
```

```play
zoom: next
say: >-
  Here is laptop .10's conversation from start to finish. It sends from 192.168.1.10, port 51734. The router
  passes it on from 203.0.113.5, port 40001. The server answers to 203.0.113.5, port 40001; it only ever
  sees the public address. And the router translates the reply back, to 192.168.1.10, port 51734.
mark: [[laptop 192.168.1.10, router (PAT), server 198.51.100.7], "from 192.168.1.10:51734", "from 203.0.113.5:40001", "to 203.0.113.5:40001", "to 192.168.1.10:51734"]
```

```mermaid
sequenceDiagram
  participant L as laptop 192.168.1.10
  participant R as router (PAT)
  participant S as server 198.51.100.7
  L->>R: from 192.168.1.10:51734
  R->>S: from 203.0.113.5:40001
  S->>R: to 203.0.113.5:40001
  R->>L: to 192.168.1.10:51734
```

## What NAT breaks

The table only gets a row when someone inside starts a conversation. A connection from the Internet
to `203.0.113.5` finds no row, so the router doesn't know which inside host it's for, and drops it.
That's why a server behind NAT needs a **static NAT** entry, or a **port forward**: a permanent row,
"anything arriving on port 443 goes to `192.168.1.20`".

**Static NAT** maps one whole inside address to one whole outside address, both ways, for every
port. A **port forward** (static PAT) maps only one outside port, so one public address can serve a
web server on 443 and a mail server on 25 at two different inside hosts.

```play
show: next
say: >-
  The NAT table only gets a row when someone inside starts a conversation. Here a web server sits inside, at
  192.168.1.20, and someone on the Internet tries to reach it. A connection arrives for 203.0.113.5, port
  443. Nobody inside started it, so the table has no row, and the router can't tell which host it's for. So
  it drops it. That's why a server behind NAT needs a static NAT entry, or a port forward: a permanent row.
  This one says anything arriving on port 443 goes to 192.168.1.20. The same connection now matches the
  static row, and is passed in to the web server.
card: [0, ~, 1, ~, ~, 2, ~, 3]
mark: [router, [192.168.1.20, Internet user], Internet user, router, ~, ~, ["192.168.1.20:443", "203.0.113.5:443", "static (port forward)"], ["192.168.1.20:443", "203.0.113.5:443", "static (port forward)", 192.168.1.20]]
```

```show
title: Inbound traffic finds no row, until a port forward adds one
text: Someone on the Internet tries to reach a web server inside, at 192.168.1.20.
simplifies: The client on the Internet is drawn as one host; the reply and its translation aren't shown.
stage:
  nodes:
    web: {at: [40, 130], kind: host, label: 192.168.1.20}
    rtr: {at: [260, 130], label: router}
    user: {at: [480, 130], kind: host, label: Internet user}
  links: [web-rtr, {a: rtr, b: user, a_if: outside}]
tables:
  "router: translations":
    columns: [inside, outside, kind]
    rows: []
simulate:
  - caption: A connection arrives for 203.0.113.5 port 443. Nobody inside started it, so the table has no row and the router can't tell which host it's for. It drops it.
    send: [{from: user, to: rtr, label: "dst 203.0.113.5:443", color: "#e8590c", drop: no NAT row}]
  - caption: The engineer adds a port forward, a permanent row that says port 443 on the outside goes to 192.168.1.20.
    tables: {"router: translations": {set: [["192.168.1.20:443", "203.0.113.5:443", "static (port forward)"]]}}
  - caption: The same connection now matches the static row and is passed in to the web server.
    send:
      - {from: user, to: rtr, label: "dst 203.0.113.5:443", color: "#e8590c"}
      - {from: rtr, to: web, label: "dst 192.168.1.20:443", color: "#e8590c", at: 0.8}
```

Static NAT and a port forward side by side:

```play
zoom: next
say: >-
  There are two kinds of permanent row. Static NAT maps one whole inside address to one whole outside
  address, both ways, for every port. A port forward, also called static PAT, maps only one outside port. So
  one public address can serve a web server on port 443 and a mail server on port 25, at two different
  inside hosts.
mark: [[Static NAT, Port forward (static PAT)], [Static NAT, "one whole inside address to one whole outside address", "both ways, for every port"], [Port forward (static PAT), only one outside port, "port 443 to a web server, port 25 to a mail server"], ~]
```

| Kind | Maps | Ports |
|---|---|---|
| Static NAT | one whole inside address to one whole outside address | both ways, for every port |
| Port forward (static PAT) | only one outside port | port 443 to a web server, port 25 to a mail server |

NAT also hides who did what. A complaint about `203.0.113.5` at 14:02 could be any of a hundred
laptops, unless the router logged its translations, and logged them with the right time.

```play
zoom: next
say: >-
  NAT also hides who did what. A complaint about 203.0.113.5 at 14:02 could be any of a hundred laptops.
  You can tell which one only if the router logged its translations, and logged them with the right time.
mark: ["complaint: 203.0.113.5 at 14:02", ["complaint: 203.0.113.5 at 14:02", "could be any of a hundred laptops"], "unless the router logged its translations, with the right time"]
```

```mermaid
flowchart LR
  C["complaint: 203.0.113.5 at 14:02"] --> H["could be any of a hundred laptops"]
  C --> L["unless the router logged its translations, with the right time"]
```

<details class="deeper"><summary>Going deeper: protocols that carry addresses inside the payload</summary>

NAT rewrites the IP and TCP/UDP headers, but some protocols also write an address *inside* their
messages. The classic case is the File Transfer Protocol (FTP): in active mode the client sends a
`PORT 192,168,1,10,200,15` command telling the server which address and port to connect back to.
The server sees a private address it can't reach. Voice signaling (the Session Initiation
Protocol, SIP) has the same problem, and RFC 3022 says NAT also breaks end-to-end IPsec assumptions.

Routers fix this with an **Application Layer Gateway (ALG)**, a helper that reads the payload,
rewrites the embedded address, and pre-creates the row for the expected return connection. Linux
does it with the `nf_conntrack_ftp` and `nf_nat_ftp` modules. ALGs only work on plain text. Once
the control channel is encrypted (FTP or SIP inside Transport Layer Security, TLS), the router
can't see the address. That is one reason modern protocols avoid embedding addresses at all.

Changing a checksum is part of every rewrite. The IPv4 header checksum covers the address, and the
TCP and UDP checksums cover a **pseudo-header** that includes both addresses, so NAT must update
all of them. It does so incrementally (RFC 1624) rather than recomputing over the whole packet.

</details>

```quiz
question: "Why can't someone on the Internet open a connection to a laptop behind PAT, without any extra setup?"
choices:
  - text: "PAT rows are only made by traffic going out, so an incoming connection matches no row and is dropped"
    correct: true
    why: "The router has no way to know which inside host a fresh inbound packet is for. A static NAT entry or port forward supplies that row."
  - text: "Private addresses refuse incoming TCP"
    why: "Hosts with private addresses accept connections fine; the packet just never gets past the router."
  - text: "An access control list on the router blocks it"
    why: "No access control list is needed for this: the missing translation alone stops it."
```

## Filtering traffic: ACLs

An **Access Control List (ACL)** is an ordered list of rules, each saying "permit" or "deny" for
traffic that matches it. A rule can match on the source and destination addresses, the protocol,
and the ports. A router applies an ACL to an interface, in one direction: traffic coming **in**, or
traffic going **out**.

The router reads the list from the top and stops at the **first** rule that matches. Order matters:
a broad rule above a narrow one **shadows** it, and the narrow rule never runs. And at the bottom of
every list sits an invisible rule, the **implicit deny**: anything that matched nothing is dropped. That is how Cisco IOS works ([Cisco ACL guide](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-17/configuration_guide/sec/b_1717_sec_9500_cg/configuring_ipv4_acls.html)); other platforms differ, and the ACLs lab shows one that accepts by default.

```play
zoom: next
say: >-
  An Access Control List, or ACL, is an ordered list of rules, each saying permit or deny for traffic that
  matches it. A rule can match on the source and destination addresses, the protocol, and the ports. A router
  applies an ACL to an interface, in one direction: traffic coming in, or traffic going out. The router reads
  the list from the top, and stops at the first rule that matches, permit or deny. If a rule doesn't match, it
  tries the next one. On Cisco-style routers, at the bottom of the list sits an invisible rule, the implicit
  deny: anything that matched nothing is dropped.
mark: [["rule 10: matches?", "rule 20: matches?"], ~, packet, ["rule 10: matches?", "rule 10 decides: permit or deny, and stop"], "rule 20: matches?", "no match: implicit deny"]
```

```mermaid
flowchart LR
  P["packet"] --> R1{"rule 10: matches?"}
  R1 -- yes --> A1["rule 10 decides: permit or deny, and stop"]
  R1 -- no --> R2{"rule 20: matches?"}
  R2 -- yes --> A2["rule 20 decides: permit or deny, and stop"]
  R2 -- no --> D["no match: implicit deny"]
```

```play
zoom: next
say: >-
  Here is a list with three written rules, and the hidden one below them. Rule 10 permits TCP from anywhere
  to 192.168.20.10, port 443. Rule 20 denies anything from 10.0.0.0 slash 8. Rule 30 permits anything from
  192.168.10.0 slash 24. And the hidden last rule denies everything else. It's like a guest list at a door,
  read from the top. The first line with your name decides; if your name isn't there at all, you don't get
  in.
mark: [["10", "20", "30", "(hidden)"], ["10", "permit TCP from anywhere to 192.168.20.10 port 443"], ["20", "deny anything from 10.0.0.0/8"], ["30", "permit anything from 192.168.10.0/24"], ["(hidden)", "deny everything else"], (none), ["(hidden)", "deny everything else"]]
```

| Rule | Says |
|---|---|
| 10 | permit TCP from anywhere to `192.168.20.10` port 443 |
| 20 | deny anything from `10.0.0.0/8` |
| 30 | permit anything from `192.168.10.0/24` |
| (hidden) | deny everything else |

It's like a guest list at a door, read from the top. The first line with your name decides; if
your name isn't there at all, you don't get in.

<details class="deeper"><summary>Going deeper: what an ACL rule can match, and where it lives in the router</summary>

A rule is a set of conditions that must *all* be true. The usual fields are:

| Field | Header and size | Example |
|---|---|---|
| Source and destination address | IPv4 header, 32 bits each | `10.0.0.0/8` matches the first 8 bits |
| Protocol | IPv4 header, 8 bits | 6 = TCP, 17 = UDP, 1 = ICMP |
| Source and destination port | TCP/UDP header, 16 bits each | `eq 443`, `range 1024 65535` |
| TCP flags | TCP header, 8 flag bits | `established` = acknowledgment (ACK) or reset (RST) set |
| ICMP type and code | ICMP header, 8 bits each | type 8 = echo request |
| Differentiated Services Code Point (DSCP) | IPv4 header, 6 bits | `46` = voice |

Addresses are matched with a prefix length (`/8`) on many platforms; classic Cisco IOS (Internetwork Operating System) uses a
**wildcard mask**, the inverse (`0.255.255.255`), where a 0 bit must match and a 1 bit is "don't care".

**Fragments** are a trap. Only the first fragment of a packet carries the TCP or UDP header, so a
rule that matches a port can't judge the later fragments. Platforms either let non-first fragments
through on the address match alone, or offer a "fragment" match so you can decide explicitly.

**Where the list runs.** On a hardware router, ACLs are compiled into Ternary Content-Addressable
Memory (TCAM), a memory that compares a packet against every rule at once, so a long list costs no extra
time per packet. TCAM is small, though, and a list too big to fit can't be installed as it
stands. On a Linux router, the kernel's netfilter checks rules one by one in order. So there, a
very long list costs central processing unit (CPU) time for every packet.

</details>

```play
show: next
say: >-
  Now three packets meet that list, applied inbound on the router's interface facing the senders. First,
  172.16.0.9 sends TCP to 192.168.20.10, port 443. Rule 10 matches first, so it's permitted, and the router
  stops reading. Next, 10.1.1.5 sends a ping to the same server. Rule 10 doesn't match, because it isn't TCP
  443; rule 20 matches 10.0.0.0 slash 8, and denies it. Then 172.16.0.9 sends a ping. It matches none of
  rules 10, 20 or 30, so the hidden last rule, the implicit deny, drops it.
card: [0, 1, ~, 2, ~, 3, ~]
mark: [[172.16.0.9, 10.1.1.5, 192.168.10.7], 172.16.0.9, "172.16.0.9 → .20.10:443", 10.1.1.5, "10.1.1.5 ping", 172.16.0.9, "172.16.0.9 ping"]
```

```show
title: First match wins, then the implicit deny
text: Three packets meet the ACL from the table above, applied inbound on the router's interface facing the senders.
simplifies: Each packet is checked against the four rules in one step; the senders are drawn as three hosts.
stage:
  nodes:
    a: {at: [40, 30], kind: host, label: 172.16.0.9}
    b: {at: [40, 130], kind: host, label: 10.1.1.5}
    c: {at: [40, 230], kind: host, label: 192.168.10.7}
    rtr: {at: [260, 130], label: router}
    srv: {at: [480, 130], kind: host, label: 192.168.20.10}
  links: [a-rtr, b-rtr, c-rtr, rtr-srv]
tables:
  "router: which rule decided":
    columns: [packet, rule, action]
    rows: []
simulate:
  - caption: "172.16.0.9 sends TCP to 192.168.20.10 port 443. Rule 10 matches first, so it's permitted and the router stops reading."
    send: [{path: [a, rtr, srv], label: "TCP :443", color: "#e8590c"}]
    tables: {"router: which rule decided": {set: [["172.16.0.9 → .20.10:443", 10, permit]]}}
  - caption: "10.1.1.5 sends a ping to the same server. Rule 10 doesn't match (not TCP 443); rule 20 matches 10.0.0.0/8 and denies it."
    send: [{path: [b, rtr, srv], label: ping, color: "#e8590c", drop: "rule 20 deny"}]
    tables: {"router: which rule decided": {set: [["10.1.1.5 ping", 20, deny]]}}
  - caption: "172.16.0.9 sends a ping. It matches none of rules 10, 20 or 30, so the hidden last rule, the implicit deny, drops it."
    send: [{path: [a, rtr, srv], label: ping, color: "#e8590c", drop: implicit deny}]
    tables: {"router: which rule decided": {set: [["172.16.0.9 ping", "(hidden)", deny]]}}
```

A broad rule above a narrow one shadows it. Here rule 20 never runs:

```play
zoom: next
think: 4
wait: 1
say: >-
  Order matters. A broad rule above a narrow one shadows it, and the narrow rule never runs. Here, rule 10
  permits anything from 10.0.0.0 slash 8. Rule 20 denies anything from 10.1.1.5. What happens to traffic from
  10.1.1.5?
mark: [(none), ~, ["10", permit, "anything from 10.0.0.0/8"], ["20", deny, "anything from 10.1.1.5"], ["10", permit, "anything from 10.0.0.0/8", "20", deny, "anything from 10.1.1.5"]]
```

| Rule | Action | Matches |
|---|---|---|
| 10 | permit | anything from `10.0.0.0/8` |
| 20 | deny | anything from `10.1.1.5` |

```play
zoom: same
say: >-
  It's permitted. Rule 10 matches first, and the router stops reading, so rule 20 is shadowed. Routes use the
  longest match; ACLs don't, and order is all that counts. A narrow deny must sit above the broad permit that
  covers it.
mark: [["10", permit, "anything from 10.0.0.0/8"], ["10", permit, "anything from 10.0.0.0/8", "20", deny, "anything from 10.1.1.5"], (none), ["10", permit, "anything from 10.0.0.0/8", "20", deny, "anything from 10.1.1.5"]]
```

```quiz
question: "A list says: rule 10 permit anything from 10.0.0.0/8; rule 20 deny anything from 10.1.1.5. What happens to traffic from 10.1.1.5?"
choices:
  - text: "It's permitted: rule 10 matches first and the router stops reading, so rule 20 is shadowed"
    correct: true
    why: "ACLs are first match. A narrow deny must sit above the broad permit that covers it."
  - text: "It's denied, because the more specific rule wins"
    why: "Routes use longest match; ACLs don't. Order is all that counts."
  - text: "It's denied by the implicit deny"
    why: "The implicit deny only catches traffic that matched no rule; this matched rule 10."
```

## Stateless and stateful

A plain ACL is **stateless**: it judges every packet on its own, with no memory. That makes return
traffic awkward. If inside hosts may browse the web, the replies coming back in must be permitted
too, and a stateless list can only guess which packets are replies.

A **stateful** filter, the heart of every firewall, remembers each conversation that was let out,
and lets in only packets that belong to one. A reply from the web server is allowed; the same
packet arriving out of nowhere isn't.

**How a stateless list copes.** It permits "replies" by looking at the header: for TCP, a packet
with the ACK flag set (Cisco calls this `established`) can't be the opening synchronize (SYN) of a
new connection, so letting ACK packets in blocks new inbound connections while allowing replies. A
stranger can still send a packet with ACK set; the inside host just answers with a reset. For UDP
there is no flag to look at, so a stateless list must open the whole port range.

```play
zoom: next
say: >-
  A plain ACL is stateless: it judges every packet on its own, with no memory. That makes return traffic
  awkward. If inside hosts may browse the web, the replies coming back in must be permitted too, and a
  stateless list can only guess which packets are replies. For TCP, it looks at the header. A packet with
  the acknowledgment flag, ACK, set, which Cisco calls established, can't be the opening synchronize, or
  SYN, of a new connection. So letting ACK packets in allows the replies, and blocks new inbound
  connections. A stranger can still send a packet with ACK set; the inside host just answers with a reset.
  For UDP there is no flag to look at, so a stateless list must open the whole port range.
mark: ["packet coming in", ~, ~, "TCP or UDP?", "ACK flag set? (established)", ["let in as a reply", "blocked: could be a new connection"], "let in as a reply", "no flag to look at: open the whole port range"]
```

```mermaid
flowchart LR
  P["packet coming in"] --> T{"TCP or UDP?"}
  T -- TCP --> K{"ACK flag set? (established)"}
  K -- yes --> R["let in as a reply"]
  K -- no --> N["blocked: could be a new connection"]
  T -- UDP --> U["no flag to look at: open the whole port range"]
```

**How a stateful filter remembers.** It keeps a **connection table**: one entry per conversation,
holding the 5-tuple (protocol, both addresses, both ports) and a state such as *new* or
*established*. A packet that matches an entry, in either direction, is let through without reading
the rule list again.

```play
show: next
say: >-
  A stateful filter, the heart of every firewall, remembers each conversation that was let out, and lets in only
  packets that belong to one. Here an inside host opens a connection to a web server. The filter lets it out,
  and remembers the conversation in its connection table. A real entry holds the five-tuple, the protocol, both
  addresses and both ports, and a state such as new or established; here it's cut down to the two ends. The
  reply matches that entry, so it's let in, without reading the rule list again. Now a stranger sends a packet
  dressed as a web reply, from source port 443. A stateless list allowing replies from port 443 would let it in.
  The stateful filter finds no matching conversation, and drops it.
card: [0, 1, ~, ~, 2, 3, ~, ~]
mark: [stateful filter, [inside 192.168.10.7, web 198.51.100.7], stateful filter, ["192.168.10.7:51000", "198.51.100.7:443"], ["192.168.10.7:51000", "198.51.100.7:443"], stranger, ~, stateful filter]
```

```show
title: Stateless guesses, stateful remembers
text: An inside host browses a web server. Then a packet that looks like a reply arrives out of nowhere.
simplifies: One TCP conversation, shown as one request and one reply; the firewall's table is cut down to the fields that matter.
stage:
  nodes:
    pc: {at: [40, 130], kind: host, label: inside 192.168.10.7}
    fw: {at: [260, 130], label: stateful filter}
    web: {at: [480, 40], kind: host, label: web 198.51.100.7}
    atk: {at: [480, 220], kind: host, label: stranger}
  links: [pc-fw, fw-web, fw-atk]
tables:
  "filter: conversations it let out":
    columns: [inside, remote]
    rows: []
simulate:
  - caption: The inside host opens a connection to the web server. The filter lets it out and remembers the conversation.
    send: [{path: [pc, fw, web], label: "SYN :443", color: "#e8590c"}]
    tables: {"filter: conversations it let out": {set: [["192.168.10.7:51000", "198.51.100.7:443"]]}}
  - caption: The reply belongs to a remembered conversation, so it's let in.
    send: [{path: [web, fw, pc], label: "reply from :443", color: "#c2255c"}]
  - caption: A stranger sends a packet dressed as a web reply, source port 443. A stateless list allowing replies from port 443 would let it in; the stateful filter finds no matching conversation and drops it.
    send: [{path: [atk, fw, pc], label: "fake reply from :443", color: "#c92a2a", drop: no conversation}]
```

```quiz
question: "Why is return traffic awkward for a stateless ACL?"
choices:
  - text: "It judges each packet alone, so it can only guess from addresses and ports which packets are replies"
    correct: true
    why: "With no memory of what was let out, it must permit anything that looks like a reply, which a stranger can fake."
  - text: "Stateless ACLs can't match ports"
    why: "They match ports fine; what they lack is memory of conversations."
  - text: "Stateless ACLs only work outbound"
    why: "They can be applied in either direction; direction isn't the problem."
```

## Logging in safely: SSH

Every device has to be managed: someone logs in to change it or look at it. The old way, Telnet,
sends everything in plain text, passwords included, so anyone on the path can read them (the SSH architecture, [RFC 4251 §4.1](https://www.rfc-editor.org/rfc/rfc4251.html#section-4.1), contrasts SSH with "telnet" and rlogin). **Secure
Shell (SSH)** encrypts the whole session and proves the device is the one you meant to reach. Files
travel the same safe way, with the Secure Copy Protocol (SCP) or the SSH File Transfer Protocol
(SFTP).

<details class="deeper"><summary>Going deeper: the three layers of SSH</summary>

SSH version 2 (RFC 4251) runs over TCP port 22 and is built in three layers:

1. **Transport (RFC 4253).** The two ends swap version strings (`SSH-2.0-OpenSSH_9.6`), list the
   algorithms they support, and run a **key exchange**, a Diffie-Hellman exchange such as
   `curve25519-sha256`. Recent OpenSSH prefers a hybrid with a post-quantum method:
   `sntrup761x25519-sha512@openssh.com` in OpenSSH 9.0 to 9.9 (such as the 9.6 above), and
   `mlkem768x25519-sha256` since OpenSSH 10.0. Both sides end up with the same secret without ever sending it.
   The server signs the exchange with its **host key**; the client checks that key against its
   `known_hosts` file. A changed host key is the warning `REMOTE HOST IDENTIFICATION HAS CHANGED`,
   which means either a rebuilt device or someone in the middle.
2. **User authentication (RFC 4252).** Inside the encrypted tunnel, the user proves who they are:
   by password, or by **public key**, where the client signs a challenge with a private key the
   server never sees.
3. **Connection (RFC 4254).** One encrypted tunnel carries many **channels**: an interactive shell,
   a file transfer (SFTP is a subsystem on a channel), or a forwarded port.

SSH version 1 is obsolete: OpenSSH describes itself as "a 100% complete SSH protocol 2.0 implementation" ([OpenSSH 10.0 notes](https://www.openssh.org/txt/release-10.0)), and a device should accept version 2 only.

</details>

```play
show: next
say: >-
  Every device has to be managed: someone logs in to change it or look at it. Here an engineer logs in to a
  router, while someone captures traffic on a switch port in between. The old way, Telnet, sends everything
  in plain text, passwords included. So anyone who captures the traffic can read them. Secure Shell, or
  SSH, encrypts the whole session, and proves the device is the one you meant to reach. First, the two ends
  agree on encryption keys, and the router proves its identity. Everything after that is encrypted, so the
  capture sees only scrambled bytes.
card: [0, ~, 1, ~, ~, 2, 3]
mark: [[engineer, router], capture, engineer, capture, router, [engineer, router], capture]
```

```show
title: Telnet versus SSH on the same path
text: An engineer logs in to a router while someone captures on a switch port in between.
simplifies: The SSH key exchange is shown as one step; the password is the only secret drawn.
stage:
  nodes:
    eng: {at: [40, 130], kind: host, label: engineer}
    sw: {at: [250, 130], kind: switch}
    rtr: {at: [460, 130], label: router}
    spy: {at: [250, 240], kind: host, label: capture}
  links: [eng-sw, sw-rtr, sw-spy]
simulate:
  - caption: With Telnet, the username and password cross the wire as plain text. Anyone who captures the traffic can read them.
    send:
      - {path: [eng, sw, rtr], label: "telnet: password hunter2", color: "#c92a2a"}
      - {path: [eng, sw, spy], label: "copy: hunter2", color: "#c92a2a", at: 0.4}
  - caption: With SSH, the two ends first agree on encryption keys, and the router proves it's the device the engineer meant to reach.
    send:
      - {path: [eng, sw, rtr], label: SSH key exchange, color: "#1c7ed6"}
      - {path: [rtr, sw, eng], label: host key proof, color: "#1c7ed6", at: 1.4}
  - caption: Everything after that is encrypted. The capture sees only scrambled bytes.
    send:
      - {path: [eng, sw, rtr], label: "SSH: encrypted", color: "#2b8a3e"}
      - {path: [eng, sw, spy], label: "copy: unreadable", color: "#2b8a3e", at: 0.4}
```

The session on that card is built in the three layers from Going deeper, above:

```play
zoom: next
say: >-
  SSH version 2 runs over TCP port 22, and is built in three layers. The transport layer lists the
  algorithms both ends support, and runs a key exchange, so both sides end up with the same secret without
  ever sending it. The server signs that exchange with its host key, and the client checks the key against
  its known hosts file. A changed host key raises the warning "remote host identification has changed",
  which means either a rebuilt device, or someone in the middle. Then, inside the encrypted tunnel, the user
  proves who they are: by password, or by public key, where the client signs a challenge with a private key
  the server never sees. Last, one tunnel carries many channels: an interactive shell, a file transfer, or a
  forwarded port. Files travel the same safe way, with the Secure Copy Protocol, SCP, or the SSH File
  Transfer Protocol, SFTP.
mark: [["1. Transport: key exchange, host key", "2. User authentication: password or public key", "3. Connection: channels for a shell, a file transfer, a forwarded port"], "1. Transport: key exchange, host key", ~, ~, "2. User authentication: password or public key", "3. Connection: channels for a shell, a file transfer, a forwarded port", ~]
```

```mermaid
flowchart LR
  T["1. Transport: key exchange, host key"] --> U["2. User authentication: password or public key"]
  U --> C["3. Connection: channels for a shell, a file transfer, a forwarded port"]
```

```quiz
question: "What does SSH give you that Telnet doesn't?"
choices:
  - text: "An encrypted session, and proof that the device is the one you meant to reach"
    correct: true
    why: "SSH encrypts everything, passwords included, and checks the server's host key."
  - text: "Faster typing on slow links"
    why: "SSH adds a little overhead; the point is security, not speed."
  - text: "Automatic logins without a password"
    why: "Keys can replace passwords, but that's a feature on top; Telnet's problem is plain text."
```

## Who are you, and what may you do? AAA

A username and password stored on each device, a **local user**, works for one box. With five
hundred boxes, adding a new engineer or removing one who left means five hundred changes.
**Authentication, Authorization and Accounting (AAA)** moves those decisions to a central server:

- **Authentication:** who are you? Check the password once, centrally.
- **Authorization:** what may you do? Look at everything, or change it too?
- **Accounting:** what did you do? A record of each login and command.

```play
zoom: next
say: >-
  A username and password stored on each device, a local user, works for one box. With five hundred boxes,
  adding a new engineer, or removing one who left, means five hundred changes. Authentication, Authorization
  and Accounting, or AAA, moves those decisions to a central server. Then removing an engineer is one change,
  their account on the server, and it removes them everywhere at once.
mark: [on each device (local users), [on each device (local users), "five hundred changes, with five hundred boxes"], on a central AAA server, [on a central AAA server, "one change: their account on the server"]]
```

| Where accounts live | To add or remove one engineer |
|---|---|
| on each device (local users) | five hundred changes, with five hundred boxes |
| on a central AAA server | one change: their account on the server |

```play
zoom: next
say: >-
  Here is one login with AAA. An engineer logs in to a router as alex. Authentication asks who you are: the
  router doesn't check the password itself, it asks the AAA server once, centrally. Authorization asks what
  you may do: look at everything, or change it too. Here the server says yes, and that alex may change the
  configuration. The router lets alex in. Accounting records what you did, each login and command: here,
  that alex logged in at 9:14.
mark: [[engineer, router, AAA server], log in as alex, "is alex's password right?", "yes, may change config", ~, welcome, "alex logged in at 09:14"]
```

```mermaid
sequenceDiagram
  participant E as engineer
  participant R as router
  participant A as AAA server
  E->>R: log in as alex
  R->>A: is alex's password right?
  A->>R: yes, may change config
  R->>E: welcome
  R->>A: alex logged in at 09:14
```

Two protocols carry the questions to the server. The **Remote Authentication Dial-In User Service
(RADIUS)** also serves Wi-Fi and remote-access logins. The **Terminal Access Controller
Access-Control System Plus (TACACS+)** is, in its standard's words, "widely deployed" for device administration and can approve each command
separately ([RFC 8907](https://www.rfc-editor.org/rfc/rfc8907.html)).

```play
zoom: next
say: >-
  Two protocols carry the questions to the server. The Remote Authentication Dial-In User Service, RADIUS, is
  also used for Wi-Fi and remote-access logins. It runs over UDP ports 1812 and 1813. The Terminal Access
  Controller Access-Control System Plus, TACACS plus, began as a general AAA protocol, is now mainly used for
  device administration, and can approve each command separately. It runs over TCP port 49.
mark: [[RADIUS, TACACS+], [RADIUS, "device, Wi-Fi and remote-access logins", "UDP 1812 and 1813"], ~, [TACACS+, "mainly device administration; can approve each command separately", "TCP 49"], ~]
```

| Protocol | Used for | Transport |
|---|---|---|
| RADIUS | device, Wi-Fi and remote-access logins | UDP 1812 and 1813 |
| TACACS+ | mainly device administration; can approve each command separately | TCP 49 |

If the server can't be reached, nobody could log in, including the engineer sent to fix it. So
devices keep a **fallback**: a local emergency account that only works when AAA is down.

<details class="deeper"><summary>Going deeper: RADIUS and TACACS+ side by side</summary>

| | RADIUS | TACACS+ |
|---|---|---|
| Standard | RFC 2865 (authentication), RFC 2866 (accounting) | RFC 8907 (2020, documenting a protocol first drafted in 1998) |
| Transport | UDP 1812 and 1813 (old servers: 1645/1646) | TCP 49 |
| What's hidden | passwords such as User-Password, hidden with the shared secret | the message body, obfuscated (RFC 8907 says this is not modern encryption) |
| Authentication and authorization | one reply does both | separate exchanges, so each command can be authorized |
| Typical use | Wi-Fi, virtual private network (VPN) and network access; device logins too | device administration |

Both rely on a **shared secret** configured on the device and the server. A wrong secret is a
common fault. With RADIUS the server decodes the password wrongly and rejects it, and the device
can't verify the server's reply, which RFC 2865 says it must silently discard; on the device it can
look like a server that never answers.

**The fallback rule.** On Cisco IOS, and on devices that copy its model, a device tries the
next method in its list only when the server gives no response or an error. A server
that answers "reject" is final: authentication stops and no other method is tried ([Cisco IOS, Configuring Authentication](https://www.cisco.com/en/US/docs/ios-xml/ios/sec_usr_aaa/configuration/15-0sy/sec-cfg-authentifcn.html)).

</details>

```play
show: next
say: >-
  On the stage, the same login runs between the engineer, the router and the AAA server. The router asks the
  server, and the server says yes. The router lets alex in, and records the login on the server. But if the
  server can't be reached, nobody could log in, including the engineer sent to fix it. So devices keep a
  fallback: a local emergency account that only works when AAA is down.
card: [0, 1, 2, 3, ~]
mark: [[engineer, router, AAA server], AAA server, router, AAA server, local fallback]
```

```show
title: A central login, and the fallback when AAA is down
text: An engineer logs in to a router that asks a central AAA server.
simplifies: The protocol (RADIUS or TACACS+) is drawn as plain questions and answers.
stage:
  nodes:
    eng: {at: [40, 130], kind: host, label: engineer}
    rtr: {at: [260, 130], label: router}
    aaa: {at: [480, 130], kind: host, label: AAA server}
  links: [eng-rtr, rtr-aaa]
simulate:
  - caption: alex logs in. The router doesn't check the password itself; it asks the AAA server (authentication) and what alex may do (authorization).
    send:
      - {from: eng, to: rtr, label: login alex, color: "#e8590c"}
      - {from: rtr, to: aaa, label: "alex's password ok?", color: "#1c7ed6", at: 0.8}
      - {from: aaa, to: rtr, label: "yes, may configure", color: "#2b8a3e", at: 1.6}
  - caption: The router lets alex in and records the login on the server (accounting).
    send:
      - {from: rtr, to: eng, label: welcome, color: "#c2255c"}
      - {from: rtr, to: aaa, label: "alex in at 09:14", color: "#1c7ed6", at: 0.4}
  - caption: The AAA server goes down. The router's question gets no answer, so it falls back to its local emergency account, which an engineer can still use.
    links: {rtr:aaa: down}
    send: [{from: rtr, to: aaa, label: "password ok?", color: "#1c7ed6", drop: AAA unreachable}]
    ports: {rtr:eng: {text: local fallback, tone: warn}}
```

```quiz
question: "An engineer leaves the company. With AAA, how many devices must you change to remove their access?"
choices:
  - text: "One: their account on the central AAA server"
    correct: true
    why: "Every device asks the AAA server, so removing the account there removes it everywhere at once."
  - text: "Every device, one by one"
    why: "That's the local-user problem AAA solves."
  - text: "None, the account expires by itself"
    why: "Accounts don't expire unless someone sets that up; removing it centrally is one change."
```

## Keeping time: NTP

Logs from twenty devices are only useful if their clocks agree. If one router is four minutes slow,
its "link down" appears after the outage it caused, and you chase the wrong box. Certificates and
some logins also fail when a clock is far off.

The **Network Time Protocol (NTP)** keeps clocks in step by asking a time server, and correcting for
how long the question took to travel. Servers are arranged in **strata**: stratum 1 is synchronized directly to a
reference clock such as a GPS receiver, stratum 2 asks stratum 1, and so on ([RFC 5905](https://www.rfc-editor.org/rfc/rfc5905.html)). Setting every device to the same
time zone, or to universal time, makes their logs line up.

NTP uses UDP port 123. By default a client asks every 64 to 1,024 seconds (about 17 minutes at most),
lengthening the interval as its clock proves steady ([ntpd poll process](https://www.ntp.org/documentation/4.2.8-series/poll/)). It **slews** small errors: it runs the clock
slightly fast or slow until it catches up, with no jump. Only a large error is
**stepped**, which means set in one jump (over 128 ms in the reference `ntpd`). A clock that has
never synchronized reports stratum 16, which means "don't trust me".

```play
zoom: next
say: >-
  Logs from twenty devices are only useful if their clocks agree. If one router is four minutes slow, its link
  down appears after the outage it caused, and you chase the wrong box. Certificates and some logins also fail
  when a clock is far off. Devices are normally set to the same time zone, or to universal time, so their logs
  line up. The Network Time Protocol, NTP, keeps clocks in step by asking a time server, over UDP port 123. By
  default, a client asks every 64 to 1,024 seconds, about 17 minutes at most. It slews small errors: it runs the
  clock slightly fast or slow until it catches up, with no jump. Only a large error is stepped, set in one jump:
  over 128 milliseconds, in the reference ntpd. And a clock that has never synchronized reports stratum 16,
  which means "don't trust me".
mark: [[Why it matters, "logs from many devices only line up if their clocks agree"], ~, [What else fails, "certificates and some logins, when a clock is far off"], [Time zone, "the same on every device, or universal time"], [Port, UDP 123], [How often, "every 64 to 1,024 s by default (about 17 minutes at most)"], [Small error, "slewed: run slightly fast or slow until caught up"], [Large error, "stepped: set in one jump (over 128 ms in ntpd)"], [Never synchronized, "reports stratum 16: \"don't trust me\""]]
```

| Topic | What NTP does |
|---|---|
| Why it matters | logs from many devices only line up if their clocks agree |
| What else fails | certificates and some logins, when a clock is far off |
| Time zone | the same on every device, or universal time |
| Port | UDP 123 |
| How often | every 64 to 1,024 s by default (about 17 minutes at most) |
| Small error | slewed: run slightly fast or slow until caught up |
| Large error | stepped: set in one jump (over 128 ms in `ntpd`) |
| Never synchronized | reports stratum 16: "don't trust me" |

```play
show: next
say: >-
  Time servers are arranged in strata. Stratum 1 is wired to an atomic or satellite clock; stratum 2 asks
  stratum 1, and so on. NTP corrects for how long the question takes to travel, using four timestamps. The
  router sends a request, stamped with its own time. That's t1, 100 milliseconds on the router's clock. The
  server notes t2, 350, when the request arrives, and t3, 351, when it answers. The answer reaches the
  router at its own t4. That's 121 milliseconds. The round trip took 121 minus 100, minus the server's own
  351 minus 350: 20 milliseconds, so about 10 each way, assuming the trip takes the same time each way. The
  offset is t2 minus t1, plus t3 minus t4, divided by two. That's 250 plus 230, over two: 240
  milliseconds. The router's clock is 240 milliseconds slow, and NTP steers it forward. The router is now
  stratum 3.
card: [0, 1, ~, 2, ~, ~, 3, ~, ~, 4, ~, ~, ~]
mark: [[stratum 2, stratum 1 (GPS)], [stratum 1 (GPS), stratum 2], (none), router, [t1 sent, "100"], [t2 received, "350", t3 answered, "351"], router, [t4 arrived, "121"], [t1 sent, "100", t2 received, "350", t3 answered, "351", t4 arrived, "121", delay, 20 ms], router, [offset, +240 ms], ~, router]
```

```show
title: NTP corrects for the trip
text: A router asks a stratum 2 time server, which itself follows a stratum 1 server.
simplifies: The four timestamps are rounded to whole milliseconds, and the network delay is assumed to be the same each way.
stage:
  nodes:
    rtr: {at: [40, 130], label: router}
    s2: {at: [260, 130], kind: host, label: stratum 2}
    s1: {at: [480, 130], kind: host, label: stratum 1 (GPS)}
  links: [rtr-s2, s2-s1]
tables:
  "router: one NTP exchange":
    columns: [timestamp, value]
    rows: []
simulate:
  - caption: The stratum 2 server has already set its clock by asking stratum 1, which is wired to a satellite clock.
    send:
      - {from: s2, to: s1, label: "time?", color: "#1c7ed6"}
      - {from: s1, to: s2, label: time, color: "#2b8a3e", at: 0.8}
  - caption: The router sends a request at its own time t1 = 100 ms. The server notes t2 = 350 ms when it arrives and t3 = 351 ms when it answers.
    send: [{from: rtr, to: s2, label: "t1 = 100", color: "#1c7ed6"}]
    tables: {"router: one NTP exchange": {set: [[t1 sent, 100], [t2 received, 350], [t3 answered, 351]]}}
  - caption: The answer arrives at the router's t4 = 121 ms. The round trip took (121 − 100) − (351 − 350) = 20 ms, so about 10 ms each way.
    send: [{from: s2, to: rtr, label: "t2, t3", color: "#2b8a3e"}]
    tables: {"router: one NTP exchange": {set: [[t4 arrived, 121], [delay, 20 ms]]}}
  - caption: "Offset = ((t2 − t1) + (t3 − t4)) ÷ 2 = (250 + 230) ÷ 2 = 240 ms. The router's clock is 240 ms slow, and NTP steers it forward. The router is now stratum 3."
    tables: {"router: one NTP exchange": {set: [[offset, "+240 ms"]]}}
```

```quiz
question: "Why does NTP measure the round trip instead of just reading the server's time from the reply?"
choices:
  - text: "The reply spends time traveling; without correcting for that, the client would set itself behind by the trip"
    correct: true
    why: "NTP uses the four timestamps to work out the delay and remove it, assuming the trip takes the same time each way."
  - text: "To check the server is still alive"
    why: "Any reply proves that; the timestamps are there to correct for travel time."
  - text: "To pick the fastest stratum"
    why: "Delay helps choose between servers, but its main job is correcting the clock."
```

## Reporting events: syslog

When something happens on a device, a link going down or a login failing, it writes a message.
**Syslog** is the standard way to send those messages to a central log server, so you can search
one place instead of logging in to every box. Each message carries a **severity** from 0 to 7, and
a **facility** saying which part of the device it came from.

```play
zoom: next
say: >-
  When something happens on a device, a link going down or a login failing, it writes a message. Syslog is
  the standard way to send those messages to a central log server, so you can search one place instead of
  logging in to every box. Each message carries a severity from 0 to 7, and a facility saying which part of
  the device it came from. Zero is emergency: the device is unusable. One, alert: act now, a database on the
  device is corrupt. Two, critical: a power supply has failed. Three, error: an interface's hardware fault.
  Four, warning: an interface is dropping packets. Five, notice: a link went down. Six, informational: an
  engineer logged in. And seven, debug: step-by-step detail, only while fixing. Lower is worse. So a log
  server set to keep severity 4 and below keeps warnings, and everything more serious.
mark: [(none), ~, ["0", "1", "2", "3", "4", "5", "6", "7"], ["0", "emergency", "the device is unusable"], ["1", "alert", "act now: a database on the device is corrupt"], ["2", "critical", "a power supply has failed"], ["3", "error", "an interface's hardware fault"], ["4", "warning", "an interface is dropping packets"], ["5", "notice", "a link went down"], ["6", "informational", "an engineer logged in"], ["7", "debug", "step-by-step detail, only while fixing"], ["0", "7"], ["0", "emergency", "the device is unusable", "1", "alert", "act now: a database on the device is corrupt", "2", "critical", "a power supply has failed", "3", "error", "an interface's hardware fault", "4", "warning", "an interface is dropping packets"]]
```

| Severity | Name | Example |
|---|---|---|
| 0 | emergency | the device is unusable |
| 1 | alert | act now: a database on the device is corrupt |
| 2 | critical | a power supply has failed |
| 3 | error | an interface's hardware fault |
| 4 | warning | an interface is dropping packets |
| 5 | notice | a link went down |
| 6 | informational | an engineer logged in |
| 7 | debug | step-by-step detail, only while fixing |

Lower is worse. A log server set to keep severity 4 and below keeps warnings and everything more
serious.

The standard message format, RFC 5424, came in 2009, long after syslog itself (see Introduction).

```play
zoom: same
say: >-
  Now suppose a log server keeps severity 3 and below. A "link went down" message, at severity 5, isn't
  kept. Five is less serious than 3, and only 3, 2, 1 and 0 are kept. The filter goes by severity only,
  whatever the message is about.
mark: [["0", "emergency", "the device is unusable", "1", "alert", "act now: a database on the device is corrupt", "2", "critical", "a power supply has failed", "3", "error", "an interface's hardware fault"], ["5", "notice", "a link went down"], ["0", "emergency", "the device is unusable", "1", "alert", "act now: a database on the device is corrupt", "2", "critical", "a power supply has failed", "3", "error", "an interface's hardware fault"], ~]
```

<details class="deeper"><summary>Going deeper: what a syslog message looks like on the wire</summary>

A syslog message starts with a **priority** value in angle brackets: facility × 8 + severity. A
link-down notice (severity 5) from facility `local7` (23) is `<189>`, since 23 × 8 + 5 = 189. The
modern format (RFC 5424) then carries a version, a full timestamp with time zone, the hostname,
the application name, a process id, a message id, optional structured data, and the text:

`<189>1 2026-12-06T09:14:03.120Z r1 kernel - - - e1-2 link down`

The older Berkeley Software Distribution (BSD) format (RFC 3164) is the one that standard describes as observed behavior:
`<189>Dec  6 09:14:03 r1 kernel: e1-2 link down`. It has no year and no time zone ([RFC 3164 §5.1](https://www.rfc-editor.org/rfc/rfc3164.html#section-5.1)). That is why
logs from devices in different zones don't line up.

Syslog traditionally travels as UDP port 514. There is no acknowledgment, so a message lost on a
congested link is gone, and the message is in clear text. When you need delivery and privacy,
RFC 5425 carries it over TLS on TCP port 6514.

</details>

```play
show: next
say: >-
  Here a router sends three messages to a log server that keeps severity 4, warning, and below. A link goes
  down: severity 5, notice. That's higher than 4, so the server's filter discards it. An interface starts
  dropping packets: severity 4, warning. It's kept. A power supply fails: severity 2, critical. Lower is
  worse, so this is kept too.
card: [0, 1, ~, 2, ~, 3, ~]
mark: [[router, log server], router, log server, router, ["4", interface dropping packets], router, ["2", power supply failed]]
```

```show
title: Severity decides what the log server keeps
text: A router sends three messages to a central log server that keeps severity 4 (warning) and below.
simplifies: The log server's filter is drawn as a drop; the facility field isn't shown.
stage:
  nodes:
    rtr: {at: [60, 130], label: router}
    log: {at: [440, 130], kind: host, label: log server}
  links: [rtr-log]
tables:
  "log server: kept":
    columns: [severity, message]
    rows: []
simulate:
  - caption: "A link goes down: severity 5, notice. That's higher than 4, so the server's filter discards it."
    send: [{from: rtr, to: log, label: "sev 5: link down", color: "#1c7ed6", drop: above 4}]
  - caption: "An interface starts dropping packets: severity 4, warning. Kept."
    send: [{from: rtr, to: log, label: "sev 4: drops", color: "#e8590c"}]
    tables: {"log server: kept": {set: [[4, interface dropping packets]]}}
  - caption: "A power supply fails: severity 2, critical. Lower is worse, so this is kept too."
    send: [{from: rtr, to: log, label: "sev 2: power", color: "#c92a2a"}]
    tables: {"log server: kept": {set: [[2, power supply failed]]}}
```

```quiz
question: "A log server keeps severity 3 and below. Does it keep a 'link went down' message at severity 5?"
choices:
  - text: "No: 5 is less serious than 3, and only 3, 2, 1 and 0 are kept"
    correct: true
    why: "Syslog severities run from 0 (worst) to 7 (debug). Keeping 3 and below keeps errors and anything worse."
  - text: "Yes: 5 is a bigger number, so it's more important"
    why: "It's the other way round: lower numbers are more serious."
  - text: "Yes: link messages are always kept"
    why: "The filter goes by severity only, whatever the message is about."
```

## Asking for numbers: SNMP

Syslog tells you when something happens. To draw a graph of traffic or temperature, a monitoring
system needs numbers, every minute. The **Simple Network Management Protocol (SNMP)** lets it ask:
a **get** reads one value, a **walk** reads a whole branch of them, and a **trap** is the device
speaking first, "my fan has stopped".

Each value has a numbered place in a tree, described in a **Management Information Base (MIB)**,
a published list of what can be asked. Interface counters, for example, have the same place on
every vendor. Newer devices describe their data with Yet Another Next Generation (YANG) models
instead, which the automation module uses.

SNMP versions 1 and 2c "protect" access with a **community string**, a shared word such as
`public`, sent in clear text in every request. SNMP version 3 replaces it with real user accounts,
message authentication and optional encryption.

```play
show: next
say: >-
  Syslog tells you when something happens. To draw a graph of traffic or temperature, a monitoring system
  needs numbers, every minute. The Simple Network Management Protocol, SNMP, lets it ask. A get reads one
  value, here the bytes received on interface e1-1, and the router answers 81,920,334. Each value has a
  numbered place in a tree, described in a Management Information Base, or MIB: a published list of what can
  be asked. Interface counters, for example, have the same place on every vendor. A walk reads a whole
  branch of the tree, one value after the next, such as every interface's status. Here, e1-1 and e1-2 are
  both up. And a trap is the device speaking first. Link e1-2 fails, and the router doesn't wait to be
  asked. It sends a trap straight away.
card: [0, ~, ~, 1, ~, ~, 2, ~, ~, 3, ~]
mark: [(none), monitoring server, [monitoring server, router], [router, bytes in e1-1, "81,920,334"], bytes in e1-1, ~, router, [status e1-1, up, status e1-2], router, router, [status e1-2, "down (trap)"]]
```

```show
title: Get, walk and trap
text: A monitoring server reads numbers from a router, and the router speaks up when something breaks.
simplifies: Object names are written in words instead of numbered MIB paths, and only two interfaces are walked.
stage:
  nodes:
    mon: {at: [60, 130], kind: host, label: monitoring server}
    rtr: {at: [440, 130], label: router}
  links: [mon-rtr]
tables:
  "monitoring server: values":
    columns: [object, value]
    rows: []
simulate:
  - caption: A get reads one value, here the bytes received on e1-1.
    send:
      - {from: mon, to: rtr, label: "get: bytes in e1-1", color: "#1c7ed6"}
      - {from: rtr, to: mon, label: "81,920,334", color: "#2b8a3e", at: 0.8}
    tables: {"monitoring server: values": {set: [[bytes in e1-1, "81,920,334"]]}}
  - caption: A walk reads a whole branch of the tree, one value after the next, such as every interface's status.
    send:
      - {from: mon, to: rtr, label: "walk: interface status", color: "#1c7ed6"}
      - {from: rtr, to: mon, label: "e1-1 up, e1-2 up …", color: "#2b8a3e", at: 0.8}
    tables: {"monitoring server: values": {set: [[status e1-1, up], [status e1-2, up]]}}
  - caption: Link e1-2 fails. The router doesn't wait to be asked; it sends a trap straight away.
    send: [{from: rtr, to: mon, label: "trap: e1-2 down", color: "#c92a2a"}]
    tables: {"monitoring server: values": {set: [[status e1-2, "down (trap)"]]}}
```

```quiz
question: "You want a graph of an interface's traffic every minute, and an alert the moment a fan stops. Which SNMP operations fit?"
choices:
  - text: "Regular gets of the counter for the graph, and a trap from the device for the fan"
    correct: true
    why: "Polling gives numbers on a schedule; a trap lets the device speak first when something happens."
  - text: "A trap every minute for the counter"
    why: "Traps report events. Numbers for a graph are fetched by polling."
  - text: "A walk for the fan"
    why: "A walk would only find the fan stopped when you next asked; a trap tells you at once."
```

```mermaid
sequenceDiagram
  participant M as monitoring server
  participant R as router
  M->>R: get: bytes in on e1-1?
  R->>M: 81,920,334
  R->>M: trap: link e1-2 down
```

How each SNMP version protects access:

```play
zoom: next
say: >-
  SNMP versions 1 and 2c protect access with a community string, a shared word such as public. It's sent in
  clear text, in every request. SNMP version 3 replaces it with real user accounts, message authentication,
  and optional encryption.
mark: [[SNMP versions 1 and 2c, "a community string, a shared word such as public"], [SNMP versions 1 and 2c, "in clear text, in every request"], [SNMP version 3, "real user accounts and message authentication", optional encryption]]
```

| Version | Access protected by | Privacy |
|---|---|---|
| SNMP versions 1 and 2c | a community string, a shared word such as `public` | in clear text, in every request |
| SNMP version 3 | real user accounts and message authentication | optional encryption |

<details class="deeper"><summary>Going deeper: object identifiers, counters and ports</summary>

Every SNMP value has an **object identifier (OID)**, a path of numbers through the MIB tree. The
interface table lives at `1.3.6.1.2.1.2.2` (iso.org.dod.internet.mgmt.mib-2.interfaces.ifTable).
`ifInOctets`, bytes received, is column 10, and the last number is the interface index, so
`1.3.6.1.2.1.2.2.1.10.3` is bytes in on interface 3.

`ifInOctets` is a 32-bit counter: it wraps back to zero after 4,294,967,295 bytes, which a
10 Gb/s link fills in under four seconds (RFC 2863 §3.1.6 gives 34 seconds as the minimum wrap at 1 Gb/s). A graph polled every minute would be nonsense. The
`ifHCInOctets` object in `ifXTable` (RFC 2863) is a 64-bit "high-capacity" counter for that reason;
it is a Counter64 value, which an SNMPv1 request cannot return ([RFC 3584 §4.2.2.1](https://www.rfc-editor.org/rfc/rfc3584.html#section-4.2.2.1)).

A monitoring system turns counters into rates: it reads the counter twice, subtracts, and divides
by the time between reads. That's why a counter reset (a reboot) shows as a spike or a gap.

The agent on the device listens on UDP port 161; traps go to the manager on UDP port 162. A trap
is never acknowledged; an **inform** (SNMPv2c and later) is a trap the manager must acknowledge.

</details>

## Seen in a running lab

In `services-nat`, the office router `edge` translates the office network (`192.168.1.0/24`) to its one
public address, `203.0.113.2`, once the lab's first task is done. The web server outside answers
every request with the address and port it saw. pc1 (`192.168.1.10`) and pc2 (`192.168.1.11`) each
fetch a page. Edge's connection tracking table (the stateful connection table from above) then
holds one row per conversation:

```play
zoom: next
say: >-
  Here's the same thing in a running lab, services-nat. The office router, edge, translates the office
  network, 192.168.1.0 slash 24, to its one public address, 203.0.113.2. The web server outside answers every
  request with the address and port it saw. pc1, at 192.168.1.10, fetches a page, and the server says it
  saw 203.0.113.2, port 59030. pc2, at 192.168.1.11, fetches a page too, and the server saw the same
  address, 203.0.113.2, but port 51514. So the server saw both PCs as the same address, told apart only by
  port.
mark: [(none), ~, ["you are 203.0.113.2 port 59030", "you are 203.0.113.2 port 51514"], ["pc1# curl -s -m 3 http://198.51.100.10:8000/", "you are 203.0.113.2 port 59030"], ["pc2# curl -s -m 3 http://198.51.100.10:8000/", "you are 203.0.113.2 port 51514"], ["you are 203.0.113.2 port 59030", "you are 203.0.113.2 port 51514"]]
```

```text
pc1# curl -s -m 3 http://198.51.100.10:8000/
you are 203.0.113.2 port 59030
pc2# curl -s -m 3 http://198.51.100.10:8000/
you are 203.0.113.2 port 51514
```

```text
edge# conntrack -L -p tcp
tcp      6 119 TIME_WAIT src=192.168.1.11 dst=198.51.100.10 sport=51514 dport=8000 src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=51514 [ASSURED] mark=0 use=1
tcp      6 119 TIME_WAIT src=192.168.1.10 dst=198.51.100.10 sport=59030 dport=8000 src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=59030 [ASSURED] mark=0 use=1
conntrack v1.4.8 (conntrack-tools): 2 flow entries have been shown.
```

```play
zoom: next
say: >-
  Edge's connection tracking table, the stateful connection table from earlier, then holds one row per
  conversation: one for pc2, and one for pc1. Each row holds the conversation twice. In pc2's row, first as
  pc2 sent it: from 192.168.1.11, port 51514, to the server, 198.51.100.10, port 8000. Then as edge expects
  the reply: from the server, port 8000, to edge's public address, 203.0.113.2, port 51514. Here edge kept
  each PC's own source port, because no other conversation was using it. Linux rewrites the port only when
  two conversations would otherwise collide, as in the PAT table earlier. The state, time wait, and the
  119, say both connections have already closed, and the rows will be forgotten in two minutes.
mark: [[pc2, pc1, TIME_WAIT, "119", "192.168.1.11:51514 → 198.51.100.10:8000", "198.51.100.10:8000 → 203.0.113.2:51514", "192.168.1.10:59030 → 198.51.100.10:8000", "198.51.100.10:8000 → 203.0.113.2:59030"], ["192.168.1.11:51514 → 198.51.100.10:8000", "198.51.100.10:8000 → 203.0.113.2:51514", "192.168.1.10:59030 → 198.51.100.10:8000", "198.51.100.10:8000 → 203.0.113.2:59030"], "192.168.1.11:51514 → 198.51.100.10:8000", "198.51.100.10:8000 → 203.0.113.2:51514", ["192.168.1.11:51514 → 198.51.100.10:8000", "198.51.100.10:8000 → 203.0.113.2:51514", "192.168.1.10:59030 → 198.51.100.10:8000", "198.51.100.10:8000 → 203.0.113.2:59030"], ~, [TIME_WAIT, "119"]]
```

The same two rows, read field by field:

| Row | State | Timer | As the PC sent it | As edge expects the reply |
|---|---|---|---|---|
| pc2 | `TIME_WAIT` | 119 | `192.168.1.11:51514 → 198.51.100.10:8000` | `198.51.100.10:8000 → 203.0.113.2:51514` |
| pc1 | `TIME_WAIT` | 119 | `192.168.1.10:59030 → 198.51.100.10:8000` | `198.51.100.10:8000 → 203.0.113.2:59030` |

The server saw both PCs as the same address, `203.0.113.2`, told apart only by port. Each row holds
the conversation twice: first as the PC sent it (`src=192.168.1.11 ... sport=51514`), then as edge
expects the reply (`dst=203.0.113.2 ... dport=51514`). Here edge kept each PC's own source port,
because no other conversation was using it; Linux rewrites the port only when two conversations
would otherwise collide, as in the table above. `TIME_WAIT` and `119` say both connections have
already closed and the rows will be forgotten in two minutes.

## Summary

- NAT lets machines with private addresses use a router's public one. The router rewrites the
  address on the way out and undoes it on the reply.
- PAT also rewrites the port, so many hosts can share one address. A connection from outside finds
  no row unless a static NAT entry or a port forward supplies one.
- An ACL is read from the top, and the first matching rule decides. On Cisco IOS a packet that
  matches nothing is dropped, but other platforms differ.
- A stateless filter judges each packet alone. A stateful filter remembers conversations and lets
  in only the packets that belong to one.
- SSH encrypts the session and proves which device answered. AAA moves accounts to one central
  server, with a local account as the fallback when it is down.
- NTP keeps clocks in step and corrects for the trip, so that logs from many devices can be
  compared.
- Syslog reports events, with severities from 0 (worst) to 7. SNMP reads numbers on request, and
  its traps let a device speak first.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Private address | An address anyone may reuse inside their own network, not routed on the Internet | Sharing addresses |
| Network Address Translation (NAT) | Rewriting a private address to a public one as packets leave, and back on the reply | Sharing addresses |
| Port Address Translation (PAT) | NAT that gives each conversation its own port on one public address | Many hosts, one address: PAT |
| Port forward | A permanent row that maps one outside port to an inside host | What NAT breaks |
| Access Control List (ACL) | An ordered list of rules that permit or deny matching traffic | Filtering traffic: ACLs |
| Implicit deny | The invisible last rule that drops whatever matched nothing | Filtering traffic: ACLs |
| Stateful filter | A filter that remembers each conversation that was let out | Stateless and stateful |
| Secure Shell (SSH) | An encrypted login that also proves which device answered | Logging in safely: SSH |
| AAA | Authentication, authorization and accounting on a central server | Who are you, and what may you do? AAA |
| Stratum | A server's level: 1 is synchronized to a reference clock, 2 asks 1, and so on | Keeping time: NTP |
| Severity | How serious a syslog message is, from 0 to 7; lower is worse | Reporting events: syslog |
| Management Information Base (MIB) | A published list of the values a device can be asked for | Asking for numbers: SNMP |

## Check your understanding

1. Two laptops behind one public address both talk to the same web server, from the same client
   port. How does the router tell the replies apart?

   <details class="deeper"><summary>Answer</summary>

   PAT gives each conversation its own outside port on the public address. Replies come back to
   different ports, and the translation table maps each one to its laptop.

   </details>

2. An ACL's first rule permits anything from `10.0.0.0/8`, and its second denies `10.1.1.5`. Is
   traffic from `10.1.1.5` blocked?

   <details class="deeper"><summary>Answer</summary>

   No. The first rule already matches it, and the router stops reading there. The deny is
   shadowed; it would have to come first.

   </details>

3. The AAA server is down for maintenance. Can an engineer still log in to a router?

   <details class="deeper"><summary>Answer</summary>

   Only if the router has a local fallback account, which works while AAA can't be reached.
   Without one, nobody gets in.

   </details>

4. Two routers' logs show a link going down on one a minute after a crash on the other, but the
   crash was caused by the link. What's the first thing to check?

   <details class="deeper"><summary>Answer</summary>

   The clocks. If the routers aren't both synchronized with NTP, their timestamps can't be
   compared, and the order of events in the logs can be wrong.

   </details>

## Where you'll see this

- `services-reading-netfilter-conntrack`: inside a Linux router: hooks, NAT and connection tracking.
- `services-nat`: inside and outside, static NAT, PAT and the translation table, and what breaks.
- `services-acls`: rule order, the implicit deny, matching on addresses and ports, stateless and
  stateful, and where to apply a list.
- `services-reading-management-plane`: running routers: secure access, central accounts and monitoring.
- `services-reading-network-time`: how clocks agree across a network, and where their errors come from.
- `services-device-management`: SSH and file copies, local users and AAA, NTP.
- `services-logging-snmp`: syslog severities and facilities, central logging, SNMP get, walk and
  traps, MIBs and YANG.
- `services-router-protection`: protecting the router itself with infrastructure ACLs and control-plane
  policing.
- `services-ptp`: precise time with the Precision Time Protocol (PTP), the grandmaster, the offset sums, and clocks in the path.
- `services-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Kjeld Egevang and Paul Francis, ["The IP Network Address Translator (NAT)"](https://www.rfc-editor.org/rfc/rfc1631.html), RFC 1631, 1994: address depletion as a most pressing problem, NAT as a short-term fix, the table of local and global pairs, the warning that it breaks certain applications; the acknowledgments crediting Francis and Eng's 1993 paper and Van Jacobson's address-reuse idea (A stopgap from 1994; Introduction)
- Scott Bradner and Allison Mankin, ["The Recommendation for the IP Next Generation Protocol"](https://www.rfc-editor.org/rfc/rfc1752.html), RFC 1752, January 1995: the long-term protocol named IPv6 (A stopgap from 1994)
- Yakov Rekhter and others, ["Address Allocation for Private Internets"](https://www.rfc-editor.org/rfc/rfc1918.html), RFC 1918, February 1996: the three private blocks, set aside to conserve global addresses (A stopgap from 1994)
- [RFC 3022](https://www.rfc-editor.org/rfc/rfc3022.html): traditional NAT and NAPT
- [RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3) and [§4.1](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.1): UDP mapping timeouts and endpoint-independent mapping
- [RFC 5382 §5](https://www.rfc-editor.org/rfc/rfc5382.html#section-5): TCP mapping timeout (2 h 4 min)
- [RFC 1624](https://www.rfc-editor.org/rfc/rfc1624.html): incremental checksum update
- [Linux nf_conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): conntrack timeouts
- [RFC 4251](https://www.rfc-editor.org/rfc/rfc4251.html), [RFC 4253](https://www.rfc-editor.org/rfc/rfc4253.html): SSH architecture and transport
- [RFC 2865](https://www.rfc-editor.org/rfc/rfc2865.html) and [§4.2](https://www.rfc-editor.org/rfc/rfc2865.html#section-4.2), [RFC 8907](https://www.rfc-editor.org/rfc/rfc8907.html): RADIUS and TACACS+; RADIUS replies with a bad Response Authenticator are silently discarded
- [RFC 5905](https://www.rfc-editor.org/rfc/rfc5905.html): NTPv4, the four timestamps, stratum 1 and stratum 16
- [RFC 5424 §6.2.1](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.1), [RFC 5425](https://www.rfc-editor.org/rfc/rfc5425.html): syslog priority, facilities and severities; syslog over TLS
- [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html): IF-MIB, `ifHCInOctets`, counter wrap times (§3.1.6)
- [RFC 3584 §4.2.2.1](https://www.rfc-editor.org/rfc/rfc3584.html#section-4.2.2.1): Counter64 objects are not returned to SNMPv1 requests
- [RFC 6888 REQ-4](https://www.rfc-editor.org/rfc/rfc6888.html#section-4): carrier-grade NAT per-subscriber port limits
- [RFC 4251 §4.1](https://www.rfc-editor.org/rfc/rfc4251.html#section-4.1): SSH compared with telnet and rlogin
- [Cisco IPv4 ACL guide, Catalyst 9500, release 17.17](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-17/configuration_guide/sec/b_1717_sec_9500_cg/configuring_ipv4_acls.html): implicit deny at the end of a list, first match, established
- [RFC 2866](https://www.rfc-editor.org/rfc/rfc2866.html): RADIUS accounting
- [Cisco IOS, Configuring Authentication](https://www.cisco.com/en/US/docs/ios-xml/ios/sec_usr_aaa/configuration/15-0sy/sec-cfg-authentifcn.html): the next method is tried only when the previous one gives no response
- [ssh_config(5)](https://man.openbsd.org/ssh_config): OpenSSH's default `KexAlgorithms` list
- [OpenSSH 10.0 release notes](https://www.openssh.org/txt/release-10.0): `mlkem768x25519-sha256` becomes the default key agreement
- [ntpd documentation](https://www.ntp.org/documentation/4.2.8-series/ntpd/) and [poll process](https://www.ntp.org/documentation/4.2.8-series/poll/): the 128 ms step threshold, 64 s and 1,024 s poll defaults
- [RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html): the BSD syslog format, no year or time zone (§5.1)
- [RFC 3416](https://www.rfc-editor.org/rfc/rfc3416.html) and [RFC 3417](https://www.rfc-editor.org/rfc/rfc3417.html): SNMP operations and UDP ports 161/162
- [Linux nf_nat_core.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/nf_nat_core.c): the port classes a NAT picks from
- C. Lonvick, ["The BSD syslog Protocol"](https://www.rfc-editor.org/rfc/rfc3164.html), RFC 3164, August 2001: Eric Allman as the inventor of syslog (Acknowledgements), the BSD origin, observed behavior (Introduction)
- V. Cerf, ["IAB Recommendations for the Development of Internet Network Management Standards"](https://www.rfc-editor.org/rfc/rfc1052.html), RFC 1052, April 1988: SNMP for the short term (Introduction)
- [RFC 1157 §3.1](https://www.rfc-editor.org/rfc/rfc1157.html#section-3.1): minimizing the management agent's functions (Introduction)
- [RFC 6598](https://www.rfc-editor.org/rfc/rfc6598.html), April 2012: shared address space for carrier-grade NAT (Introduction)
- [RFC 8633](https://www.rfc-editor.org/rfc/rfc8633.html), 2019: NTP "one of the oldest protocols on the Internet", widely used since its first publication (Introduction)
- [RFC 8907](https://www.rfc-editor.org/rfc/rfc8907.html), September 2020: TACACS+ "widely deployed today" (Introduction)
